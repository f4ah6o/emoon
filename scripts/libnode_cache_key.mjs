#!/usr/bin/env node
/**
 * Deterministic cache-key generator and post-restore verifier for nodecute static libnode builds.
 * Hashes every input that affects libnode output (nodecute SHA + dirty diff, Node.js pin,
 * BuildPlan bytes, patches, MoonBit replacement inputs, build scripts, OS/arch, compiler/linker
 * toolchain, profile, Zstd, export policy, GC, LTO, SDK format) while excluding emoon final
 * link inputs so emoon link edits do not force libnode rebuilds.
 */

import { execFileSync, spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { existsSync, lstatSync, readdirSync, readFileSync, realpathSync, statSync } from 'node:fs'
import { join, posix, resolve, sep } from 'node:path'

function sha256Buf(buf) {
  return createHash('sha256').update(buf).digest('hex')
}

function sha256File(filePath) {
  return sha256Buf(readFileSync(filePath))
}

function tryFirstLine(cmd, args) {
  const res = spawnSync(cmd, args, { encoding: 'utf8', timeout: 10000 })
  if (res.status !== 0) return 'unavailable'
  const line = ((res.stdout || '') + '\n' + (res.stderr || '')).trim().split(/\r?\n/)[0]
  return line || 'unavailable'
}

export function detectToolchain(overrides = {}) {
  const ccBin = overrides.cc || process.env.CC || 'gcc'
  const cxxBin = overrides.cxx || process.env.CXX || 'g++'
  // Strip ccache prefix if present when querying compiler version
  const ccExec = ccBin.split(/\s+/).filter((t) => t !== 'ccache')[0] || 'gcc'
  const cxxExec = cxxBin.split(/\s+/).filter((t) => t !== 'ccache')[0] || 'g++'
  return {
    cc: overrides.ccVersion || tryFirstLine(ccExec, ['--version']),
    cxx: overrides.cxxVersion || tryFirstLine(cxxExec, ['--version']),
    ld: overrides.ldVersion || tryFirstLine('ld', ['--version']),
    ar: overrides.arVersion || tryFirstLine('ar', ['--version']),
    python3: overrides.pythonVersion || tryFirstLine('python3', ['--version']),
    moon: overrides.moonVersion || tryFirstLine('moon', ['version']),
  }
}

function inspectGitState(repoDir) {
  if (!repoDir || !existsSync(join(repoDir, '.git'))) {
    return { sha: 'external-no-git', dirty: false, diffDigest: '' }
  }
  const sha = execFileSync('git', ['-C', repoDir, 'rev-parse', 'HEAD'], { encoding: 'utf8' }).trim()
  const status = execFileSync('git', ['-C', repoDir, 'status', '--porcelain'], { encoding: 'utf8' })
  if (!status.trim()) {
    return { sha, dirty: false, diffDigest: '' }
  }
  const diff = execFileSync('git', ['-C', repoDir, 'diff', 'HEAD'], { maxBuffer: 64 * 1024 * 1024 })
  const untracked = status
    .split(/\r?\n/)
    .filter((l) => l.startsWith('?? '))
    .map((l) => l.slice(3))
    .sort()
  const h = createHash('sha256')
  h.update(diff)
  for (const rel of untracked) {
    const abs = join(repoDir, rel)
    if (existsSync(abs) && statSync(abs).isFile()) {
      h.update(`\n?? ${rel}\n`)
      h.update(readFileSync(abs))
    }
  }
  return { sha, dirty: true, diffDigest: h.digest('hex') }
}

function hashDirectoryFiles(rootDir, subPath) {
  const target = join(rootDir, subPath)
  if (!existsSync(target)) return `missing:${subPath}`
  const h = createHash('sha256')
  function walk(abs, rel) {
    const st = statSync(abs)
    if (st.isDirectory()) {
      for (const entry of readdirSync(abs).sort()) {
        walk(join(abs, entry), `${rel}/${entry}`)
      }
    } else if (st.isFile()) {
      h.update(`F:${rel}\n`)
      h.update(readFileSync(abs))
      h.update('\n')
    }
  }
  walk(target, subPath)
  return h.digest('hex')
}

export function computeLibnodeCacheKey({
  planPath,
  patchesDir = '',
  nodecuteDir = '',
  js2cOverrideFile = '',
  emoonDir = resolve(import.meta.dirname, '..'),
  effectiveConfigureFlags = null,
  enableLto = false,
  targetOs = null,
  targetArch = null,
  toolchain = null,
  gitStateOverride = null,
}) {
  const planBuf = readFileSync(planPath)
  const plan = JSON.parse(planBuf.toString('utf8'))
  const buildPlanSha256 = sha256Buf(planBuf)

  const srcDir = patchesDir || nodecuteDir
  const gitState = gitStateOverride || inspectGitState(srcDir)

  const patchHashes = []
  for (const rel of [...(plan.patches || [])].sort()) {
    const abs = srcDir ? join(srcDir, rel) : ''
    if (!abs || !existsSync(abs)) {
      throw new Error(`Required patch missing for cache-key calculation: ${rel} (dir=${srcDir})`)
    }
    patchHashes.push({ path: rel, sha256: sha256File(abs) })
  }

  let replacementsDigest = 'none'
  const replacements = Array.isArray(plan.moonbit_replacements) ? plan.moonbit_replacements : []
  if (js2cOverrideFile) {
    replacementsDigest = `override-file:${sha256File(js2cOverrideFile)}`
  } else if (replacements.length > 0) {
    const h = createHash('sha256')
    h.update(JSON.stringify(replacements))
    if (srcDir) {
      const builderPath = join(srcDir, 'scripts/build_moonbit_modules.mbtx')
      if (existsSync(builderPath)) h.update(sha256File(builderPath))
      for (const rep of [...replacements].sort((a, b) => a.module.localeCompare(b.module))) {
        if (rep.moonbit_package) {
          h.update(`${rep.module}:${hashDirectoryFiles(srcDir, rep.moonbit_package)}\n`)
        }
      }
    }
    replacementsDigest = `modules:${h.digest('hex')}`
  }

  const buildLibnodeScript = join(emoonDir, 'scripts/build_libnode.mbtx')
  const cacheHelperScript = join(emoonDir, 'scripts/libnode_cache_key.mjs')
  const buildScriptSha256 = sha256Buf(
    Buffer.from(
      `${existsSync(buildLibnodeScript) ? sha256File(buildLibnodeScript) : 'missing'}:${existsSync(cacheHelperScript) ? sha256File(cacheHelperScript) : 'missing'}`,
    ),
  )

  const rawTarget = String(plan.target || '')
  const [tOs = '', tArch = ''] = rawTarget.split('-')
  const normArch = (a) => (a === 'amd64' || a === 'x86_64' ? 'x64' : a === 'aarch64' ? 'arm64' : a)
  const os = targetOs || tOs || (process.platform === 'darwin' ? 'darwin' : 'linux')
  const arch = normArch(targetArch || tArch || process.arch)
  const included = Array.isArray(plan.included_capabilities) ? plan.included_capabilities : []
  const excluded = Array.isArray(plan.excluded_capabilities) ? plan.excluded_capabilities : []
  const effectiveFlags = effectiveConfigureFlags
    ? [...effectiveConfigureFlags].sort()
    : [...(plan.configure_flags || [])].sort()

  const effLto = enableLto ? 'full' : plan.lto || 'none'
  const tc = toolchain || detectToolchain()

  const inputs = {
    schemaVersion: 1,
    nodecuteSha: gitState.sha,
    nodecuteDirty: Boolean(gitState.dirty),
    ...(gitState.dirty ? { nodecuteDiffDigest: gitState.diffDigest } : {}),
    upstreamTag: plan.upstream_tag || '',
    upstreamCommit: plan.upstream_commit || '',
    buildPlanSha256,
    patches: patchHashes,
    replacementsDigest,
    buildScriptSha256,
    profile: plan.profile || '',
    sdkFormat: plan.build_mode || 'libnode-static',
    zstdIncluded: included.includes('zstd') && !excluded.includes('zstd'),
    exportPolicy: plan.export_policy || 'full',
    gcSections: Boolean(plan.gc_sections),
    lto: effLto,
    stripBinary: Boolean(plan.strip_binary),
    effectiveConfigureFlags: effectiveFlags,
    os,
    arch,
    toolchain: tc,
  }

  const canonical = JSON.stringify(inputs)
  const fullHash = sha256Buf(Buffer.from(canonical))
  const channel = gitState.dirty ? `dirty-${gitState.diffDigest.slice(0, 12)}` : 'clean'
  const cacheKey = `nodecute-libnode-v1-${os}-${arch}-${inputs.profile}-${channel}-${fullHash.slice(0, 24)}`

  return {
    schemaVersion: 1,
    cacheKey,
    cacheKeySha256: fullHash,
    dirty: Boolean(gitState.dirty),
    channel,
    inputs,
    rebuildTriggers: [
      'nodecute commit SHA or dirty diff',
      'Node.js upstream tag/commit',
      'resolved build-plan.json bytes',
      'patches/v26.15.0/* bytes referenced by plan',
      'moonbit_replacements / --js2c-override-file bytes',
      'profile / zstd / export_policy / gc_sections / lto / sdkFormat',
      'target os/arch',
      'compiler/linker/ar/python3/moon versions',
      'scripts/build_libnode.mbtx or scripts/libnode_cache_key.mjs',
    ],
  }
}

export function verifyCachedSdk(sdkDirInput, expectedCacheKey = '') {
  const sdkDir = resolve(sdkDirInput)
  const errors = []
  const cacheMetaPath = join(sdkDir, 'cache-key.json')
  if (expectedCacheKey) {
    if (!existsSync(cacheMetaPath)) {
      errors.push(`missing cache-key.json in ${sdkDir}`)
    } else {
      const meta = JSON.parse(readFileSync(cacheMetaPath, 'utf8'))
      if (meta.cacheKey !== expectedCacheKey) {
        errors.push(`cacheKey mismatch: cached='${meta.cacheKey}', expected='${expectedCacheKey}'`)
      }
    }
  }

  const libnodePath = join(sdkDir, 'lib/libnode.a')
  if (!existsSync(libnodePath)) {
    errors.push(`missing lib/libnode.a in ${sdkDir}`)
  }

  const manifestPath = join(sdkDir, 'sdk-manifest.json')
  const inventoryPath = join(sdkDir, 'emoon-sdk-inventory.json')
  const isIssuerManifest = existsSync(manifestPath)
  const verifyTarget = isIssuerManifest
    ? manifestPath
    : existsSync(inventoryPath)
      ? inventoryPath
      : ''
  if (!verifyTarget) {
    errors.push(`missing sdk-manifest.json and emoon-sdk-inventory.json in ${sdkDir}`)
  } else {
    const doc = JSON.parse(readFileSync(verifyTarget, 'utf8'))
    if (!Array.isArray(doc.archives) || doc.archives.length === 0) {
      errors.push(`${verifyTarget} has empty archives list`)
    } else {
      const seen = new Set()
      const sdkReal = realpathSync(sdkDir)
      for (const a of doc.archives) {
        const rel = isIssuerManifest ? a?.relative_path : (a?.relative_path || a?.name)
        if (typeof rel !== 'string' || rel.length === 0) {
          errors.push(`invalid archive entry in ${verifyTarget}: missing ${isIssuerManifest ? 'relative_path' : 'relative_path/name'}`)
          continue
        }
        if (
          rel.includes('\0') ||
          rel.includes('\\') ||
          rel.startsWith('/') ||
          /^[A-Za-z]:/.test(rel) ||
          rel.split('/').some((seg) => seg === '' || seg === '.' || seg === '..') ||
          posix.normalize(rel) !== rel
        ) {
          errors.push(`invalid relative archive path in ${verifyTarget}: '${rel}'`)
          continue
        }
        if (seen.has(rel)) {
          errors.push(`duplicate archive entry in ${verifyTarget}: '${rel}'`)
          continue
        }
        seen.add(rel)

        let cur = sdkDir
        let badNode = false
        for (const seg of rel.split('/')) {
          cur = join(cur, seg)
          if (!existsSync(cur)) {
            errors.push(`missing cached archive: ${rel}`)
            badNode = true
            break
          }
          let lst
          try {
            lst = lstatSync(cur)
          } catch {
            errors.push(`missing cached archive: ${rel}`)
            badNode = true
            break
          }
          if (lst.isSymbolicLink()) {
            errors.push(`cached archive path must not be or traverse a symlink: '${rel}'`)
            badNode = true
            break
          }
        }
        if (badNode) continue
        const abs = resolve(sdkDir, rel)
        if (!realpathSync(abs).startsWith(sdkReal + sep) || !lstatSync(abs).isFile()) {
          errors.push(`cached archive escapes sdkDir or is not a regular file: '${rel}'`)
          continue
        }
        const buf = readFileSync(abs)
        if (buf.length < 8 || buf.subarray(0, 8).toString('ascii') !== '!<arch>\n') {
          errors.push(`cached archive is not a valid regular ar archive: ${rel}`)
          continue
        }
        const actualSha = sha256Buf(buf)
        if (buf.length !== a.bytes || actualSha !== a.sha256) {
          errors.push(
            `cached archive corrupted: ${rel} (disk=${actualSha}/${buf.length}B, expected=${a.sha256}/${a.bytes}B)`,
          )
        }
      }
    }
  }

  return { ok: errors.length === 0, sdkDir, errors }
}

function parseCli(argv) {
  const cmd = argv[0]
  const opts = {}
  for (let i = 1; i < argv.length; i++) {
    const k = argv[i]
    if (k === '--enable-lto') {
      opts.enableLto = true
      continue
    }
    const v = argv[++i]
    if (!v) throw new Error(`missing value for ${k}`)
    if (k === '--plan') opts.planPath = v
    else if (k === '--patches-dir') opts.patchesDir = v
    else if (k === '--nodecute-dir') opts.nodecuteDir = v
    else if (k === '--js2c-override-file') opts.js2cOverrideFile = v
    else if (k === '--sdk-dir') opts.sdkDir = v
    else if (k === '--expected-key') opts.expectedCacheKey = v
    else if (k === '--effective-flags') opts.effectiveConfigureFlags = v.split(/\s+/).filter(Boolean)
    else throw new Error(`unknown option ${k}`)
  }
  return { cmd, opts }
}

function main() {
  const { cmd, opts } = parseCli(process.argv.slice(2))
  if (cmd === 'print') {
    if (!opts.planPath) throw new Error('--plan <path> is required')
    const out = computeLibnodeCacheKey(opts)
    console.log(JSON.stringify(out, null, 2))
  } else if (cmd === 'verify') {
    if (!opts.sdkDir) throw new Error('--sdk-dir <path> is required')
    const res = verifyCachedSdk(opts.sdkDir, opts.expectedCacheKey || '')
    console.log(JSON.stringify(res, null, 2))
    if (!res.ok) process.exit(1)
  } else {
    throw new Error('Usage: libnode_cache_key.mjs <print|verify> ...')
  }
}

if (import.meta.url === `file://${process.argv[1]}`) {
  try {
    main()
  } catch (err) {
    console.error(`ERROR: ${err.message}`)
    process.exit(1)
  }
}
