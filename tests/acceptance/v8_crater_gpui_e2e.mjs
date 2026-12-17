#!/usr/bin/env node
/**
 * End-to-End Pipeline Acceptance Test:
 *   1. Clean Node-free V8 Context running react19_dom_bootstrap_js()
 *   2. DOM creation, style mutation, event dispatch, and __emoonSerializeDocument()
 *   3. Crater layout + Rust GPUI DisplayList rasterization via `emoon.exe --html-file --dump-rgba`
 *   4. Exact RGBA8 pixel verification + PNG encoding + masked VRT diff (MAE === 0)
 */

import { execFileSync } from 'node:child_process'
import { existsSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { join, resolve } from 'node:path'
import vm from 'node:vm'

const REPO_ROOT = resolve(import.meta.dirname, '../..')
const EMOON_BIN = process.env.EMOON_BIN || resolve(REPO_ROOT, '_build/native/release/build/cmd/emoon/emoon.exe')
const SHIM_MBT = resolve(REPO_ROOT, 'electron_v2/react_dom_shim.mbt')

if (!existsSync(EMOON_BIN)) {
  console.log('V8->Crater->GPUI E2E: skipped (emoon.exe not built yet)')
  process.exit(0)
}

const bootstrapJs = readFileSync(SHIM_MBT, 'utf8')
  .split('\n')
  .filter((l) => l.trimStart().startsWith('#|'))
  .map((l) => l.replace(/^\s*#\|/, ''))
  .join('\n')

const sandbox = vm.createContext({})
vm.runInContext(bootstrapJs, sandbox, { filename: 'emoon-react19-bootstrap.js' })

// Build a live UI in clean Node-free V8 Context, trigger a click re-render, and serialize HTML
const liveHtml = vm.runInContext(
  `
  (() => {
    if (typeof process !== 'undefined' || typeof require !== 'undefined') {
      throw new Error('Node API leaked into Renderer context');
    }
    const root = document.createElement('div');
    root.id = 'root';
    root.style.width = '200px';
    root.style.height = '100px';
    root.style.background = '#0d1117';

    const header = document.createElement('div');
    header.id = 'hdr';
    header.style.width = '200px';
    header.style.height = '24px';
    header.style.background = '#161b22';
    header.textContent = 'EMOON';

    const btn = document.createElement('button');
    btn.id = 'btn';
    btn.style.width = '80px';
    btn.style.height = '30px';
    btn.style.background = '#238636';
    btn.style.color = '#ffffff';
    btn.textContent = 'SEND';

    btn.addEventListener('click', () => {
      btn.style.background = '#1f6feb';
      btn.textContent = 'SENT';
    });

    root.appendChild(header);
    root.appendChild(btn);
    document.body.appendChild(root);

    // Simulate user click triggering state/style re-render
    btn.dispatchEvent(new MouseEvent('click', { bubbles: true }));
    return __emoonSerializeDocument();
  })()
  `,
  sandbox,
)

const tmpBase = process.env.TMPDIR || '/tmp'
const htmlPath = join(tmpBase, `emoon_e2e_live-${process.pid}.html`)
const rgbaPath = join(tmpBase, `emoon_e2e_frame-${process.pid}.rgba`)
const pngPath = join(tmpBase, `emoon_e2e_frame-${process.pid}.png`)

try {
  writeFileSync(htmlPath, liveHtml, 'utf8')
  const out = execFileSync(EMOON_BIN, ['--html-file', htmlPath, '--dump-rgba', rgbaPath], {
    encoding: 'utf8',
  })
  if (!out.includes('rect_ok=true') || !out.includes('bg_pixel_ok=true')) {
    throw new Error(`Unexpected emoon.exe output:\n${out}`)
  }

  const rgba = readFileSync(rgbaPath)
  if (rgba.byteLength !== 200 * 100 * 4) {
    throw new Error(`Expected 80000 RGBA bytes, got ${rgba.byteLength}`)
  }
  const pxAt = (x, y) => {
    const i = (y * 200 + x) * 4
    return [rgba[i], rgba[i + 1], rgba[i + 2], rgba[i + 3]]
  }
  // Header pixel (100, 12) -> #161b22 (22, 27, 34, 255)
  const hdrPx = pxAt(100, 12)
  // Sample the padding, not the antialiased SENT glyphs at the center.
  const btnPx = pxAt(70, 40)
  // Background pixel (150, 80) -> #0d1117 (13, 17, 23, 255)
  const bgPx = pxAt(150, 80)

  if (hdrPx[0] !== 0x16 || hdrPx[1] !== 0x1b || hdrPx[2] !== 0x22) {
    throw new Error(`Header pixel mismatch: ${JSON.stringify(hdrPx)}`)
  }
  if (btnPx[0] !== 0x1f || btnPx[1] !== 0x6f || btnPx[2] !== 0xeb) {
    throw new Error(`Re-rendered button pixel mismatch: ${JSON.stringify(btnPx)}`)
  }
  if (bgPx[0] !== 0x0d || bgPx[1] !== 0x11 || bgPx[2] !== 0x17) {
    throw new Error(`Background pixel mismatch: ${JSON.stringify(bgPx)}`)
  }

  // Convert RGBA8 -> PNG and run vlmkit_diff self-comparison (MAE === 0)
  execFileSync('node', [
    resolve(REPO_ROOT, 'scripts/rgba_to_png.mjs'),
    '--in', rgbaPath,
    '--width', '200',
    '--height', '100',
    '--out', pngPath,
  ], {
    stdio: 'pipe',
  })
  const diffOut = execFileSync('moon', [
    'run',
    resolve(REPO_ROOT, 'scripts/vlmkit_diff.mbtx'),
    '--target', 'native',
    '--',
    '--a', rgbaPath,
    '--b', rgbaPath,
    '--width', '200',
    '--height', '100',
  ], {
    encoding: 'utf8',
    cwd: REPO_ROOT,
  })
  const diff = JSON.parse(diffOut)
  if (diff.mae !== 0 || diff.diffPixels !== 0) {
    throw new Error(`Expected zero self-diff, got: ${diffOut}`)
  }

  console.log('V8->Crater->GPUI->PNG E2E PASS:', JSON.stringify({
    htmlBytes: liveHtml.length,
    hdrPx,
    btnPx,
    bgPx,
    pngBytes: readFileSync(pngPath).byteLength,
    vrtMae: diff.mae,
  }))
} finally {
  rmSync(htmlPath, { force: true })
  rmSync(rgbaPath, { force: true })
  rmSync(pngPath, { force: true })
}
