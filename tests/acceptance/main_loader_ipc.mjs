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
let queued, retained
globalThis.__emoonWindowCall = (json, enqueue) => {
  const request = JSON.parse(json)
  if (request[0] === 'create') return 17
  assert.deepEqual(request, ['loadFile', 17, 'page.html', null])
  retained = enqueue
  queued = enqueue('read', '[]')
  return -8
}
bootstrap('entry.js', {
  'entry.js': `
    import { BrowserWindow } from 'electron'
    globalThis.loading = new BrowserWindow().loadFile('page.html')
  `,
}, factory, {})
assert.equal(globalThis.__emoonWindowCall, undefined)
await assert.rejects(globalThis.loading, /Interactive GUI unavailable/)
await assert.rejects(queued, /IPC denied/)
await assert.rejects(retained('read', '[]'), /IPC denied/)
console.log('Main loader failed dispatch revokes queued and retained calls PASS')
