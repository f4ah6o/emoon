#!/usr/bin/env node
// Phase E5 cold-startup decomposition, same-runner before/after ABBA comparison,
// and 1,000x reload RSS convergence verification harness.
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

const baselineBin = resolve(opt('--baseline-heme-bin', '/tmp/emoon-e5-baseline/emoon-heme-standalone.exe'))
const optimizedBin = resolve(opt('--optimized-heme-bin', '/tmp/emoon-e5-optimized/emoon-heme-standalone.exe'))
const abbaBlocks = Number(opt('--abba-blocks', '10'))
const profileRuns = Number(opt('--profile-runs', '5'))
const noopRuns = Number(opt('--noop-runs', '3'))
const reloadCycles = Number(opt('--reload-cycles', '1000'))
const maxReloadSlopeKb = Number(opt('--max-reload-slope-kb', '150'))
const outDir = resolve(opt('--out', join(ROOT, '_work/e5-startup-eval')))

const verticalFixture = join(ROOT, 'tests/fixtures/app-dir-e0-vertical')
const leakFixture = join(ROOT, 'tests/fixtures/app-dir-e4-leak')

assert.ok(existsSync(baselineBin), `baseline heme binary missing: ${baselineBin}`)
assert.ok(existsSync(optimizedBin), `optimized heme binary missing: ${optimizedBin}`)
assert.ok(existsSync(join(verticalFixture, 'package.json')), `vertical fixture missing: ${verticalFixture}`)
assert.ok(existsSync(join(leakFixture, 'package.json')), `leak fixture missing: ${leakFixture}`)
if (process.platform !== 'linux' || !process.env.DISPLAY) {
  throw Error('requires Linux X11 DISPLAY')
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
const round2 = (n) => Number(n.toFixed(2))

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

async function waitFor(fn, timeoutMs = 20000, intervalMs = 20, label = 'condition') {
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

async function runVerticalSample(label, binary, sampleDir, extraEnv = {}, saveLogs = false) {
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
        ...extraEnv,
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
    }, 30000, 15, `${label} window`)
    const tWin = performance.now()

    await waitFor(() => {
      const r = spawnSync('xwd', ['-silent', '-id', String(win.id), '-out', xwdBefore], { encoding: 'utf8' })
      if (r.status !== 0) return false
      return parseXwdPixel(xwdBefore, 400, 15) === '22,27,34'
    }, 15000, 20, `${label} initial frame`)
    const tFirstFrame = performance.now()

    const tClickStart = performance.now()
    await clickOnce(win.id, 100, 70)
    await waitFor(() => {
      const r = spawnSync('xwd', ['-silent', '-id', String(win.id), '-out', xwdAfter], { encoding: 'utf8' })
      if (r.status !== 0) return false
      return parseXwdPixel(xwdAfter, 400, 15) === '130,80,223'
    }, 15000, 20, `${label} post-IPC frame`)
    const tIpcRender = performance.now()

    const mem = readProcMemoryKb(child.pid)
    assert.ok(mem && mem.vmHwmKb > 0, `failed to sample /proc/${child.pid}/status for ${label}`)

    const tQuitStart = performance.now()
    await clickOnce(win.id, 100, 120)
    await waitFor(() => exited !== null, 15000, 20, `${label} clean exit`)
    assert.equal(exited.code, 0, `${label} expected exit 0, got ${JSON.stringify(exited)}\n${stdout}\n${stderr}`)
    assert.equal(exited.signal, null, `${label} expected null signal`)

    const log = `${stdout}\n${stderr}`
    assert.match(log, /emoon: main_backend backend=heme libnode=false v8_main_contexts=0(?:\s|$)/)
    assert.match(log, /emoon: preload_backend id=1 backend=heme v8_preload_contexts=0(?:\s|$)/)
    assert.match(log, /emoon: renderer_backend id=1 backend=heme v8_renderer_contexts=0(?:\s|$)/)

    if (saveLogs) {
      writeFileSync(join(sampleDir, 'stdout.log'), stdout)
      writeFileSync(join(sampleDir, 'stderr.log'), stderr)
    }

    return {
      label,
      launchToWindowMs: round2(tWin - t0),
      launchToFirstFrameMs: round2(tFirstFrame - t0),
      clickToIpcRenderMs: round2(tIpcRender - tClickStart),
      quitToExitMs: round2(tExit - tQuitStart),
      totalLifecycleMs: round2(tExit - t0),
      vmRssKb: mem.vmRssKb,
      peakRssKb: mem.vmHwmKb,
      stdout,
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

function parseProfileLog(stdout) {
  const phases = {}
  const realms = []
  const jsEvals = []
  for (const line of stdout.split('\n')) {
    if (!line.startsWith('EMOON_PROFILE ')) continue
    const parts = line.trim().split(/\s+/)
    const phase = parts[1]
    const kv = {}
    for (let i = 2; i < parts.length; i++) {
      const eq = parts[i].indexOf('=')
      if (eq > 0) {
        const k = parts[i].slice(0, eq)
        const v = parts[i].slice(eq + 1)
        kv[k] = /^\d+$/.test(v) ? Number(v) : v
      }
    }
    if (phase === 'realm.create') {
      realms.push(kv)
    } else if (phase === 'js.eval') {
      jsEvals.push(kv)
    } else if (typeof kv.ms === 'number') {
      phases[phase] = (phases[phase] ?? 0) + kv.ms
    }
  }
  return { phases, realms, jsEvals }
}

function parseCounterLine(line) {
  if (!line.startsWith('EMOON_COUNTERS ')) return null
  const kv = {}
  for (const part of line.trim().split(/\s+/).slice(1)) {
    const eq = part.indexOf('=')
    if (eq > 0) {
      const k = part.slice(0, eq)
      const v = part.slice(eq + 1)
      kv[k] = /^-?\d+$/.test(v) ? Number(v) : v
    }
  }
  return kv
}

async function runReload1000(binary, reloadDir) {
  const home = join(reloadDir, 'home')
  const tmp = join(reloadDir, 'tmp')
  const userdata = join(reloadDir, 'userdata')
  for (const dir of [reloadDir, home, tmp, userdata]) mkdirSync(dir, { recursive: true })
  const stdoutLog = join(reloadDir, 'stdout.log')
  const stderrLog = join(reloadDir, 'stderr.log')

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
        EMOON_RESOURCE_COUNTERS: '1',
        E4_CYCLES: String(reloadCycles),
      },
      stdio: ['ignore', 'pipe', 'pipe'],
    },
  )

  let stdout = '', stderr = '', stdoutLineBuf = ''
  const rssMilestonesKb = {}
  const counterMilestones = {}
  let latestCounters = null
  let minLiveContexts = Infinity
  let minLiveHandles = Infinity
  let minLiveHostFunctions = Infinity
  let maxLiveContexts = 0
  let maxLiveHandles = 0
  let maxLiveHostFunctions = 0
  let maxCompiledCacheEntries = 0
  let peakHwmKb = 0
  let completedCycles = 0

  const processStdoutLine = (line) => {
    const cnt = parseCounterLine(line)
    if (cnt) {
      latestCounters = cnt
      if (typeof cnt.live_contexts === 'number') {
        if (cnt.live_contexts < minLiveContexts) minLiveContexts = cnt.live_contexts
        if (cnt.live_contexts > maxLiveContexts) maxLiveContexts = cnt.live_contexts
      }
      if (typeof cnt.live_handles === 'number') {
        if (cnt.live_handles < minLiveHandles) minLiveHandles = cnt.live_handles
        if (cnt.live_handles > maxLiveHandles) maxLiveHandles = cnt.live_handles
      }
      if (typeof cnt.live_host_functions === 'number') {
        if (cnt.live_host_functions < minLiveHostFunctions) minLiveHostFunctions = cnt.live_host_functions
        if (cnt.live_host_functions > maxLiveHostFunctions) maxLiveHostFunctions = cnt.live_host_functions
      }
      if (typeof cnt.compiled_cache_entries === 'number' && cnt.compiled_cache_entries > maxCompiledCacheEntries) {
        maxCompiledCacheEntries = cnt.compiled_cache_entries
      }
      return
    }
    const match = /E4_CYCLE\s+(\d+)\/(\d+)/.exec(line)
    if (!match) return
    const c = Number(match[1])
    if (c > completedCycles) completedCycles = c
    const mem = readProcMemoryKb(child.pid)
    if (mem && mem.vmRssKb > 0) {
      rssMilestonesKb[`c${c}`] = mem.vmRssKb
      if (mem.vmHwmKb > peakHwmKb) peakHwmKb = mem.vmHwmKb
    }
    if (latestCounters) {
      counterMilestones[`c${c}`] = { ...latestCounters }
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
    await waitFor(() => exited !== null, Math.max(240000, reloadCycles * 1500), 50, `${reloadCycles}x reload check`)
    if (stdoutLineBuf) {
      processStdoutLine(stdoutLineBuf)
      stdoutLineBuf = ''
    }
    assert.equal(exited.code, 0, `${reloadCycles}x reload exit failed: ${JSON.stringify(exited)}\n${stderr}`)
    assert.equal(exited.signal, null, `${reloadCycles}x reload killed by signal: ${exited.signal}`)
    assert.equal(completedCycles, reloadCycles, `expected ${reloadCycles} cycles, completed ${completedCycles}`)

    const c10 = rssMilestonesKb.c10 ?? rssMilestonesKb.c1
    const c100 = rssMilestonesKb.c100
    const c500 = rssMilestonesKb.c500
    const cEnd = rssMilestonesKb[`c${reloadCycles}`]
    assert.ok(Number.isFinite(c10) && c10 > 0, `missing c10 milestone: ${JSON.stringify(rssMilestonesKb)}`)
    assert.ok(Number.isFinite(cEnd) && cEnd > 0, `missing c${reloadCycles} milestone: ${JSON.stringify(rssMilestonesKb)}`)

    const growthC10ToEndKb = cEnd - c10
    const slopeC10ToEndKb = reloadCycles > 10 ? round2(growthC10ToEndKb / (reloadCycles - 10)) : 0
    const slopeC10ToC100Kb = Number.isFinite(c100) ? round2((c100 - c10) / 90) : null
    const slopeC100ToC500Kb = Number.isFinite(c100) && Number.isFinite(c500) ? round2((c500 - c100) / 400) : null
    const slopeC500ToEndKb = Number.isFinite(c500) && reloadCycles > 500 ? round2((cEnd - c500) / (reloadCycles - 500)) : null

    assert.ok(
      slopeC10ToEndKb <= maxReloadSlopeKb,
      `1000x reload RSS slope regression: ${slopeC10ToEndKb} kB/cycle > ${maxReloadSlopeKb} kB/cycle`,
    )
    assert.ok(latestCounters !== null, 'missing EMOON_COUNTERS output during reload convergence check')
    assert.ok(minLiveContexts >= 0, `live_contexts underflow detected: ${minLiveContexts}`)
    assert.ok(minLiveHandles >= 0, `live_handles underflow detected: ${minLiveHandles}`)
    assert.ok(minLiveHostFunctions >= 0, `live_host_functions underflow detected: ${minLiveHostFunctions}`)
    assert.ok(maxLiveContexts <= 4, `live context leak detected: maxLiveContexts=${maxLiveContexts}`)
    assert.ok(maxLiveHandles <= 4, `live handle leak detected: maxLiveHandles=${maxLiveHandles}`)
    assert.ok(maxLiveHostFunctions <= 128, `live host function leak detected: maxLiveHostFunctions=${maxLiveHostFunctions}`)
    assert.ok(maxCompiledCacheEntries <= 64, `compiled cache exceeded bound: ${maxCompiledCacheEntries}`)
    assert.equal(latestCounters.live_contexts, 0, `expected 0 live_contexts at exit, got ${latestCounters.live_contexts}`)
    assert.equal(latestCounters.live_handles, 0, `expected 0 live_handles at exit, got ${latestCounters.live_handles}`)
    assert.equal(latestCounters.live_host_functions, 0, `expected 0 live_host_functions at exit, got ${latestCounters.live_host_functions}`)
    assert.equal(
      latestCounters.total_created,
      latestCounters.total_disposed,
      `realm create/dispose mismatch at exit: created=${latestCounters.total_created} disposed=${latestCounters.total_disposed}`,
    )
    assert.ok(
      (latestCounters.total_disposed ?? 0) >= Math.max(0, reloadCycles * 2 - 2),
      `expected >= ${reloadCycles * 2 - 2} disposed realms, got ${latestCounters.total_disposed}`,
    )

    return {
      passed: true,
      cycles: reloadCycles,
      completedCycles,
      durationMs: round2(tExit - t0),
      msPerCycle: round2((tExit - t0) / reloadCycles),
      rssMilestonesKb,
      peakHwmKb,
      growthC10ToEndKb,
      slopeC10ToEndKb,
      slopeC10ToC100Kb,
      slopeC100ToC500Kb,
      slopeC500ToEndKb,
      resourceCounters: {
        maxLiveContexts,
        maxLiveHandles,
        maxLiveHostFunctions,
        maxCompiledCacheEntries,
        finalCounters: latestCounters,
        milestones: counterMilestones,
      },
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

rmSync(outDir, { recursive: true, force: true })
mkdirSync(outDir, { recursive: true })

const baselineInfo = inspectBinary(baselineBin)
const optimizedInfo = inspectBinary(optimizedBin)

// 1. Decomposed cold-startup profiling (EMOON_STARTUP_PROFILE=1)
const profileSamples = []
for (let r = 1; r <= profileRuns; r++) {
  const s = await runVerticalSample(
    'optimized-profile',
    optimizedBin,
    join(outDir, 'profile', `run-${r}`),
    { EMOON_STARTUP_PROFILE: '1' },
    r === 1,
  )
  profileSamples.push({
    run: r,
    launchToWindowMs: s.launchToWindowMs,
    launchToFirstFrameMs: s.launchToFirstFrameMs,
    ...parseProfileLog(s.stdout),
  })
}

const phaseKeys = [...new Set(profileSamples.flatMap((s) => Object.keys(s.phases)))]
const decomposedPhases = {}
for (const k of phaseKeys) {
  decomposedPhases[k] = summarizeMetric(profileSamples.map((s) => s.phases[k] ?? 0))
}
const coldTemplateBuiltinsMs = summarizeMetric(
  profileSamples.map((s) => s.realms.find((r) => r.cold_template === 'true')?.runtime_builtins_ms ?? 0),
)
const mainCloneMs = summarizeMetric(
  profileSamples.map((s) => s.realms[0]?.context_clone_ms ?? 0),
)
const preloadCloneMs = summarizeMetric(
  profileSamples.map((s) => s.realms[1]?.context_clone_ms ?? 0),
)
const rendererCloneMs = summarizeMetric(
  profileSamples.map((s) => s.realms[2]?.context_clone_ms ?? 0),
)

// 2. Paired ABBA before/after benchmark on the exact same runner
const abbaOrder = []
const abbaSamples = []
for (let b = 0; b < abbaBlocks; b++) {
  const seq = ['baseline', 'optimized', 'optimized', 'baseline']
  for (let s = 0; s < seq.length; s++) {
    const variant = seq[s]
    const idx = b * 4 + s + 1
    abbaOrder.push(variant === 'baseline' ? 'A' : 'B')
    const bin = variant === 'baseline' ? baselineBin : optimizedBin
    const sample = await runVerticalSample(variant, bin, join(outDir, 'abba', `s-${idx}-${variant}`))
    const { stdout: _unused, ...cleanSample } = sample
    abbaSamples.push({ index: idx, block: b + 1, variant, ...cleanSample })
  }
}

const metrics = ['launchToWindowMs', 'launchToFirstFrameMs', 'clickToIpcRenderMs', 'quitToExitMs', 'totalLifecycleMs', 'peakRssKb']
const abbaStats = { baseline: {}, optimized: {}, deltaPctBvsA: {} }
for (const m of metrics) {
  const aVals = abbaSamples.filter((x) => x.variant === 'baseline').map((x) => x[m])
  const bVals = abbaSamples.filter((x) => x.variant === 'optimized').map((x) => x[m])
  abbaStats.baseline[m] = summarizeMetric(aVals)
  abbaStats.optimized[m] = summarizeMetric(bVals)
  abbaStats.deltaPctBvsA[m] = round2(((abbaStats.optimized[m].p50 - abbaStats.baseline[m].p50) / abbaStats.baseline[m].p50) * 100)
}

// 3. 1,000x reload RSS & live resource convergence check on optimized-heme
const reload1000 = await runReload1000(optimizedBin, join(outDir, 'reload1000'))

// 4. 3x No-op (idle) control runs on optimized-heme
async function runNoopControls(binary, noopDir, runs) {
  const results = []
  for (let r = 1; r <= runs; r++) {
    const runDir = join(noopDir, `run-${r}`)
    const home = join(runDir, 'home')
    const tmp = join(runDir, 'tmp')
    const userdata = join(runDir, 'userdata')
    for (const d of [runDir, home, tmp, userdata]) mkdirSync(d, { recursive: true })
    const xwdPath = join(runDir, 'frame.xwd')
    const stdbuf = existsSync('/usr/bin/stdbuf')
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
          EMOON_RESOURCE_COUNTERS: '1',
        },
        stdio: ['ignore', 'pipe', 'pipe'],
      },
    )
    let stdout = '', stderr = ''
    child.stdout.on('data', (c) => { stdout += c })
    child.stderr.on('data', (c) => { stderr += c })
    let exited = null
    child.once('exit', (code, signal) => { exited = { code, signal } })
    try {
      const win = await waitFor(() => {
        const w = findVisibleWindow(child.pid, 'emoon E0 Vertical')
        return w && w.width === 420 && w.height === 240 ? w : null
      }, 30000, 15, `noop-${r} window`)
      await waitFor(() => {
        const cap = spawnSync('xwd', ['-silent', '-id', String(win.id), '-out', xwdPath], { encoding: 'utf8' })
        return cap.status === 0 && parseXwdPixel(xwdPath, 400, 15) === '22,27,34'
      }, 15000, 20, `noop-${r} initial frame`)
      const memFirstFrame = readProcMemoryKb(child.pid)
      assert.ok(memFirstFrame && memFirstFrame.vmRssKb > 0, `noop-${r} initial /proc status missing`)
      await sleep(500)
      const memSettle = readProcMemoryKb(child.pid)
      assert.ok(memSettle && memSettle.vmRssKb > 0, `noop-${r} settle /proc status missing`)
      await sleep(1000)
      const memMidIdle = readProcMemoryKb(child.pid)
      assert.ok(memMidIdle && memMidIdle.vmRssKb > 0, `noop-${r} mid-idle /proc status missing`)
      await sleep(1000)
      const memAfterIdle = readProcMemoryKb(child.pid)
      assert.ok(memAfterIdle && memAfterIdle.vmRssKb > 0, `noop-${r} post-idle /proc status missing`)
      await clickOnce(win.id, 100, 120)
      await waitFor(() => exited !== null, 15000, 20, `noop-${r} clean exit`)
      assert.equal(exited.code, 0, `noop-${r} expected exit 0, got ${JSON.stringify(exited)}\n${stderr}`)
      const counterLines = stdout.split('\n').filter((l) => l.startsWith('EMOON_COUNTERS '))
      const lastLine = counterLines[counterLines.length - 1] ?? ''
      const finalCounters = parseCounterLine(lastLine)
      assert.ok(finalCounters !== null, `noop-${r} missing EMOON_COUNTERS output`)
      assert.equal(finalCounters.live_contexts, 0, `noop-${r} expected 0 live_contexts at exit, got ${finalCounters.live_contexts}`)
      assert.equal(finalCounters.live_handles, 0, `noop-${r} expected 0 live_handles at exit, got ${finalCounters.live_handles}`)
      assert.equal(finalCounters.live_host_functions, 0, `noop-${r} expected 0 live_host_functions at exit, got ${finalCounters.live_host_functions}`)
      assert.equal(
        finalCounters.total_created,
        finalCounters.total_disposed,
        `noop-${r} create/dispose mismatch: created=${finalCounters.total_created} disposed=${finalCounters.total_disposed}`,
      )
      const deltaFromFirstFrameKb = memAfterIdle.vmRssKb - memFirstFrame.vmRssKb
      const deltaIdleKb = memAfterIdle.vmRssKb - memSettle.vmRssKb
      const deltaSecondHalfKb = memAfterIdle.vmRssKb - memMidIdle.vmRssKb
      console.error(
        `[noop-${r}] rssKb firstFrame=${memFirstFrame.vmRssKb} settle500ms=${memSettle.vmRssKb} mid1500ms=${memMidIdle.vmRssKb} end2500ms=${memAfterIdle.vmRssKb} deltaIdle2s=${deltaIdleKb} deltaLast1s=${deltaSecondHalfKb}`,
      )
      assert.ok(
        Math.abs(deltaIdleKb) <= 4096,
        `noop-${r} steady-state 2s idle RSS drift exceeded 4096 kB: deltaIdleKb=${deltaIdleKb} (firstFrame=${memFirstFrame.vmRssKb} settle=${memSettle.vmRssKb} mid=${memMidIdle.vmRssKb} end=${memAfterIdle.vmRssKb})`,
      )
      results.push({
        run: r,
        settleMs: 500,
        idleMs: 2000,
        rssFirstFrameKb: memFirstFrame.vmRssKb,
        rssSettleKb: memSettle.vmRssKb,
        rssMidIdleKb: memMidIdle.vmRssKb,
        rssAfterIdleKb: memAfterIdle.vmRssKb,
        deltaFromFirstFrameKb,
        deltaIdleKb,
        deltaSecondHalfKb,
        peakHwmKb: memAfterIdle.vmHwmKb,
        liveContextsAtExit: finalCounters.live_contexts,
        finalCounters,
      })
    } finally {
      if (exited === null) {
        try { child.kill('SIGKILL') } catch {}
      }
      rmSync(xwdPath, { force: true })
    }
  }
  return {
    passed: true,
    runs,
    deltaIdleKbSummary: summarizeMetric(results.map((r) => r.deltaIdleKb)),
    peakHwmKbSummary: summarizeMetric(results.map((r) => r.peakHwmKb)),
    samples: results,
  }
}

