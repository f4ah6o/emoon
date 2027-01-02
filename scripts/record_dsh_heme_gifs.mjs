#!/usr/bin/env node
/**
 * Records Linux X11/Xvfb operation GIFs of DeepSeek Harness Desktop running on
 * the Pure MoonBit `f4ah6o/heme` standalone `emoon` single-binary executable.
 *
 * Outputs:
 *   - <out-dir>/emoon-dsh-settings-operation.gif
 *   - <out-dir>/emoon-dsh-plugins-exploration.gif
 *   - <out-dir>/gif-metadata.json
 */

import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import { createHash, randomBytes } from 'node:crypto';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { detectPluginDetailState, diffRegion, evaluateSmokeLog, parseLayoutLine } from './macos_recording/recording_checks.mjs';

function parseArgs(argv) {
  const opts = { binary: '', outDir: '', lang: 'ja_JP.UTF-8' };
  for (let i = 0; i < argv.length; i += 1) {
    if (argv[i] === '--binary' && i + 1 < argv.length) opts.binary = resolve(argv[++i]);
    else if (argv[i] === '--out-dir' && i + 1 < argv.length) opts.outDir = resolve(argv[++i]);
    else if (argv[i] === '--lang' && i + 1 < argv.length) opts.lang = argv[++i];
    else throw new Error(`Unknown argument: ${argv[i]}`);
  }
  if (!opts.binary || !opts.outDir) {
    throw new Error('Usage: record_dsh_heme_gifs.mjs --binary <packed-dsh-bin> --out-dir <dir>');
  }
  return opts;
}

function makeEnv(home, lang) {
  for (const dir of ['Documents', 'config', 'run', 'tmp', 'cache', 'pack', 'data', 'state', 'primary', 'userdata']) {
    mkdirSync(join(home, dir), { recursive: true, mode: 0o700 });
  }
  writeFileSync(join(home, 'config/user-dirs.dirs'), 'XDG_DOCUMENTS_DIR="$HOME/Documents"\n');
  // Use the same disposable-profile patch as the verified macOS recordings:
  // extend the gateway heartbeat for the slow pure-MoonBit engine and disable
  // optional client plugins that are not part of the recorded flows.
  const profileDir = join(home, '.dsh', 'profiles', 'desktop');
  mkdirSync(profileDir, { recursive: true, mode: 0o700 });
  writeFileSync(join(profileDir, 'cordis.patch.yml'), readFileSync(new URL('./dsh-heme-recording-profile.patch.yml', import.meta.url)));
  return {
    PATH: '/usr/local/bin:/usr/bin:/bin',
    HOME: home,
    LANG: lang,
    TZ: 'UTC',
    TMPDIR: join(home, 'tmp'),
    XDG_CONFIG_HOME: join(home, 'config'),
    XDG_RUNTIME_DIR: join(home, 'run'),
    XDG_DATA_HOME: join(home, 'data'),
    XDG_STATE_HOME: join(home, 'state'),
    XDG_CACHE_HOME: join(home, 'cache'),
    // Keep the packed-payload extraction cache strictly inside the disposable
    // recording tree; Linux unpacks under $XDG_CACHE_HOME/emoon/packed-v1.
    EMOON_PACK_TMPDIR: join(home, 'pack'),
    DSH_HOME: join(home, '.dsh'),
    DSH_DESKTOP_PRIMARY_RUNTIME_DIR: join(home, 'primary'),
    EMOON_USER_DATA_DIR: join(home, 'userdata'),
    DSH_DESKTOP_OPEN_DEVTOOLS: '0',
    DSH_PRODUCT_ANALYTICS_OTLP_URL: 'http://127.0.0.1:9/v1/logs',
    DSH_TELEMETRY_DISABLED: '1',
    EMOON_COLOR_SCHEME: 'light',
    EMOON_TEST_LAYOUT: '1',
    EMOON_TEST_CLASS_SUFFIXES:
      '_panelTitle,_pageTitle,_addPrimary,_groupTitle,_cardOpen,_sessionRow,_mainPanel,_sidebarCol,_settingsBtn,_settingsButton,_settings,_footerBtn',
    EMOON_TEST_CLASS_TEXT: '1',
    EMOON_STARTUP_PROFILE: '1',
    EMOON_RENDERER_DIAGNOSTICS: '1',
    EMOON_IPC_DIAGNOSTICS: '1',
    LIBGL_ALWAYS_SOFTWARE: '1',
    MESA_GL_VERSION_OVERRIDE: '3.3',
  };
}

