import { PNG } from 'pngjs'
import { isDeepStrictEqual } from 'node:util'
import { fields } from './scenario.mjs'

export function measure(a, b, channel, masks = []) {
  if (a.width !== b.width || a.height !== b.height) throw Error('Different image dimensions')
  const { width, height } = a
  const map = new PNG({ width, height })
  const ignore = new Uint8Array(width * height)
  for (const [x, y, w, h] of masks)
    for (let row = y; row < y + h; row++) ignore.fill(1, row * width + x, row * width + x + w)
  let changed = 0,
    total = 0,
    sum = 0,
    peak = 0,
    first = -1,
    inkA = false,
    inkB = false
  for (let p = 0; p < ignore.length; p++) {
    const i = p * 4
    map.data[i + 3] = 255
    if (ignore[p]) {
      map.data.fill(112, i, i + 3)
      continue
    }
    if (first < 0) first = i
    let delta = 0
    for (let c = i; c < i + 3; c++) {
      const diff = Math.abs(a.data[c] - b.data[c])
      sum += diff
      delta = Math.max(delta, diff)
      inkA ||= a.data[c] !== a.data[first + c - i]
      inkB ||= b.data[c] !== b.data[first + c - i]
    }
    peak = Math.max(peak, delta)
    total++
    if (delta > channel) {
      changed++
      map.data[i] = 238
      map.data[i + 1] = Math.max(34, 132 - Math.round(delta * 0.42))
      map.data[i + 2] = 48
    } else {
      const gray = Math.round(165 + (a.data[i] + 2 * a.data[i + 1] + a.data[i + 2]) * 0.083)
      map.data.fill(gray, i, i + 3)
    }
  }
  if (!total || !inkA || !inkB) throw Error('Blank or fully masked image')
  return { map, metrics: { total, changed, ratio: changed / total, mae: sum / (3 * total), peak } }
}

const delta = (a, b) => (a && b ? Object.fromEntries(fields.map((f) => [f, b[f] - a[f]])) : null)
const subtract = (before, after) => (before && after ? after.map((v, i) => v - before[i]) : null)
const point = (f, k) => (k === '$scroll' ? f?.scroll : f?.boxes[k] ? [f.boxes[k].x, f.boxes[k].y] : null)
const maximum = (values) => Math.max(0, ...values.map(Math.abs))

// Absolute layout error and error in displacement have different baselines.
// A permanently offset element can still move correctly, and vice versa.
export function compareStep(s, i, reference, candidate) {
  const step = s.steps[i],
    t = s.thresholds
  const r = reference[i],
    c = candidate[i]
  const hasPrevious = i > 0 && s.steps[i - 1].window === step.window
  const errors = [],
    differences = []
  const rows = []
  let maxLayout = 0,
    maxMotion = 0,
    maxScroll = 0,
    maxElementScroll = null,
    maxScrollRange = null,
    maxClient = null,
    maxExtent = null
  for (const key of [...step.observe, '$scroll']) {
    const root = key === '$scroll'
    const a = point(r, key),
      b = point(c, key)
    const offset = root ? subtract(a, b) : delta(r.boxes[key], c.boxes[key])
    const refMove = hasPrevious ? subtract(point(reference[i - 1], key), a) : null
    const candMove = hasPrevious ? subtract(point(candidate[i - 1], key), b) : null
    const motion = subtract(refMove, candMove)
    const sizeError = offset && maximum(Object.values(offset))
    const motionError = motion && maximum(motion)
    const reasons = []
    if (!a) errors.push('Reference ' + key + ' ' + (r.issues[key] ?? 'missing'))
    if (!b) reasons.push(c.issues[key] ?? 'missing')
    if (sizeError !== null) {
      if (root) maxScroll = sizeError
      else maxLayout = Math.max(maxLayout, sizeError)
      if (sizeError > (root ? t.motion : t.layout)) reasons.push(root ? 'root scroll' : 'layout')
    }
    if (motionError !== null) {
      maxMotion = Math.max(maxMotion, motionError)
      if (motionError > t.motion) reasons.push('motion')
    }
    // Older captures lack scrollport data. Never infer zero from missing
    // measurements. Keep the original displacement and image checks active.
    const left = r.scrollers?.[key],
      right = c.scrollers?.[key]
    let scrollport
    if (left && right) {
      const offset = subtract(left.offset, right.offset)
      const client = subtract(left.client, right.client)
      const extent = subtract(left.extent, right.extent)
      const range = subtract(subtract(left.client, left.extent), subtract(right.client, right.extent))
      scrollport = { offset, client, extent, range }
      maxElementScroll = Math.max(maxElementScroll ?? 0, maximum(offset))
      maxScrollRange = Math.max(maxScrollRange ?? 0, maximum(range))
      maxClient = Math.max(maxClient ?? 0, maximum(client))
      maxExtent = Math.max(maxExtent ?? 0, maximum(extent))
      if (maximum(offset) > t.motion) reasons.push('element scroll')
      if (maximum(range) > t.layout) reasons.push('scroll range')
      if (maximum(client) > t.layout) reasons.push('scrollport size')
      if (maximum(extent) > t.layout) reasons.push('content size')
    } else if (r.scrollers && c.scrollers && (left || right)) {
      const only = left ?? right
      if (maximum(only.offset) > t.motion || maximum(subtract(only.client, only.extent)) > t.layout)
        reasons.push(left ? 'missing scrollport' : 'extra scrollport')
    }
    if (reasons.length) differences.push(key + ' · ' + reasons.join(', '))
    rows.push({ key, offset, refMove, candMove, motion, reasons, ...(scrollport && { scrollport }) })
  }
  const checks = step.checks.map((check) => {
    const j = s.steps.findIndex((x) => x.id === check.from)
    const idx = check.axis === 'x' ? 0 : 1
    const value = (side) => subtract(point(side[j], check.probe), point(side[i], check.probe))?.[idx] ?? null
    const ref = value(reference),
      cand = value(candidate)
    const ok = (v) => v !== null && v >= check.range[0] && v <= check.range[1]
    const label = check.probe + '.' + check.axis + ' from ' + check.from
    if (!ok(ref)) errors.push('Invalid reference motion: ' + label)
    if (!ok(cand)) differences.push('Motion check: ' + label)
    return { ...check, ref, cand, refOK: ok(ref), candOK: ok(cand) }
  })
  return { maxLayout, maxMotion, maxScroll, maxElementScroll, maxScrollRange, maxClient, maxExtent, rows, checks, errors, differences }
}

export function repeatDifferences(runs) {
  const changes = []
  for (let i = 1; i < runs.length; i++) {
    for (const [n, step] of runs[i].steps.entries()) {
      for (const side of ['reference', 'candidate']) {
        const a = runs[0].steps[n]?.[side],
          b = step[side]
        if (!a?.complete || !b?.complete) continue
        const changed = ['hash', 'boxes', 'issues', 'scroll', 'input', 'scrollers', 'wheels', 'lastWheel'].filter(
          (k) => !isDeepStrictEqual(a[k], b[k]),
        )
        if (changed.length) changes.push({ run: i + 1, step: step.id, side, changed })
      }
    }
  }
  return changes
}
