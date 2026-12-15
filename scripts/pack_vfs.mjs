#!/usr/bin/env node
/**
 * Generic Electron App VFS Packer (app-agnostic).
 *
 * Walks any unmodified Electron app directory, computes SHA-256 for every file,
 * deduplicates identical byte blobs by SHA-256 content hash, and outputs:
 * - `<out>.manifest.json`: relativePath, byteLength, sha256 (for A01 integrity checks)
 * - `<out>.index.json`: deduplicated blob table + compression statistics
 */

import { createHash } from 'node:crypto'
import { mkdirSync, readdirSync, readFileSync, writeFileSync } from 'node:fs'
import { dirname, join, relative, resolve } from 'node:path'
import { gzipSync } from 'node:zlib'

function walk(dir, base = dir, out = []) {
  for (const e of readdirSync(dir, { withFileTypes: true })) {
    const full = join(dir, e.name)
    if (e.isDirectory()) walk(full, base, out)
    else if (e.isFile()) {
      const buf = readFileSync(full)
      const sha256 = createHash('sha256').update(buf).digest('hex')
      out.push({
        relativePath: relative(base, full).replaceAll('\\', '/'),
        byteLength: buf.byteLength,
        sha256,
        buf,
      })
    }
  }
  out.sort((a, b) => a.relativePath.localeCompare(b.relativePath))
  return out
}

function main() {
  const inputDir = process.argv[2]
  const outPrefix = process.argv[3]
  if (!inputDir || !outPrefix) {
    console.error('Usage: node scripts/pack_vfs.mjs <app-dir> <out-prefix>')
    process.exit(1)
  }

  const absIn = resolve(inputDir)
  const files = walk(absIn)
  const uniqueBlobs = new Map()
  let rawTotal = 0
  let dedupRawTotal = 0
  let dedupGzipTotal = 0

  for (const f of files) {
    rawTotal += f.byteLength
    if (!uniqueBlobs.has(f.sha256)) {
      const gz = gzipSync(f.buf, { level: 9 })
      uniqueBlobs.set(f.sha256, { byteLength: f.byteLength, gzipBytes: gz.byteLength })
      dedupRawTotal += f.byteLength
      dedupGzipTotal += gz.byteLength
    }
  }

  mkdirSync(dirname(resolve(outPrefix)), { recursive: true })
  const manifest = {
    generatedAt: new Date().toISOString(),
    sourceDir: absIn,
    fileCount: files.length,
    uniqueBlobCount: uniqueBlobs.size,
    rawTotalBytes: rawTotal,
    dedupRawBytes: dedupRawTotal,
    dedupGzip9Bytes: dedupGzipTotal,
    files: files.map(({ relativePath, byteLength, sha256 }) => ({
      relativePath,
      byteLength,
      sha256,
    })),
  }

  const manifestPath = `${resolve(outPrefix)}.manifest.json`
  writeFileSync(manifestPath, JSON.stringify(manifest, null, 2) + '\n')
  console.log(
    `Packed VFS manifest: ${manifestPath} (${files.length} files -> ${uniqueBlobs.size} unique blobs, raw=${rawTotal}B, dedup=${dedupRawTotal}B, gzip9=${dedupGzipTotal}B)`,
  )
}

main()
