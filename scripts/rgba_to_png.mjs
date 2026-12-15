#!/usr/bin/env node
/**
 * Zero-dependency RGBA8 -> PNG encoder and pixel MAE diff utility for
 * headless emoon vs Chromium / mizchi/vlmkit visual comparison (Spec A07).
 */

import { readFileSync, writeFileSync } from 'node:fs'
import { deflateSync } from 'node:zlib'

const CRC_TABLE = new Uint32Array(256)
for (let n = 0; n < 256; n++) {
  let c = n
  for (let k = 0; k < 8; k++) {
    c = (c & 1) ? (0xedb88320 ^ (c >>> 1)) : (c >>> 1)
  }
  CRC_TABLE[n] = c >>> 0
}

function crc32(buf) {
  let c = 0xffffffff
  for (let i = 0; i < buf.length; i++) {
    c = CRC_TABLE[(c ^ buf[i]) & 0xff] ^ (c >>> 8)
  }
  return (c ^ 0xffffffff) >>> 0
}

function pngChunk(type, data) {
  const typeBuf = Buffer.from(type, 'ascii')
  const lenBuf = Buffer.alloc(4)
  lenBuf.writeUInt32BE(data.length, 0)
  const crcInput = Buffer.concat([typeBuf, data])
  const crcBuf = Buffer.alloc(4)
  crcBuf.writeUInt32BE(crc32(crcInput), 0)
  return Buffer.concat([lenBuf, typeBuf, data, crcBuf])
}

export function encodeRgbaToPng(rgba, width, height) {
  const expected = width * height * 4
  if (rgba.length !== expected) {
    throw new Error(`RGBA buffer size mismatch: expected ${expected}, got ${rgba.length}`)
  }
  const sig = Buffer.from([137, 80, 78, 71, 13, 10, 26, 10])
  const ihdr = Buffer.alloc(13)
  ihdr.writeUInt32BE(width, 0)
  ihdr.writeUInt32BE(height, 4)
  ihdr[8] = 8 // bit depth
  ihdr[9] = 6 // RGBA
  ihdr[10] = 0
  ihdr[11] = 0
  ihdr[12] = 0

  const stride = width * 4
  const raw = Buffer.alloc((stride + 1) * height)
  for (let y = 0; y < height; y++) {
    raw[y * (stride + 1)] = 0 // filter type None
    Buffer.from(rgba.buffer, rgba.byteOffset + y * stride, stride).copy(
      raw,
      y * (stride + 1) + 1,
    )
  }
  const idat = deflateSync(raw, { level: 9 })
  return Buffer.concat([
    sig,
    pngChunk('IHDR', ihdr),
    pngChunk('IDAT', idat),
    pngChunk('IEND', Buffer.alloc(0)),
  ])
}

export function computeRgbaMae(a, b) {
  if (a.length !== b.length) throw new Error('RGBA buffer lengths differ')
  let sum = 0
  let diffPixels = 0
  const pixels = a.length / 4
  for (let i = 0; i < a.length; i += 4) {
    const dr = Math.abs(a[i] - b[i])
    const dg = Math.abs(a[i + 1] - b[i + 1])
    const db = Math.abs(a[i + 2] - b[i + 2])
    const da = Math.abs(a[i + 3] - b[i + 3])
    sum += (dr + dg + db + da) / 4
    if (dr + dg + db + da > 0) diffPixels++
  }
  return {
    mae: Number((sum / pixels).toFixed(4)),
    diffPixels,
    totalPixels: pixels,
    diffRatio: Number((diffPixels / pixels).toFixed(6)),
  }
}

// Self-test when invoked directly with --self-test
if (process.argv.includes('--self-test')) {
  const w = 16
  const h = 16
  const buf = new Uint8Array(w * h * 4)
  for (let i = 0; i < buf.length; i += 4) {
    buf[i] = 0x0d
    buf[i + 1] = 0x11
    buf[i + 2] = 0x17
    buf[i + 3] = 0xff
  }
  const png = encodeRgbaToPng(buf, w, h)
  if (png[0] !== 137 || png.subarray(1, 4).toString('ascii') !== 'PNG') {
    throw new Error('Invalid PNG signature')
  }
  const mae = computeRgbaMae(buf, buf)
  if (mae.mae !== 0 || mae.diffPixels !== 0) throw new Error('Expected 0 MAE on identical buffers')
  if (process.argv.includes('--out')) {
    const outPath = process.argv[process.argv.indexOf('--out') + 1]
    writeFileSync(outPath, png)
  }
  console.log('RGBA->PNG & MAE self-test PASS:', JSON.stringify({ pngBytes: png.length, mae }))
} else if (process.argv.includes('--in')) {
  const inPath = process.argv[process.argv.indexOf('--in') + 1]
  const width = Number(process.argv[process.argv.indexOf('--width') + 1])
  const height = Number(process.argv[process.argv.indexOf('--height') + 1])
  const outPath = process.argv[process.argv.indexOf('--out') + 1]
  const raw = readFileSync(inPath)
  const png = encodeRgbaToPng(raw, width, height)
  writeFileSync(outPath, png)
  console.log(`Converted ${inPath} (${width}x${height}) -> ${outPath} (${png.length} bytes PNG)`)
}
