#!/usr/bin/env node
/**
 * Linux /proc process-tree memory & CPU profiler (RSS, PSS, Private_Dirty, VmHWM, FDs, CPU).
 *
 * Enforces strict measurement integrity:
 * - Never substitutes VmRSS for PSS when /proc/<pid>/smaps_rollup is unreadable.
 * - Never substitutes 0 for missing fields (uses null).
 * - Verifies (pid, startTimeTicks) before and after reading smaps_rollup to distinguish
 *   exited_during_sampling, pid_reused, permission_denied, read_error, and measurement_loss.
 * - Separates Scope 1 (target emoon/dsh tree), Scope 2 (harness), and Scope 3 (full tree).
 * - Never sums non-concurrent VmHWM across processes into a tree peak.
 * - Reports explicit smaps_rollup coverage ("complete" | "partial" | "missing") and coverageRatio.
 *
 * Usage:
 *   node scripts/bench/memory.mjs --pid <pid> [--interval-ms 100] [--duration-ms 0] [--target-bin <path>] --out <file.json>
 */

import { readdirSync, readFileSync, readlinkSync, writeFileSync } from 'node:fs'
import { basename, resolve } from 'node:path'
import { pathToFileURL } from 'node:url'
import { parseArgs } from 'node:util'
import { setTimeout as delay } from 'node:timers/promises'

export function parseKbField(text, name) {
  const m = new RegExp(`^${name}:\\s+(\\d+)\\s+kB`, 'm').exec(text)
  return m ? Number(m[1]) : null
}

export function parseStatusFields(text) {
  const ppidM = /^PPid:\s+(\d+)/m.exec(text)
  const thrM = /^Threads:\s+(\d+)/m.exec(text)
  const nameM = /^Name:\s+(.+)$/m.exec(text)
  return {
    name: nameM ? nameM[1].trim() : '',
    ppid: ppidM ? Number(ppidM[1]) : null,
    threads: thrM ? Number(thrM[1]) : null,
    rssKb: parseKbField(text, 'VmRSS'),
    vmHwmKb: parseKbField(text, 'VmHWM'),
    vmSizeKb: parseKbField(text, 'VmSize'),
  }
}

export function parseSmapsRollup(text) {
  return {
    rssKb: parseKbField(text, 'Rss'),
    pssKb: parseKbField(text, 'Pss'),
    pssAnonKb: parseKbField(text, 'Pss_Anon'),
    pssFileKb: parseKbField(text, 'Pss_File'),
    pssShmemKb: parseKbField(text, 'Pss_Shmem'),
    sharedCleanKb: parseKbField(text, 'Shared_Clean'),
    sharedDirtyKb: parseKbField(text, 'Shared_Dirty'),
    privateCleanKb: parseKbField(text, 'Private_Clean'),
    privateDirtyKb: parseKbField(text, 'Private_Dirty'),
  }
}

export function parseProcStat(text) {
  const rparen = text.lastIndexOf(')')
  if (rparen === -1) return { utimeTicks: null, stimeTicks: null, startTimeTicks: null }
  const fields = text.slice(rparen + 2).trim().split(/\s+/)
  // After 'pid (comm) ', fields[0] is state (field 3):
  // field 14 = utime (fields[11]), field 15 = stime (fields[12]), field 22 = starttime (fields[19])
  const parseNum = (idx) => {
    if (fields[idx] === undefined) return null
    const v = Number(fields[idx])
    return Number.isFinite(v) ? v : null
  }
  return {
    utimeTicks: parseNum(11),
    stimeTicks: parseNum(12),
    startTimeTicks: parseNum(19),
  }
}

export function parseProcStatCpuTicks(text) {
  const st = parseProcStat(text)
  return {
    utimeTicks: st.utimeTicks ?? 0,
    stimeTicks: st.stimeTicks ?? 0,
    startTimeTicks: st.startTimeTicks,
  }
}

const DEFAULT_PROC_FS = {
  readdirSync,
  readFileSync,
  readlinkSync,
}

