#!/usr/bin/env node
/**
 * Statistical before/after comparator for same-runner emoon benchmarks.
 *
 * Enforces strict per-metric and series-level integrity:
 * - Refuses to emit improvement percentages when smaps_rollup coverage is not "complete".
 * - Refuses to silently drop missing (null/undefined) or invalid (NaN/Infinity/negative)
 *   per-metric samples even when run-level coverage is "complete".
 * - Distinguishes valid zero-valued metrics from missing values (never imputes 0).
 * - Keeps diagnostic partial aggregates separate from comparable deltas.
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
  if (!Array.isArray(values)) return null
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

export function classifySamples(values, opts = {}) {
  if (!Array.isArray(values)) {
    return {
      expectedSamples: opts.expectedSamples ?? 0,
      observedSamples: 0,
      valid: [],
      validSamples: 0,
      missingSamples: 0,
      invalidSamples: 0,
      malformedInput: true,
    }
  }
  const allowNegative = opts.allowNegative ?? false
  const valid = []
  let missingSamples = 0
  let invalidSamples = 0
  for (const v of values) {
    if (v === null || v === undefined) {
      missingSamples += 1
    } else if (typeof v !== 'number' || !Number.isFinite(v) || (!allowNegative && v < 0)) {
      invalidSamples += 1
    } else {
      // Valid finite number (including exact 0)
      valid.push(v)
    }
  }
  return {
    expectedSamples: opts.expectedSamples ?? values.length,
    observedSamples: values.length,
    valid,
    validSamples: valid.length,
    missingSamples,
    invalidSamples,
    malformedInput: false,
  }
}

function aggregateCoverage(runs, covFn) {
  if (!Array.isArray(runs) || runs.length === 0) return 'missing'
  const covs = runs.map(covFn).filter((c) => typeof c === 'string')
  if (covs.length === 0) return 'missing'
  if (covs.length === runs.length && covs.every((c) => c === 'complete')) return 'complete'
  if (covs.some((c) => c === 'complete' || c === 'partial')) return 'partial'
  return 'missing'
}

function deriveSideCoverage(cls, procCoverage) {
  if (cls.expectedSamples === 0 || cls.validSamples === 0) return 'missing'
  if (procCoverage && procCoverage !== 'complete') return procCoverage
  if (
    cls.validSamples === cls.expectedSamples &&
    cls.missingSamples === 0 &&
    cls.invalidSamples === 0 &&
    cls.observedSamples === cls.expectedSamples
  ) {
    return 'complete'
  }
  return 'partial'
}

function detectMismatchedIterationIdentity(baseRuns, candRuns) {
  if (!Array.isArray(baseRuns) || !Array.isArray(candRuns)) return false
  const idOf = (r) => r?.runId ?? r?.iteration ?? r?.round ?? null
  const bIds = baseRuns.map(idOf)
  const cIds = candRuns.map(idOf)
  if (bIds.every((x) => x === null) && cIds.every((x) => x === null)) return false
  if (bIds.length !== cIds.length) return true
  for (let i = 0; i < bIds.length; i++) {
    if (bIds[i] !== cIds[i]) return true
  }
  return false
}

export function compareMetric(name, unit, baseValues, candValues, opts = {}) {
  const bCls = classifySamples(baseValues, {
    expectedSamples: opts.expectedBaseSamples,
    allowNegative: opts.allowNegative ?? false,
  })
  const cCls = classifySamples(candValues, {
    expectedSamples: opts.expectedCandSamples,
    allowNegative: opts.allowNegative ?? false,
  })

  const baseProcCov = opts.baseCoverage ?? null
  const candProcCov = opts.candCoverage ?? null
  const baseCov = deriveSideCoverage(bCls, baseProcCov)
  const candCov = deriveSideCoverage(cCls, candProcCov)
  const coverage =
    baseCov === 'complete' && candCov === 'complete'
      ? 'complete'
      : baseCov === 'missing' && candCov === 'missing'
        ? 'missing'
        : 'partial'

  const base = stats(bCls.valid)
  const cand = stats(cCls.valid)

  let invalidReason = null
  if (bCls.malformedInput || cCls.malformedInput) {
    invalidReason = 'malformed_input'
  } else if (opts.reportTruncated) {
    invalidReason = 'truncated_report'
  } else if (opts.mismatchedIterationIdentity) {
    invalidReason = 'mismatched_iteration_identity'
  } else if (
    (opts.expectedBaseSamples !== undefined && bCls.observedSamples !== opts.expectedBaseSamples) ||
    (opts.expectedCandSamples !== undefined && cCls.observedSamples !== opts.expectedCandSamples)
  ) {
    invalidReason = 'sample_count_mismatch'
  } else if (bCls.expectedSamples === 0 || cCls.expectedSamples === 0) {
    invalidReason = 'empty_samples'
  } else if (opts.requireCompleteCoverage && (baseProcCov !== 'complete' || candProcCov !== 'complete')) {
    invalidReason = 'incomplete_coverage'
  } else if (bCls.invalidSamples > 0 || cCls.invalidSamples > 0) {
    invalidReason = 'invalid_metric_value'
  } else if (bCls.missingSamples > 0 || cCls.missingSamples > 0) {
    invalidReason = 'missing_metric'
  } else if (!base && !cand) {
    invalidReason = 'both_sides_missing'
  } else if (!base || !cand) {
    invalidReason = 'one_sided_missing'
  } else if (base.median === 0) {
    // Valid 0 baseline: absolute delta is meaningful, but percentage delta is undefined
    invalidReason = 'invalid_baseline_denominator'
  }

  const comparable = invalidReason === null
  const delta = comparable
    ? Number((cand.median - base.median).toFixed(2))
    : (invalidReason === 'invalid_baseline_denominator' && base && cand
        ? Number((cand.median - base.median).toFixed(2))
        : null)
  const deltaPct = comparable ? Number(((delta / base.median) * 100).toFixed(2)) : null

  return {
    name,
    unit,
    expectedSamples: { base: bCls.expectedSamples, cand: cCls.expectedSamples },
    validSamples: { base: bCls.validSamples, cand: cCls.validSamples },
    missingSamples: { base: bCls.missingSamples, cand: cCls.missingSamples },
    invalidSamples: { base: bCls.invalidSamples, cand: cCls.invalidSamples },
    coverage,
    baseCoverage: baseCov,
    candCoverage: candCov,
    baseProcCoverage: baseProcCov,
    candProcCoverage: candProcCov,
    comparable,
    invalidReason,
    base,
    cand,
    diagnosticPartial: comparable ? null : { base, cand },
    delta,
    deltaPct,
  }
}

export function compareSeries(baselineRuns, candidateRuns, opts = {}) {
  const baseArr = Array.isArray(baselineRuns) ? baselineRuns : []
  const candArr = Array.isArray(candidateRuns) ? candidateRuns : []
  const raw = (runs, fn) => runs.map(fn)
  const fullCov = (r) => r?.memory?.coverage
  const targetCov = (r) => r?.memory?.scopes?.target?.coverage
  const mismatchedIterationIdentity =
    opts.mismatchedIterationIdentity ?? detectMismatchedIterationIdentity(baseArr, candArr)
  const reportTruncated = Boolean(opts.reportTruncated)

  const metrics = [
    ['Executable bytes', 'B', (r) => r?.size?.totalBytes],
    ['Runtime bytes', 'B', (r) => r?.size?.runtimeBytes],
    ['Image bytes', 'B', (r) => r?.size?.imageBytes],
    ['Payload bytes', 'B', (r) => r?.size?.payloadBytes],
    ['Cold launch', 'ms', (r) => r?.coldLaunchMs],
    ['Cold cache publish', 'ms', (r) => r?.coldCachePublishedMs],
    ['Warm launch', 'ms', (r) => r?.warmLaunchMs],
    ['Warm cache publish', 'ms', (r) => r?.warmCachePublishedMs],
    ['D05 Startup', 'ms', (r) => r?.d05?.startupMs],
    ['D05 Provider turn 1', 'ms', (r) => r?.d05?.turn1Ms],
    ['D05 Provider turn 2', 'ms', (r) => r?.d05?.turn2Ms],
    ['D05 Restart', 'ms', (r) => r?.d05?.restartMs],
    ['D05 Startup RSS', 'KiB', (r) => r?.d05?.startupRssKb],
    ['D05 Turn 1 RSS', 'KiB', (r) => r?.d05?.turn1RssKb],
    ['D05 Turn 2 RSS', 'KiB', (r) => r?.d05?.turn2RssKb],
    ['D05 Restart RSS', 'KiB', (r) => r?.d05?.restartRssKb],
    ['Scope 1 Target Peak PSS', 'KiB', (r) => r?.memory?.scopes?.target?.peakPssKb, { covFn: targetCov, requireCompleteCoverage: true }],
    ['Scope 1 Target Peak PSS_Anon', 'KiB', (r) => r?.memory?.scopes?.target?.peakPssAnonKb, { covFn: targetCov, requireCompleteCoverage: true }],
    ['Scope 1 Target Peak PSS_File', 'KiB', (r) => r?.memory?.scopes?.target?.peakPssFileKb, { covFn: targetCov, requireCompleteCoverage: true }],
    ['Scope 1 Target Peak RSS', 'KiB', (r) => r?.memory?.scopes?.target?.peakRssKb],
    ['Scope 1 Target Peak Private_Dirty', 'KiB', (r) => r?.memory?.scopes?.target?.peakPrivateDirtyKb, { covFn: targetCov, requireCompleteCoverage: true }],
    ['Peak PSS (smaps_rollup)', 'KiB', (r) => r?.memory?.peakPssKb, { covFn: fullCov, requireCompleteCoverage: true }],
    ['Peak Private_Dirty', 'KiB', (r) => r?.memory?.peakPrivateDirtyKb, { covFn: fullCov, requireCompleteCoverage: true }],
  ]

  return metrics.map(([name, unit, fn, mOpts]) => {
    const cmpOpts = {
      expectedBaseSamples: opts.expectedBaseSamples ?? baseArr.length,
      expectedCandSamples: opts.expectedCandSamples ?? candArr.length,
      mismatchedIterationIdentity,
      reportTruncated,
      allowNegative: false,
      ...(mOpts?.requireCompleteCoverage
        ? {
            requireCompleteCoverage: true,
            baseCoverage: aggregateCoverage(baseArr, mOpts.covFn),
            candCoverage: aggregateCoverage(candArr, mOpts.covFn),
          }
        : {}),
    }
    return compareMetric(name, unit, raw(baseArr, fn), raw(candArr, fn), cmpOpts)
  })
}

export function renderComparisonMarkdown(title, rows) {
  const lines = []
  lines.push(`# ${title}`)
  lines.push('')
  lines.push('| Metric | Unit | Baseline (median) | Candidate (median) | Delta | Delta % | Valid/Exp (B/C) | Coverage | Status |')
  lines.push('|---|---|---:|---:|---:|---:|---:|---|---|')
  for (const r of rows) {
    const b = r.base ? r.base.median.toLocaleString() : 'N/A'
    const c = r.cand ? r.cand.median.toLocaleString() : 'N/A'
    const d = !r.comparable
      ? `N/A (${r.invalidReason})`
      : (r.delta !== null ? (r.delta > 0 ? `+${r.delta.toLocaleString()}` : r.delta.toLocaleString()) : 'N/A')
    const p = !r.comparable
      ? `N/A (${r.baseCoverage}/${r.candCoverage})`
      : (r.deltaPct !== null ? `${r.deltaPct > 0 ? '+' : ''}${r.deltaPct}%` : 'N/A')
    const validExp = `${r.validSamples?.base ?? 0}/${r.expectedSamples?.base ?? 0} vs ${r.validSamples?.cand ?? 0}/${r.expectedSamples?.cand ?? 0}`
    const cov = r.coverage ?? 'missing'
    const status = r.comparable ? 'COMPARABLE' : `INVALID (${r.invalidReason})`
    lines.push(`| ${r.name} | ${r.unit} | ${b} | ${c} | ${d} | ${p} | ${validExp} | ${cov} | ${status} |`)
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
  const rows = compareSeries(baseRuns, candRuns, {
    expectedBaseSamples: baseDoc?.expectedRuns ?? baseRuns.length,
    expectedCandSamples: candDoc?.expectedRuns ?? candRuns.length,
    reportTruncated: Boolean(baseDoc?.truncated || candDoc?.truncated),
  })
  const out = {
    schema: 3,
    generatedAt: new Date().toISOString(),
    title: values.title,
    rows,
  }
  const md = renderComparisonMarkdown(values.title, rows)
  if (values['json-out']) writeFileSync(resolve(values['json-out']), JSON.stringify(out, null, 2) + '\n')
  if (values['md-out']) writeFileSync(resolve(values['md-out']), md)
  console.log(md)
}
