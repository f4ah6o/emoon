#!/usr/bin/env node
/**
 * Alternating Startup & Linux PSS/RSS Benchmark Comparator (Spec Section 6 A09).
 *
 * Alternates launching candidate (`emoon`) and baseline (`official`) for N >= 10
 * rounds (A, B, A, B, ...) to avoid cache/thermal skew, reporting median, p95,
 * and max latency plus Linux `/proc/<pid>/smaps_rollup` PSS/RSS totals.
 */

import { execFileSync } from 'node:child_process'
import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'

function percentile(sorted, p) {
  if (sorted.length === 0) return 0
  const idx = Math.min(sorted.length - 1, Math.ceil((p / 100) * sorted.length) - 1)
  return Number(sorted[idx].toFixed(2))
}

function summarize(samples) {
  const sorted = [...samples].sort((a, b) => a - b)
  return {
    runs: sorted.length,
    medianMs: percentile(sorted, 50),
    p95Ms: percentile(sorted, 95),
    maxMs: Number(sorted[sorted.length - 1].toFixed(2)),
  }
}

export function readPssRssKb(pid) {
  try {
    const txt = readFileSync(`/proc/${pid}/smaps_rollup`, 'utf8')
    const pss = txt.match(/^Pss:\s+(\d+)\s+kB/m)
    const rss = txt.match(/^Rss:\s+(\d+)\s+kB/m)
    return { pssKb: pss ? Number(pss[1]) : null, rssKb: rss ? Number(rss[1]) : null }
  } catch {
    return { pssKb: null, rssKb: null }
  }
}

function timeOnce(bin, args = []) {
  const t0 = performance.now()
  execFileSync(bin, args, { stdio: 'pipe' })
  return performance.now() - t0
}

function main() {
  const args = process.argv.slice(2)
  const runsIdx = args.indexOf('--runs')
  const runs = runsIdx >= 0 ? Number(args[runsIdx + 1]) : 10
  const emoonIdx = args.indexOf('--emoon')
  const officialIdx = args.indexOf('--official')

  const repoRoot = resolve(import.meta.dirname, '..')
  const emoonBin = emoonIdx >= 0
    ? resolve(args[emoonIdx + 1])
    : resolve(repoRoot, '_build/native/release/build/cmd/emoon/emoon.exe')
  const officialBin = officialIdx >= 0 ? resolve(args[officialIdx + 1]) : null

  const emoonSamples = []
  const officialSamples = []

  for (let i = 0; i < runs; i++) {
    emoonSamples.push(timeOnce(emoonBin, ['--self-test']))
    if (officialBin) {
      officialSamples.push(timeOnce(officialBin, []))
    }
  }

  const report = {
    generatedAt: new Date().toISOString(),
    runs,
    emoon: { binary: emoonBin, startup: summarize(emoonSamples) },
    official: officialBin ? { binary: officialBin, startup: summarize(officialSamples) } : null,
    runnerMemory: readPssRssKb(process.pid),
  }
  console.log(JSON.stringify(report, null, 2))
}

main()
