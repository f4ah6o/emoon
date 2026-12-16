#!/usr/bin/env node
// Convert an X11 window dump (xwd) to PNG via the repository RGBA encoder.
// Usage: node scripts/xwd_to_png.mjs --in shot.xwd --out shot.png
import { execFileSync } from 'node:child_process'
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'

const args = process.argv.slice(2)
function opt(name) {
  const i = args.indexOf(name)
  if (i < 0 || i + 1 >= args.length) throw Error(`Missing ${name}`)
  return args[i + 1]
}
const input = opt('--in'), output = opt('--out')
const buf = readFileSync(input)
if (buf.length < 100) throw Error('Truncated xwd header')
const be = (off) => buf.readUInt32BE(off)
const headerSize = be(0), width = be(16), height = be(20)
const byteOrder = be(28), bpp = be(44), bytesPerLine = be(48)
const ncolors = be(76)
const dataOffset = headerSize + ncolors * 12
if (bpp !== 32 || byteOrder !== 0) throw Error(`Unsupported xwd pixel format bpp=${bpp} byteOrder=${byteOrder}`)
const rgba = Buffer.alloc(width * height * 4)
for (let y = 0; y < height; y++) {
  for (let x = 0; x < width; x++) {
    const s = dataOffset + y * bytesPerLine + x * 4
    const d = (y * width + x) * 4
    rgba[d] = buf[s + 2]
    rgba[d + 1] = buf[s + 1]
    rgba[d + 2] = buf[s]
    rgba[d + 3] = 255
  }
}
const dir = mkdtempSync(join(process.env.TMPDIR || tmpdir(), 'emoon-xwd-'))
try {
  const raw = join(dir, 'frame.rgba')
  writeFileSync(raw, rgba)
  execFileSync(process.execPath, [resolve(import.meta.dirname, 'rgba_to_png.mjs'), '--in', raw, '--width', String(width), '--height', String(height), '--out', output], { stdio: 'inherit' })
  console.log(JSON.stringify({ input, output, width, height }))
} finally {
  rmSync(dir, { recursive: true, force: true })
}