function listProcessTree(rootPid, procFs = DEFAULT_PROC_FS) {
  const all = new Map()
  for (const name of procFs.readdirSync('/proc')) {
    if (!/^\d+$/.test(name)) continue
    const pid = Number(name)
    try {
      const statusText = procFs.readFileSync(`/proc/${pid}/status`, 'utf8')
      const status = parseStatusFields(statusText)
      all.set(pid, status)
    } catch {
      // process exited or unreadable during /proc scan
    }
  }
  if (!all.has(rootPid)) return []
  const tree = new Set([rootPid])
  let added = true
  while (added) {
    added = false
    for (const [pid, st] of all.entries()) {
      if (!tree.has(pid) && st.ppid !== null && tree.has(st.ppid)) {
        tree.add(pid)
        added = true
      }
    }
  }
  return [...tree].map((pid) => ({ pid, status: all.get(pid) }))
}

function isHarnessName(name) {
  const lower = (name || '').toLowerCase()
  return lower === 'node' || lower === 'xvfb' || lower === 'xauth' || lower === 'sh' || lower === 'bash'
}

export function classifyProcessTree(procs, opts = {}) {
  const targetBin = opts.targetBin ? resolve(opts.targetBin) : ''
  const targetBinBase = targetBin ? basename(targetBin) : ''
  const byPid = new Map(procs.map((p) => [p.pid, p]))
  const targetRoots = new Set()

  if (opts.rootIsTarget && opts.rootPid !== undefined && byPid.has(opts.rootPid)) {
    targetRoots.add(opts.rootPid)
  } else {
    for (const p of procs) {
      const exeBase = p.exe ? basename(p.exe) : ''
      if (targetBin) {
        if (
          p.exe === targetBin ||
          (targetBinBase && exeBase === targetBinBase) ||
          (p.cmdline && (p.cmdline === targetBin || p.cmdline.startsWith(`${targetBin} `)))
        ) {
          targetRoots.add(p.pid)
        }
      } else if (!isHarnessName(p.name) && !isHarnessName(exeBase)) {
        if (/^(?:dsh-|emoon)/i.test(p.name) || /^(?:dsh-|emoon)/i.test(exeBase)) {
          targetRoots.add(p.pid)
        }
      }
    }
  }

  const targetSet = new Set(targetRoots)
  let added = true
  while (added) {
    added = false
    for (const p of procs) {
      if (!targetSet.has(p.pid) && p.ppid !== null && targetSet.has(p.ppid)) {
        targetSet.add(p.pid)
        added = true
      }
    }
  }

  const target = []
  const harness = []
  for (const p of procs) {
    if (targetSet.has(p.pid)) {
      p.scope = 'target'
      target.push(p)
    } else {
      p.scope = 'harness'
      harness.push(p)
    }
  }
  return { target, harness, full: procs }
}

