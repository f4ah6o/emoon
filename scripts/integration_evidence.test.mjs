import { test } from 'node:test'
import assert from 'node:assert/strict'
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import {
  buildIntegrationEvidence,
  describeArtifactFile,
  evaluateAdoptionEvidence,
  validateIntegrationEvidence,
} from './integration_evidence.mjs'

const SHA_A = 'a'.repeat(40)
const SHA_B = 'b'.repeat(40)
const SHA_C = 'c'.repeat(40)
const HASH_HELPER = '1'.repeat(64)
const HASH_EMOON = '2'.repeat(64)

function makeDoc(repository, sourceSha, artifacts, checks, overrides = {}) {
  return buildIntegrationEvidence({
    repository,
    sourceSha,
    dirty: false,
    os: 'linux',
    arch: 'x64',
    toolchain: { moon: '0.1.20261207', node: 'v24.24.0' },
    profile: 'config-b',
    dependencies: {},
    artifacts,
    checks,
    metrics: {},
    measured: true,
    ...overrides,
  })
}

test('integration-evidence binds artifact binary content to sha256 and bytes', () => {
  const dir = mkdtempSync(join(tmpdir(), 'emoon-ev-'))
  try {
    const f = join(dir, 'node-mbt')
    writeFileSync(f, 'helper-bytes')
    const art = describeArtifactFile(f)
    assert.equal(art.name, 'node-mbt')
    assert.equal(art.bytes, 12)
    assert.equal(art.sha256.length, 64)

    const doc = makeDoc('f4ah6o/emoon', SHA_A, [art], [
      { id: 'emoon.d05', status: 'PASS', detail: 'ok', evidence: 'dsh-d05.log' },
    ])
    assert.equal(validateIntegrationEvidence(doc, {
      expectedSourceSha: SHA_A,
      expectedArtifacts: { 'node-mbt': art.sha256 },
    }).ok, true)

    // Mismatched binary hash must be rejected
    assert.equal(validateIntegrationEvidence(doc, {
      expectedArtifacts: { 'node-mbt': '0'.repeat(64) },
    }).ok, false)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('integration-evidence requires diffDigest when dirty and rejects sample/stale/mismatched evidence for adoption', () => {
  // Dirty without diffDigest is invalid
  assert.throws(() => makeDoc('f4ah6o/emoon', SHA_A, [], [], { dirty: true }), /diffDigest/)

  // Dirty with diffDigest is valid for local dev, but rejected for adoption
  const dirtyDoc = makeDoc('f4ah6o/emoon', SHA_A, [], [], { dirty: true, diffDigest: 'f'.repeat(64) })
  assert.equal(validateIntegrationEvidence(dirtyDoc).ok, true)
  assert.equal(validateIntegrationEvidence(dirtyDoc, { forbidDirty: true }).ok, false)

  // Complete passing 3-repo adoption bundle passes
  const nodeDoc = makeDoc('f4ah6o/node.mbt', SHA_B, [{ name: 'node-mbt', sha256: HASH_HELPER, bytes: 100 }], [
    { id: 'node.host.roundtrip', status: 'PASS', detail: 'ok', evidence: 'host.json' },
    { id: 'node.host.cleanExit', status: 'PASS', detail: 'exit=0', evidence: 'host.json' },
    { id: 'node.verify', status: 'PASS', detail: 'complete', evidence: 'verification.json' },
  ])
  const gpuiDoc = makeDoc('gpui-mbt/gpui.mbt', SHA_C, [], [
    { id: 'gpui.window.lifecycle', status: 'PASS', detail: 'ok', evidence: 'x11.log' },
    { id: 'gpui.scene.readback', status: 'PASS', detail: 'ok', evidence: 'readback.json' },
    { id: 'gpui.text.ime', status: 'PASS', detail: 'ok', evidence: 'ime.log' },
  ])
  const emoonDoc = makeDoc('f4ah6o/emoon', SHA_A, [
    { name: 'dist/dsh', sha256: HASH_EMOON, bytes: 200 },
    { name: 'node-mbt', sha256: HASH_HELPER, bytes: 100 },
  ], [
    { id: 'emoon.d05', status: 'PASS', detail: 'ok', evidence: 'd05.log' },
    { id: 'emoon.child.exit', status: 'PASS', detail: 'exit=0', evidence: 'd05.log' },
  ])

  const passRes = evaluateAdoptionEvidence({
    os: 'linux',
    arch: 'x64',
    expectedRevisions: { 'f4ah6o/emoon': SHA_A, 'f4ah6o/node.mbt': SHA_B, 'gpui-mbt/gpui.mbt': SHA_C },
    expectedHelperSha256: HASH_HELPER,
    documents: [nodeDoc, gpuiDoc, emoonDoc],
  })
  assert.equal(passRes.ok, true)

  // Reject missing required check
  const missingRes = evaluateAdoptionEvidence({
    os: 'linux',
    arch: 'x64',
    expectedRevisions: { 'f4ah6o/emoon': SHA_A, 'f4ah6o/node.mbt': SHA_B },
    expectedHelperSha256: HASH_HELPER,
    documents: [nodeDoc, emoonDoc],
  })
  assert.equal(missingRes.ok, false)
  assert.ok(missingRes.missingChecks.includes('gpui.window.lifecycle'))

  // Reject stale SHA
  const staleRes = evaluateAdoptionEvidence({
    os: 'linux',
    arch: 'x64',
    expectedRevisions: { 'f4ah6o/emoon': SHA_A, 'f4ah6o/node.mbt': 'd'.repeat(40), 'gpui-mbt/gpui.mbt': SHA_C },
    expectedHelperSha256: HASH_HELPER,
    documents: [nodeDoc, gpuiDoc, emoonDoc],
  })
  assert.equal(staleRes.ok, false)

  // Reject helper binary SHA mismatch between node.mbt and emoon
  const badHelperDoc = makeDoc('f4ah6o/emoon', SHA_A, [
    { name: 'node-mbt', sha256: '9'.repeat(64), bytes: 100 },
  ], emoonDoc.checks)
  const mismatchRes = evaluateAdoptionEvidence({
    os: 'linux',
    arch: 'x64',
    expectedRevisions: { 'f4ah6o/emoon': SHA_A, 'f4ah6o/node.mbt': SHA_B, 'gpui-mbt/gpui.mbt': SHA_C },
    expectedHelperSha256: HASH_HELPER,
    documents: [nodeDoc, gpuiDoc, badHelperDoc],
  })
  assert.equal(mismatchRes.ok, false)

  // Reject sample (measured: false) evidence
  const sampleDoc = makeDoc('f4ah6o/emoon', SHA_A, emoonDoc.artifacts, emoonDoc.checks, { measured: false })
  const sampleRes = evaluateAdoptionEvidence({
    os: 'linux',
    arch: 'x64',
    expectedRevisions: { 'f4ah6o/emoon': SHA_A, 'f4ah6o/node.mbt': SHA_B, 'gpui-mbt/gpui.mbt': SHA_C },
    expectedHelperSha256: HASH_HELPER,
    documents: [nodeDoc, gpuiDoc, sampleDoc],
  })
  assert.equal(sampleRes.ok, false)
})
