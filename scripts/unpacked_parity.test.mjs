import { test } from 'node:test'
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import { classifyUnpackedParity } from './unpacked_parity.mjs'

const electronResolveOk = {
  resolvedElectronVersion: '40.0.0',
  electronBin: '/opt/electron/electron',
  failureKind: null,
  reason: null,
}

const electronSummaryOk = { ok: true, childExitOk: true, escInput: { method: 'xdotool.key(Escape)' } }
const emoonSummaryOk = {
  ok: true,
  childExitOk: true,
  escInput: { method: 'xdotool.key(Escape)' },
}

test('Config R diagnostic: PASS requires both Electron and emoon to pass and never allows adoption', () => {
  const res = classifyUnpackedParity({
    electronResolve: electronResolveOk,
    electronSummary: electronSummaryOk,
    emoonSummary: emoonSummaryOk,
    unpackedRc: 0,
    dshRef: '5cbf6b8d614020bb10f4c1343b0f26c61a40767f',
    nodecuteProfile: 'cute-emoon',
  })
  assert.equal(res.parityStatus, 'PASS')
  assert.equal(res.ok, true)
  assert.equal(res.classification, 'diagnostic-only')
  assert.equal(res.adoptionAllowed, false)
  assert.equal(res.requiredGateResult, 'NOT_APPLICABLE')
})

test('Config R diagnostic: Electron D05 failure stays UNDETERMINED and red, not hidden as PASS', () => {
  const res = classifyUnpackedParity({
    electronResolve: electronResolveOk,
    electronSummary: { ok: false, failedStage: 'mock disconnected', error: 'Desktop timed out: mock disconnected' },
    emoonSummary: emoonSummaryOk,
    unpackedRc: 1,
  })
  assert.equal(res.parityStatus, 'UNDETERMINED')
  assert.equal(res.diagnosticStatus, 'UNDETERMINED')
  assert.equal(res.ok, false)
  assert.equal(res.electronFailed, true)
  assert.equal(res.emoonFailed, false)
  assert.equal(res.adoptionAllowed, false)
  assert.ok(res.reasons.includes('config-r-electron-diagnostic-failed'))
  assert.ok(res.reasons.includes('electron-d05-not-ok'))
})

test('Config R diagnostic: Electron resolution failure is a visible diagnostic failure', () => {
  const res = classifyUnpackedParity({
    electronResolve: { failureKind: 'missing-package', reason: 'electron not installed', electronBin: null },
    electronSummary: null,
    emoonSummary: emoonSummaryOk,
    unpackedRc: 0,
  })
  assert.equal(res.parityStatus, 'UNDETERMINED')
  assert.equal(res.ok, false)
  assert.equal(res.electronResolveFailed, true)
  assert.ok(res.errors.some(e => e.includes('could not be resolved')))
})

test('Config R diagnostic: emoon failure or non-zero run exits red as FAIL', () => {
  const emoonFailed = classifyUnpackedParity({
    electronResolve: electronResolveOk,
    electronSummary: electronSummaryOk,
    emoonSummary: { ok: false, childExitOk: false, failedStage: 'restart' },
    unpackedRc: 0,
  })
  assert.equal(emoonFailed.parityStatus, 'FAIL')
  assert.equal(emoonFailed.ok, false)
  assert.equal(emoonFailed.emoonFailed, true)

  const rcFailed = classifyUnpackedParity({
    electronResolve: electronResolveOk,
    electronSummary: electronSummaryOk,
    emoonSummary: emoonSummaryOk,
    unpackedRc: 2,
  })
  assert.equal(rcFailed.parityStatus, 'FAIL')
  assert.equal(rcFailed.ok, false)
  assert.ok(rcFailed.reasons.includes('unpacked-rc-nonzero'))
})

test('Config R diagnostic: missing summaries are never treated as success', () => {
  const res = classifyUnpackedParity({
    electronResolve: electronResolveOk,
    electronSummary: null,
    emoonSummary: null,
    unpackedRc: 0,
  })
  assert.equal(res.ok, false)
  assert.notEqual(res.parityStatus, 'PASS')
  assert.ok(res.reasons.includes('missing-d05-Electron.json'))
  assert.ok(res.reasons.includes('missing-d05-emoon.json'))
})

test('Config R diagnostic CLI writes report and exits non-zero on Electron failure', () => {
  const dir = mkdtempSync(join(tmpdir(), 'emoon-config-r-'))
  try {
    writeFileSync(join(dir, 'electron-resolve.json'), JSON.stringify(electronResolveOk))
    writeFileSync(join(dir, 'd05-Electron.json'), JSON.stringify({ ok: false, failedStage: 'mock disconnected' }))
    writeFileSync(join(dir, 'd05-emoon.json'), JSON.stringify(emoonSummaryOk))
    const cli = resolve('scripts/unpacked_parity.mjs')
    const outPath = join(dir, 'unpacked-parity.json')
    const res = spawnSync(process.execPath, [
      cli,
      '--report-dir', dir,
      '--out', outPath,
      '--dsh-ref', '5cbf6b8d614020bb10f4c1343b0f26c61a40767f',
      '--nodecute-profile', 'cute-emoon',
      '--unpacked-rc', '1',
    ], { encoding: 'utf8' })
    assert.equal(res.status, 1)
    const parsed = JSON.parse(res.stdout)
    assert.equal(parsed.classification, 'diagnostic-only')
    assert.equal(parsed.adoptionAllowed, false)
    assert.equal(parsed.parityStatus, 'UNDETERMINED')
    assert.equal(parsed.diagnosticStatus, 'UNDETERMINED')
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})
