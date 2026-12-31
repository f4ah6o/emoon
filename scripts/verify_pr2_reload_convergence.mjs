#!/usr/bin/env node
import { spawn } from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import readline from 'node:readline'

function parseArgs(argv) {
  const opts = {
    binary: '',
    appDir: path.resolve('tests/fixtures/app-dir-e4-leak'),
    cycles: 1000,
    iterations: 3,
    extendCycles: 3000,
    outDir: path.resolve('_work/pr2-reload-convergence'),
    timeoutMs: 600_000,
  }
  for (let i = 2; i < argv.length; i += 1) {
    const a = argv[i]
    if (a === '--binary') opts.binary = path.resolve(argv[++i])
    else if (a === '--app-dir') opts.appDir = path.resolve(argv[++i])
    else if (a === '--cycles') opts.cycles = Number(argv[++i])
    else if (a === '--iterations') opts.iterations = Number(argv[++i])
    else if (a === '--extend-cycles') opts.extendCycles = Number(argv[++i])
    else if (a === '--out') opts.outDir = path.resolve(argv[++i])
    else if (a === '--timeout-ms') opts.timeoutMs = Number(argv[++i])
    else throw new Error(`Unknown argument: ${a}`)
  }
  if (!opts.binary) throw new Error('--binary is required')
  return opts
}

function readProcMetrics(pid) {
  try {
    const status = fs.readFileSync(`/proc/${pid}/status`, 'utf8')
    let vmRssKiB = null
    let vmHwmKiB = null
    for (const line of status.split('\n')) {
      if (line.startsWith('VmRSS:')) {
        const m = /(\d+)\s+kB/.exec(line)
        if (m) vmRssKiB = Number(m[1])
      } else if (line.startsWith('VmHWM:')) {
        const m = /(\d+)\s+kB/.exec(line)
        if (m) vmHwmKiB = Number(m[1])
      }
    }
    let fdCount = null
    try {
      fdCount = fs.readdirSync(`/proc/${pid}/fd`).length
    } catch {
      fdCount = null
    }
    return { vmRssKiB, vmHwmKiB, fdCount }
  } catch {
    return { vmRssKiB: null, vmHwmKiB: null, fdCount: null }
  }
}

function median(values) {
  if (!values.length) return null
  const sorted = [...values].sort((a, b) => a - b)
  const mid = Math.floor(sorted.length / 2)
  return sorted.length % 2 === 1
    ? sorted[mid]
    : (sorted[mid - 1] + sorted[mid]) / 2
}

function olsSlope(points) {
  const n = points.length
  if (n < 2) return null
  let sumX = 0
  let sumY = 0
  for (const [x, y] of points) {
    sumX += x
    sumY += y
  }
  const meanX = sumX / n
  const meanY = sumY / n
  let num = 0
  let den = 0
  for (const [x, y] of points) {
    const dx = x - meanX
    num += dx * (y - meanY)
    den += dx * dx
  }
  return den === 0 ? 0 : num / den
}

