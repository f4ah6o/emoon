#!/usr/bin/env node
/**
 * Records macOS arm64 operation GIFs of unmodified DeepSeek Harness Desktop
 * running on the Pure MoonBit f4ah6o/heme standalone emoon single binary.
 *
 * Uses real OS input (CGEvent via the compiled Swift helper), real window
 * screenshots (screencapture -x -l) and ffmpeg GIF encoding. Verifies state
 * transitions from emoon's live layout diagnostics and screenshots.
 *
 * Outputs:
 *   <out-dir>/emoon-dsh-settings-operation.gif
 *   <out-dir>/emoon-dsh-plugins-exploration.gif
 *   <out-dir>/gif-metadata.json
 *   <out-dir>/emoon-recording.log
 *   <out-dir>/screenshots/*.png
 */

import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import { createHash } from 'node:crypto';
import {
  mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, statSync, writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { setTimeout as delay } from 'node:timers/promises';

const HERE = dirname(fileURLToPath(import.meta.url));
const PROFILE_PATCH = join(HERE, 'dsh-heme-recording-profile.patch.yml');
const TITLEBAR = 32;
const MAIN_WIDTH = 1280;
const MAIN_HEIGHT = 690;

function parseArgs(argv) {
  const opts = { binary: '', outDir: '', swiftHelper: '', keepTemp: false, timeoutMs: 600000 };
  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === '--binary') opts.binary = resolve(argv[++i]);
    else if (arg === '--out-dir') opts.outDir = resolve(argv[++i]);
    else if (arg === '--swift-helper') opts.swiftHelper = resolve(argv[++i]);
    else if (arg === '--keep-temp') opts.keepTemp = true;
    else if (arg === '--timeout-ms') opts.timeoutMs = Number(argv[++i]);
    else throw new Error('Unknown argument: ' + arg);
  }
  if (!opts.binary || !opts.outDir) {
    throw new Error('Usage: record_dsh_heme_gifs_macos.mjs --binary <packed-dsh-bin> --out-dir <dir> [--keep-temp] [--timeout-ms <ms>]');
  }
  return opts;
}

const opts = parseArgs(process.argv.slice(2));
if (process.platform !== 'darwin' || process.arch !== 'arm64') {
  throw new Error('This recorder requires a native Apple Silicon Mac (Darwin arm64)');
}
mkdirSync(opts.outDir, { recursive: true });
const shotsDir = join(opts.outDir, 'screenshots');
mkdirSync(shotsDir, { recursive: true });

const logLines = [];
const note = (line) => {
  const text = '[' + new Date().toISOString() + '] ' + line;
  console.log(text);
  logLines.push(text + '\n');
};

function sha256File(path) {
  return createHash('sha256').update(readFileSync(path)).digest('hex');
}

function which(command) {
  return execFileSync('/usr/bin/which', [command], { encoding: 'utf8' }).trim();
}

for (const command of ['screencapture', 'ffmpeg', 'ffprobe', 'xcrun']) which(command);

const base = mkdtempSync(join(tmpdir(), 'dsh-heme-macos-gif-'));
const home = join(base, 'home');
for (const dir of ['Documents', 'config', 'run', 'tmp', 'cache', 'data', 'state', 'primary', 'userdata', '.dsh/profiles/desktop']) {
  mkdirSync(join(home, dir), { recursive: true, mode: 0o700 });
}
writeFileSync(join(home, '.dsh/profiles/desktop/cordis.patch.yml'), readFileSync(PROFILE_PATCH));
writeFileSync(join(home, '.dsh/profiles/desktop/README.txt'),
  'Disposable HOME created by record_dsh_heme_gifs_macos.mjs. The DSH package is unmodified; only the user profile config is patched (see cordis.patch.yml / scripts/dsh-heme-recording-profile.patch.yml).\n');

let helper = opts.swiftHelper;
if (!helper) {
  helper = join(base, 'emoon-macos-input');
  note('compiling Swift input helper -> ' + helper);
  execFileSync('xcrun', ['swiftc', '-O', '-o', helper, join(HERE, 'macos_recording', 'emoon-macos-input.swift')], { stdio: 'pipe' });
}
const input = (...args) => execFileSync(helper, args.map(String), { encoding: 'utf8', timeout: 15000 }).trim();
const trusted = input('trusted');
note('helper ' + trusted);
if (!trusted.includes('AXTrusted=true')) {
  throw new Error('Accessibility permission is required for OS input (System Settings > Privacy & Security > Accessibility). ' + trusted);
}

