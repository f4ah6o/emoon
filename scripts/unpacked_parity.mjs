#!/usr/bin/env node
/**
 * Config R (upstream Electron) unpacked D05 diagnostic classifier.
 *
 * Config R is a diagnostic reference only: it can never approve adoption and it
 * is not part of the mandatory delivery gate. At the same time its failures are
 * never converted into PASS/UNDETERMINED-looking success: the report labels the
 * diagnostic status explicitly, records the reasons, and the CLI exits non-zero
 * whenever the diagnostic did not reach PASS so a manually dispatched run stays
 * visibly red while mandatory Config A/B gates remain independent.
 */

import { existsSync, readFileSync, writeFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { pathToFileURL } from 'node:url'

export const CONFIG_R_CLASSIFICATION = 'diagnostic-only'

function readJsonSafe(path) {
  if (!existsSync(path)) return { exists: false, value: null }
  try {
    return { exists: true, value: JSON.parse(readFileSync(path, 'utf8')) }
  } catch {
    return { exists: true, value: null }
  }
}

export function classifyUnpackedParity({
  electronResolve = null,
  electronSummary = null,
  emoonSummary = null,
  unpackedRc = null,
  dshRef = null,
  nodecuteProfile = null,
} = {}) {
  const reasons = []
  const errors = []

  const electronResolveFailed = !(
    electronResolve &&
    typeof electronResolve === 'object' &&
    !electronResolve.failureKind &&
    typeof electronResolve.electronBin === 'string' &&
    electronResolve.electronBin.length > 0
  )
  if (electronResolveFailed) {
    const kind = electronResolve?.failureKind ?? 'missing-electron-resolve'
    const detail = electronResolve?.reason ? `: ${electronResolve.reason}` : ''
    errors.push(`Config R Electron could not be resolved (${kind})${detail}`)
    reasons.push('config-r-electron-resolve-failed')
  }

  const electronOk = electronSummary && typeof electronSummary === 'object' && electronSummary.ok === true
  const electronFailed = electronResolveFailed || !electronOk
  if (!electronSummary) {
    reasons.push('missing-d05-Electron.json')
  } else if (!electronOk) {
    reasons.push('electron-d05-not-ok')
  }

  const emoonOk = emoonSummary && typeof emoonSummary === 'object' && emoonSummary.ok === true
  const emoonChildOk = emoonSummary?.childExitOk === true
  const emoonFailed = !emoonOk || !emoonChildOk
  if (!emoonSummary) {
    reasons.push('missing-d05-emoon.json')
  } else if (!emoonOk || !emoonChildOk) {
    reasons.push('emoon-d05-not-ok')
  }

  const rcNonZero = !Number.isInteger(unpackedRc) || unpackedRc !== 0
  if (rcNonZero) reasons.push('unpacked-rc-nonzero')

  let parityStatus = 'PASS'
  if (electronFailed) {
    parityStatus = 'UNDETERMINED'
    reasons.push('config-r-electron-diagnostic-failed')
  } else if (emoonFailed || rcNonZero) {
    parityStatus = 'FAIL'
    reasons.push('config-a-unpacked-emoon-failed')
  }

  // PASS requires every component to be observed as passing. An Electron failure
  // remains UNDETERMINED (not hidden) and still makes this diagnostic run fail.
  const ok = parityStatus === 'PASS' && !rcNonZero && electronOk && emoonOk && emoonChildOk

  return {
    comparison: 'unpacked-electron-vs-emoon-config-a',
    config: 'R',
    classification: CONFIG_R_CLASSIFICATION,
    adoptionAllowed: false,
    requiredGateResult: 'NOT_APPLICABLE',
    dshRef,
    nodecuteProfile,
    unpackedRc: Number.isInteger(unpackedRc) ? unpackedRc : null,
    electronVersion: electronResolve?.resolvedElectronVersion ?? null,
    electronResolveFailed,
    electronFailed,
    emoonFailed,
    electronEscInput: electronSummary?.escInput ?? null,
    emoonEscInput: emoonSummary?.escInput ?? null,
    emoonChildExitOk: emoonChildOk,
    parityStatus,
    diagnosticStatus: parityStatus,
    ok,
    reasons,
    errors,
  }
}

function runCli(argv) {
  let reportDir = ''
  let outPath = ''
  let dshRef = ''
  let nodecuteProfile = ''
  let unpackedRc = null
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i]
    if (a === '--report-dir') reportDir = argv[++i] ?? ''
    else if (a === '--out') outPath = argv[++i] ?? ''
    else if (a === '--dsh-ref') dshRef = argv[++i] ?? ''
    else if (a === '--nodecute-profile') nodecuteProfile = argv[++i] ?? ''
    else if (a === '--unpacked-rc') {
      const raw = argv[++i] ?? ''
      unpackedRc = /^-?\d+$/.test(raw) ? Number(raw) : null
    } else {
      console.error(`Unknown argument: ${a}`)
      process.exit(2)
    }
  }
  if (!reportDir) {
    console.error('Usage: unpacked_parity.mjs --report-dir <dir> [--out <file>] [--dsh-ref <sha>] [--nodecute-profile <profile>] --unpacked-rc <n>')
    process.exit(2)
  }
  const dir = resolve(reportDir)
  const electronResolve = readJsonSafe(resolve(dir, 'electron-resolve.json')).value
  const electronSummary = readJsonSafe(resolve(dir, 'd05-Electron.json')).value
  const emoonSummary = readJsonSafe(resolve(dir, 'd05-emoon.json')).value
  const res = classifyUnpackedParity({
    electronResolve,
    electronSummary,
    emoonSummary,
    unpackedRc,
    dshRef: dshRef || null,
    nodecuteProfile: nodecuteProfile || null,
  })
  const payload = JSON.stringify(res, null, 2) + '\n'
  const target = outPath ? resolve(outPath) : resolve(dir, 'unpacked-parity.json')
  writeFileSync(target, payload)
  console.log(payload.trim())
  process.exit(res.ok ? 0 : 1)
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  runCli(process.argv.slice(2))
}
