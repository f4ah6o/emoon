import { mkdirSync, readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs'
import { join } from 'node:path'
import { tmpdir } from 'node:os'
import { isDeepStrictEqual } from 'node:util'
import { PNG } from 'pngjs'
import { fields, validate, inside, aim } from './scenario.mjs'
import { compareStep, measure, repeatDifferences } from './compare.mjs'
import { digest } from './x11.mjs'

export const save = (path, value) => writeFileSync(path, JSON.stringify(value, null, 2) + '\n')
export const runDir = (n) => String(n).padStart(2, '0')
const sides = ['reference', 'candidate']
const fail = (message) => {
  throw Error(message)
}
const validVector = (v, n) => Array.isArray(v) && v.length === n && v.every(Number.isFinite)

// All paths are derived from validated step IDs, never taken from the trace.
// A re-score should verify its input before drawing any conclusions.
function loadFrame(src, dest, folder, side, step, frame, previous, reference) {
  if (!frame) return {}
  const name = side + '-' + step.id + '.png'
  if (
    frame.id !== step.id ||
    frame.file !== name ||
    !isDeepStrictEqual(frame.size, step.size) ||
    !validVector(frame.scroll, 2) ||
    !Number.isSafeInteger(frame.wheels) ||
    frame.wheels < 0 ||
    !frame.boxes ||
    !frame.issues ||
    typeof frame.complete !== 'boolean'
  )
    fail('Invalid frame metadata at ' + name)
  if (frame.scrollers !== undefined &&
      (!frame.scrollers || typeof frame.scrollers !== 'object' || Array.isArray(frame.scrollers) ||
       Object.keys(frame.scrollers).some((key) => !step.observe.includes(key))))
    fail('Invalid scroll metrics at ' + name)
  for (const key of step.observe) {
    const b = frame.boxes[key]
    if (b && (!fields.every((k) => Number.isFinite(b[k])) || b.width <= 0 || b.height <= 0))
      fail('Invalid geometry at ' + name)
    if (frame.complete && step.ready.includes(key) && !inside(b, step.size)) fail('Not ready at ' + name)
    if (b && frame.issues[key]) fail('Conflicting probe at ' + name)
    const scroller = frame.scrollers?.[key]
    if (scroller !== undefined && (!scroller || !b ||
        !['offset', 'client', 'extent'].every((k) => validVector(scroller[k], 2)) ||
        [...scroller.client, ...scroller.extent].some((n) => n < 0)))
      fail('Invalid scroll metrics at ' + name)
  }
  if (frame.complete && frame.input?.type !== step.action?.type) fail('Input mismatch at ' + name)
  const action = step.action
  if (frame.complete && (action?.target || action?.at)) {
    const intended = aim(action, previous, reference)
    if (
      !isDeepStrictEqual(frame.input.point, intended) ||
      frame.input.target !== action.target ||
      frame.input.aim !== (action.at ? 'absolute' : (action.aim ?? 'reference'))
    )
      fail('Invalid target at ' + name)
  }
  if (frame.complete && action?.type === 'key' && frame.input.key !== action.key) fail('Key mismatch at ' + name)
  if (frame.complete && action?.type === 'type' && frame.input.length !== action.text.length)
    fail('Text length mismatch at ' + name)
  if (frame.complete && action?.type === 'click' && previous?.window === frame.window &&
      previous?.clicks !== undefined) {
    if (!Number.isSafeInteger(previous.clicks) || previous.clicks < 0 ||
        !Number.isSafeInteger(frame.clicks) || frame.clicks !== previous.clicks + 1 ||
        !validVector(frame.lastClick, 2) || !isDeepStrictEqual(frame.lastClick, frame.input.point))
      fail('Unverified click at ' + name)
  }
  if (frame.complete && action?.type === 'wheel') {
    const { lastWheel, direction, ticks, point } = frame.input
    if (
      !previous ||
      ticks !== step.action.ticks ||
      direction !== step.action.direction ||
      frame.wheels - previous.wheels !== ticks ||
      !validVector(lastWheel, 4) ||
      !validVector(point, 2) ||
      !isDeepStrictEqual(lastWheel.slice(0, 2), point) ||
      !isDeepStrictEqual(frame.lastWheel, lastWheel)
    )
      fail('Unverified wheel at ' + name)
  }
  const path = join(folder, name)
  const bytes = readFileSync(join(src, path))
  if (bytes.length < 24 || bytes.readUInt32BE(16) !== step.size[0] || bytes.readUInt32BE(20) !== step.size[1])
    fail('Viewport mismatch at ' + name)
  const png = PNG.sync.read(bytes)
  if (digest(png.data) !== frame.hash) fail('Image hash mismatch at ' + name)
  for (const [x, y, w, h] of step.masks)
    for (let row = y; row < y + h; row++) {
      for (let col = x; col < x + w; col++) {
        if (png.data.readUInt32BE((row * png.width + col) * 4) !== 0x70757fff) fail('Unredacted mask at ' + name)
      }
    }
  if (src !== dest) writeFileSync(join(dest, path), bytes)
  return { png, data: { ...frame, file: path } }
}

function analyzeRun(s, src, dest, pair, index) {
  const folder = runDir(index + 1)
  if (src !== dest) mkdirSync(join(dest, folder))
  const errors = []
  for (const side of sides) {
    const tr = pair[side]
    if (!tr || !['electron', 'emoon'].includes(tr.engine) || !Array.isArray(tr.steps))
      fail('Invalid ' + side + ' trace')
    if (tr.error) errors.push(side + ' / ' + tr.error.step + ' / ' + tr.error.message)
    if (tr.steps.length !== s.steps.length)
      errors.push(side + ' / incomplete steps (' + tr.steps.length + '/' + s.steps.length + ')')
  }
  if (!isDeepStrictEqual(pair.reference.build, pair.candidate.build)) errors.push('Different application builds')
  const steps = s.steps.map((step, i) => {
    const record = {
      id: step.id,
      title: step.title,
      window: step.window,
      size: step.size,
      masks: step.masks,
      errors: [],
      differences: [],
      rows: [],
      checks: [],
    }
    const frames = {}
    for (const side of sides) {
      try {
        const tr = pair[side].steps
        const { data, png } = loadFrame(
          src,
          dest,
          folder,
          side,
          step,
          tr[i],
          tr[i - 1],
          side === 'candidate' ? pair.reference.steps[i] : undefined,
        )
        if (data) {
          record[side] = data
          frames[side] = png
        }
        if (!data?.complete) record.errors.push(side + ' incomplete')
      } catch (e) {
        record.errors.push(e.message)
      }
    }
    if (!record.errors.length) {
      const a = record.reference.input,
        b = record.candidate.input
      if (a?.point && a.aim !== 'local' && !isDeepStrictEqual(a.point, b?.point))
        record.errors.push('Unpaired coordinates')
      const result = compareStep(s, i, pair.reference.steps, pair.candidate.steps)
      record.errors.push(...result.errors)
      Object.assign(record, { ...result, errors: record.errors })
      try {
        const { map, metrics } = measure(frames.reference, frames.candidate, s.thresholds.channel, step.masks)
        record.metrics = metrics
        record.diff = join(folder, 'diff-' + step.id + '.png')
        writeFileSync(join(dest, record.diff), PNG.sync.write(map))
        if (metrics.ratio > s.thresholds.pixelRatio) record.differences.push('pixels')
      } catch (e) {
        record.errors.push(e.message)
      }
    }
    record.status = record.errors.length ? 'error' : record.differences.length ? 'difference' : 'pass'
    return record
  })
  return { run: index + 1, errors, steps }
}

export function analyze(trace, src, dest, thresholds = {}) {
  if (trace.schema !== 1 || !Array.isArray(trace.runs) || !trace.runs.length || trace.runs.length > 20)
    fail('Invalid trace')
  const s = validate({ ...trace.scenario, thresholds: { ...trace.scenario.thresholds, ...thresholds } })
  const engines = sides.map((side) => trace.runs[0][side]?.engine)
  if (trace.runs.some((r) => sides.some((side, i) => r[side]?.engine !== engines[i]))) fail('Inconsistent engines')
  const runs = trace.runs.map((pair, i) => analyzeRun(s, src, dest, pair, i))
  const baseline = trace.runs[0].reference.build
  if (trace.runs.some((p) => !isDeepStrictEqual(p.reference.build, baseline)))
    fail('Different builds between runs')
  const instability = repeatDifferences(runs)
  for (const event of instability) {
    if (!event.changed.includes('hash')) continue
    const get = (run) => run.steps.find((st) => st.id === event.step)
    const a = get(runs[0]),
      b = get(runs[event.run - 1])
    if (a.status === 'error' || b.status === 'error') continue
    const image = (step) => PNG.sync.read(readFileSync(join(dest, step[event.side].file)))
    event.pixels = measure(image(a), image(b), s.thresholds.channel, b.masks).metrics
  }
  const all = runs.flatMap((r) => r.steps)
  const counts = Object.fromEntries(
    ['pass', 'difference', 'error'].map((k) => [k, all.filter((step) => step.status === k).length]),
  )
  const status =
    counts.error || runs.some((r) => r.errors.length)
      ? 'error'
      : counts.difference || instability.length
        ? 'difference'
        : 'pass'
  return {
    schema: 1,
    name: s.name,
    engines,
    status,
    counts,
    thresholds: s.thresholds,
    settle: s.settle,
    locale: s.locale,
    versions: trace.versions,
    build: trace.runs[0].reference.build,
    instability,
    runs,
  }
}

export const exitCode = (report) => (report.status === 'pass' ? 0 : report.status === 'difference' ? 1 : 2)

export function viewerHTML(payload) {
  const part = (file) => readFileSync(join(import.meta.dirname, 'viewer', file), 'utf8')
  // JSON is data, even if a developer named a scenario after an HTML tag.
  const json = JSON.stringify(payload).replaceAll('<', '\\u003c')
  return part('index.html')
    .replace('/* STYLE */', () => part('style.css'))
    .replace('/* VIEWER */', () => part('app.js'))
    .replace('<!-- DATA -->', () => json)
}

export function writeReport(dest, report) {
  save(join(dest, 'report.json'), report)
  writeFileSync(join(dest, 'index.html'), viewerHTML(report))
}

// Create a portable report from verified evidence. Never trust markup or
// paths in a previously generated index.html or report.json.
export function packReport(trace, src, file) {
  const scratch = mkdtempSync(join(tmpdir(), 'emoon-pair-pack-'))
  try {
    const report = analyze(trace, src, scratch)
    const assets = {},
      images = {}
    let bytes = 0
    for (const run of report.runs)
      for (const step of run.steps) {
        for (const name of [step.reference?.file, step.candidate?.file, step.diff]) {
          if (!name) continue
          const png = readFileSync(join(scratch, name))
          const id = digest(png)
          images[name] = id
          if (!assets[id]) {
            bytes += png.length
            if (bytes > 128 * 1024 * 1024) fail('Over 128 MiB of unique images. Share the result folder instead.')
            assets[id] = 'data:image/png;base64,' + png.toString('base64')
          }
        }
      }
    writeFileSync(file, viewerHTML({ bundles: [{ report, images }], assets }), { flag: 'wx', mode: 0o600 })
    return report
  } finally {
    rmSync(scratch, { recursive: true, force: true })
  }
}
