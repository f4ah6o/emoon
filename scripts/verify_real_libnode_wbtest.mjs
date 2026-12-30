#!/usr/bin/env node
/**
 * Run process-isolated real-libnode cmd/emoon whitebox tests and verify:
 *   1. emoon_node_smoke reports `version=libnode:...` (never `shim-stub:`).
 *   2. Every target `-f <filter>` matches at least 1 test (rejects 0-match filters).
 *   3. Every matched test passes with 0 failures and exit code 0.
 *   4. Emits a structured JSON report with test names, counts, libnode version, and exit codes.
 */

import { createHash } from 'node:crypto'
import { spawnSync } from 'node:child_process'
import { existsSync, lstatSync, readFileSync, realpathSync, writeFileSync } from 'node:fs'
import { join, posix, resolve, sep } from 'node:path'
import { pathToFileURL } from 'node:url'

const DEFAULT_FILTERS = [
  'dispatch returns runtime IDs*',
  'renderer DOM shim supports*',
  'find_node_script_entry*',
  'a renderer deadline during submission is handled once before the next redraw',
  'a hover reflow keeps the original timer boundary for the whole frame',
  'synchronous point queries respect stacking, clipping, mutations and pending scroll',
  'synchronous page clients include a newly required bar before a frame is published',
  'horizontal RTL requests use signed private geometry and notify only after publication',
  'renderer globals and wheel listener defaults decide whether native scrolling is allowed',
  'a bottom-origin column exposes clamped geometry, reveal and deferred notifications',
  'fractional overflow keeps the signed origin across immediate reads and resizes',
]

function isPlainObject(v) {
  return v !== null && typeof v === 'object' && !Array.isArray(v)
}

function isValidNonZeroSha256(s) {
  return typeof s === 'string' && /^[0-9a-f]{64}$/.test(s) && s !== '0'.repeat(64)
}

export function isSafeRelativePosixPath(p) {
  if (typeof p !== 'string' || p.length === 0) return false
  if (p.includes('\0') || p.includes('\\')) return false
  if (p.startsWith('/') || /^[A-Za-z]:/.test(p)) return false
  const parts = p.split('/')
  if (parts.some((seg) => seg === '' || seg === '.' || seg === '..')) return false
  return posix.normalize(p) === p
}

function assertSafeRegularFileInsideRoot(sdkRoot, relPath, label) {
  if (!isSafeRelativePosixPath(relPath)) {
    throw Error(`sdk-manifest.json invalid relative path for ${label}: '${relPath}'`)
  }
  const rootReal = realpathSync(sdkRoot)
  let cur = sdkRoot
  for (const seg of relPath.split('/')) {
    cur = join(cur, seg)
    let lst
    try {
      lst = lstatSync(cur)
    } catch {
      throw Error(`sdk-manifest.json ${label} missing on disk: ${relPath}`)
    }
    if (lst.isSymbolicLink()) {
      throw Error(`sdk-manifest.json ${label} must not traverse or point to a symlink: '${relPath}'`)
    }
  }
  const abs = resolve(sdkRoot, relPath)
  const realAbs = realpathSync(abs)
  if (!realAbs.startsWith(rootReal + sep)) {
    throw Error(`sdk-manifest.json ${label} escapes sdkRoot: '${relPath}'`)
  }
  const st = lstatSync(abs)
  if (!st.isFile()) {
    throw Error(`sdk-manifest.json ${label} is not a regular file: '${relPath}'`)
  }
  return abs
}

function hasValidRegularArMagic(buf) {
  // Reject GNU thin archives (!<thin>\n) as well as non-archive files.
  return buf.length >= 8 && buf.subarray(0, 8).toString('ascii') === '!<arch>\n'
}

