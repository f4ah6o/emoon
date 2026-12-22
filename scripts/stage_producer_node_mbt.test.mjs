import { test } from 'node:test'
import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { mkdirSync, mkdtempSync, rmSync, symlinkSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { stageProducerNodeMbt } from './stage_producer_node_mbt.mjs'

const HEAD = 'b'.repeat(40)
const MERGE = 'c'.repeat(40)
const PROFILE = 'desktop-host-dsh-compat'

function fixture({ binarySha = null } = {}) {
  const dir = mkdtempSync(join(tmpdir(), 'emoon-node-mbt-helper-'))
  const artifactDir = join(dir, 'run')
  mkdirSync(join(artifactDir, 'node-mbt-binary'), { recursive: true })
  mkdirSync(join(artifactDir, 'node-mbt-integration-evidence'), { recursive: true })
  const bytes = Buffer.from('helper-binary-bytes')
  const actual = binarySha ?? createHash('sha256').update(bytes).digest('hex')
  writeFileSync(join(artifactDir, 'node-mbt-binary/node-mbt'), bytes)
  writeFileSync(
    join(artifactDir, 'node-mbt-integration-evidence/integration-evidence.json'),
    JSON.stringify({
      schemaVersion: 1,
      repository: 'f4ah6o/node.mbt',
      sourceSha: MERGE,
      prHeadSha: HEAD,
      profile: PROFILE,
      artifacts: [{ name: 'dist/node-mbt', sha256: actual, bytes: bytes.length }],
      checks: [],
    }),
  )
  return { dir, artifactDir }
}

test('stageProducerNodeMbt selects the evidence-matching helper bytes from a PR run', () => {
  const f = fixture()
  try {
    const res = stageProducerNodeMbt({ artifactDir: f.artifactDir, expectedRevision: HEAD, expectedProfile: PROFILE })
    assert.equal(res.ok, true, res.errors.join('; '))
    assert.ok(res.path.endsWith('node-mbt-binary/node-mbt'))
    assert.equal(res.bytes, Buffer.byteLength('helper-binary-bytes'))
    assert.equal(res.adoptedSha, HEAD)
    assert.equal(res.name, 'dist/node-mbt')
  } finally {
    rmSync(f.dir, { recursive: true, force: true })
  }
})

test('stageProducerNodeMbt rejects a rebuilt helper, wrong revision/profile, and symlinked helper', () => {
  let f = fixture({ binarySha: '0'.repeat(64) })
  try {
    const res = stageProducerNodeMbt({ artifactDir: f.artifactDir, expectedRevision: HEAD, expectedProfile: PROFILE })
    assert.equal(res.ok, false)
    assert.ok(res.errors.some(e => e.includes('no downloaded file matches')), res.errors.join('; '))
  } finally {
    rmSync(f.dir, { recursive: true, force: true })
  }

  f = fixture()
  try {
    const res = stageProducerNodeMbt({ artifactDir: f.artifactDir, expectedRevision: 'd'.repeat(40), expectedProfile: PROFILE })
    assert.equal(res.ok, false)
    assert.ok(res.errors.some(e => e.includes('no evidence')), res.errors.join('; '))
  } finally {
    rmSync(f.dir, { recursive: true, force: true })
  }

  f = fixture()
  try {
    const res = stageProducerNodeMbt({ artifactDir: f.artifactDir, expectedRevision: HEAD, expectedProfile: 'wrong-profile' })
    assert.equal(res.ok, false)
    assert.ok(res.errors.some(e => e.includes('no evidence')), res.errors.join('; '))
  } finally {
    rmSync(f.dir, { recursive: true, force: true })
  }

  f = fixture()
  try {
    const helper = join(f.artifactDir, 'node-mbt-binary/node-mbt')
    rmSync(helper)
    symlinkSync(join(f.dir, 'outside-node-mbt'), helper)
    writeFileSync(join(f.dir, 'outside-node-mbt'), 'helper-binary-bytes')
    const res = stageProducerNodeMbt({ artifactDir: f.artifactDir, expectedRevision: HEAD, expectedProfile: PROFILE })
    assert.equal(res.ok, false)
  } finally {
    rmSync(f.dir, { recursive: true, force: true })
  }
})
