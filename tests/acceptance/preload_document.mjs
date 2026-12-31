#!/usr/bin/env node
/**
 * Preload document-environment acceptance checks.
 *
 * Evaluates the real embedded React DOM bootstrap and preload setup in an
 * isolated V8 context, then runs a representative sandboxed preload that uses
 * document, window, location, navigation, process.isMainFrame, and the
 * electron-only require surface.
 */

import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import vm from 'node:vm'

const ROOT = resolve(import.meta.dirname, '../..')
const preloadPath = resolve(ROOT, 'cmd/emoon/preload.mbt')
const localePath = resolve(ROOT, 'cmd/emoon/renderer_locale.mbt')
const preloadSrc = readFileSync(preloadPath, 'utf8')
const localeSrc = readFileSync(localePath, 'utf8')

function preloadBootstrapJs(src) {
  const lines = src.split('\n')
  const fnStart = lines.findIndex((line) => line.includes('fn preload_dom_bootstrap()'))
  const fnEnd = lines.findIndex((line, i) => i > fnStart && line.includes('fn renderer_dom_bootstrap()'))
  assert.ok(fnStart >= 0, 'preload_dom_bootstrap start not found')
  assert.ok(fnEnd > fnStart, 'preload_dom_bootstrap end not found')
  return lines
    .slice(fnStart, fnEnd)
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

assert.match(preloadSrc, /location_json\?\s*:\s*String/)
const bootstrapCall = preloadSrc.indexOf('preload_dom_bootstrap()')
const setupEval = preloadSrc.indexOf('win.preload_eval_script(setup_src, path)')
assert.ok(bootstrapCall >= 0, 'preload document bootstrap is missing')
assert.ok(setupEval > bootstrapCall, 'preload setup must be evaluated after the document bootstrap')
assert.ok(!preloadSrc.includes('dsh-app:'), 'preload environment must not contain application-specific protocol branches')

const bootstrapJs = preloadBootstrapJs(localeSrc)
const factoryJs = preloadFactoryJs(preloadSrc)

const defaultLocation = {
  href: 'file:///index.html',
  origin: 'null',
  protocol: 'file:',
  host: '',
  hostname: '',
  port: '',
  pathname: '/index.html',
  search: '',
  hash: '',
}
for (const [key, value] of Object.entries(defaultLocation)) {
  assert.ok(
    preloadSrc.includes(`("${key}", Json::string("${value}"))`),
    `default preload location field ${key}`,
  )
}

const locationFields = {
  href: 'fixture://root/index.html?x=1#frag',
  origin: 'fixture://root',
  protocol: 'fixture:',
  host: 'root',
  hostname: 'root',
  port: '',
  pathname: '/index.html',
  search: '?x=1',
  hash: '#frag',
}
const preloadArgs = ['--fixture-arg']
const preloadPlatform = 'fixture-os'
const setupJs = `const __emoonPreloadArgs = ${JSON.stringify(preloadArgs)};\n` +
  `const __emoonPreloadPlatform = ${JSON.stringify(preloadPlatform)};\n` +
  `const __emoonPreloadLocationJson = ${JSON.stringify(JSON.stringify(locationFields))};\n` +
  factoryJs

const preloadCtx = vm.createContext({})
vm.runInContext(bootstrapJs, preloadCtx, { filename: 'emoon-react19-bootstrap.js' })
vm.runInContext(setupJs, preloadCtx, { filename: 'emoon-preload-setup.js' })

const preloadSource = `
const electron = require('electron');
if (!electron || typeof electron.contextBridge.exposeInMainWorld !== 'function') {
  throw Error('electron preload API unavailable');
}
let nodeModuleBlocked = false;
try { require('node:fs'); } catch { nodeModuleBlocked = true; }
if (!nodeModuleBlocked) throw Error('node:fs leaked into the preload module loader');
if (typeof globalThis.require !== 'undefined' || typeof globalThis.module !== 'undefined' ||
    typeof globalThis.exports !== 'undefined' || typeof globalThis.global !== 'undefined' ||
    typeof globalThis.Buffer !== 'undefined' || typeof globalThis.setImmediate !== 'undefined') {
  throw Error('Node global leaked into preload');
}
if (document.readyState !== 'loading') throw Error('preload document is not loading');
if (!(navigation instanceof EventTarget)) throw Error('navigation is not an EventTarget');
if (process.isMainFrame !== true) throw Error('process.isMainFrame is not true');
if (process.platform !== ${JSON.stringify(preloadPlatform)}) throw Error('process.platform mismatch');
if (process.argv.length !== 2 || process.argv[1] !== '--fixture-arg') throw Error('process.argv mismatch');
const expectedLocation = ${JSON.stringify(locationFields)};
for (const key of Object.keys(expectedLocation)) {
  if (location[key] !== expectedLocation[key]) throw Error('location field mismatch: ' + key);
}
if (document.location !== location) throw Error('document.location does not use the preload location object');
if (document.URL !== location.href || document.documentURI !== location.href || document.baseURI !== location.href) {
  throw Error('document URL fields do not follow location.href');
}
if (window !== globalThis || window.document !== document) throw Error('window is not the preload document global');
document.documentElement.dataset.platform = process.platform;
let navigationURL = '';
navigation.addEventListener('navigate', (event) => {
  navigationURL = event.destination.url;
  event.preventDefault();
}, { once: true });
navigation.dispatchEvent(new Event('navigate', {
  cancelable: true,
  destination: { url: 'fixture://root/next' },
}));
if (navigationURL !== 'fixture://root/next') throw Error('navigation listener did not run');
electron.contextBridge.exposeInMainWorld('preloadProbe', {
  readyState: document.readyState,
  platformAttribute: document.documentElement.getAttribute('data-platform'),
  processKeys: Object.keys(process).sort(),
  contextIsolated: process.contextIsolated,
  sandboxed: process.sandboxed,
  processType: process.type,
  processFrozen: Object.isFrozen(process),
  envKeys: Object.keys(process.env),
  navigationIsEventTarget: navigation instanceof EventTarget,
  navigationURL,
  href: location.href,
  documentURL: document.URL,
});
`

const names = vm.runInContext(
  `Function('require', ${JSON.stringify(preloadSource)})(__emoonPreload.require); __emoonPreload.names()`,
  preloadCtx,
  { filename: 'preload-app.cjs' },
)
assert.deepEqual(Array.from(names), ['preloadProbe'])

const probeJson = vm.runInContext(`JSON.stringify(__emoonPreload.get('preloadProbe'))`, preloadCtx)
const probe = JSON.parse(probeJson)
assert.deepEqual(probe, {
  readyState: 'loading',
  platformAttribute: preloadPlatform,
  processKeys: ['arch', 'argv', 'contextIsolated', 'cwd', 'env', 'isMainFrame', 'platform', 'sandboxed', 'type', 'versions'],
  contextIsolated: true,
  sandboxed: true,
  processType: 'renderer',
  processFrozen: true,
  envKeys: [],
  navigationIsEventTarget: true,
  navigationURL: 'fixture://root/next',
  href: locationFields.href,
  documentURL: locationFields.href,
})

const rendererCtx = vm.createContext({})
assert.equal(vm.runInContext('typeof document', rendererCtx), 'undefined')
assert.equal(vm.runInContext('typeof process', rendererCtx), 'undefined')
assert.equal(vm.runInContext('typeof require', rendererCtx), 'undefined')

console.log('Preload document environment PASS:', JSON.stringify({
  href: probe.href,
  readyState: probe.readyState,
  navigation: probe.navigationIsEventTarget,
  processKeys: probe.processKeys,
}))