function verifyExportList(sdkRoot, manifest) {
  const expPath = manifest.export_list_path
  const policy = manifest.export_policy || ''
  if (policy === 'napi-only' && !expPath) {
    throw Error(`sdk-manifest.json export_policy='napi-only' requires export_list_path`)
  }
  if (!expPath) {
    return { path: null, sha256: null, bytes: 0 }
  }
  const abs = assertSafeRegularFileInsideRoot(sdkRoot, expPath, 'export_list_path')
  const buf = readFileSync(abs)
  if (buf.length === 0) {
    throw Error(`sdk-manifest.json export_list_path is empty: '${expPath}'`)
  }
  const sha256 = createHash('sha256').update(buf).digest('hex')
  if (manifest.export_list_sha256 !== undefined) {
    if (!isValidNonZeroSha256(manifest.export_list_sha256) || sha256 !== manifest.export_list_sha256) {
      throw Error(
        `sdk-manifest.json export list sha256 mismatch for '${expPath}': disk=${sha256} manifest=${manifest.export_list_sha256}`,
      )
    }
  }
  if (manifest.export_list_bytes !== undefined) {
    if (!Number.isInteger(manifest.export_list_bytes) || buf.length !== manifest.export_list_bytes) {
      throw Error(
        `sdk-manifest.json export list bytes mismatch for '${expPath}': disk=${buf.length}B manifest=${manifest.export_list_bytes}B`,
      )
    }
  }
  if (policy === 'napi-only') {
    const text = buf.toString('utf8')
    const targetOs = manifest.os || (String(manifest.target || '').split('-')[0] || '')
    if (targetOs === 'darwin') {
      const syms = text
        .split(/\r?\n/)
        .map((l) => l.trim())
        .filter((l) => l && !l.startsWith('#'))
        .sort()
      const expected = ['_main', '_napi_*', '_node_api_*', '_node_module_register']
      if (syms.length !== expected.length || !syms.every((s, idx) => s === expected[idx])) {
        throw Error(`sdk-manifest.json invalid darwin napi-only export list body in '${expPath}'`)
      }
    } else if (targetOs === 'linux') {
      const stripped = text.replace(/\/\*[\s\S]*?\*\//g, '').trim()
      const m = /^\{\s*([\s\S]*?)\s*\};?$/.exec(stripped)
      if (!m) {
        throw Error(`sdk-manifest.json invalid linux napi-only export list body in '${expPath}'`)
      }
      const syms = m[1]
        .split(';')
        .map((s) => s.trim())
        .filter(Boolean)
        .sort()
      const expected = ['napi_*', 'node_api_*', 'node_module_register']
      if (syms.length !== expected.length || !syms.every((s, idx) => s === expected[idx])) {
        throw Error(`sdk-manifest.json invalid linux napi-only export list body in '${expPath}'`)
      }
    } else {
      throw Error(`sdk-manifest.json unsupported os '${targetOs}' for export_policy='napi-only'`)
    }
  }
  return { path: expPath, sha256, bytes: buf.length }
}

function parseArgs(argv) {
  const opts = {
    smokeBin: 'native/libnode_shim/build/emoon_node_smoke',
    pkg: 'f4ah6o/emoon/cmd/emoon',
    libnodeDir: '',
    emoonBin: '',
    reportOut: '',
    requireSdkManifest: false,
    filters: [...DEFAULT_FILTERS],
  }
  const customFilters = []
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i]
    if (a === '--smoke') opts.smokeBin = argv[++i] ?? ''
    else if (a === '--package') opts.pkg = argv[++i] ?? ''
    else if (a === '--libnode-dir') opts.libnodeDir = argv[++i] ?? ''
    else if (a === '--emoon') opts.emoonBin = argv[++i] ?? ''
    else if (a === '--report-out') opts.reportOut = argv[++i] ?? ''
    else if (a === '--require-sdk-manifest') opts.requireSdkManifest = true
    else if (a === '--filter') customFilters.push(argv[++i] ?? '')
    else throw Error(`Unknown argument: ${a}`)
  }
  if (customFilters.length > 0) opts.filters = customFilters
  return opts
}

function readHeaderNodeVersion(libnodeDir) {
  // nodecute's standalone SDK stages node_version.h directly under include/,
  // while emoon's legacy staging nests headers under include/node/. Accept
  // both layouts so the version check is based on the real header shipped
  // with the SDK (not silently skipped for one layout).
  const root = resolve(libnodeDir)
  const headerPath = [
    join(root, 'include/node/node_version.h'),
    join(root, 'include/node_version.h'),
  ].find((p) => existsSync(p))
  if (!headerPath) return null
  const text = readFileSync(headerPath, 'utf8')
  const major = /#define\s+NODE_MAJOR_VERSION\s+(\d+)/.exec(text)?.[1]
  const minor = /#define\s+NODE_MINOR_VERSION\s+(\d+)/.exec(text)?.[1]
  const patch = /#define\s+NODE_PATCH_VERSION\s+(\d+)/.exec(text)?.[1]
  if (!major || !minor || !patch) return null
  return `${major}.${minor}.${patch}`
}

