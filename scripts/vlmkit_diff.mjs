#!/usr/bin/env node
/**
 * Masked RGBA Visual Diff & vlmkit Report Utility (Spec Section 6 A07).
 *
 * Supports fixed variable-data mask regions (`--mask x,y,w,h`) so dynamic
 * timestamps/IDs are excluded consistently across emoon and Chromium captures.
 */

import { readFileSync } from 'node:fs'

function inMasks(x, y, masks) {
  for (const m of masks) {
    if (x >= m.x && x < m.x + m.w && y >= m.y && y < m.y + m.h) return true
  }
  return false
}

export function compareMaskedRgba(bufA, bufB, width, height, masks = []) {
  const expected = width * height * 4
  if (bufA.length !== expected || bufB.length !== expected) {
    throw new Error(`RGBA buffer size mismatch for ${width}x${height}`)
  }
  let sum = 0
  let compared = 0
  let diffPixels = 0
  for (let y = 0; y < height; y++) {
    for (let x = 0; x < width; x++) {
      if (inMasks(x, y, masks)) continue
      const idx = (y * width + x) * 4
      const dr = Math.abs(bufA[idx] - bufB[idx])
      const dg = Math.abs(bufA[idx + 1] - bufB[idx + 1])
      const db = Math.abs(bufA[idx + 2] - bufB[idx + 2])
      const da = Math.abs(bufA[idx + 3] - bufB[idx + 3])
      sum += (dr + dg + db + da) / 4
      if (dr + dg + db + da > 0) diffPixels++
      compared++
    }
  }
  return {
    width,
    height,
    maskedRegions: masks.length,
    comparedPixels: compared,
    diffPixels,
    mae: compared > 0 ? Number((sum / compared).toFixed(4)) : 0,
    diffRatio: compared > 0 ? Number((diffPixels / compared).toFixed(6)) : 0,
  }
}

if (process.argv.includes('--self-test')) {
  const w = 16
  const h = 16
  const a = new Uint8Array(w * h * 4).fill(20)
  const b = new Uint8Array(w * h * 4).fill(20)
  // Mutate a dynamic timestamp region at (0,0,4,4)
  for (let y = 0; y < 4; y++) {
    for (let x = 0; x < 4; x++) {
      b[(y * w + x) * 4] = 250
    }
  }
  const unmasked = compareMaskedRgba(a, b, w, h, [])
  const masked = compareMaskedRgba(a, b, w, h, [{ x: 0, y: 0, w: 4, h: 4 }])
  if (unmasked.diffPixels !== 16 || masked.diffPixels !== 0 || masked.mae !== 0) {
    throw new Error(`Mask verification failed: unmasked=${JSON.stringify(unmasked)} masked=${JSON.stringify(masked)}`)
  }
  console.log('Masked A07 Visual Diff self-test PASS:', JSON.stringify({ unmasked, masked }))
} else if (process.argv.includes('--a') && process.argv.includes('--b')) {
  const aPath = process.argv[process.argv.indexOf('--a') + 1]
  const bPath = process.argv[process.argv.indexOf('--b') + 1]
  const width = Number(process.argv[process.argv.indexOf('--width') + 1])
  const height = Number(process.argv[process.argv.indexOf('--height') + 1])
  const masks = []
  for (let i = 0; i < process.argv.length; i++) {
    if (process.argv[i] === '--mask' && process.argv[i + 1]) {
      const [x, y, w, h] = process.argv[++i].split(',').map(Number)
      masks.push({ x, y, w, h })
    }
  }
  const res = compareMaskedRgba(readFileSync(aPath), readFileSync(bPath), width, height, masks)
  console.log(JSON.stringify(res, null, 2))
}
