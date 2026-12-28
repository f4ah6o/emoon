// Run the embedded loader in a dedicated Node process (it installs hooks).
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { createRequire } from 'node:module'

function embedded(path) {
  return readFileSync(new URL(path, import.meta.url), 'utf8')
    .split('\n').filter(line => line.trimStart().startsWith('#|'))
    .map(line => line.replace(/^\s*#\|/, '')).join('\n')
}

const loader = embedded('../../cmd/emoon/main_loader.mbt')
const factory = embedded('../../electron_v2/electron_module_js.mbt')
const bootstrap = Function('require', 'return ' + loader)(createRequire(import.meta.url))
let queued, retained, reply = -8
const revoked = []
globalThis.__emoonWindowCall = (json, enqueue) => {
  if (json === 17) {
    revoked.push(enqueue)
    return 0
  }
  const request = JSON.parse(json)
  if (request[0] === 'create') return 17
  assert.deepEqual(request, ['loadFile', 17, 'page.html', null, [], process.platform,
    ['file:///emoon-app/page.html', '/emoon-app/page.html', '', '']])
  retained = enqueue
  if (reply < 0) queued = enqueue('read', '[]')
  return reply
}
bootstrap('entry.js', {
  'entry.js': `
    import { BrowserWindow } from 'electron'
    globalThis.win = new BrowserWindow()
    globalThis.loading = win.loadFile('page.html')
  `,
}, factory, {})
assert.equal(globalThis.__emoonWindowCall, undefined)
await assert.rejects(globalThis.loading, /Interactive GUI unavailable/)
await assert.rejects(queued, /IPC denied/)
await assert.rejects(retained('read', '[]'), /IPC denied/)
console.log('Main loader failed dispatch revokes queued and retained calls PASS')

assert.deepEqual(revoked, [retained])
reply = 17
const { win } = globalThis
await win.loadFile('page.html')
await assert.rejects(retained('read', '[]'), /IPC denied/)
for (const invalidate of [
  () => win.webContents.reload(),
  () => win.loadURL('about:blank'),
  () => win.loadFile('page.html'),
]) {
  const previous = retained
  await invalidate()
  assert.equal(revoked.at(-1), previous)
  if (previous === retained) await win.loadFile('page.html')
}
const previous = retained
await assert.rejects(win.loadFile({
  toString() { win.webContents.reload(); return 'page.html' },
}), /Document revoked/)
assert.equal(retained, previous)
await assert.rejects(win.loadFile('page.html', {
  get hash() { win.webContents.reload(); return 'other' },
}), /Document revoked/)
assert.equal(retained, previous)
await win.loadFile('page.html')
win.destroy()
assert.equal(revoked.at(-1), retained)
console.log('Main loader document revocation and default denial PASS')
