#!/usr/bin/env node
/**
 * Immutable sdk-manifest.json digest guard and emoon-specific archive inventory writer.
 * Ensures emoon's link_with_libnode.mbtx never overwrites an issuer-generated
 * sdk-manifest.json (e.g. from f4ah6o/nodecute).
 */

import { createHash } from 'node:crypto'
import { existsSync, readdirSync, readFileSync, writeFileSync } from 'node:fs'
import { join, resolve } from 'node:path'

function sha256File(filePath) {
  const buf = readFileSync(filePath)
  return {
    sha256: createHash('sha256').update(buf).digest('hex'),
    bytes: buf.length,
  }
}

export function snapshotSdkManifestDigest(libnodeDir) {
  const manifestPath = join(resolve(libnodeDir), 'sdk-manifest.json')
  if (!existsSync(manifestPath)) {
    return { present: false, path: manifestPath, sha256: null, bytes: 0 }
  }
  const { sha256, bytes } = sha256File(manifestPath)
  return { present: true, path: manifestPath, sha256, bytes }
}

export function assertSdkManifestUnchanged(libnodeDir, before) {
  const after = snapshotSdkManifestDigest(libnodeDir)
  if (before.present !== after.present) {
    throw new Error(
      `sdk-manifest.json presence changed during link (before=${before.present}, after=${after.present}): ${after.path}`,
    )
  }
  if (before.present && (before.sha256 !== after.sha256 || before.bytes !== after.bytes)) {
    throw new Error(
      `sdk-manifest.json was mutated during link: before=${before.sha256}/${before.bytes}B, after=${after.sha256}/${after.bytes}B`,
    )
  }
  return after
}

export function writeEmoonSdkInventory(libnodeDir, outPath = '') {
  const dir = resolve(libnodeDir)
  const libDir = join(dir, 'lib')
  const files = readdirSync(libDir).filter((f) => f.endsWith('.a')).sort()
  const archives = files.map((f) => {
    const p = join(libDir, f)
    const { sha256, bytes } = sha256File(p)
    return { name: `lib/${f}`, sha256, bytes }
  })
  // nodecute standalone SDKs stage headers under include/, emoon's own legacy
  // staging used include/node/. Read whichever real header is present.
  const hdrPath = [
    join(dir, 'include/node/node_version.h'),
    join(dir, 'include/node_version.h'),
  ].find((p) => existsSync(p))
  const hdr = hdrPath ? readFileSync(hdrPath, 'utf8') : ''
  const maj = /NODE_MAJOR_VERSION\s+(\d+)/.exec(hdr)?.[1] || null
  const min = /NODE_MINOR_VERSION\s+(\d+)/.exec(hdr)?.[1] || null
  const pat = /NODE_PATCH_VERSION\s+(\d+)/.exec(hdr)?.[1] || null

  const manifestSnap = snapshotSdkManifestDigest(dir)
  if (manifestSnap.present) {
    const issuer = JSON.parse(readFileSync(manifestSnap.path, 'utf8'))
    if (Array.isArray(issuer.archives)) {
      const diskByName = new Map(archives.map((a) => [a.name, a]))
      for (const entry of issuer.archives) {
        // Formal nodecute manifests use relative_path. Legacy entry.name-only
        // manifests are rejected for schemaVersion=1 so a stale emoon-style
        // manifest cannot masquerade as the issuer's SDK.
        const rel =
          issuer.schemaVersion === 1
            ? entry.relative_path
            : entry.relative_path || entry.name
        if (typeof rel !== 'string' || !rel) {
          throw new Error(
            `issuer sdk-manifest.json archive entry missing relative_path: ${JSON.stringify(entry)}`,
          )
        }
        const disk = diskByName.get(rel)
        if (!disk) {
          throw new Error(`issuer sdk-manifest.json archive missing on disk: ${rel}`)
        }
        if (disk.sha256 !== entry.sha256 || disk.bytes !== entry.bytes) {
          throw new Error(
            `issuer sdk-manifest.json archive mismatch for ${rel}: disk=${disk.sha256}/${disk.bytes}B manifest=${entry.sha256}/${entry.bytes}B`,
          )
        }
      }
    }
  }

  const inventory = {
    schemaVersion: 1,
    kind: 'emoon-sdk-inventory',
    nodeVersion: maj && min && pat ? `${maj}.${min}.${pat}` : null,
    os: process.platform,
    arch: process.arch,
    sourceSdkManifestPresent: manifestSnap.present,
    sourceSdkManifestSha256: manifestSnap.sha256,
    archiveCount: archives.length,
    totalBytes: archives.reduce((s, a) => s + a.bytes, 0),
    archives,
  }
  const dest = outPath ? resolve(outPath) : join(dir, 'emoon-sdk-inventory.json')
  writeFileSync(dest, JSON.stringify(inventory, null, 2) + '\n', 'utf8')
  return { inventory, dest, manifestSnap }
}

function main() {
  const args = process.argv.slice(2)
  const cmd = args[0]
  const libnodeDir = args[1]
  if (!cmd || !libnodeDir) {
    throw new Error(
      'Usage: sdk_inventory.mjs <snapshot|inventory|verify-unchanged> <libnode-dir> [arg]',
    )
  }
  if (cmd === 'snapshot') {
    const snap = snapshotSdkManifestDigest(libnodeDir)
    console.log(JSON.stringify(snap))
  } else if (cmd === 'inventory') {
    const outPath = args[2] || ''
    const { inventory, dest, manifestSnap } = writeEmoonSdkInventory(libnodeDir, outPath)
    console.log(
      `emoon-sdk-inventory.json: ${inventory.archiveCount} archives, ${inventory.totalBytes} bytes, node=${inventory.nodeVersion}, sdkManifestSha256=${manifestSnap.sha256 ?? 'none'} -> ${dest}`,
    )
  } else if (cmd === 'verify-unchanged') {
    const expectedJson = args[2]
    if (!expectedJson) throw new Error('verify-unchanged requires snapshot JSON argument')
    const before = JSON.parse(expectedJson)
    const after = assertSdkManifestUnchanged(libnodeDir, before)
    console.log(
      `sdk-manifest.json immutable check PASS (present=${after.present}, sha256=${after.sha256 ?? 'none'})`,
    )
  } else {
    throw new Error(`Unknown subcommand: ${cmd}`)
  }
}

if (import.meta.url === `file://${process.argv[1]}`) {
  try {
    main()
  } catch (err) {
    console.error(`ERROR: ${err.message}`)
    process.exit(1)
  }
}
