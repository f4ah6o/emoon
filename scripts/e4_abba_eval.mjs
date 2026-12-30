#!/usr/bin/env node
// Phase E4 paired ABBA evaluation harness:
// Compares default `libnode` (A) vs standalone Pure MoonBit `heme` (B) on the
// same Linux x86_64 runner across:
//   1. Binary size & dynamic library footprint
//   2. Paired ABBA performance benchmark (default 10 blocks = 20 samples/backend)
//      with launch-to-window, launch-to-first-frame, click-to-IPC-render,
//      quit-to-exit, total lifecycle, and Linux /proc/<pid>/status VmHWM peak RSS
//   3. 5 consecutive functional runs on both e0-vertical and unmodified
//      electron/minimal-repro
//   4. 100x reload+IPC stability & RSS growth leak check on both backends
import assert from 'node:assert/strict'
import { spawn, spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { appendFileSync, existsSync, mkdirSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs'
import os from 'node:os'
import { join, resolve } from 'node:path'
import { performance } from 'node:perf_hooks'

const ROOT = resolve(import.meta.dirname, '..')
const args = process.argv.slice(2)
function opt(name, fallback = '') {
  const i = args.indexOf(name)
  return i >= 0 && i + 1 < args.length ? args[i + 1] : fallback
}

const libnodeBin = resolve(opt('--libnode-bin', join(ROOT, '_build/native/release/build/cmd/emoon/emoon.exe')))
const hemeBin = resolve(opt('--heme-bin', '/tmp/emoon-heme-standalone/emoon-heme-standalone.exe'))
const smokeBin = resolve(opt('--smoke', join(ROOT, 'native/libnode_shim/build/emoon_node_smoke')))
const thirdPartyDir = resolve(opt('--third-party-dir', '/tmp/third-party-minimal-repro'))
const expectedThirdPartyCommit = opt('--expected-third-party-commit', '')
const abbaBlocks = Number(opt('--abba-blocks', '10'))
const functionalRuns = Number(opt('--functional-runs', '5'))
const leakCycles = Number(opt('--leak-cycles', '100'))
const maxHemeRssGrowthPerCycleKb = Number(opt('--max-heme-rss-growth-per-cycle-kb', '250'))
const outDir = resolve(opt('--out', join(ROOT, '_work/e4-abba-eval')))

const verticalFixture = join(ROOT, 'tests/fixtures/app-dir-e0-vertical')
const leakFixture = join(ROOT, 'tests/fixtures/app-dir-e4-leak')

assert.ok(existsSync(libnodeBin), `libnode binary missing: ${libnodeBin}`)
assert.ok(existsSync(hemeBin), `heme standalone binary missing: ${hemeBin}`)
assert.ok(existsSync(smokeBin), `emoon_node_smoke missing: ${smokeBin}`)
assert.ok(existsSync(join(verticalFixture, 'package.json')), `vertical fixture missing: ${verticalFixture}`)
assert.ok(existsSync(join(leakFixture, 'package.json')), `leak fixture missing: ${leakFixture}`)
assert.ok(existsSync(join(thirdPartyDir, 'package.json')), `third-party app missing: ${thirdPartyDir}`)
assert.ok(Number.isInteger(abbaBlocks) && abbaBlocks >= 1, `invalid --abba-blocks: ${abbaBlocks}`)
assert.ok(Number.isInteger(functionalRuns) && functionalRuns >= 1, `invalid --functional-runs: ${functionalRuns}`)
assert.ok(Number.isInteger(leakCycles) && leakCycles >= 10, `invalid --leak-cycles: ${leakCycles}`)
assert.ok(Number.isFinite(maxHemeRssGrowthPerCycleKb) && maxHemeRssGrowthPerCycleKb > 0, `invalid --max-heme-rss-growth-per-cycle-kb: ${maxHemeRssGrowthPerCycleKb}`)
if (process.platform !== 'linux' || !process.env.DISPLAY) {
  throw Error('requires Linux X11 DISPLAY')
}

const smokeOut = spawnSync(smokeBin, [], { encoding: 'utf8' })
assert.equal(smokeOut.status, 0, `emoon_node_smoke failed: ${smokeOut.stderr}`)
const smokeText = `${smokeOut.stdout}\n${smokeOut.stderr}`.trim()
assert.match(smokeText, /version=libnode:/, `refusing stub shim: ${smokeText}`)

function inspectBinary(binPath) {
  const bytes = readFileSync(binPath)
  const sha256 = createHash('sha256').update(bytes).digest('hex')
  const sizeBytes = statSync(binPath).size
  const readelf = spawnSync('readelf', ['-d', binPath], { encoding: 'utf8' })
  assert.equal(readelf.status, 0, `readelf failed: ${readelf.stderr}`)
  const needed = [...readelf.stdout.matchAll(/\(NEEDED\)\s+Shared library:\s+\[([^\]]+)\]/g)].map((m) => m[1])
  return {
    path: binPath,
    sha256,
    sizeBytes,
    sizeMiB: Number((sizeBytes / (1024 * 1024)).toFixed(2)),
    neededLibsCount: needed.length,
    neededLibs: needed,
  }
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
const round2 = (n) => Number(n.toFixed(2))

function readProcMemoryKb(pid) {
  try {
    const status = readFileSync(`/proc/${pid}/status`, 'utf8')
    const rss = Number(/^VmRSS:\s+(\d+)\s+kB/m.exec(status)?.[1] ?? 0)
    const hwm = Number(/^VmHWM:\s+(\d+)\s+kB/m.exec(status)?.[1] ?? 0)
    return { vmRssKb: rss, vmHwmKb: hwm }
  } catch {
    return null
  }
}

async function waitFor(fn, timeoutMs = 20000, intervalMs = 25, label = 'condition') {
  const deadline = Date.now() + timeoutMs
  while (Date.now() < deadline) {
    const value = await fn()
    if (value) return value
    await sleep(intervalMs)
  }
  throw Error(`timeout waiting for ${label}`)
}

function parseXwdPixel(path, x, y) {
  const buf = readFileSync(path)
  const be = (off) => buf.readUInt32BE(off)
  const bpl = be(48), ncolors = be(76)
  const off = be(0) + ncolors * 12
  const s = off + y * bpl + x * 4
  return `${buf[s + 2]},${buf[s + 1]},${buf[s]}`
}

function findVisibleWindow(pid, title) {
  const r = spawnSync('xdotool', ['search', '--onlyvisible', '--pid', String(pid), '--name', `^${title}$`], { encoding: 'utf8' })
  if (r.status !== 0) return null
  const id = r.stdout.trim().split(/\s+/).filter(Boolean)[0]
  if (!id) return null
  const info = spawnSync('xwininfo', ['-id', id], { encoding: 'utf8' })
  const width = Number(/Width:\s+(\d+)/.exec(info.stdout)?.[1])
  const height = Number(/Height:\s+(\d+)/.exec(info.stdout)?.[1])
  return { id, width, height }
}

async function clickOnce(win, x, y) {
  for (let attempt = 0; attempt < 12; attempt++) {
    spawnSync('xdotool', ['windowactivate', '--sync', String(win)], { encoding: 'utf8', timeout: 1500 })
    spawnSync('xdotool', ['windowraise', String(win)], { encoding: 'utf8' })
    spawnSync('xdotool', ['windowfocus', '--sync', String(win)], { encoding: 'utf8', timeout: 1500 })
    if ((spawnSync('xdotool', ['getwindowfocus'], { encoding: 'utf8' }).stdout ?? '').trim() !== String(win)) {
      await sleep(50)
      continue
    }
    spawnSync('xdotool', ['mousemove', '--window', String(win), String(x), String(y)], { encoding: 'utf8' })
    const loc = spawnSync('xdotool', ['getmouselocation', '--shell'], { encoding: 'utf8' }).stdout ?? ''
    const under = /WINDOW=(\d+)/.exec(loc)?.[1]
    if (under !== String(win)) {
      await sleep(50)
      continue
    }
    const click = spawnSync('xdotool', ['click', '1'], { encoding: 'utf8' })
    assert.equal(click.status, 0, click.stderr)
    return
  }
  throw Error(`could not click window ${win}`)
}

async function runVerticalSample(backend, binary, sampleDir) {
  const home = join(sampleDir, 'home')
  const tmp = join(sampleDir, 'tmp')
  const userdata = join(sampleDir, 'userdata')
  for (const dir of [sampleDir, home, tmp, userdata]) mkdirSync(dir, { recursive: true })
  const xwdBefore = join(sampleDir, 'before.xwd')
  const xwdAfter = join(sampleDir, 'after.xwd')

  const stdbuf = existsSync('/usr/bin/stdbuf')
  const t0 = performance.now()
  const child = spawn(
    stdbuf ? '/usr/bin/stdbuf' : binary,
    stdbuf ? ['-oL', '-eL', binary, '--app-dir', verticalFixture] : ['--app-dir', verticalFixture],
    {
      cwd: home,
      env: {
        PATH: '/usr/bin:/bin',
        HOME: home,
        TMPDIR: tmp,
        LANG: 'C.UTF-8',
        DISPLAY: process.env.DISPLAY,
        XAUTHORITY: process.env.XAUTHORITY,
        EMOON_USER_DATA_DIR: userdata,
      },
      stdio: ['ignore', 'pipe', 'pipe'],
    },
  )
  let stdout = '', stderr = ''
  child.stdout.on('data', (chunk) => { stdout += chunk })
  child.stderr.on('data', (chunk) => { stderr += chunk })
  let exited = null
  let tExit = 0
  child.once('exit', (code, signal) => {
    tExit = performance.now()
    exited = { code, signal }
  })

  try {
    const win = await waitFor(() => {
      const w = findVisibleWindow(child.pid, 'emoon E0 Vertical')
      return w && w.width === 420 && w.height === 240 ? w : null
    }, 30000, 20, `${backend} window`)
    const tWin = performance.now()

    await waitFor(() => {
      const r = spawnSync('xwd', ['-silent', '-id', String(win.id), '-out', xwdBefore], { encoding: 'utf8' })
      if (r.status !== 0) return false
      return parseXwdPixel(xwdBefore, 400, 15) === '22,27,34'
    }, 15000, 25, `${backend} initial frame`)
    const tFirstFrame = performance.now()

    const tClickStart = performance.now()
    await clickOnce(win.id, 100, 70)
    await waitFor(() => {
      const r = spawnSync('xwd', ['-silent', '-id', String(win.id), '-out', xwdAfter], { encoding: 'utf8' })
      if (r.status !== 0) return false
      return parseXwdPixel(xwdAfter, 400, 15) === '130,80,223'
    }, 15000, 25, `${backend} post-IPC frame`)
    const tIpcRender = performance.now()

    const mem = readProcMemoryKb(child.pid)
    assert.ok(mem && mem.vmHwmKb > 0, `failed to sample /proc/${child.pid}/status for ${backend}`)

    const tQuitStart = performance.now()
    await clickOnce(win.id, 100, 120)
    await waitFor(() => exited !== null, 15000, 20, `${backend} clean exit`)
    assert.equal(exited.code, 0, `${backend} expected exit 0, got ${JSON.stringify(exited)}\n${stdout}\n${stderr}`)
    assert.equal(exited.signal, null, `${backend} expected null signal`)

    if (backend === 'heme') {
      const log = `${stdout}\n${stderr}`
      assert.match(log, /emoon: main_backend backend=heme libnode=false v8_main_contexts=0(?:\s|$)/)
      assert.match(log, /emoon: preload_backend id=1 backend=heme v8_preload_contexts=0(?:\s|$)/)
      assert.match(log, /emoon: renderer_backend id=1 backend=heme v8_renderer_contexts=0(?:\s|$)/)
    }

    return {
      backend,
      launchToWindowMs: round2(tWin - t0),
      launchToFirstFrameMs: round2(tFirstFrame - t0),
      clickToIpcRenderMs: round2(tIpcRender - tClickStart),
      quitToExitMs: round2(tExit - tQuitStart),
      totalLifecycleMs: round2(tExit - t0),
      vmRssKb: mem.vmRssKb,
      peakRssKb: mem.vmHwmKb,
    }
  } catch (err) {
    if (exited === null) {
      try { child.kill('SIGTERM') } catch {}
      await sleep(300)
      if (exited === null) {
        try { child.kill('SIGKILL') } catch {}
      }
    }
    throw err
  } finally {
    rmSync(xwdBefore, { force: true })
    rmSync(xwdAfter, { force: true })
  }
}

function summarizeMetric(values) {
  const sorted = [...values].sort((a, b) => a - b)
  const n = sorted.length
  const mid = Math.floor(n / 2)
  const p50 = n % 2 === 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2
  const p95Idx = Math.min(n - 1, Math.ceil(n * 0.95) - 1)
  const mean = sorted.reduce((a, b) => a + b, 0) / n
  return {
    n,
    min: round2(sorted[0]),
    p50: round2(p50),
    mean: round2(mean),
    p95: round2(sorted[p95Idx]),
    max: round2(sorted[n - 1]),
  }
}

async function runLeakCheck(backend, binary, leakDir) {
  const home = join(leakDir, 'home')
  const tmp = join(leakDir, 'tmp')
  const userdata = join(leakDir, 'userdata')
  for (const dir of [leakDir, home, tmp, userdata]) mkdirSync(dir, { recursive: true })
  const stdoutLog = join(leakDir, 'stdout.log')
  const stderrLog = join(leakDir, 'stderr.log')

  const stdbuf = existsSync('/usr/bin/stdbuf')
  const t0 = performance.now()
  const child = spawn(
    stdbuf ? '/usr/bin/stdbuf' : binary,
    stdbuf ? ['-oL', '-eL', binary, '--app-dir', leakFixture] : ['--app-dir', leakFixture],
    {
      cwd: home,
      env: {
        PATH: '/usr/bin:/bin',
        HOME: home,
        TMPDIR: tmp,
        LANG: 'C.UTF-8',
        DISPLAY: process.env.DISPLAY,
        XAUTHORITY: process.env.XAUTHORITY,
        EMOON_USER_DATA_DIR: userdata,
        E4_CYCLES: String(leakCycles),
      },
      stdio: ['ignore', 'pipe', 'pipe'],
    },
  )

  let stdout = '', stderr = '', stdoutLineBuf = ''
  const rssMilestonesKb = {}
  let peakHwmKb = 0
  let completedCycles = 0

  const processStdoutLine = (line) => {
    const match = /E4_CYCLE\s+(\d+)\/(\d+)/.exec(line)
    if (!match) return
    const c = Number(match[1])
    if (c > completedCycles) completedCycles = c
    const mem = readProcMemoryKb(child.pid)
    if (mem && mem.vmRssKb > 0) {
      rssMilestonesKb[`c${c}`] = mem.vmRssKb
      if (mem.vmHwmKb > peakHwmKb) peakHwmKb = mem.vmHwmKb
    }
  }

  child.stdout.on('data', (chunk) => {
    const text = String(chunk)
    stdout += text
    appendFileSync(stdoutLog, text)
    stdoutLineBuf += text
    const lines = stdoutLineBuf.split('\n')
    stdoutLineBuf = lines.pop() ?? ''
    for (const line of lines) processStdoutLine(line)
  })
  child.stderr.on('data', (chunk) => {
    const text = String(chunk)
    stderr += text
    appendFileSync(stderrLog, text)
  })

  let exited = null
  let tExit = 0
  child.once('exit', (code, signal) => {
    tExit = performance.now()
    exited = { code, signal }
  })

  try {
    await waitFor(() => exited !== null, Math.max(120000, leakCycles * 1500), 50, `${backend} ${leakCycles}x leak check`)
    if (stdoutLineBuf) {
      processStdoutLine(stdoutLineBuf)
      stdoutLineBuf = ''
    }
    assert.equal(exited.code, 0, `${backend} leak check exit failed: ${JSON.stringify(exited)}\n${stdout}\n${stderr}`)
    assert.equal(exited.signal, null, `${backend} leak check killed by signal: ${exited.signal}`)
    assert.equal(completedCycles, leakCycles, `${backend} expected ${leakCycles} cycles, completed ${completedCycles}`)

    if (backend === 'heme') {
      const log = `${stdout}\n${stderr}`
      assert.match(log, /emoon: main_backend backend=heme libnode=false v8_main_contexts=0(?:\s|$)/)
      assert.match(log, /emoon: preload_backend id=1 backend=heme v8_preload_contexts=0(?:\s|$)/)
      assert.match(log, /emoon: renderer_backend id=1 backend=heme v8_renderer_contexts=0(?:\s|$)/)
    }

    const c10 = rssMilestonesKb.c10 ?? rssMilestonesKb.c1
    const cEnd = rssMilestonesKb[`c${leakCycles}`]
    assert.ok(Number.isFinite(c10) && c10 > 0, `${backend} missing baseline RSS milestone (c10/c1): ${JSON.stringify(rssMilestonesKb)}`)
    assert.ok(Number.isFinite(cEnd) && cEnd > 0, `${backend} missing final RSS milestone (c${leakCycles}): ${JSON.stringify(rssMilestonesKb)}`)
    const growthKb = cEnd - c10
    const growthPerCycleKb = leakCycles > 10 ? round2(growthKb / (leakCycles - 10)) : 0

    return {
      backend,
      passed: true,
      cycles: leakCycles,
      completedCycles,
      durationMs: round2(tExit - t0),
      rssMilestonesKb,
      peakHwmKb,
      rssGrowthC10ToEndKb: growthKb,
      rssGrowthPerCycleKb: growthPerCycleKb,
      exit: exited,
    }
  } catch (err) {
    if (exited === null) {
      try { child.kill('SIGTERM') } catch {}
      await sleep(300)
      if (exited === null) {
        try { child.kill('SIGKILL') } catch {}
      }
    }
    throw err
  }
}

function runSubScript(scriptRel, extraArgs) {
  const res = spawnSync(process.execPath, [join(ROOT, scriptRel), ...extraArgs], {
    encoding: 'utf8',
    env: process.env,
  })
  assert.equal(res.status, 0, `${scriptRel} failed:\nSTDOUT:\n${res.stdout}\nSTDERR:\n${res.stderr}`)
  return res.stdout
}

rmSync(outDir, { recursive: true, force: true })
mkdirSync(outDir, { recursive: true })

// 1. Binary footprint comparison
const libnodeInfo = inspectBinary(libnodeBin)
const hemeInfo = inspectBinary(hemeBin)
const sizeReductionBytes = libnodeInfo.sizeBytes - hemeInfo.sizeBytes
const sizeReductionPct = round2((sizeReductionBytes / libnodeInfo.sizeBytes) * 100)

// 2. Paired ABBA benchmark (abbaBlocks * 4 runs => abbaBlocks * 2 samples per backend)
const abbaOrder = []
const abbaSamples = []
for (let b = 0; b < abbaBlocks; b++) {
  const seq = ['libnode', 'heme', 'heme', 'libnode']
  for (let s = 0; s < seq.length; s++) {
    const backend = seq[s]
    const idx = b * 4 + s + 1
    abbaOrder.push(backend === 'libnode' ? 'A' : 'B')
    const bin = backend === 'libnode' ? libnodeBin : hemeBin
    const sample = await runVerticalSample(backend, bin, join(outDir, 'abba', `s-${idx}-${backend}`))
    abbaSamples.push({ index: idx, block: b + 1, ...sample })
  }
}

const metrics = ['launchToWindowMs', 'launchToFirstFrameMs', 'clickToIpcRenderMs', 'quitToExitMs', 'totalLifecycleMs', 'peakRssKb']
const abbaStats = { libnode: {}, heme: {}, ratiosBOverA: {} }
for (const m of metrics) {
  const aVals = abbaSamples.filter((x) => x.backend === 'libnode').map((x) => x[m])
  const bVals = abbaSamples.filter((x) => x.backend === 'heme').map((x) => x[m])
  abbaStats.libnode[m] = summarizeMetric(aVals)
  abbaStats.heme[m] = summarizeMetric(bVals)
  abbaStats.ratiosBOverA[m] = round2(abbaStats.heme[m].p50 / abbaStats.libnode[m].p50)
}

// 3. Consecutive functional verification (5 runs each on both backends)
runSubScript('tests/acceptance/e0_vertical_x11.mjs', [
  '--binary', libnodeBin,
  '--smoke', smokeBin,
  '--runs', String(functionalRuns),
  '--out', join(outDir, 'functional/e0-vertical-libnode'),
])
runSubScript('tests/acceptance/e0_vertical_x11.mjs', [
  '--binary', hemeBin,
  '--runs', String(functionalRuns),
  '--expect-main-backend', 'heme',
  '--expect-preload-backend', 'heme',
  '--expect-renderer-backend', 'heme',
  '--out', join(outDir, 'functional/e0-vertical-heme'),
])
const thirdPartyCommon = [
  '--app-dir', thirdPartyDir,
  '--runs', String(functionalRuns),
  ...(expectedThirdPartyCommit ? ['--expected-commit', expectedThirdPartyCommit] : []),
]
runSubScript('tests/acceptance/e3_third_party_quick_start_x11.mjs', [
  '--binary', libnodeBin,
  '--expect-backend', 'libnode',
  '--out', join(outDir, 'functional/third-party-libnode'),
  ...thirdPartyCommon,
])
runSubScript('tests/acceptance/e3_third_party_quick_start_x11.mjs', [
  '--binary', hemeBin,
  '--expect-backend', 'heme',
  '--out', join(outDir, 'functional/third-party-heme'),
  ...thirdPartyCommon,
])

const funcSummary = (rel) => JSON.parse(readFileSync(join(outDir, 'functional', rel, 'summary.json'), 'utf8'))

// 4. 100x reload + IPC stability & RSS leak check on both backends
const leakLibnode = await runLeakCheck('libnode', libnodeBin, join(outDir, 'leak/libnode'))
const leakHeme = await runLeakCheck('heme', hemeBin, join(outDir, 'leak/heme'))
assert.ok(
  leakHeme.rssGrowthPerCycleKb <= maxHemeRssGrowthPerCycleKb,
  `heme 100x reload RSS growth regression: ${leakHeme.rssGrowthPerCycleKb} kB/cycle > ${maxHemeRssGrowthPerCycleKb} kB/cycle (c10->c${leakCycles}: +${leakHeme.rssGrowthC10ToEndKb} kB)`,
)

const summary = {
  phase: 'E4-abba-evaluation',
  timestampUtc: new Date().toISOString(),
  environment: {
    platform: process.platform,
    arch: process.arch,
    cpus: os.cpus().length,
    cpuModel: os.cpus()[0]?.model ?? 'unknown',
    totalMemMiB: Math.round(os.totalmem() / (1024 * 1024)),
    nodeVersion: process.version,
    display: process.env.DISPLAY,
  },
  binaries: {
    libnode: { ...libnodeInfo, smokeVersion: smokeText },
    heme: { ...hemeInfo, sizeReductionBytes, sizeReductionPct },
  },
  abba: {
    blocks: abbaBlocks,
    samplesPerBackend: abbaBlocks * 2,
    totalRuns: abbaSamples.length,
    order: abbaOrder.join(''),
    ...abbaStats,
    samples: abbaSamples,
  },
  functional: {
    e0Vertical: {
      libnode: { runs: funcSummary('e0-vertical-libnode').runs, passed: funcSummary('e0-vertical-libnode').passed },
      heme: { runs: funcSummary('e0-vertical-heme').runs, passed: funcSummary('e0-vertical-heme').passed },
    },
    thirdPartyMinimalRepro: {
      commit: funcSummary('third-party-heme').commit,
      unmodified: true,
      libnode: { runs: funcSummary('third-party-libnode').runs, passed: funcSummary('third-party-libnode').passed },
      heme: { runs: funcSummary('third-party-heme').runs, passed: funcSummary('third-party-heme').passed },
    },
  },
  leakCheck100x: {
    cycles: leakCycles,
    libnode: leakLibnode,
    heme: leakHeme,
  },
}

writeFileSync(join(outDir, 'summary.json'), JSON.stringify(summary, null, 2) + '\n')
console.log(JSON.stringify({
  binaries: summary.binaries,
  abba: {
    samplesPerBackend: summary.abba.samplesPerBackend,
    libnode: summary.abba.libnode,
    heme: summary.abba.heme,
    ratiosBOverA: summary.abba.ratiosBOverA,
  },
  functional: summary.functional,
  leakCheck100x: summary.leakCheck100x,
}, null, 2))
