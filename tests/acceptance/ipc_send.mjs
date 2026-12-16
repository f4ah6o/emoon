#!/usr/bin/env node
// Generic renderer-to-Main one-way IPC checks. The real preload embedded
// source runs in an isolated V8 context; the virtual Main module receives the
// resulting authenticated invoke-transport jobs without a native binary.
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import vm from 'node:vm'

const ROOT = resolve(import.meta.dirname, '../..')
const RENDERER_RESOURCE_CHANNEL = 'emoon:internal:renderer-resource'
const RENDERER_SEND_CHANNEL = 'emoon:internal:renderer-send'

function embeddedLines(src) {
  return src
    .split('\n')
    .filter((line) => line.trimStart().startsWith('#|'))
    .map((line) => line.replace(/^\s*#\|/, ''))
    .join('\n')
}

function preloadFactoryJs(src) {
  const lines = src.split('\n')
  const start = lines.findIndex((line) => line.includes('const __emoonPreload ='))
  const end = lines.findIndex((line) => line.includes('})(__emoonPreloadArgs, __emoonPreloadPlatform, __emoonPreloadLocationJson)'))
  assert.ok(start >= 0, 'preload factory start not found')
  assert.ok(end >= start, 'preload factory end not found')
  return lines
    .slice(start, end + 1)
    .filter((line) => line.trimStart().startsWith('#|'))
    .map((line) => line.replace(/^\s*#\|/, ''))
    .join('\n')
}

const moduleSrc = readFileSync(resolve(ROOT, 'electron_v2/electron_module_js.mbt'), 'utf8')
const preloadSrc = readFileSync(resolve(ROOT, 'cmd/emoon/preload.mbt'), 'utf8')
const bootstrapSrc = readFileSync(resolve(ROOT, 'electron_v2/react_dom_shim.mbt'), 'utf8')
const webPrimitivesSrc = readFileSync(resolve(ROOT, 'electron_v2/web_primitives.mbt'), 'utf8')
const { createElectronModule } = await import(
  `data:text/javascript;base64,${Buffer.from(embeddedLines(moduleSrc)).toString('base64')}`
)

const locationFields = {
  href: 'fixture://root/index.html',
  origin: 'fixture://root',
  protocol: 'fixture:',
  host: 'root',
  hostname: 'root',
  port: '',
  pathname: '/index.html',
  search: '',
  hash: '',
}
const preloadCtx = vm.createContext({})
vm.runInContext(
  embeddedLines(bootstrapSrc) + ';\n' + embeddedLines(webPrimitivesSrc),
  preloadCtx,
  { filename: 'emoon-preload-document.js' },
)
vm.runInContext(
  'const __emoonPreloadArgs = [];\n' +
    'const __emoonPreloadPlatform = "linux";\n' +
    `const __emoonPreloadLocationJson = ${JSON.stringify(JSON.stringify(locationFields))};\n` +
    preloadFactoryJs(preloadSrc),
  preloadCtx,
  { filename: 'emoon-preload-setup.js' },
)

const preloadSource = `
const { ipcRenderer } = require('electron');
globalThis.__ipcSendProbe = {
  send(channel, ...args) { return ipcRenderer.send(channel, ...args); },
  invoke(channel, ...args) { return ipcRenderer.invoke(channel, ...args); },
};
`
vm.runInContext(
  `Function('require', ${JSON.stringify(preloadSource)})(__emoonPreload.require)`,
  preloadCtx,
  { filename: 'preload-ipc-send.cjs' },
)

function probe(source) {
  return vm.runInContext(source, preloadCtx, { filename: 'preload-ipc-send-probe.js' })
}
function takeOutbox() {
  return JSON.parse(probe('__emoonTakeIpcOutbox()'))
}

let enqueue
const mainSends = []
const api = createElectronModule({
  allowRegisteredHandlers: true,
  onLoadFile(id, file, preload, send) {
    enqueue = send
  },
  onIpcSend(id, channel, argsJson, sendId) {
    mainSends.push({ id, channel, args: JSON.parse(argsJson), sendId })
    return true
  },
})
const win = new api.BrowserWindow()
await win.loadFile('index.html')
assert.equal(typeof enqueue, 'function')

async function pumpOutbox() {
  const entries = takeOutbox()
  for (let index = 0; index < entries.length; index++) {
    assert.equal(Number.isSafeInteger(entries[index][0]), true)
    if (index) assert.equal(entries[index][0] > entries[index - 1][0], true)
  }
  const jobs = entries.map(([id, channel, argsJson]) =>
    enqueue(channel, argsJson).then(
      (payload) => {
        probe(`__emoonSettleIpc(${id}, true, ${JSON.stringify(payload)})`)
        return { id, channel, argsJson, payload }
      },
      (error) => {
        probe(`__emoonSettleIpc(${id}, false, "")`)
        throw error
      },
    ),
  )
  const results = await Promise.all(jobs)
  assert.deepEqual(results.map((result) => result.id), entries.map(([id]) => id))
  return { entries, results }
}

// Reserved internal channels are not part of the renderer-facing surface.
for (const channel of [RENDERER_RESOURCE_CHANNEL, RENDERER_SEND_CHANNEL]) {
  assert.throws(() => api.ipcMain.on(channel, () => {}), /reserved/)
  assert.throws(() => api.ipcMain.handle(channel, () => {}), /reserved/)
  assert.throws(() => probe(`__ipcSendProbe.send(${JSON.stringify(channel)}, {})`), /IPC denied/)
  const invokeDenied = probe(`__ipcSendProbe.invoke(${JSON.stringify(channel)}, {})`)
  assert.equal(await invokeDenied.then(() => false, (error) => /IPC denied/.test(error.message)), true)
}
assert.throws(() => probe(`__ipcSendProbe.send('', 'x')`), /Invalid IPC channel/)
assert.throws(() => probe(`__ipcSendProbe.send('send:bad', 1n)`), /Invalid IPC arguments/)
assert.throws(() => probe(`(() => { const cycle = {}; cycle.self = cycle; return __ipcSendProbe.send('send:bad', cycle) })()`), /Invalid IPC arguments/)
assert.throws(() => probe(`__ipcSendProbe.send('send:bad', 'x'.repeat(65536))`), /Invalid IPC arguments/)
assert.deepEqual(takeOutbox(), [])

// send returns undefined, uses the reserved transport channel, preserves the
// call order and argument order, and supplies the authenticated sender frame.
const basic = []
api.ipcMain.on('send:basic', (event, ...args) => {
  basic.push({
    event,
    args,
    senderId: event.sender && event.sender.id,
    frameId: event.senderFrame && event.senderFrame.routingId,
  })
})
assert.equal(probe(`__ipcSendProbe.send('send:basic', 'alpha', 1, { nested: [true, '雪'] }, 'tail')`), undefined)
assert.equal(probe(`__ipcSendProbe.send('send:basic', 'beta', [1, 2, 3])`), undefined)
assert.equal(probe(`__ipcSendProbe.send('send:basic')`), undefined)
const firstBatch = await pumpOutbox()
assert.deepEqual(firstBatch.entries.map((entry) => entry[0]), [1, 2, 3])
assert.deepEqual(firstBatch.entries.map((entry) => entry[1]), [
  RENDERER_SEND_CHANNEL,
  RENDERER_SEND_CHANNEL,
  RENDERER_SEND_CHANNEL,
])
assert.deepEqual(firstBatch.results.map((entry) => entry.payload), ['undefined', 'undefined', 'undefined'])
assert.equal(basic.length, 3)
assert.deepEqual(basic.map((entry) => entry.args), [
  ['alpha', 1, { nested: [true, '雪'] }, 'tail'],
  ['beta', [1, 2, 3]],
  [],
])
for (const entry of basic) {
  assert.equal(entry.event.type, 'frame')
  assert.equal(entry.event.sender, win.webContents)
  assert.equal(entry.event.senderFrame, win.webContents.mainFrame)
  assert.equal(entry.event.processId, win.webContents.mainFrame.processId)
  assert.equal(entry.event.frameId, win.webContents.mainFrame.routingId)
  assert.equal(Number.isSafeInteger(entry.event.processId), true)
  assert.equal(Number.isSafeInteger(entry.event.frameId), true)
  assert.equal(entry.senderId, win.webContents.id)
  assert.equal(entry.frameId, win.webContents.mainFrame.routingId)
}

// Arguments are copied when send is called, not when the owner later drains
// the preload outbox.
const copies = []
api.ipcMain.on('send:copy', (event, value) => { copies.push(value) })
probe(`
globalThis.__mutableSend = { nested: { value: 'before' } };
__ipcSendProbe.send('send:copy', globalThis.__mutableSend);
globalThis.__mutableSend.nested.value = 'after';
`)
await pumpOutbox()
assert.deepEqual(copies, [{ nested: { value: 'before' } }])

// One-way events expose the normal frame reply shortcut. It reuses the
// existing Main-to-renderer notification transport rather than a response
// Promise for the original send.
api.ipcMain.on('send:reply', (event, value) => {
  assert.deepEqual(event.ports, [])
  event.reply('reply:copy', { value })
})
assert.equal(probe(`__ipcSendProbe.send('send:reply', 'ack')`), undefined)
await pumpOutbox()
assert.deepEqual(mainSends, [
  { id: win.webContents.id, channel: 'reply:copy', args: [{ value: 'ack' }], sendId: 1 },
])

// ipcMain.removeListener removes only the selected listener; once still uses
// normal EventEmitter removal semantics.
const kept = []
const removed = []
function keptListener(event, value) { kept.push(value) }
function removedListener(event, value) { removed.push(value) }
api.ipcMain.on('send:remove', keptListener)
api.ipcMain.on('send:remove', removedListener)
api.ipcMain.removeListener('send:remove', removedListener)
assert.equal(probe(`__ipcSendProbe.send('send:remove', 'first')`), undefined)
await pumpOutbox()
assert.deepEqual(kept, ['first'])
assert.deepEqual(removed, [])
api.ipcMain.removeListener('send:remove', keptListener)
assert.equal(probe(`__ipcSendProbe.send('send:remove', 'second')`), undefined)
await pumpOutbox()
assert.deepEqual(kept, ['first'])

let onceCount = 0
api.ipcMain.once('send:once', () => { onceCount++ })
assert.equal(probe(`__ipcSendProbe.send('send:once')`), undefined)
assert.equal(probe(`__ipcSendProbe.send('send:once')`), undefined)
await pumpOutbox()
assert.equal(onceCount, 1)

let removeAllCount = 0
api.ipcMain.on('send:remove-all', () => { removeAllCount++ })
assert.equal(api.ipcMain.removeAllListeners('send:remove-all'), api.ipcMain)
assert.equal(probe(`__ipcSendProbe.send('send:remove-all')`), undefined)
await pumpOutbox()
assert.equal(removeAllCount, 0)

// Sends and invokes share one ordered transport. The middle invoke also
// settles through the normal preload Promise path.
const order = []
api.ipcMain.on('send:mark', (event, value) => { order.push(`send:${value}`) })
api.ipcMain.handle('invoke:mark', (event, value) => {
  order.push(`invoke:${value}`)
  return `reply:${value}`
})
probe(`
__ipcSendProbe.send('send:mark', 'one');
globalThis.__invokeOrderResult = __ipcSendProbe.invoke('invoke:mark', 'two');
__ipcSendProbe.send('send:mark', 'three');
`)
const orderedBatch = await pumpOutbox()
assert.deepEqual(orderedBatch.entries.map((entry) => entry[1]), [
  RENDERER_SEND_CHANNEL,
  'invoke:mark',
  RENDERER_SEND_CHANNEL,
])
assert.deepEqual(order, ['send:one', 'invoke:two', 'send:three'])
assert.equal(orderedBatch.results[1].payload, JSON.stringify('reply:two'))
assert.equal(await probe('__invokeOrderResult'), 'reply:two')
const firstEnvelope = JSON.parse(orderedBatch.entries[0][2])
assert.deepEqual(firstEnvelope, [{ channel: 'send:mark', args: ['one'] }])

// Main-side validation is defense in depth: a forged internal envelope cannot
// reach the renderer-resource channel or mutate the event argument shape.
const basicCount = basic.length
await assert.rejects(
  enqueue(RENDERER_SEND_CHANNEL, JSON.stringify([{ channel: RENDERER_RESOURCE_CHANNEL, args: [] }])),
  /IPC denied/,
)
await assert.rejects(
  enqueue(RENDERER_SEND_CHANNEL, JSON.stringify([{ channel: 'send:basic', args: [], extra: true }])),
  /Invalid renderer send request/,
)
await assert.rejects(
  enqueue(RENDERER_SEND_CHANNEL, JSON.stringify([{ channel: 'send:basic' }])),
  /Invalid renderer send request/,
)
await assert.rejects(
  enqueue(RENDERER_SEND_CHANNEL, JSON.stringify([null])),
  /Invalid renderer send request/,
)
await assert.rejects(
  enqueue(RENDERER_SEND_CHANNEL, JSON.stringify([])),
  /Invalid renderer send request/,
)
await assert.rejects(
  enqueue(RENDERER_SEND_CHANNEL, JSON.stringify([{ channel: 'send:basic', args: [] }, null])),
  /Invalid renderer send request/,
)
assert.equal(basic.length, basicCount)

console.log('IPC renderer send dispatch PASS:', JSON.stringify({
  sends: basic.length,
  ids: firstBatch.entries.map((entry) => entry[0]),
  order,
  removeListener: true,
  resourceChannelDenied: true,
}))