export function aggregateScope(procs) {
  if (procs.length === 0) {
    return {
      processCount: 0,
      smapsReadableCount: 0,
      exitedDuringSamplingCount: 0,
      pidReusedCount: 0,
      permissionDeniedCount: 0,
      readErrorCount: 0,
      measurementLossCount: 0,
      coverage: 'missing',
      totalRssKb: null,
      totalPssKb: null,
      totalPssAnonKb: null,
      totalPssFileKb: null,
      totalPrivateDirtyKb: null,
      knownPssKb: null,
      maxProcessVmHwmKb: null,
      totalThreads: 0,
      totalFds: 0,
    }
  }

  let smapsReadableCount = 0
  let exitedDuringSamplingCount = 0
  let pidReusedCount = 0
  let permissionDeniedCount = 0
  let readErrorCount = 0
  let measurementLossCount = 0
  let rssComplete = true
  let totalRssKb = 0
  let pssAnonComplete = true
  let pssFileComplete = true
  let privateDirtyComplete = true
  let sumPssKb = 0
  let sumPssAnonKb = 0
  let sumPssFileKb = 0
  let sumPrivateDirtyKb = 0
  let maxProcessVmHwmKb = null
  let totalThreads = 0
  let totalFds = 0

  for (const p of procs) {
    if (p.sampleStatus === 'exited_during_sampling') exitedDuringSamplingCount += 1
    else if (p.sampleStatus === 'pid_reused') pidReusedCount += 1
    else if (p.sampleStatus === 'permission_denied') permissionDeniedCount += 1
    else if (p.sampleStatus === 'read_error') readErrorCount += 1
    else if (p.sampleStatus === 'measurement_loss') measurementLossCount += 1

    if (p.sampleStatus !== 'pid_reused' && typeof p.rssKb === 'number') totalRssKb += p.rssKb
    else rssComplete = false

    const validSmaps = p.sampleStatus === 'complete' && p.pssSource === 'smaps_rollup'
    if (validSmaps && typeof p.pssKb === 'number') {
      smapsReadableCount += 1
      sumPssKb += p.pssKb
    }
    if (validSmaps && typeof p.pssAnonKb === 'number') sumPssAnonKb += p.pssAnonKb
    else pssAnonComplete = false

    if (validSmaps && typeof p.pssFileKb === 'number') sumPssFileKb += p.pssFileKb
    else pssFileComplete = false

    if (validSmaps && typeof p.privateDirtyKb === 'number') sumPrivateDirtyKb += p.privateDirtyKb
    else privateDirtyComplete = false

    if (typeof p.vmHwmKb === 'number') {
      maxProcessVmHwmKb = maxProcessVmHwmKb === null ? p.vmHwmKb : Math.max(maxProcessVmHwmKb, p.vmHwmKb)
    }
    if (typeof p.threads === 'number') totalThreads += p.threads
    if (typeof p.fdCount === 'number') totalFds += p.fdCount
  }

  const coverage = smapsReadableCount === procs.length
    ? 'complete'
    : (smapsReadableCount > 0 ? 'partial' : 'missing')

  return {
    processCount: procs.length,
    smapsReadableCount,
    exitedDuringSamplingCount,
    pidReusedCount,
    permissionDeniedCount,
    readErrorCount,
    measurementLossCount,
    coverage,
    totalRssKb: rssComplete ? totalRssKb : null,
    totalPssKb: coverage === 'complete' ? sumPssKb : null,
    totalPssAnonKb: coverage === 'complete' && pssAnonComplete ? sumPssAnonKb : null,
    totalPssFileKb: coverage === 'complete' && pssFileComplete ? sumPssFileKb : null,
    totalPrivateDirtyKb: coverage === 'complete' && privateDirtyComplete ? sumPrivateDirtyKb : null,
    knownPssKb: smapsReadableCount > 0 ? sumPssKb : null,
    maxProcessVmHwmKb,
    totalThreads,
    totalFds,
  }
}

function readStatSafe(procFs, pid) {
  try {
    const stat = parseProcStat(procFs.readFileSync(`/proc/${pid}/stat`, 'utf8'))
    return { ok: true, stat, code: null }
  } catch (err) {
    return { ok: false, stat: { utimeTicks: null, stimeTicks: null, startTimeTicks: null }, code: err?.code || 'UNAVAILABLE' }
  }
}

