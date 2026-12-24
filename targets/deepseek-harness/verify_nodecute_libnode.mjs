#!/usr/bin/env node
/**
 * DeepSeek Harness Verification for `nodecute`-selectively-built static `libnode.a`
 * (including per-module Pure MoonBit replacements via `cute-moonbit-libnode`).
 */

import { execFileSync, spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { existsSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'

const REPO_ROOT = resolve(import.meta.dirname, '../..')
const args = process.argv.slice(2)

function opt(name, fallback = '') {
  const idx = args.indexOf(name)
  return idx >= 0 && idx + 1 < args.length ? args[idx + 1] : fallback
}

const libnodeDir = resolve(opt('--libnode-dir', process.env.EMOON_LIBNODE_DIR || ''))
const smokeBin = opt('--smoke', '') ? resolve(opt('--smoke')) : ''
const emoonBin = opt('--emoon', '') ? resolve(opt('--emoon')) : ''
const reportOut = opt('--report-out', '') ? resolve(opt('--report-out')) : ''

function deriveExpectedAbsent(excludedCapabilities) {
  const symbols = []
  const modules = []
  const pushUnique = (arr, value) => {
    if (!arr.includes(value)) arr.push(value)
  }
  const caps = Array.isArray(excludedCapabilities) ? excludedCapabilities : []
  if (caps.includes('wasi')) {
    pushUnique(symbols, 'uvwasi_')
    pushUnique(symbols, 'node::wasi::')
    pushUnique(modules, 'node:wasi')
  }
  if (caps.includes('sqlite')) {
    pushUnique(symbols, 'node::sqlite::')
    pushUnique(modules, 'node:sqlite')
  }
  if (caps.includes('brotli')) pushUnique(symbols, 'BrotliDecoder')
  if (caps.includes('zstd')) pushUnique(symbols, 'node::zlib::Zstd')
  if (caps.includes('inspector')) pushUnique(modules, 'node:inspector')
  if (caps.includes('ffi')) pushUnique(modules, 'node:ffi')
  return { symbols, modules }
}

let manifest
let manifestSource = 'nodecute-manifest.json'
if (!libnodeDir) {
  console.error('ERROR: --libnode-dir is required')
  process.exit(1)
}
const emoonManifestPath = join(libnodeDir, 'nodecute-manifest.json')
const sdkManifestPath = join(libnodeDir, 'sdk-manifest.json')
const buildPlanPath = join(libnodeDir, 'build-plan.json')
if (existsSync(emoonManifestPath)) {
  manifest = JSON.parse(readFileSync(emoonManifestPath, 'utf8'))
} else if (existsSync(sdkManifestPath)) {
  // A nodecute producer SDK carries sdk-manifest.json + build-plan.json and no
  // emoon-format nodecute-manifest.json. Reconstruct the same judgment inputs
  // from those verified files instead of treating the SDK as non-nodecute.
  const sdkManifest = JSON.parse(readFileSync(sdkManifestPath, 'utf8'))
  if (!existsSync(buildPlanPath)) {
    console.error(`ERROR: nodecute SDK is missing build-plan.json next to sdk-manifest.json (${libnodeDir})`)
    process.exit(1)
  }
  const planBuf = readFileSync(buildPlanPath)
  if (sdkManifest.build_plan_sha256) {
    const actual = createHash('sha256').update(planBuf).digest('hex')
    if (actual !== sdkManifest.build_plan_sha256) {
      console.error(
        `ERROR: build-plan.json sha256 ${actual} != sdk-manifest.json build_plan_sha256 ${sdkManifest.build_plan_sha256}`,
      )
      process.exit(1)
    }
  }
  const plan = JSON.parse(planBuf.toString('utf8'))
  if (!Array.isArray(plan.excluded_capabilities)) {
    console.error('ERROR: build-plan.json is missing excluded_capabilities for DSH exclusion verification')
    process.exit(1)
  }
  const derived = deriveExpectedAbsent(plan.excluded_capabilities)
  manifest = {
    profile: sdkManifest.profile,
    upstream_tag: sdkManifest.upstream_tag,
    upstream_commit: sdkManifest.upstream_commit,
    applied_patches: plan.patches ?? sdkManifest.patches ?? [],
    js2c_excludes: plan.js2c_excludes ?? [],
    moonbit_replacements: plan.moonbit_replacements ?? [],
    excluded_capabilities: plan.excluded_capabilities,
    expected_absent_symbols: derived.symbols,
    expected_absent_modules: derived.modules,
    path_replacement_provenance: null,
  }
  manifestSource = 'sdk-manifest.json+build-plan.json'
} else {
  console.error(
    `ERROR: neither nodecute-manifest.json nor sdk-manifest.json found in --libnode-dir (${libnodeDir})`,
  )
  process.exit(1)
}
const baseline = JSON.parse(readFileSync(join(REPO_ROOT, 'docs/dsh-desktop-baseline.json'), 'utf8'))
const dshBuiltins = baseline.imports?.nodeBuiltins ?? []
const extraBuiltins = ['node:https', 'node:tls', 'node:zlib']
const requiredBuiltins = [...new Set([...dshBuiltins, ...extraBuiltins])]
const moonbitReplacements = manifest.moonbit_replacements ?? []
const replacedModuleIds = moonbitReplacements.map((r) => r.module)

const report = {
  verifiedAt: new Date().toISOString(),
  target: `${baseline.pinned?.packageName}@${baseline.pinned?.packageVersion}`,
  manifest: {
    source: manifestSource,
    profile: manifest.profile,
    upstream_tag: manifest.upstream_tag,
    upstream_commit: manifest.upstream_commit,
    applied_patches: manifest.applied_patches,
    js2c_excludes_count: (manifest.js2c_excludes ?? []).length,
    moonbit_replacements: replacedModuleIds,
    path_replacement_provenance: manifest.path_replacement_provenance ?? null,
    excluded_capabilities: manifest.excluded_capabilities,
  },
  checks: {},
}

function checkSymbols(binPath, label) {
  const patterns = manifest.expected_absent_symbols ?? []
  if (patterns.length === 0) {
    return { binary: binPath, skipped: true, counts: {} }
  }
  if (!existsSync(binPath)) {
    throw new Error(`${label}: binary not found for symbol check: ${binPath}`)
  }
  let nmOut = ''
  try {
    nmOut = execFileSync('nm', ['-C', binPath], {
      encoding: 'utf8',
      maxBuffer: 128 * 1024 * 1024,
      stdio: ['ignore', 'pipe', 'pipe'],
    })
  } catch (err) {
    const detail = err?.stderr?.toString('utf8').trim() || err?.message || String(err)
    throw new Error(`${label}: nm failed while verifying absent symbols on ${binPath}: ${detail}`)
  }
  if (!nmOut.trim()) {
    throw new Error(`${label}: nm returned empty symbol table for ${binPath}`)
  }
  const counts = {}
  for (const pat of patterns) {
    let count = 0
    for (const line of nmOut.split('\n')) {
      if (line.includes(pat)) count += 1
    }
    counts[pat] = count
    if (count !== 0) {
      throw new Error(`${label}: expected 0 symbols matching '${pat}', found ${count}`)
    }
  }
  return { binary: binPath, bytes: statSync(binPath).size, counts }
}

function checkMoonBitProvenance(binPath, label) {
  if (replacedModuleIds.length === 0) {
    return { binary: binPath, skipped: true, markers: {} }
  }
  const buf = readFileSync(binPath)
  const markers = {}
  for (const modId of replacedModuleIds) {
    const marker = `nodecute:moonbit-module:${modId}`
    const found = buf.includes(Buffer.from(marker, 'utf8'))
    markers[modId] = found
    if (!found) {
      throw new Error(`${label}: missing embedded MoonBit provenance marker '${marker}' in binary`)
    }
  }
  return { binary: binPath, markers }
}

function runBuiltinsProbe(binPath, label) {
  const tmp = mkdtempSync(join(tmpdir(), 'emoon-nodecute-dsh-'))
  const probeFile = join(tmp, 'dsh-builtins-probe.mjs')
  const excludedMods = manifest.expected_absent_modules ?? []
  const excludedCaps = manifest.excluded_capabilities ?? []

  writeFileSync(
    probeFile,
    `
import assert from 'node:assert/strict'
import { createRequire } from 'node:module'
import { Worker } from 'node:worker_threads'
import { setTimeout as delay } from 'node:timers/promises'
import { createHash } from 'node:crypto'
import { execFileSync } from 'node:child_process'
import http from 'node:http'
import zlib from 'node:zlib'

const req = createRequire(import.meta.url)
const required = ${JSON.stringify(requiredBuiltins)}
const excludedMods = ${JSON.stringify(excludedMods)}
const excludedCaps = ${JSON.stringify(excludedCaps)}
const replacedModules = ${JSON.stringify(replacedModuleIds)}

// 1. Verify all DeepSeek Harness Desktop required node:* builtins import cleanly
const loaded = []
for (const mod of required) {
  const m = await import(mod)
  assert.ok(m && Object.keys(m).length > 0, 'empty builtin: ' + mod)
  loaded.push(mod)
}

// 2. Functional smoke of key DeepSeek Harness runtime subsystems
const digest = createHash('sha256').update('deepseek-harness-nodecute').digest('hex')
assert.equal(digest.length, 64)
await delay(1)

// Core zlib gzip/deflate must stay functional even when brotli/zstd are excluded
const gz = zlib.gzipSync(Buffer.from('emoon-nodecute-zlib-ok'))
assert.equal(zlib.gunzipSync(gz).toString('utf8'), 'emoon-nodecute-zlib-ok')

// Worker thread round-trip (node:worker_threads)
const workerResult = await new Promise((resolve, reject) => {
  const w = new Worker("import { parentPort } from 'node:worker_threads'; parentPort.postMessage('dsh-worker-ok')", { eval: true })
  w.on('message', resolve)
  w.on('error', reject)
})
assert.equal(workerResult, 'dsh-worker-ok')

// Local HTTP loopback round-trip (node:http)
const httpBody = await new Promise((resolve, reject) => {
  const srv = http.createServer((_req, res) => {
    res.writeHead(200, { 'content-type': 'text/plain' })
    res.end('dsh-http-ok')
  })
  srv.listen(0, '127.0.0.1', () => {
    const { port } = srv.address()
    http.get('http://127.0.0.1:' + port + '/', (res) => {
      let data = ''
      res.setEncoding('utf8')
      res.on('data', (c) => { data += c })
      res.on('end', () => { srv.close(() => resolve(data)) })
    }).on('error', (e) => srv.close(() => reject(e)))
  })
})
assert.equal(httpBody, 'dsh-http-ok')

// Subprocess smoke (node:child_process)
const echoOut = execFileSync(process.execPath, ['-e', 'console.log("dsh-child-ok")'], {
  encoding: 'utf8',
  env: { ...process.env, ELECTRON_RUN_AS_NODE: '1' },
}).trim()
assert.equal(echoOut, 'dsh-child-ok')

// 3. Verify excluded nodecute capabilities are absent at runtime
if (excludedCaps.includes('wasi')) {
  assert.equal('uvwasi' in process.versions, false, 'uvwasi must not appear in process.versions')
}
if (excludedCaps.includes('brotli')) {
  assert.equal('brotli' in process.versions, false, 'brotli must not appear in process.versions')
  assert.throws(() => zlib.brotliCompressSync(Buffer.from('x')), { code: 'ERR_BROTLI_DISABLED' })
}
if (excludedCaps.includes('zstd')) {
  assert.equal('zstd' in process.versions, false, 'zstd must not appear in process.versions')
  assert.throws(() => zlib.zstdCompressSync(Buffer.from('x')), { code: 'ERR_ZSTD_DISABLED' })
} else {
  const { promisify } = await import('node:util')
  const row = Buffer.from(JSON.stringify({ session: 'dsh' }) + String.fromCharCode(10))
  const compressed = await promisify(zlib.zstdCompress)(row, {
    params: { [zlib.constants.ZSTD_c_checksumFlag]: 1 },
  })
  assert.deepEqual(await promisify(zlib.zstdDecompress)(compressed), row)
}
const absentVerified = []
for (const mod of excludedMods) {
  let failed = false
  try {
    req(mod)
  } catch {
    failed = true
  }
  assert.equal(failed, true, 'excluded builtin should not be loadable: ' + mod)
  absentVerified.push(mod)
}

// 4. Verify Pure MoonBit replaced modules at runtime (when enabled by profile)
const moonbitVerified = []
if (replacedModules.includes('path')) {
  const pathMod = req('node:path')
  // Module identity & separators (strict: win32 must never alias posix)
  assert.notEqual(pathMod.win32, pathMod.posix, 'path.win32 must not alias path.posix')
  assert.equal(pathMod.posix.sep, '/')
  assert.equal(pathMod.posix.delimiter, ':')
  assert.equal(pathMod.win32.sep, '\\\\')
  assert.equal(pathMod.win32.delimiter, ';')
  assert.equal(pathMod.posix.win32, pathMod.win32)
  assert.equal(pathMod.win32.posix, pathMod.posix)
  // POSIX semantics
  assert.equal(pathMod.posix.join('/a', 'b', '..', 'c'), '/a/c')
  assert.equal(pathMod.posix.normalize('/a/b/../c/'), '/a/c/')
  assert.equal(pathMod.posix.parse('/home/user/dir/file.txt').base, 'file.txt')
  // Win32 absolute, drive-relative, and UNC semantics
  assert.equal(pathMod.win32.join('C:\\\\foo', 'bar'), 'C:\\\\foo\\\\bar')
  assert.equal(pathMod.win32.normalize('C:\\\\foo\\\\bar\\\\..\\\\baz'), 'C:\\\\foo\\\\baz')
  assert.equal(pathMod.win32.join('C:foo', 'bar'), 'C:foo\\\\bar')
  assert.equal(pathMod.win32.join('\\\\\\\\server\\\\share', 'dir', 'file.txt'), '\\\\\\\\server\\\\share\\\\dir\\\\file.txt')
  assert.equal(pathMod.win32.parse('C:\\\\Users\\\\dev\\\\file.txt').root, 'C:\\\\')
  moonbitVerified.push('path')
}
if (replacedModules.includes('punycode')) {
  const punycodeMod = req('node:punycode')
  assert.equal(punycodeMod.version, '2.3.1-nodecute-moonbit')
  assert.equal(punycodeMod.toASCII('日本語.jp'), 'xn--wgv71a119e.jp')
  assert.equal(punycodeMod.toUnicode('xn--wgv71a119e.jp'), '日本語.jp')
  moonbitVerified.push('punycode')
}
if (replacedModules.includes('querystring')) {
  const qsMod = req('node:querystring')
  assert.equal(qsMod.unescapeBuffer(qsMod.escape('日本語')).toString(), '日本語')
  assert.equal(qsMod.stringify({ a: '1', b: 'hello world' }), 'a=1&b=hello%20world')
  const parsed = qsMod.parse('a=1&b=hello%20world')
  assert.equal(parsed.a, '1')
  assert.equal(parsed.b, 'hello world')
  moonbitVerified.push('querystring')
}
if (replacedModules.includes('string_decoder')) {
  const { StringDecoder } = req('node:string_decoder')
  const utf8 = new StringDecoder('utf8')
  const jp = Buffer.from('日本語', 'utf8')
  const part1 = utf8.write(jp.subarray(0, 4))
  const part2 = utf8.write(jp.subarray(4)) + utf8.end()
  assert.equal(part1 + part2, '日本語')
  const trunc = new StringDecoder('utf8')
  assert.equal(trunc.write(Buffer.from([0xe3, 0x81])) + trunc.end(), '\ufffd')
  const b64 = new StringDecoder('base64')
  assert.equal(b64.write(Buffer.from('hi')) + b64.end(), 'aGk=')
  moonbitVerified.push('string_decoder')
}
// Require exact 1-to-1 match between declared replacedModules and runtime-verified modules.
assert.deepEqual(
  [...moonbitVerified].sort(),
  [...new Set(replacedModules)].sort(),
  'runtime-verified MoonBit modules must exactly match replacedModules',
)

console.log(JSON.stringify({
  ok: true,
  nodeVersion: process.version,
  loadedBuiltinsCount: loaded.length,
  absentModulesVerified: absentVerified,
  moonbitModulesVerified: moonbitVerified,
  workerResult,
  httpBody,
  echoOut,
}))
`,
  )

  const res = spawnSync(binPath, [probeFile], {
    cwd: tmp,
    env: { ...process.env, ELECTRON_RUN_AS_NODE: '1' },
    encoding: 'utf8',
    timeout: 30000,
  })
  rmSync(tmp, { recursive: true, force: true })
  if (res.status !== 0) {
    throw new Error(`${label} builtins probe failed (rc=${res.status}):\nstdout=${res.stdout}\nstderr=${res.stderr}`)
  }
  const lines = res.stdout.trim().split('\n')
  return JSON.parse(lines[lines.length - 1])
}

try {
  if (smokeBin && existsSync(smokeBin)) {
    const smokeOut = execFileSync(smokeBin, [], { encoding: 'utf8' })
    const expectedTag = `nodecute_profile=${manifest.profile}`
    if (!smokeOut.includes(expectedTag)) {
      throw new Error(`smoke binary output missing '${expectedTag}':\n${smokeOut}`)
    }
    report.checks.smokeSymbols = checkSymbols(smokeBin, 'emoon_node_smoke')
    report.checks.smokeMoonBitProvenance = checkMoonBitProvenance(smokeBin, 'emoon_node_smoke')
    report.checks.smokeBuiltins = runBuiltinsProbe(smokeBin, 'emoon_node_smoke')
    const ipcOut = execFileSync(process.execPath, [join(REPO_ROOT, 'targets/deepseek-harness/gate2_host_ipc.mjs'), smokeBin], {
      encoding: 'utf8',
    })
    report.checks.smokeGate2Ipc = ipcOut.trim()
  }

  if (emoonBin && existsSync(emoonBin)) {
    report.checks.emoonSymbols = checkSymbols(emoonBin, 'emoon.exe')
    report.checks.emoonMoonBitProvenance = checkMoonBitProvenance(emoonBin, 'emoon.exe')
    report.checks.emoonBuiltins = runBuiltinsProbe(emoonBin, 'emoon.exe')
    const ipcOut = execFileSync(process.execPath, [join(REPO_ROOT, 'targets/deepseek-harness/gate2_host_ipc.mjs'), emoonBin], {
      encoding: 'utf8',
    })
    report.checks.emoonGate2Ipc = ipcOut.trim()
  }

  const auditOut = execFileSync(process.execPath, [join(REPO_ROOT, 'targets/deepseek-harness/audit_api_coverage.mjs')], {
    encoding: 'utf8',
  })
  report.checks.electronApiAudit = auditOut.includes('runtimeCoveragePct') ? 'PASS' : auditOut.trim()

  const jsonReport = JSON.stringify(report, null, 2)
  if (reportOut) {
    writeFileSync(reportOut, jsonReport + '\n')
  }
  console.log('DeepSeek Harness x nodecute Verification PASS:')
  console.log(jsonReport)
} catch (err) {
  console.error('DeepSeek Harness x nodecute Verification FAIL:', err.message)
  process.exit(1)
}
