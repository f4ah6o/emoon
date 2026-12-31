#!/usr/bin/env node
// PR 3 Startup & IPC Same-Runner ABBA Benchmark + Differential Verification Harness
//
// Measures:
// 1. IPC differential correctness across 4 channels (send/on, invoke/handle, sendSync, contextBridge)
//    comparing baseline vs candidate outputs.
// 2. Monotonic clock startup phase breakdown across:
//    - app-dir
//    - built-in VFS (default launch until first_frame_sync.done)
//    - packed miss (cold cache)
//    - packed hit (warm cache)
//    and single-factor comparison (template+compiled_cache vs new_cold vs no_compiled_cache).
// 3. Same-runner ABBA startup benchmark (>=30 runs each for baseline & candidate).
// 4. Same-runner ABBA IPC benchmark across 4 channels (>=10,000 round-trips post-warmup).

import { spawn, spawnSync } from 'node:child_process'
import {
  cpSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'

function parseArgs(argv) {
  const opts = {
    baseline: '',
    candidate: '',
    v1Packer: '',
    appDir: '',
    out: '_work/pr3-startup-ipc-abba',
    startupRuns: 30,
    ipcIters: 10000,
    ipcWarmup: 500,
    ipcBlocks: 4,
    factorRuns: 10,
    packedRuns: 12,
    enforceGates: true,
  }
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i]
    if (a === '--baseline') opts.baseline = resolve(argv[++i])
    else if (a === '--candidate') opts.candidate = resolve(argv[++i])
    else if (a === '--v1-packer') opts.v1Packer = resolve(argv[++i])
    else if (a === '--app-dir') opts.appDir = resolve(argv[++i])
    else if (a === '--out') opts.out = resolve(argv[++i])
    else if (a === '--startup-runs') opts.startupRuns = Number(argv[++i])
    else if (a === '--ipc-iters') opts.ipcIters = Number(argv[++i])
    else if (a === '--ipc-warmup') opts.ipcWarmup = Number(argv[++i])
    else if (a === '--ipc-blocks') opts.ipcBlocks = Number(argv[++i])
    else if (a === '--factor-runs') opts.factorRuns = Number(argv[++i])
    else if (a === '--packed-runs') opts.packedRuns = Number(argv[++i])
    else if (a === '--no-gates') opts.enforceGates = false
  }
  for (const [k, v] of [
    ['--baseline', opts.baseline],
    ['--candidate', opts.candidate],
    ['--app-dir', opts.appDir],
  ]) {
    if (!v || !existsSync(v)) {
      throw new Error(`Missing or non-existent ${k}: ${v}`)
    }
  }
  return opts
}

function percentile(sorted, p) {
  if (sorted.length === 0) return null
  const idx = (p / 100) * (sorted.length - 1)
  const lo = Math.floor(idx)
  const hi = Math.ceil(idx)
  if (lo === hi) return sorted[lo]
  return sorted[lo] + (sorted[hi] - sorted[lo]) * (idx - lo)
}

function summarize(values) {
  const clean = values.filter((v) => typeof v === 'number' && Number.isFinite(v))
  const sorted = clean.slice().sort((a, b) => a - b)
  if (sorted.length === 0) {
    return { n: 0, min: null, p50: null, p95: null, max: null, mean: null }
  }
  const sum = sorted.reduce((a, b) => a + b, 0)
  return {
    n: sorted.length,
    min: Number(sorted[0].toFixed(3)),
    p50: Number(percentile(sorted, 50).toFixed(3)),
    p95: Number(percentile(sorted, 95).toFixed(3)),
    max: Number(sorted[sorted.length - 1].toFixed(3)),
    mean: Number((sum / sorted.length).toFixed(3)),
  }
}

function parseTraceFile(tracePath) {
  if (!existsSync(tracePath)) return []
  const lines = readFileSync(tracePath, 'utf8').trim().split('\n').filter(Boolean)
  const events = []
  for (const line of lines) {
    try {
      events.push(JSON.parse(line))
    } catch (_e) {}
  }
  return events
}

