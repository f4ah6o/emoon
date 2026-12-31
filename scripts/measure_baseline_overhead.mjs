#!/usr/bin/env node
// Captures PR 0 baseline environment, repository SHAs, binary metadata,
// and measurement harness overhead (clock probe, /proc VmRSS poll, spawn floor,
// and emoon --self-test / ELECTRON_RUN_AS_NODE=1 baseline latencies).
import assert from 'node:assert/strict'
import { execFileSync, spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { existsSync, mkdirSync, readFileSync, statSync, writeFileSync } from 'node:fs'
import os from 'node:os'
import { dirname, resolve } from 'node:path'

const args = process.argv.slice(2)
function opt(name, fallback = '') {
  const i = args.indexOf(name)
  return i >= 0 && i + 1 < args.length ? args[i + 1] : fallback
}

const binary = resolve(opt('--binary', '_build/native/release/build/f4ah6o/emoon/cmd/emoon/emoon.exe'))
const outPath = opt('--out', '')
assert.ok(existsSync(binary), `binary not found: ${binary}`)

function tryCmd(cmd, argv, cwd = '.') {
  const r = spawnSync(cmd, argv, { cwd, encoding: 'utf8' })
  if (r.status !== 0) return null
  return (r.stdout ?? '').trim()
}

function stats(samples) {
  assert.ok(samples.length > 0, 'empty sample array')
  const sorted = [...samples].sort((a, b) => a - b)
  const n = sorted.length
  const pct = (p) => {
    const idx = Math.min(n - 1, Math.max(0, Math.ceil((p / 100) * n) - 1))
    return Number(sorted[idx].toFixed(4))
  }
  const sum = sorted.reduce((acc, v) => acc + v, 0)
  return {
    n,
    min: Number(sorted[0].toFixed(4)),
    p50: pct(50),
    mean: Number((sum / n).toFixed(4)),
    p95: pct(95),
    max: Number(sorted[n - 1].toFixed(4)),
    spread: Number((sorted[n - 1] - sorted[0]).toFixed(4)),
  }
}

// 1. Monotonic clock probe overhead (ns)
const clockSamplesNs = []
for (let i = 0; i < 200; i++) {
  const t0 = process.hrtime.bigint()
  const t1 = process.hrtime.bigint()
  clockSamplesNs.push(Number(t1 - t0))
}

// 2. Out-of-process /proc/<pid>/status VmRSS read overhead (us)
let procStatusOverheadUs = null
if (process.platform === 'linux' && existsSync(`/proc/${process.pid}/status`)) {
  const procSamplesUs = []
  for (let i = 0; i < 200; i++) {
    const t0 = process.hrtime.bigint()
    const raw = readFileSync(`/proc/${process.pid}/status`, 'utf8')
    const m = /^VmRSS:\s+(\d+)\s+kB$/m.exec(raw)
    assert.ok(m, 'failed to parse VmRSS from /proc/self/status')
    const t1 = process.hrtime.bigint()
    procSamplesUs.push(Number(t1 - t0) / 1000)
  }
  procStatusOverheadUs = stats(procSamplesUs)
}

// 3. No-op subprocess spawn floor (/bin/true, ms)
const spawnFloorMs = []
const trueBin = existsSync('/bin/true') ? '/bin/true' : '/usr/bin/true'
for (let i = 0; i < 30; i++) {
  const t0 = process.hrtime.bigint()
  const r = spawnSync(trueBin, [], { stdio: 'ignore' })
  const t1 = process.hrtime.bigint()
  assert.equal(r.status, 0, `${trueBin} failed`)
  spawnFloorMs.push(Number(t1 - t0) / 1e6)
}

// 4. emoon --self-test baseline (ms, n=10)
const selfTestMs = []
for (let i = 0; i < 10; i++) {
  const t0 = process.hrtime.bigint()
  const r = spawnSync(binary, ['--self-test'], { stdio: 'pipe', encoding: 'utf8' })
  const t1 = process.hrtime.bigint()
  assert.equal(r.status, 0, `emoon --self-test failed: ${r.stderr}`)
  selfTestMs.push(Number(t1 - t0) / 1e6)
}

// 5. ELECTRON_RUN_AS_NODE=1 emoon -e 'process.exit(0)' baseline (ms, n=10)
const runAsNodeMs = []
for (let i = 0; i < 10; i++) {
  const t0 = process.hrtime.bigint()
  const r = spawnSync(binary, ['-e', 'process.exit(0)'], {
    env: { ...process.env, ELECTRON_RUN_AS_NODE: '1' },
    stdio: 'pipe',
    encoding: 'utf8',
  })
  const t1 = process.hrtime.bigint()
  assert.equal(r.status, 0, `ELECTRON_RUN_AS_NODE=1 failed: ${r.stderr}`)
  runAsNodeMs.push(Number(t1 - t0) / 1e6)
}

const binBuf = readFileSync(binary)
const report = {
  schemaVersion: 1,
  timestampUtc: new Date().toISOString(),
  environment: {
    platform: process.platform,
    arch: process.arch,
    release: os.release(),
    cpus: os.cpus().length,
    cpuModel: os.cpus()[0]?.model ?? 'unknown',
    totalMemMiB: Math.round(os.totalmem() / (1024 * 1024)),
    nodeVersion: process.version,
    moonVersion: tryCmd('moon', ['version']),
    ccVersion: tryCmd('cc', ['--version'])?.split('\n')[0] ?? null,
  },
  gitShas: {
    emoon: tryCmd('git', ['rev-parse', 'HEAD'], '.'),
    heme: existsSync('../heme') ? tryCmd('git', ['rev-parse', 'HEAD'], '../heme') : null,
    gpui: existsSync('../gpui.mbt') ? tryCmd('git', ['rev-parse', 'HEAD'], '../gpui.mbt') : null,
  },
  binary: {
    path: binary,
    sizeBytes: statSync(binary).size,
    sizeMiB: Number((statSync(binary).size / (1024 * 1024)).toFixed(2)),
    sha256: createHash('sha256').update(binBuf).digest('hex'),
  },
  harnessOverhead: {
    monotonicClockProbeNs: stats(clockSamplesNs),
    procStatusVmRssReadUs: procStatusOverheadUs,
    noopSubprocessSpawnFloorMs: stats(spawnFloorMs),
  },
  baselineTimingsMs: {
    emoonSelfTest: stats(selfTestMs),
    electronRunAsNodeExit0: stats(runAsNodeMs),
  },
}

if (outPath) {
  mkdirSync(dirname(resolve(outPath)), { recursive: true })
  writeFileSync(resolve(outPath), JSON.stringify(report, null, 2) + '\n', 'utf8')
}
console.log(JSON.stringify(report, null, 2))
