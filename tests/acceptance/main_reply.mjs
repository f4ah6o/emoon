import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { createRequire } from 'node:module'

const { capture, delivery } = createRequire(import.meta.url)(process.argv[2])
const src = readFileSync(new URL('../../electron_v2/electron_module_js.mbt', import.meta.url), 'utf8')
const js = src.split('\n').filter(line => line.trimStart().startsWith('#|'))
  .map(line => line.replace(/^\s*#\|/, '')).join('\n')
const { createElectronModule } = await import('data:text/javascript;base64,' + Buffer.from(js).toString('base64'))

// Synthetic load host, real Main queue and handler promises.
let enqueue
const api = createElectronModule({
  onLoadFile(id, file, preload, send) { enqueue = send },
  allowInvoke: (id, doc, name) => id === 1 && doc === 1 && name === 'read',
})
const win = new api.BrowserWindow()
const poison = { toString() { assert.fail('unexpected coercion') } }
api.ipcMain.handle('read', async (_, fail) => {
  if (fail) throw poison
  return '雪\0🌙'
})
await win.loadFile('one')
const good = enqueue('read', '[false]')
assert.equal(capture(good), undefined)
await good
assert.equal(capture(good), JSON.stringify('雪\0🌙'))
const bad = enqueue('read', '[true]')
await assert.rejects(bad, reason => reason === poison)
assert.equal(capture(bad), false)
const denied = enqueue('read', '[]')
const cancelled = enqueue('read', '[]')
await Promise.all([denied, cancelled])
assert.deepEqual(delivery(good, bad, denied, cancelled),
  [JSON.stringify('雪\0🌙'), 'emoon: invoke failed'])
const late = enqueue('read', '[]')
win.destroy()
await assert.rejects(late, /IPC denied/)
assert.equal(capture(late), false)
for (const value of [poison, undefined, '\ud800', 'x'.repeat(65537)]) {
  assert.equal(capture(Promise.resolve(value)), false)
}
const limit = '雪'.repeat(65536)
assert.equal(capture(Promise.resolve(limit)), limit)