function computePhaseDurations(events) {
  const byPhase = new Map()
  for (const ev of events) {
    if (!byPhase.has(ev.phase)) byPhase.set(ev.phase, ev.ts_ms)
  }
  const pairs = [
    ['unpack', 'main.unpack.start', 'main.unpack.done'],
    ['vfs', 'main.vfs.start', 'main.vfs.done'],
    ['manifest', 'main.manifest.start', 'main.manifest.done'],
    ['runtime', 'main.runtime.start', 'main.runtime.done'],
    ['main_realm_create', 'main.realm_create.start', 'main.realm_create.done'],
    ['main_host_register', 'main.host_register.start', 'main.host_register.done'],
    ['main_bootstrap_eval', 'main.bootstrap_eval.start', 'main.bootstrap_eval.done'],
    ['main_electron_factory_eval', 'main.electron_factory_eval.start', 'main.electron_factory_eval.done'],
    ['main_entry_eval', 'main.entry_eval.start', 'main.entry_eval.done'],
    ['window_create', 'window.create.start', 'window.create.done'],
    ['preload_dom_bootstrap', 'preload.dom_bootstrap.start', 'preload.dom_bootstrap.done'],
    ['preload_setup_eval', 'preload.setup_eval.start', 'preload.setup_eval.done'],
    ['preload_user_eval', 'preload.user_eval.start', 'preload.user_eval.done'],
    ['preload_bridge_expose', 'preload.bridge_expose.start', 'preload.bridge_expose.done'],
    ['document_html_css_init', 'document.html_css_init.start', 'document.html_css_init.done'],
    ['document_pre_script_layout', 'document.pre_script_layout.start', 'document.pre_script_layout.done'],
    ['renderer_dom_bootstrap', 'renderer.dom_bootstrap.start', 'renderer.dom_bootstrap.done'],
    ['renderer_dom_init', 'renderer.dom_init.start', 'renderer.dom_init.done'],
    ['renderer_user_scripts', 'renderer.user_scripts.start', 'renderer.user_scripts.done'],
    ['renderer_first_frame_sync', 'renderer.first_frame_sync.start', 'renderer.first_frame_sync.done'],
  ]
  const out = {}
  for (const [name, s, e] of pairs) {
    if (byPhase.has(s) && byPhase.has(e)) {
      out[name] = Number((byPhase.get(e) - byPhase.get(s)).toFixed(3))
    }
  }
  const startTs = byPhase.get('main.start')
  const firstFrameTs = byPhase.get('renderer.first_frame_sync.done')
  if (startTs !== undefined && firstFrameTs !== undefined) {
    out.trace_first_frame_ms = Number((firstFrameTs - startTs).toFixed(3))
  }
  return out
}

function aggregatePhases(phaseRows) {
  const keys = new Set()
  for (const row of phaseRows) {
    for (const k of Object.keys(row)) keys.add(k)
  }
  const agg = {}
  for (const k of keys) {
    const vals = phaseRows.map((r) => r[k]).filter((v) => typeof v === 'number')
    if (vals.length > 0) agg[k] = summarize(vals)
  }
  return agg
}

function extractTaggedJson(stdout, tag) {
  const lines = stdout.split('\n')
  const prefix = tag + ' '
  for (let i = lines.length - 1; i >= 0; i--) {
    const line = lines[i].trim()
    if (line.startsWith(prefix)) {
      return JSON.parse(line.slice(prefix.length))
    }
  }
  return null
}

function runEmoonOnce(bin, args, extraEnv, tracePath, timeoutMs = 120000) {
  if (tracePath && existsSync(tracePath)) rmSync(tracePath, { force: true })
  const env = { ...process.env, ...extraEnv }
  if (tracePath) env.EMOON_PERF_TRACE = tracePath
  const t0 = process.hrtime.bigint()
  const res = spawnSync(bin, args, {
    env,
    encoding: 'utf8',
    timeout: timeoutMs,
    maxBuffer: 16 * 1024 * 1024,
  })
  const wallMs = Number(process.hrtime.bigint() - t0) / 1e6
  if (res.error) throw res.error
  if (res.status !== 0) {
    throw new Error(
      `emoon failed (status=${res.status}) bin=${bin} args=${JSON.stringify(args)}\nSTDOUT:\n${res.stdout}\nSTDERR:\n${res.stderr}`,
    )
  }
  const events = tracePath ? parseTraceFile(tracePath) : []
  const phases = computePhaseDurations(events)
  return {
    wall_ms: Number(wallMs.toFixed(3)),
    stdout: res.stdout,
    stderr: res.stderr,
    phases,
  }
}

