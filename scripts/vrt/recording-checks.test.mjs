import test from 'node:test';
import assert from 'node:assert/strict';
import { evaluateSmokeLog, detectPluginDetailState, diffRegion } from '../../scripts/macos_recording/recording_checks.mjs';

const WS = [
  'emoon: transport ws-event open code=0 length=0 data=',
  'emoon-host-ws: send bytes=129',
  'emoon-host-ws: recv bytes=137',
  'emoon: transport ws-event message code=0 length=78 data=',
].join('\n') + '\n';
const LAYOUT_OK = 'emoon: layout ' + JSON.stringify([
  { id: 'root', x: 0, y: 0, width: 1280, height: 662, text: 'New Session' },
  { id: '@class:_mainPanel', x: 280, y: 0, width: 1000, height: 662, text: 'Workspace New Session' },
  { id: '@class:_sidebarCol', x: 0, y: 0, width: 280, height: 662, text: 'New Session Settings' },
]) + '\n';
const LAYOUT_LOADING = 'emoon: layout ' + JSON.stringify([
  { id: 'root', x: 0, y: 0, width: 1280, height: 662, text: 'HARNESSLoading plugins…' },
]) + '\n';

test('valid rendered layout plus Host WebSocket markers passes', () => {
  const r = evaluateSmokeLog(WS + LAYOUT_OK);
  assert.equal(r.ok, true);
  assert.equal(r.ui.rendered, true);
  assert.equal(r.ws.message, true);
});

test('old grep false positive: New Session outside a rendered layout fails', () => {
  const text = WS + LAYOUT_LOADING + 'emoon-renderer: debug console.log("New Session")\n';
  const r = evaluateSmokeLog(text);
  assert.equal(r.ok, false);
  assert.equal(r.ui.rendered, false);
});

test('New Session hidden in a zero-size row does not count as rendered UI', () => {
  const hidden = 'emoon: layout ' + JSON.stringify([
    { id: 'root', x: 0, y: 0, width: 1280, height: 662, text: 'Loading plugins…' },
    { id: '@class:_mainPanel', x: 280, y: 0, width: 1000, height: 662, text: 'Loading' },
    { id: '@class:_sessionRow', x: 0, y: 0, width: 0, height: 0, text: 'New Session' },
  ]) + '\n';
  const r = evaluateSmokeLog(WS + hidden);
  assert.equal(r.ok, false);
  assert.equal(r.ui.rendered, false);
});

test('boot-failed takes precedence even when all success markers are present', () => {
  const r = evaluateSmokeLog(WS + LAYOUT_OK + 'emoon: boot-failed reason=test\n');
  assert.equal(r.ok, false);
  assert.equal(r.bootFailed, true);
});

test('all four WebSocket markers are required', () => {
  for (const missing of ['ws-event open', 'emoon-host-ws: send bytes=', 'emoon-host-ws: recv bytes=', 'ws-event message']) {
    const lines = WS.split('\n').filter((l) => !l.includes(missing)).join('\n') + '\n';
    assert.equal(evaluateSmokeLog(lines + LAYOUT_OK).ok, false, 'missing ' + missing);
  }
});

test('plugin detail detector is dynamic, not hard-coded', () => {
  const listPlusHiddenDetail = [
    { id: '@class:_pageTitle', width: 236, height: 28, text: 'Plugins' },
    { id: '@class:_groupTitle', width: 899, height: 22, text: 'Built-in plugin settings' },
    { id: 'emoonHit50', width: 167, height: 14, text: 'Install guide and examples' },
    { id: 'emoonHit51', width: 177, height: 28, text: 'RegistryDefault registry' },
  ];
  const notPainted = detectPluginDetailState(listPlusHiddenDetail);
  assert.equal(notPainted.detailDomLabelsObserved, true);
  assert.equal(notPainted.listStillRendered, true);
  assert.equal(notPainted.detailPagePainted, false);
  const paintedRows = [
    { id: '@class:_pageTitle', width: 236, height: 28, text: 'Add plugin' },
    { id: 'emoonHit50', width: 167, height: 14, text: 'Install guide and examples' },
    { id: 'emoonHit51', width: 177, height: 28, text: 'RegistryDefault registry' },
  ];
  const painted = detectPluginDetailState(paintedRows);
  assert.equal(painted.detailPagePainted, true);
  const noDetail = detectPluginDetailState([{ id: '@class:_pageTitle', width: 236, height: 28, text: 'Plugins' }]);
  assert.equal(noDetail.detailPagePainted, false);
});

test('diffRegion separates selection changes inside and outside the option region', () => {
  const w = 10, h = 10;
  const a = Buffer.alloc(w * h * 3, 0);
  const b = Buffer.alloc(w * h * 3, 0);
  const set = (buf, x, y, v) => { const i = (y * w + x) * 3; buf[i] = buf[i + 1] = buf[i + 2] = v; };
  for (const [x, y] of [[2, 2], [3, 2], [4, 2]]) set(b, x, y, 255);
  for (const [x, y] of [[0, 0], [9, 9]]) set(b, x, y, 255);
  const r = diffRegion(a, b, w, h, { x0: 2, y0: 2, x1: 5, y1: 5 });
  assert.equal(r.changed, 5);
  assert.equal(r.inside, 3);
  assert.equal(r.outside, 2);
});
