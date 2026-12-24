import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import {
  chmodSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  symlinkSync,
  writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { zstdCompressSync } from 'node:zlib';
import {
  parseEmoonPackV1,
  verifyPackedChildRuntime,
} from './verify_packed_child_runtime.mjs';

const SCRIPT = fileURLToPath(new URL('./verify_packed_child_runtime.mjs', import.meta.url));
const HOST_SUFFIXES = ['/dsh-desktop-host/lib/index.js', '/desktop-host/lib/index.js'];

function sha256(buf) {
  return createHash('sha256').update(buf).digest();
}

function buildV1Pack(files, runtime = Buffer.from('#!/bin/sh\necho runtime\n')) {
  const sorted = [...files].sort((a, b) => Buffer.compare(Buffer.from(a.path), Buffer.from(b.path)));
  let expectedOffset = 0;
  const chunks = [];
  const metas = [];
  for (const file of sorted) {
    const content = Buffer.isBuffer(file.content) ? file.content : Buffer.from(file.content, 'utf8');
    const compressed = zstdCompressSync(content);
    const sha = sha256(content);
    metas.push({
      path: Buffer.from(file.path, 'utf8'),
      executable: file.executable === true,
      size: content.length,
      offset: expectedOffset,
      length: compressed.length,
      sha,
    });
    chunks.push(compressed);
    expectedOffset += compressed.length;
  }
  const payload = Buffer.concat(chunks);
  const header = Buffer.alloc(24);
  header.write('EMOONMF1', 0, 'ascii');
  header.writeUInt32LE(1, 8);
  header.writeUInt32LE(0, 12);
  header.writeBigUInt64LE(BigInt(metas.length), 16);
  const entryParts = [];
  for (const m of metas) {
    const fixed = Buffer.alloc(64);
    fixed.writeUInt32LE(m.path.length, 0);
    fixed.writeUInt32LE(m.executable ? 1 : 0, 4);
    fixed.writeBigUInt64LE(BigInt(m.size), 8);
    fixed.writeBigUInt64LE(BigInt(m.offset), 16);
    fixed.writeBigUInt64LE(BigInt(m.length), 24);
    m.sha.copy(fixed, 32);
    entryParts.push(fixed, m.path);
  }
  const manifest = Buffer.concat([header, ...entryParts]);
  const footer = Buffer.alloc(160);
  footer.write('EMOONPCK', 0, 'ascii');
  footer.writeUInt32LE(1, 8);
  footer.writeUInt32LE(160, 12);
  footer.writeBigUInt64LE(BigInt(runtime.length), 16);
  footer.writeBigUInt64LE(BigInt(payload.length), 24);
  footer.writeBigUInt64LE(BigInt(runtime.length + payload.length), 32);
  footer.writeBigUInt64LE(BigInt(manifest.length), 40);
  sha256(payload).copy(footer, 48);
  sha256(manifest).copy(footer, 80);
  footer.writeBigUInt64LE(BigInt(metas.length), 112);
  footer.writeBigUInt64LE(0n, 120);
  sha256(footer.subarray(0, 128)).copy(footer, 128);
  return Buffer.concat([runtime, payload, manifest, footer]);
}

function childConfigBuffer(helperSha256, overrides = {}) {
  const cfg = {
    schema: 1,
    helper: 'runtime/node-mbt',
    helperSha256,
    prependArgs: ['--node-mbt-compat=dsh'],
    matchEntrySuffixes: HOST_SUFFIXES,
    failClosed: true,
    ...overrides,
  };
  return Buffer.from(JSON.stringify(cfg, null, 2) + '\n', 'utf8');
}

function helperBinary(label = 'helper') {
  return Buffer.from(`#!/bin/sh\necho ${label}\n`, 'utf8');
}

function makeConfigBFixture(overrides = {}) {
  const helper = overrides.helper ?? helperBinary();
  const helperSha = sha256(helper).toString('hex');
  const config = overrides.config ?? childConfigBuffer(helperSha);
  const files = [
    { path: 'resources/app/package.json', content: '{"name":"app"}\n' },
    { path: 'resources/emoon-child-runtime.json', content: config },
    { path: 'resources/runtime/node-mbt', content: helper, executable: overrides.helperExecutable ?? true },
    ...(overrides.extraFiles ?? []),
  ];
  return {
    data: buildV1Pack(files),
    helper,
    helperSha,
    helperBytes: helper.length,
    config,
  };
}

test('parseEmoonPackV1 authenticates a synthetic v1 container and returns sorted entries', () => {
  const fixture = makeConfigBFixture();
  const parsed = parseEmoonPackV1(fixture.data);
  assert.equal(parsed.ok, true, JSON.stringify(parsed.errors));
  assert.deepEqual(parsed.entries.map(e => e.path), [
    'resources/app/package.json',
    'resources/emoon-child-runtime.json',
    'resources/runtime/node-mbt',
  ]);
  const helperEntry = parsed.entries.find(e => e.path === 'resources/runtime/node-mbt');
  assert.equal(helperEntry.sha256, fixture.helperSha);
  assert.equal(helperEntry.size, fixture.helperBytes);
  assert.equal(helperEntry.executable, true);
});

test('config-b verifies embedded helper SHA-256/bytes and authenticated policy', () => {
  const fixture = makeConfigBFixture();
  const res = verifyPackedChildRuntime({
    data: fixture.data,
    mode: 'config-b',
    expectedSha256: fixture.helperSha,
    expectedBytes: fixture.helperBytes,
  });
  assert.equal(res.ok, true, JSON.stringify(res.errors));
  assert.equal(res.summary.helper.sha256, fixture.helperSha);
  assert.equal(res.summary.helper.bytes, fixture.helperBytes);
  assert.deepEqual(res.summary.config.prependArgs, ['--node-mbt-compat=dsh']);
  assert.deepEqual(res.summary.config.matchEntrySuffixes, HOST_SUFFIXES);
});

for (const [label, mutate] of [
  ['helper SHA mismatch', f => {
    const r = verifyPackedChildRuntime({
      data: f.data, mode: 'config-b', expectedSha256: '0'.repeat(64), expectedBytes: f.helperBytes,
    });
    assert.equal(r.ok, false);
    assert.ok(r.errors.some(e => e.includes('embedded helper SHA-256 mismatch')));
  }],
  ['helper bytes mismatch', f => {
    const r = verifyPackedChildRuntime({
      data: f.data, mode: 'config-b', expectedSha256: f.helperSha, expectedBytes: f.helperBytes + 1,
    });
    assert.equal(r.ok, false);
    assert.ok(r.errors.some(e => e.includes('embedded helper bytes mismatch')));
  }],
  ['missing expected pinning args', f => {
    const r = verifyPackedChildRuntime({ data: f.data, mode: 'config-b' });
    assert.equal(r.ok, false);
    assert.ok(r.errors.some(e => e.includes('requires --expected-sha256')));
    assert.ok(r.errors.some(e => e.includes('requires positive --expected-bytes')));
  }],
]) {
  test(`config-b rejects ${label}`, () => {
    mutate(makeConfigBFixture());
  });
}

test('config-b rejects non-executable helper flag, missing entries, and helper mixing', () => {
  const nonExec = makeConfigBFixture({ helperExecutable: false });
  const r1 = verifyPackedChildRuntime({
    data: nonExec.data, mode: 'config-b', expectedSha256: nonExec.helperSha, expectedBytes: nonExec.helperBytes,
  });
  assert.equal(r1.ok, false);
  assert.ok(r1.errors.some(e => e.includes('not marked executable')));

  const helper = helperBinary();
  const helperSha = sha256(helper).toString('hex');
  const missingHelper = buildV1Pack([
    { path: 'resources/emoon-child-runtime.json', content: childConfigBuffer(helperSha) },
  ]);
  const r2 = verifyPackedChildRuntime({
    data: missingHelper, mode: 'config-b', expectedSha256: helperSha, expectedBytes: helper.length,
  });
  assert.equal(r2.ok, false);
  assert.ok(r2.errors.some(e => e.includes('missing embedded helper entry')));

  const missingConfig = buildV1Pack([
    { path: 'resources/runtime/node-mbt', content: helper, executable: true },
  ]);
  const r3 = verifyPackedChildRuntime({
    data: missingConfig, mode: 'config-b', expectedSha256: helperSha, expectedBytes: helper.length,
  });
  assert.equal(r3.ok, false);
  assert.ok(r3.errors.some(e => e.includes('missing embedded policy entry')));

  const mixed = makeConfigBFixture({
    extraFiles: [{ path: 'resources/runtime/other-helper', content: 'extra' }],
  });
  const r4 = verifyPackedChildRuntime({
    data: mixed.data, mode: 'config-b', expectedSha256: mixed.helperSha, expectedBytes: mixed.helperBytes,
  });
  assert.equal(r4.ok, false);
  assert.ok(r4.errors.some(e => e.includes('unexpected helper/config entries')));
  assert.ok(r4.errors.some(e => e.includes('resources/runtime/other-helper')));
});

test('config-b rejects embedded policy contradictions', () => {
  const helper = helperBinary();
  const helperSha = sha256(helper).toString('hex');
  const cases = [
    ['policy helperSha mismatch', { helperSha256: 'a'.repeat(64) }, 'policy helperSha256 mismatch'],
    ['policy prependArgs missing compat flag', { prependArgs: [] }, 'prependArgs missing'],
    ['policy failClosed false', { failClosed: false }, 'failClosed must be true'],
    ['policy missing host suffix', { matchEntrySuffixes: ['/other/lib/index.js'] }, 'matchEntrySuffixes missing'],
    ['policy schema 2', { schema: 2 }, 'schema must be 1'],
  ];
  for (const [label, overrides, needle] of cases) {
    const config = childConfigBuffer(helperSha, overrides);
    const files = [
      { path: 'resources/emoon-child-runtime.json', content: config },
      { path: 'resources/runtime/node-mbt', content: helper, executable: true },
    ];
    const res = verifyPackedChildRuntime({
      data: buildV1Pack(files), mode: 'config-b', expectedSha256: helperSha, expectedBytes: helper.length,
    });
    assert.equal(res.ok, false, label);
    assert.ok(res.errors.some(e => e.includes(needle)), `${label}: ${JSON.stringify(res.errors)}`);
  }
});

test('config-a accepts a clean control pack and rejects injected helper/config entries', () => {
  const clean = buildV1Pack([
    { path: 'resources/app/package.json', content: '{"name":"app"}\n' },
    { path: 'resources/app/lib/main.js', content: 'console.log(1)\n' },
  ]);
  const okRes = verifyPackedChildRuntime({ data: clean, mode: 'config-a' });
  assert.equal(okRes.ok, true, JSON.stringify(okRes.errors));
  assert.deepEqual(okRes.summary.forbiddenEntries, []);

  const helper = helperBinary();
  const helperSha = sha256(helper).toString('hex');
  const cases = [
    [{ path: 'resources/emoon-child-runtime.json', content: childConfigBuffer(helperSha) }],
    [{ path: 'resources/runtime/node-mbt', content: helper, executable: true }],
    [{ path: 'resources/runtime/other', content: 'x' }],
    [{ path: 'nested/emoon-child-runtime.json', content: childConfigBuffer(helperSha) }],
    [{ path: 'alt/node-mbt', content: helper, executable: true }],
  ];
  for (const extra of cases) {
    const injected = buildV1Pack([
      { path: 'resources/app/package.json', content: '{"name":"app"}\n' },
      ...extra,
    ]);
    const res = verifyPackedChildRuntime({ data: injected, mode: 'config-a' });
    assert.equal(res.ok, false, extra[0].path);
    assert.ok(res.errors.some(e => e.includes('config-a control pack must not contain')));
  }
});

test('post-extract helper verification catches tampering, wrong bytes, and symlinks', t => {
  const fixture = makeConfigBFixture();
  const root = mkdtempSync(join(tmpdir(), 'child-runtime-extract-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const helperPath = join(root, 'node-mbt');
  writeFileSync(helperPath, fixture.helper, { mode: 0o755 });

  const okRes = verifyPackedChildRuntime({
    data: fixture.data,
    mode: 'config-b',
    expectedSha256: fixture.helperSha,
    expectedBytes: fixture.helperBytes,
    extractedHelperPath: helperPath,
  });
  assert.equal(okRes.ok, true, JSON.stringify(okRes.errors));
  assert.equal(okRes.summary.extractedHelper.sha256, fixture.helperSha);

  writeFileSync(helperPath, helperBinary('tampered'));
  const tampered = verifyPackedChildRuntime({
    data: fixture.data,
    mode: 'config-b',
    expectedSha256: fixture.helperSha,
    expectedBytes: fixture.helperBytes,
    extractedHelperPath: helperPath,
  });
  assert.equal(tampered.ok, false);
  assert.ok(tampered.errors.some(e => e.includes('extracted helper SHA-256 mismatch')));

  const goodLinkTarget = join(root, 'real-helper');
  chmodSync(helperPath, 0o755);
  writeFileSync(goodLinkTarget, fixture.helper, { mode: 0o755 });
  rmSync(helperPath);
  symlinkSync(goodLinkTarget, helperPath);
  const linked = verifyPackedChildRuntime({
    data: fixture.data,
    mode: 'config-b',
    expectedSha256: fixture.helperSha,
    expectedBytes: fixture.helperBytes,
    extractedHelperPath: helperPath,
  });
  assert.equal(linked.ok, false);
  assert.ok(linked.errors.some(e => e.includes('regular non-symlink file')));
});

test('rejects tampered footer/manifest/payload containers', () => {
  const fixture = makeConfigBFixture();
  const tamperedFooter = Buffer.from(fixture.data);
  tamperedFooter[tamperedFooter.length - 1] ^= 0xff;
  const r1 = verifyPackedChildRuntime({
    data: tamperedFooter, mode: 'config-b', expectedSha256: fixture.helperSha, expectedBytes: fixture.helperBytes,
  });
  assert.equal(r1.ok, false);
  assert.ok(r1.errors.some(e => e.includes('footer SHA-256 mismatch')));

  const tamperedPayload = Buffer.from(fixture.data);
  // Flip a byte in the first compressed frame payload.
  tamperedPayload[30] ^= 0xff;
  const r2 = verifyPackedChildRuntime({
    data: tamperedPayload, mode: 'config-b', expectedSha256: fixture.helperSha, expectedBytes: fixture.helperBytes,
  });
  assert.equal(r2.ok, false);
  assert.ok(r2.errors.some(e => e.includes('payload SHA-256 mismatch')));
});

test('CLI exits 0 for verified config-b and 1 for config-a helper injection', t => {
  const root = mkdtempSync(join(tmpdir(), 'child-runtime-cli-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const fixture = makeConfigBFixture();
  const binPath = join(root, 'dsh-b');
  writeFileSync(binPath, fixture.data, { mode: 0o755 });
  const ok = spawnSync(
    process.execPath,
    [
      SCRIPT,
      '--binary', binPath,
      '--mode', 'config-b',
      '--expected-sha256', fixture.helperSha,
      '--expected-bytes', String(fixture.helperBytes),
    ],
    { encoding: 'utf8' },
  );
  assert.equal(ok.status, 0, ok.stderr + ok.stdout);
  const okJson = JSON.parse(ok.stdout);
  assert.equal(okJson.ok, true);
  assert.equal(okJson.summary.helper.sha256, fixture.helperSha);

  const injectedPath = join(root, 'dsh-a-injected');
  const helper = helperBinary();
  writeFileSync(injectedPath, buildV1Pack([
    { path: 'resources/runtime/node-mbt', content: helper, executable: true },
  ]), { mode: 0o755 });
  const bad = spawnSync(
    process.execPath,
    [SCRIPT, '--binary', injectedPath, '--mode', 'config-a'],
    { encoding: 'utf8' },
  );
  assert.equal(bad.status, 1);
  const badJson = JSON.parse(bad.stdout);
  assert.equal(badJson.ok, false);
  assert.ok(badJson.errors.some(e => e.includes('config-a control pack must not contain')));
});

test('CLI accepts --expect-prepend-arg=--node-mbt-compat=dsh (space form is ambiguous in util.parseArgs)', t => {
  const root = mkdtempSync(join(tmpdir(), 'child-runtime-cli-prepend-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const fixture = makeConfigBFixture();
  const binPath = join(root, 'dsh-b');
  writeFileSync(binPath, fixture.data, { mode: 0o755 });
  const baseArgs = [
    SCRIPT,
    '--binary', binPath,
    '--mode', 'config-b',
    '--expected-sha256', fixture.helperSha,
    '--expected-bytes', String(fixture.helperBytes),
  ];
  const ok = spawnSync(
    process.execPath,
    [...baseArgs, '--expect-prepend-arg=--node-mbt-compat=dsh'],
    { encoding: 'utf8' },
  );
  assert.equal(ok.status, 0, ok.stderr + ok.stdout);
  assert.equal(JSON.parse(ok.stdout).ok, true);

  // A separate value token beginning with "--" is rejected by Node's
  // parseArgs as an ambiguous option value; callers must use the equals form.
  const spaceForm = spawnSync(
    process.execPath,
    [...baseArgs, '--expect-prepend-arg', '--node-mbt-compat=dsh'],
    { encoding: 'utf8' },
  );
  assert.notEqual(spaceForm.status, 0);
  assert.match(spaceForm.stderr, /ERR_PARSE_ARGS_INVALID_OPTION_VALUE|ambiguous/);
});