// 5. Negative controls (legacy libnode / external node launch rejection)
function runNegativeControls(binary, info) {
  const prohibitedNeeded = info.neededLibs.filter((lib) => /libnode|libv8|quickjs|libqjs/i.test(lib))
  assert.equal(prohibitedNeeded.length, 0, `prohibited shared libraries found: ${prohibitedNeeded.join(', ')}`)

  const auditScript = join(ROOT, 'scripts/audit_no_libnode.mjs')
  const auditRun = spawnSync(process.execPath, [auditScript, '--binary', binary], {
    encoding: 'utf8',
    timeout: 30000,
  })
  assert.equal(
    auditRun.status,
    0,
    `negative control failed: audit_no_libnode.mjs reported prohibited symbols/deps:\n${auditRun.stdout}\n${auditRun.stderr}`,
  )

  const extNode = spawnSync('/bin/sh', ['-c', 'node -v'], {
    env: { PATH: '/nonexistent', LANG: 'C.UTF-8' },
    encoding: 'utf8',
    timeout: 5000,
  })
  assert.notEqual(extNode.status, 0, 'negative control failed: external node unexpectedly reachable under empty PATH')

  const isolatedRun = spawnSync(binary, ['-e', 'console.log("heme-isolated-ok")'], {
    env: { PATH: '/nonexistent', ELECTRON_RUN_AS_NODE: '1', LANG: 'C.UTF-8' },
    encoding: 'utf8',
    timeout: 10000,
  })
  assert.equal(isolatedRun.status, 0, `heme ELECTRON_RUN_AS_NODE failed under empty PATH: ${isolatedRun.stderr}`)
  assert.equal(isolatedRun.stdout.trim(), 'heme-isolated-ok')

  const missingScript = spawnSync(binary, ['/nonexistent/emoon-missing-script.js'], {
    env: { PATH: '/nonexistent', ELECTRON_RUN_AS_NODE: '1', LANG: 'C.UTF-8' },
    encoding: 'utf8',
    timeout: 10000,
  })
  assert.notEqual(missingScript.status, 0, 'negative control failed: missing script unexpectedly exited 0')

  return {
    passed: true,
    legacyLibnodeNeededCount: prohibitedNeeded.length,
    auditNoLibnodeExitCode: auditRun.status,
    externalNodeEmptyPathExitCode: extNode.status,
    hemeIsolatedEmptyPathExitCode: isolatedRun.status,
    missingScriptRejectExitCode: missingScript.status,
  }
}

