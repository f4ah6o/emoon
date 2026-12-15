#!/usr/bin/env node
/**
 * Audits emoon's generic virtual `electron` + Preload sandbox coverage against
 * any target Electron app's pinned baseline JSON (default: docs/dsh-desktop-baseline.json).
 *
 * Keeps emoon core 100% app-agnostic while giving live, exact API readiness metrics
 * for the DeepSeek Harness Desktop PoC target.
 */

import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'

const REPO_ROOT = resolve(import.meta.dirname, '../..')
const baselinePath = resolve(process.argv[2] ?? resolve(REPO_ROOT, 'docs/dsh-desktop-baseline.json'))
const baseline = JSON.parse(readFileSync(baselinePath, 'utf8'))

const electronModMbt = readFileSync(resolve(REPO_ROOT, 'electron_v2/electron_module_js.mbt'), 'utf8')
const factoryJs = electronModMbt
  .split('\n')
  .filter((l) => l.trimStart().startsWith('#|'))
  .map((l) => l.replace(/^\s*#\|/, ''))
  .join('\n')

const factoryMod = await import(`data:text/javascript;base64,${Buffer.from(factoryJs).toString('base64')}`)
const electronImpl = factoryMod.createElectronModule({ appName: 'audit', appVersion: '0.0.0' })

// TypeScript type-only imports from 'electron' (erased at runtime, no JS symbol needed)
const TYPE_ONLY_IMPORTS = new Set([
  'BrowserWindowConstructorOptions',
  'ClientRequest',
  'IncomingMessage',
  'Input',
  'IpcMainEvent',
  'IpcMainInvokeEvent',
  'MenuItemConstructorOptions',
  'MessageBoxOptions',
  'MessageBoxReturnValue',
  'NativeImage',
  'Session',
  'WebContents',
  'WebFrameMain',
])

// Preload-only Electron APIs implemented in electron_v2/preload_sandbox_js.mbt
const PRELOAD_APIS = new Set(['contextBridge', 'ipcRenderer'])

// Explicitly stubbed (fail-fast EMOON_UNIMPLEMENTED_API) modules
const FAIL_FAST_STUBS = new Set(['sharedTexture'])

const apis = baseline.imports?.electronApis ?? []
const implemented = []
const typeOnly = []
const failFast = []
const missing = []

for (const api of apis) {
  if (TYPE_ONLY_IMPORTS.has(api)) {
    typeOnly.push(api)
  } else if (FAIL_FAST_STUBS.has(api)) {
    failFast.push(api)
  } else if (PRELOAD_APIS.has(api) || api in electronImpl) {
    implemented.push(api)
  } else {
    missing.push(api)
  }
}

const runtimeTotal = implemented.length + failFast.length + missing.length
const coveragePct = runtimeTotal > 0 ? Number(((implemented.length / runtimeTotal) * 100).toFixed(1)) : 100

const report = {
  target: `${baseline.pinned?.packageName}@${baseline.pinned?.packageVersion}`,
  totalScannedImports: apis.length,
  typeOnlyImports: typeOnly.length,
  runtimeApisTotal: runtimeTotal,
  implementedCount: implemented.length,
  failFastStubCount: failFast.length,
  missingCount: missing.length,
  runtimeCoveragePct: coveragePct,
  implemented,
  failFast,
  missing,
}

console.log('Electron API Coverage Audit:', JSON.stringify(report, null, 2))
if (missing.length > 0) {
  console.error(`Missing runtime Electron APIs: ${missing.join(', ')}`)
  process.exit(1)
}