export function verifySdkManifest(libnodeDir, { requireManifest = false } = {}) {
  const sdkRoot = resolve(libnodeDir)
  const manifestPath = join(sdkRoot, 'sdk-manifest.json')
  if (!existsSync(manifestPath)) {
    if (requireManifest) {
      throw Error(`sdk-manifest.json is required but missing in ${sdkRoot}`)
    }
    return { present: false, archiveCount: 0, totalBytes: 0 }
  }
  assertSafeRegularFileInsideRoot(sdkRoot, 'sdk-manifest.json', 'sdk-manifest.json')
  const manifest = JSON.parse(readFileSync(manifestPath, 'utf8'))
  if (!isPlainObject(manifest)) {
    throw Error(`sdk-manifest.json in ${sdkRoot} must be a JSON object`)
  }
  if (!Array.isArray(manifest.archives) || manifest.archives.length === 0) {
    throw Error(`sdk-manifest.json in ${sdkRoot} has empty archives list`)
  }

  const archivePaths = new Set()
  let hasLibnodeArchive = false
  let totalBytes = 0
  for (let i = 0; i < manifest.archives.length; i++) {
    const entry = manifest.archives[i]
    if (!isPlainObject(entry)) {
      throw Error(`sdk-manifest.json archives[${i}] must be an object`)
    }
    const rel = entry.relative_path
    if (typeof rel !== 'string' || rel.length === 0) {
      throw Error(`sdk-manifest.json archives[${i}] missing required 'relative_path' field`)
    }
    if (!isValidNonZeroSha256(entry.sha256)) {
      throw Error(`sdk-manifest.json archives[${i}] ('${rel}') has invalid or zero sha256`)
    }
    if (!Number.isInteger(entry.bytes) || entry.bytes <= 0) {
      throw Error(`sdk-manifest.json archives[${i}] ('${rel}') has invalid bytes=${entry.bytes}`)
    }
    if (archivePaths.has(rel)) {
      throw Error(`sdk-manifest.json duplicate archive relative_path: '${rel}'`)
    }
    archivePaths.add(rel)

    const abs = assertSafeRegularFileInsideRoot(sdkRoot, rel, `archives[${i}]`)
    const data = readFileSync(abs)
    if (!hasValidRegularArMagic(data)) {
      throw Error(`sdk-manifest.json archive '${rel}' is not a valid regular static ar archive`)
    }
    const sha256 = createHash('sha256').update(data).digest('hex')
    const bytes = data.length
    if (sha256 !== entry.sha256 || bytes !== entry.bytes) {
      throw Error(
        `sdk-manifest.json mismatch for '${rel}': disk=${sha256}/${bytes}B manifest=${entry.sha256}/${entry.bytes}B`,
      )
    }
    if (rel === 'lib/libnode.a' || (entry.logical_name === 'libnode.a' && rel.startsWith('lib/'))) {
      hasLibnodeArchive = true
    }
    totalBytes += bytes
  }

  const isFormalV1 = manifest.schemaVersion === 1
  if (isFormalV1 && !hasLibnodeArchive) {
    throw Error(`sdk-manifest.json (schemaVersion=1) missing libnode.a archive entry under lib/`)
  }

  let linkOrderCount = 0
  if (manifest.link_order !== undefined || isFormalV1) {
    if (!Array.isArray(manifest.link_order) || manifest.link_order.length === 0) {
      throw Error(`sdk-manifest.json link_order must be a non-empty array`)
    }
    const linkOrderSet = new Set()
    for (const lo of manifest.link_order) {
      if (!isSafeRelativePosixPath(lo)) {
        throw Error(`sdk-manifest.json invalid relative link_order path: '${lo}'`)
      }
      if (linkOrderSet.has(lo)) {
        throw Error(`sdk-manifest.json duplicate link_order entry: '${lo}'`)
      }
      if (!archivePaths.has(lo)) {
        throw Error(`sdk-manifest.json link_order entry '${lo}' not found in archives`)
      }
      linkOrderSet.add(lo)
    }
    for (const ap of archivePaths) {
      if (!linkOrderSet.has(ap)) {
        throw Error(`sdk-manifest.json archive '${ap}' missing from link_order`)
      }
    }
    linkOrderCount = linkOrderSet.size
  }

  if (manifest.headers !== undefined) {
    if (!Array.isArray(manifest.headers)) {
      throw Error(`sdk-manifest.json headers must be an array`)
    }
    const seenHeaders = new Set()
    for (const h of manifest.headers) {
      if (!isSafeRelativePosixPath(h)) {
        throw Error(`sdk-manifest.json invalid relative header path: '${h}'`)
      }
      if (seenHeaders.has(h)) {
        throw Error(`sdk-manifest.json duplicate header entry: '${h}'`)
      }
      seenHeaders.add(h)
    }
  }

  if (manifest.archive_mapping !== undefined) {
    if (!Array.isArray(manifest.archive_mapping)) {
      throw Error(`sdk-manifest.json archive_mapping must be an array`)
    }
    const seenConsumer = new Set()
    for (let i = 0; i < manifest.archive_mapping.length; i++) {
      const m = manifest.archive_mapping[i]
      if (
        !isPlainObject(m) ||
        !isSafeRelativePosixPath(m.nodecute_path) ||
        !isSafeRelativePosixPath(m.consumer_path) ||
        !isValidNonZeroSha256(m.sha256)
      ) {
        throw Error(`sdk-manifest.json invalid archive_mapping[${i}] entry`)
      }
      if (seenConsumer.has(m.consumer_path)) {
        throw Error(`sdk-manifest.json duplicate archive_mapping consumer_path: '${m.consumer_path}'`)
      }
      seenConsumer.add(m.consumer_path)
    }
  }

  const exportList = verifyExportList(sdkRoot, manifest)

  // When the manifest points at its BuildPlan snapshot, verify the exact bytes
  // too; a relabelled or stale build-plan.json must not validate an SDK.
  if (manifest.build_plan_path !== undefined) {
    const planAbs = assertSafeRegularFileInsideRoot(sdkRoot, manifest.build_plan_path, 'build_plan_path')
    const planBuf = readFileSync(planAbs)
    const planSha = createHash('sha256').update(planBuf).digest('hex')
    if (manifest.build_plan_sha256 !== undefined) {
      if (!isValidNonZeroSha256(manifest.build_plan_sha256) || planSha !== manifest.build_plan_sha256) {
        throw Error(
          `sdk-manifest.json build plan sha256 mismatch for '${manifest.build_plan_path}': disk=${planSha} manifest=${manifest.build_plan_sha256}`,
        )
      }
    }
    if (manifest.build_plan_bytes !== undefined) {
      if (!Number.isInteger(manifest.build_plan_bytes) || planBuf.length !== manifest.build_plan_bytes) {
        throw Error(
          `sdk-manifest.json build plan bytes mismatch for '${manifest.build_plan_path}': disk=${planBuf.length}B manifest=${manifest.build_plan_bytes}B`,
        )
      }
    }
  }

  return {
    present: true,
    schemaVersion: manifest.schemaVersion ?? null,
    profile: manifest.profile ?? null,
    buildPlanPath: manifest.build_plan_path ?? null,
    archiveCount: manifest.archives.length,
    totalBytes,
    linkOrderCount,
    exportListPath: exportList.path,
    exportListSha256: exportList.sha256,
    exportListBytes: exportList.bytes,
  }
}

