import { test } from 'node:test'
import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { mkdirSync, mkdtempSync, rmSync, symlinkSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { stageProducerNodeMbt, verifyStagedBinary } from './stage_producer_node_mbt.mjs'

const HEAD = 'b'.repeat(40)
const MERGE = 'c'.repeat(40)
const PROFILE = 'desktop-host-dsh-compat'
const RUN_ID = '51599640882'
const ARTIFACT_NAME = 'node-mbt-binary'

function fixture({
  content = 'helper-binary-bytes',
  evidenceSha = null,
  evidenceBytes = null,
  artifactSubdir = ARTIFACT_NAME,
  runId = Number(RUN_ID),
} = {}) {
  const dir = mkdtempSync(join(tmpdir(), 'emoon-node-mbt-helper-'))
  const artifactDir = join(dir, 'run')
  mkdirSync(join(artifactDir, artifactSubdir), { recursive: true })
  mkdirSync(join(artifactDir, 'node-mbt-integration-evidence'), { recursive: true })
  const bytes = Buffer.from(content)
  const diskSha = createHash('sha256').update(bytes).digest('hex')
  const evSha = evidenceSha ?? diskSha
  const evBytes = evidenceBytes ?? bytes.length
  const helperPath = join(artifactDir, artifactSubdir, 'node-mbt')
  writeFileSync(helperPath, bytes)
  writeFileSync(
    join(artifactDir, 'node-mbt-integration-evidence/integration-evidence.json'),
    JSON.stringify({
      schemaVersion: 1,
      repository: 'f4ah6o/node.mbt',
      sourceSha: MERGE,
      prHeadSha: HEAD,
      profile: PROFILE,
      metrics: { runId },
      artifacts: [{ name: 'dist/node-mbt', sha256: evSha, bytes: evBytes }],
      checks: [],
    }),
  )
  return { dir, artifactDir, helperPath, diskSha, diskBytes: bytes.length }
}

test('stageProducerNodeMbt locked mode passes 3-way match (lock + evidence + disk) and override mode tags non-adoption', () => {
  const f = fixture()
  try {
    const res = stageProducerNodeMbt({
      artifactDir: f.artifactDir,
      expectedRevision: HEAD,
      expectedProfile: PROFILE,
      expectedBinarySha256: f.diskSha,
      expectedBinaryBytes: f.diskBytes,
      expectedRunId: RUN_ID,
      expectedArtifactName: ARTIFACT_NAME,
      mode: 'locked',
    })
    assert.equal(res.ok, true, res.errors.join('; '))
    assert.equal(res.mode, 'locked')
    assert.equal(res.adoptionEligible, true)
    assert.ok(res.path.endsWith(`${ARTIFACT_NAME}/node-mbt`))
    assert.equal(res.bytes, f.diskBytes)
    assert.equal(res.sha256, f.diskSha)
    assert.equal(res.adoptedSha, HEAD)
    assert.equal(res.evidenceRunId, RUN_ID)

    const ov = stageProducerNodeMbt({
      artifactDir: f.artifactDir,
      expectedRevision: HEAD,
      expectedProfile: PROFILE,
      mode: 'override',
    })
    assert.equal(ov.ok, true, ov.errors.join('; '))
    assert.equal(ov.mode, 'override')
    assert.equal(ov.adoptionEligible, false)
  } finally {
    rmSync(f.dir, { recursive: true, force: true })
  }
})

test('stageProducerNodeMbt negative 1-3: wrong binary SHA-256, wrong byte length, and same-length different binary', () => {
  // 1. Wrong binary SHA-256 vs lock
  let f = fixture()
  try {
    const res = stageProducerNodeMbt({
      artifactDir: f.artifactDir,
      expectedRevision: HEAD,
      expectedProfile: PROFILE,
      expectedBinarySha256: '0'.repeat(64),
      expectedBinaryBytes: f.diskBytes,
    })
    assert.equal(res.ok, false)
    assert.ok(res.errors.some(e => e.includes('SHA-256 mismatch')), res.errors.join('; '))
  } finally {
    rmSync(f.dir, { recursive: true, force: true })
  }

  // 2. Wrong byte length (disk vs lock/evidence)
  f = fixture({ content: 'short' })
  try {
    const res = stageProducerNodeMbt({
      artifactDir: f.artifactDir,
      expectedRevision: HEAD,
      expectedProfile: PROFILE,
      expectedBinarySha256: f.diskSha,
      expectedBinaryBytes: f.diskBytes + 10,
    })
    assert.equal(res.ok, false)
    assert.ok(res.errors.some(e => e.includes('byte length mismatch')), res.errors.join('; '))
  } finally {
    rmSync(f.dir, { recursive: true, force: true })
  }

  // 3. Same byte length, different binary content on disk
  const altBuf = Buffer.from('helper-binary-bytex') // identical length (19 B), last byte flipped
  const altSha = createHash('sha256').update(altBuf).digest('hex')
  f = fixture({ content: 'helper-binary-bytes', evidenceSha: altSha, evidenceBytes: altBuf.length })
  try {
    const res = stageProducerNodeMbt({
      artifactDir: f.artifactDir,
      expectedRevision: HEAD,
      expectedProfile: PROFILE,
      expectedBinarySha256: altSha,
      expectedBinaryBytes: altBuf.length,
    })
    assert.equal(res.ok, false)
    assert.ok(res.errors.some(e => e.includes('same byte length')), res.errors.join('; '))
  } finally {
    rmSync(f.dir, { recursive: true, force: true })
  }
})

test('stageProducerNodeMbt negative 4-7: wrong revision, wrong runId, wrong profile, wrong artifact name', () => {
  const f = fixture()
  try {
    // 4. Wrong producer revision
    let res = stageProducerNodeMbt({
      artifactDir: f.artifactDir,
      expectedRevision: 'd'.repeat(40),
      expectedProfile: PROFILE,
      expectedBinarySha256: f.diskSha,
      expectedBinaryBytes: f.diskBytes,
    })
    assert.equal(res.ok, false)
    assert.ok(res.errors.some(e => e.includes('no evidence')), res.errors.join('; '))

    // 5. Wrong producer runId
    res = stageProducerNodeMbt({
      artifactDir: f.artifactDir,
      expectedRevision: HEAD,
      expectedProfile: PROFILE,
      expectedBinarySha256: f.diskSha,
      expectedBinaryBytes: f.diskBytes,
      expectedRunId: '99999999999',
    })
    assert.equal(res.ok, false)
    assert.ok(res.errors.some(e => e.includes('runId mismatch')), res.errors.join('; '))

    // 6. Wrong profile
    res = stageProducerNodeMbt({
      artifactDir: f.artifactDir,
      expectedRevision: HEAD,
      expectedProfile: 'wrong-profile',
      expectedBinarySha256: f.diskSha,
      expectedBinaryBytes: f.diskBytes,
    })
    assert.equal(res.ok, false)
    assert.ok(res.errors.some(e => e.includes('no evidence')), res.errors.join('; '))
  } finally {
    rmSync(f.dir, { recursive: true, force: true })
  }

  // 7. Wrong artifact name (binary under node-mbt-normal-candidate instead of node-mbt-binary)
  const fWrongArt = fixture({ artifactSubdir: 'node-mbt-normal-candidate' })
  try {
    const res = stageProducerNodeMbt({
      artifactDir: fWrongArt.artifactDir,
      expectedRevision: HEAD,
      expectedProfile: PROFILE,
      expectedBinarySha256: fWrongArt.diskSha,
      expectedBinaryBytes: fWrongArt.diskBytes,
      expectedArtifactName: ARTIFACT_NAME,
    })
    assert.equal(res.ok, false)
    assert.ok(res.errors.some(e => e.includes('outside expected artifact')), res.errors.join('; '))
  } finally {
    rmSync(fWrongArt.dir, { recursive: true, force: true })
  }
})

test('stageProducerNodeMbt negative 8-11: missing hash/bytes in locked mode, malformed SHA-256, invalid numeric metadata', () => {
  const f = fixture()
  try {
    // 8. Missing expected hash in locked mode
    let res = stageProducerNodeMbt({
      artifactDir: f.artifactDir,
      expectedRevision: HEAD,
      expectedProfile: PROFILE,
      expectedBinaryBytes: f.diskBytes,
      mode: 'locked',
    })
    assert.equal(res.ok, false)
    assert.ok(res.errors.some(e => e.includes('--expected-binary-sha256 is required')))

    // 9. Missing expected bytes in locked mode
    res = stageProducerNodeMbt({
      artifactDir: f.artifactDir,
      expectedRevision: HEAD,
      expectedProfile: PROFILE,
      expectedBinarySha256: f.diskSha,
      mode: 'locked',
    })
    assert.equal(res.ok, false)
    assert.ok(res.errors.some(e => e.includes('--expected-binary-bytes is required')))

    // 10. Malformed SHA-256 (uppercase, short, non-hex)
    for (const badSha of ['A'.repeat(64), 'a'.repeat(63), 'g'.repeat(64)]) {
      res = stageProducerNodeMbt({
        artifactDir: f.artifactDir,
        expectedRevision: HEAD,
        expectedProfile: PROFILE,
        expectedBinarySha256: badSha,
        expectedBinaryBytes: f.diskBytes,
      })
      assert.equal(res.ok, false)
      assert.ok(res.errors.some(e => e.includes('64-char lowercase hex')))
    }

    // 11. Invalid numeric metadata
    for (const badBytes of [0, -1, 12.5, '19461088px', NaN]) {
      res = stageProducerNodeMbt({
        artifactDir: f.artifactDir,
        expectedRevision: HEAD,
        expectedProfile: PROFILE,
        expectedBinarySha256: f.diskSha,
        expectedBinaryBytes: badBytes,
      })
      assert.equal(res.ok, false)
      assert.ok(res.errors.some(e => e.includes('positive integer')))
    }
  } finally {
    rmSync(f.dir, { recursive: true, force: true })
  }
})

test('stageProducerNodeMbt negative 12-14 & symlink: modified after staging, stale cached helper, producer evidence mismatch', () => {
  // 12. Modified binary after staging
  const f = fixture()
  try {
    const staged = stageProducerNodeMbt({
      artifactDir: f.artifactDir,
      expectedRevision: HEAD,
      expectedProfile: PROFILE,
      expectedBinarySha256: f.diskSha,
      expectedBinaryBytes: f.diskBytes,
    })
    assert.equal(staged.ok, true)
    writeFileSync(staged.path, 'tampered-after-stage')
    const check = verifyStagedBinary({ path: staged.path, expectedSha256: staged.sha256, expectedBytes: staged.bytes })
    assert.equal(check.ok, false)
    assert.ok(check.errors.some(e => e.includes('SHA-256 mismatch')))
  } finally {
    rmSync(f.dir, { recursive: true, force: true })
  }

  // 13. Stale cached helper from an older run
  const fStale = fixture({ content: 'old-cached-helper-bytes' })
  try {
    const newBytes = Buffer.from('new-helper-bytes-2026!!')
    const newSha = createHash('sha256').update(newBytes).digest('hex')
    const check = verifyStagedBinary({ path: fStale.helperPath, expectedSha256: newSha, expectedBytes: newBytes.length })
    assert.equal(check.ok, false)
    assert.ok(check.errors.some(e => e.includes('SHA-256 mismatch')))
  } finally {
    rmSync(fStale.dir, { recursive: true, force: true })
  }

  // 14. Producer evidence mismatch (disk matches lock, but evidence disagrees)
  const fEvMismatch = fixture({ evidenceSha: 'f'.repeat(64) })
  try {
    const res = stageProducerNodeMbt({
      artifactDir: fEvMismatch.artifactDir,
      expectedRevision: HEAD,
      expectedProfile: PROFILE,
      expectedBinarySha256: fEvMismatch.diskSha,
      expectedBinaryBytes: fEvMismatch.diskBytes,
    })
    assert.equal(res.ok, false)
    assert.ok(res.errors.some(e => e.includes('producer evidence binary SHA-256 mismatch')))
  } finally {
    rmSync(fEvMismatch.dir, { recursive: true, force: true })
  }

  // Symlinked helper must still be rejected
  const fSym = fixture()
  try {
    rmSync(fSym.helperPath)
    const outside = join(fSym.dir, 'outside-node-mbt')
    writeFileSync(outside, 'helper-binary-bytes')
    symlinkSync(outside, fSym.helperPath)
    const res = stageProducerNodeMbt({
      artifactDir: fSym.artifactDir,
      expectedRevision: HEAD,
      expectedProfile: PROFILE,
      expectedBinarySha256: fSym.diskSha,
      expectedBinaryBytes: fSym.diskBytes,
    })
    assert.equal(res.ok, false)
  } finally {
    rmSync(fSym.dir, { recursive: true, force: true })
  }
})
