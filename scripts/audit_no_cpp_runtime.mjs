#!/usr/bin/env node
// Zero-C++-runtime dependency audit for `libemoon_unpack.a` and standalone/packed
// `emoon` binaries on Linux (readelf -d + nm) and macOS (otool -L + nm).
// Supports `--expect-cpp` positive control (e.g. against C++ `emoon-pack`) to
// prove the detector triggers on C++ binaries.
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { existsSync, mkdirSync, readFileSync, statSync, writeFileSync } from 'node:fs'
import { dirname, resolve } from 'node:path'

const args = process.argv.slice(2)
function opt(name, fallback = '') {
  const i = args.indexOf(name)
  return i >= 0 && i + 1 < args.length ? args[i + 1] : fallback
}
const hasFlag = (name) => args.includes(name)

const binaryArg = opt('--binary', '')
const archiveArg = opt('--archive', '')
const outPath = opt('--out', '')
const expectCpp = hasFlag('--expect-cpp')

assert.ok(
  Boolean(binaryArg) !== Boolean(archiveArg),
  'specify exactly one of --binary <path> or --archive <path>',
)

const targetPath = resolve(binaryArg || archiveArg)
const targetKind = archiveArg ? 'archive' : 'binary'
assert.ok(existsSync(targetPath), `${targetKind} not found: ${targetPath}`)

const buf = readFileSync(targetPath)
const sizeBytes = statSync(targetPath).size
const sha256 = createHash('sha256').update(buf).digest('hex')

function runCmd(cmd, argv) {
  const r = spawnSync(cmd, argv, { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 })
  return { status: r.status, stdout: r.stdout ?? '', stderr: r.stderr ?? '' }
}

const isDarwin = process.platform === 'darwin'
const PROHIBITED_LIB_RE = /libstdc\+\+|libc\+\+\.1|libc\+\+\.so|libc\+\+abi/i

const neededLibs = []
let symText = ''

if (targetKind === 'archive') {
  const nmOut = runCmd('nm', [targetPath])
  assert.equal(nmOut.status, 0, `nm failed on archive: ${nmOut.stderr}`)
  symText = nmOut.stdout
} else if (isDarwin) {
  const otool = runCmd('otool', ['-L', targetPath])
  assert.equal(otool.status, 0, `otool -L failed: ${otool.stderr}`)
  const lines = otool.stdout
    .split('\n')
    .slice(1)
    .map((l) => l.trim())
    .filter(Boolean)
  for (const line of lines) {
    const lib = line.split(/\s+/)[0]
    if (lib) neededLibs.push(lib)
  }
  const nmOut = runCmd('nm', ['-g', targetPath])
  const nmUOut = runCmd('nm', ['-u', targetPath])
  assert.notEqual(nmUOut.status, null, `nm -u failed to execute: ${nmUOut.stderr}`)
  symText = `${nmOut.stdout}\n${nmUOut.stdout}`
} else {
  const readelfDyn = runCmd('readelf', ['-d', targetPath])
  assert.equal(readelfDyn.status, 0, `readelf -d failed: ${readelfDyn.stderr}`)
  for (const line of readelfDyn.stdout.split('\n')) {
    const m = /\(NEEDED\).*\[([^\]]+)\]/.exec(line)
    if (m) neededLibs.push(m[1])
  }
  const nmOut = runCmd('nm', [targetPath])
  const nmDynOut = runCmd('nm', ['-D', targetPath])
  assert.equal(nmDynOut.status, 0, `nm -D failed: ${nmDynOut.stderr}`)
  assert.notEqual(nmOut.status, null, `nm failed to execute: ${nmOut.stderr}`)
  symText = `${nmOut.stdout}\n${nmDynOut.stdout}`
}

const prohibitedNeeded = neededLibs.filter((lib) => PROHIBITED_LIB_RE.test(lib))

