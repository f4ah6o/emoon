import test from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import {
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  statSync,
  symlinkSync,
  writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const STAGE_SCRIPT = fileURLToPath(new URL('./stage_child_runtime.mjs', import.meta.url));

function makeTempFixture(t, label = 'stage-child-') {
  const root = mkdtempSync(join(tmpdir(), label));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const srcBin = join(root, 'node-mbt-normal');
  const payload = Buffer.from('#!/bin/sh\necho ok\n', 'utf8');
  writeFileSync(srcBin, payload, { mode: 0o755 });
  const sha256 = createHash('sha256').update(payload).digest('hex');
  return { root, srcBin, sha256, bytes: payload.length };
}

test('stages verified helper and config in path with spaces and Japanese characters', t => {
  const { root, srcBin, sha256, bytes } = makeTempFixture(t);
  const stagedDir = join(root, '配布 スペース 日本語');
  mkdirSync(stagedDir, { recursive: true });
  const out = execFileSync(
    process.execPath,
    [
      STAGE_SCRIPT,
      '--staged-dir', stagedDir,
      '--node-mbt', srcBin,
      '--expected-sha256', sha256,
      '--expected-bytes', String(bytes),
    ],
    { encoding: 'utf8' },
  );
  const summary = JSON.parse(out);
  assert.equal(summary.helperSha256, sha256);
  assert.equal(summary.helperBytes, bytes);

  const helperDst = join(stagedDir, 'resources/runtime/node-mbt');
  const cfgPath = join(stagedDir, 'resources/emoon-child-runtime.json');
  assert.equal(existsSync(helperDst), true);
  assert.equal((statSync(helperDst).mode & 0o111) !== 0, true);
  const cfg = JSON.parse(readFileSync(cfgPath, 'utf8'));
  assert.equal(cfg.schema, 1);
  assert.equal(cfg.helper, 'runtime/node-mbt');
  assert.equal(cfg.helperSha256, sha256);
  assert.deepEqual(cfg.prependArgs, ['--node-mbt-compat=dsh']);
  assert.equal(cfg.failClosed, true);
  assert.deepEqual(cfg.matchEntrySuffixes, [
    '/dsh-desktop-host/lib/index.js',
    '/desktop-host/lib/index.js',
  ]);
});

test('rejects mismatched --expected-sha256 without writing helper or config', t => {
  const { root, srcBin } = makeTempFixture(t);
  const stagedDir = join(root, 'staged');
  mkdirSync(stagedDir, { recursive: true });
  const res = spawnSync(
    process.execPath,
    [
      STAGE_SCRIPT,
      '--staged-dir', stagedDir,
      '--node-mbt', srcBin,
      '--expected-sha256', '0'.repeat(64),
    ],
    { encoding: 'utf8' },
  );
  assert.notEqual(res.status, 0);
  assert.match(res.stderr, /SHA-256 mismatch/);
  assert.equal(existsSync(join(stagedDir, 'resources/runtime/node-mbt')), false);
  assert.equal(existsSync(join(stagedDir, 'resources/emoon-child-runtime.json')), false);
});

test('rejects mismatched --expected-bytes without writing helper or config', t => {
  const { root, srcBin, bytes } = makeTempFixture(t);
  const stagedDir = join(root, 'staged');
  mkdirSync(stagedDir, { recursive: true });
  const res = spawnSync(
    process.execPath,
    [
      STAGE_SCRIPT,
      '--staged-dir', stagedDir,
      '--node-mbt', srcBin,
      '--expected-bytes', String(bytes + 1),
    ],
    { encoding: 'utf8' },
  );
  assert.notEqual(res.status, 0);
  assert.match(res.stderr, /byte size mismatch/);
  assert.equal(existsSync(join(stagedDir, 'resources/runtime/node-mbt')), false);
  assert.equal(existsSync(join(stagedDir, 'resources/emoon-child-runtime.json')), false);
});

test('rejects symlinked --node-mbt and empty file', t => {
  const { root, srcBin } = makeTempFixture(t);
  const stagedDir = join(root, 'staged');
  const linkPath = join(root, 'node-mbt-link');
  const emptyPath = join(root, 'empty-bin');
  mkdirSync(stagedDir, { recursive: true });
  symlinkSync(srcBin, linkPath);
  writeFileSync(emptyPath, '');

  const linkRes = spawnSync(
    process.execPath,
    [STAGE_SCRIPT, '--staged-dir', stagedDir, '--node-mbt', linkPath],
    { encoding: 'utf8' },
  );
  assert.notEqual(linkRes.status, 0);
  assert.match(linkRes.stderr, /non-symlink/);

  const emptyRes = spawnSync(
    process.execPath,
    [STAGE_SCRIPT, '--staged-dir', stagedDir, '--node-mbt', emptyPath],
    { encoding: 'utf8' },
  );
  assert.notEqual(emptyRes.status, 0);
  assert.match(emptyRes.stderr, /empty file/);

  assert.equal(existsSync(join(stagedDir, 'resources/runtime/node-mbt')), false);
  assert.equal(existsSync(join(stagedDir, 'resources/emoon-child-runtime.json')), false);
});

test('rejects symlinked destination directories/files and never writes outside staged tree', t => {
  const { root, srcBin, sha256, bytes } = makeTempFixture(t);
  const stagedDir = join(root, 'staged');
  const outsideDir = join(root, 'outside');
  mkdirSync(stagedDir, { recursive: true });
  mkdirSync(outsideDir, { recursive: true });

  // 1. resources symlink pointing outside the staged tree
  symlinkSync(outsideDir, join(stagedDir, 'resources'));
  const dirRes = spawnSync(
    process.execPath,
    [STAGE_SCRIPT, '--staged-dir', stagedDir, '--node-mbt', srcBin, '--expected-sha256', sha256],
    { encoding: 'utf8' },
  );
  assert.notEqual(dirRes.status, 0);
  assert.match(dirRes.stderr, /symlinked destination directory/);
  assert.equal(existsSync(join(outsideDir, 'runtime/node-mbt')), false);
  assert.equal(existsSync(join(outsideDir, 'emoon-child-runtime.json')), false);
  rmSync(join(stagedDir, 'resources'), { force: true });

  // 2. helper destination symlink pointing to an existing file
  mkdirSync(join(stagedDir, 'resources/runtime'), { recursive: true });
  const outsideFile = join(outsideDir, 'victim');
  writeFileSync(outsideFile, 'keep');
  symlinkSync(outsideFile, join(stagedDir, 'resources/runtime/node-mbt'));
  const helperRes = spawnSync(
    process.execPath,
    [STAGE_SCRIPT, '--staged-dir', stagedDir, '--node-mbt', srcBin, '--expected-sha256', sha256],
    { encoding: 'utf8' },
  );
  assert.notEqual(helperRes.status, 0);
  assert.match(helperRes.stderr, /symlinked destination for staged helper/);
  assert.equal(readFileSync(outsideFile, 'utf8'), 'keep');
  assert.equal(existsSync(join(stagedDir, 'resources/emoon-child-runtime.json')), false);
  rmSync(join(stagedDir, 'resources/runtime/node-mbt'), { force: true });

  // 3. config destination symlink pointing to an existing file
  const outsideConfig = join(outsideDir, 'victim-config');
  writeFileSync(outsideConfig, 'keep-config');
  symlinkSync(outsideConfig, join(stagedDir, 'resources/emoon-child-runtime.json'));
  const cfgRes = spawnSync(
    process.execPath,
    [STAGE_SCRIPT, '--staged-dir', stagedDir, '--node-mbt', srcBin, '--expected-sha256', sha256],
    { encoding: 'utf8' },
  );
  assert.notEqual(cfgRes.status, 0);
  assert.match(cfgRes.stderr, /symlinked destination for child runtime config/);
  assert.equal(readFileSync(outsideConfig, 'utf8'), 'keep-config');
  assert.equal(existsSync(join(stagedDir, 'resources/runtime/node-mbt')), false);
});

test('re-staging replaces helper and config atomically with the new binary identity', t => {
  const { root, srcBin, sha256, bytes } = makeTempFixture(t);
  const stagedDir = join(root, 'staged');
  mkdirSync(stagedDir, { recursive: true });
  const first = spawnSync(
    process.execPath,
    [STAGE_SCRIPT, '--staged-dir', stagedDir, '--node-mbt', srcBin, '--expected-sha256', sha256, '--expected-bytes', String(bytes)],
    { encoding: 'utf8' },
  );
  assert.equal(first.status, 0, first.stderr);

  const secondBin = join(root, 'node-mbt-normal-v2');
  const payload = Buffer.from('#!/bin/sh\necho v2\n', 'utf8');
  writeFileSync(secondBin, payload, { mode: 0o755 });
  const secondSha = createHash('sha256').update(payload).digest('hex');
  const second = spawnSync(
    process.execPath,
    [STAGE_SCRIPT, '--staged-dir', stagedDir, '--node-mbt', secondBin, '--expected-sha256', secondSha, '--expected-bytes', String(payload.length)],
    { encoding: 'utf8' },
  );
  assert.equal(second.status, 0, second.stderr);
  const helperDst = join(stagedDir, 'resources/runtime/node-mbt');
  assert.deepEqual(readFileSync(helperDst), payload);
  const cfg = JSON.parse(readFileSync(join(stagedDir, 'resources/emoon-child-runtime.json'), 'utf8'));
  assert.equal(cfg.helperSha256, secondSha);
  assert.equal(readFileSync(join(stagedDir, 'resources/runtime/node-mbt')).length, payload.length);
});

test('rejects non-integer --expected-bytes spellings', t => {
  const { root, srcBin } = makeTempFixture(t);
  const stagedDir = join(root, 'staged');
  mkdirSync(stagedDir, { recursive: true });
  for (const bad of ['1e3', '0', '-1', '12.5', ' 12']) {
    const res = spawnSync(
      process.execPath,
      [STAGE_SCRIPT, '--staged-dir', stagedDir, '--node-mbt', srcBin, `--expected-bytes=${bad}`],
      { encoding: 'utf8' },
    );
    assert.notEqual(res.status, 0, `expected reject for --expected-bytes=${JSON.stringify(bad)}`);
    assert.match(res.stderr, /Invalid --expected-bytes/);
  }
  assert.equal(existsSync(join(stagedDir, 'resources/runtime/node-mbt')), false);
  assert.equal(existsSync(join(stagedDir, 'resources/emoon-child-runtime.json')), false);
});