const env = {
  PATH: '/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin',
  HOME: home,
  TMPDIR: join(home, 'tmp'),
  LANG: 'en_US.UTF-8',
  TZ: 'UTC',
  DSH_HOME: join(home, '.dsh'),
  DSH_DESKTOP_PRIMARY_RUNTIME_DIR: join(home, 'primary'),
  EMOON_USER_DATA_DIR: join(home, 'userdata'),
  DSH_DESKTOP_OPEN_DEVTOOLS: '0',
  DSH_PRODUCT_ANALYTICS_OTLP_URL: 'http://127.0.0.1:9/v1/logs',
  DSH_TELEMETRY_DISABLED: '1',
  EMOON_COLOR_SCHEME: 'light',
  EMOON_TEST_LAYOUT: '1',
  EMOON_TEST_CLASS_TEXT: '1',
  EMOON_TEST_CLASS_SUFFIXES: '_panelTitle,_pageTitle,_addPrimary,_groupTitle,_cardOpen,_sessionRow,_mainPanel,_sidebarCol,_settingsBtn,_settingsButton,_settings,_footerBtn',
  EMOON_STARTUP_PROFILE: '1',
  EMOON_RENDERER_DIAGNOSTICS: '1',
  EMOON_RENDERER_CONSOLE: '1',
  EMOON_IPC_DIAGNOSTICS: '1',
  EMOON_INPUT_DIAGNOSTICS: '1',
};

const tmpEntriesBefore = new Set(readdirSync('/private/tmp').filter((n) => /^emoon\.[A-Za-z0-9]{8}$/.test(n)));
const startedAt = new Date();
const proc = spawn(opts.binary, [], { cwd: base, env, detached: true, stdio: ['ignore', 'pipe', 'pipe'] });
const logPath = join(opts.outDir, 'emoon-recording.log');
let stdoutTail = '';
let stderrTail = '';
const state = {
  welcomeRows: [],
  workspaceRows: [],
  layouts: 0,
  clicksDispatched: 0,
  wsRecv: 0,
  wsSend: 0,
  hostWsRecv: 0,
  hostWsSend: 0,
};
const onText = (chunk, isErr) => {
  const text = chunk.toString();
  if (isErr) stderrTail = (stderrTail + text).slice(-20000);
  else stdoutTail = (stdoutTail + text).slice(-200000);
  logLines.push((isErr ? '[stderr] ' : '') + text);
  writeFileSync(logPath, logLines.join(''));
  const lines = text.split('\n');
  for (const rawLine of lines) {
    const line = rawLine.replace(/\r$/, '');
    if (line.includes('emoon-ws-client: recv bytes=')) state.wsRecv += 1;
    if (line.includes('emoon-ws-client: writeFrame opcode=')) state.wsSend += 1;
    if (line.includes('emoon-host-ws: recv bytes=')) state.hostWsRecv += 1;
    if (line.includes('emoon-host-ws: send bytes=')) state.hostWsSend += 1;
    if (line.includes('emoon: dispatched click ')) state.clicksDispatched += 1;
    if (!line.startsWith('emoon: layout ')) continue;
    try {
      const rows = JSON.parse(line.slice('emoon: layout '.length));
      state.layouts += 1;
      if (rows.some((r) => r.id === 'api-key' || r.id === 'skip-key')) state.welcomeRows = rows;
      if (rows.some((r) => r.id === 'root' || r.id === '@editor' || r.id === '@class:_panelTitle')) state.workspaceRows = rows;
    } catch {
      // ignore malformed diagnostic line
    }
  }
};
proc.stdout.on('data', (chunk) => onText(chunk, false));
proc.stderr.on('data', (chunk) => onText(chunk, true));

let exited = false;
let exitCode = null;
let exitSignal = null;
proc.on('exit', (code, signal) => { exited = true; exitCode = code; exitSignal = signal; });

function assertAlive() {
  if (exited) throw new Error('emoon exited early (' + (exitCode ?? exitSignal) + '). See ' + logPath);
}

async function until(label, fn, timeoutMs = 60000, intervalMs = 200) {
  const end = Date.now() + timeoutMs;
  let lastErr = null;
  while (Date.now() < end) {
    assertAlive();
    try {
      const value = await fn();
      if (value) return value;
    } catch (err) {
      if (/emoon exited early/.test(String(err))) throw err;
      lastErr = err;
    }
    await delay(intervalMs);
  }
  throw new Error('Timed out waiting for ' + label + (lastErr ? ' (' + lastErr.message + ')' : ''));
}