function runIteration({ binary, appDir, cycles, outDir, label, timeoutMs }) {
  return new Promise((resolve) => {
    const userDataDir = fs.mkdtempSync(path.join(os.tmpdir(), `emoon-pr2-${label}-`))
    const stdoutPath = path.join(outDir, `${label}-stdout.log`)
    const stderrPath = path.join(outDir, `${label}-stderr.log`)
    const csvPath = path.join(outDir, `${label}-cycles.csv`)
    const stdoutStream = fs.createWriteStream(stdoutPath)
    const stderrStream = fs.createWriteStream(stderrPath)

    const env = {
      ...process.env,
      EMOON_USER_DATA_DIR: userDataDir,
      EMOON_RESOURCE_COUNTERS: '1',
      EMOON_IPC_DIAGNOSTICS: '1',
      E4_CYCLES: String(cycles),
      E4_TRACE_ALL: '1',
      LIBGL_ALWAYS_SOFTWARE: process.env.LIBGL_ALWAYS_SOFTWARE || '1',
      MESA_GL_VERSION_OVERRIDE: process.env.MESA_GL_VERSION_OVERRIDE || '3.3',
    }

    const t0 = process.hrtime.bigint()
    const child = spawn(binary, ['--app-dir', appDir], {
      env,
      stdio: ['ignore', 'pipe', 'pipe'],
    })

    const latestCounters = {
      liveContexts: null,
      totalCreated: null,
      totalDisposed: null,
      liveHandles: null,
      liveHostFunctions: null,
      compiledCacheEntries: null,
    }
    let maxIpcPendingAfter = 0
    let maxActiveDocs = 0
    let maxLatestDocs = 0
    let ipcReleaseEvents = 0
    const samples = new Map()

    // Cycle 0: out-of-process baseline immediately after spawn
    if (child.pid) {
      const m0 = readProcMetrics(child.pid)
      samples.set(0, {
        cycle: 0,
        elapsedMs: 0,
        vmRssKiB: m0.vmRssKiB,
        vmHwmKiB: m0.vmHwmKiB,
        fdCount: m0.fdCount,
        activeDocs: 0,
        latestDocs: 0,
        timers: 0,
        ...latestCounters,
      })
    }

    const timer = setTimeout(() => {
      try {
        child.kill('SIGKILL')
      } catch {
        // ignore
      }
    }, timeoutMs)

    const rlOut = readline.createInterface({ input: child.stdout })
    rlOut.on('line', (line) => {
      stdoutStream.write(line + '\n')
      if (line.startsWith('EMOON_COUNTERS ')) {
        const kv = Object.fromEntries(
          line
            .slice('EMOON_COUNTERS '.length)
            .trim()
            .split(/\s+/)
            .map((tok) => tok.split('='))
            .filter((p) => p.length === 2),
        )
        if (kv.live_contexts !== undefined) latestCounters.liveContexts = Number(kv.live_contexts)
        if (kv.total_created !== undefined) latestCounters.totalCreated = Number(kv.total_created)
        if (kv.total_disposed !== undefined) latestCounters.totalDisposed = Number(kv.total_disposed)
        if (kv.live_handles !== undefined) latestCounters.liveHandles = Number(kv.live_handles)
        if (kv.live_host_functions !== undefined) latestCounters.liveHostFunctions = Number(kv.live_host_functions)
        if (kv.compiled_cache_entries !== undefined) latestCounters.compiledCacheEntries = Number(kv.compiled_cache_entries)
        return
      }
      if (line.startsWith('emoon: ipc pending-release ')) {
        ipcReleaseEvents += 1
        const mAfter = /\bafter=(\d+)/.exec(line)
        if (mAfter) {
          const v = Number(mAfter[1])
          if (v > maxIpcPendingAfter) maxIpcPendingAfter = v
        }
        return
      }
      const mCycle = /^E4_CYCLE\s+(\d+)\/(\d+)(.*)$/.exec(line)
      if (mCycle && child.pid) {
        const cycle = Number(mCycle[1])
        const rest = mCycle[3] || ''
        const mActive = /\bactiveDocs=(\d+)/.exec(rest)
        const mLatest = /\blatestDocs=(\d+)/.exec(rest)
        const mTimers = /\btimers=(\d+)/.exec(rest)
        const activeDocs = mActive ? Number(mActive[1]) : null
        const latestDocs = mLatest ? Number(mLatest[1]) : null
        const timers = mTimers ? Number(mTimers[1]) : null
        if (activeDocs !== null && activeDocs > maxActiveDocs) maxActiveDocs = activeDocs
        if (latestDocs !== null && latestDocs > maxLatestDocs) maxLatestDocs = latestDocs
        const proc = readProcMetrics(child.pid)
        const elapsedMs = Number(process.hrtime.bigint() - t0) / 1e6
        samples.set(cycle, {
          cycle,
          elapsedMs: Number(elapsedMs.toFixed(2)),
          vmRssKiB: proc.vmRssKiB,
          vmHwmKiB: proc.vmHwmKiB,
          fdCount: proc.fdCount,
          activeDocs,
          latestDocs,
          timers,
          ...latestCounters,
        })
      }
    })

    const rlErr = readline.createInterface({ input: child.stderr })
    rlErr.on('line', (line) => {
      stderrStream.write(line + '\n')
    })

    child.on('close', (code, signal) => {
      clearTimeout(timer)
      stdoutStream.end()
      stderrStream.end()
      const durationMs = Number(process.hrtime.bigint() - t0) / 1e6

      const header = [
        'cycle',
        'elapsed_ms',
        'vm_rss_kib',
        'vm_hwm_kib',
        'fd_count',
        'active_docs',
        'latest_docs',
        'timers',
        'live_contexts',
        'total_created',
        'total_disposed',
        'live_handles',
        'live_host_functions',
        'compiled_cache_entries',
      ].join(',')
      const rows = [header]
      const missingCycles = []
      const missingRssCycles = []
      const missingActiveDocsCycles = []
      const missingLatestDocsCycles = []
      for (let c = 0; c <= cycles; c += 1) {
        const s = samples.get(c)
        if (!s) {
          missingCycles.push(c)
          rows.push(`${c},,,,,,,,,,,,,`)
        } else {
          if (s.vmRssKiB === null) missingRssCycles.push(c)
          if (c >= 1 && s.activeDocs === null) missingActiveDocsCycles.push(c)
          if (c >= 1 && s.latestDocs === null) missingLatestDocsCycles.push(c)
          rows.push([
            s.cycle,
            s.elapsedMs,
            s.vmRssKiB ?? '',
            s.vmHwmKiB ?? '',
            s.fdCount ?? '',
            s.activeDocs ?? '',
            s.latestDocs ?? '',
            s.timers ?? '',
            s.liveContexts ?? '',
            s.totalCreated ?? '',
            s.totalDisposed ?? '',
            s.liveHandles ?? '',
            s.liveHostFunctions ?? '',
            s.compiledCacheEntries ?? '',
          ].join(','))
        }
      }
      fs.writeFileSync(csvPath, rows.join('\n') + '\n')
      fs.rmSync(userDataDir, { recursive: true, force: true })

      const halfStart = Math.floor(cycles / 2) + 1
      const earlyWindowEnd = halfStart + Math.floor(cycles / 10) - 1
      const tailWindowStart = cycles - Math.floor(cycles / 10) + 1

      const slopePts = []
      const earlyRss = []
      const tailRss = []
      for (let c = halfStart; c <= cycles; c += 1) {
        const s = samples.get(c)
        if (s && typeof s.vmRssKiB === 'number') {
          slopePts.push([c, s.vmRssKiB])
          if (c <= earlyWindowEnd) earlyRss.push(s.vmRssKiB)
          if (c >= tailWindowStart) tailRss.push(s.vmRssKiB)
        }
      }

      const slopeKiBPerReload = olsSlope(slopePts)
      const earlyMedianKiB = median(earlyRss)
      const tailMedianKiB = median(tailRss)
      const tailDeltaKiB =
        earlyMedianKiB !== null && tailMedianKiB !== null
          ? tailMedianKiB - earlyMedianKiB
          : null

      const milestonesList = cycles === 1000
        ? [0, 1, 10, 100, 250, 500, 750, 1000]
        : [0, 1, 10, 100, 250, 500, 750, 1000, 1500, 2000, 2500, 3000].filter((m) => m <= cycles)
      const milestones = {}
      for (const m of milestonesList) {
        milestones[String(m)] = samples.get(m) || null
      }

      const sHalf = samples.get(Math.floor(cycles / 2)) || null
      const sEnd = samples.get(cycles) || null
      const resourceDeltas = {
        liveContextsDelta:
          sHalf && sEnd && sHalf.liveContexts !== null && sEnd.liveContexts !== null
            ? sEnd.liveContexts - sHalf.liveContexts
            : null,
        liveHandlesDelta:
          sHalf && sEnd && sHalf.liveHandles !== null && sEnd.liveHandles !== null
            ? sEnd.liveHandles - sHalf.liveHandles
            : null,
        liveHostFunctionsDelta:
          sHalf && sEnd && sHalf.liveHostFunctions !== null && sEnd.liveHostFunctions !== null
            ? sEnd.liveHostFunctions - sHalf.liveHostFunctions
            : null,
        fdDelta:
          sHalf && sEnd && sHalf.fdCount !== null && sEnd.fdCount !== null
            ? sEnd.fdCount - sHalf.fdCount
            : null,
        maxIpcPendingAfter,
        ipcReleaseEvents,
        maxActiveDocs,
        maxLatestDocs,
        missingActiveDocsCount: missingActiveDocsCycles.length,
        missingLatestDocsCount: missingLatestDocsCycles.length,
      }

      const checks = {
        exitOk: code === 0 && signal === null,
        zeroMissingCycles: missingCycles.length === 0,
        zeroMissingRss: missingRssCycles.length === 0,
        slopeOk: slopeKiBPerReload !== null && slopeKiBPerReload <= 1.0,
        tailMedianOk: tailDeltaKiB !== null && tailDeltaKiB <= 2048.0,
        liveContextsZeroAccum:
          resourceDeltas.liveContextsDelta !== null && resourceDeltas.liveContextsDelta <= 0,
        liveHandlesZeroAccum:
          resourceDeltas.liveHandlesDelta !== null && resourceDeltas.liveHandlesDelta <= 0,
        liveHostFunctionsZeroAccum:
          resourceDeltas.liveHostFunctionsDelta !== null && resourceDeltas.liveHostFunctionsDelta <= 0,
        fdZeroAccum:
          resourceDeltas.fdDelta !== null && resourceDeltas.fdDelta <= 0,
        ipcPendingZeroAccum: maxIpcPendingAfter === 0,
        activeDocsBounded: missingActiveDocsCycles.length === 0 && maxActiveDocs <= 1,
        latestDocsBounded: missingLatestDocsCycles.length === 0 && maxLatestDocs <= 1,
      }

      const passed = Object.values(checks).every(Boolean)
      const borderline =
        passed &&
        ((slopeKiBPerReload !== null && slopeKiBPerReload > 0.5) ||
          (tailDeltaKiB !== null && tailDeltaKiB > 1024.0))

      resolve({
        label,
        cycles,
        exitCode: code,
        signal,
        durationMs: Number(durationMs.toFixed(1)),
        missingCyclesCount: missingCycles.length,
        missingRssCount: missingRssCycles.length,
        slopeWindow: `${halfStart}-${cycles}`,
        slopeKiBPerReload:
          slopeKiBPerReload !== null ? Number(slopeKiBPerReload.toFixed(4)) : null,
        earlyMedianWindow: `${halfStart}-${earlyWindowEnd}`,
        earlyMedianKiB,
        tailMedianWindow: `${tailWindowStart}-${cycles}`,
        tailMedianKiB,
        tailDeltaKiB: tailDeltaKiB !== null ? Number(tailDeltaKiB.toFixed(2)) : null,
        resourceDeltas,
        milestones,
        checks,
        passed,
        borderline,
        csvFile: path.basename(csvPath),
      })
    })
  })
}

