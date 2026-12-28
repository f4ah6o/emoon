import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { validate, traceConfig, selectBoxes, aim, inside } from '../scenario.mjs'

const sample = (type) => JSON.parse(readFileSync(new URL('../examples/' + type + '.json', import.meta.url)))
const raw = sample('scroll')
test('scenario defaults, windows, resize and assertions are resolved without mutating inputs', () => {
  const s = validate(raw)
  assert.equal(raw.thresholds, undefined)
  assert.equal(s.thresholds.motion, 1)
  assert.deepEqual(s.steps[0].size, [800, 520])
  assert.deepEqual(s.steps.at(-1).size, [640, 520])
  assert.equal(s.steps[1].checks[0].from, 'initial')
  const d = validate(sample('dsh'))
  assert.equal(d.steps[1].window, 'welcome')
  assert.equal(d.steps[2].window, 'workspace')
  assert.equal(d.steps[4].action.ticks, 1)
})
const invalid = [
  ['path traversal', (s) => (s.steps[0].id = '../report')],
  ['reserved name', (s) => (s.steps[0].id = 'constructor')],
  ['duplicate ID', (s) => (s.steps[1].id = 'initial')],
  ['wrong schema', (s) => (s.schema = 2)],
  ['unknown property', (s) => (s.scripts = ['true'])],
  ['unrecognized selector', (s) => (s.probes.header.id = '@style:div')],
  ['empty class', (s) => (s.probes.header.id = '@class:')],
  ['missing window', (s) => delete s.steps[0].window],
  ['offscreen mask', (s) => (s.steps[0].masks = [[780, 0, 21, 10]])],
  ['bad viewport', (s) => (s.windows.main.size = [0, 800])],
  ['unknown readiness probe', (s) => (s.steps[0].ready = ['nope'])],
  ['fractional coordinates', (s) => (s.steps[1].action.at = [1.5, 0])],
  ['unknown direction', (s) => (s.steps[1].action.direction = 'back')],
  ['0 ticks', (s) => (s.steps[1].action.ticks = 0)],
  ['unobserved target', (s) => (s.steps[1].action = { type: 'click', target: 'ghost' })],
  ['two pointer targets', (s) => (s.steps[1].action.target = 'list')],
  ['action before first capture', (s) => (s.steps[0].action = { type: 'observe' })],
  ['future measurement', (s) => (s.steps[1].checks[0].from = 'up')],
  ['reversed range', (s) => (s.steps[1].checks[0].range = [2, 1])],
  ['key string contains flags', (s) => (s.steps[1].action = { type: 'key', key: '--delay 200' })],
  ['non-ASCII typing', (s) => (s.steps[1].action = { type: 'type', text: '試験' })],
  ['bad tolerance', (s) => (s.thresholds = { channel: 256 })],
  ['unknown threshold', (s) => (s.thresholds = { pixels: 1 })],
  ['single sample', (s) => (s.settle = { samples: 1 })],
]
for (const [title, mutate] of invalid)
  test('reject ' + title, () => {
    const s = structuredClone(raw)
    mutate(s)
    assert.throws(() => validate(s), /Scenario:/)
  })
test('checks and wheels cannot silently cross windows', () => {
  const s = sample('dsh')
  s.steps[2].checks = [{ probe: '$scroll', axis: 'y', range: [0, 0] }]
  assert.throws(() => validate(s), /invalid motion check/)
  delete s.steps[2].checks
  s.steps[2].action = { type: 'wheel', at: [1, 1], ticks: 1, direction: 'down' }
  assert.throws(() => validate(s), /cannot change windows/)
})
test('rectangle matching is explicit, normalizes whitespace, and strips labels and unrelated fields', () => {
  const row = { id: '@class:_item', x: 4, y: 8, width: 90, height: 40, text: ' first \n item ', secret: 'hidden' }
  const rows = [row, { ...row, y: 48, text: 'second' }, { ...row, width: 0 }]
  const probes = {
    ambiguous: { id: row.id },
    exact: { id: row.id, text: 'first item' },
    second: { id: row.id, index: 1 },
    absent: { id: 'unknown' },
    other: { id: '@testid:abc' },
  }
  const { boxes, issues } = selectBoxes(rows, probes, Object.keys(probes))
  assert.deepEqual(boxes.exact, { x: 4, y: 8, width: 90, height: 40 })
  assert.equal(boxes.second.y, 48)
  assert.equal(issues.ambiguous, 'ambiguous (2)')
  assert.equal(issues.absent, 'missing')
  assert.deepEqual(JSON.parse(traceConfig({ probes })), [
    { id: row.id, text: true },
    { id: 'unknown', text: false },
    { id: '@testid:abc', text: false },
  ])
})
test('replay uses reference coordinates by default, local targeting only when requested', () => {
  const f = { boxes: { row: { x: 80.3, y: 22.5, width: 60, height: 10 } }, size: [100, 80] }
  assert.ok(inside(f.boxes.row, f.size))
  assert.deepEqual(aim({ target: 'row' }, f), [99, 27])
  const ref = { input: { point: [3, 5] } }
  assert.deepEqual(aim({ target: 'row' }, f, ref), [3, 5])
  assert.deepEqual(aim({ target: 'row', aim: 'local' }, f, ref), [99, 27])
  assert.deepEqual(aim({ at: [10, 8] }, f, ref), [10, 8])
  assert.throws(() => aim({ target: 'bad' }, f), /unavailable/)
  assert.throws(() => aim({ target: 'row' }, f, {}), /unavailable/)
})
test('all portable action types validate with a fresh snapshot for each input', () => {
  const s = structuredClone(raw)
  s.steps = s.steps.slice(0, 1)
  for (const action of [
    { type: 'move', target: 'list' },
    { type: 'click', target: 'list', aim: 'local' },
    { type: 'key', key: 'ctrl+shift+p' },
    { type: 'type', text: 'sample-01' },
    { type: 'observe' },
    { type: 'wheel', direction: 'right', ticks: 3, at: [0, 0] },
    { type: 'resize', size: [1200, 600] },
  ])
    s.steps.push({ id: action.type, action, observe: ['list'] })
  s.probes.test = { id: '@testid:field' }
  s.probes.label = { id: '@tag:button', text: 'Next' }
  assert.equal(validate(s).steps.length, 8)
})
