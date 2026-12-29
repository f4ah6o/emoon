// Dedicated hosted process: the bootstrap installs process-wide hooks.
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { createRequire } from 'node:module'

function embedded(path) {
  return readFileSync(new URL(path, import.meta.url), 'utf8')
    .split('\n').filter(line => line.trimStart().startsWith('#|'))
    .map(line => line.replace(/^\s*#\|/, '')).join('\n')
}

const bootstrap = Function('require', 'return ' + embedded('../../cmd/emoon/main_loader.mbt'))(
  createRequire(import.meta.url))
bootstrap('lib/main.js', {
  'lib/main.js': `
    import api, { createRequire } from 'node:module'
    import * as namespace from 'node:module'
    import electron from 'electron'
    import { value } from './child.js'
    globalThis.fixture = { api, namespace, electron, value,
      load: createRequire(import.meta.url), attempt: id => import(id) }
  `,
  'lib/child.js': 'export const value = {}',
  'other/child.js': 'export const value = 42',
}, embedded('../../electron_v2/electron_module_js.mbt'), {})

const { api, namespace, electron, value, load, attempt } = globalThis.fixture
assert.equal(globalThis.__emoonModule, undefined)
assert.deepEqual(Object.keys(namespace), ['createRequire', 'default'])
assert.deepEqual(Object.keys(api), ['createRequire'])
assert.ok(Object.isFrozen(api))
assert.equal(load('node:module'), api)
assert.equal(load('electron'), electron)
assert.equal(load('node:path').basename('/file'), 'file')
assert.equal(load('./child.js').value, value)
assert.equal(api.createRequire(new URL('file:///emoon-app/lib/main.js'))('./child.js').value, value)
assert.equal(api.createRequire('/emoon-app/other/child.js')('./child.js').value, 42)
for (const key of ['cache', 'resolve', 'extensions', 'main']) assert.equal(load[key], undefined)
for (const base of [import.meta.url, '/tmp/main.js', 'file:///emoon-app/absent.js',
  'file:///emoon-app/../main.js', 'emoon:electron', './main.js'])
  assert.throws(() => api.createRequire(base), /embedded module/)
for (const id of ['node:fs', 'fs', 'module', 'node:child_process', 'node:net',
  'node:crypto', 'node:stream', 'semver', 'emoon:module', '/tmp/file.js', import.meta.url,
  '../../emoon-internal/module.mjs', '../../outside.js', './missing.js', './child.js?secret', 'data:text/javascript,secret']) {
  assert.throws(() => load(id), /Unsupported or missing embedded import/)
  await assert.rejects(attempt(id), /Unsupported or missing embedded import/)
}
assert.throws(() => load('node:fs'), { message:
  'Unsupported or missing embedded import: "node:fs" from "lib/main.js"' })
for (const id of ['https://secret@example.org', './missing?secret', '/secret', 'a\nsecret', 'a'.repeat(161)])
  assert.throws(() => load(id), { message:
    'Unsupported or missing embedded import: <redacted> from "lib/main.js"' })
console.log('Embedded createRequire and ESM import boundaries PASS')
