#!/usr/bin/env node
// Stage an opt-in Node.mbt child runtime helper + emoon-child-runtime.json
// inside a staged DSH distribution tree for Config B single-file packing.
// Enforces regular non-symlink binary, optional --expected-sha256 /
// --expected-bytes pinning, post-copy SHA-256 verification, atomic replacement,
// and fail-closed destination path checks before writing emoon-child-runtime.json.
import { createHash } from 'node:crypto';
import {
  chmodSync,
  copyFileSync,
  existsSync,
  lstatSync,
  mkdirSync,
  readFileSync,
  renameSync,
  rmSync,
  writeFileSync,
} from 'node:fs';
import { join, resolve } from 'node:path';
import { parseArgs } from 'node:util';

const SHA256_RE = /^[0-9a-f]{64}$/;
const POSITIVE_INT_RE = /^[1-9][0-9]*$/;

function sha256File(filePath) {
  const buf = readFileSync(filePath);
  return {
    sha256: createHash('sha256').update(buf).digest('hex'),
    bytes: buf.length,
  };
}

function lstatOrNull(filePath) {
  try {
    return lstatSync(filePath);
  } catch (e) {
    if (e.code === 'ENOENT') return null;
    throw e;
  }
}

// Reject any symlink or non-directory on the way to the staged runtime dir so a
// pre-existing helper/config cannot redirect writes outside the staged tree.
function ensureRealDirectory(dirPath, label) {
  const existing = lstatOrNull(dirPath);
  if (existing !== null) {
    if (existing.isSymbolicLink()) {
      throw new Error(`Refusing symlinked destination directory for ${label}: ${dirPath}`);
    }
    if (!existing.isDirectory()) {
      throw new Error(`Refusing non-directory destination for ${label}: ${dirPath}`);
    }
    return;
  }
  mkdirSync(dirPath, { recursive: true });
  const created = lstatOrNull(dirPath);
  if (created === null || created.isSymbolicLink() || !created.isDirectory()) {
    throw new Error(`Destination ${label} is not a real directory after creation: ${dirPath}`);
  }
}

function rejectUnsafeExistingFile(filePath, label) {
  const existing = lstatOrNull(filePath);
  if (existing === null) return;
  if (existing.isSymbolicLink()) {
    throw new Error(`Refusing symlinked destination for ${label}: ${filePath}`);
  }
  if (!existing.isFile()) {
    throw new Error(`Refusing non-regular destination for ${label}: ${filePath}`);
  }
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
  if (!POSITIVE_INT_RE.test(values['expected-bytes'])) {
    throw new Error(`Invalid --expected-bytes (expected positive integer): ${values['expected-bytes']}`);
  }
  expectedBytes = Number(values['expected-bytes']);
  if (!Number.isSafeInteger(expectedBytes) || expectedBytes <= 0) {
    throw new Error(`Invalid --expected-bytes (expected positive integer): ${values['expected-bytes']}`);
  }
  if (srcInfo.bytes !== expectedBytes) {
    throw new Error(`--node-mbt byte size mismatch: actual=${srcInfo.bytes}, expected=${expectedBytes}`);
  }
}

for (const arg of values['prepend-arg']) {
  if (arg.includes('\0')) {
    throw new Error('Refusing --prepend-arg containing NUL byte');
  }
}

const stagedStat = lstatOrNull(stagedDir);
if (stagedStat === null || stagedStat.isSymbolicLink() || !stagedStat.isDirectory()) {
  throw new Error(`Expected real directory for --staged-dir: ${stagedDir}`);
}

const resourcesDir = join(stagedDir, 'resources');
ensureRealDirectory(resourcesDir, 'resources');
const runtimeDir = join(resourcesDir, 'runtime');
ensureRealDirectory(runtimeDir, 'resources/runtime');

const helperDst = join(runtimeDir, 'node-mbt');
const configPath = join(resourcesDir, 'emoon-child-runtime.json');
rejectUnsafeExistingFile(helperDst, 'staged helper');
rejectUnsafeExistingFile(configPath, 'child runtime config');

const helperTmp = join(runtimeDir, `.node-mbt.tmp.${process.pid}`);
const configTmp = join(resourcesDir, `.emoon-child-runtime.json.tmp.${process.pid}`);
for (const tmp of [helperTmp, configTmp]) {
  const existing = lstatOrNull(tmp);
  if (existing !== null) {
    rmSync(tmp, { recursive: true, force: true });
  }
}

let committed = false;
try {
  // Drop any stale config before replacing the helper so a failed stage can
  // never leave a config pointing at a different helper binary.
  rmSync(configPath, { force: true });
  copyFileSync(nodeMbtSrc, helperTmp);
  chmodSync(helperTmp, 0o755);

  const tmpStat = lstatOrNull(helperTmp);
  if (tmpStat === null || tmpStat.isSymbolicLink() || !tmpStat.isFile()) {
    throw new Error(`Refusing non-regular staged helper temp file: ${helperTmp}`);
  }
  const tmpInfo = sha256File(helperTmp);
  if (tmpInfo.sha256 !== srcInfo.sha256 || tmpInfo.bytes !== srcInfo.bytes) {
    throw new Error(
      `Staged helper hash/size verification failed after copy: src=${srcInfo.sha256}/${srcInfo.bytes}, tmp=${tmpInfo.sha256}/${tmpInfo.bytes}`,
    );
  }
  renameSync(helperTmp, helperDst);

  const dstStat = lstatOrNull(helperDst);
  if (dstStat === null || dstStat.isSymbolicLink() || !dstStat.isFile()) {
    throw new Error(`Staged helper is not a regular file after rename: ${helperDst}`);
  }
  const dstInfo = sha256File(helperDst);
  if (dstInfo.sha256 !== srcInfo.sha256 || dstInfo.bytes !== srcInfo.bytes) {
    throw new Error(
      `Staged helper hash/size verification failed after rename: src=${srcInfo.sha256}/${srcInfo.bytes}, dst=${dstInfo.sha256}/${dstInfo.bytes}`,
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
  writeFileSync(configTmp, JSON.stringify(config, null, 2) + '\n', { mode: 0o644 });
  renameSync(configTmp, configPath);
  committed = true;

  const finalCfg = lstatOrNull(configPath);
  if (finalCfg === null || finalCfg.isSymbolicLink() || !finalCfg.isFile()) {
    throw new Error(`Child runtime config is not a regular file after rename: ${configPath}`);
  }

  console.log(JSON.stringify({
    stagedHelper: helperDst,
    helperBytes: dstInfo.bytes,
    helperSha256,
    configPath,
    prependArgs: config.prependArgs,
    matchEntrySuffixes: config.matchEntrySuffixes,
  }, null, 2));
} catch (e) {
  rmSync(helperTmp, { force: true });
  rmSync(configTmp, { force: true });
  if (!committed) {
    // Only remove the helper/config pair when this invocation failed before
    // publishing a consistent pair; never leave a half-written staging.
    rmSync(helperDst, { force: true });
    rmSync(configPath, { force: true });
  }
  throw e;
}
