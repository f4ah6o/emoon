import test from 'node:test'
import assert from 'node:assert/strict'
import { EventEmitter } from 'node:events'
import { createContext, runInContext } from 'node:vm'
import { aggregate, catalog, compare, exitCode, filters, junit, observe, report, validateSelection } from '../e2e/results.mjs'
import { pixels } from '../e2e/capture.mjs'
import { event } from '../e2e/transport.mjs'
import { checked, poll } from '../e2e/locator.mjs'
import { operation } from '../e2e/injected.mjs'
import { launch, validateLaunchOptions } from '../e2e/driver.mjs'
import { fileURLToPath } from 'node:url'
import { tmpdir } from 'node:os'

function spec(id = 'one', overrides = {}) {
  const result = { status: 'passed', duration: 123, workerIndex: 5, stdout: ['sensitive stdout'] }
  return { id, file: 'a.spec.ts', line: 17, column: 4, title: 'sensitive title',
    tests: [{ projectId: 'private project', expectedStatus: 'passed', timeout: 30000,
      status: 'expected', results: [result], ...overrides }] }
}
const raw = (...items) => ({ suites: [{ suites: [{ specs: items }] }] })
const proof = [{ name: 'transport', worker: 5 }]
const all = catalog(raw(spec(), spec('other')))
const first = catalog(raw(spec()))
const observed = (overrides, events = proof) => observe(all, raw(spec('one', overrides)), 'candidate', events)
const state = view => [...view.out.values()][0].status
const run = candidate => ({ reference: observe(all, raw(spec()), 'reference'), candidate })
const status = s => ({ status: s })

test('test IDs are pinned and selection is literal, complete and non-empty', () => {
  assert.deepEqual(filters(['dir/a.spec.ts:17']), ['/dir/a\\.spec\\.ts$:17'])
  validateSelection(all, first, ['a.spec.ts:17'])
  for (const name of ['../x', '/x', '--foo', 'a:0', 'a.*', 'a/../b', 'x//y'])
    assert.throws(() => filters([name]))
  assert.throws(() => validateSelection(all, first, ['absent.spec.ts']))
  assert.throws(() => validateSelection(all, first, ['a.spec.ts:17', 'b.spec.ts']))
  assert.throws(() => catalog(raw()))
  assert.throws(() => catalog(raw(spec(), spec())))
  assert.throws(() => catalog(raw({ ...spec(), file: '/private/file.ts' })))
  assert.throws(() => observe(all, raw({ ...spec(), title: 'changed' }), 'reference'))
  assert.throws(() => observe(all, raw(spec('unknown')), 'candidate'))
  assert.throws(() => report(all, first, [], {}))
})

test('passing Electron without proof of a candidate launch is infrastructure failure', () => {
  assert.equal(state(observed({}, [])), 'INFRA')
  assert.equal(state(observed({}, [{ name: 'transport', worker: 4 }])), 'INFRA')
  assert.equal(state(observed({}, [{ name: 'loaded', worker: 5 }])), 'INFRA')
  assert.equal(state(observed({})), 'PASS')
  assert.equal(state(observe(all, raw(spec()), 'candidate', proof, 1)), 'INFRA')
  const result = report(all, first, [run(observe(all, null, 'candidate', [], 1))], {})
  assert.equal(result.infrastructure, true)
  assert.equal(result.comparison.INFRA, 1)
  assert.equal(exitCode(result), 2)
})

test('the reporter retains the full denominator and redacts messages, titles and output', () => {
  const result = report(all, first, [run(observed({})), run(observed({})), run(observed({}))], {})
  assert.equal(result.total, 2)
  assert.equal(result.repeat, 3)
  assert.equal(result.selected, 1)
  assert.equal(result.comparison.PASS, 1)
  assert.equal(result.comparison['NOT RUN'], 1)
  assert.equal(exitCode(result), 0)
  assert.equal(result.tests[0].candidate[1].ms, 123)
  const xml = junit(result)
  assert.equal((xml.match(/<testcase /g) ?? []).length, 2)
  assert.match(xml, /type="NOT RUN"/)
  assert.doesNotMatch(JSON.stringify(result) + xml, /sensitive|private project/)
  const fail = results => report(all, first, [run(observed({ status: 'unexpected', results }))], {})
  const failed = fail([{ status: 'failed', duration: 12, workerIndex: 5,
    error: { message: 'Expected: private string', stack: 'sensitive' } }])
  assert.equal(failed.comparison.DIFF, 1)
  assert.equal(failed.tests[0].candidate[0].reason, 'assertion')
  assert.doesNotMatch(JSON.stringify(failed) + junit(failed), /private|sensitive/)
  assert.equal(exitCode(failed), 1)
  assert.match(junit(failed), /<failure type="DIFF"/)
  const skipped = fail([{ status: 'skipped', workerIndex: 5 }])
  assert.equal(skipped.comparison['NOT RUN'], 2)
  assert.equal(exitCode(skipped), 2)
})

test('runtime changes to upstream timeouts must agree across the pair', () => {
  const candidate = observed({ timeout: 90000 })
  const reference = observe(all, raw(spec('one', { timeout: 90000 })), 'reference')
  const matched = report(all, first, [{ reference, candidate }], {})
  assert.equal(matched.comparison.PASS, 1)
  assert.equal(matched.tests[0].candidate[0].timeout, 90000)
  assert.equal(matched.tests[0].timeout, 30000)
  assert.equal(report(all, first, [run(candidate)], {}).comparison.INFRA, 1)
  const skip = observed({ expectedStatus: 'skipped', results: [{ status: 'skipped' }] })
  assert.equal(state(skip), 'NOT RUN')
})

