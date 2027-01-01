#!/usr/bin/env node
// Prohibited-dependency audit for standalone `emoon-heme-standalone.exe` (E3).
// Inspects ldd, readelf -d, nm/readelf symbols, and strings to verify zero
// libnode / V8 / QuickJS / external JS runtime linkage.
// Supports `--expect-prohibited` (positive control against default libnode
// binary) to prove the detector triggers on V8/libnode builds.
import assert from 'node:assert/strict'
import { spawn, spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { existsSync, mkdirSync, readFileSync, statSync, writeFileSync } from 'node:fs'
import { dirname, resolve } from 'node:path'
import { createInterface } from 'node:readline'

const args = process.argv.slice(2)
function opt(name, fallback = '') {
  const i = args.indexOf(name)
  return i >= 0 && i + 1 < args.length ? args[i + 1] : fallback
}
const hasFlag = (name) => args.includes(name)

const binary = resolve(opt('--binary', ''))
const outPath = opt('--out', '')
const expectProhibited = hasFlag('--expect-prohibited')

assert.ok(binary && existsSync(binary), `binary not found: ${binary}`)

const buf = readFileSync(binary)
const sizeBytes = statSync(binary).size
const sha256 = createHash('sha256').update(buf).digest('hex')

function runCmd(cmd, argv) {
  const r = spawnSync(cmd, argv, { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 })
  return { status: r.status, stdout: r.stdout ?? '', stderr: r.stderr ?? '' }
}

const isDarwin = process.platform === 'darwin'
const neededLibs = []
let lddLines = []
if (isDarwin) {
  const otool = runCmd('otool', ['-L', binary])
  assert.equal(otool.status, 0, `otool -L failed: ${otool.stderr}`)
  lddLines = otool.stdout
    .split('\n')
    .slice(1)
    .map((l) => l.trim())
    .filter(Boolean)
  for (const line of lddLines) {
    const lib = line.split(/\s+/)[0]
    if (lib) neededLibs.push(lib)
  }
} else {
  const ldd = runCmd('ldd', [binary])
  assert.equal(ldd.status, 0, `ldd failed: ${ldd.stderr}`)
  lddLines = ldd.stdout.split('\n').map((l) => l.trim()).filter(Boolean)

  const readelfDyn = runCmd('readelf', ['-d', binary])
  assert.equal(readelfDyn.status, 0, `readelf -d failed: ${readelfDyn.stderr}`)
  for (const line of readelfDyn.stdout.split('\n')) {
    const m = /\(NEEDED\).*\[([^\]]+)\]/.exec(line)
    if (m) neededLibs.push(m[1])
  }
}

const PROHIBITED_LIB_RE = /libnode|libv8|libquickjs|libjs|libjavascriptcore|electron|chromium|webkit/i
const prohibitedLdd = lddLines.filter((l) => PROHIBITED_LIB_RE.test(l))
const prohibitedNeeded = neededLibs.filter((l) => PROHIBITED_LIB_RE.test(l))

const PROHIBITED_PATTERNS = [
  { id: 'v8_isolate', re: /v8::Isolate/ },
  { id: 'v8_context_new', re: /v8::Context::New/ },
  { id: 'node_start', re: /node::Start/ },
  { id: 'node_init_once', re: /node::InitializeOncePerProcess/ },
  { id: 'node_environment', re: /node::CreateEnvironment/ },
  { id: 'libnode_so', re: /libnode\.so/ },
  { id: 'libv8_so', re: /libv8\.so/ },
  { id: 'quickjs_new_runtime', re: /JS_NewRuntime/ },
  { id: 'libquickjs', re: /libquickjs/i },
  { id: 'libnode_version_marker', re: /libnode:\d+\.\d+/ },
]

// Inspect symbol table (dynamic + static if unstripped) and strings.
let symText = ''
if (isDarwin) {
  const nmOut = runCmd('nm', ['-g', binary])
  const nmUOut = runCmd('nm', ['-u', binary])
  assert.notEqual(nmUOut.status, null, `nm -u failed to execute: ${nmUOut.stderr}`)
  symText = `${nmOut.stdout}\n${nmUOut.stdout}`
} else {
  const nmOut = runCmd('nm', ['-C', binary])
  const nmDynOut = runCmd('nm', ['-D', '-C', binary])
  assert.equal(nmDynOut.status, 0, `nm -D -C failed: ${nmDynOut.stderr}`)
  assert.notEqual(nmOut.status, null, `nm -C failed to execute: ${nmOut.stderr}`)
  symText = `${nmOut.stdout}\n${nmDynOut.stdout}`
}
const symbolFindings = {}
const stringFindings = {}
for (const { id, re } of PROHIBITED_PATTERNS) {
  let symHits = 0
  for (const line of symText.split('\n')) {
    if (re.test(line)) symHits++
  }
  if (symHits > 0) symbolFindings[id] = symHits
}

// Packed single binaries can contain hundreds of megabytes of application
// strings. Stream `strings` instead of buffering its entire stdout.
const stringsProc = spawn('strings', ['-n', '6', binary], { stdio: ['ignore', 'pipe', 'pipe'] })
let stringsStderr = ''
stringsProc.stderr.setEncoding('utf8')
stringsProc.stderr.on('data', (chunk) => { stringsStderr += chunk })
const stringsExit = new Promise((resolveExit) => {
  stringsProc.on('error', (err) => resolveExit({ status: null, error: err }))
  stringsProc.on('close', (status) => resolveExit({ status }))
})
const stringLines = createInterface({ input: stringsProc.stdout, crlfDelay: Infinity })
for await (const line of stringLines) {
  for (const { id, re } of PROHIBITED_PATTERNS) {
    if (re.test(line)) stringFindings[id] = (stringFindings[id] ?? 0) + 1
  }
}
const stringsResult = await stringsExit
assert.equal(stringsResult.status, 0, `strings failed: ${stringsStderr || stringsResult.error?.message || ''}`)

const totalFindings =
  prohibitedLdd.length +
  prohibitedNeeded.length +
  Object.keys(symbolFindings).length +
  Object.keys(stringFindings).length

const report = {
  mode: expectProhibited ? 'positive-control' : 'standalone-audit',
  binary,
  sha256,
  sizeBytes,
  sizeMiB: Number((sizeBytes / (1024 * 1024)).toFixed(2)),
  neededLibs,
  prohibitedLdd,
  prohibitedNeeded,
  symbolFindings,
  stringFindings,
  totalFindingCategories: totalFindings,
  passed: expectProhibited ? totalFindings > 0 : totalFindings === 0,
}

if (outPath) {
  mkdirSync(dirname(resolve(outPath)), { recursive: true })
  writeFileSync(resolve(outPath), JSON.stringify(report, null, 2) + '\n')
}
console.log(JSON.stringify(report, null, 2))

if (expectProhibited) {
  assert.ok(
    totalFindings > 0,
    `positive control failed: expected prohibited libnode/V8 symbols or strings in ${binary}`,
  )
} else {
  assert.equal(
    totalFindings,
    0,
    `prohibited JS engine dependency detected in standalone binary:\n${JSON.stringify(report, null, 2)}`,
  )
}
