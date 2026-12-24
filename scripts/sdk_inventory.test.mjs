import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { mkdtempSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import test from 'node:test'
import {
  assertSdkManifestUnchanged,
  snapshotSdkManifestDigest,
  writeEmoonSdkInventory,
} from './sdk_inventory.mjs'

function makeFakeSdk() {
  const dir = mkdtempSync(join(tmpdir(), 'emoon-sdk-inv-'))
  mkdirSync(join(dir, 'lib'), { recursive: true })
  mkdirSync(join(dir, 'include/node'), { recursive: true })
  const arBytes = Buffer.from('!<arch>\nfake-libnode\n')
  writeFileSync(join(dir, 'lib/libnode.a'), arBytes)
  writeFileSync(
    join(dir, 'include/node/node_version.h'),
    '#define NODE_MAJOR_VERSION 26\n#define NODE_MINOR_VERSION 15\n#define NODE_PATCH_VERSION 0\n',
  )
  const arSha = createHash('sha256').update(arBytes).digest('hex')
  const issuerManifest = {
    schemaVersion: 1,
    profile: 'cute-emoon-dsh',
    build_mode: 'libnode-static',
    archives: [
      {
        logical_name: 'libnode.a',
        relative_path: 'lib/libnode.a',
        sha256: arSha,
        bytes: arBytes.length,
      },
    ],
  }
  const manifestPath = join(dir, 'sdk-manifest.json')
  writeFileSync(manifestPath, JSON.stringify(issuerManifest, null, 2) + '\n')
  return { dir, manifestPath, arSha }
}

test('writeEmoonSdkInventory leaves issuer sdk-manifest.json byte-identical', () => {
  const { dir, manifestPath } = makeFakeSdk()
  try {
    const rawBefore = readFileSync(manifestPath, 'utf8')
    const snap = snapshotSdkManifestDigest(dir)
    const { inventory, dest } = writeEmoonSdkInventory(dir)
    const rawAfter = readFileSync(manifestPath, 'utf8')
    assert.equal(rawAfter, rawBefore)
    assertSdkManifestUnchanged(dir, snap)
    assert.equal(dest, join(dir, 'emoon-sdk-inventory.json'))
    assert.equal(inventory.kind, 'emoon-sdk-inventory')
    assert.equal(inventory.sourceSdkManifestSha256, snap.sha256)
    assert.equal(inventory.archiveCount, 1)
    assert.equal(inventory.nodeVersion, '26.15.0')
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('assertSdkManifestUnchanged rejects mutated sdk-manifest.json', () => {
  const { dir, manifestPath } = makeFakeSdk()
  try {
    const snap = snapshotSdkManifestDigest(dir)
    writeFileSync(manifestPath, readFileSync(manifestPath, 'utf8') + ' ')
    assert.throws(() => assertSdkManifestUnchanged(dir, snap), /mutated during link/)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('writeEmoonSdkInventory rejects corrupted archive against issuer manifest', () => {
  const { dir } = makeFakeSdk()
  try {
    writeFileSync(join(dir, 'lib/libnode.a'), Buffer.from('!<arch>\ncorrupted!!\n'))
    assert.throws(() => writeEmoonSdkInventory(dir), /archive mismatch/)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('writeEmoonSdkInventory reads node_version.h from flat or nested include layout', () => {
  const { dir } = makeFakeSdk()
  try {
    // Producer nodecute SDKs stage headers directly under include/.
    rmSync(join(dir, 'include/node'), { recursive: true, force: true })
    writeFileSync(
      join(dir, 'include/node_version.h'),
      '#define NODE_MAJOR_VERSION 26\n#define NODE_MINOR_VERSION 15\n#define NODE_PATCH_VERSION 0\n',
    )
    const { inventory } = writeEmoonSdkInventory(dir)
    assert.equal(inventory.nodeVersion, '26.15.0')
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('writeEmoonSdkInventory rejects schemaVersion=1 manifest archive without relative_path', () => {
  const { dir, manifestPath, arSha } = makeFakeSdk()
  try {
    const legacy = {
      schemaVersion: 1,
      profile: 'cute-emoon-dsh',
      archives: [{ name: 'lib/libnode.a', sha256: arSha, bytes: Buffer.byteLength('!<arch>\nfake-libnode\n') }],
    }
    writeFileSync(manifestPath, JSON.stringify(legacy, null, 2) + '\n')
    assert.throws(() => writeEmoonSdkInventory(dir), /missing relative_path/)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})