async function until(label, check, timeoutMs = 90000) {
  const end = Date.now() + timeoutMs;
  while (Date.now() < end) {
    const val = await check();
    if (val) return val;
    await delay(150);
  }
  throw new Error(`Timed out waiting for: ${label}`);
}

function isWindowViewable(run, winId) {
  try {
    return run('xwininfo', '-id', winId).toString().includes('Map State: IsViewable');
  } catch {
    return false;
  }
}

function captureXwdRgb(run, winId) {
  let data;
  try {
    data = run('xwd', '-silent', '-id', winId);
  } catch {
    return null;
  }
  if (!data || data.length < 100) return null;
  const u32 = (off) => data.readUInt32BE(off);
  const headerSize = u32(0);
  const width = u32(16);
  const height = u32(20);
  const pixmapFormat = u32(28);
  const bitsPerPixel = u32(44);
  const bytesPerLine = u32(48);
  const ncolors = u32(76);
  if (width <= 0 || height <= 0 || pixmapFormat !== 0 || bitsPerPixel !== 32) {
    return null;
  }
  const offset = headerSize + ncolors * 12;
  const rgb = Buffer.allocUnsafe(width * height * 3);
  let ink = 0;
  const bgB = data[offset];
  const bgG = data[offset + 1];
  const bgR = data[offset + 2];
  for (let y = 0; y < height; y += 1) {
    const rowOff = offset + y * bytesPerLine;
    for (let x = 0; x < width; x += 1) {
      const p = rowOff + x * 4;
      const b = data[p];
      const g = data[p + 1];
      const r = data[p + 2];
      const o = (y * width + x) * 3;
      rgb[o] = r;
      rgb[o + 1] = g;
      rgb[o + 2] = b;
      if (b !== bgB || g !== bgG || r !== bgR) ink += 1;
    }
  }
  if (ink < 500) return null;
  return { width, height, rgb, ink };
}

function writePpm(filePath, frame) {
  const header = Buffer.from(`P6\n${frame.width} ${frame.height}\n255\n`, 'ascii');
  writeFileSync(filePath, Buffer.concat([header, frame.rgb]));
}

function framesDiffer(a, b) {
  if (!a || !b) return true;
  if (a.width !== b.width || a.height !== b.height) return true;
  return !a.rgb.equals(b.rgb);
}

function encodeGifFromFrames(frameDir, frameSpecs, outGifPath, targetWidth = 960, targetHeight = 616) {
  const concatLines = [];
  for (let i = 0; i < frameSpecs.length; i += 1) {
    const { ppmPath, durationSec } = frameSpecs[i];
    concatLines.push(`file '${ppmPath.replace(/'/g, "'\\''")}'`);
    concatLines.push(`duration ${durationSec.toFixed(2)}`);
  }
  concatLines.push(`file '${frameSpecs[frameSpecs.length - 1].ppmPath.replace(/'/g, "'\\''")}'`);
  const listPath = join(frameDir, 'frames.ffconcat');
  writeFileSync(listPath, concatLines.join('\n') + '\n');

  const filter =
    `scale=${targetWidth}:${targetHeight}:force_original_aspect_ratio=decrease,` +
    `pad=${targetWidth}:${targetHeight}:(ow-iw)/2:(oh-ih)/2:color=0xf8fafc,` +
    `split[s0][s1];[s0]palettegen=max_colors=128:stats_mode=diff[p];` +
    `[s1][p]paletteuse=dither=bayer:bayer_scale=3`;

  execFileSync(
    'ffmpeg',
    [
      '-y',
      '-v',
      'error',
      '-f',
      'concat',
      '-safe',
      '0',
      '-i',
      listPath,
      '-vf',
      filter,
      '-loop',
      '0',
      outGifPath,
    ],
    { stdio: 'inherit' },
  );

  const probeJson = execFileSync(
    'ffprobe',
    [
      '-v',
      'error',
      '-count_frames',
      '-select_streams',
      'v:0',
      '-show_entries',
      'stream=width,height,nb_read_frames',
      '-of',
      'json',
      outGifPath,
    ],
    { encoding: 'utf8' },
  );
  const stream = JSON.parse(probeJson).streams[0];
  const buf = readFileSync(outGifPath);
  return {
    path: outGifPath,
    sizeBytes: statSync(outGifPath).size,
    sha256: createHash('sha256').update(buf).digest('hex'),
    width: Number(stream.width),
    height: Number(stream.height),
    frameCount: Number(stream.nb_read_frames),
  };
}

