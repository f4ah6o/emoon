import { test } from 'node:test'
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import { selectProducerEvidence } from './select_producer_evidence.mjs'

const HEAD = 'a'.repeat(40)
const MERGE = 'b'.repeat(40)
const PROFILE = 'cute-emoon-dsh'
const PLAN = '9'.repeat(64)

function makeFixture(dir) {
  mkdirSync(join(dir, 'run', 'profile-a'), { recursive: true })
  mkdirSync(join(dir, 'run', 'profile-b'), { recursive: true })
  mkdirSync(join(dir, 'run', 'wrong-rev'), { recursive: true })
  // Other profile from the same producer run (must not be selected by order).
  writeFileSync(join(dir, 'run', 'profile-a', 'integration-evidence-cute-moonbit-libnode.json'), JSON.stringify({
    schemaVersion: 1,
    repository: 'f4ah6o/nodecute',
    sourceSha: MERGE,
    prHeadSha: HEAD,
    profile: 'cute-moonbit-libnode',
    metrics: { buildPlanSha256: PLAN },
  }))
  // Matching evidence: PR run records merge commit as sourceSha, real head as prHeadSha.
  writeFileSync(join(dir, 'run', 'profile-b', 'integration-evidence-cute-emoon-dsh.json'), JSON.stringify({
    schemaVersion: 1,
    repository: 'f4ah6o/nodecute',
    sourceSha: MERGE,
    prHeadSha: HEAD,
    profile: PROFILE,
    metrics: { buildPlanSha256: PLAN },
  }))
  // Same profile but stale revision.
  writeFileSync(join(dir, 'run', 'wrong-rev', 'integration-evidence-cute-emoon-dsh.json'), JSON.stringify({
    schemaVersion: 1,
    repository: 'f4ah6o/nodecute',
    sourceSha: 'd'.repeat(40),
    prHeadSha: 'e'.repeat(40),
    profile: PROFILE,
    metrics: { buildPlanSha256: PLAN },
  }))
}

function manifest(overrides = {}) {
  return {
    expectedRevisions: { 'f4ah6o/nodecute': HEAD },
    expectedProfiles: { 'f4ah6o/nodecute': PROFILE },
    expectedBuildPlanSha256: PLAN,
    ...overrides,
  }
}

test('selectProducerEvidence selects the manifest-matching profile and PR head, not filesystem order', () => {
  const dir = mkdtempSync(join(tmpdir(), 'emoon-select-'))
  try {
    makeFixture(dir)
    const res = selectProducerEvidence({
      manifest: manifest(),
      repo: 'f4ah6o/nodecute',
      root: join(dir, 'run'),
    })
    assert.equal(res.ok, true, res.errors.join('; '))
    assert.ok(res.path.endsWith('integration-evidence-cute-emoon-dsh.json'))
    assert.ok(res.path.includes('profile-b'))
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('selectProducerEvidence rejects stale revision, merge-commit pin, wrong plan, and ambiguity', () => {
  const dir = mkdtempSync(join(tmpdir(), 'emoon-select-neg-'))
  try {
    makeFixture(dir)
    const root = join(dir, 'run')

    // Pinning the temporary merge commit instead of the PR head must fail.
    let res = selectProducerEvidence({
      manifest: manifest({ expectedRevisions: { 'f4ah6o/nodecute': MERGE } }),
      repo: 'f4ah6o/nodecute',
      root,
    })
    assert.equal(res.ok, false)
    assert.ok(res.errors.some(e => e.includes('no evidence')), res.errors.join('; '))

    // Wrong build plan hash must fail even if revision/profile match.
    res = selectProducerEvidence({
      manifest: manifest({ expectedBuildPlanSha256: '8'.repeat(64) }),
      repo: 'f4ah6o/nodecute',
      root,
    })
    assert.equal(res.ok, false)

    // Wrong profile must fail.
    res = selectProducerEvidence({
      manifest: manifest({ expectedProfiles: { 'f4ah6o/nodecute': 'cute-emoon' } }),
      repo: 'f4ah6o/nodecute',
      root,
    })
    assert.equal(res.ok, false)

    // Duplicate matching evidence is ambiguous, not last-write-wins.
    const dupDir = join(dir, 'dup')
    mkdirSync(dupDir, { recursive: true })
    const matching = JSON.stringify({
      schemaVersion: 1,
      repository: 'f4ah6o/nodecute',
      sourceSha: HEAD,
      profile: PROFILE,
      metrics: { buildPlanSha256: PLAN },
    })
    writeFileSync(join(dupDir, 'a.json'), matching)
    writeFileSync(join(dupDir, 'b.json'), matching)
    res = selectProducerEvidence({ manifest: manifest(), repo: 'f4ah6o/nodecute', root: dupDir })
    assert.equal(res.ok, false)
    assert.ok(res.errors.some(e => e.includes('ambiguous')), res.errors.join('; '))
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('selectProducerEvidence --file validates a supplied evidence path and CLI exits 1 on mismatch', () => {
  const dir = mkdtempSync(join(tmpdir(), 'emoon-select-cli-'))
  try {
    makeFixture(dir)
    const manifestPath = join(dir, 'manifest.json')
    writeFileSync(manifestPath, JSON.stringify(manifest()))
    const cli = resolve('scripts/select_producer_evidence.mjs')
    const goodFile = join(dir, 'run', 'profile-b', 'integration-evidence-cute-emoon-dsh.json')
    const badFile = join(dir, 'run', 'wrong-rev', 'integration-evidence-cute-emoon-dsh.json')

    const ok = spawnSync(process.execPath, [
      cli, '--manifest', manifestPath, '--repo', 'f4ah6o/nodecute', '--file', goodFile,
    ], { encoding: 'utf8' })
    assert.equal(ok.status, 0, ok.stderr)
    assert.equal(ok.stdout.trim(), goodFile)

    const bad = spawnSync(process.execPath, [
      cli, '--manifest', manifestPath, '--repo', 'f4ah6o/nodecute', '--file', badFile,
    ], { encoding: 'utf8' })
    assert.equal(bad.status, 1)
    assert.ok(bad.stderr.includes('no evidence'))
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('selectProducerEvidence does not apply the nodecute build-plan pin to node.mbt/gpui evidence', () => {
  const dir = mkdtempSync(join(tmpdir(), 'emoon-select-nonnodecute-'))
  try {
    mkdirSync(join(dir, 'node'), { recursive: true })
    writeFileSync(join(dir, 'node', 'integration-evidence.json'), JSON.stringify({
      schemaVersion: 1,
      repository: 'f4ah6o/node.mbt',
      sourceSha: HEAD,
      profile: 'desktop-host-dsh-compat',
      metrics: { buildPlanSha256: null },
    }))
    const res = selectProducerEvidence({
      manifest: {
        expectedRevisions: { 'f4ah6o/node.mbt': HEAD },
        expectedProfiles: { 'f4ah6o/node.mbt': 'desktop-host-dsh-compat' },
        expectedBuildPlanSha256: PLAN,
      },
      repo: 'f4ah6o/node.mbt',
      root: dir,
    })
    assert.equal(res.ok, true, res.errors.join('; '))
    assert.ok(res.path.endsWith('integration-evidence.json'))
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})