function listWindows() {
  const out = input('list', 'emoon');
  if (!out) return [];
  return out.split('\n').filter(Boolean).map((line) => {
    const [number, owner, name, layer, onscreen, alpha, bounds] = line.split('|');
    const [x, y, width, height] = bounds.split(',').map(Number);
    return { number: Number(number), owner, name, layer: Number(layer), onscreen: onscreen === '1', alpha: Number(alpha), x, y, width, height };
  });
}

const isMain = (w) => w.onscreen && w.alpha > 0 && w.layer === 0 && Math.abs(w.width - MAIN_WIDTH) <= 2 && Math.abs(w.height - MAIN_HEIGHT) <= 2;
const isWelcome = (w) => w.onscreen && w.alpha > 0 && w.layer === 0 && w.width >= 550 && w.width < 900 && w.height >= 600 && w.height <= 800;

async function findWindow(predicate, label, timeoutMs = opts.timeoutMs) {
  return until(label, () => listWindows().find(predicate), timeoutMs, 300);
}

let mainWin = await findWindow(isMain, 'main window ' + MAIN_WIDTH + 'x' + MAIN_HEIGHT);
note('main window ' + JSON.stringify(mainWin));
let welcomeWin = listWindows().find(isWelcome) ?? null;
note('welcome window ' + JSON.stringify(welcomeWin));

// Move the main window left so the system screen-recording-permission dialog
// (if present in the top-right corner) cannot intercept our synthetic clicks.
const TARGET_X = -100;
const TARGET_Y = 30;
if (mainWin.x > TARGET_X) {
  let moved = false;
  try {
    const out = input('movewindow', proc.pid, TARGET_X, TARGET_Y, MAIN_WIDTH);
    note('movewindow AX: ' + out);
    moved = out.includes('moved=true');
  } catch (err) {
    note('movewindow AX failed: ' + String(err.message).split('\n')[0]);
  }
  if (!moved) {
    const startX = mainWin.x + 600;
    const startY = mainWin.y + 16;
    const endX = startX + (TARGET_X - mainWin.x);
    note('moving main window by title-bar drag ' + startX + ',' + startY + ' -> ' + endX + ',' + startY);
    input('drag', startX, startY, endX, startY);
  }
  await delay(700);
  mainWin = await until('main window moved to x=' + TARGET_X, () => {
    const w = listWindows().find(isMain);
    return w && Math.abs(w.x - TARGET_X) <= 3 ? w : null;
  }, 15000);
  welcomeWin = listWindows().find(isWelcome) ?? welcomeWin;
  note('main window after move ' + JSON.stringify(mainWin));
}

const visible = (r) => r && r.width > 0 && r.height > 0 && Number.isFinite(r.x) && Number.isFinite(r.y);
const rows = () => state.workspaceRows;
const welcomeRows = () => state.welcomeRows;

function centerOf(win, row) {
  return {
    x: Math.round(win.x + row.x + row.width / 2),
    y: Math.round(win.y + TITLEBAR + row.y + row.height / 2),
  };
}
function clickAt(win, row, label) {
  assert.ok(visible(row), 'row not visible for ' + label + ': ' + JSON.stringify(row));
  const pt = centerOf(win, row);
  note('click ' + label + ' id=' + row.id + ' at ' + JSON.stringify(pt) + ' row=' + JSON.stringify({ x: row.x, y: row.y, w: row.width, h: row.height }));
  input('click', pt.x, pt.y);
  return pt;
}
function clickRelFrame(win, dx, dy, label) {
  const pt = { x: Math.round(win.x + dx), y: Math.round(win.y + dy) };
  note('click ' + label + ' at frame-relative ' + dx + ',' + dy + ' -> ' + JSON.stringify(pt));
  input('click', pt.x, pt.y);
  return pt;
}
function findRow(list, predicate, label) {
  const candidates = list.filter((r) => visible(r) && predicate(r));
  if (!candidates.length) return null;
  candidates.sort((a, b) => a.width * a.height - b.width * b.height);
  return candidates[0];
}
function rowByText(list, text) {
  const exact = list.filter((r) => visible(r) && (r.text ?? '').trim() === text);
  if (exact.length) {
    exact.sort((a, b) => a.width * a.height - b.width * b.height);
    return exact[0];
  }
  return null;
}

