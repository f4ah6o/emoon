#!/usr/bin/env node
/**
 * Visual verification runner for DeepSeek Harness Desktop on emoon + mizchi/vlmkit.
 *
 * Modes:
 *   1. Default: Captures an emoon RGBA8 frame via `--dump-rgba --html-file --css-file --width --height`,
 *      encodes PNG with stdlib `node:zlib`, optionally compares against a Chromium/Playwright reference
 *      using `scripts/vlmkit_diff.mbtx`, and invokes `@mizchi/vlmkit` when available.
 *   2. `--self-test`: Verifies PNG encoding + argument parsing without requiring emoon binary or Playwright.
 *
 * Example:
 *   node scripts/vlmkit_verify_dsh.mjs \
 *     --dsh-dir /path/to/deepseek-harness \
 *     --emoon-bin _build/native/release/build/cmd/emoon/emoon.exe \
 *     --out-dir /tmp/dsh-vlmkit
 */

import { execFileSync, spawnSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';

const CRC_TABLE = (() => {
  const table = new Uint32Array(256);
  for (let n = 0; n < 256; n++) {
    let c = n;
    for (let k = 0; k < 8; k++) {
      c = (c & 1) !== 0 ? (0xedb88320 ^ (c >>> 1)) >>> 0 : (c >>> 1);
    }
    table[n] = c >>> 0;
  }
  return table;
})();

function crc32(buf) {
  let c = 0xffffffff;
  for (let i = 0; i < buf.length; i++) {
    c = CRC_TABLE[(c ^ buf[i]) & 0xff] ^ (c >>> 8);
  }
  return (c ^ 0xffffffff) >>> 0;
}

function pngChunk(type, data) {
  const typeBuf = Buffer.from(type, 'ascii');
  const lenBuf = Buffer.alloc(4);
  lenBuf.writeUInt32BE(data.length, 0);
  const crcBuf = Buffer.alloc(4);
  crcBuf.writeUInt32BE(crc32(Buffer.concat([typeBuf, data])), 0);
  return Buffer.concat([lenBuf, typeBuf, data, crcBuf]);
}

export function encodeRgbaToPng(rgba, width, height) {
  const expected = width * height * 4;
  if (rgba.length < expected) {
    throw new Error(`RGBA buffer too short: got ${rgba.length}, expected ${expected}`);
  }
  const signature = Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]);
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(width, 0);
  ihdr.writeUInt32BE(height, 4);
  ihdr[8] = 8; // bit depth
  ihdr[9] = 6; // RGBA
  ihdr[10] = 0; // compression
  ihdr[11] = 0; // filter
  ihdr[12] = 0; // interlace

  const stride = width * 4;
  const raw = Buffer.alloc((stride + 1) * height);
  for (let y = 0; y < height; y++) {
    const dstRow = y * (stride + 1);
    raw[dstRow] = 0; // filter type None
    rgba.copy(raw, dstRow + 1, y * stride, (y + 1) * stride);
  }
  const idat = zlib.deflateSync(raw);
  return Buffer.concat([
    signature,
    pngChunk('IHDR', ihdr),
    pngChunk('IDAT', idat),
    pngChunk('IEND', Buffer.alloc(0)),
  ]);
}

function parseArgs(argv) {
  const opts = {
    selfTest: false,
    dshDir: '',
    emoonBin: '_build/native/release/build/cmd/emoon/emoon.exe',
    htmlFile: '',
    cssFiles: [],
    width: 480,
    height: 580,
    outDir: '/tmp/emoon-dsh-vlmkit',
    refRgba: '',
    runVlmkit: true,
  };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--self-test') opts.selfTest = true;
    else if (a === '--dsh-dir' && argv[i + 1]) opts.dshDir = argv[++i];
    else if (a === '--emoon-bin' && argv[i + 1]) opts.emoonBin = argv[++i];
    else if (a === '--html-file' && argv[i + 1]) opts.htmlFile = argv[++i];
    else if (a === '--css-file' && argv[i + 1]) opts.cssFiles.push(argv[++i]);
    else if (a === '--width' && argv[i + 1]) opts.width = Number.parseInt(argv[++i], 10);
    else if (a === '--height' && argv[i + 1]) opts.height = Number.parseInt(argv[++i], 10);
    else if (a === '--out-dir' && argv[i + 1]) opts.outDir = argv[++i];
    else if (a === '--ref-rgba' && argv[i + 1]) opts.refRgba = argv[++i];
    else if (a === '--no-vlmkit') opts.runVlmkit = false;
  }
  if (opts.dshDir && !opts.htmlFile) {
    opts.htmlFile = path.join(opts.dshDir, 'apps/desktop/renderer/welcome.html');
    const defaultCss = [
      path.join(opts.dshDir, 'apps/desktop/assets/window-material.css'),
      path.join(opts.dshDir, 'apps/desktop/renderer/welcome.css'),
    ];
    for (const c of defaultCss) {
      if (fs.existsSync(c)) opts.cssFiles.push(c);
    }
  }
  return opts;
}