async function runBuiltinVfsUntilFirstFrame(bin, tracePath, timeoutMs = 20000) {
  if (existsSync(tracePath)) rmSync(tracePath, { force: true })
  const env = { ...process.env, EMOON_PERF_TRACE: tracePath }
  const t0 = process.hrtime.bigint()
  const child = spawn(bin, [], { env, stdio: ['ignore', 'pipe', 'pipe'] })
  let done = false
  return await new Promise((resolvePromise, rejectPromise) => {
    const poll = setInterval(() => {
      const events = parseTraceFile(tracePath)
      const hasFirstFrame = events.some((e) => e.phase === 'renderer.first_frame_sync.done')
      if (hasFirstFrame) {
        done = true
        clearInterval(poll)
        clearTimeout(timer)
        const wallMs = Number(process.hrtime.bigint() - t0) / 1e6
        child.kill('SIGTERM')
        resolvePromise({
          wall_ms: Number(wallMs.toFixed(3)),
          phases: computePhaseDurations(events),
        })
      }
    }, 15)
    const timer = setTimeout(() => {
      if (!done) {
        clearInterval(poll)
        child.kill('SIGKILL')
        rejectPromise(new Error('built-in VFS timed out waiting for renderer.first_frame_sync.done'))
      }
    }, timeoutMs)
    child.on('exit', () => {
      if (!done) {
        clearInterval(poll)
        clearTimeout(timer)
        const events = parseTraceFile(tracePath)
        const wallMs = Number(process.hrtime.bigint() - t0) / 1e6
        resolvePromise({
          wall_ms: Number(wallMs.toFixed(3)),
          phases: computePhaseDurations(events),
        })
      }
    })
  })
}

function pctReduction(base, cand) {
  if (base === null || cand === null || base === 0) return null
  return Number((((base - cand) / base) * 100).toFixed(2))
}

function pctRegression(base, cand) {
  if (base === null || cand === null || base === 0) return null
  return Number((((cand - base) / base) * 100).toFixed(2))
}