function screenshot(name, win = mainWin, dir = shotsDir) {
  const file = join(dir, name.endsWith('.png') ? name : name + '.png');
  execFileSync('screencapture', ['-x', '-l', String(win.number), file], { timeout: 15000, stdio: 'pipe' });
  return file;
}
function frameRgb(file, scaleWidth = 96) {
  return execFileSync('ffmpeg', ['-v', 'error', '-i', file, '-vf', 'scale=' + scaleWidth + ':-1', '-f', 'rawvideo', '-pix_fmt', 'rgb24', '-'], { maxBuffer: 64 << 20, timeout: 30000 });
}
function diffRatio(fileA, fileB) {
  const a = frameRgb(fileA);
  const b = frameRgb(fileB);
  const n = Math.min(a.length, b.length);
  if (!n) return 0;
  let diff = 0;
  for (let i = 0; i < n; i += 1) diff += Math.abs(a[i] - b[i]);
  return diff / n / 255;
}
function waitScreenshotChange(before, label, win = mainWin, minRatio = 0.002, timeoutMs = 60000) {
  return until(label + ' screenshot change (diff > ' + minRatio + ')', () => {
    const current = screenshot('probe-' + Date.now() + '.png', win);
    const ratio = diffRatio(before, current);
    try { rmSync(current, { force: true }); } catch {}
    return ratio > minRatio ? ratio : null;
  }, timeoutMs, 400);
}

const timings = {};
const t0 = Date.now();
async function mark(label) { timings[label + 'Ms'] = Date.now() - t0; }

let captureStopped = false;
function startCapture(dir, win) {
  mkdirSync(dir, { recursive: true });
  let running = true;
  let count = 0;
  let writeErrors = 0;
  const done = (async () => {
    while (running) {
      const file = join(dir, 'frame-' + String(count + 1).padStart(5, '0') + '.png');
      try {
        execFileSync('screencapture', ['-x', '-l', String(win.number), file], { timeout: 15000, stdio: 'pipe' });
        count += 1;
      } catch {
        writeErrors += 1;
      }
      await delay(240);
    }
  })();
  return {
    async stop() {
      running = false;
      await done;
      return { count, writeErrors };
    },
  };
}

function encodeGif(frameDir, outGif, frameCount) {
  const vf = 'scale=960:-1:flags=lanczos,split[s0][s1];[s0]palettegen=max_colors=128[p];[s1][p]paletteuse=dither=bayer';
  execFileSync('ffmpeg', ['-y', '-hide_banner', '-loglevel', 'error', '-framerate', '3', '-i', join(frameDir, 'frame-%05d.png'), '-vf', vf, '-loop', '0', outGif], { stdio: 'pipe', timeout: 180000 });
  const probe = execFileSync('ffprobe', ['-v', 'error', '-select_streams', 'v:0', '-show_entries', 'stream=width,height,nb_frames', '-of', 'csv=p=0', outGif], { encoding: 'utf8' }).trim().split(',');
  return { path: outGif, width: Number(probe[0]), height: Number(probe[1]), frames: Number(probe[2] || frameCount), bytes: statSync(outGif).size, sha256: sha256File(outGif) };
}

const result = { startedAt: startedAt.toISOString(), binary: opts.binary, binarySha256: sha256File(opts.binary), binaryBytes: statSync(opts.binary).size, os: { platform: process.platform, arch: process.arch, release: (await import('node:os')).release() }, isolation: { home }, note: 'OS input via CGEvent; screenshots via screencapture -x -l; unmodified DSH package; disposable HOME with the documented profile patch.' };
let settingsGif = null;
let pluginsGif = null;
let error = null;
let detailEvidence = null;

