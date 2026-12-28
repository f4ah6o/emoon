import test from 'node:test'
import assert from 'node:assert/strict'
import { mkdtempSync, readFileSync, rmSync, statSync } from 'node:fs'
import { join } from 'node:path'
import { tmpdir } from 'node:os'
import { settle, waitForClick } from '../capture.mjs'
import { frameReader, prefix } from '../adapters.mjs'
import { decodeXwd, profile, digest, until } from '../x11.mjs'
const base = { version: 1, window: '12', serial: 1, wheels: 0, viewport: [100, 60], scroll: [0, 0], boxes: [] }
const line = (obj) => prefix + JSON.stringify({ ...base, ...obj }) + '\n'
test('frame decoder handles partial reads, multiple windows and ignored console output', () => {
  const pipe = frameReader()
  const first = line({})
  pipe.feed('other\nemoon: layout []\n' + first.slice(0, 7))
  assert.equal(pipe.get().size, 0)
  pipe.feed(first.slice(7) + line({ window: '99' }) + line({ serial: 3, wheels: 1, lastWheel: [2, 6, 0, -40] }))
  assert.equal(pipe.get().size, 2)
  assert.equal(pipe.get().get('12').wheels, 1)
  assert.equal(pipe.get().get('99').serial, 1)
})
test('invalid output is fatal, previous valid frame is never returned as fresh', () => {
  for (const invalid of [
    line({ serial: 1 }),
    line({ serial: 3, wheels: 1 }),
    line({ window: 12 }),
    line({ window: '0' }),
    line({ viewport: [1] }),
    line({ version: 2 }),
    prefix + 'bad\n',
  ]) {
    const pipe = frameReader()
    pipe.feed(line({ serial: 2, wheels: 2 }))
    pipe.feed(invalid)
    assert.throws(() => pipe.get(), /frame/)
  }
})
const policy = { intervalMs: 1, timeoutMs: 600, samples: 3 }
const step = { id: 'start', size: [20, 20], ready: ['anchor'] }
const frame = (x = 0) => ({ boxes: { anchor: { x, y: 1, width: 6, height: 6 } }, scroll: [0, 0] })
test('settle restarts after stale geometry, offscreen readiness, pixel changes or a missing frame', async () => {
  const series = [[25, 0], [0, 0], [0, 1], [1, 1], [1, 1], null, [1, 1], [1, 1], [1, 1]]
  let i = -1
  const last = {}
  const result = await settle({
    sample: async () => {
      const entry = series[++i]
      return entry && frame(entry[0])
    },
    readPixels: () => ({ data: Buffer.from([series[i][1]]) }),
    step,
    policy,
    last,
  })
  assert.equal(i, 8)
  assert.equal(result, last.current)
  assert.equal(result.hash, digest(Buffer.from([1])))
})
test('a timeout preserves the last sample and the unmet precondition', async () => {
  const last = {}
  await assert.rejects(
    settle({
      sample: async () => frame(-10),
      readPixels: () => ({ data: Buffer.from('a') }),
      step,
      policy: { ...policy, timeoutMs: 12 },
      last,
    }),
    /ready: anchor/,
  )
  assert.equal(last.current.boxes.anchor.x, -10)
  await assert.rejects(
    until('receipt', 10, () => false, 1),
    /waiting for receipt/,
  )
})
function xwd() {
  // XWD v7 ZPixmap with one palette entry, 2 x 2 BGRX, 4 bytes row padding.
  const data = Buffer.alloc(137)
  for (const [addr, value] of [
    [0, 101],
    [4, 7],
    [8, 2],
    [12, 24],
    [16, 2],
    [20, 2],
    [44, 32],
    [48, 12],
    [56, 0xff0000],
    [60, 0xff00],
    [64, 0xff],
    [76, 1],
  ])
    data.writeUInt32BE(value, addr)
  data.set([3, 2, 1, 0, 6, 5, 4, 0], 113)
  data.set([9, 8, 7, 0, 12, 11, 10, 0], 125)
  return data
}
test('XWD decode honors row stride, palette, BGR order and irreversible masks', () => {
  const f = decodeXwd(xwd(), [2, 2], [[1, 0, 1, 2]])
  assert.deepEqual([...f.data], [1, 2, 3, 255, 112, 117, 127, 255, 7, 8, 9, 255, 112, 117, 127, 255])
  const changed = xwd()
  changed[117] = 254
  assert.equal(digest(f.data), digest(decodeXwd(changed, [2, 2], [[1, 0, 1, 2]]).data))
  assert.throws(() => decodeXwd(xwd(), [2, 3]), /XWD/)
  assert.throws(() => decodeXwd(xwd().subarray(0, 135), [2, 2]), /Truncated/)
  assert.throws(() => decodeXwd(Buffer.alloc(99), [2, 2]), /XWD/)
})
test('new profiles use only their own XDG paths and an allowlisted environment', (t) => {
  const dir = mkdtempSync(join(tmpdir(), 'pair-test-'))
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  process.env.PAIR_PRIVATE = 'do-not-copy'
  t.after(() => {
    delete process.env.PAIR_PRIVATE
  })
  const env = profile(dir, 'ja_JP.UTF-8')
  assert.equal(env.HOME, dir)
  assert.equal(env.PAIR_PRIVATE, undefined)
  assert.equal(env.DISPLAY, undefined)
  assert.equal(env.TZ, 'UTC')
  assert.equal(env.LC_ALL, 'ja_JP.UTF-8')
  assert.equal(statSync(env.XDG_RUNTIME_DIR).mode & 0o777, 0o700)
  assert.equal(
    readFileSync(join(env.XDG_CONFIG_HOME, 'user-dirs.dirs'), 'utf8'),
    'XDG_DOCUMENTS_DIR="$HOME/Documents"\n',
  )
})