export function sampleProcessTree(rootPid, tMs = Date.now(), opts = {}) {
  const procFs = opts.procFs ?? DEFAULT_PROC_FS
  const members = listProcessTree(rootPid, procFs)
  if (members.length === 0) return null
  const procs = []

  for (const { pid, status } of members) {
    const statBefore = readStatSafe(procFs, pid)

    let smaps = null
    let smapsError = null
    try {
      smaps = parseSmapsRollup(procFs.readFileSync(`/proc/${pid}/smaps_rollup`, 'utf8'))
    } catch (err) {
      smapsError = err?.code || 'UNAVAILABLE'
    }

    let fdCount = null
    try {
      fdCount = procFs.readdirSync(`/proc/${pid}/fd`).length
    } catch {}
    let exe = ''
    try {
      exe = procFs.readlinkSync(`/proc/${pid}/exe`)
    } catch {}
    let cmdline = ''
    try {
      cmdline = procFs.readFileSync(`/proc/${pid}/cmdline`, 'utf8').replace(/\0/g, ' ').trim().slice(0, 200)
    } catch {}

    const statAfter = readStatSafe(procFs, pid)
    const stat = statAfter.ok ? statAfter.stat : statBefore.stat

    const hasValidSmapsPss = smaps !== null && typeof smaps.pssKb === 'number'
    if (!hasValidSmapsPss && !smapsError) smapsError = 'MISSING_PSS_FIELD'

    let sampleStatus = 'complete'
    const pidReused =
      statBefore.ok &&
      statAfter.ok &&
      statBefore.stat.startTimeTicks !== null &&
      statAfter.stat.startTimeTicks !== null &&
      statBefore.stat.startTimeTicks !== statAfter.stat.startTimeTicks

    if (pidReused) {
      sampleStatus = 'pid_reused'
      smapsError = 'PID_REUSED'
    } else if (
      (!statBefore.ok && (statBefore.code === 'ENOENT' || statBefore.code === 'ESRCH')) ||
      (!statAfter.ok && (statAfter.code === 'ENOENT' || statAfter.code === 'ESRCH'))
    ) {
      sampleStatus = 'exited_during_sampling'
      if (!smapsError) smapsError = statAfter.code || statBefore.code
    } else if (smapsError === 'ENOENT' || smapsError === 'ESRCH') {
      sampleStatus = statAfter.ok ? 'measurement_loss' : 'exited_during_sampling'
    } else if (
      smapsError === 'EACCES' ||
      smapsError === 'EPERM' ||
      statBefore.code === 'EACCES' ||
      statBefore.code === 'EPERM' ||
      statAfter.code === 'EACCES' ||
      statAfter.code === 'EPERM'
    ) {
      sampleStatus = 'permission_denied'
      if (!smapsError) smapsError = statAfter.code || statBefore.code
    } else if (!statBefore.ok || !statAfter.ok) {
      sampleStatus = 'read_error'
      if (!smapsError) smapsError = statAfter.code || statBefore.code || 'STAT_READ_ERROR'
    } else if (statBefore.stat.startTimeTicks === null || statAfter.stat.startTimeTicks === null) {
      sampleStatus = 'measurement_loss'
      if (!smapsError) smapsError = 'MISSING_START_TIME_TICKS'
    } else if (smapsError === 'MISSING_PSS_FIELD') {
      sampleStatus = 'measurement_loss'
    } else if (smapsError !== null) {
      sampleStatus = 'read_error'
    }

    const usableSmaps = sampleStatus === 'complete' && hasValidSmapsPss
    const pssSource = usableSmaps ? 'smaps_rollup' : 'unavailable'
    const rssKb = usableSmaps && typeof smaps.rssKb === 'number' ? smaps.rssKb : (sampleStatus === 'pid_reused' ? null : status.rssKb)
    const processKey = stat.startTimeTicks !== null ? `${pid}:${stat.startTimeTicks}` : `${pid}:unknown`

    procs.push({
      pid,
      ppid: status.ppid,
      processKey,
      startTimeTicks: stat.startTimeTicks,
      name: status.name,
      exe,
      cmdline,
      rssKb,
      pssKb: usableSmaps ? smaps.pssKb : null,
      pssAnonKb: usableSmaps ? smaps.pssAnonKb : null,
      pssFileKb: usableSmaps ? smaps.pssFileKb : null,
      pssShmemKb: usableSmaps ? smaps.pssShmemKb : null,
      privateDirtyKb: usableSmaps ? smaps.privateDirtyKb : null,
      pssSource,
      smapsError,
      sampleStatus,
      vmHwmKb: status.vmHwmKb,
      threads: status.threads,
      fdCount,
      utimeTicks: stat.utimeTicks,
      stimeTicks: stat.stimeTicks,
    })
  }

  const classified = classifyProcessTree(procs, { ...opts, rootPid })
  const targetAgg = aggregateScope(classified.target)
  const harnessAgg = aggregateScope(classified.harness)
  const fullAgg = aggregateScope(classified.full)

  return {
    tMs,
    processCount: fullAgg.processCount,
    smapsReadableCount: fullAgg.smapsReadableCount,
    exitedDuringSamplingCount: fullAgg.exitedDuringSamplingCount,
    pidReusedCount: fullAgg.pidReusedCount,
    permissionDeniedCount: fullAgg.permissionDeniedCount,
    readErrorCount: fullAgg.readErrorCount,
    measurementLossCount: fullAgg.measurementLossCount,
    coverage: fullAgg.coverage,
    totalRssKb: fullAgg.totalRssKb,
    totalPssKb: fullAgg.totalPssKb,
    totalPssAnonKb: fullAgg.totalPssAnonKb,
    totalPssFileKb: fullAgg.totalPssFileKb,
    totalPrivateDirtyKb: fullAgg.totalPrivateDirtyKb,
    knownPssKb: fullAgg.knownPssKb,
    maxProcessVmHwmKb: fullAgg.maxProcessVmHwmKb,
    totalThreads: fullAgg.totalThreads,
    totalFds: fullAgg.totalFds,
    scopes: {
      target: targetAgg,
      harness: harnessAgg,
      full: fullAgg,
    },
    procs,
  }
}