async function main() {
  const opts = parseArgs(process.argv)
  fs.mkdirSync(opts.outDir, { recursive: true })

  const results = []
  for (let i = 1; i <= opts.iterations; i += 1) {
    console.log(`\n=== PR 2 Reload Convergence: Iteration ${i}/${opts.iterations} (${opts.cycles} reloads) ===`)
    const res = await runIteration({
      binary: opts.binary,
      appDir: opts.appDir,
      cycles: opts.cycles,
      outDir: opts.outDir,
      label: `iter-${i}`,
      timeoutMs: opts.timeoutMs,
    })
    results.push(res)
    console.log(
      `[iter-${i}] passed=${res.passed} borderline=${res.borderline} exit=${res.exitCode} ` +
        `durationMs=${res.durationMs} missing=${res.missingCyclesCount}/${res.missingRssCount} ` +
        `slope(${res.slopeWindow})=${res.slopeKiBPerReload} KiB/reload ` +
        `tailDelta=${res.tailDeltaKiB} KiB ` +
        `deltas=${JSON.stringify(res.resourceDeltas)}`,
    )
    for (const [m, sample] of Object.entries(res.milestones)) {
      console.log(
        `  cycle=${m}: VmRSS=${sample?.vmRssKiB ?? 'MISSING'} KiB, ` +
          `VmHWM=${sample?.vmHwmKiB ?? 'MISSING'} KiB, ` +
          `fd=${sample?.fdCount ?? 'MISSING'}, ` +
          `liveCtx=${sample?.liveContexts ?? 'MISSING'}, ` +
          `liveHandles=${sample?.liveHandles ?? 'MISSING'}, ` +
          `liveHostFns=${sample?.liveHostFunctions ?? 'MISSING'}, ` +
          `activeDocs=${sample?.activeDocs ?? 'MISSING'}`,
      )
    }
  }

  let extension = null
  const anyBorderline = results.some((r) => r.borderline)
  if (anyBorderline && opts.extendCycles > opts.cycles) {
    console.log(`\n=== Borderline slope/delta detected: extending to ${opts.extendCycles} reloads ===`)
    extension = await runIteration({
      binary: opts.binary,
      appDir: opts.appDir,
      cycles: opts.extendCycles,
      outDir: opts.outDir,
      label: `ext-${opts.extendCycles}`,
      timeoutMs: opts.timeoutMs * 3,
    })
    console.log(
      `[ext-${opts.extendCycles}] passed=${extension.passed} slope=${extension.slopeKiBPerReload} KiB/reload tailDelta=${extension.tailDeltaKiB} KiB`,
    )
  }

  const allPassed =
    results.every((r) => r.passed) && (extension === null || extension.passed)

  const summary = {
    generatedAt: new Date().toISOString(),
    binary: opts.binary,
    appDir: opts.appDir,
    cycles: opts.cycles,
    iterations: opts.iterations,
    thresholds: {
      maxSlopeKiBPerReload: 1.0,
      maxTailMedianDeltaKiB: 2048.0,
      zeroOldGenAccumulation: true,
    },
    host: {
      platform: process.platform,
      arch: process.arch,
      release: os.release(),
      cpus: os.cpus().length,
      totalMemMiB: Math.round(os.totalmem() / (1024 * 1024)),
    },
    allPassed,
    results,
    extension,
  }

  const summaryPath = path.join(opts.outDir, 'summary.json')
  fs.writeFileSync(summaryPath, JSON.stringify(summary, null, 2) + '\n')
  console.log(`\nWrote ${summaryPath} (allPassed=${allPassed})`)
  if (!allPassed) {
    process.exit(1)
  }
}

main().catch((err) => {
  console.error(err)
  process.exit(1)
})
