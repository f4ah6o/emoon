#!/usr/bin/env node
/**
 * Verifies Spec Section 2.2 ("Main の require と ESM import の双方で electron を解決する")
 * and Section 4 (explicit unimplemented API errors with module name + stack trace).
 */

import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import {
  chmodSync,
  copyFileSync,
  mkdtempSync,
  readFileSync,
  realpathSync,
  rmSync,
  writeFileSync,
} from 'node:fs'
import Module, { createRequire, registerHooks } from 'node:module'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'

const mbtPath = resolve(import.meta.dirname, '../../electron_v2/electron_module_js.mbt')
const mbtSrc = readFileSync(mbtPath, 'utf8')
const factoryJs = mbtSrc
  .split('\n')
  .filter((line) => line.trimStart().startsWith('#|'))
  .map((line) => line.replace(/^\s*#\|/, ''))
  .join('\n')

// Load factory as a virtual ESM module
const factoryMod = await import(`data:text/javascript;base64,${Buffer.from(factoryJs).toString('base64')}`)
// Check the JS side independently of the normal-entry native integration.
{
  const { BrowserWindow } = factoryMod.createElectronModule({
    onCreateWindow({ width }) {
      if (width === 0) throw Error('creation rejected')
      return 42
    },
    onLoadFile(id) {
      assert.equal(id, 42)
      throw Error('load rejected')
    },
  })
  assert.throws(() => new BrowserWindow({ width: 0 }), /creation rejected/)
  assert.deepEqual(BrowserWindow.getAllWindows(), [])
  const win = new BrowserWindow()
  assert.equal(win.id, 42)
  let finished = false
  win.webContents.on('did-finish-load', () => { finished = true })
  await assert.rejects(win.loadFile('page.html'), /load rejected/)
  assert.equal(finished, false)
}

// Regression coverage for per-window fullscreen, vibrancy, and background color state.
{
  const compat = factoryMod.createElectronModule({})
  const first = new compat.BrowserWindow({
    fullscreen: true,
    vibrancy: 'sidebar',
    backgroundColor: '#112233',
  })
  const second = new compat.BrowserWindow()
  assert.equal(first.isFullScreen(), true)
  assert.equal(second.isFullScreen(), false)
  assert.equal(first._vibrancy, 'sidebar')
  assert.equal(first._backgroundColor, '#112233')
  assert.equal(second._vibrancy, null)
  assert.equal(second._backgroundColor, undefined)

  const firstEvents = []
  const secondEvents = []
  first.on('enter-full-screen', () => firstEvents.push(`enter:${first.isFullScreen()}`))
  first.on('leave-full-screen', () => firstEvents.push(`leave:${first.isFullScreen()}`))
  second.on('enter-full-screen', () => secondEvents.push(`enter:${second.isFullScreen()}`))
  second.on('leave-full-screen', () => secondEvents.push(`leave:${second.isFullScreen()}`))

  first.setFullScreen(true)
  assert.deepEqual(firstEvents, [])
  first.maximize()
  assert.equal(first.isFullScreen(), true)
  assert.deepEqual(firstEvents, [])
  first.setFullScreen(false)
  first.setFullScreen(false)
  assert.equal(first.isMaximized(), true)
  assert.equal(second.isFullScreen(), false)
  first.unmaximize()
  first.setFullScreen(true)
  first.setFullScreen(true)
  assert.equal(first.isMaximized(), false)
  assert.deepEqual(firstEvents, ['leave:false', 'enter:true'])

  second.maximize()
  second.setFullScreen(true)
  assert.equal(first.isFullScreen(), true)
  assert.equal(second.isMaximized(), true)
  second.unmaximize()
  assert.equal(second.isFullScreen(), true)
  second.setFullScreen(true)
  assert.deepEqual(secondEvents, ['enter:true'])

  first.setVibrancy('sidebar', { state: 'active' })
  assert.equal(first._vibrancy, 'sidebar')
  assert.deepEqual(first._vibrancyOptions, { state: 'active' })
  first.setVibrancy(null)
  assert.equal(first._vibrancy, null)
  assert.equal(first._vibrancyOptions, null)
  first.setBackgroundColor('#abcdef')
  assert.equal(first._backgroundColor, '#abcdef')
  assert.equal(second._vibrancy, null)
  assert.equal(second._backgroundColor, undefined)
  first.destroy()
  second.destroy()
}

const dialogCalls = []
const saveDialogCalls = []
const messageBoxCalls = []
let nextOpenDialogResult = { canceled: true, filePaths: [] }
const nextSaveDialogResult = { canceled: false, filePath: '/tmp/out.txt' }
const nextMessageBoxResult = { response: 1, checkboxChecked: true }
const host = {
  appName: 'emoon-test',
  appVersion: '0.2.0',
  showOpenDialog: async (opts) => {
    dialogCalls.push(opts)
    return nextOpenDialogResult
  },
  showSaveDialog: async (opts) => {
    saveDialogCalls.push(opts)
    return nextSaveDialogResult
  },
  showMessageBox: async (opts) => {
    messageBoxCalls.push(opts)
    return nextMessageBoxResult
  },
}
const electronImpl = factoryMod.createElectronModule(host)
globalThis.__emoonVirtualElectron = electronImpl

// 1. Register ESM hook for `import ... from 'electron'`
registerHooks({
  resolve(specifier, context, nextResolve) {
    if (specifier === 'electron') {
      return { url: 'emoon-virtual:electron', shortCircuit: true }
    }
    return nextResolve(specifier, context)
  },
  load(url, context, nextLoad) {
    if (url === 'emoon-virtual:electron') {
      const names = Object.keys(globalThis.__emoonVirtualElectron)
      const source = [
        'const e = globalThis.__emoonVirtualElectron;',
        'export default e;',
        ...names.map((n) => `export const ${n} = e[${JSON.stringify(n)}];`),
      ].join('\n')
      return { format: 'module', source, shortCircuit: true }
    }
    return nextLoad(url, context)
  },
})

// 2. Register CJS hook for `require('electron')`
const origLoad = Module._load
Module._load = function (request, parent, isMain) {
  if (request === 'electron') return globalThis.__emoonVirtualElectron
  return origLoad.call(this, request, parent, isMain)
}

// Verify ESM import
const esmElectron = await import('electron')
await esmElectron.app.whenReady()
const win = new esmElectron.BrowserWindow({ title: 'TestWin', width: 1024, height: 768 })
await win.loadURL('app://index.html')
esmElectron.ipcMain.handle('ping', (_ev, msg) => `pong:${msg}`)
const pong = await esmElectron.ipcMain._invoke('ping', {}, 'hello')
if (pong !== 'pong:hello') throw new Error(`Expected pong:hello, got ${pong}`)

// Verify CJS require resolves the exact same virtual module
const req = createRequire(import.meta.url)
const cjsElectron = req('electron')
if (cjsElectron.app !== esmElectron.app) {
  throw new Error('CJS require("electron") and ESM import("electron") returned different instances')
}
if (cjsElectron.BrowserWindow.getAllWindows().length !== 1) {
  throw new Error('Expected 1 open BrowserWindow')
}

// Verify BrowserWindow.fromWebContents, View, WebContentsView, and P1 APIs
if (esmElectron.BrowserWindow.fromWebContents(win.webContents) !== win) {
  throw new Error('BrowserWindow.fromWebContents did not return owning window')
}
const childView = new esmElectron.WebContentsView()
win.contentView.addChildView(childView)
if (win.contentView.children.length !== 1) {
  throw new Error('Expected 1 child view on contentView')
}
await childView.webContents.loadURL('app://sidebar.html')
if (childView.webContents.getURL() !== 'app://sidebar.html') {
  throw new Error(`Unexpected childView URL: ${childView.webContents.getURL()}`)
}

const firstOpenOptions = { properties: ['openFile'] }
const openRes = await esmElectron.dialog.showOpenDialog(win, firstOpenOptions)
if (openRes.canceled !== true) throw new Error('Expected default dialog canceled=true')
assert.equal(dialogCalls[0], firstOpenOptions)

const unicodeOpenPath = '/tmp/é🌙/ファイル.txt'
const openOptions = {
  properties: ['openFile', 'openDirectory', 'createDirectory', 'multiSelections', 'showHiddenFiles'],
  defaultPath: '/tmp/é🌙',
  title: 'Select é🌙',
  buttonLabel: '開く',
  filters: [{ name: 'Unicode é', extensions: ['txt', 'md'] }],
}
nextOpenDialogResult = { canceled: false, filePaths: [unicodeOpenPath] }
assert.deepEqual(await esmElectron.dialog.showOpenDialog(openOptions), nextOpenDialogResult)
assert.equal(dialogCalls[1], openOptions)
assert.deepEqual(await esmElectron.dialog.showOpenDialog(win, openOptions), nextOpenDialogResult)
assert.equal(dialogCalls[2], openOptions)
assert.deepEqual(await esmElectron.dialog.showOpenDialog(win), nextOpenDialogResult)
assert.deepEqual(dialogCalls[3], {})
assert.deepEqual(await esmElectron.dialog.showOpenDialog(), nextOpenDialogResult)
assert.deepEqual(dialogCalls[4], {})
assert.equal(dialogCalls.length, 5)

const saveOptions = { title: 'Save é🌙', defaultPath: '/tmp/out.txt' }
assert.deepEqual(await esmElectron.dialog.showSaveDialog(saveOptions), nextSaveDialogResult)
assert.equal(saveDialogCalls[0], saveOptions)
assert.deepEqual(await esmElectron.dialog.showSaveDialog(win, saveOptions), nextSaveDialogResult)
assert.equal(saveDialogCalls[1], saveOptions)
assert.deepEqual(await esmElectron.dialog.showSaveDialog(win), nextSaveDialogResult)
assert.deepEqual(saveDialogCalls[2], {})
assert.deepEqual(await esmElectron.dialog.showSaveDialog(), nextSaveDialogResult)
assert.deepEqual(saveDialogCalls[3], {})
assert.equal(saveDialogCalls.length, 4)

const messageBoxOptions = { type: 'info', message: 'Hello é🌙', buttons: ['Cancel', 'OK'] }
assert.deepEqual(await esmElectron.dialog.showMessageBox(messageBoxOptions), nextMessageBoxResult)
assert.equal(messageBoxCalls[0], messageBoxOptions)
assert.deepEqual(await esmElectron.dialog.showMessageBox(win, messageBoxOptions), nextMessageBoxResult)
assert.equal(messageBoxCalls[1], messageBoxOptions)
assert.deepEqual(await esmElectron.dialog.showMessageBox(win), nextMessageBoxResult)
assert.deepEqual(messageBoxCalls[2], {})
assert.deepEqual(await esmElectron.dialog.showMessageBox(), nextMessageBoxResult)
assert.deepEqual(messageBoxCalls[3], {})
assert.equal(messageBoxCalls.length, 4)

await esmElectron.shell.openExternal('https://example.com')
let blockedShell = false
try {
  await esmElectron.shell.openExternal('javascript:alert(1)')
} catch {
  blockedShell = true
}
if (!blockedShell) throw new Error('Expected shell.openExternal to reject javascript: URL')

const menu = esmElectron.Menu.buildFromTemplate([{ label: 'File' }])
esmElectron.Menu.setApplicationMenu(menu)
if (esmElectron.Menu.getApplicationMenu() !== menu) throw new Error('Menu mismatch')

const img = esmElectron.nativeImage.createEmpty()
if (!img.isEmpty()) throw new Error('Expected empty nativeImage')
const tray = new esmElectron.Tray(img)
tray.setToolTip('emoon')
tray.destroy()
if (!tray.isDestroyed()) throw new Error('Expected destroyed Tray')

const notif = new esmElectron.Notification({ title: 'hi', body: 'ok' })
let notifShown = false
notif.on('show', () => { notifShown = true })
notif.show()
if (!notifShown || !esmElectron.Notification.isSupported()) throw new Error('Notification failed')

if (esmElectron.powerMonitor.getSystemIdleState() !== 'active') throw new Error('powerMonitor failed')
if (esmElectron.systemPreferences.isDarkMode() !== true) throw new Error('systemPreferences failed')
if (esmElectron.webUtils.getPathForFile({ path: '/tmp/a.txt' }) !== '/tmp/a.txt') throw new Error('webUtils failed')
if (esmElectron.screen.getPrimaryDisplay().bounds.width !== 1920) throw new Error('screen failed')

assert.equal(typeof esmElectron.autoUpdater.on, 'function')
assert.equal(typeof esmElectron.autoUpdater.once, 'function')
assert.equal(esmElectron.autoUpdater.getFeedURL(), '')
assert.throws(() => esmElectron.autoUpdater.downloadUpdate(), {
  code: 'EMOON_UNIMPLEMENTED_API',
  message: /electron\.autoUpdater\.downloadUpdate/,
})
esmElectron.autoUpdater.setFeedURL({ url: 'https://updates.example.com/feed' })
assert.equal(esmElectron.autoUpdater.getFeedURL(), 'https://updates.example.com/feed')
const updateEvents = []
esmElectron.autoUpdater.once('checking-for-update', () => updateEvents.push('checking-for-update'))
esmElectron.autoUpdater.on('update-not-available', () => updateEvents.push('update-not-available'))
esmElectron.autoUpdater.checkForUpdates()
assert.deepEqual(updateEvents, [])
await new Promise((resolve) => setImmediate(resolve))
assert.deepEqual(updateEvents, ['checking-for-update', 'update-not-available'])
esmElectron.autoUpdater.setFeedURL('https://updates.example.com/string-feed')
assert.equal(esmElectron.autoUpdater.getFeedURL(), 'https://updates.example.com/string-feed')
for (const invalid of [{}, { url: 42 }, null, undefined]) {
  esmElectron.autoUpdater.setFeedURL(invalid)
  assert.equal(esmElectron.autoUpdater.getFeedURL(), '')
}
esmElectron.autoUpdater.quitAndInstall()

// Verify unimplemented API throws explicit error with module name and stack trace
let caught = null
try {
  esmElectron.sharedTexture.importSharedTexture()
} catch (err) {
  caught = err
}
if (!caught || !caught.message.includes('electron.sharedTexture.importSharedTexture') || !caught.stack) {
  throw new Error(`Expected explicit unimplemented error with stack, got: ${caught}`)
}

win.close()
if (esmElectron.BrowserWindow.getAllWindows().length !== 0) {
  throw new Error('Expected 0 open BrowserWindows after close')
}

console.log('Virtual electron ESM+CJS PASS:', JSON.stringify({
  appName: esmElectron.app.getName(),
  pong,
  p1Verified: true,
  unimplementedError: caught.message,
}))

// Main-side handoff only. Use the diagnostic app's actual registration.
// The host supplies serialized input here, without a renderer or native loop.
let receive
let loadReturned = false
host.onLoadFile = () => {
  loadReturned = false
  queueMicrotask(() => { loadReturned = true })
}
host.onFileLoaded = (id, generation, dispatch) => {
  assert.ok(loadReturned)
  receive = dispatch
}
await import('../fixtures/renderer-diagnostic/main.js')
const [diagnostic] = esmElectron.BrowserWindow.getAllWindows()
const channel = 'diagnostic:increment'
await assert.rejects(receive(channel, '[41]'), /IPC denied/)
host.allowInvoke = (id, generation, name) =>
  id === diagnostic.id && generation === 1 && name === channel
await assert.rejects(receive('ping', '[]'), /IPC denied/)
await assert.rejects(receive(channel, '{}'), /Invalid IPC arguments/)
await assert.rejects(receive(channel, '[null]'), /Invalid diagnostic value/)
assert.equal(await receive(channel, '[41]'), '42')
const pending = receive(channel, '[41]')
await Promise.resolve()
diagnostic.webContents.reload()
await assert.rejects(pending, /IPC denied/)
host.allowInvoke = (id, generation, name) => id === diagnostic.id && name === channel
await assert.rejects(receive(channel, '[41]'), /IPC denied/)
const stale = receive
const load = diagnostic.loadFile('pages/index.html')
assert.equal(receive, stale)
await load
assert.notEqual(receive, stale)
assert.equal(await receive(channel, '[41]'), '42')
const queued = receive(channel, '[41]')
diagnostic.close()
await assert.rejects(queued, /IPC denied/)
console.log('Diagnostic Main handler and document revocation PASS')

// Simulate a host retaining a Main-side callback while dispatch is pending.
{
  let enqueue, release, early
  const seen = []
  const api = factoryMod.createElectronModule({
    onLoadFile(id, file, preload, send) {
      enqueue = send
      early = send('read', '[1]')
      if (file === 'broken') throw Error('load failed')
      return new Promise(resolve => { release = resolve })
    },
    allowInvoke: (id, document, channel) =>
      id === 1 && document === 1 && channel === 'read',
  })
  const first = new api.BrowserWindow()
  api.ipcMain.handle('read', (event, value) => {
    assert.equal(event.sender, first.webContents)
    seen.push(value)
    return value === 3 ? new Promise(() => {}) : value
  })
  const loading = first.loadFile('one')
  const second = enqueue('read', '[2]')
  await new Promise(resolve => setImmediate(resolve))
  assert.deepEqual(seen, [])
  release()
  await loading
  assert.deepEqual(await Promise.all([early, second]), ['1', '2'])
  assert.deepEqual(seen, [1, 2])
  await assert.rejects(enqueue('read', ' '.repeat(65537)), /IPC denied/)
  const hanging = enqueue('read', '[3]')
  await Promise.resolve()
  assert.deepEqual(seen, [1, 2, 3])
  first.removeAllListeners()
  first.destroy()
  await assert.rejects(hanging, /IPC denied/)
  await assert.rejects(first.loadFile('again'), /Window destroyed/)

  const other = new api.BrowserWindow()
  const loaded = other.loadFile('two')
  release()
  await loaded
  await assert.rejects(early, /IPC denied/)
  const failed = other.loadFile('broken')
  await assert.rejects(failed, /load failed/)
  await assert.rejects(early, /IPC denied/)
  await assert.rejects(enqueue('read', '[]'), /IPC denied/)
  const staleLoad = other.loadFile('three')
  const jobs = [early, ...Array.from({length: 63}, () => enqueue('read', '[]'))]
  await assert.rejects(enqueue('read', '[]'), /IPC denied/)
  await other.loadURL('about:blank')
  await Promise.all(jobs.map(job => assert.rejects(job, /IPC denied/)))
  release()
  await staleLoad
  assert.deepEqual(seen, [1, 2, 3])
}
console.log('Main host queue and cancellation PASS')

if (process.platform === 'darwin') {
  const tempDir = mkdtempSync(join(tmpdir(), 'emoon-open-dialog-test-'))
  try {
    const factoryPath = join(tempDir, 'factory.mjs')
    const childPath = join(tempDir, 'child.mjs')
    const helperPath = join(tempDir, 'emoon-open-dialog')
    const nodePath = join(tempDir, 'node')

    writeFileSync(factoryPath, factoryJs)
    writeFileSync(childPath, `import { pathToFileURL } from 'node:url'
const { createElectronModule } = await import(pathToFileURL(process.argv[2]).href)
const electron = createElectronModule({})
const options = JSON.parse(process.env.EMOON_OPEN_DIALOG_OPTIONS_JSON || '{}')
try {
  const result = await electron.dialog.showOpenDialog(options)
  process.stdout.write(JSON.stringify({ ok: true, result }) + String.fromCharCode(10))
} catch (error) {
  process.stdout.write(JSON.stringify({ ok: false, message: error.message, code: error.code || null }) + String.fromCharCode(10))
}
`)
    writeFileSync(helperPath, `#!/usr/bin/env node
const fs = require('node:fs')
if (process.env.EMOON_FAKE_OPEN_DIALOG_MODE === 'early-exit') {
  process.stderr.write('helper exited without reading stdin')
  process.exit(7)
}
const payload = fs.readFileSync(0, 'utf8')
const parsedPayload = JSON.parse(payload)
fs.writeFileSync(process.env.EMOON_FAKE_OPEN_DIALOG_CAPTURE, JSON.stringify({
  argumentCount: process.argv.length - 2,
  payload: parsedPayload,
}))
const mode = process.env.EMOON_FAKE_OPEN_DIALOG_MODE
if (mode === 'invalid-json') {
  process.stdout.write('not json' + String.fromCharCode(10))
} else if (mode === 'invalid-shape') {
  process.stdout.write(JSON.stringify({ canceled: 'yes', filePaths: [] }) + String.fromCharCode(10))
} else if (mode === 'helper-error') {
  process.stderr.write('synthetic helper failure' + String.fromCharCode(10))
  process.exitCode = 7
} else if (mode === 'cancel') {
  process.stdout.write(JSON.stringify({ canceled: true, filePaths: [] }) + String.fromCharCode(10))
} else {
  const filePaths = JSON.parse(process.env.EMOON_FAKE_OPEN_DIALOG_PATHS || '[]')
  process.stdout.write(JSON.stringify({ canceled: false, filePaths }) + String.fromCharCode(10))
}
`)
    chmodSync(helperPath, 0o755)
    copyFileSync(realpathSync(process.execPath), nodePath)
    chmodSync(nodePath, 0o755)

    function runDialogCase(mode, dialogOptions, filePaths = []) {
      const capturePath = join(tempDir, `capture-${mode}.json`)
      const child = spawnSync(nodePath, [childPath, factoryPath], {
        encoding: 'utf8',
        env: {
          ...process.env,
          PATH: `${tempDir}:${process.env.PATH || ''}`,
          ELECTRON_RUN_AS_NODE: '1',
          EMOON_FAKE_OPEN_DIALOG_CAPTURE: capturePath,
          EMOON_FAKE_OPEN_DIALOG_MODE: mode,
          EMOON_FAKE_OPEN_DIALOG_PATHS: JSON.stringify(filePaths),
          EMOON_OPEN_DIALOG_OPTIONS_JSON: JSON.stringify(dialogOptions),
        },
      })
      if (child.error) throw child.error
      assert.equal(child.status, 0, child.stderr || child.stdout)
      const lines = child.stdout.trim().split('\n').filter(Boolean)
      const outcome = JSON.parse(lines.at(-1))
      return { capturePath, outcome }
    }

    const dialogOptions = {
      properties: ['openFile', 'openDirectory', 'createDirectory', 'multiSelections', 'showHiddenFiles'],
      defaultPath: '/tmp/é🌙/開始',
      title: 'Choose é🌙',
      buttonLabel: '開く',
      filters: [{ name: 'Documents é', extensions: ['txt', 'md'] }],
    }
    const unicodePaths = ['/tmp/é🌙/ファイル.txt', '/tmp/é🌙/second file.txt']
    const valid = runDialogCase('valid', dialogOptions, unicodePaths)
    assert.deepEqual(valid.outcome, {
      ok: true,
      result: { canceled: false, filePaths: unicodePaths },
    })
    const captured = JSON.parse(readFileSync(valid.capturePath, 'utf8'))
    assert.equal(captured.argumentCount, 0)
    assert.deepEqual(captured.payload, dialogOptions)

    const canceled = runDialogCase('cancel', { properties: ['openFile'] })
    assert.deepEqual(canceled.outcome, {
      ok: true,
      result: { canceled: true, filePaths: [] },
    })

    for (const mode of ['invalid-json', 'invalid-shape', 'helper-error', 'early-exit']) {
      const failed = runDialogCase(mode, { properties: ['openFile'] })
      assert.equal(failed.outcome.ok, false)
      assert.match(failed.outcome.message, /open dialog|invalid/i)
      if (mode === 'helper-error' || mode === 'early-exit') assert.equal(failed.outcome.code, 'EMOON_OPEN_DIALOG_FAILED')
    }
    console.log('macOS open dialog protocol PASS')
  } finally {
    rmSync(tempDir, { recursive: true, force: true })
  }
}

// Regression coverage for generic Electron runtime APIs added for multi-app support
{
  const loadedFiles = []
  const events = []
  const mod = factoryMod.createElectronModule({
    appName: 'GenericApp',
    appVersion: '1.2.3',
    onCreateWindow() {
      return 77
    },
    onLoadFile(id, filePath) {
      loadedFiles.push({ id, filePath })
    },
  })

  let createdWin = null
  mod.app.on('browser-window-created', (_ev, w) => {
    createdWin = w
    events.push('browser-window-created')
  })

  const win = new mod.BrowserWindow({ show: false, width: 800, height: 600 })
  assert.equal(createdWin, win)
  assert.equal(mod.webContents.fromId(win.webContents.id), win.webContents)
  assert.ok(mod.webContents.getAllWebContents().includes(win.webContents))

  win.webContents.on('dom-ready', () => events.push('dom-ready'))
  win.webContents.on('did-finish-load', () => events.push('did-finish-load'))
  win.on('ready-to-show', () => events.push('ready-to-show'))

  await win.loadURL('file:///tmp/my%20app/index.html?tab=1#main')
  assert.deepEqual(loadedFiles, [{ id: 77, filePath: '/tmp/my app/index.html' }])
  assert.deepEqual(events, [
    'browser-window-created',
    'dom-ready',
    'did-finish-load',
    'ready-to-show',
  ])

  // Synchronous IPC handler (_sendSync)
  mod.ipcMain.on('sync-add', (ev, a, b) => {
    ev.returnValue = { sum: a + b, senderId: ev.sender.id }
  })
  const syncRes = JSON.parse(mod.ipcMain._sendSync(win.id, 'sync-add', JSON.stringify([4, 9])))
  assert.deepEqual(syncRes, { sum: 13, senderId: win.webContents.id })

  // app.name setter & extra paths
  mod.app.name = 'RenamedApp'
  assert.equal(mod.app.getName(), 'RenamedApp')
  assert.equal(mod.app.name, 'RenamedApp')
  assert.equal(typeof mod.app.getPath('desktop'), 'string')
  assert.equal(typeof mod.app.getPath('documents'), 'string')

  // MenuItem & Menu mutation helpers
  const menu = new mod.Menu()
  const itemA = new mod.MenuItem({ id: 'file-new', label: 'New' })
  const itemB = new mod.MenuItem({ id: 'file-open', label: 'Open' })
  menu.append(itemA)
  menu.insert(0, itemB)
  assert.equal(menu.items.length, 2)
  assert.equal(menu.items[0].id, 'file-open')
  assert.equal(menu.getMenuItemById('file-new'), itemA)

  // MessageChannelMain
  const { port1, port2 } = new mod.MessageChannelMain()
  const received = []
  port2.on('message', (ev) => received.push(ev.data))
  port2.start()
  port1.postMessage({ hello: 'world' })
  await Promise.resolve()
  assert.deepEqual(received, [{ hello: 'world' }])
  port1.close()
  port2.close()

  // crashReporter & systemPreferences
  mod.crashReporter.start({ submitURL: 'https://example.invalid', uploadToServer: false })
  assert.equal(mod.crashReporter.getLastCrashReport(), null)
  assert.equal(typeof mod.systemPreferences.getUserDefault('AppleInterfaceStyle', 'string'), 'string')

  win.destroy()
  assert.equal(mod.webContents.fromId(77), undefined)
  console.log('Generic Electron multi-app API coverage PASS')
}