try {
  // 1. Fresh launch -> Welcome -> API key screen -> Set up later -> Workspace
  await until('welcome layout with api-key', () => welcomeRows().some((r) => r.id === 'api-key' && visible(r)), opts.timeoutMs);
  if (!welcomeWin) welcomeWin = listWindows().find(isWelcome);
  assert.ok(welcomeWin, 'welcome window not found');
  await mark('welcomeReady');
  screenshot('01-welcome', welcomeWin);
  const apiKeyRow = welcomeRows().find((r) => r.id === 'api-key');
  clickAt(welcomeWin, apiKeyRow, 'welcome api-key');
  await until('welcome layout with skip-key', () => welcomeRows().some((r) => r.id === 'skip-key' && visible(r)), 20000);
  screenshot('02-api-key', welcomeWin);
  const skipRow = welcomeRows().find((r) => r.id === 'skip-key');
  clickAt(welcomeWin, skipRow, 'welcome skip-key');
  await until('welcome window closed', () => !listWindows().some(isWelcome), 30000);
  await until('workspace editor layout', () => rows().some((r) => r.id === '@editor' && visible(r)), opts.timeoutMs);
  welcomeWin = null;
  await mark('workspaceReady');
  await delay(1200);
  const wsInitial = screenshot('03-workspace-initial');
  note('workspace initial screenshot ' + wsInitial);

  // 2. Settings-operation GIF: composer edit/select/replace + Settings Appearance System -> Light -> Escape
  const settingsFrameDir = join(base, 'frames-settings');
  const settingsCapture = startCapture(settingsFrameDir, mainWin);
  await delay(1000);
  let editorRow = rows().find((r) => r.id === '@editor');
  clickAt(mainWin, editorRow, 'composer editor');
  await delay(400);
  input('type', 'hello emoon', 90);
  await until('composer text hello emoon', () => rows().some((r) => r.id === '@editor' && (r.text ?? '').includes('hello emoon')), 60000);
  await delay(1300);
  const typedShot = screenshot('04-composer-typed');
  await mark('composerTyped');
  input('key', 115, 'shift'); // Shift+Home selects the composer content
  await delay(900);
  screenshot('05-composer-selected');
  input('type', 'replaced text', 90);
  await until('composer text replaced', () => rows().some((r) => r.id === '@editor' && (r.text ?? '').includes('replaced text') && !(r.text ?? '').includes('hello emoon')), 60000);
  await delay(1400);
  const replacedShot = screenshot('06-composer-replaced');
  await mark('composerReplaced');
  assert.ok(diffRatio(typedShot, replacedShot) > 0.002, 'composer typing did not visibly change the rendered window');

  let settingsBtn = findRow(rows(), (r) => /^Settings$/i.test((r.text ?? '').trim()) || /_settingsBtn|_settingsButton/.test(r.id), 'settings');
  if (settingsBtn) clickAt(mainWin, settingsBtn, 'settings button');
  else clickRelFrame(mainWin, 140, 659, 'settings fallback');
  await until('settings layout with Appearance', () => rows().some((r) => (r.text ?? '').includes('Appearance') && visible(r)), 60000);
  await delay(1300);
  const settingsShot = screenshot('07-settings-open');
  await mark('settingsOpen');
  const settingsChanged = await waitScreenshotChange(replacedShot, 'settings open');
  note('settings open diff ratio ' + settingsChanged);

  const lightRow = rowByText(rows(), 'Light');
  if (lightRow) clickAt(mainWin, lightRow, 'appearance Light');
  else clickRelFrame(mainWin, 563, 360, 'light fallback');
  await delay(1500);
  const lightShot = screenshot('08-settings-light');
  await mark('appearanceLight');
  const lightChanged = await waitScreenshotChange(settingsShot, 'appearance Light');
  note('appearance Light diff ratio ' + lightChanged);
  await until('settings layout still shows Light', () => rows().some((r) => (r.text ?? '').trim() === 'Light' && visible(r)), 15000);

  input('key', 53); // Escape closes Settings
  await until('settings closed', () => rows().some((r) => r.id === '@editor' && visible(r)) && !rows().some((r) => (r.text ?? '').includes('Appearance')), 60000);
  await delay(1400);
  const closedShot = screenshot('09-settings-closed');
  await mark('settingsClosed');
  const closeChanged = await waitScreenshotChange(lightShot, 'settings closed');
  note('settings closed diff ratio ' + closeChanged);
  const settingsCaptureInfo = await settingsCapture.stop();
  note('settings capture frames=' + settingsCaptureInfo.count + ' errors=' + settingsCaptureInfo.writeErrors);
  assert.ok(settingsCaptureInfo.count >= 12, 'settings GIF captured too few frames');
  settingsGif = encodeGif(settingsFrameDir, join(opts.outDir, 'emoon-dsh-settings-operation.gif'), settingsCaptureInfo.count);
  note('encoded settings GIF ' + JSON.stringify(settingsGif));

  // 3. Plugins-exploration GIF: main -> Plugins -> loading skeleton -> plugin list -> back to main
  await delay(1000);
  const pluginsFrameDir = join(base, 'frames-plugins');
  const pluginsCapture = startCapture(pluginsFrameDir, mainWin);
  await delay(1100);
  let pluginsBtn = findRow(rows(), (r) => {
    const text = (r.text ?? '').trim();
    return text === 'Plugins' || text === 'Plu...' || text === 'Plu' || /_sidebar.*plugin/i.test(r.id);
  }, 'plugins');
  if (pluginsBtn) clickAt(mainWin, pluginsBtn, 'sidebar Plugins');
  else clickRelFrame(mainWin, 140, 170, 'plugins fallback');
  await until('plugins page heading', () => rows().some((r) => (r.text ?? '').includes('Install, enable, and configure plugins') || (r.text ?? '').trim() === 'Plugins'), 60000);
  await mark('pluginsPage');
  await delay(700);
  screenshot('10-plugins-loading');
  const listLoaded = await until('plugin list loaded', () => {
    const allText = rows().map((r) => r.text ?? '').join('\n');
    return /Built-in plugin set|Experimental|Refresh/.test(allText) && !/plugins-loading/.test(allText)
      ? allText
      : null;
  }, 180000, 500);
  assert.ok(/Built-in plugin set|Experimental/.test(listLoaded), 'plugin list content not observed in layout diagnostics');
  await mark('pluginsListLoaded');
  await delay(2200);
  const pluginsListShot = screenshot('11-plugins-list');
  let newSessionRow = rowByText(rows(), 'New Session');
  if (newSessionRow) clickAt(mainWin, newSessionRow, 'return New Session');
  else clickRelFrame(mainWin, 140, 105, 'new-session fallback');
  await until('back to main conversation', () => rows().some((r) => r.id === '@editor' && visible(r)) && !rows().some((r) => (r.text ?? '').includes('Install, enable, and configure plugins')), 60000);
  await delay(1500);
  await mark('pluginsReturned');
  screenshot('12-plugins-returned-main');
  const pluginsCaptureInfo = await pluginsCapture.stop();
  note('plugins capture frames=' + pluginsCaptureInfo.count + ' errors=' + pluginsCaptureInfo.writeErrors);
  assert.ok(pluginsCaptureInfo.count >= 12, 'plugins GIF captured too few frames');
  pluginsGif = encodeGif(pluginsFrameDir, join(opts.outDir, 'emoon-dsh-plugins-exploration.gif'), pluginsCaptureInfo.count);
  note('encoded plugins GIF ' + JSON.stringify(pluginsGif));

  // 4. Plugin detail attempt (known rendering limitation): verify DOM/layout switch and capture evidence.
  let beforeDetail = screenshot('13-plugins-before-detail');
  pluginsBtn = findRow(rows(), (r) => {
    const text = (r.text ?? '').trim();
    return text === 'Plugins' || text === 'Plu...' || text === 'Plu';
  }, 'plugins');
  if (pluginsBtn) clickAt(mainWin, pluginsBtn, 'sidebar Plugins (detail attempt)');
  else clickRelFrame(mainWin, 140, 170, 'plugins fallback detail');
  await until('plugins list again', () => /Built-in plugin set|Experimental/.test(rows().map((r) => r.text ?? '').join('\n')), 120000);
  await delay(1200);
  beforeDetail = screenshot('14-plugins-before-add');
  const addRow = findRow(rows(), (r) => /^Add plugin$/i.test((r.text ?? '').trim()), 'add plugin');
  let detailDom = false;
  if (addRow) {
    clickAt(mainWin, addRow, 'Add plugin');
    try {
      await until('Add plugin detail layout', () => {
        const allText = rows().map((r) => r.text ?? '').join('\n');
        return /Install guide|Registry|Install plugin/i.test(allText);
      }, 30000);
      detailDom = true;
    } catch (err) {
      note('Add plugin detail layout not observed: ' + err.message);
    }
    await delay(2000);
    const detailShot = screenshot('15-plugin-detail-attempt');
    const detailDiff = diffRatio(beforeDetail, detailShot);
    detailEvidence = { addPluginRowFound: true, detailDomObserved: detailDom, renderedDiffRatio: detailDiff, painted: detailDiff > 0.002, screenshot: detailShot };
    note('plugin detail evidence ' + JSON.stringify(detailEvidence));
    input('key', 53);
    await delay(900);
    newSessionRow = rowByText(rows(), 'New Session');
    if (newSessionRow) clickAt(mainWin, newSessionRow, 'return New Session after detail');
    else clickRelFrame(mainWin, 140, 105, 'new-session fallback after detail');
    await until('main conversation after detail', () => rows().some((r) => r.id === '@editor' && visible(r)), 60000);
    await delay(1200);
    screenshot('16-main-after-detail');
  } else {
    detailEvidence = { addPluginRowFound: false, detailDomObserved: false, renderedDiffRatio: null, painted: false };
    note('Add plugin row not found in layout');
  }
  await mark('pluginDetailAttempt');

  // 5. Final verification of Workspace, host round-trips, and capture quality
  const finalShot = screenshot('17-final-workspace');
  result.timings = timings;
  result.hostRoundTrips = { wsRecvBytesEvents: state.wsRecv, wsWriteFrameEvents: state.wsSend, hostWsRecvBytesEvents: state.hostWsRecv, hostWsSendBytesEvents: state.hostWsSend };
  result.layoutsObserved = state.layouts;
  result.workspaceEditorText = rows().find((r) => r.id === '@editor')?.text ?? null;
  result.detailEvidence = detailEvidence;
  result.gifs = {
    'emoon-dsh-settings-operation.gif': { ...settingsGif, steps: ['workspace-initial', 'composer-typed', 'composer-selected', 'composer-replaced', 'settings-open', 'appearance-light', 'settings-closed'], uniqueScreenshots: [wsInitial, typedShot, replacedShot, settingsShot, lightShot, closedShot] },
    'emoon-dsh-plugins-exploration.gif': { ...pluginsGif, steps: ['workspace', 'plugins-open', 'plugins-skeleton', 'plugins-list', 'back-to-main'], uniqueScreenshots: [pluginsListShot, finalShot] },
  };
  result.screenshotsDir = shotsDir;
  assert.ok(result.hostRoundTrips.wsRecvBytesEvents > 0, 'no WebSocket recv diagnostics observed');
  assert.ok(result.hostRoundTrips.wsWriteFrameEvents > 0 || result.hostRoundTrips.hostWsSendBytesEvents > 0, 'no WebSocket send diagnostics observed');
  assert.ok(result.detailEvidence !== null, 'plugin detail attempt did not run');
  assert.ok(settingsGif.frames >= 12 && pluginsGif.frames >= 12, 'GIF frame counts unexpectedly low');
  assert.ok(settingsGif.bytes > 10000 && pluginsGif.bytes > 10000, 'GIF sizes unexpectedly small');
  note('verification complete: workspace=' + result.workspaceEditorText + ' hostWS=' + JSON.stringify(result.hostRoundTrips));
} catch (err) {
  error = err;
  note('ERROR: ' + (err.stack || err.message));
  try { if (mainWin) screenshot('99-failure-window', mainWin); } catch {}
  try { writeFileSync(join(opts.outDir, 'failure-stdout-tail.log'), stdoutTail); writeFileSync(join(opts.outDir, 'failure-stderr-tail.log'), stderrTail); } catch {}
} finally {
  try {
    if (!exited) {
      note('sending SIGTERM to emoon process group');
      try { process.kill(-proc.pid, 'SIGTERM'); } catch {}
      await delay(2500);
      try { process.kill(-proc.pid, 'SIGKILL'); } catch {}
    }
    await delay(400);
  } catch {}
  try {
    for (const n of readdirSync('/private/tmp')) {
      if (!tmpEntriesBefore.has(n) && /^emoon\.[A-Za-z0-9]{8}$/.test(n)) {
        try { rmSync(join('/private/tmp', n), { recursive: true, force: true }); } catch {}
      }
    }
  } catch {}
  if (!opts.keepTemp) {
    try { rmSync(base, { recursive: true, force: true }); } catch {}
  } else {
    note('temp directory kept at ' + base);
  }
  result.finishedAt = new Date().toISOString();
  result.durationMs = Date.now() - startedAt.getTime();
  result.exit = { code: exitCode, signal: exitSignal };
  result.error = error ? String(error.stack || error.message) : null;
  result.log = logPath;
  writeFileSync(join(opts.outDir, 'gif-metadata.json'), JSON.stringify(result, null, 2) + '\n');
  note('wrote ' + join(opts.outDir, 'gif-metadata.json'));
}
if (error) process.exit(1);
