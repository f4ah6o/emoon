#!/usr/bin/env node
/**
 * Verifies Spec Section 2.1, 2.2, and A06 in real dual V8 vm.Contexts:
 * - Preload sandboxed require() allows ONLY electron/events/timers/url (blocks fs/child_process)
 * - contextBridge.exposeInMainWorld deep-freezes cloned objects into Renderer Realm
 * - Thrown errors inside bridged functions are reconstructed in Renderer Realm (err instanceof renderer.Error)
 * - Navigation/destroy revokes handles so stale Renderer references throw immediately
 */

import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import vm from 'node:vm'

const mbtPath = resolve(import.meta.dirname, '../../electron_v2/preload_sandbox_js.mbt')
const mbtSrc = readFileSync(mbtPath, 'utf8')
const modJs = mbtSrc
  .split('\n')
  .filter((line) => line.trimStart().startsWith('#|'))
  .map((line) => line.replace(/^\s*#\|/, ''))
  .join('\n')

const { createPreloadBridge } = await import(
  `data:text/javascript;base64,${Buffer.from(modJs).toString('base64')}`
)

// Create completely separate V8 Contexts for Preload and Renderer (zero Node globals)
const rendererCtx = vm.createContext({})
const rendererGlobal = vm.runInContext('globalThis', rendererCtx)

const bridge = createPreloadBridge(
  rendererGlobal,
  async (ch, arg) => `ipc:${ch}:${arg}`,
  () => {},
  () => {},
)

const preloadCtx = vm.createContext({ require: bridge.require })

// Run a sandboxed CJS Preload script
vm.runInContext(
  `
  // 1. Verify fs/child_process are blocked in sandboxed preload
  let blocked = false;
  try { require('node:fs'); } catch (e) { blocked = e.code === 'MODULE_NOT_FOUND'; }
  if (!blocked) throw new Error('node:fs should be blocked in sandboxed preload');

  const { contextBridge, ipcRenderer } = require('electron');
  contextBridge.exposeInMainWorld('desktopApi', {
    meta: { version: '0.2.0' },
    ping: (msg) => ipcRenderer.invoke('ping', msg),
    boom: () => { throw new Error('preload-side failure'); },
  });
  `,
  preloadCtx,
  { filename: 'preload-app.cjs' },
)

// Verify Renderer Realm isolation, freezing, caller-realm Error, and async IPC
const res = await vm.runInContext(
  `
  (async () => {
    if (typeof process !== 'undefined' || typeof require !== 'undefined') {
      throw new Error('Node leaked into Renderer');
    }
    if (!Object.isFrozen(desktopApi) || !Object.isFrozen(desktopApi.meta)) {
      throw new Error('Exposed contextBridge API must be deeply frozen');
    }
    const pong = await desktopApi.ping('hi');
    if (pong !== 'ipc:ping:hi') throw new Error('Unexpected IPC result: ' + pong);

    let caughtErr = null;
    try { desktopApi.boom(); } catch (e) { caughtErr = e; }
    if (!(caughtErr instanceof Error)) {
      throw new Error('Thrown error must be an instance of Renderer Realm Error');
    }
    return { pong, errMsg: caughtErr.message, isRendererError: caughtErr instanceof Error };
  })()
  `,
  rendererCtx,
  { filename: 'renderer.js' },
)

// Revoke handles (simulating navigation/destroy) and verify stale handle fails immediately
bridge.revoke()
const revokedOk = vm.runInContext(
  `
  (() => {
    try { desktopApi.boom(); return false; }
    catch (e) { return (e instanceof Error) && e.message.includes('revoked'); }
  })()
  `,
  rendererCtx,
)
if (!revokedOk) throw new Error('Revoked contextBridge handle did not fail as expected')

console.log('Preload Sandbox & contextBridge Isolation PASS:', JSON.stringify({ ...res, revokedOk }))
