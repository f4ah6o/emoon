#!/usr/bin/env node
// Stage an opt-in Node.mbt child runtime helper + emoon-child-runtime.json
// inside a staged DSH distribution tree for Config B single-file packing.
// Enforces regular non-symlink binary, optional --expected-sha256 /
// --expected-bytes pinning, and post-copy SHA-256 verification before writing
// emoon-child-runtime.json.
import { createHash } from 'node:crypto';
import {
  chmodSync,
  copyFileSync,
  lstatSync,
  mkdirSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from 'node:fs';
import { join, resolve } from 'node:path';
import { parseArgs } from 'node:util';

const SHA256_RE = /^[0-9a-f]{64}$/;

function sha256File(filePath) {
  const buf = readFileSync(filePath);
  return {
    sha256: createHash('sha256').update(buf).digest('hex'),
    bytes: buf.length,
  };
}

const { values } = parseArgs({
  options: {
    'staged-dir': { type: 'string' },
    'node-mbt': { type: 'string' },
    'expected-sha256': { type: 'string' },
    'expected-bytes': { type: 'string' },
    'prepend-arg': { type: 'string', multiple: true, default: ['--node-mbt-compat=dsh'] },
  },
});

if (!values['staged-dir'] || !values['node-mbt']) {
  console.error('Usage: stage_child_runtime.mjs --staged-dir <dir> --node-mbt <binary> [--expected-sha256 <64-hex>] [--expected-bytes <int>] [--prepend-arg <arg>...]');
  process.exit(2);
}

const stagedDir = resolve(values['staged-dir']);
const nodeMbtSrc = resolve(values['node-mbt']);
const lst = lstatSync(nodeMbtSrc);
if (lst.isSymbolicLink() || !lst.isFile()) {
  throw new Error(`Expected regular non-symlink file for --node-mbt: ${nodeMbtSrc}`);
}
if (lst.size <= 0) {
  throw new Error(`Refusing empty file for --node-mbt: ${nodeMbtSrc}`);
}

const srcInfo = sha256File(nodeMbtSrc);
if (values['expected-sha256'] !== undefined) {
  const expectedSha = values['expected-sha256'].toLowerCase();
  if (!SHA256_RE.test(expectedSha)) {
    throw new Error(`Invalid --expected-sha256 (expected 64 lowercase hex): ${values['expected-sha256']}`);
  }
  if (srcInfo.sha256 !== expectedSha) {
    throw new Error(`--node-mbt SHA-256 mismatch: actual=${srcInfo.sha256}, expected=${expectedSha}`);
  }
}

let expectedBytes = null;
if (values['expected-bytes'] !== undefined) {
  expectedBytes = Number(values['expected-bytes']);
  if (!Number.isSafeInteger(expectedBytes) || expectedBytes <= 0) {
    throw new Error(`Invalid --expected-bytes (expected positive integer): ${values['expected-bytes']}`);
  }
  if (srcInfo.bytes !== expectedBytes) {
    throw new Error(`--node-mbt byte size mismatch: actual=${srcInfo.bytes}, expected=${expectedBytes}`);
  }
}

const runtimeDir = join(stagedDir, 'resources/runtime');
mkdirSync(runtimeDir, { recursive: true });
const helperDst = join(runtimeDir, 'node-mbt');
const configPath = join(stagedDir, 'resources/emoon-child-runtime.json');
copyFileSync(nodeMbtSrc, helperDst);
chmodSync(helperDst, 0o755);

const dstInfo = sha256File(helperDst);
if (dstInfo.sha256 !== srcInfo.sha256 || dstInfo.bytes !== srcInfo.bytes) {
  rmSync(helperDst, { force: true });
  rmSync(configPath, { force: true });
  throw new Error(
    `Staged helper hash/size verification failed after copy: src=${srcInfo.sha256}/${srcInfo.bytes}, dst=${dstInfo.sha256}/${dstInfo.bytes}`,
  );
}

const helperSha256 = dstInfo.sha256;
const config = {
  schema: 1,
  helper: 'runtime/node-mbt',
  helperSha256,
  prependArgs: values['prepend-arg'],
  matchEntrySuffixes: [
    '/dsh-desktop-host/lib/index.js',
    '/desktop-host/lib/index.js',
  ],
  failClosed: true,
};

writeFileSync(configPath, JSON.stringify(config, null, 2) + '\n');
console.log(JSON.stringify({
  stagedHelper: helperDst,
  helperBytes: dstInfo.bytes,
  helperSha256,
  configPath,
  prependArgs: config.prependArgs,
  matchEntrySuffixes: config.matchEntrySuffixes,
}, null, 2));
