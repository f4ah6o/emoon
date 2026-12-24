#!/usr/bin/env node
/**
 * Linux /proc process-tree memory & CPU profiler (RSS, PSS, Private_Dirty, VmHWM, FDs, CPU).
 *
 * Samples a target root PID and all its descendants at a fixed interval until
 * the root PID exits (or --duration-ms elapses), writing a JSON summary +
 * time-series suitable for before/after comparison.
 *
 * Usage:
 *   node scripts/bench/memory.mjs --pid <pid> [--interval-ms 250] [--duration-ms 0] --out <file.json>
 */

import { readdirSync, readFileSync, readlinkSync, writeFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { pathToFileURL } from 'node:url'
import { parseArgs } from 'node:util'
import { setTimeout as delay } from 'node:timers/promises'

export function parseKbField(text, name) {
  const m = new RegExp(`^${name}:\\s+(\\d+)\\s+kB`, 'm').exec(text)
  return m ? Number(m[1]) : 0
}

export function parseStatusFields(text) {
  const ppidM = /^PPid:\s+(\d+)/m.exec(text)
  const thrM = /^Threads:\s+(\d+)/m.exec(text)
  const nameM = /^Name:\s+(.+)$/m.exec(text)
  return {
    name: nameM ? nameM[1].trim() : '',
    ppid: ppidM ? Number(ppidM[1]) : -1,
    threads: thrM ? Number(thrM[1]) : 0,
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

export function parseProcStatCpuTicks(text) {
  const rparen = text.lastIndexOf(')')
  if (rparen === -1) return { utimeTicks: 0, stimeTicks: 0 }
  const fields = text.slice(rparen + 2).trim().split(/\s+/)
  // fields[11] = utime (field 14), fields[12] = stime (field 15)
  return {
    utimeTicks: Number(fields[11] ?? 0) || 0,
    stimeTicks: Number(fields[12] ?? 0) || 0,
  }
}

function listProcessTree(rootPid) {
  const all = new Map()
  for (const name of readdirSync('/proc')) {
    if (!/^\d+$/.test(name)) continue
    const pid = Number(name)
    try {
      const statusText = readFileSync(`/proc/${pid}/status`, 'utf8')
      const status = parseStatusFields(statusText)
      all.set(pid, status)
    } catch {
      // process exited
    }
  }
  if (!all.has(rootPid)) return []
  const tree = new Set([rootPid])
  let added = true
  while (added) {
    added = false
    for (const [pid, st] of all.entries()) {
      if (!tree.has(pid) && tree.has(st.ppid)) {
        tree.add(pid)
        added = true
      }
    }
  }
  return [...tree].map((pid) => ({ pid, status: all.get(pid) }))
}

export function sampleProcessTree(rootPid, tMs = Date.now()) {
  const members = listProcessTree(rootPid)
  if (members.length === 0) return null
  const procs = []
  let totalRssKb = 0
  let totalPssKb = 0
  let totalPssAnonKb = 0
  let totalPssFileKb = 0
  let totalPrivateDirtyKb = 0
  let totalVmHwmKb = 0
  let totalFds = 0
  let totalThreads = 0

  for (const { pid, status } of members) {
    let smaps = null
    try {
      smaps = parseSmapsRollup(readFileSync(`/proc/${pid}/smaps_rollup`, 'utf8'))
    } catch {}
    let cpu = { utimeTicks: 0, stimeTicks: 0 }
    try {
      cpu = parseProcStatCpuTicks(readFileSync(`/proc/${pid}/stat`, 'utf8'))
    } catch {}
    let fdCount = 0
    try {
      fdCount = readdirSync(`/proc/${pid}/fd`).length
    } catch {}
    let exe = ''
    try {
      exe = readlinkSync(`/proc/${pid}/exe`)
    } catch {}
    let cmdline = ''
    try {
      cmdline = readFileSync(`/proc/${pid}/cmdline`, 'utf8').replace(/\0/g, ' ').trim().slice(0, 200)
    } catch {}

    const rssKb = smaps ? smaps.rssKb : status.rssKb
    const pssKb = smaps ? smaps.pssKb : status.rssKb
    const pssAnonKb = smaps ? smaps.pssAnonKb : 0
    const pssFileKb = smaps ? smaps.pssFileKb : 0
    const privateDirtyKb = smaps ? smaps.privateDirtyKb : 0

    totalRssKb += rssKb
    totalPssKb += pssKb
    totalPssAnonKb += pssAnonKb
    totalPssFileKb += pssFileKb
    totalPrivateDirtyKb += privateDirtyKb
    totalVmHwmKb += status.vmHwmKb
    totalFds += fdCount
    totalThreads += status.threads

    procs.push({
      pid,
      ppid: status.ppid,
      name: status.name,
      exe,
      cmdline,
      rssKb,
      pssKb,
      pssAnonKb,
      pssFileKb,
      privateDirtyKb,
      vmHwmKb: status.vmHwmKb,
      threads: status.threads,
      fdCount,
      utimeTicks: cpu.utimeTicks,
      stimeTicks: cpu.stimeTicks,
    })
  }

  return {
    tMs,
    processCount: procs.length,
    totalRssKb,
    totalPssKb,
    totalPssAnonKb,
    totalPssFileKb,
    totalPrivateDirtyKb,
    totalVmHwmKb,
    totalThreads,
    totalFds,
    procs,
  }
}

export function summarizeSamples(samples) {
  if (samples.length === 0) {
    return {
      sampleCount: 0,
      peakRssKb: 0,
      peakPssKb: 0,
      peakPssAnonKb: 0,
      peakPrivateDirtyKb: 0,
      peakVmHwmKb: 0,
      peakFds: 0,
      maxProcessCount: 0,
    }
  }
  const maxOf = (fn) => samples.reduce((m, s) => Math.max(m, fn(s)), 0)
  return {
    sampleCount: samples.length,
    peakRssKb: maxOf((s) => s.totalRssKb),
    peakPssKb: maxOf((s) => s.totalPssKb),
    peakPssAnonKb: maxOf((s) => s.totalPssAnonKb),
    peakPrivateDirtyKb: maxOf((s) => s.totalPrivateDirtyKb),
    peakVmHwmKb: maxOf((s) => s.totalVmHwmKb),
    peakFds: maxOf((s) => s.totalFds),
    maxProcessCount: maxOf((s) => s.processCount),
    lastSample: samples.at(-1),
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  const { values } = parseArgs({
    options: {
      pid: { type: 'string', default: '' },
      'interval-ms': { type: 'string', default: '250' },
      'duration-ms': { type: 'string', default: '0' },
      out: { type: 'string', default: '' },
    },
  })
  const rootPid = Number(values.pid)
  const intervalMs = Math.max(50, Number(values['interval-ms']) || 250)
  const durationMs = Math.max(0, Number(values['duration-ms']) || 0)
  if (!Number.isInteger(rootPid) || rootPid <= 0 || !values.out) {
    console.error('Usage: memory.mjs --pid <pid> [--interval-ms 250] [--duration-ms 0] --out <file.json>')
    process.exit(2)
  }

  const startMs = Date.now()
  const samples = []
  let stopping = false
  process.on('SIGTERM', () => { stopping = true })
  process.on('SIGINT', () => { stopping = true })

  while (!stopping) {
    const now = Date.now()
    const snap = sampleProcessTree(rootPid, now - startMs)
    if (!snap) break
    samples.push(snap)
    if (durationMs > 0 && now - startMs >= durationMs) break
    await delay(intervalMs)
  }

  const report = {
    schema: 1,
    rootPid,
    intervalMs,
    generatedAt: new Date().toISOString(),
    summary: summarizeSamples(samples),
    samples,
  }
  writeFileSync(resolve(values.out), JSON.stringify(report, null, 2) + '\n')
}
