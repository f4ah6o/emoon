import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync, writeFileSync, mkdtempSync, mkdirSync, rmSync, existsSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { spawnSync } from 'node:child_process'
import { PNG } from 'pngjs'
import { validate } from '../scenario.mjs'
import { measure, compareStep } from '../compare.mjs'
import { analyze, exitCode, writeReport, save, runDir } from '../report.mjs'
import { digest } from '../x11.mjs'

const scenario = {
  schema: 1,
  name: 'Test',
  windows: { main: { size: [32, 32] } },
  probes: { mark: { id: 'mark' }, bar: { id: 'bar' } },
  thresholds: { channel: 5, pixelRatio: 0, layout: 1, motion: 1 },
  steps: [
    { id: 'first', window: 'main', observe: ['mark', 'bar'], ready: ['mark'] },
    {
      id: 'next',
      observe: ['mark', 'bar'],
      action: { type: 'wheel', direction: 'down', at: [17, 13], ticks: 1 },
      checks: [
        { probe: 'bar', axis: 'y', range: [0, 0] },
        { probe: 'mark', axis: 'y', range: [-10, -2] },
      ],
    },
  ],
}
const sheet = validate(scenario)
function pic() {
  const p = new PNG({ width: 32, height: 32 })
  p.data.fill(255)
  p.data.fill(0, 0, 3)
  return p
}
function sample(side, i) {
  const box = (y) => ({ x: 0, y, width: 8, height: 6 })
  return {
    id: scenario.steps[i].id,
    file: side + '-' + scenario.steps[i].id + '.png',
    size: [32, 32],
    complete: true,
    window: 'main',
    scroll: [0, 0],
    wheels: i,
    lastWheel: i ? [17, 13, 0, 120] : null,
    boxes: { mark: box(16 - 6 * i), bar: box(0) },
    issues: {},
    hash: digest(pic().data),
    ...(i
      ? {
          input: {
            type: 'wheel',
            aim: 'absolute',
            direction: 'down',
            point: [17, 13],
            ticks: 1,
            lastWheel: [17, 13, 0, 120],
          },
        }
      : {}),
  }
}
function fixture(t, count = 1) {
  const root = mkdtempSync(join(tmpdir(), 'pair-report-'))
  const src = join(root, 'src'),
    dest = join(root, 'report')
  t.after(() => rmSync(root, { recursive: true, force: true }))
  mkdirSync(src)
  const trace = { schema: 1, scenario: structuredClone(scenario), versions: {}, runs: [] }
  for (let k = 0; k < count; k++) {
    const folder = join(src, runDir(k + 1))
    mkdirSync(folder)
    const run = {}
    for (const side of ['reference', 'candidate']) {
      const steps = [sample(side, 0), sample(side, 1)]
      for (const f of steps) writeFileSync(join(folder, f.file), PNG.sync.write(pic()))
      run[side] = { steps, engine: side === 'reference' ? 'electron' : 'emoon' }
    }
    trace.runs.push(run)
  }
  save(join(src, 'trace.json'), trace)
  return { src, dest, trace, run: trace.runs[0] }
}
test('heatmap ignores overlapping masks and counts strictly above the largest per-channel difference', () => {
  const a = pic(),
    b = pic()
  b.data[4] -= 5
  b.data[8] -= 6
  b.data[12] -= 60
  const { metrics, map } = measure(a, b, 5, [
    [3, 0, 1, 2],
    [3, 1, 2, 1],
  ])
  assert.equal(metrics.changed, 1)
  assert.equal(metrics.total, 1021)
  assert.equal(metrics.peak, 6)
  assert.equal(metrics.mae, 11 / (1021 * 3))
  assert.deepEqual([...map.data.slice(12, 16)], [112, 112, 112, 255])
  assert.equal(map.data[8], 238)
  assert.equal(measure(a, b, 60).metrics.changed, 0)
})
test('fully masked or blank images and mismatched dimensions fail closed', () => {
  const blank = pic()
  blank.data.fill(255)
  assert.throws(() => measure(pic(), blank, 5), /Blank/)
  assert.throws(() => measure(pic(), pic(), 5, [[0, 0, 32, 32]]), /masked/)
  assert.throws(() => measure(pic(), { ...pic(), width: 16 }, 5), /dimensions/)
})
test('a constant offset is a layout difference, not a movement difference', (t) => {
  const { run } = fixture(t)
  for (const frame of run.candidate.steps) frame.boxes.mark.y += 4
  const result = compareStep(sheet, 1, run.reference.steps, run.candidate.steps)
  assert.equal(result.maxLayout, 4)
  assert.equal(result.maxMotion, 0)
  assert.equal(result.rows[0].refMove[1], -6)
  assert.equal(result.rows[0].candMove[1], -6)
  assert.equal(result.checks[1].candOK, true)
})
test('cancelling end offsets still detect diverging movement and fixed panel drift', (t) => {
  const { run, trace, src } = fixture(t)
  run.candidate.steps[0].boxes.mark.y += 5
  run.candidate.steps[1].boxes.bar.y = -1
  const result = analyze(trace, src, src)
  const step = result.runs[0].steps[1]
  assert.equal(step.maxMotion, 5)
  assert.equal(step.maxLayout, 1)
  assert.equal(step.checks[0].candOK, false)
  assert.equal(step.status, 'difference')
  assert.equal(exitCode(result), 1)
})
test('root scroll does not inflate element layout or step displacement', (t) => {
  const { run, trace, src } = fixture(t)
  for (const f of run.candidate.steps) f.scroll = [8, 100]
  const step = analyze(trace, src, src).runs[0].steps[1]
  assert.equal(step.maxLayout, 0)
  assert.equal(step.maxMotion, 0)
  assert.equal(step.maxScroll, 100)
  assert.equal(step.status, 'difference')
})
test('reference outside an invariant invalidates a comparison even if both engines agree', (t) => {
  const { trace, src } = fixture(t)
  trace.scenario.steps[1].checks[1].range = [0, 0]
  const report = analyze(trace, src, src)
  assert.equal(exitCode(report), 2)
  assert.match(report.runs[0].steps[1].errors[0], /Invalid reference motion/)
})
test('an absent candidate probe is a difference, absent reference is incomplete', (t) => {
  const { trace, run, src } = fixture(t)
  delete run.candidate.steps[1].boxes.mark
  assert.equal(exitCode(analyze(trace, src, src)), 1)
  delete run.reference.steps[1].boxes.mark
  assert.equal(exitCode(analyze(trace, src, src)), 2)
})
test('repeat checks detect exact drift even when the pixel change is within tolerance', (t) => {
  const { trace, src } = fixture(t, 2)
  const p = pic()
  p.data[16]--
  const f = trace.runs[1].reference.steps[1]
  writeFileSync(join(src, '02', f.file), PNG.sync.write(p))
  f.hash = digest(p.data)
  const report = analyze(trace, src, src)
  assert.equal(exitCode(report), 1)
  assert.equal(report.counts.pass, 4)
  assert.equal(report.instability.length, 1)
  assert.equal(report.instability[0].pixels.changed, 0)
  assert.equal(report.instability[0].pixels.peak, 1)
})
for (const [problem, mutate] of [
  ['skipped input', (f) => (f.wheels = 0)],
  ['missing frame', (_, run) => run.candidate.steps.pop()],
  ['incorrect wheel point', (f) => (f.input.lastWheel = [2, 1, 0, 120])],
  ['wrong point', (f) => (f.input.point = [0, 0])],
  ['wrong action', (f) => (f.input.type = 'click')],
  ['malformed geometry', (f) => (f.boxes.mark.width = -1)],
  ['unexpected path', (f) => (f.file = '../outside.png')],
  ['wrong image digest', (f) => (f.hash = 'bad')],
  ['viewport mismatch', (f) => (f.size = [100, 200])],
  ['unredacted mask', (_, run, t) => (t.scenario.steps[1].masks = [[4, 4, 2, 2]])],
  ['different builds', (_, run) => (run.candidate.build = { revision: 'other' })],
  ['incomplete frame', (f) => (f.complete = false)],
  ['missing readiness', (_, run) => (run.candidate.steps[0].boxes.mark.x = -40)],
  ['runtime failure', (_, run) => (run.reference.error = { step: 'first', message: 'boom' })],
])
  test('incomplete result for ' + problem, (t) => {
    const { trace, src, run } = fixture(t)
    mutate(run.candidate.steps[1], run, trace)
    assert.equal(exitCode(analyze(trace, src, src)), 2)
  })
