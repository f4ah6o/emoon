// Match the complete native 5x7 glyphs at 2x scale, including spacing
// and a trailing blank cell so that e.g. abcd cannot pass as abd.
export function abdPosition({ width, height, rgba }) {
  const rows = [
    [0, 0, 14, 1, 15, 17, 15],
    [16, 16, 30, 25, 17, 17, 30],
    [1, 1, 15, 19, 17, 17, 15],
    [0, 0, 0, 0, 0, 0, 0],
  ]
  const dark = i => rgba[i] < 96 && rgba[i + 1] < 96 && rgba[i + 2] < 96
  for (let y = 0; y <= height - 14; y++) {
    candidate: for (let x = 0; x <= width - 48; x++) {
      const base = (y * width + x) * 4
      if (!dark(base + 48) || dark(base)) continue
      for (let j = 0; j < 14; j++) {
        for (let i = 0; i < 48; i++) {
          const bits = rows[Math.floor(i / 12)][j >> 1]
          const ink = (bits & (32 >> (1 + ((i % 12) >> 1)))) !== 0
          if (dark(base + 4 * (j * width + i)) !== ink) continue candidate
        }
      }
      return { x, y }
    }
  }
  return null
}
