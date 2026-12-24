#!/usr/bin/env node
/**
 * Statistical before/after comparator for same-runner emoon benchmarks.
 *
 * Refuses to emit improvement percentages for memory metrics whose smaps_rollup
 * coverage is not "complete" across all runs.
 *
 * Usage:
 *   node scripts/bench/compare.mjs --baseline <a.json> --candidate <b.json> \
 *     [--json-out <cmp.json>] [--md-out <cmp.md>]
 */

import { readFileSync, writeFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { pathToFileURL } from 'node:url'
import { parseArgs } from 'node:util'

export function stats(values) {
  const nums = values.filter((v) => typeof v === 'number' && Number.isFinite(v)).sort((a, b) => a - b)
  if (nums.length === 0) return null
  const n = nums.length
  const mid = Math.floor(n / 2)
  const median = n % 2 === 1 ? nums[mid] : (nums[mid - 1] + nums[mid]) / 2
  const mean = nums.reduce((a, b) => a + b, 0) / n
  const variance = n > 1 ? nums.reduce((a, x) => a + (x - mean) ** 2, 0) / (n - 1) : 0
  const p95Idx = Math.min(n - 1, Math.ceil(0.95 * n) - 1)
  return {
    n,
    min: nums[0],
    median: Number(median.toFixed(2)),
    mean: Number(mean.toFixed(2)),
    stdev: Number(Math.sqrt(variance).toFixed(2)),
    p95: nums[p95Idx],
    max: nums[n - 1],
  }
}

function aggregateCoverage(runs, covFn) {
  if (!runs.length) return 'missing'
  const covs = runs.map(covFn).filter((c) => typeof c === 'string')
  if (covs.length === 0) return 'complete' // legacy schema without explicit coverage field
  if (covs.length === runs.length && covs.every((c) => c === 'complete')) return 'complete'
  if (covs.some((c) => c === 'complete' || c === 'partial')) return 'partial'
  return 'missing'
}

export function compareMetric(name, unit, baseValues, candValues, opts = {}) {
  const base = stats(baseValues)
  const cand = stats(candValues)
  const baseCoverage = opts.baseCoverage ?? null
  const candCoverage = opts.candCoverage ?? null

  if (opts.requireCompleteCoverage && (baseCoverage !== 'complete' || candCoverage !== 'complete')) {
    return {
      name,
      unit,
      base,
      cand,
      delta: null,
      deltaPct: null,
      baseCoverage,
      candCoverage,
      invalidReason: 'incomplete_coverage',
    }
  }
  if (!base || !cand) {
    return { name, unit, base, cand, delta: null, deltaPct: null, baseCoverage, candCoverage, invalidReason: null }
  }
  const delta = Number((cand.median - base.median).toFixed(2))
  const deltaPct = base.median !== 0 ? Number(((delta / base.median) * 100).toFixed(2)) : null
  return { name, unit, base, cand, delta, deltaPct, baseCoverage, candCoverage, invalidReason: null }
}

export function compareSeries(baselineRuns, candidateRuns) {
  const pick = (runs, fn) => runs.map(fn).filter((v) => typeof v === 'number' && Number.isFinite(v))
  const fullCov = (r) => r.memory?.coverage
  const targetCov = (r) => r.memory?.scopes?.target?.coverage

  const metrics = [
    ['Executable bytes', 'B', (r) => r.size?.totalBytes],
    ['Runtime bytes', 'B', (r) => r.size?.runtimeBytes],
    ['Image bytes', 'B', (r) => r.size?.imageBytes],
    ['Payload bytes', 'B', (r) => r.size?.payloadBytes],
    ['Cold launch', 'ms', (r) => r.coldLaunchMs],
    ['Cold cache publish', 'ms', (r) => r.coldCachePublishedMs],
    ['Warm launch', 'ms', (r) => r.warmLaunchMs],
    ['Warm cache publish', 'ms', (r) => r.warmCachePublishedMs],
    ['D05 Startup', 'ms', (r) => r.d05?.startupMs],
    ['D05 Provider turn 1', 'ms', (r) => r.d05?.turn1Ms],
    ['D05 Provider turn 2', 'ms', (r) => r.d05?.turn2Ms],
    ['D05 Restart', 'ms', (r) => r.d05?.restartMs],
    ['D05 Startup RSS', 'KiB', (r) => r.d05?.startupRssKb],
    ['D05 Turn 1 RSS', 'KiB', (r) => r.d05?.turn1RssKb],
    ['D05 Turn 2 RSS', 'KiB', (r) => r.d05?.turn2RssKb],
    ['D05 Restart RSS', 'KiB', (r) => r.d05?.restartRssKb],
    ['Scope 1 Target Peak PSS', 'KiB', (r) => r.memory?.scopes?.target?.peakPssKb, { covFn: targetCov, requireCompleteCoverage: true }],
    ['Scope 1 Target Peak RSS', 'KiB', (r) => r.memory?.scopes?.target?.peakRssKb],
    ['Scope 1 Target Peak Private_Dirty', 'KiB', (r) => r.memory?.scopes?.target?.peakPrivateDirtyKb, { covFn: targetCov, requireCompleteCoverage: true }],
    ['Peak PSS (smaps_rollup)', 'KiB', (r) => r.memory?.peakPssKb, { covFn: fullCov, requireCompleteCoverage: true }],
    ['Peak Private_Dirty', 'KiB', (r) => r.memory?.peakPrivateDirtyKb, { covFn: fullCov, requireCompleteCoverage: true }],
  ]
  return metrics.map(([name, unit, fn, opts]) => {
    const cmpOpts = opts?.requireCompleteCoverage
      ? {
          requireCompleteCoverage: true,
          baseCoverage: aggregateCoverage(baselineRuns, opts.covFn),
          candCoverage: aggregateCoverage(candidateRuns, opts.covFn),
        }
      : {}
    return compareMetric(name, unit, pick(baselineRuns, fn), pick(candidateRuns, fn), cmpOpts)
  })
}

export function renderComparisonMarkdown(title, rows) {
  const lines = []
  lines.push(`# ${title}`)
  lines.push('')
  lines.push('| Metric | Unit | Baseline (median) | Candidate (median) | Delta | Delta % | N (B/C) |')
  lines.push('|---|---|---:|---:|---:|---:|---:|')
  for (const r of rows) {
    if (!r.base && !r.cand && !r.invalidReason) continue
    const b = r.base ? r.base.median.toLocaleString() : 'N/A'
    const c = r.cand ? r.cand.median.toLocaleString() : 'N/A'
    const d = r.invalidReason
      ? `N/A (${r.invalidReason})`
      : (r.delta !== null ? (r.delta > 0 ? `+${r.delta.toLocaleString()}` : r.delta.toLocaleString()) : 'N/A')
    const p = r.invalidReason
      ? `N/A (${r.baseCoverage}/${r.candCoverage})`
      : (r.deltaPct !== null ? `${r.deltaPct > 0 ? '+' : ''}${r.deltaPct}%` : 'N/A')
    const n = `${r.base?.n ?? 0}/${r.cand?.n ?? 0}`
    lines.push(`| ${r.name} | ${r.unit} | ${b} | ${c} | ${d} | ${p} | ${n} |`)
  }
  lines.push('')
  return lines.join('\n')
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  const { values } = parseArgs({
    options: {
      baseline: { type: 'string', default: '' },
      candidate: { type: 'string', default: '' },
      title: { type: 'string', default: 'Same-Runner A/B Benchmark Comparison' },
      'json-out': { type: 'string', default: '' },
      'md-out': { type: 'string', default: '' },
    },
  })
  if (!values.baseline || !values.candidate) {
    console.error('Usage: compare.mjs --baseline <base.json> --candidate <cand.json> [--json-out <file>] [--md-out <file>]')
    process.exit(2)
  }
  const baseDoc = JSON.parse(readFileSync(resolve(values.baseline), 'utf8'))
  const candDoc = JSON.parse(readFileSync(resolve(values.candidate), 'utf8'))
  const baseRuns = Array.isArray(baseDoc) ? baseDoc : (baseDoc.runs ?? [baseDoc])
  const candRuns = Array.isArray(candDoc) ? candDoc : (candDoc.runs ?? [candDoc])
  const rows = compareSeries(baseRuns, candRuns)
  const out = {
    schema: 2,
    generatedAt: new Date().toISOString(),
    title: values.title,
    rows,
  }
  const md = renderComparisonMarkdown(values.title, rows)
  if (values['json-out']) writeFileSync(resolve(values['json-out']), JSON.stringify(out, null, 2) + '\n')
  if (values['md-out']) writeFileSync(resolve(values['md-out']), md)
  console.log(md)
}