test('offline report is self-contained code with JSON kept inert even for HTML-like titles', (t) => {
  const { trace, src } = fixture(t)
  trace.scenario.name = '</script><script>bad()</script> /* VIEWER */'
  const r = analyze(trace, src, src)
  assert.equal(exitCode(r), 0)
  writeReport(src, r)
  const html = readFileSync(join(src, 'index.html'), 'utf8')
  assert.ok(!html.includes('<script>bad()'))
  assert.ok(!html.includes('src="http'))
  const json = html.match(/id="data">(.+?)<\/script>/)[1]
  assert.equal(JSON.parse(json).name, r.name)
  const code = html.match(/<script>([\s\S]+?)<\/script>/)[1]
  assert.doesNotThrow(() => new Function(code))
  assert.ok(existsSync(join(src, '01/diff-next.png')))
})
test('score is offline, preserves raw evidence and never overwrites results', (t) => {
  const { trace, src, dest, run } = fixture(t)
  for (const f of run.candidate.steps) f.boxes.mark.x += 4
  save(join(src, 'trace.json'), trace)
  const original = readFileSync(join(src, 'trace.json'), 'utf8')
  const cli = (...args) =>
    spawnSync(process.execPath, [join(import.meta.dirname, '../cli.mjs'), ...args], { encoding: 'utf8' })
  const cmd = ['score', '--input', src, '--out', dest]
  assert.equal(cli(...cmd, '--layout', '4').status, 0)
  assert.equal(JSON.parse(readFileSync(join(dest, 'report.json'))).status, 'pass')
  assert.equal(readFileSync(join(src, 'trace.json'), 'utf8'), original)
  assert.equal(cli(...cmd).status, 2)
  assert.equal(cli('score', '--input', dest, '--out', dest + '-strict', '--layout', '0').status, 1)
  assert.equal(cli('check', '--scenario', 'bad', '--scenario', 'bad').status, 2)
  assert.equal(cli('score', '--input', src, '--out', dest + '-bad', '--motion', 'NaN').status, 2)
  assert.ok(!existsSync(dest + '-bad'))
})

