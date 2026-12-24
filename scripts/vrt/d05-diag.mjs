export function diffPixels(a, b, width, height, box = null) {
  if (!a || !b || a.length !== b.length) {
    return { comparable: false, fullDiffPixels: -1, regionDiffPixels: -1 }
  }
  let fullDiffPixels = 0
  const totalPixels = width * height
  for (let i = 0; i < totalPixels * 4; i += 4) {
    if (a[i] !== b[i] || a[i + 1] !== b[i + 1] || a[i + 2] !== b[i + 2] || a[i + 3] !== b[i + 3]) {
      fullDiffPixels++
    }
  }
  let regionDiffPixels = -1
  if (box && box.width > 0 && box.height > 0) {
    const x0 = Math.max(0, Math.floor(box.x))
    const y0 = Math.max(0, Math.floor(box.y))
    const x1 = Math.min(width, Math.ceil(box.x + box.width))
    const y1 = Math.min(height, Math.ceil(box.y + box.height))
    regionDiffPixels = 0
    for (let y = y0; y < y1; y++) {
      for (let x = x0; x < x1; x++) {
        const i = (y * width + x) * 4
        if (a[i] !== b[i] || a[i + 1] !== b[i + 1] || a[i + 2] !== b[i + 2] || a[i + 3] !== b[i + 3]) {
          regionDiffPixels++
        }
      }
    }
  }
  return { comparable: true, fullDiffPixels, regionDiffPixels }
}

// Require pixel change inside the response panel region when panelBox is known,
// so an unrelated 1px change outside the response area never satisfies display().
export function hasDisplayDelta(a, b, width, height, box = null) {
  const diff = diffPixels(a, b, width, height, box)
  if (!diff.comparable) return false
  if (box && box.width > 0 && box.height > 0) {
    return diff.regionDiffPixels > 0
  }
  return diff.fullDiffPixels > 0
}