function parseMoonTestSummary(output) {
  const m = /Total tests:\s*(\d+),\s*passed:\s*(\d+),\s*failed:\s*(\d+)/.exec(output)
  if (!m) return null
  return {
    total: Number(m[1]),
    passed: Number(m[2]),
    failed: Number(m[3]),
  }
}

function main() {
  const opts = parseArgs(process.argv.slice(2))
  const smoke = spawnSync(resolve(opts.smokeBin), [], { encoding: 'utf8', timeout: 30000 })
  const smokeOut = `${smoke.stdout ?? ''}\n${smoke.stderr ?? ''}`
  if (smoke.status !== 0) {
    throw Error(`emoon_node_smoke failed (rc=${smoke.status}):\n${smokeOut}`)
  }
  const verMatch = /version=([^\s]+)/.exec(smokeOut)
  const libnodeVersion = verMatch ? verMatch[1] : ''
  if (!libnodeVersion.startsWith('libnode:')) {
    throw Error(`Refusing stub or unknown shim for real-libnode whitebox run: version='${libnodeVersion}'`)
  }
  const reportedNodeVer = libnodeVersion.slice('libnode:'.length)

  let headerNodeVersion = null
  let runtimeNodeVersion = null
  let sdkManifestCheck = null
  if (opts.libnodeDir) {
    headerNodeVersion = readHeaderNodeVersion(opts.libnodeDir)
    if (headerNodeVersion && reportedNodeVer !== headerNodeVersion) {
      throw Error(`libnode shim version mismatch: smoke reported '${libnodeVersion}' but node_version.h is '${headerNodeVersion}'`)
    }
    const nodecuteManifestPath = join(resolve(opts.libnodeDir), 'nodecute-manifest.json')
    if (existsSync(nodecuteManifestPath)) {
      const nc = JSON.parse(readFileSync(nodecuteManifestPath, 'utf8'))
      if (nc.upstream_tag && headerNodeVersion && nc.upstream_tag !== `v${headerNodeVersion}`) {
        throw Error(`nodecute-manifest.json upstream_tag '${nc.upstream_tag}' != header 'v${headerNodeVersion}'`)
      }
    }
    sdkManifestCheck = verifySdkManifest(opts.libnodeDir, { requireManifest: opts.requireSdkManifest })
  }
  if (opts.emoonBin) {
    const probe = spawnSync(resolve(opts.emoonBin), ['-p', 'process.versions.node'], {
      env: { ...process.env, ELECTRON_RUN_AS_NODE: '1' },
      encoding: 'utf8',
      timeout: 30000,
    })
    if (probe.status !== 0) {
      throw Error(`emoon ELECTRON_RUN_AS_NODE=1 version probe failed (rc=${probe.status}): ${probe.stderr}`)
    }
    runtimeNodeVersion = (probe.stdout ?? '').trim()
    if (runtimeNodeVersion !== reportedNodeVer) {
      throw Error(`runtime process.versions.node '${runtimeNodeVersion}' != shim '${reportedNodeVer}'`)
    }
  }

  const results = []
  let allOk = true
  for (const filter of opts.filters) {
    const res = spawnSync('moon', ['test', '--target', 'native', '-p', opts.pkg, '-f', filter, '-v'], {
      encoding: 'utf8',
      timeout: 180000,
    })
    const combined = `${res.stdout ?? ''}\n${res.stderr ?? ''}`
    const summary = parseMoonTestSummary(combined)
    const entry = {
      filter,
      exitCode: res.status,
      total: summary?.total ?? 0,
      passed: summary?.passed ?? 0,
      failed: summary?.failed ?? -1,
      ok: res.status === 0 && summary !== null && summary.total >= 1 && summary.passed === summary.total && summary.failed === 0,
    }
    if (!entry.ok) {
      allOk = false
      console.error(`FAIL whitebox filter='${filter}' rc=${res.status} summary=${JSON.stringify(summary)}\n${combined}`)
    } else {
      console.log(`PASS whitebox filter='${filter}' total=${entry.total} passed=${entry.passed} version=${libnodeVersion}`)
    }
    results.push(entry)
  }

  const report = {
    ok: allOk,
    libnodeVersion,
    headerNodeVersion,
    runtimeNodeVersion,
    sdkManifestCheck,
    package: opts.pkg,
    results,
  }
  if (opts.reportOut) {
    writeFileSync(resolve(opts.reportOut), JSON.stringify(report, null, 2) + '\n')
  }
  if (!allOk) {
    process.exit(1)
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  main()
}