test('no failure, retry, unsupported operation or missing reference becomes parity', () => {
  const r = (...values) => values.map(status)
  assert.equal(aggregate(r('PASS', 'DIFF')), 'FLAKY')
  assert.equal(compare(r('DIFF'), r('DIFF')), 'INFRA')
  assert.equal(compare(r('DIFF', 'PASS'), r('PASS', 'PASS')), 'FLAKY')
  assert.equal(compare(r('PASS', 'PASS'), r('PASS')), 'INFRA')
  assert.equal(compare(r('PASS', 'PASS'), r('NOT RUN', 'PASS')), 'INFRA')
  assert.equal(compare(r('PASS'), r('UNSUPPORTED')), 'UNSUPPORTED')
  assert.equal(state(observed({ status: 'flaky' })), 'FLAKY')
  assert.equal(state(observed({ results: [{ status: 'interrupted' }] })), 'INFRA')
  for (const [prefix, expected] of [['[PAIR_UNSUPPORTED]', 'UNSUPPORTED'], ['[PAIR_INFRA]', 'INFRA']])
    assert.equal(state(observed({ results: [{ status: 'failed', error: { message: prefix + ' private' } }] })), expected)
})

test('missing selectors cannot satisfy negative text checks or strict single-element checks', async () => {
  const context = createContext({ document: { documentElement: {} }, items: [] })
  runInContext('globalThis[Symbol.for("pair")] = { parseSelector: x => x, querySelectorAll: () => items }', context)
  const check = (expression, isNot) => runInContext('(' + operation.toString() +
    ')("pair", "div", "expect", ' + JSON.stringify({ expression, isNot }) + ')', context)
  assert.equal(check('to.be.hidden', false).matches, true)
  assert.equal(check('to.be.visible', true).matches, false)
  assert.equal(check('to.have.text', true).matches, true)
  assert.equal(check('to.have.text', false).matches, false)
  context.items = [{}, {}]
  assert.throws(() => check('to.have.text', false), /Strict locator/)
})

test('bounded waits clean up listeners and do not turn timeouts into success', async () => {
  const s = new EventEmitter()
  const ready = event(s, 'window', 500, w => w === 2)
  s.emit('window', 1)
  assert.equal(s.listenerCount('window'), 1)
  s.emit('window', 2)
  assert.equal(await ready, 2)
  assert.equal(s.listenerCount('window') + s.listenerCount('close'), 0)
  const failed = event(s, 'window', 500)
  s.emit('close')
  await assert.rejects(failed, /Closed/)
  await assert.rejects(event(s, 'window', 1), /Timed out/)
  assert.equal(s.listenerCount('window') + s.listenerCount('close'), 0)
  await assert.rejects(poll(() => false, Boolean, { timeout: 1 }), /Timeout/)
  const seen = await poll(() => ({ matches: false }), x => x.matches, { timeout: 1 }, true)
  assert.equal(seen.matches, false)
  assert.equal(seen.timedOut, true)
  assert.throws(() => checked({ force: true }, ['timeout']), /PAIR_UNSUPPORTED/)
})

test('a late successful reply cannot pass a positive or negative expectation', async () => {
  for (const isNot of [true, false]) {
    const late = () => new Promise(resolve => setTimeout(() => resolve({ matches: !isNot }), 25))
    const result = await poll(late, r => r.matches !== isNot, { timeout: 5, isNot }, true)
    assert.equal(result.matches, isNot)
    assert.equal(result.timedOut, true)
  }
  const pending = () => new Promise(() => {})
  await assert.rejects(poll(pending, Boolean, { timeout: 5 }), /Timeout/)
  const signal = AbortSignal.timeout(10)
  await assert.rejects(poll(pending, Boolean, { timeout: 100, signal }), { name: 'TimeoutError' })
})

test('pixel comparison has no masks, threshold or implicit scaling', () => {
  const p = { data: Buffer.from([0, 0, 0, 255, 123, 0, 0, 255]), width: 2, height: 1 }
  assert.equal(pixels(p, p).exact, true)
  const other = { ...p, data: Buffer.from(p.data) }
  other.data[4]++
  const d = pixels(p, other)
  assert.equal(d.changed, 1)
  assert.equal(d.maxRGB, 1)
  assert.equal(d.total, 2)
  assert.equal(d.exact, false)
  assert.equal(pixels(p, { ...p, width: 1 }).sameSize, false)
})

test('standalone core launch option is typed and restricted to the repository synthetic fixture', async () => {
  const cwd = fileURLToPath(new URL('../', import.meta.url))
  assert.equal(validateLaunchOptions({cwd}), false)
  assert.equal(validateLaunchOptions({cwd, standaloneCore:false}), false)
  assert.equal(validateLaunchOptions({cwd, standaloneCore:true}), true)
  for (const v of [null, 0, 'true', {}])
    assert.throws(() => validateLaunchOptions({cwd, standaloneCore:v}), /must be boolean/)
  assert.throws(() => validateLaunchOptions({cwd, extra:true}), /Option extra/)
  assert.throws(() => validateLaunchOptions({cwd:tmpdir(), standaloneCore:true}), /reserved/)
  // Exercise the actual launch option and injected pinned-core resolution,
  // stopping before any child process when no app directory is supplied.
  await assert.rejects(launch(process.execPath, {cwd, standaloneCore:true, args:[]}),
    /An unpackaged app directory is required/)
})