test('click marks are optional on legacy frames and monotone once advertised', () => {
  for (const bad of [
    { clicks: 0, lastClick: null },
    { clicks: 1, lastClick: [1, 2] },
    { clicks: 2, lastClick: [1] },
    { clicks: 2.5, lastClick: [1, 2] },
    { clicks: 2, lastClick: [1, 'other'] },
    {},
  ]) {
    const pipe = frameReader()
    pipe.feed(line({ clicks: 1, lastClick: [12, 5] }))
    pipe.feed(line({ serial: 2, ...bad }))
    assert.throws(() => pipe.get(), /click frame/)
  }
  const pipe = frameReader()
  pipe.feed(line({ clicks: 0, lastClick: null }) + line({ serial: 2, clicks: 1, lastClick: [10, 8] }))
  pipe.feed(line({ serial: 3, clicks: 1, lastClick: [10, 8] }))
  pipe.feed(line({ window: '13' }))
  assert.equal(pipe.get().get('12').clicks, 1)
  assert.equal(pipe.get().get('13').clicks, undefined)
})

test('click delivery ignores old stable frames and rejects duplicates or a different point', async () => {
  const stale = { clicks: 2, lastClick: [18, 3] }
  const next = { clicks: 3, lastClick: [31, 42] }
  const frames = [stale, stale, stale, undefined, next]
  await waitForClick(async () => frames.shift(), stale, [31, 42], 1000)
  assert.equal(frames.length, 0)
  await waitForClick(async () => assert.fail('legacy frame'), {}, [31, 42], 100)
  await assert.rejects(waitForClick(async () => next, stale, [31, 43], 100), /different coordinates/)
  await assert.rejects(waitForClick(async () => ({ ...next, window: '13' }), { ...stale, window: '12' }, [31, 42], 100), /different window/)
  await assert.rejects(waitForClick(async () => next, { clicks: 1 }, [31, 42], 100), /extra click/)
  await assert.rejects(waitForClick(async () => stale, stale, [31, 42], 1), /click delivery/)
})
