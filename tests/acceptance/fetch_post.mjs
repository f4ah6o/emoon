#!/usr/bin/env node
// Generic renderer-resource fetch regression. The renderer facade runs in a
// bare Node vm realm, while Main uses the real virtual electron module and a
// synthetic custom protocol handler. No network, display server, or app fixture
// is involved.
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import vm from 'node:vm'

const ROOT = resolve(import.meta.dirname, '../..')
const rendererMbtPath = resolve(ROOT, 'cmd/emoon/renderer_resources.mbt')
const electronMbtPath = resolve(ROOT, 'electron_v2/electron_module_js.mbt')

function embeddedSource(path) {
  return readFileSync(path, 'utf8')
    .split('\n')
    .filter((line) => line.trimStart().startsWith('#|'))
    .map((line) => line.replace(/^\s*#\|/, ''))
    .join('\n')
}

const rendererJs = embeddedSource(rendererMbtPath)
const factoryJs = embeddedSource(electronMbtPath)
const factoryMod = await import(`data:text/javascript;base64,${Buffer.from(factoryJs).toString('base64')}`)

const CHANNEL = 'emoon:internal:renderer-resource'
const BASE_URL = 'fixture://root/index.html'
const WINDOW_ID = 41
const DOCUMENT_TOKEN = 999n
const BODY_LIMIT = 16 * 1024
const decoder = new TextDecoder()

function createRendererContext() {
  const context = vm.createContext({})
  vm.runInContext(`
    globalThis.Node = function Node() {};
    globalThis.document = {
      nodeType: 9,
      childNodes: [],
      parentNode: null,
      currentScript: null,
    };
  `, context)
  assert.equal(vm.runInContext(rendererJs, context), true)
  return context
}

function takeWire(context) {
  const text = vm.runInContext('__emoonTakeRendererResourceRequests()', context)
  const items = JSON.parse(text)
  assert.equal(items.length, 1)
  return items[0]
}

function assertNoWire(context) {
  assert.equal(vm.runInContext('__emoonTakeRendererResourceRequests()', context), '[]')
}

const seen = []
function headerObject(headers) {
  const out = Object.create(null)
  headers.forEach((value, key) => { out[key] = value })
  return out
}

const apiState = { enqueue: null }
const api = factoryMod.createElectronModule({
  onCreateWindow: () => WINDOW_ID,
  onLoadURL(_id, _generation, _bundle, _preload, enqueue) {
    apiState.enqueue = enqueue
  },
})

api.protocol.handle('fixture', async (request) => {
  const body = new Uint8Array(await request.arrayBuffer())
  const record = {
    url: request.url,
    method: request.method,
    headers: headerObject(request.headers),
    body: Array.from(body),
    realRequest: request instanceof Request,
  }
  seen.push(record)
  const path = new URL(request.url).pathname
  if (path === '/index.html') {
    return new Response('<!doctype html><html><body></body></html>', {
      status: 200,
      headers: { 'content-type': 'text/html; charset=utf-8' },
    })
  }
  if (path === '/typed') {
    return new Response(new Uint8Array([0, 255, 1, 127]), {
      status: 201,
      statusText: 'Created',
      headers: {
        'content-type': 'application/octet-stream',
        'x-reply': 'typed',
        'set-cookie': 'renderer-canary-must-not-be-exposed',
      },
    })
  }
  return new Response(JSON.stringify({
    method: request.method,
    text: decoder.decode(body),
    byteLength: body.length,
    safe: request.headers.get('x-safe'),
  }), {
    status: 201,
    statusText: 'Created',
    headers: {
      'content-type': 'application/json',
      'x-reply': 'json',
      'set-cookie': 'renderer-canary-must-not-be-exposed',
    },
  })
})

const win = new api.BrowserWindow()
await win.loadURL(BASE_URL)
assert.ok(apiState.enqueue, 'document-bound internal enqueue was not captured')
assert.equal(seen.length, 1)
assert.equal(seen[0].method, 'GET')
assert.equal(seen[0].realRequest, true)

function ownerInput(wire, overrides = {}) {
  const [id, kind, reference, method, headers, bodyBase64, byteLength, hasBody] = wire
  return {
    id,
    kind,
    reference,
    method,
    baseUrl: BASE_URL,
    headers,
    bodyBase64,
    byteLength,
    hasBody,
    window: WINDOW_ID,
    document: String(DOCUMENT_TOKEN),
    ...overrides,
  }
}

function enqueueInput(input, nativeRequest = 1n) {
  return apiState.enqueue(CHANNEL, JSON.stringify([input]), DOCUMENT_TOKEN, nativeRequest)
}

function settle(context, id, replyJson) {
  vm.runInContext(
    `__emoonSettleRendererResource(${id}, true, ${JSON.stringify(replyJson)})`,
    context,
  )
}

async function roundTrip(context, source) {
  const pending = vm.runInContext(source, context)
  const wire = takeWire(context)
  assert.equal(wire[1], 'fetch')
  assert.equal(wire.length, 8)
  assert.ok(Array.isArray(wire[4]))
  assert.equal(typeof wire[5], 'string')
  assert.equal(typeof wire[6], 'number')
  assert.equal(typeof wire[7], 'boolean')
  const input = ownerInput(wire)
  assert.ok(JSON.stringify([input]).length <= 65536, 'renderer resource IPC input exceeds live channel bound')
  const replyJson = await enqueueInput(input)
  const payload = JSON.parse(replyJson)
  settle(context, wire[0], replyJson)
  return { wire, payload, response: await pending }
}

function lastSeen(path) {
  const matches = seen.filter((record) => new URL(record.url).pathname === path)
  assert.ok(matches.length > 0, `missing protocol request for ${path}`)
  return matches[matches.length - 1]
}

const context = createRendererContext()

{
  const result = await roundTrip(context, `fetch('./get?mode=1')`)
  assert.equal(result.wire[2], './get?mode=1')
  assert.equal(result.wire[3], 'GET')
  assert.deepEqual(result.wire[4], [])
  assert.equal(result.wire[5], '')
  assert.equal(result.wire[6], 0)
  assert.equal(result.wire[7], false)
  const record = lastSeen('/get')
  assert.equal(record.realRequest, true)
  assert.equal(record.method, 'GET')
  assert.equal(record.body.length, 0)
  const echoed = JSON.parse(await result.response.text())
  assert.equal(echoed.method, 'GET')
  assert.equal(echoed.byteLength, 0)
  console.log('renderer fetch GET preservation PASS')
}

{
  const jsonBody = JSON.stringify({ message: 'hello', unicode: 'hé', nested: { ok: true } })
  const init = {
    method: 'post',
    headers: {
      'content-type': 'application/json',
      'x-alpha': 'one',
      'x-safe': 'json',
    },
    body: jsonBody,
  }
  const result = await roundTrip(context, `fetch('/rpc', ${JSON.stringify(init)})`)
  assert.equal(result.wire[3], 'POST')
  assert.deepEqual(result.wire[4], [
    ['content-type', 'application/json'],
    ['x-alpha', 'one'],
    ['x-safe', 'json'],
  ])
  assert.equal(Buffer.from(result.wire[5], 'base64').toString('utf8'), jsonBody)
  assert.equal(result.wire[6], Buffer.byteLength(jsonBody))
  assert.equal(result.wire[7], true)
  const record = lastSeen('/rpc')
  assert.equal(record.realRequest, true)
  assert.equal(record.method, 'POST')
  assert.equal(record.headers['content-type'], 'application/json')
  assert.equal(record.headers['x-alpha'], 'one')
  assert.equal(record.headers['x-safe'], 'json')
  assert.equal(decoder.decode(new Uint8Array(record.body)), jsonBody)
  assert.equal(result.response.status, 201)
  assert.equal(result.response.statusText, 'Created')
  assert.equal(result.response.headers.get('x-reply'), 'json')
  assert.equal(result.response.headers.get('set-cookie'), null)
  const echoed = await result.response.json()
  assert.equal(echoed.method, 'POST')
  assert.equal(echoed.text, jsonBody)
  assert.equal(echoed.safe, 'json')
  console.log('renderer fetch POST JSON string PASS')
}

{
  const textBody = 'plain héllo\nline two'
  const init = {
    method: 'POST',
    headers: [['x-safe', 'text'], ['content-type', 'text/plain; charset=utf-8']],
    body: textBody,
  }
  const result = await roundTrip(context, `fetch('/text', ${JSON.stringify(init)})`)
  assert.deepEqual(result.wire[4], init.headers)
  const record = lastSeen('/text')
  assert.equal(decoder.decode(new Uint8Array(record.body)), textBody)
  assert.equal(record.headers['x-safe'], 'text')
  const echoed = await result.response.json()
  assert.equal(echoed.text, textBody)
  console.log('renderer fetch POST string PASS')
}

{
  const source = `fetch('/typed', {
    method: 'POST',
    headers: { 'x-safe': 'typed' },
    body: (() => {
      const backing = new Uint8Array(${BODY_LIMIT + 2});
      for (let i = 0; i < backing.length; i++) backing[i] = i % 251;
      return new Uint8Array(backing.buffer, 1, ${BODY_LIMIT});
    })(),
  })`
  const result = await roundTrip(context, source)
  assert.equal(result.wire[6], BODY_LIMIT)
  assert.equal(result.wire[5].length, Math.ceil(BODY_LIMIT / 3) * 4)
  const record = lastSeen('/typed')
  assert.equal(record.body.length, BODY_LIMIT)
  assert.equal(record.body[0], 1)
  assert.equal(record.body[1], 2)
  assert.equal(record.body[BODY_LIMIT - 1], BODY_LIMIT % 251)
  assert.equal(result.response.headers.get('x-reply'), 'typed')
  assert.equal(result.response.headers.get('set-cookie'), null)
  const responseBytes = Array.from(new Uint8Array(await result.response.arrayBuffer()))
  assert.deepEqual(responseBytes, [0, 255, 1, 127])
  console.log('renderer fetch POST typed bytes at boundary PASS')
}

for (const headers of [
  { cookie: 'must-not-pass' },
  { host: 'fixture' },
  { 'sec-fetch-mode': 'cors' },
  { 'content-length': '1' },
  { 'proxy-authorization': 'must-not-pass' },
]) {
  const source = `fetch('/forbidden', { method: 'POST', body: 'x', headers: ${JSON.stringify(headers)} })`
  await assert.rejects(vm.runInContext(source, context), /Forbidden|invalid/i)
  assertNoWire(context)
}
console.log('renderer fetch forbidden header rejection PASS')

{
  const manyHeaders = Array.from({ length: 33 }, (_, index) => [`x-h${index}`, 'v'])
  const manySource = `fetch('/too-many-headers', { method: 'POST', body: 'x', headers: ${JSON.stringify(manyHeaders)} })`
  await assert.rejects(vm.runInContext(manySource, context), /too many/i)
  assertNoWire(context)
  const largeValueSource = `fetch('/large-header', { method: 'POST', body: 'x', headers: { 'x-safe': 'v'.repeat(4097) } })`
  await assert.rejects(vm.runInContext(largeValueSource, context), /too large/i)
  assertNoWire(context)
}
console.log('renderer fetch header bounds PASS')

{
  const oversized = vm.runInContext(
    `fetch('/too-large', { method: 'POST', body: 'x'.repeat(${BODY_LIMIT + 1}) })`,
    context,
  )
  await assert.rejects(oversized, /too large/i)
  assertNoWire(context)
  const getBody = vm.runInContext(`fetch('/get', { method: 'GET', body: 'x' })`, context)
  await assert.rejects(getBody, /not allowed/i)
  assertNoWire(context)
  const forbiddenMethod = vm.runInContext(`fetch('/method', { method: 'CONNECT' })`, context)
  await assert.rejects(forbiddenMethod, /invalid fetch method/i)
  assertNoWire(context)
}
console.log('renderer fetch body and method bounds PASS')

async function expectMainRejection(input, pattern, nativeRequest) {
  await assert.rejects(enqueueInput(input, nativeRequest), pattern)
}

async function expectRendererMainRejection(reference, pattern, nativeRequest) {
  const pending = vm.runInContext(`fetch(${JSON.stringify(reference)})`, context)
  const wire = takeWire(context)
  await expectMainRejection(ownerInput(wire), pattern, nativeRequest)
  vm.runInContext(`__emoonSettleRendererResource(${wire[0]}, false, "")`, context)
  await assert.rejects(pending, /Renderer resource request failed/)
}

{
  const base = ownerInput([981, 'fetch', '/rpc', 'POST', [], 'eA==', 1, true])
  await expectMainRejection({
    ...base,
    headers: [['cookie', 'must-not-pass']],
  }, /forbidden|invalid/i, 91n)
  await expectRendererMainRejection('fixture://other/rpc', /same-origin|access denied/i, 92n)
  await expectRendererMainRejection('https://example.invalid/rpc', /same-origin|access denied|custom protocol/i, 93n)
  const tooLarge = Buffer.alloc(BODY_LIMIT + 1).toString('base64')
  await expectMainRejection({
    ...base,
    bodyBase64: tooLarge,
    byteLength: BODY_LIMIT + 1,
  }, /too large|invalid/i, 94n)
  assert.equal(seen.some((record) => new URL(record.url).hostname === 'other'), false)
  assert.equal(seen.some((record) => record.url.startsWith('https:')), false)
}
console.log('Main renderer-resource rejection PASS')

win.destroy()
console.log('fetch POST virtual acceptance PASS')
