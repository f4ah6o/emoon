// Pure verification helpers shared by the macOS DSH smoke checker, the
// recorder, and their unit tests.

export function parseLayoutLine(line) {
  if (!line.startsWith('emoon: layout ')) return null;
  try {
    const rows = JSON.parse(line.slice('emoon: layout '.length));
    return Array.isArray(rows) ? rows : null;
  } catch {
    return null;
  }
}

export function evaluateSmokeLog(text) {
  const result = {
    ok: false,
    bootFailed: false,
    ws: { open: false, hostSend: false, hostRecv: false, message: false },
    ui: { rendered: false, layoutIndex: -1, visibleRowId: null, rows: 0 },
    reasons: [],
  };
  if (text.includes('boot-failed')) {
    result.bootFailed = true;
    result.reasons.push('boot-failed marker present in log');
    return result;
  }
  let layoutIndex = 0;
  for (const raw of text.split('\n')) {
    const line = raw.replace(/\r$/, '');
    if (line.includes('emoon: transport ws-event open')) result.ws.open = true;
    if (line.includes('emoon-host-ws: send bytes=')) result.ws.hostSend = true;
    if (line.includes('emoon-host-ws: recv bytes=')) result.ws.hostRecv = true;
    if (line.includes('emoon: transport ws-event message')) result.ws.message = true;
    if (!line.startsWith('emoon: layout ')) continue;
    const rows = parseLayoutLine(line);
    layoutIndex += 1;
    if (!rows) continue;
    const visible = rows.filter((r) => r && r.width > 0 && r.height > 0);
    const newSession = visible.find((r) => typeof r.text === 'string' && r.text.includes('New Session'));
    const hasMainSurface = visible.some((r) => r.id === '@class:_mainPanel' || r.id === '@editor' || r.id === 'root');
    const loadingOnly = visible.length === 1 && /Loading plugins/.test(visible[0].text || '');
    if (newSession && hasMainSurface && !loadingOnly) {
      result.ui = { rendered: true, layoutIndex, visibleRowId: newSession.id ?? null, rows: rows.length };
    }
  }
  if (!result.ws.open) result.reasons.push('missing transport ws-event open');
  if (!result.ws.hostSend) result.reasons.push('missing emoon-host-ws send bytes marker');
  if (!result.ws.hostRecv) result.reasons.push('missing emoon-host-ws recv bytes marker');
  if (!result.ws.message) result.reasons.push('missing transport ws-event message');
  if (!result.ui.rendered) result.reasons.push('no single rendered layout row set containing visible New Session and a main panel');
  result.ok = result.ws.open && result.ws.hostSend && result.ws.hostRecv && result.ws.message && result.ui.rendered;
  return result;
}

export function detectPluginDetailState(rows) {
  const visible = (r) => r && r.width > 0 && r.height > 0;
  const pageTitles = rows
    .filter((r) => r.id === '@class:_pageTitle' && visible(r))
    .map((r) => (r.text || '').trim())
    .filter(Boolean);
  const listGroups = rows
    .filter((r) => r.id === '@class:_groupTitle' && visible(r))
    .map((r) => (r.text || '').trim())
    .filter((t) => /^Built-in plugin settings?$/.test(t) || /^Experimental plugins?$/.test(t));
  const detailRows = rows.filter((r) => visible(r) && /^emoonHit\d+$/.test(r.id || '') && (
    (r.text || '').includes('Install guide and examples') ||
    (r.text || '').includes('RegistryDefault registry')
  ));
  const titleIsDetail = pageTitles.some((t) => /^Add plugin\b/i.test(t) || /^Install plugin/i.test(t));
  const listStillRendered = listGroups.length > 0;
  const detailDomLabelsObserved = detailRows.length > 0;
  // The detail page is considered painted only when the detail labels are
  // present in an active hit-testable row and the plugin list page no longer
  // remains as the rendered page (no list group titles / Plugins title).
  const detailPagePainted = detailDomLabelsObserved && (titleIsDetail || !listStillRendered);
  return {
    detailDomLabelsObserved,
    detailPagePainted,
    pageTitles,
    listStillRendered,
    detailRowIds: detailRows.map((r) => r.id),
  };
}

export function diffRegion(a, b, width, height, region = null, threshold = 24) {
  if (!a || !b || a.length < width * height * 3 || b.length < width * height * 3) {
    throw new Error('diffRegion: RGB buffers smaller than width*height*3');
  }
  const x0 = region ? Math.max(0, Math.floor(region.x0)) : 0;
  const y0 = region ? Math.max(0, Math.floor(region.y0)) : 0;
  const x1 = region ? Math.min(width - 1, Math.ceil(region.x1)) : width - 1;
  const y1 = region ? Math.min(height - 1, Math.ceil(region.y1)) : height - 1;
  let changed = 0, inside = 0, outside = 0;
  let minX = width, minY = height, maxX = -1, maxY = -1;
  for (let y = 0; y < height; y += 1) {
    for (let x = 0; x < width; x += 1) {
      const i = (y * width + x) * 3;
      const d = Math.abs(a[i] - b[i]) + Math.abs(a[i + 1] - b[i + 1]) + Math.abs(a[i + 2] - b[i + 2]);
      if (d <= threshold) continue;
      changed += 1;
      if (x >= x0 && x <= x1 && y >= y0 && y <= y1) inside += 1; else outside += 1;
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
    }
  }
  return { changed, inside, outside, bbox: changed ? { x0: minX, y0: minY, x1: maxX, y1: maxY } : null };
}