function runSelfTest() {
  const w = 4;
  const h = 4;
  const rgba = Buffer.alloc(w * h * 4, 0xff);
  const png = encodeRgbaToPng(rgba, w, h);
  if (png.subarray(0, 8).toString('hex') !== '89504e470d0a1a0a') {
    throw new Error('Invalid PNG header');
  }
  if (!png.includes(Buffer.from('IHDR')) || !png.includes(Buffer.from('IEND'))) {
    throw new Error('Missing PNG chunks');
  }
  console.log(`vlmkit_verify_dsh: self-test ok (png_bytes=${png.length})`);
}

function summarizeRgba(rgba, width, height) {
  let opaque = 0;
  let nonWhite = 0;
  for (let i = 0; i < width * height * 4; i += 4) {
    const r = rgba[i];
    const g = rgba[i + 1];
    const b = rgba[i + 2];
    const a = rgba[i + 3];
    if (a > 0) opaque++;
    if (a > 0 && (r < 250 || g < 250 || b < 250)) nonWhite++;
  }
  const total = width * height;
  return {
    totalPixels: total,
    opaqueRatio: +(opaque / total).toFixed(4),
    nonWhiteRatio: +(nonWhite / total).toFixed(4),
  };
}

function main() {
  const opts = parseArgs(process.argv.slice(2));
  if (opts.selfTest) {
    runSelfTest();
    return;
  }
  if (!opts.htmlFile || !fs.existsSync(opts.htmlFile)) {
    console.error('Error: pass --dsh-dir <deepseek-harness-path> or --html-file <path>');
    process.exit(1);
  }
  if (!fs.existsSync(opts.emoonBin)) {
    console.error(`Error: emoon binary not found at ${opts.emoonBin}`);
    process.exit(1);
  }

  fs.mkdirSync(opts.outDir, { recursive: true });
  const rgbaPath = path.join(opts.outDir, 'emoon-frame.rgba');
  const pngPath = path.join(opts.outDir, 'emoon-frame.png');

  const emoonArgs = [
    '--dump-rgba', rgbaPath,
    '--html-file', opts.htmlFile,
    '--width', String(opts.width),
    '--height', String(opts.height),
  ];
  for (const css of opts.cssFiles) {
    emoonArgs.push('--css-file', css);
  }

  console.log(`Running emoon: ${opts.emoonBin} ${emoonArgs.join(' ')}`);
  execFileSync(opts.emoonBin, emoonArgs, { stdio: 'inherit' });

  const rgba = fs.readFileSync(rgbaPath);
  const png = encodeRgbaToPng(rgba, opts.width, opts.height);
  fs.writeFileSync(pngPath, png);
  const stats = summarizeRgba(rgba, opts.width, opts.height);
  console.log(`Wrote ${pngPath} (${png.length} bytes)`, JSON.stringify(stats));

  // Optional masked pixel diff via Pure MoonBit scripts/vlmkit_diff.mbtx
  if (opts.refRgba && fs.existsSync(opts.refRgba)) {
    console.log('Running Pure MoonBit scripts/vlmkit_diff.mbtx...');
    const diffRes = spawnSync(
      'moon',
      [
        'run', 'scripts/vlmkit_diff.mbtx', '--target', 'native', '--',
        '--reference', opts.refRgba,
        '--candidate', rgbaPath,
        '--width', String(opts.width),
        '--height', String(opts.height),
      ],
      { stdio: 'inherit' },
    );
    if (diffRes.status !== 0) {
      process.exit(diffRes.status ?? 1);
    }
  }

  // Optional @mizchi/vlmkit semantic + visual verification
  if (opts.runVlmkit) {
    const probe = spawnSync('npx', ['--no-install', 'vlmkit', '--version'], { encoding: 'utf8' });
    if (probe.status === 0) {
      const htmlUrl = `file://${path.resolve(opts.htmlFile)}`;
      const viewport = `${opts.width}x${opts.height}`;
      console.log(`Detected @mizchi/vlmkit ${probe.stdout.trim()} — running verify markup against ${pngPath}`);
      spawnSync(
        'npx',
        [
          '--no-install', 'vlmkit', 'verify', 'markup',
          htmlUrl,
          '--target', pngPath,
          '--viewport', viewport,
        ],
        { stdio: 'inherit' },
      );
      console.log('Running vlmkit check integrity...');
      spawnSync(
        'npx',
        ['--no-install', 'vlmkit', 'check', 'integrity', htmlUrl, '--viewport', viewport],
        { stdio: 'inherit' },
      );
    } else {
      console.log(
        'Note: @mizchi/vlmkit is not installed locally. To run full VLM/Playwright verification:\n' +
        '  npm install -D @mizchi/vlmkit playwright\n' +
        `  npx vlmkit verify markup file://${path.resolve(opts.htmlFile)} --target ${pngPath} --viewport ${opts.width}x${opts.height}`,
      );
    }
  }
}

if (import.meta.url === `file://${process.argv[1]}`) {
  main();
}
