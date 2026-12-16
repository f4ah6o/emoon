#!/usr/bin/env node
/**
 * Generic virtual-host regression for custom-scheme loadURL navigation.
 * It exercises the real Main-side virtual electron module without depending on
 * an application-specific protocol schema or a display server.
 */

import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'

const mbtPath = resolve(import.meta.dirname, '../../electron_v2/electron_module_js.mbt')
const mbtSrc = readFileSync(mbtPath, 'utf8')
const factoryJs = mbtSrc
  .split('\n')
  .filter((line) => line.trimStart().startsWith('#|'))
  .map((line) => line.replace(/^\s*#\|/, ''))
  .join('\n')
const factoryMod = await import(`data:text/javascript;base64,${Buffer.from(factoryJs).toString('base64')}`)

const encoder = new TextEncoder()
const decoder = new TextDecoder()
const decode64 = (text) => decoder.decode(Buffer.from(text, 'base64'))
const response = (text, status = 200, headers = {}) => new Response(encoder.encode(text), {
  status,
  headers,
})
const tick = () => new Promise((resolve) => setImmediate(resolve))

function fixtureResponses() {
  const html = '<!doctype html><html><head><link rel="stylesheet" href="./assets/site.css"><script type="module" src="./assets/main.js"></script></head><body><div id="status"></div></body></html>'
  const files = new Map([
    ['/index.html', response(html, 203, {
      'content-type': 'text/html; charset=utf-8',
      'x-fixture': 'navigation',
    })],
    ['/assets/site.css', response('@import "./nested.css";\n#status { width: 12px; }', 200, { 'content-type': 'text/css' })],
    ['/assets/nested.css', response('#status { height: 12px; }', 200, { 'content-type': 'text/css' })],
    ['/assets/main.js', response('import { value } from "./dep.js";\nexport const ready = value;\nexport const later = import("./dynamic.js");', 200, { 'content-type': 'text/javascript' })],
    ['/assets/dep.js', response('export const value = 42;', 200, { 'content-type': 'text/javascript' })],
    ['/assets/dynamic.js', response('export const dynamic = 7;', 200, { 'content-type': 'text/javascript' })],
  ])
  return async (request) => {
    await tick()
    const url = new URL(request.url)
    const found = files.get(url.pathname)
    if (!found) return response('missing', 404, { 'content-type': 'text/plain' })
    return found.clone()
  }
}

{
  const hostCalls = []
  const loaded = []
  const api = factoryMod.createElectronModule({
    onCreateWindow: () => 17,
    onLoadURL(id, generation, bundle, preload, enqueue, current, extraArguments) {
      hostCalls.push({ id, generation, bundle, preload, current: current(), extraArguments })
      return 'host-complete'
    },
    onFileLoaded(id, generation) {
      loaded.push({ id, generation })
    },
  })
  api.protocol.handle('fixture', fixtureResponses())
  const win = new api.BrowserWindow({
    webPreferences: {
      preload: 'preload.js',
      additionalArguments: ['--fixture'],
    },
  })
  let finished = false
  win.webContents.on('did-finish-load', () => { finished = true })
  const result = await win.loadURL('fixture://root/index.html')
  assert.equal(result, 'host-complete')
  assert.equal(finished, true)
  assert.equal(win.webContents.isLoading(), false)
  assert.equal(win.webContents.getURL(), 'fixture://root/index.html')
  assert.equal(win.webContents.mainFrame.url, 'fixture://root/index.html')
  assert.equal(win.webContents.mainFrame.origin, 'fixture://root')
  assert.equal(hostCalls.length, 1)
  assert.deepEqual(loaded, [{ id: 17, generation: 1 }])
  const call = hostCalls[0]
  assert.equal(call.id, 17)
  assert.equal(call.generation, 1)
  assert.equal(call.preload, 'preload.js')
  assert.deepEqual(call.extraArguments, ['--fixture'])
  assert.equal(call.current, true)
  const bundle = call.bundle
  assert.equal(bundle.status, 203)
  assert.equal(bundle.headers['content-type'], 'text/html; charset=utf-8')
  assert.equal(bundle.headers['x-fixture'], 'navigation')
  assert.equal(bundle.origin, 'fixture://root')
  assert.equal(bundle.host, 'root')
  assert.equal(bundle.hostname, 'root')
  assert.equal(bundle.port, '')
  assert.match(decode64(bundle.bodyBase64), /<script type="module" src="\.\/assets\/main\.js">/)
  const edge = (reference) => bundle.resources.find((item) =>
    item.parent === 'fixture://root/index.html' && item.reference === reference)
  const moduleEdge = edge('./assets/main.js')
  assert.ok(moduleEdge, 'missing root module edge')
  assert.equal(moduleEdge.url, 'fixture://root/assets/main.js')
  assert.equal(moduleEdge.headers['content-type'], 'text/javascript')
  assert.match(decode64(moduleEdge.bodyBase64), /export const ready = value/)
  assert.deepEqual(moduleEdge.imports.sort(), ['./dep.js', './dynamic.js'].sort())
  const cssEdge = edge('./assets/site.css')
  assert.ok(cssEdge, 'missing stylesheet edge')
  assert.deepEqual(cssEdge.imports, ['./nested.css'])
  assert.ok(bundle.resources.some((item) =>
    item.parent === 'fixture://root/assets/main.js' && item.reference === './dep.js'))
  assert.ok(bundle.resources.some((item) =>
    item.parent === 'fixture://root/assets/main.js' && item.reference === './dynamic.js'))
  assert.ok(bundle.resources.some((item) =>
    item.parent === 'fixture://root/assets/site.css' && item.reference === './nested.css'))

  api.protocol.handle('failing', async () => {
    await tick()
    throw Error('handler failed')
  })
  await assert.rejects(win.loadURL('failing://root/index.html'), /handler failed/)
  assert.equal(win.webContents.isLoading(), false)
  assert.equal(hostCalls.length, 1)
  win.destroy()
}
console.log('virtual loadURL protocol bundle PASS')

{
  let hostCalls = 0
  let release
  const api = factoryMod.createElectronModule({
    onCreateWindow: () => 23,
    onLoadURL() {
      hostCalls += 1
    },
  })
  api.protocol.handle('slow', () => new Promise((resolve) => { release = resolve }))
  const win = new api.BrowserWindow()
  const pending = win.loadURL('slow://root/index.html')
  await tick()
  assert.equal(win.webContents.isLoading(), true)
  win.destroy()
  release(response('<html></html>'))
  await assert.rejects(pending, (error) => error && error.code === 'ERR_ABORTED')
  assert.equal(hostCalls, 0)
  assert.equal(win.webContents.isLoading(), false)
}
console.log('virtual loadURL destroy cancellation PASS')

{
  const hostUrls = []
  const releases = new Map()
  const api = factoryMod.createElectronModule({
    onCreateWindow: () => 29,
    onLoadURL(id, generation, bundle) {
      hostUrls.push(bundle.url)
    },
  })
  api.protocol.handle('first', () => new Promise((resolve) => { releases.set('first', resolve) }))
  api.protocol.handle('second', fixtureResponses())
  const win = new api.BrowserWindow()
  const first = win.loadURL('first://root/index.html')
  await tick()
  const second = win.loadURL('second://root/index.html')
  releases.get('first')(response('<html>stale</html>'))
  await assert.rejects(first, (error) => error && error.code === 'ERR_ABORTED')
  await second
  assert.deepEqual(hostUrls, ['second://root/index.html'])
  assert.equal(win.webContents.getURL(), 'second://root/index.html')
  win.destroy()
}
console.log('virtual loadURL stale renavigation PASS')

{
  let enqueue
  const api = factoryMod.createElectronModule({
    onCreateWindow: () => 31,
    onLoadURL(id, generation, bundle, preload, send) {
      enqueue = send
      throw Error('owner rejected document')
    },
  })
  api.protocol.handle('broken', fixtureResponses())
  const win = new api.BrowserWindow()
  api.ipcMain.handle('probe', () => 'never')
  await assert.rejects(win.loadURL('broken://root/index.html'), /owner rejected document/)
  await assert.rejects(enqueue('probe', '[]'), /IPC denied/)
  assert.equal(win.webContents.isLoading(), false)
  win.destroy()
}
console.log('virtual loadURL owner failure cleanup PASS')

{
  let destroyed = 0, attempts = 0
  const api = factoryMod.createElectronModule({
    onCreateWindow: () => 32,
    onWindowDestroyed() { destroyed++ },
  })
  const win = new api.BrowserWindow()
  win.on('close', event => {
    assert.equal(event.defaultPrevented, false)
    if (++attempts === 1) event.preventDefault()
  })
  win.close()
  assert.equal(win.isDestroyed(), false)
  assert.equal(destroyed, 0)
  win.close()
  win.close()
  assert.equal(win.isDestroyed(), true)
  assert.equal(attempts, 2)
  assert.equal(destroyed, 1)
}
console.log('virtual cancelable window close PASS')