async function runRecorder({ binary, outDir, lang }) {
  mkdirSync(outDir, { recursive: true });
  const base = mkdtempSync(join(tmpdir(), 'dsh-heme-gif-'));
  const children = [];
  const logLines = [];
  let stdoutLog = '';
  let stderrLog = '';

  const env = makeEnv(base, lang);
  const cacheDir = env.XDG_CACHE_HOME;
  const packDir = env.EMOON_PACK_TMPDIR;
  const run = (file, ...args) => {
    try {
      return execFileSync(file, args, { env, cwd: base, timeout: 10000, maxBuffer: 16 << 20 });
    } catch (err) {
      if (file === 'xdotool' && args[0] === 'search' && err.status === 1) return Buffer.alloc(0);
      throw err;
    }
  };
  const start = (file, args) => {
    const child = spawn(file, args, { env, cwd: base, detached: true, stdio: ['ignore', 'pipe', 'pipe'] });
    children.push(child);
    child.stdoutText = '';
    child.stderrText = '';
    child.stdout.setEncoding('utf8');
    child.stderr.setEncoding('utf8');
    child.stdout.on('data', (chunk) => {
      child.stdoutText += chunk;
      stdoutLog += chunk;
      logLines.push(chunk);
    });
    child.stderr.on('data', (chunk) => {
      child.stderrText += chunk;
      stderrLog += chunk;
      logLines.push(`[stderr] ${chunk}`);
    });
    return child;
  };

  try {
    const cookie = randomBytes(16).toString('hex');
    env.XAUTHORITY = join(base, 'auth');
    writeFileSync(env.XAUTHORITY, '', { mode: 0o600 });
    run('xauth', 'add', ':0', '.', cookie);
    const xvfb = start('Xvfb', [
      '-displayfd',
      '1',
      '-auth',
      env.XAUTHORITY,
      '-nolisten',
      'tcp',
      '-noreset',
      '-screen',
      '0',
      '1366x900x24',
      '-dpi',
      '96',
    ]);
    await until('Xvfb display', () => /^\d+\n$/.test(xvfb.stdoutText), 15000);
    env.DISPLAY = `:${xvfb.stdoutText.trim()}`;
    run('xauth', 'add', env.DISPLAY, '.', cookie);
    run('xdotool', 'mousemove', '1', '1');

    const proc = start('stdbuf', ['-oL', '-eL', binary]);
    const surfaces = new Map();
    let pending = '';
    let committedClicks = 0;
    proc.stdout.on('data', (chunk) => {
      const lines = (pending + chunk).split('\n');
      pending = lines.pop() ?? '';
      for (const line of lines) {
        if (line.startsWith('emoon: dispatched click ')) committedClicks += 1;
        const rows = parseLayoutLine(line);
        if (!rows) continue;
        if (rows.some((r) => r.id === 'api-key' || r.id === 'skip-key')) surfaces.set('welcome', rows);
        if (rows.some((r) => r.id === 'root' || r.id === '@editor' || r.id === '@class:_panelTitle')) {
          surfaces.set('workspace', rows);
        }
      }
    });

    const findWindow = (w, h, timeoutMs = 120000) =>
      until(
        `emoon window ${w}x${h}`,
        () => {
          if (proc.exitCode !== null || proc.signalCode) {
            throw new Error(`emoon exited early (${proc.exitCode ?? proc.signalCode})`);
          }
          const tree = run('xwininfo', '-root', '-tree').toString();
          for (const line of tree.split('\n')) {
            const m = /^\s*(0x[0-9a-fA-F]+)\s+.*?\s(\d+)x(\d+)\+/.exec(line);
            if (m && Number(m[2]) === w && Number(m[3]) === h && isWindowViewable(run, m[1])) {
              return m[1];
            }
          }
          const ids = run('xdotool', 'search', '--onlyvisible', '--name', '.*')
            .toString()
            .trim()
            .split('\n')
            .filter(Boolean);
          return ids.find((id) => run('xdotool', 'getwindowgeometry', id).toString().includes(`Geometry: ${w}x${h}`));
        },
        timeoutMs,
      );

    const findFirstWindow = (timeoutMs = 120000) =>
      until(
        'emoon viewable window (600x700 or 1280x820)',
        () => {
          if (proc.exitCode !== null || proc.signalCode) {
            throw new Error(`emoon exited early (${proc.exitCode ?? proc.signalCode})`);
          }
          const tree = run('xwininfo', '-root', '-tree').toString();
          for (const line of tree.split('\n')) {
            const m = /^\s*(0x[0-9a-fA-F]+)\s+.*?\s(\d+)x(\d+)\+/.exec(line);
            if (m) {
              const ww = Number(m[2]);
              const hh = Number(m[3]);
              if (ww === 600 && hh === 700 && isWindowViewable(run, m[1])) return { id: m[1], kind: 'welcome' };
              if (ww === 1280 && hh === 820 && isWindowViewable(run, m[1])) return { id: m[1], kind: 'workspace' };
            }
          }
          return null;
        },
        timeoutMs,
      );

    // 1. Welcome & Workspace/Settings GIF
    const settingsDir = join(base, 'frames-settings');
    mkdirSync(settingsDir, { recursive: true });
    const settingsFrames = [];
    const recordFrame = (dir, list, frame, label, durationSec) => {
      const idx = String(list.length + 1).padStart(3, '0');
      const ppmPath = join(dir, `frame-${idx}.ppm`);
      writePpm(ppmPath, frame);
      list.push({ ppmPath, label, durationSec, width: frame.width, height: frame.height, ink: frame.ink, frame });
    };

    const firstWin = await findFirstWindow(120000);
    await until(
      'Renderer ready',
      () => {
        if (proc.exitCode !== null || proc.signalCode) {
          throw new Error(`emoon exited early (${proc.exitCode ?? proc.signalCode})`);
        }
        const combined = proc.stdoutText + proc.stderrText;
        return combined.includes('renderer_backend') || combined.includes('submitted document');
      },
      60000,
    );

    let mainId;
    if (firstWin.kind === 'welcome') {
      const welcomeId = firstWin.id;
      const welcomeFrame1 = await until('Welcome paint', () => captureXwdRgb(run, welcomeId), 30000);
      recordFrame(settingsDir, settingsFrames, welcomeFrame1, 'welcome-initial', 1.2);

      const clickWelcome = async (targetName, fallbackY) => {
        const rows = surfaces.get('welcome') ?? [];
        const row = rows.find((r) => r.id === targetName && r.width > 0 && r.height > 0);
        const x = row ? Math.round(row.x + row.width / 2) : 300;
        const y = row ? Math.round(row.y + row.height / 2) : fallbackY;
        run('xdotool', 'windowraise', welcomeId, 'mousemove', '--window', welcomeId, String(x), String(y), 'click', '1', 'mousemove', '1', '1');
        await until(`welcome click ${targetName}`, () => proc.stdoutText.includes(`target=${targetName}`), 15000);
      };

      await clickWelcome('api-key', 596);
      const apiKeyFrame = await until(
        'API key form paint',
        () => {
          const f = captureXwdRgb(run, welcomeId);
          return f && framesDiffer(f, welcomeFrame1) ? f : null;
        },
        20000,
      );
      recordFrame(settingsDir, settingsFrames, apiKeyFrame, 'welcome-api-key-form', 1.3);

      await clickWelcome('skip-key', 595);
      mainId = await findWindow(1280, 820, 60000);
    } else {
      mainId = firstWin.id;
    }

    const wsInitial = await until('Workspace initial paint', () => captureXwdRgb(run, mainId), 60000);
    recordFrame(settingsDir, settingsFrames, wsInitial, 'workspace-initial', 1.2);

    const visible = (b) => b.width > 0 && b.height > 0 && b.x < 1280 && b.y < 820 && b.x + b.width > 0 && b.y + b.height > 0;
    const latestWs = () => surfaces.get('workspace') ?? [];

    // Wait for editor and type sample text
    const editor = await until(
      'Workspace editor',
      () => latestWs().find((b) => b.id === '@editor' && visible(b)),
      30000,
    );
    run(
      'xdotool',
      'windowfocus',
      mainId,
      'mousemove',
      '--window',
      mainId,
      String(Math.round(editor.x + editor.width / 2)),
      String(Math.round(editor.y + editor.height / 2)),
      'click',
      '1',
      'type',
      '--delay',
      '90',
      'emoon heme standalone',
    );
    await delay(900);
    const wsTyped = await until('Workspace typed paint', () => captureXwdRgb(run, mainId), 15000);
    recordFrame(settingsDir, settingsFrames, wsTyped, 'workspace-editor-typed', 1.4);

    // Try clicking settings/theme button if visible in sidebar
    const settingsBtn = latestWs().find(
      (b) =>
        visible(b) &&
        (/設定|Settings/i.test(b.text || '') || /_settings/i.test(b.id || '')),
    );
    if (settingsBtn) {
      const prevClicks = committedClicks;
      run(
        'xdotool',
        'windowfocus',
        mainId,
        'mousemove',
        '--window',
        mainId,
        String(Math.round(settingsBtn.x + settingsBtn.width / 2)),
        String(Math.round(settingsBtn.y + settingsBtn.height / 2)),
        'click',
        '1',
        'mousemove',
        '1',
        '1',
      );
      await delay(1000);
      const wsSettings = captureXwdRgb(run, mainId);
      if (wsSettings && (committedClicks > prevClicks || framesDiffer(wsSettings, wsTyped))) {
        recordFrame(settingsDir, settingsFrames, wsSettings, 'workspace-settings-open', 1.5);
      }
    }

    // 2. Plugins Exploration GIF
    const pluginsDir = join(base, 'frames-plugins');
    mkdirSync(pluginsDir, { recursive: true });
    const pluginsFrames = [];
    const wsBeforePlugins = await until('Workspace before plugins', () => captureXwdRgb(run, mainId), 15000);
    recordFrame(pluginsDir, pluginsFrames, wsBeforePlugins, 'workspace-before-plugins', 1.1);

    const findPluginLabel = (suffix, jaText, enText) =>
      latestWs().find(
        (b) =>
          b.id === `@class:${suffix}` &&
          visible(b) &&
          (b.text?.trim() === jaText || new RegExp(`^${enText}$`, 'i').test(b.text?.trim() ?? '')),
      );

    const clickAndCapture = async (label, finder, prevFrame, durationSec = 1.3) => {
      const target = await until(`control ${label}`, finder, 20000);
      const prevClicks = committedClicks;
      run(
        'xdotool',
        'windowfocus',
        mainId,
        'mousemove',
        '--window',
        mainId,
        String(Math.round(target.x + target.width / 2)),
        String(Math.round(target.y + target.height / 2)),
        'click',
        '1',
        'mousemove',
        '1',
        '1',
      );
      const nextFrame = await until(
        `frame after ${label}`,
        () => {
          if (committedClicks === prevClicks) return null;
          const f = captureXwdRgb(run, mainId);
          return f && framesDiffer(f, prevFrame) ? f : null;
        },
        20000,
      );
      recordFrame(pluginsDir, pluginsFrames, nextFrame, label, durationSec);
      return nextFrame;
    };

    const pluginsOpenFrame = await clickAndCapture(
      'open-plugins',
      () => findPluginLabel('_panelTitle', 'プラグイン', 'Plugins'),
      wsBeforePlugins,
      1.5,
    );

    // Return to session view
    const sessionFrame = await clickAndCapture(
      'return-to-session',
      () => latestWs().find((b) => b.id === '@class:_sessionRow' && visible(b)),
      pluginsOpenFrame,
      1.2,
    );

    // Reopen plugins view
    await clickAndCapture(
      'reopen-plugins',
      () => findPluginLabel('_panelTitle', 'プラグイン', 'Plugins'),
      sessionFrame,
      1.5,
    );

    // 3. Plugin detail attempt (known rendering limitation): verify the detail
    // DOM/layout switch dynamically from the live layout rows, exactly like the
    // macOS recorder, instead of hard-coding whether the detail page paints.
    const allWorkspaceText = () => latestWs().map((r) => r.text ?? '').join('\n');
    let detailEvidence;
    try {
      await until(
        'plugin list loaded',
        () => (/Built-in plugin set|Experimental/.test(allWorkspaceText()) ? true : null),
        180000,
      );
    } catch (err) {
      logLines.push(`[note] plugin list wait: ${err.message}\n`);
    }
    const addPluginRow = latestWs().find((b) => visible(b) && /^Add plugin$/i.test((b.text ?? '').trim()));
    if (addPluginRow) {
      const detailBefore = await until('Workspace before plugin detail', () => captureXwdRgb(run, mainId), 15000);
      const prevClicks = committedClicks;
      run(
        'xdotool',
        'windowfocus',
        mainId,
        'mousemove',
        '--window',
        mainId,
        String(Math.round(addPluginRow.x + addPluginRow.width / 2)),
        String(Math.round(addPluginRow.y + addPluginRow.height / 2)),
        'click',
        '1',
        'mousemove',
        '1',
        '1',
      );
      let detailLayoutObserved = false;
      try {
        await until(
          'Add plugin detail layout',
          () => (/Install guide|Registry|Install plugin/i.test(allWorkspaceText()) ? true : null),
          30000,
        );
        detailLayoutObserved = true;
      } catch (err) {
        logLines.push(`[note] Add plugin detail layout not observed: ${err.message}\n`);
      }
      await delay(1500);
      const detailFrame = await until('plugin detail frame', () => captureXwdRgb(run, mainId), 15000);
      const detailState = detectPluginDetailState(latestWs());
      let changedPixels = 0;
      let changedRatio = 0;
      if (
        detailBefore &&
        detailFrame &&
        detailBefore.width === detailFrame.width &&
        detailBefore.height === detailFrame.height
      ) {
        const diff = diffRegion(detailBefore.rgb, detailFrame.rgb, detailFrame.width, detailFrame.height);
        changedPixels = diff.changed;
        changedRatio = diff.changed / (detailFrame.width * detailFrame.height);
      } else if (detailBefore && detailFrame) {
        changedPixels = -1;
        changedRatio = 1;
      }
      detailEvidence = {
        addPluginRowFound: true,
        detailLayoutObserved,
        clicksDispatched: committedClicks - prevClicks,
        ...detailState,
        renderedChanged: changedPixels !== 0,
        changedPixels,
        changedRatio,
        note: detailState.detailPagePainted
          ? 'Add plugin detail page is rendered: detail labels are visible and the plugin list is no longer the rendered page.'
          : 'Add-plugin detail DOM labels may be present in layout diagnostics, but the plugin list page is still the rendered page. Auto-detected from the live layout; not hard-coded.',
      };
      logLines.push(`[note] plugin detail evidence ${JSON.stringify(detailEvidence)}\n`);
    } else {
      detailEvidence = {
        addPluginRowFound: false,
        detailLayoutObserved: false,
        detailDomLabelsObserved: false,
        detailPagePainted: false,
        pageTitles: [],
        listStillRendered: false,
        detailRowIds: [],
        renderedChanged: false,
        changedPixels: 0,
        changedRatio: 0,
        note: 'Add plugin row not found in layout diagnostics.',
      };
    }

    const countUnique = (frames) => {
      let uniq = 0;
      for (let i = 0; i < frames.length; i += 1) {
        if (i === 0 || framesDiffer(frames[i].frame, frames[i - 1].frame)) uniq += 1;
      }
      return uniq;
    };

    const settingsGifPath = join(outDir, 'emoon-dsh-settings-operation.gif');
    const pluginsGifPath = join(outDir, 'emoon-dsh-plugins-exploration.gif');
    const settingsMeta = encodeGifFromFrames(settingsDir, settingsFrames, settingsGifPath);
    const pluginsMeta = encodeGifFromFrames(pluginsDir, pluginsFrames, pluginsGifPath);

    const settingsUnique = countUnique(settingsFrames);
    const pluginsUnique = countUnique(pluginsFrames);

    assert.ok(settingsMeta.frameCount >= 3 && settingsUnique >= 3, 'Settings GIF must capture >= 3 distinct transitions');
    assert.ok(pluginsMeta.frameCount >= 3 && pluginsUnique >= 3, 'Plugins GIF must capture >= 3 distinct transitions');
    assert.ok(settingsMeta.sizeBytes > 10000 && pluginsMeta.sizeBytes > 10000, 'GIF sizes unexpectedly small');
    assert.ok(proc.stdoutText.includes('backend=heme'), 'Missing heme backend marker in emoon stdout');

    // Verify the same single-layout UI + Host WebSocket contract as the macOS
    // smoke checker and recorder: one rendered layout row set with visible
    // "New Session" plus a main surface, all four Host WebSocket markers, and
    // no boot-failed marker anywhere in the captured stdout/stderr.
    const smoke = evaluateSmokeLog(stdoutLog + '\n' + stderrLog);
    assert.ok(
      smoke.ok,
      `Single-layout UI and Host WebSocket verification failed: ${smoke.reasons.join('; ')}`,
    );

    const metadata = {
      status: 'PASS',
      backend: 'heme',
      binary,
      smoke,
      detailEvidence,
      isolation: { home: base, cacheDir, packDir },
      gifs: {
        'emoon-dsh-settings-operation.gif': {
          ...settingsMeta,
          uniqueTransitions: settingsUnique,
          steps: settingsFrames.map((f) => ({ label: f.label, width: f.width, height: f.height, ink: f.ink })),
        },
        'emoon-dsh-plugins-exploration.gif': {
          ...pluginsMeta,
          uniqueTransitions: pluginsUnique,
          steps: pluginsFrames.map((f) => ({ label: f.label, width: f.width, height: f.height, ink: f.ink })),
        },
      },
    };

    writeFileSync(join(outDir, 'gif-metadata.json'), JSON.stringify(metadata, null, 2) + '\n');
    writeFileSync(join(outDir, 'emoon-recording.log'), logLines.join(''));
    console.log(JSON.stringify(metadata, null, 2));
  } catch (err) {
    writeFileSync(join(outDir, 'emoon-recording-error.log'), logLines.join('') + `\nERROR: ${err.stack || err.message}\n`);
    throw err;
  } finally {
    for (const child of children.reverse()) {
      if (child.pid) {
        try {
          process.kill(-child.pid, 'SIGKILL');
        } catch {
          // ignore
        }
      }
    }
    // Remove only the isolated cache/pack directories created for this run
    // (inside the disposable base tree), then the base tree itself.
    rmSync(cacheDir, { recursive: true, force: true, maxRetries: 3 });
    rmSync(packDir, { recursive: true, force: true, maxRetries: 3 });
    rmSync(base, { recursive: true, force: true, maxRetries: 3 });
  }
}

runRecorder(parseArgs(process.argv.slice(2))).catch((err) => {
  console.error(err);
  process.exit(1);
});
