#!/usr/bin/env node
/**
 * Layered Binary Size & Reduction Reporter (Spec Section 5 & A09).
 *
 * Records unstripped, stripped, and gzip-9 bytes across layers:
 * 1. Minimal libnode_shim smoke binary
 * 2. Rust gpui_ffi staticlib
 * 3. Integrated emoon release binary
 * Computes reduction rate: 100 * (1 - emoonBytes / officialBytes).
 */

import { execFileSync } from 'node:child_process'
import { copyFileSync, existsSync, readFileSync, rmSync, statSync } from 'node:fs'
import { resolve } from 'node:path'
import { gzipSync } from 'node:zlib'

const REPO_ROOT = resolve(import.meta.dirname, '../..')

function measureFile(filePath, canStrip = false) {
  if (!existsSync(filePath)) return null
  const raw = readFileSync(filePath)
  const unstrippedBytes = statSync(filePath).size
  let strippedBytes = unstrippedBytes
  let gzip9Bytes = gzipSync(raw, { level: 9 }).byteLength
  if (canStrip) {
    const tmp = `/tmp/emoon-size-strip-${process.pid}.bin`
    copyFileSync(filePath, tmp)
    execFileSync('strip', [tmp])
    const sRaw = readFileSync(tmp)
    strippedBytes = sRaw.byteLength
    gzip9Bytes = gzipSync(sRaw, { level: 9 }).byteLength
    rmSync(tmp, { force: true })
  }
  return { filePath, unstrippedBytes, strippedBytes, gzip9Bytes }
}

function reductionPct(emoonBytes, officialBytes) {
  if (!officialBytes || officialBytes <= 0) return null
  return Number((100 * (1 - emoonBytes / officialBytes)).toFixed(2))
}

function main() {
  const officialIdx = process.argv.indexOf('--official-bytes')
  const officialBytes = officialIdx >= 0 ? Number(process.argv[officialIdx + 1]) : null

  const layers = {
    libnodeSmoke: measureFile(resolve(REPO_ROOT, 'native/libnode_shim/build/emoon_node_smoke'), true),
    gpuiStaticlib: measureFile(resolve(REPO_ROOT, 'native/gpui_ffi/target/release/libemoon_gpui_ffi.a'), false),
    emoonBinary: measureFile(resolve(REPO_ROOT, '_build/native/release/build/cmd/emoon/emoon.exe'), true),
  }

  const report = {
    generatedAt: new Date().toISOString(),
    layers,
    officialComparison: officialBytes && layers.emoonBinary
      ? {
          officialBytes,
          emoonStrippedBytes: layers.emoonBinary.strippedBytes,
          emoonGzip9Bytes: layers.emoonBinary.gzip9Bytes,
          strippedReductionPct: reductionPct(layers.emoonBinary.strippedBytes, officialBytes),
          gzip9ReductionPct: reductionPct(layers.emoonBinary.gzip9Bytes, officialBytes),
        }
      : null,
  }

  console.log(JSON.stringify(report, null, 2))
}

main()