const noopControls = await runNoopControls(optimizedBin, join(outDir, 'noop-controls'), noopRuns)
const negativeControls = runNegativeControls(optimizedBin, optimizedInfo)

const summary = {
  phase: 'E5-cold-startup-evaluation',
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
    baselineHeme: baselineInfo,
    optimizedHeme: optimizedInfo,
    sizeDeltaBytes: optimizedInfo.sizeBytes - baselineInfo.sizeBytes,
  },
  decomposedProfile: {
    runs: profileRuns,
    realmCreate: {
      coldTemplateRuntimeBuiltinsMs: coldTemplateBuiltinsMs,
      mainContextCloneMs: mainCloneMs,
      preloadContextCloneMs: preloadCloneMs,
      rendererContextCloneMs: rendererCloneMs,
    },
    phasesMs: decomposedPhases,
    sampleRun1JsEvals: profileSamples[0]?.jsEvals ?? [],
  },
  abbaBeforeAfter: {
    blocks: abbaBlocks,
    samplesPerVariant: abbaBlocks * 2,
    totalRuns: abbaSamples.length,
    order: abbaOrder.join(''),
    ...abbaStats,
    targetFirstFrameP50Ms: 400,
    targetMet: abbaStats.optimized.launchToFirstFrameMs.p50 < 400,
  },
  reloadConvergence: reload1000,
  noopControls,
  negativeControls,
}

writeFileSync(join(outDir, 'summary.json'), JSON.stringify(summary, null, 2) + '\n')
console.log(JSON.stringify(summary, null, 2))
