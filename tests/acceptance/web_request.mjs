#!/usr/bin/env node
/**
 * Offline VM acceptance checks for Electron webRequest.onBeforeSendHeaders.
 *
 * The embedded Main-module JavaScript is evaluated in an isolated vm context.
 * No socket, HTTP server, DNS request, or renderer context is created. The
 * lexical internal hook is captured only in this test by a source-level
 * instrumentation marker; the production module never exposes it.
 */

import assert from 'node:assert/strict'
import { EventEmitter } from 'node:events'
import { Readable } from 'node:stream'
import { readFileSync } from 'node:fs'
import { homedir, tmpdir } from 'node:os'
import { dirname, isAbsolute, join, resolve } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import vm from 'node:vm'

const modulePath = resolve(import.meta.dirname, '../../electron_v2/electron_module_js.mbt')
const moduleSource = readFileSync(modulePath, 'utf8')
const embeddedJs = moduleSource
  .split('\n')
  .filter((line) => line.trimStart().startsWith('#|'))
  .map((line) => line.replace(/^\s*#\|/, ''))
  .join('\n')

assert.match(embeddedJs, /async function emoonBeforeSendHeaders\(details\)/)
assert.ok(!embeddedJs.includes('__emoonBeforeSendHeadersForTest'))

let scriptJs = embeddedJs
for (const importLine of [
  "import { execFile } from 'node:child_process';",
  "import { EventEmitter } from 'node:events';",
  "import { Readable } from 'node:stream';",
  "import { homedir, tmpdir } from 'node:os';",
  "import { dirname, isAbsolute, join, resolve } from 'node:path';",
  "import { fileURLToPath, pathToFileURL } from 'node:url';",
]) {
  assert.ok(scriptJs.includes(importLine), `missing expected import: ${importLine}`)
  scriptJs = scriptJs.replace(`${importLine}\n`, '')
}
const exportedFactory = 'export function createElectronModule(hostBridge = {}) {'
assert.ok(scriptJs.includes(exportedFactory))
scriptJs = scriptJs.replace(exportedFactory, 'function createElectronModule(hostBridge = {}) {')
assert.ok(!/^import\s/m.test(scriptJs))
assert.ok(!/^export\s/m.test(scriptJs))

const sessionMarker = '  const sessionEmitter = new EventEmitter();'
assert.equal(scriptJs.split(sessionMarker).length - 1, 1)
scriptJs = scriptJs.replace(
  sessionMarker,
  '  globalThis.__emoonBeforeSendHeadersForTest = emoonBeforeSendHeaders;\n' + sessionMarker,
)

const timers = []
let nextTimerId = 1
function sandboxSetTimeout(callback, milliseconds) {
  const id = nextTimerId++
  timers.push({ id, callback, milliseconds })
  return id
}
function sandboxClearTimeout(id) {
  const index = timers.findIndex((timer) => timer.id === id)
  if (index >= 0) timers.splice(index, 1)
}

const sandbox = vm.createContext({
  EventEmitter,
  Readable,
  URL,
  isAbsolute,
  fileURLToPath,
  pathToFileURL,
  dirname,
  homedir,
  join,
  process: { env: {}, platform: 'linux', execPath: '/emoon/emoon' },
  resolve,
  tmpdir,
  queueMicrotask,
  setImmediate,
  setTimeout: sandboxSetTimeout,
  clearTimeout: sandboxClearTimeout,
})
vm.runInContext(scriptJs, sandbox, { filename: 'emoon-electron-module.js' })
const createElectronModule = vm.runInContext('createElectronModule', sandbox)
assert.equal(typeof createElectronModule, 'function')
const electron = createElectronModule({})
const emoonBeforeSendHeaders = vm.runInContext('globalThis.__emoonBeforeSendHeadersForTest', sandbox)
assert.equal(typeof emoonBeforeSendHeaders, 'function')

const webRequest = electron.session.defaultSession.webRequest
for (const object of [electron, electron.session, electron.session.defaultSession, webRequest]) {
  assert.equal(Object.prototype.hasOwnProperty.call(object, 'emoonBeforeSendHeaders'), false)
}
assert.equal(vm.runInContext('typeof globalThis.emoonBeforeSendHeaders', sandbox), 'undefined')
for (const method of ['onBeforeRequest', 'onHeadersReceived']) {
  assert.throws(() => webRequest[method](() => {}), (error) =>
    error && error.code === 'EMOON_UNIMPLEMENTED_API' &&
    error.message.includes(`session.webRequest.${method}`))
}

function makeDetails(url = 'ws://127.0.0.1:43210/socket') {
  const parsed = new URL(url)
  return {
    id: 10,
    url: parsed.href,
    method: 'GET',
    webContentsId: 77,
    resourceType: 'websocket',
    requestHeaders: {
      Host: parsed.host,
      Connection: 'Upgrade',
      Upgrade: 'websocket',
      Origin: 'test://document',
      'X-Test-Original': 'original-canary',
    },
  }
}
async function invoke(details = makeDetails()) {
  const result = await emoonBeforeSendHeaders(details)
  assert.deepEqual(Object.keys(result).sort(), ['cancel', 'requestHeaders'])
  return result
}
function assertNoMatch(result) {
  assert.equal(result.cancel, false)
  assert.equal(result.requestHeaders, null)
}
function assertFailClosed(result) {
  assert.equal(result.cancel, true)
  assert.equal(result.requestHeaders, null)
}
function detach() {
  webRequest.onBeforeSendHeaders(null)
}

// No matching registration is distinguishable from an approved hook: the
// internal caller must treat the null headers sentinel as deny-by-default.
assertNoMatch(await invoke())

// A portless loopback filter matches dynamic loopback ports. Details and
// headers are cloned before application code can mutate them.
let seenDetails = null
let portlessCalls = []
webRequest.onBeforeSendHeaders({ urls: ['ws://127.0.0.1/*'] }, (details, callback) => {
  seenDetails = details
  portlessCalls.push(details.url)
  details.requestHeaders['x-test-canary'] = 'portless-filter'
  callback({ requestHeaders: details.requestHeaders })
})
const firstInput = makeDetails()
const first = await invoke(firstInput)
assert.equal(first.cancel, false)
assert.equal(first.requestHeaders['x-test-canary'], 'portless-filter')
assert.equal(first.requestHeaders['x-test-original'], 'original-canary')
assert.equal(firstInput.requestHeaders['x-test-canary'], undefined)
assert.ok(seenDetails)
assert.notEqual(seenDetails, firstInput)
assert.notEqual(seenDetails.requestHeaders, firstInput.requestHeaders)
assert.equal(seenDetails.webContentsId, 77)
assert.equal(seenDetails.resourceType, 'websocket')
assert.equal(seenDetails.method, 'GET')
assert.equal(seenDetails.requestHeaders['x-test-original'], 'original-canary')
assert.equal(seenDetails.requestHeaders['X-Test-Original'], undefined)

const anotherPort = await invoke(makeDetails('ws://127.0.0.1:50001/other?probe=1'))
assert.equal(anotherPort.requestHeaders['x-test-canary'], 'portless-filter')
assert.deepEqual(portlessCalls, [
  'ws://127.0.0.1:43210/socket',
  'ws://127.0.0.1:50001/other?probe=1',
])
for (const url of [
  'ws://127.0.0.2:43210/socket',
  'http://127.0.0.1:43210/socket',
]) {
  assertNoMatch(await invoke(makeDetails(url)))
}
assert.equal(portlessCalls.length, 2)

// Explicit wildcard ports are equivalent for dynamic loopback ports, while
// exact host and scheme still constrain the match.
detach()
let wildcardCalls = 0
webRequest.onBeforeSendHeaders({ urls: ['ws://127.0.0.1:*/*'] }, (_details, callback) => {
  wildcardCalls++
  callback({ requestHeaders: { 'x-test-canary': 'wildcard-port' } })
})
const wildcard = await invoke(makeDetails('ws://127.0.0.1:44444/socket'))
assert.equal(wildcard.requestHeaders['x-test-canary'], 'wildcard-port')
assert.equal(wildcardCalls, 1)
assertNoMatch(await invoke(makeDetails('ws://example.test:44444/socket')))
assert.equal(wildcardCalls, 1)

// Re-registering replaces the previous listener. A wss filter does not match
// ws, and it still matches a dynamic port without an explicit port pattern.
let wssCalls = 0
webRequest.onBeforeSendHeaders({ urls: ['wss://127.0.0.1/*'] }, (_details, callback) => {
  wssCalls++
  callback({ requestHeaders: { 'x-test-canary': 'secure-loopback' } })
})
assertNoMatch(await invoke(makeDetails('ws://127.0.0.1:44444/socket')))
assert.equal(wildcardCalls, 1)
const secure = await invoke(makeDetails('wss://127.0.0.1:44445/socket'))
assert.equal(secure.requestHeaders['x-test-canary'], 'secure-loopback')
assert.equal(wssCalls, 1)

// Exact port patterns remain available and do not broaden to neighboring ports.
webRequest.onBeforeSendHeaders({ urls: ['ws://127.0.0.1:43210/*'] }, (_details, callback) => {
  callback({ requestHeaders: { 'x-test-canary': 'exact-port' } })
})
assert.equal((await invoke(makeDetails('ws://127.0.0.1:43210/socket'))).requestHeaders['x-test-canary'], 'exact-port')
assertNoMatch(await invoke(makeDetails('ws://127.0.0.1:43211/socket')))

// Cancellation wins even when replacement headers are also supplied.
webRequest.onBeforeSendHeaders({ urls: ['ws://127.0.0.1/*'] }, (details, callback) => {
  details.requestHeaders['x-test-canary'] = 'must-not-be-used'
  callback({ cancel: true, requestHeaders: details.requestHeaders })
})
assertFailClosed(await invoke())

// A replacement header map is exact and is copied at callback time.
const replacement = {
  host: '127.0.0.1:43210',
  origin: 'test://approved',
  'x-test-canary': 'replacement-canary',
  'X-Test-Case': 'case-preserved-canary',
}
webRequest.onBeforeSendHeaders({ urls: ['ws://127.0.0.1/*'] }, (_details, callback) => {
  callback({ requestHeaders: replacement })
  replacement['x-test-canary'] = 'mutated-after-callback'
})
const replaced = await invoke()
assert.equal(replaced.cancel, false)
assert.equal(replaced.requestHeaders['x-test-canary'], 'replacement-canary')
assert.equal(replaced.requestHeaders.origin, 'test://approved')
assert.equal(replaced.requestHeaders['X-Test-Case'], 'case-preserved-canary')
assert.equal(replaced.requestHeaders['x-test-case'], undefined)
assert.equal(replaced.requestHeaders['x-test-original'], undefined)

// An empty response object means an approved, unchanged request rather than
// the no-hook null sentinel.
webRequest.onBeforeSendHeaders({ urls: ['ws://127.0.0.1/*'] }, (_details, callback) => {
  callback({})
})
const unchanged = await invoke()
assert.equal(unchanged.cancel, false)
assert.equal(unchanged.requestHeaders['x-test-original'], 'original-canary')
assert.equal(unchanged.requestHeaders['x-test-canary'], undefined)

// Asynchronous application listeners can complete normally.
webRequest.onBeforeSendHeaders({ urls: ['ws://127.0.0.1/*'] }, async (details, callback) => {
  await Promise.resolve()
  details.requestHeaders['x-test-canary'] = 'async-canary'
  callback({ requestHeaders: details.requestHeaders })
})
const asynchronous = await invoke()
assert.equal(asynchronous.requestHeaders['x-test-canary'], 'async-canary')

// Detach unsubscribes the event and restores the no-hook sentinel.
detach()
assertNoMatch(await invoke())

// Listener failures, invalid callback values, and unsafe replacement headers
// fail closed without surfacing application error objects or header values.
webRequest.onBeforeSendHeaders({ urls: ['ws://127.0.0.1/*'] }, () => {
  throw new Error('listener canary failure')
})
assertFailClosed(await invoke())
webRequest.onBeforeSendHeaders({ urls: ['ws://127.0.0.1/*'] }, async () => {
  throw new Error('async listener canary failure')
})
assertFailClosed(await invoke())
webRequest.onBeforeSendHeaders({ urls: ['ws://127.0.0.1/*'] }, (_details, callback) => {
  callback()
})
assertFailClosed(await invoke())
webRequest.onBeforeSendHeaders({ urls: ['ws://127.0.0.1/*'] }, (_details, callback) => {
  callback({ requestHeaders: { 'x-test-canary': 'bad\r\nvalue' } })
})
assertFailClosed(await invoke())

// Only the first callback settles the request.
webRequest.onBeforeSendHeaders({ urls: ['ws://127.0.0.1/*'] }, (_details, callback) => {
  callback({ requestHeaders: { 'x-test-canary': 'first-callback' } })
  callback({ cancel: true })
})
const firstCallback = await invoke()
assert.equal(firstCallback.cancel, false)
assert.equal(firstCallback.requestHeaders['x-test-canary'], 'first-callback')

// A listener that never calls back is bounded by the internal timer and is
// fail-closed. The manual VM timer makes this test instantaneous.
webRequest.onBeforeSendHeaders({ urls: ['ws://127.0.0.1/*'] }, () => {})
const pending = invoke()
let settled = false
pending.then(() => { settled = true }, () => { settled = true })
await Promise.resolve()
await Promise.resolve()
assert.equal(settled, false)
assert.equal(timers.length, 1)
assert.equal(timers[0].milliseconds, 5000)
timers[0].callback()
assertFailClosed(await pending)
assert.equal(timers.length, 0)

// Invalid registrations throw safe TypeErrors and do not replace the existing
// listener. Valid registration is then detached before the final no-hook check.
webRequest.onBeforeSendHeaders({ urls: ['ws://127.0.0.1/*'] }, (_details, callback) => {
  callback({ requestHeaders: { 'x-test-canary': 'still-registered' } })
})
const isSafeTypeError = (error) =>
  error && error.name === 'TypeError' && /Invalid webRequest registration/.test(error.message) &&
  !/not-a-url|ws:\/\/127\.0\.0\.1/.test(error.message)
assert.throws(() => webRequest.onBeforeSendHeaders({ urls: ['not-a-url'] }, () => {}), isSafeTypeError)
assert.throws(() => webRequest.onBeforeSendHeaders({ urls: 'ws://127.0.0.1/*' }, () => {}), isSafeTypeError)
assert.equal((await invoke()).requestHeaders['x-test-canary'], 'still-registered')

// Omitting the filter registers a match-all listener, as Electron documents.
webRequest.onBeforeSendHeaders((_details, callback) => {
  callback({ requestHeaders: { 'x-test-canary': 'filter-omitted' } })
})
assert.equal((await invoke()).requestHeaders['x-test-canary'], 'filter-omitted')
detach()
assertNoMatch(await invoke())

console.log('webRequest onBeforeSendHeaders VM PASS')
