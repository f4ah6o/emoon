#!/usr/bin/env node
/**
 * Verifies Spec Section 2.2 ("Main の require と ESM import の双方で electron を解決する")
 * and Section 4 (explicit unimplemented API errors with module name + stack trace).
 */

import { readFileSync } from 'node:fs'
import Module, { createRequire, registerHooks } from 'node:module'
import { resolve } from 'node:path'

const mbtPath = resolve(import.meta.dirname, '../../electron_v2/electron_module_js.mbt')
const mbtSrc = readFileSync(mbtPath, 'utf8')
const factoryJs = mbtSrc
  .split('\n')
  .filter((line) => line.trimStart().startsWith('#|'))
  .map((line) => line.replace(/^\s*#\|/, ''))
  .join('\n')

// Load factory as a virtual ESM module
const factoryMod = await import(`data:text/javascript;base64,${Buffer.from(factoryJs).toString('base64')}`)
const electronImpl = factoryMod.createElectronModule({ appName: 'emoon-test', appVersion: '0.2.0' })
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
  unimplementedError: caught.message,
}))