function extractSymbolName(line) {
  const trimmed = line.trim()
  if (!trimmed || trimmed.endsWith(':')) return ''
  const parts = trimmed.split(/\s+/)
  return parts[parts.length - 1] || ''
}

const PROHIBITED_SYMBOL_PATTERNS = [
  { id: 'gxx_personality_v0', re: /^_?__gxx_personality_v0(?:@|$)/ },
  { id: 'cxa_throw', re: /^_?__cxa_throw(?:@|$)/ },
  { id: 'cxa_begin_catch', re: /^_?__cxa_begin_catch(?:@|$)/ },
  { id: 'cxa_allocate_exception', re: /^_?__cxa_allocate_exception(?:@|$)/ },
  { id: 'std_mangled', re: /^_?_ZSt[0-9A-Za-z_]+/ },
  { id: 'cxx_operator_new_delete', re: /^_?_Zn[wa][mj](?:@|$)|^_?_ZdlPv(?:@|$)|^_?_ZdaPv(?:@|$)/ },
  { id: 'emoon_packed_cpp_ns', re: /^_?_ZN5emoon6packed/ },
]
if (targetKind === 'archive') {
  PROHIBITED_SYMBOL_PATTERNS.push({
    id: 'itanium_cpp_mangled',
    re: /^_?_Z[A-Z0-9_]+/,
  })
}

// Upstream MoonBit native runtime (`libmoonbitrun`) emits these two
// standalone stubs/weak refs even when zero C++ code or libstdc++/libc++ is
// linked (verified on both Linux and macOS arm64). They are excluded only on
// final `binary` targets (never on `libemoon_unpack.a` archives) and are
// always recorded transparently in `report.knownToolchainSymbols`.
const KNOWN_MOONBIT_TOOLCHAIN_SYMBOLS = new Set([
  '_ZSt21__glibcxx_assert_failPKciS0_S0_',
  '__ZSt21__glibcxx_assert_failPKciS0_S0_',
  '_ZSt15get_new_handlerv',
  '__ZSt15get_new_handlerv',
])

const symbolFindings = {}
const symbolSamples = {}
const knownToolchainSymbols = new Set()
const symLines = symText.split('\n')
for (const { id, re } of PROHIBITED_SYMBOL_PATTERNS) {
  let hits = 0
  const samples = []
  for (const line of symLines) {
    const sym = extractSymbolName(line)
    if (sym && re.test(sym)) {
      if (targetKind === 'binary' && KNOWN_MOONBIT_TOOLCHAIN_SYMBOLS.has(sym)) {
        knownToolchainSymbols.add(sym)
        continue
      }
      hits++
      if (samples.length < 10) samples.push(sym)
    }
  }
  if (hits > 0) {
    symbolFindings[id] = hits
    symbolSamples[id] = samples
  }
}

const totalFindings = prohibitedNeeded.length + Object.keys(symbolFindings).length

const report = {
  mode: expectCpp ? 'positive-control' : 'zero-cpp-runtime-audit',
  platform: process.platform,
  targetKind,
  target: targetPath,
  sha256,
  sizeBytes,
  neededLibs,
  prohibitedNeeded,
  symbolFindings,
  symbolSamples,
  knownToolchainSymbols: [...knownToolchainSymbols].sort(),
  totalFindingCategories: totalFindings,
  passed: expectCpp ? totalFindings > 0 : totalFindings === 0,
}

if (outPath) {
  mkdirSync(dirname(resolve(outPath)), { recursive: true })
  writeFileSync(resolve(outPath), JSON.stringify(report, null, 2) + '\n')
}
console.log(JSON.stringify(report, null, 2))

if (expectCpp) {
  assert.ok(
    totalFindings > 0,
    `positive control failed: expected C++ symbols or runtime libs in ${targetPath}`,
  )
} else {
  assert.equal(
    totalFindings,
    0,
    `prohibited C++ runtime dependency detected in ${targetKind}:\n${JSON.stringify(report, null, 2)}`,
  )
}