async function main() {
  const opts = parseArgs(process.argv.slice(2))
  mkdirSync(opts.out, { recursive: true })
  const scratch = mkdtempSync(join(tmpdir(), 'emoon-pr3-abba-'))

  try {
    // 1. IPC Differential Correctness (4 channels, baseline vs candidate)
    console.log('=== [1/4] IPC Differential Tests (4 channels: baseline vs candidate) ===')
    const diffBaseRun = runEmoonOnce(
      opts.baseline,
      ['--app-dir', opts.appDir],
      { PR3_MODE: 'ipc-diff', EMOON_USER_DATA_DIR: join(scratch, 'ud-diff-base') },
      null,
    )
    const diffCandRun = runEmoonOnce(
      opts.candidate,
      ['--app-dir', opts.appDir],
      { PR3_MODE: 'ipc-diff', EMOON_USER_DATA_DIR: join(scratch, 'ud-diff-cand') },
      null,
    )
    const diffBase = extractTaggedJson(diffBaseRun.stdout, 'PR3_DIFF_RESULT')
    const diffCand = extractTaggedJson(diffCandRun.stdout, 'PR3_DIFF_RESULT')
    const diffParity = JSON.stringify(diffBase) === JSON.stringify(diffCand)
    const diffAllPass = Boolean(
      diffBase &&
        diffCand &&
        diffParity &&
        diffCand.send_on?.ok &&
        diffCand.invoke_handle?.ok &&
        diffCand.send_sync?.ok &&
        diffCand.context_bridge?.ok,
    )
    const ipcDiffReport = {
      pass: diffAllPass,
      baseline_candidate_parity: diffParity,
      baseline: diffBase,
      candidate: diffCand,
    }
    writeFileSync(join(opts.out, 'ipc_diff.json'), JSON.stringify(ipcDiffReport, null, 2))
    console.log(`IPC diff pass=${diffAllPass} parity=${diffParity}`)

    // 2. Startup ABBA (app-dir, >=30 runs each)
    console.log(`=== [2/4] Startup ABBA (app-dir, ${opts.startupRuns} runs each) ===`)
    const startupRows = []
    const baseWall = []
    const candWall = []
    const basePhases = []
    const candPhases = []
    const traceFile = join(scratch, 'trace.jsonl')
    const udBase = join(scratch, 'ud-start-base')
    const udCand = join(scratch, 'ud-start-cand')

    // Build ABBA sequence of exact length startupRuns per side
    const seq = []
    const pairs = Math.floor(opts.startupRuns / 2)
    for (let b = 0; b < pairs; b++) {
      seq.push('A', 'B', 'B', 'A')
    }
    if (opts.startupRuns % 2 === 1) {
      seq.push('A', 'B')
    }

    for (let idx = 0; idx < seq.length; idx++) {
      const side = seq[idx]
      const bin = side === 'A' ? opts.baseline : opts.candidate
      const ud = side === 'A' ? udBase : udCand
      const r = runEmoonOnce(
        bin,
        ['--app-dir', opts.appDir],
        { PR3_MODE: 'startup', EMOON_USER_DATA_DIR: ud },
        traceFile,
      )
      startupRows.push({
        index: idx,
        side,
        wall_ms: r.wall_ms,
        trace_first_frame_ms: r.phases.trace_first_frame_ms ?? '',
      })
      if (side === 'A') {
        baseWall.push(r.wall_ms)
        basePhases.push(r.phases)
      } else {
        candWall.push(r.wall_ms)
        candPhases.push(r.phases)
      }
    }

    const startupCsv = [
      'index,side,wall_ms,trace_first_frame_ms',
      ...startupRows.map((r) => `${r.index},${r.side},${r.wall_ms},${r.trace_first_frame_ms}`),
    ].join('\n')
    writeFileSync(join(opts.out, 'startup_abba.csv'), startupCsv + '\n')

    const startupSummary = {
      runs_per_side: opts.startupRuns,
      baseline_wall: summarize(baseWall),
      candidate_wall: summarize(candWall),
      wall_p50_reduction_pct: pctReduction(summarize(baseWall).p50, summarize(candWall).p50),
      wall_p95_regression_pct: pctRegression(summarize(baseWall).p95, summarize(candWall).p95),
      baseline_phases: aggregatePhases(basePhases),
      candidate_phases: aggregatePhases(candPhases),
    }
    console.log(
      `Startup app-dir wall p50: base=${startupSummary.baseline_wall.p50}ms cand=${startupSummary.candidate_wall.p50}ms (${startupSummary.wall_p50_reduction_pct}% reduction, p95 reg=${startupSummary.wall_p95_regression_pct}%)`,
    )
    console.log('Startup app-dir candidate phase p50 (ms):')
    for (const [k, v] of Object.entries(startupSummary.candidate_phases)) {
      const b = startupSummary.baseline_phases[k]?.p50 ?? 'n/a'
      console.log(`  ${k}: base=${b}ms cand=${v.p50}ms (p95=${v.p95}ms)`)
    }

    // 2b. Built-in VFS & Packed miss/hit & Single-factor comparison (candidate)
    console.log('=== [2b/4] Startup Mode Breakdown (built-in VFS, packed miss/hit) & Single-Factor Comparison ===')
    const vfsRuns = []
    for (let i = 0; i < Math.min(5, opts.factorRuns); i++) {
      const r = await runBuiltinVfsUntilFirstFrame(opts.candidate, traceFile)
      vfsRuns.push(r)
    }

    let packedReport = { status: 'NOT_RUN' }
    if (opts.v1Packer && existsSync(opts.v1Packer)) {
      const packStage = join(scratch, 'pack-stage')
      mkdirSync(join(packStage, 'resources', 'app'), { recursive: true })
      cpSync(opts.appDir, join(packStage, 'resources', 'app'), { recursive: true })
      const packedCand = join(scratch, 'pr3-packed-cand')
      const packRes = spawnSync(
        opts.v1Packer,
        ['--runtime', opts.candidate, '--dir', packStage, '--out', packedCand, '--level', '3'],
        { encoding: 'utf8', timeout: 180000 },
      )
      if (packRes.status !== 0) {
        throw new Error(`v1 packer failed: ${packRes.stderr}`)
      }
      const missWall = []
      const missPhases = []
      for (let i = 0; i < Math.min(5, opts.packedRuns); i++) {
        const coldCache = join(scratch, `packed-miss-cache-${i}`)
        mkdirSync(coldCache, { recursive: true })
        const r = runEmoonOnce(
          packedCand,
          [],
          {
            PR3_MODE: 'startup',
            XDG_CACHE_HOME: coldCache,
            EMOON_USER_DATA_DIR: join(scratch, 'ud-packed'),
          },
          traceFile,
        )
        missWall.push(r.wall_ms)
        missPhases.push(r.phases)
      }
      const warmCache = join(scratch, 'packed-hit-cache')
      mkdirSync(warmCache, { recursive: true })
      // Prime cache once
      runEmoonOnce(
        packedCand,
        [],
        { PR3_MODE: 'startup', XDG_CACHE_HOME: warmCache, EMOON_USER_DATA_DIR: join(scratch, 'ud-packed') },
        traceFile,
      )
      const hitWall = []
      const hitPhases = []
      for (let i = 0; i < opts.packedRuns; i++) {
        const r = runEmoonOnce(
          packedCand,
          [],
          { PR3_MODE: 'startup', XDG_CACHE_HOME: warmCache, EMOON_USER_DATA_DIR: join(scratch, 'ud-packed') },
          traceFile,
        )
        hitWall.push(r.wall_ms)
        hitPhases.push(r.phases)
      }
      packedReport = {
        status: 'PASS',
        packed_miss_wall: summarize(missWall),
        packed_miss_phases: aggregatePhases(missPhases),
        packed_hit_wall: summarize(hitWall),
        packed_hit_phases: aggregatePhases(hitPhases),
      }
    }

    // Single-factor comparison on candidate: template+compiled (default) vs new_cold vs no_compiled_cache
    const factorModes = [
      { name: 'template_and_compiled_cache', env: {} },
      { name: 'new_cold_ctx', env: { EMOON_HEME_USE_COLD_CTX: '1' } },
      { name: 'disable_compiled_cache', env: { EMOON_HEME_DISABLE_COMPILED_CACHE: '1' } },
    ]
    const factorReport = {}
    for (const fm of factorModes) {
      const walls = []
      const phasesList = []
      for (let i = 0; i < opts.factorRuns; i++) {
        const r = runEmoonOnce(
          opts.candidate,
          ['--app-dir', opts.appDir],
          { PR3_MODE: 'startup', EMOON_USER_DATA_DIR: udCand, ...fm.env },
          traceFile,
        )
        walls.push(r.wall_ms)
        phasesList.push(r.phases)
      }
      factorReport[fm.name] = {
        wall: summarize(walls),
        phases: aggregatePhases(phasesList),
      }
    }

    const startupBreakdown = {
      app_dir_candidate_phases: startupSummary.candidate_phases,
      builtin_vfs: {
        wall_to_first_frame: summarize(vfsRuns.map((r) => r.wall_ms)),
        phases: aggregatePhases(vfsRuns.map((r) => r.phases)),
      },
      packed: packedReport,
      single_factor_comparison: factorReport,
    }
    writeFileSync(join(opts.out, 'startup_phases.json'), JSON.stringify(startupBreakdown, null, 2))

    // 3. IPC ABBA across 4 channels (>=10,000 round-trips post-warmup)
    console.log(`=== [3/4] IPC ABBA (4 channels x ${opts.ipcIters} iters post-${opts.ipcWarmup} warmup, ${opts.ipcBlocks} runs/side) ===`)
    const kinds = ['send_on', 'invoke_handle', 'send_sync', 'context_bridge']
    const ipcCsvRows = ['kind,index,side,total_ms,us_per_op,ops_per_sec,checksum']
    const ipcSummary = {}

    const ipcSeq = []
    const ipcPairs = Math.floor(opts.ipcBlocks / 2)
    for (let b = 0; b < ipcPairs; b++) ipcSeq.push('A', 'B', 'B', 'A')
    if (opts.ipcBlocks % 2 === 1) ipcSeq.push('A', 'B')

    for (const kind of kinds) {
      const baseMs = []
      const candMs = []
      const checksums = new Set()
      for (let idx = 0; idx < ipcSeq.length; idx++) {
        const side = ipcSeq[idx]
        const bin = side === 'A' ? opts.baseline : opts.candidate
        const ud = side === 'A' ? udBase : udCand
        const r = runEmoonOnce(
          bin,
          ['--app-dir', opts.appDir],
          {
            PR3_MODE: 'ipc-bench',
            PR3_IPC_KIND: kind,
            PR3_WARMUP: String(opts.ipcWarmup),
            PR3_ITERS: String(opts.ipcIters),
            EMOON_USER_DATA_DIR: ud,
          },
          null,
          300000,
        )
        const parsed = extractTaggedJson(r.stdout, 'PR3_IPC_BENCH_RESULT')
        if (!parsed) throw new Error(`Missing PR3_IPC_BENCH_RESULT for ${kind} side=${side}`)
        checksums.add(parsed.checksum)
        ipcCsvRows.push(
          `${kind},${idx},${side},${parsed.total_ms.toFixed(3)},${parsed.us_per_op.toFixed(3)},${parsed.ops_per_sec.toFixed(1)},${parsed.checksum}`,
        )
        if (side === 'A') baseMs.push(parsed.total_ms)
        else candMs.push(parsed.total_ms)
      }
      const bSum = summarize(baseMs)
      const cSum = summarize(candMs)
      ipcSummary[kind] = {
        iters: opts.ipcIters,
        warmup: opts.ipcWarmup,
        checksum_parity: checksums.size === 1,
        baseline_ms: bSum,
        candidate_ms: cSum,
        p50_reduction_pct: pctReduction(bSum.p50, cSum.p50),
        p95_regression_pct: pctRegression(bSum.p95, cSum.p95),
      }
      console.log(
        `IPC ${kind} (${opts.ipcIters} iters): base p50=${bSum.p50}ms cand p50=${cSum.p50}ms (${ipcSummary[kind].p50_reduction_pct}% reduction, p95 reg=${ipcSummary[kind].p95_regression_pct}%, checksum_parity=${checksums.size === 1})`,
      )
    }
    writeFileSync(join(opts.out, 'ipc_abba.csv'), ipcCsvRows.join('\n') + '\n')

    // 4. Gate evaluation
    const primaryStartupReductionOk =
      startupSummary.wall_p50_reduction_pct !== null && startupSummary.wall_p50_reduction_pct >= 15.0
    const startupP95Ok =
      startupSummary.wall_p95_regression_pct !== null && startupSummary.wall_p95_regression_pct <= 5.0
    const ipcChecksumParityOk = kinds.every((k) => ipcSummary[k].checksum_parity)
    const ipcP95Ok = kinds.every(
      (k) => ipcSummary[k].p95_regression_pct !== null && ipcSummary[k].p95_regression_pct <= 5.0,
    )
    const primaryIpcBestReduction = Math.max(
      ...kinds.map((k) => ipcSummary[k].p50_reduction_pct ?? -999),
    )
    const primaryIpcReductionOk = primaryIpcBestReduction >= 15.0

    const gates = {
      ipc_diff_pass: diffAllPass,
      ipc_checksum_parity: ipcChecksumParityOk,
      startup_p50_reduction_ge_15pct: primaryStartupReductionOk,
      startup_p95_regression_le_5pct: startupP95Ok,
      ipc_primary_p50_reduction_ge_15pct: primaryIpcReductionOk,
      ipc_all_p95_regression_le_5pct: ipcP95Ok,
      overall_pass:
        diffAllPass &&
        ipcChecksumParityOk &&
        primaryStartupReductionOk &&
        startupP95Ok &&
        primaryIpcReductionOk &&
        ipcP95Ok,
    }

    const fullSummary = {
      gates,
      ipc_diff: ipcDiffReport,
      startup_abba: startupSummary,
      startup_breakdown: startupBreakdown,
      ipc_abba: ipcSummary,
    }
    writeFileSync(join(opts.out, 'summary.json'), JSON.stringify(fullSummary, null, 2))
    console.log('=== [4/4] PR 3 Gate Summary ===')
    console.log(JSON.stringify(gates, null, 2))

    if (opts.enforceGates && !gates.overall_pass) {
      process.exitCode = 1
    }
  } finally {
    rmSync(scratch, { recursive: true, force: true, maxRetries: 5, retryDelay: 50 })
  }
}

main().catch((err) => {
  console.error(err)
  process.exit(1)
})
