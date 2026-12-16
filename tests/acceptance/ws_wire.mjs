#!/usr/bin/env node
/**
 * Offline synthetic RFC6455 wire-client acceptance checks.
 *
 * The embedded Main-process source is loaded as a module with its node:http
 * dependency boundary replaced by an in-memory request factory. Every handshake
 * and frame is therefore driven in memory: this test never binds, connects, or
 * otherwise uses a network interface.
 */

import assert from 'node:assert/strict'
import crypto from 'node:crypto'
import { EventEmitter } from 'node:events'
import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'

const ROOT = resolve(import.meta.dirname, '../..')
const mbtPath = resolve(ROOT, 'electron_v2/ws_wire.mbt')
const mbtSrc = readFileSync(mbtPath, 'utf8')
const embeddedJs = mbtSrc
  .split('\n')
  .filter((line) => line.trimStart().startsWith('#|'))
  .map((line) => line.replace(/^\s*#\|/, ''))
  .join('\n')

assert.match(mbtSrc, /pub fn ws_wire_js\(\) -> String/)
assert.ok(embeddedJs.includes('function emoonOpenSocket(url, protocols, headers, emit)'))
assert.ok(embeddedJs.includes("from 'node:http'"))
assert.ok(embeddedJs.includes("from 'node:crypto'"))
assert.ok(!/\bfetch\s*\(|XMLHttpRequest|follow.?redirect/i.test(embeddedJs))
assert.ok(!/\bconsole\s*\./.test(embeddedJs))

let syntheticRequestHandler = null
globalThis.__emoonWsSyntheticHttp = {
  request(options) {
    if (!syntheticRequestHandler) throw new Error('unexpected websocket request')
    return syntheticRequestHandler(options)
  },
}

class FakeRequest extends EventEmitter {
  constructor(options) {
    super()
    this.options = options
    this.ended = false
    this.destroyed = false
  }
  end() {
    this.ended = true
  }
  destroy() {
    this.destroyed = true
  }
}

class FakeSocket extends EventEmitter {
  constructor() {
    super()
    this.writes = []
    this.ended = false
    this.destroyed = false
    this.noDelay = false
  }
  write(chunk) {
    this.writes.push(Buffer.from(chunk))
    return true
  }
  end(callback) {
    this.ended = true
    if (typeof callback === 'function') queueMicrotask(callback)
  }
  destroy() {
    this.destroyed = true
  }
  setNoDelay(value) {
    this.noDelay = value === true
  }
  writtenBytes() {
    return Buffer.concat(this.writes)
  }
  clearWrites() {
    this.writes.length = 0
  }
}

function tick() {
  return new Promise((resolve) => setImmediate(resolve))
}

function acceptForKey(key) {
  return crypto.createHash('sha1')
    .update(key + '258EAFA5-E914-47DA-95CA-C5AB0DC85B11', 'latin1')
    .digest('base64')
}

function connect(url = 'ws://127.0.0.1:8123/socket/path?query=1#fragment', protocols = [], headers = {}) {
  const events = []
  const requests = []
  syntheticRequestHandler = (options) => {
    const request = new FakeRequest(options)
    requests.push(request)
    return request
  }
  const api = wsWire.emoonOpenSocket(url, protocols, headers, (event) => {
    events.push({ ...event })
  })
  return { api, events, requests }
}

function completeUpgrade(request, options = {}) {
  const key = request.options.headers['sec-websocket-key']
  assert.equal(typeof key, 'string')
  const responseHeaders = {
    upgrade: 'websocket',
    connection: 'Upgrade',
    'sec-websocket-accept': options.badAccept === true
      ? 'invalid-response-accept'
      : acceptForKey(key),
    ...(options.headers || {}),
  }
  if (options.protocol !== undefined) responseHeaders['sec-websocket-protocol'] = options.protocol
  const response = {
    statusCode: options.statusCode ?? 101,
    headers: responseHeaders,
  }
  const socket = new FakeSocket()
  request.emit('upgrade', response, socket, options.head || Buffer.alloc(0))
  return socket
}

function serverFrame(opcode, payload = Buffer.alloc(0), options = {}) {
  const body = Buffer.isBuffer(payload) ? payload : Buffer.from(payload)
  const fin = options.fin !== false
  const masked = options.masked === true
  const first = (fin ? 0x80 : 0) | opcode
  let header
  if (body.length < 126) {
    header = Buffer.from([first, (masked ? 0x80 : 0) | body.length])
  } else if (body.length <= 0xffff) {
    header = Buffer.allocUnsafe(4)
    header[0] = first
    header[1] = (masked ? 0x80 : 0) | 126
    header.writeUInt16BE(body.length, 2)
  } else {
    header = Buffer.allocUnsafe(10)
    header[0] = first
    header[1] = (masked ? 0x80 : 0) | 127
    header.writeBigUInt64BE(BigInt(body.length), 2)
  }
  if (!masked) return Buffer.concat([header, body])
  const mask = Buffer.from([1, 2, 3, 4])
  const maskedBody = Buffer.allocUnsafe(body.length)
  for (let i = 0; i < body.length; i++) maskedBody[i] = body[i] ^ mask[i & 3]
  return Buffer.concat([header, mask, maskedBody])
}

function parseClientFrames(bytes) {
  const frames = []
  let offset = 0
  while (offset < bytes.length) {
    assert.ok(bytes.length - offset >= 2, 'truncated client frame header')
    const first = bytes[offset]
    const second = bytes[offset + 1]
    const fin = (first & 0x80) !== 0
    const opcode = first & 0x0f
    const masked = (second & 0x80) !== 0
    const shortLength = second & 0x7f
    let cursor = offset + 2
    let length = shortLength
    if (shortLength === 126) {
      assert.ok(bytes.length - cursor >= 2, 'truncated 16-bit client frame length')
      length = bytes.readUInt16BE(cursor)
      cursor += 2
    } else if (shortLength === 127) {
      assert.ok(bytes.length - cursor >= 8, 'truncated 64-bit client frame length')
      length = Number(bytes.readBigUInt64BE(cursor))
      cursor += 8
    }
    assert.equal(masked, true, 'client frame must be masked')
    assert.ok(bytes.length - cursor >= 4, 'truncated client frame mask')
    const mask = bytes.subarray(cursor, cursor + 4)
    cursor += 4
    assert.ok(bytes.length - cursor >= length, 'truncated client frame payload')
    const maskedPayload = bytes.subarray(cursor, cursor + length)
    const payload = Buffer.allocUnsafe(length)
    for (let i = 0; i < length; i++) payload[i] = maskedPayload[i] ^ mask[i & 3]
    cursor += length
    frames.push({ fin, opcode, payload })
    offset = cursor
  }
  return frames
}

function closeCode(frame) {
  assert.equal(frame.opcode, 0x8)
  assert.ok(frame.payload.length >= 2)
  return frame.payload.readUInt16BE(0)
}

const dependencyBoundary = "import http from 'node:http';"
const dependencyBlock = `${dependencyBoundary}\nimport crypto from 'node:crypto';`
assert.ok(embeddedJs.includes(dependencyBoundary))
assert.ok(embeddedJs.includes(dependencyBlock))
const syntheticJs = embeddedJs.replace(
  dependencyBlock,
  "import crypto from 'node:crypto';\nconst http = globalThis.__emoonWsSyntheticHttp;",
)
assert.ok(!syntheticJs.includes(dependencyBoundary))
const moduleSource = `${syntheticJs}\nexport { emoonOpenSocket };\n`
const wsWire = await import(`data:text/javascript;base64,${Buffer.from(moduleSource).toString('base64')}`)
assert.equal(typeof wsWire.emoonOpenSocket, 'function')
assert.equal(globalThis.emoonOpenSocket, undefined)

try {
  // URL validation is synchronous input validation surfaced through the event
  // contract, and no request object is ever constructed for non-literal or
  // non-loopback destinations.
  for (const url of [
    'not-a-url',
    'http://127.0.0.1:8123/',
    'wss://127.0.0.1:8123/',
    'ws://localhost:8123/',
    'ws://example.test/',
    'ws://user@127.0.0.1:8123/',
    'ws://127.0.0.1:99999/',
  ]) {
    const harness = connect(url)
    assert.equal(harness.requests.length, 0)
    await tick()
    assert.deepEqual(harness.events, [
      { type: 'error', data: 'invalid-url' },
      { type: 'close', code: 1006, reason: '', wasClean: false },
    ])
  }

  // Core handshake/framing headers are owned by the network stack. Even an
  // authorized caller cannot override them, and rejection never echoes values.
  const canary = 'synthetic-canary-never-in-errors'
  for (const name of [
    'host',
    'Host',
    'connection',
    'upgrade',
    'sec-websocket-key',
    'sec-websocket-version',
    'sec-websocket-protocol',
    'sec-websocket-extensions',
    'sec-websocket-accept',
    'content-length',
    'transfer-encoding',
  ]) {
    const harness = connect(undefined, [], { [name]: canary })
    assert.equal(harness.requests.length, 0)
    await tick()
    assert.deepEqual(harness.events, [
      { type: 'error', data: 'invalid-headers' },
      { type: 'close', code: 1006, reason: '', wasClean: false },
    ])
    assert.ok(!JSON.stringify(harness.events).includes(canary))
  }

  // Empty, duplicate, or non-token subprotocols are rejected before any
  // connection attempt.
  for (const protocols of [[''], ['chat', 'chat'], ['not a token']]) {
    const harness = connect(undefined, protocols)
    assert.equal(harness.requests.length, 0)
    await tick()
    assert.deepEqual(harness.events, [
      { type: 'error', data: 'invalid-protocols' },
      { type: 'close', code: 1006, reason: '', wasClean: false },
    ])
  }

  // destroy() before the upgrade completes tears down the pending request and
  // produces exactly one terminal close event.
  {
    const harness = connect()
    harness.api.destroy()
    harness.api.destroy()
    assert.equal(harness.requests[0].destroyed, true)
    assert.deepEqual(harness.events, [
      { type: 'close', code: 1006, reason: '', wasClean: false },
    ])
  }

  // A successful upgrade preserves the caller's extra headers exactly while
  // the client owns method, target, upgrade fields, key, version, and protocol.
  {
    const harness = connect(undefined, ['chat', 'superchat'], {
      origin: 'test-scheme://document.invalid',
      cookie: `session=${canary}`,
      'x-multi': ['one', 'two'],
    })
    assert.equal(harness.requests.length, 1)
    const request = harness.requests[0]
    assert.equal(request.ended, true)
    assert.equal(request.options.method, 'GET')
    assert.equal(request.options.hostname, '127.0.0.1')
    assert.equal(request.options.port, 8123)
    assert.equal(request.options.path, '/socket/path?query=1')
    assert.equal(request.options.headers.host, '127.0.0.1:8123')
    assert.equal(request.options.headers.upgrade, 'websocket')
    assert.equal(request.options.headers.connection, 'Upgrade')
    assert.equal(request.options.headers['sec-websocket-version'], '13')
    assert.equal(request.options.headers['sec-websocket-protocol'], 'chat, superchat')
    assert.equal(typeof request.options.headers['sec-websocket-key'], 'string')
    assert.equal(request.options.headers.origin, 'test-scheme://document.invalid')
    assert.equal(request.options.headers.cookie, `session=${canary}`)
    assert.deepEqual(request.options.headers['x-multi'], ['one', 'two'])

    const socket = completeUpgrade(request, { protocol: 'chat' })
    assert.equal(socket.noDelay, true)
    assert.deepEqual(harness.events, [{ type: 'open', protocol: 'chat' }])

    // Outgoing text is a single masked final frame. The synthetic server
    // unmasks it and verifies UTF-8 bytes rather than trusting the wire string.
    assert.equal(harness.api.send('hé😀'), true)
    const sentFrames = parseClientFrames(socket.writtenBytes())
    assert.equal(sentFrames.length, 1)
    assert.equal(sentFrames[0].fin, true)
    assert.equal(sentFrames[0].opcode, 0x1)
    assert.equal(sentFrames[0].payload.toString('utf8'), 'hé😀')
    socket.clearWrites()

    // Fragmented text may be interleaved with ping. Pong is sent immediately
    // with the same payload, while the complete UTF-8 message is emitted once.
    const fullText = Buffer.from('hé😀', 'utf8')
    socket.emit('data', serverFrame(0x1, fullText.subarray(0, 4), { fin: false }))
    assert.deepEqual(harness.events, [{ type: 'open', protocol: 'chat' }])
    socket.emit('data', serverFrame(0x9, Buffer.from('ping-body')))
    socket.emit('data', serverFrame(0x0, fullText.subarray(4), { fin: true }))
    assert.deepEqual(harness.events, [
      { type: 'open', protocol: 'chat' },
      { type: 'message', data: 'hé😀' },
    ])
    const pongFrames = parseClientFrames(socket.writtenBytes())
    assert.equal(pongFrames.length, 1)
    assert.equal(pongFrames[0].opcode, 0xA)
    assert.equal(pongFrames[0].payload.toString('utf8'), 'ping-body')
  }

  // Frame bytes already present in the upgrade head are consumed only after
  // the open event, preserving event ordering.
  {
    const harness = connect()
    const head = serverFrame(0x1, Buffer.from('head-message'))
    completeUpgrade(harness.requests[0], { head })
    assert.deepEqual(harness.events, [
      { type: 'open', protocol: '' },
      { type: 'message', data: 'head-message' },
    ])
  }

  // Incremental parsing tolerates frame headers and payloads split across
  // arbitrary socket chunks.
  {
    const harness = connect()
    const socket = completeUpgrade(harness.requests[0])
    const wire = serverFrame(0x1, Buffer.from('split-message'))
    socket.emit('data', wire.subarray(0, 1))
    socket.emit('data', wire.subarray(1, 3))
    assert.deepEqual(harness.events, [{ type: 'open', protocol: '' }])
    socket.emit('data', wire.subarray(3))
    assert.deepEqual(harness.events, [
      { type: 'open', protocol: '' },
      { type: 'message', data: 'split-message' },
    ])
  }

  // The SHA-1 accept proof is bound to the exact request key; a mismatched
  // proof never opens the socket.
  {
    const harness = connect()
    completeUpgrade(harness.requests[0], { badAccept: true })
    assert.deepEqual(harness.events, [
      { type: 'error', data: 'handshake-rejected' },
      { type: 'close', code: 1006, reason: '', wasClean: false },
    ])
  }

  // A server-selected subprotocol must be one of the offered values.
  {
    const harness = connect(undefined, ['chat'])
    completeUpgrade(harness.requests[0], { protocol: 'not-offered' })
    assert.deepEqual(harness.events, [
      { type: 'error', data: 'handshake-rejected' },
      { type: 'close', code: 1006, reason: '', wasClean: false },
    ])
  }

  // Advertised extensions are rejected because this client did not offer or
  // negotiate any extension and cannot interpret RSV1-compressed frames.
  {
    const harness = connect()
    completeUpgrade(harness.requests[0], {
      headers: { 'sec-websocket-extensions': 'permessage-deflate' },
    })
    assert.deepEqual(harness.events, [
      { type: 'error', data: 'handshake-rejected' },
      { type: 'close', code: 1006, reason: '', wasClean: false },
    ])
  }

  // Non-101 responses, including redirects, are terminal. Location is never
  // followed and no second request is issued.
  {
    const harness = connect()
    harness.requests[0].emit('response', {
      statusCode: 302,
      headers: { location: 'ws://127.0.0.1:9999/elsewhere' },
    })
    assert.equal(harness.requests.length, 1)
    assert.deepEqual(harness.events, [
      { type: 'error', data: 'handshake-rejected' },
      { type: 'close', code: 1006, reason: '', wasClean: false },
    ])
  }

  // A transport error carrying a canary is reduced to a stable public kind;
  // secrets in request headers or transport exception text never enter events.
  {
    const harness = connect(undefined, [], { cookie: `session=${canary}` })
    harness.requests[0].emit('error', new Error(`dial failed with ${canary}`))
    assert.deepEqual(harness.events, [
      { type: 'error', data: 'connection-failed' },
      { type: 'close', code: 1006, reason: '', wasClean: false },
    ])
    assert.ok(!JSON.stringify(harness.events).includes(canary))
  }

  // Abrupt transport termination before a close handshake is an abnormal
  // error plus close, never a clean close.
  {
    const harness = connect()
    const socket = completeUpgrade(harness.requests[0])
    socket.emit('close')
    assert.deepEqual(harness.events, [
      { type: 'open', protocol: '' },
      { type: 'error', data: 'connection-failed' },
      { type: 'close', code: 1006, reason: '', wasClean: false },
    ])
  }

  // Oversized inbound text fails deterministically with a 1009 close frame.
  {
    const harness = connect()
    const socket = completeUpgrade(harness.requests[0])
    socket.clearWrites()
    socket.emit('data', serverFrame(0x1, Buffer.alloc(262145, 0x61)))
    assert.deepEqual(harness.events.slice(1), [
      { type: 'error', data: 'message-too-large' },
      { type: 'close', code: 1006, reason: '', wasClean: false },
    ])
    const frames = parseClientFrames(socket.writtenBytes())
    assert.equal(frames.length, 1)
    assert.equal(closeCode(frames[0]), 1009)
    assert.equal(socket.ended, true)
  }

  // Outbound text uses the same byte bound and rejects oversize input before
  // allocating or writing a frame.
  {
    const harness = connect()
    const socket = completeUpgrade(harness.requests[0])
    socket.clearWrites()
    assert.throws(() => harness.api.send('a'.repeat(262145)), /text message is too large/)
    assert.equal(socket.writtenBytes().length, 0)
    assert.deepEqual(harness.events, [{ type: 'open', protocol: '' }])
    harness.api.destroy()
  }

  // Invalid UTF-8 in a complete text message is a 1007 failure. Fragmentation
  // does not defer validation incorrectly or permit split-sequence bypasses.
  {
    const harness = connect()
    const socket = completeUpgrade(harness.requests[0])
    socket.clearWrites()
    socket.emit('data', serverFrame(0x1, Buffer.from([0xff])))
    assert.deepEqual(harness.events.slice(1), [
      { type: 'error', data: 'invalid-text' },
      { type: 'close', code: 1006, reason: '', wasClean: false },
    ])
    const frames = parseClientFrames(socket.writtenBytes())
    assert.equal(closeCode(frames[0]), 1007)
  }

  // Server frames must not be masked. The client sends 1002 for wire-protocol
  // violations and does not expose a successful close.
  {
    const harness = connect()
    const socket = completeUpgrade(harness.requests[0])
    socket.clearWrites()
    socket.emit('data', serverFrame(0x1, Buffer.from('masked'), { masked: true }))
    assert.deepEqual(harness.events.slice(1), [
      { type: 'error', data: 'protocol-error' },
      { type: 'close', code: 1006, reason: '', wasClean: false },
    ])
    const frames = parseClientFrames(socket.writtenBytes())
    assert.equal(closeCode(frames[0]), 1002)
  }

  // Control frames are never fragmented.
  {
    const harness = connect()
    const socket = completeUpgrade(harness.requests[0])
    socket.clearWrites()
    socket.emit('data', Buffer.from([0x09, 0x00]))
    assert.deepEqual(harness.events.slice(1), [
      { type: 'error', data: 'protocol-error' },
      { type: 'close', code: 1006, reason: '', wasClean: false },
    ])
    const frames = parseClientFrames(socket.writtenBytes())
    assert.equal(closeCode(frames[0]), 1002)
  }

  // Binary application data is outside this text-only wire API and receives
  // the RFC 1003 unsupported-data close rather than a lossy string conversion.
  {
    const harness = connect()
    const socket = completeUpgrade(harness.requests[0])
    socket.clearWrites()
    socket.emit('data', serverFrame(0x2, Buffer.from([1, 2, 3])))
    assert.deepEqual(harness.events.slice(1), [
      { type: 'error', data: 'unsupported-data' },
      { type: 'close', code: 1006, reason: '', wasClean: false },
    ])
    const frames = parseClientFrames(socket.writtenBytes())
    assert.equal(closeCode(frames[0]), 1003)
  }

  // Server-initiated close is echoed once and reported as a clean close with
  // the peer's wire code and UTF-8 reason.
  {
    const harness = connect()
    const socket = completeUpgrade(harness.requests[0])
    socket.clearWrites()
    const payload = Buffer.concat([Buffer.from([0x03, 0xe8]), Buffer.from('bye')])
    socket.emit('data', serverFrame(0x8, payload))
    assert.deepEqual(harness.events.slice(1), [
      { type: 'close', code: 1000, reason: 'bye', wasClean: true },
    ])
    const frames = parseClientFrames(socket.writtenBytes())
    assert.equal(frames.length, 1)
    assert.equal(frames[0].opcode, 0x8)
    assert.deepEqual(frames[0].payload, payload)
    assert.equal(socket.ended, true)
  }

  // Locally initiated close waits for the peer close response before the final
  // event; invalid caller close inputs fail without leaking reason contents.
  {
    const harness = connect()
    const socket = completeUpgrade(harness.requests[0])
    socket.clearWrites()
    harness.api.close(1000, 'done')
    assert.deepEqual(harness.events, [{ type: 'open', protocol: '' }])
    const frames = parseClientFrames(socket.writtenBytes())
    assert.equal(frames.length, 1)
    assert.equal(closeCode(frames[0]), 1000)
    assert.equal(frames[0].payload.subarray(2).toString('utf8'), 'done')

    socket.emit('data', serverFrame(0x8, frames[0].payload))
    assert.deepEqual(harness.events.slice(1), [
      { type: 'close', code: 1000, reason: 'done', wasClean: true },
    ])
    assert.throws(() => harness.api.close(1006, canary), /close code is invalid/)
    assert.throws(() => harness.api.close(1000, 'x'.repeat(124)), /close reason is too long/)
    assert.ok(!JSON.stringify(harness.events).includes(canary))
  }

  // destroy() is idempotent, emits one terminal close, and detaches transport
  // listeners so late socket/input activity cannot produce further events.
  {
    const harness = connect()
    const socket = completeUpgrade(harness.requests[0])
    harness.api.destroy()
    harness.api.destroy()
    assert.deepEqual(harness.events, [
      { type: 'open', protocol: '' },
      { type: 'close', code: 1006, reason: '', wasClean: false },
    ])
    assert.equal(socket.destroyed, true)
    assert.equal(socket.listenerCount('data'), 0)
    assert.equal(socket.listenerCount('error'), 0)
    assert.equal(socket.listenerCount('close'), 0)
    assert.equal(harness.requests[0].listenerCount('upgrade'), 0)
    socket.emit('data', serverFrame(0x1, Buffer.from('late')))
    assert.equal(harness.events.length, 2)
  }

  // IPv6 loopback literals use the loopback host without exposing credentials
  // or treating the address as a DNS name.
  {
    const harness = connect('ws://[::1]:8124/v6')
    assert.equal(harness.requests.length, 1)
    assert.equal(harness.requests[0].options.hostname, '::1')
    assert.equal(harness.requests[0].options.port, 8124)
    assert.equal(harness.requests[0].options.headers.host, '[::1]:8124')
  }

  console.log('WebSocket wire synthetic acceptance PASS:', JSON.stringify({
    handshake: true,
    overrides: true,
    redirectsRejected: true,
    masking: true,
    fragmentation: true,
    pingPong: true,
    utf8Validation: true,
    bounds: true,
    cleanup: true,
    secretHygiene: true,
  }))
} finally {
  syntheticRequestHandler = null
  delete globalThis.__emoonWsSyntheticHttp
}