function summarizeScopeSeries(scopeSamples, timestamps = []) {
  const indexed = scopeSamples
    .map((s, idx) => ({ s, tMs: timestamps[idx] ?? null }))
    .filter(({ s }) => s && s.processCount > 0)

  if (indexed.length === 0) {
    return {
      sampleCount: 0,
      coverage: 'missing',
      coverageRatio: 0,
      completeSampleCount: 0,
      partialSampleCount: 0,
      missingSampleCount: 0,
      completeSamples: 0,
      partialSamples: 0,
      missingSamples: 0,
      exitedDuringSampling: 0,
      pidReusedCount: 0,
      permissionDeniedCount: 0,
      readErrorCount: 0,
      measurementLossCount: 0,
      validMeasurementDurationMs: null,
      processCount: 0,
      peakRssKb: null,
      peakPssKb: null,
      peakPssAnonKb: null,
      peakPssFileKb: null,
      peakPrivateDirtyKb: null,
      maxProcessVmHwmKb: null,
      peakFds: null,
      maxProcessCount: 0,
    }
  }

  const nonEmpty = indexed.map(({ s }) => s)
  const completeEntries = indexed.filter(({ s }) => s.coverage === 'complete')
  const completeCount = completeEntries.length
  const partialCount = nonEmpty.filter((s) => s.coverage === 'partial').length
  const missingCount = nonEmpty.filter((s) => s.coverage === 'missing').length
  const exitedDuringSampling = nonEmpty.reduce((acc, s) => acc + (s.exitedDuringSamplingCount ?? 0), 0)
  const pidReusedCount = nonEmpty.reduce((acc, s) => acc + (s.pidReusedCount ?? 0), 0)
  const permissionDeniedCount = nonEmpty.reduce((acc, s) => acc + (s.permissionDeniedCount ?? 0), 0)
  const readErrorCount = nonEmpty.reduce((acc, s) => acc + (s.readErrorCount ?? 0), 0)
  const measurementLossCount = nonEmpty.reduce((acc, s) => acc + (s.measurementLossCount ?? 0), 0)

  const coverage = completeCount === nonEmpty.length
    ? 'complete'
    : ((completeCount + partialCount) > 0 ? 'partial' : 'missing')

  const validTimes = completeEntries
    .map(({ tMs }) => tMs)
    .filter((t) => typeof t === 'number' && Number.isFinite(t))
  const validMeasurementDurationMs =
    validTimes.length >= 2 ? validTimes[validTimes.length - 1] - validTimes[0] : (validTimes.length === 1 ? 0 : null)

  const maxNullable = (vals) => {
    const nums = vals.filter((v) => typeof v === 'number' && Number.isFinite(v))
    return nums.length > 0 ? nums.reduce((m, v) => Math.max(m, v), nums[0]) : null
  }
  const maxProcessCount = nonEmpty.reduce((m, s) => Math.max(m, s.processCount), 0)

  return {
    sampleCount: nonEmpty.length,
    coverage,
    coverageRatio: Number((completeCount / nonEmpty.length).toFixed(4)),
    completeSampleCount: completeCount,
    partialSampleCount: partialCount,
    missingSampleCount: missingCount,
    completeSamples: completeCount,
    partialSamples: partialCount,
    missingSamples: missingCount,
    exitedDuringSampling,
    pidReusedCount,
    permissionDeniedCount,
    readErrorCount,
    measurementLossCount,
    validMeasurementDurationMs,
    processCount: maxProcessCount,
    peakRssKb: maxNullable(nonEmpty.map((s) => s.totalRssKb)),
    peakPssKb: coverage === 'complete' ? maxNullable(nonEmpty.map((s) => s.totalPssKb)) : null,
    peakPssAnonKb: coverage === 'complete' ? maxNullable(nonEmpty.map((s) => s.totalPssAnonKb)) : null,
    peakPssFileKb: coverage === 'complete' ? maxNullable(nonEmpty.map((s) => s.totalPssFileKb)) : null,
    peakPrivateDirtyKb: coverage === 'complete' ? maxNullable(nonEmpty.map((s) => s.totalPrivateDirtyKb)) : null,
    maxProcessVmHwmKb: maxNullable(nonEmpty.map((s) => s.maxProcessVmHwmKb)),
    peakFds: maxNullable(nonEmpty.map((s) => s.totalFds)),
    maxProcessCount,
  }
}

