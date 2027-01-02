#!/usr/bin/env node
/**
 * Synthetic owner-side WebSocket command acceptance checks.
 *
 * These tests evaluate only the lexical JavaScript embedded in
 * electron_v2/ws_owner.mbt. Network access is replaced by host mocks; no real
 * socket, credential, application fixture, or display server is involved.
 */

import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import vm from 'node:vm'

// Normalize values from the isolated VM without dropping undefined fields.
function equalData(actual, expected, message) {
  assert.deepEqual(structuredClone(actual), expected, message)
}

const ROOT = resolve(import.meta.dirname, '../..')
const ownerPath = resolve(ROOT, 'electron_v2/ws_owner.mbt')
const ownerSrc = readFileSync(ownerPath, 'utf8')
const ownerJs = ownerSrc
  .split('\n')
  .filter((line) => line.trimStart().startsWith('#|'))
  .map((line) => line.replace(/^\s*#\|/, ''))
  .join('\n')

assert.match(ownerSrc, /pub fn ws_owner_js\(\) -> String/)
assert.match(ownerJs, /async function emoonSocketCommand\(command, windowId, nativeDocument, webContentsId, origin\)/)
assert.match(ownerJs, /function emoonDropSockets\(windowId\)/)
assert.ok(!ownerJs.includes('module.exports'), 'owner source must remain lexical')

const tick = () => new Promise((resolve) => setImmediate(resolve))
const delay = (ms) => new Promise((resolve) => setTimeout(resolve, ms))

function createHarness(options = {}) {
  const hookCalls = []
  const openCalls = []
  const handles = []
  const hook = options.hook ?? (async (details) => ({
    cancel: false,
    requestHeaders: {
      ...details.requestHeaders,
      'x-owner-test': 'synthetic-header',
    },
  }))
  const open = options.open ?? ((url, protocols, headers, emit) => {
    const handle = {
      sent: [],
      closeCalls: [],
      destroyCount: 0,
      send(text) { handle.sent.push(text) },
      close(code, reason) { handle.closeCalls.push([code, reason]) },
      destroy() { handle.destroyCount += 1 },
    }
    handles.push(handle)
    return handle
  })
  const context = vm.createContext({
    setTimeout,
    clearTimeout,
    async emoonBeforeSendHeaders(details) {
      hookCalls.push(details)
      return await hook(details)
    },
    emoonOpenSocket(url, protocols, headers, emit) {
      openCalls.push({ url, protocols, headers, emit })
      return open(url, protocols, headers, emit)
    },
  })
  const api = vm.runInContext(
    `${ownerJs}\n;({ emoonSocketCommand, emoonDropSockets })`,
    context,
    { filename: 'ws_owner.js' },
  )
  return { ...api, hookCalls, openCalls, handles }
}

function command(harness, input, endpoint = {}) {
  return harness.emoonSocketCommand(
    input,
    endpoint.windowId ?? 7,
    endpoint.nativeDocument ?? 'document-1',
    endpoint.webContentsId ?? 17,
    endpoint.origin ?? 'fixture://root',
  )
}

function openInput(id = 1, url = 'ws://127.0.0.1:49081/socket?fixture=1', protocols = ['chat', 'super']) {
  return { op: 'open', id, url, protocols }
}

async function openHarness(harness, id = 1, url = undefined, protocols = undefined) {
  const input = openInput(id, url, protocols)
  const reply = await command(harness, input)
  equalData(reply, { events: [] })
  return input
}

{
  const harness = createHarness()
  const url = 'ws://127.0.0.1:49081/socket?fixture=1'
  const input = await openHarness(harness, 1, url)
  assert.equal(harness.hookCalls.length, 1)
  equalData(harness.hookCalls[0], {
    url,
    method: 'GET',
    resourceType: 'websocket',
    webContentsId: 17,
    requestHeaders: { origin: 'fixture://root' },
  })
  assert.equal(harness.openCalls.length, 1)
  assert.equal(harness.openCalls[0].url, url)
  equalData(harness.openCalls[0].protocols, ['chat', 'super'])
  assert.notStrictEqual(harness.openCalls[0].protocols, input.protocols)
  assert.equal(harness.openCalls[0].headers.origin, 'fixture://root')
  assert.equal(harness.openCalls[0].headers['x-owner-test'], 'synthetic-header')

  equalData(await command(harness, { op: 'send', id: 1, data: 'hello' }), { events: [] })
  equalData(harness.handles[0].sent, ['hello'])
  equalData(await command(harness, { op: 'close', id: 1, code: 1000, reason: 'bye' }), { events: [] })
  equalData(harness.handles[0].closeCalls, [[1000, 'bye']])

  const secret = 'synthetic-event-secret'
  harness.openCalls[0].emit({ type: 'open', protocol: 'chat', secret })
  harness.openCalls[0].emit({ type: 'message', data: 'first', secret })
  harness.openCalls[0].emit({ type: 'error', data: 'synthetic-error-kind', secret })
  harness.openCalls[0].emit({ type: 'close', code: 1000, reason: 'done', wasClean: true, secret })
  const polled = await command(harness, { op: 'poll', id: 1 })
  equalData(polled, {
    events: [
      { type: 'open', protocol: 'chat' },
      { type: 'message', data: 'first' },
      { type: 'error', data: 'synthetic-error-kind' },
      { type: 'close', code: 1000, reason: 'done', wasClean: true },
    ],
  })
  assert.ok(!JSON.stringify(polled).includes(secret), 'event sanitization leaked a host-only field')
}
console.log('ws_owner open/send/close/poll lifecycle PASS')

{
  const harness = createHarness()
  await openHarness(harness)

  const raw = JSON.stringify({ op: 'send', id: 1, data: 'raw-json' })
  equalData(await command(harness, raw), { events: [] })
  equalData(harness.handles[0].sent, ['raw-json'])

  const compact = JSON.stringify({ op: 'send', id: 1, data: 'padded-json' })
  const padded = compact.slice(0, -1) + ' '.repeat(24000 - compact.length) + '}'
  assert.equal(Buffer.byteLength(padded, 'utf8'), 24000)
  equalData(await command(harness, padded), { events: [] })

  const base = { op: 'send', id: 1, data: '' }
  const overhead = Buffer.byteLength(JSON.stringify(base), 'utf8')
  const exact = { ...base, data: 'a'.repeat(24000 - overhead) }
  assert.equal(Buffer.byteLength(JSON.stringify(exact), 'utf8'), 24000)
  equalData(await command(harness, exact), { events: [] })

  const tooLarge = { ...base, data: `${exact.data}a` }
  assert.equal(Buffer.byteLength(JSON.stringify(tooLarge), 'utf8'), 24001)
  await assert.rejects(command(harness, tooLarge), (error) => error.code === 'EMOON_WS_COMMAND_TOO_LARGE')
  harness.emoonDropSockets(7)
}
console.log('ws_owner command encoding and size boundary PASS')

{
  const harness = createHarness()
  await openHarness(harness)
  const started = Date.now()
  const empty = await command(harness, { op: 'poll', id: 1 })
  const elapsed = Date.now() - started
  equalData(empty, { events: [] })
  // Idle poll uses a 5000 ms bounded timeout (idle traffic 40 Hz -> 0.2 Hz);
  // real events still settle the waiter immediately via settlePollWaiter.
  assert.ok(elapsed >= 4500, `poll returned before its bounded timeout (${elapsed}ms)`)
  assert.ok(elapsed < 7000, `poll did not use the bounded timeout (${elapsed}ms)`)

  const waiting = command(harness, { op: 'poll', id: 1 })
  await tick()
  harness.openCalls[0].emit({ type: 'open', protocol: 'chat' })
  equalData(await waiting, { events: [{ type: 'open', protocol: 'chat' }] })
  harness.emoonDropSockets(7)
}
console.log('ws_owner timed and wakeful polling PASS')

{
  const invalidUrls = [
    'wss://127.0.0.1:443/socket',
    'http://127.0.0.1:49081/socket',
    'ws://localhost:49081/socket',
    'ws://example.com/socket',
    'ws://user@127.0.0.1:49081/socket',
    'ws://127.0.0.1/socket#fragment',
    'ws://127.1:49081/socket',
    'ws://127.0.0.2:49081/socket',
    'ws://0x7f000001:49081/socket',
    'ws://127.0.0.1:0/socket',
    'ws://[0:0:0:0:0:0:0:1]:49081/socket',
    'ws://[2001:db8::1]:49081/socket',
    'WS://127.0.0.1:49081/socket',
  ]
  for (const url of invalidUrls) {
    const harness = createHarness()
    await assert.rejects(command(harness, openInput(1, url)), (error) => error.code === 'EMOON_WS_INVALID_COMMAND')
    assert.equal(harness.hookCalls.length, 0, `hook ran for invalid URL ${url}`)
    assert.equal(harness.openCalls.length, 0, `socket opened for invalid URL ${url}`)
  }

  const ipv6 = createHarness()
  await openHarness(ipv6, 1, 'ws://[::1]:49082/socket', [])
  assert.equal(ipv6.openCalls[0].url, 'ws://[::1]:49082/socket')
  ipv6.emoonDropSockets(7)
}
console.log('ws_owner loopback literal validation PASS')

{
  const harness = createHarness()
  await openHarness(harness)
  const invalidCommands = [
    { op: 'poll', id: 0 },
    { op: 'poll', id: 1, data: 'unexpected' },
    { op: 'open', id: 2, url: 'ws://127.0.0.1:49081/socket' },
    { op: 'send', id: 1, data: 1 },
    { op: 'close', id: 1, code: 1000 },
    { op: 'bogus', id: 1 },
    { op: 'send', id: 1, data: 'x', extra: true },
  ]
  for (const input of invalidCommands) {
    await assert.rejects(command(harness, input), (error) => error.code === 'EMOON_WS_INVALID_COMMAND')
  }
  equalData(harness.handles[0].sent, [])
  await assert.rejects(command(harness, openInput(1)), (error) => error.code === 'EMOON_WS_DUPLICATE_SOCKET')
  harness.emoonDropSockets(7)
}
console.log('ws_owner command schema validation PASS')

{
  const deniedResults = [
    { cancel: true, requestHeaders: {} },
    { cancel: false, requestHeaders: null },
    { cancel: false },
    { requestHeaders: {} },
    null,
  ]
  for (const result of deniedResults) {
    const harness = createHarness({ hook: async () => result })
    await assert.rejects(command(harness, openInput()), /denied/)
    assert.equal(harness.openCalls.length, 0, 'denied or null headers reached emoonOpenSocket')
  }

  const secret = 'synthetic-hook-secret'
  const harness = createHarness({
    hook: async () => { throw Error(`hook contains ${secret}`) },
  })
  await assert.rejects(command(harness, openInput()), (error) => {
    assert.equal(error.code, 'EMOON_WS_HOOK_FAILED')
    assert.ok(!error.message.includes(secret), 'hook failure leaked its internal message')
    return true
  })
  assert.equal(harness.openCalls.length, 0)
}
console.log('ws_owner hook denial and error sanitization PASS')

{
  let resolveHook
  const harness = createHarness({
    hook: () => new Promise((resolve) => { resolveHook = resolve }),
  })
  const opening = command(harness, openInput())
  await tick()
  assert.equal(harness.hookCalls.length, 1)
  harness.emoonDropSockets(7)
  await assert.rejects(opening, (error) => error.code === 'EMOON_WS_REVOKED')
  resolveHook({ cancel: false, requestHeaders: {} })
  await delay(5)
  assert.equal(harness.openCalls.length, 0, 'socket factory ran after owner revocation')
}
console.log('ws_owner revocation during hook await PASS')

{
  let resolveHook
  const harness = createHarness({
    hook: () => new Promise((resolve) => { resolveHook = resolve }),
  })
  const opening = command(harness, openInput())
  await tick()
  equalData(await command(harness, { op: 'close', id: 1, code: 1000, reason: 'cancel' }), { events: [] })
  equalData(await opening, { events: [] })
  resolveHook({ cancel: false, requestHeaders: {} })
  await delay(5)
  assert.equal(harness.openCalls.length, 0, 'close during opening did not cancel the connection attempt')
  equalData(await command(harness, { op: 'poll', id: 1 }), {
    events: [{ type: 'close', code: 1006, reason: '', wasClean: false }],
  })
}
console.log('ws_owner close during hook await PASS')

{
  const harness = createHarness()
  await openHarness(harness)
  const waiting = command(harness, { op: 'poll', id: 1 })
  await tick()
  harness.emoonDropSockets(7)
  await assert.rejects(waiting, (error) => error.code === 'EMOON_WS_REVOKED')
  assert.equal(harness.handles[0].destroyCount, 1)
  await assert.rejects(command(harness, { op: 'send', id: 1, data: 'late' }), (error) => error.code === 'EMOON_WS_UNKNOWN_SOCKET')
}
console.log('ws_owner navigation/destroy drop PASS')

{
  const harness = createHarness()
  await openHarness(harness)
  await assert.rejects(
    command(harness, { op: 'send', id: 1, data: 'wrong-document' }, { nativeDocument: 'document-2' }),
    (error) => error.code === 'EMOON_WS_UNKNOWN_SOCKET',
  )
  await assert.rejects(
    command(harness, { op: 'send', id: 1, data: 'wrong-window' }, { windowId: 8 }),
    (error) => error.code === 'EMOON_WS_UNKNOWN_SOCKET',
  )
  equalData(await command(harness, { op: 'send', id: 1, data: 'right-document' }), { events: [] })
  harness.emoonDropSockets(8)
  assert.equal(harness.handles[0].destroyCount, 0)
  harness.emoonDropSockets(7)
  assert.equal(harness.handles[0].destroyCount, 1)
}
console.log('ws_owner document and window isolation PASS')

{
  const harness = createHarness()
  await openHarness(harness)
  for (let i = 0; i < 300; i++) {
    harness.openCalls[0].emit({ type: 'message', data: 'x' })
  }
  assert.equal(harness.handles[0].destroyCount, 1, 'queue overflow did not destroy the socket')
  const polled = await command(harness, { op: 'poll', id: 1 })
  assert.ok(polled.events.length <= 256, `event queue exceeded its bound: ${polled.events.length}`)
  assert.equal(polled.events.at(-1).type, 'close')
  assert.equal(polled.events.at(-1).code, 1006)
  assert.equal(polled.events.at(-1).reason, 'event queue overflow')
  assert.equal(polled.events.at(-1).wasClean, false)
  equalData(polled.events.at(-2), { type: 'error', data: 'event-queue-overflow' })
}
console.log('ws_owner bounded event queue PASS')

{
  const harness = createHarness()
  await openHarness(harness)
  assert.throws(() => harness.openCalls[0].emit(null), /Invalid WebSocket event/)
  assert.throws(() => harness.openCalls[0].emit({ type: 'message' }), /Invalid WebSocket event/)

  const secret = 'synthetic-send-secret'
  const failing = createHarness({
    open: () => ({
      send() { throw Error(`send contains ${secret}`) },
      close() {},
      destroy() {},
    }),
  })
  await openHarness(failing)
  await assert.rejects(command(failing, { op: 'send', id: 1, data: 'x' }), (error) => {
    assert.equal(error.code, 'EMOON_WS_SEND_FAILED')
    assert.ok(!error.message.includes(secret), 'send failure leaked its internal message')
    return true
  })

  const rejectedSend = createHarness({
    open: () => ({
      send: () => false,
      close() {},
      destroy() {},
    }),
  })
  await openHarness(rejectedSend)
  await assert.rejects(
    command(rejectedSend, { op: 'send', id: 1, data: 'not-yet-open' }),
    (error) => error.code === 'EMOON_WS_SEND_FAILED',
  )
}
console.log('ws_owner event contract and truthful operation errors PASS')

console.log('WebSocket owner acceptance PASS')