test('portable HTML deduplicates repeated images, rescoring raw frames instead of trusting HTML', async (t) => {
  const { packReport } = await import('../report.mjs')
  const { src, trace, dest } = fixture(t, 2)
  writeFileSync(join(src, 'index.html'), '<script>bad()</script>')
  writeFileSync(join(src, 'report.json'), 'not JSON')
  const out = dest + '.html'
  assert.equal(exitCode(packReport(trace, src, out)), 0)
  const html = readFileSync(out, 'utf8')
  assert.ok(!html.includes('bad()'))
  const data = JSON.parse(html.match(/id="data">(.+?)<\/script>/)[1])
  assert.equal(Object.keys(data.assets).length, 2)
  assert.equal(Object.keys(data.bundles[0].images).length, 12)
  for (const url of Object.values(data.assets)) assert.match(url, /^data:image\/png;base64,iVBOR/)
  assert.throws(() => packReport(trace, src, out), /EEXIST/)
})

test('local scrolling, range, client and extent are independent of box displacement', (t) => {
  const { run, src, trace } = fixture(t)
  const before = { offset: [0, 12], client: [100, 80], extent: [100, 106] }
  run.reference.steps[1].scrollers = { mark: before }
  const compare = () => compareStep(sheet, 1, run.reference.steps, run.candidate.steps)
  // A capture from an older candidate only provides box displacement.
  assert.equal(compare().maxElementScroll, null)
  assert.deepEqual(compare().differences, [])
  run.candidate.steps[1].scrollers = {}
  assert.match(compare().differences[0], /missing scrollport/)
  const scrollers = run.candidate.steps[1].scrollers
  scrollers.mark = { ...before, offset: [0, 9], extent: [100, 110] }
  const changed = compare()
  assert.equal(changed.maxElementScroll, 3)
  assert.equal(changed.maxScrollRange, 4)
  assert.equal(changed.maxMotion, 0)
  assert.equal(changed.maxClient, 0)
  assert.equal(changed.maxExtent, 4)
  assert.match(changed.differences[0], /element scroll, scroll range/)
  scrollers.mark = { ...before, client: [100, 65], extent: [100, 91] }
  assert.equal(compare().maxScrollRange, 0)
  assert.match(compare().differences[0], /scrollport size, content size/)
  scrollers.mark = before
  assert.deepEqual(compare().differences, [])
  assert.equal(exitCode(analyze(trace, src, src)), 0)
  for (const bad of [{ offset: [0, 1] }, { ...before, extent: [-1, 20] }, { ...before, client: [NaN, 12] }]) {
    scrollers.mark = bad
    assert.equal(exitCode(analyze(trace, src, src)), 2)
  }
})

test('repeat checks also catch a changing scrollport with the same pixels', (t) => {
  const { trace, src } = fixture(t, 2)
  trace.runs[1].candidate.steps[1].scrollers = {
    mark: { offset: [0, 0], client: [32, 32], extent: [32, 48] },
  }
  const report = analyze(trace, src, src)
  assert.equal(exitCode(report), 1)
  assert.deepEqual(report.instability[0].changed, ['scrollers'])
})

test('offline scoring checks advertised click delivery without rejecting legacy traces', t => {
  const { trace, src, run } = fixture(t)
  trace.scenario.steps[1].action = { type: 'click', at: [17, 13] }
  for (const pair of [run.reference, run.candidate]) {
    pair.steps[1].input = { type: 'click', point: [17, 13], aim: 'absolute' }
    pair.steps[1].wheels = 0
    pair.steps[1].lastWheel = null
  }
  assert.equal(exitCode(analyze(trace, src, src)), 0)
  const [before, after] = run.candidate.steps
  Object.assign(before, { clicks: 0, lastClick: null })
  Object.assign(after, { clicks: 1, lastClick: [17, 13] })
  assert.equal(exitCode(analyze(trace, src, src)), 0)
  for (const invalid of [{ clicks: 0 }, { clicks: 2 }, { clicks: undefined }, { lastClick: [16, 13] }]) {
    Object.assign(after, { clicks: 1, lastClick: [17, 13] }, invalid)
    assert.equal(exitCode(analyze(trace, src, src)), 2)
  }
})