export function summarizeSamples(samples) {
  if (samples.length === 0) {
    const emptyScope = summarizeScopeSeries([])
    return {
      ...emptyScope,
      uniqueProcessKeys: 0,
      scopes: {
        target: emptyScope,
        harness: emptyScope,
        full: emptyScope,
      },
    }
  }

  const timestamps = samples.map((s) => s?.tMs ?? null)
  const fullList = samples.map((s) => s.scopes?.full ?? {
    processCount: s.processCount ?? 0,
    exitedDuringSamplingCount: s.exitedDuringSamplingCount ?? 0,
    pidReusedCount: s.pidReusedCount ?? 0,
    permissionDeniedCount: s.permissionDeniedCount ?? 0,
    readErrorCount: s.readErrorCount ?? 0,
    measurementLossCount: s.measurementLossCount ?? 0,
    coverage: s.coverage ?? (typeof s.totalPssKb === 'number' ? 'complete' : 'missing'),
    totalRssKb: s.totalRssKb ?? null,
    totalPssKb: s.totalPssKb ?? null,
    totalPssAnonKb: s.totalPssAnonKb ?? null,
    totalPssFileKb: s.totalPssFileKb ?? null,
    totalPrivateDirtyKb: s.totalPrivateDirtyKb ?? null,
    maxProcessVmHwmKb: s.maxProcessVmHwmKb ?? null,
    totalFds: s.totalFds ?? null,
  })
  const targetList = samples.map((s) => s.scopes?.target ?? null)
  const harnessList = samples.map((s) => s.scopes?.harness ?? null)

  const fullSummary = summarizeScopeSeries(fullList, timestamps)
  const targetSummary = summarizeScopeSeries(targetList, timestamps)
  const harnessSummary = summarizeScopeSeries(harnessList, timestamps)

  const uniqueKeys = new Set()
  for (const s of samples) {
    for (const p of (s.procs ?? [])) {
      if (p.processKey) uniqueKeys.add(p.processKey)
    }
  }

  return {
    ...fullSummary,
    sampleCount: samples.length,
    uniqueProcessKeys: uniqueKeys.size,
    scopes: {
      target: targetSummary,
      harness: harnessSummary,
      full: fullSummary,
    },
    lastSample: samples.at(-1),
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  const { values } = parseArgs({
    options: {
      pid: { type: 'string', default: '' },
      'interval-ms': { type: 'string', default: '100' },
      'duration-ms': { type: 'string', default: '0' },
      'target-bin': { type: 'string', default: '' },
      'root-is-target': { type: 'boolean', default: false },
      out: { type: 'string', default: '' },
    },
  })
  const rootPid = Number(values.pid)
  const intervalMs = Math.max(50, Number(values['interval-ms']) || 100)
  const durationMs = Math.max(0, Number(values['duration-ms']) || 0)
  if (!Number.isInteger(rootPid) || rootPid <= 0 || !values.out) {
    console.error('Usage: memory.mjs --pid <pid> [--interval-ms 100] [--duration-ms 0] [--target-bin <path>] --out <file.json>')
    process.exit(2)
  }

  const startMs = Date.now()
  const samples = []
  let stopping = false
  process.on('SIGTERM', () => { stopping = true })
  process.on('SIGINT', () => { stopping = true })

  while (!stopping) {
    const now = Date.now()
    const snap = sampleProcessTree(rootPid, now - startMs, {
      targetBin: values['target-bin'] || '',
      rootIsTarget: Boolean(values['root-is-target']),
    })
    if (!snap) break
    samples.push(snap)
    if (durationMs > 0 && now - startMs >= durationMs) break
    await delay(intervalMs)
  }

  const report = {
    schema: 3,
    rootPid,
    targetBin: values['target-bin'] || null,
    intervalMs,
    generatedAt: new Date().toISOString(),
    summary: summarizeSamples(samples),
    samples,
  }
  writeFileSync(resolve(values.out), JSON.stringify(report, null, 2) + '\n')
}
