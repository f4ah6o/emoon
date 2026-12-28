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

// Retain actual renderer control-key / WebSocket counter diagnostics separately
// from the large frame JSON stream. Only enumerate known safe fields; never
// copy arbitrary renderer strings, payloads, URLs, drafts or text into this log.
export function parseKeyDiagLine(line) {
  const match = /^emoon: key-diag id=(\d+) key=(Enter|Escape|Tab|Backspace|Delete) diag=(.*)$/.exec(line)
  if (!match || match[3].length > 4096) return null
  try {
    let raw = JSON.parse(match[3])
    // eval_json may return a serialized JS string or a direct JSON object.
    if (typeof raw === 'string') raw = JSON.parse(raw)
    const key = raw?.key
    const ws = raw?.ws
    const fields = ['targetEditable','keydownAllowed','actionHandled','actionCanceled','actionInput','keyupAllowed','isComposing']
    const counters = ['openCount','openedCount','sendCount','sendErrorCount','messageCount','closeCount','lastReadyState']
    return {
      windowId: match[1],
      dispatchedKey: match[2],
      rendererKey: key?.key === match[2] ? key.key : null,
      targetTag: typeof key?.targetTag === 'string' && /^[A-Z][A-Z0-9-]{0,31}$/.test(key.targetTag) ? key.targetTag : null,
      ...Object.fromEntries(fields.map(k => [k, typeof key?.[k] === 'boolean' ? key[k] : null])),
      ws: ws && typeof ws === 'object'
        ? Object.fromEntries(counters.map(k => [k, Number.isSafeInteger(ws[k]) ? ws[k] : null]))
        : null,
    }
  } catch {
    return null
  }
}

export function createKeyDiagnostics(limit = 24) {
  const records = []
  let count = 0, invalid = 0
  return {
    observe(line, elapsedMs) {
      if (!line.startsWith('emoon: key-diag ')) return false
      const parsed = parseKeyDiagLine(line)
      if (!parsed) { invalid++; return true }
      count++
      records.push({ elapsedMs, ...parsed })
      if (records.length > limit) records.shift()
      return true
    },
    snapshot() { return { count, invalid, records: records.slice() } },
  }
}
