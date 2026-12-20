#!/usr/bin/env node
// Acceptance & negative tests for packed single-file binary child-runtime policy.
// Verifies that packed B/D binaries enforce mandatory handoff for configured
// targets purely from their authenticated embedded manifest — WITHOUT relying
// on EMOON_REQUIRE_CHILD_RUNTIME_HANDOFF or a removable on-disk config file —
// while A/C binaries and non-target children retain normal embedded libnode launch.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { parseArgs } from 'node:util';

const { values } = parseArgs({
  options: {
    binary: { type: 'string' },
    mode: { type: 'string', default: 'required' }, // 'required' (B/D) | 'optional' (A/C)
  },
});

if (!values.binary) {
  console.error('Usage: packed_child_runtime_negative.mjs --binary <packed-dsh> --mode <required|optional>');
  process.exit(2);
}

const packedBin = resolve(values.binary);
const mode = values.mode;
const work = mkdtempSync(join(tmpdir(), 'emoon-packed-neg-'));

try {
  const home = join(work, 'home');
  const cache = join(work, 'cache');
  const hostDir = join(work, 'app/dsh-desktop-host/lib');
  const otherDir = join(work, 'app/other/lib');
  mkdirSync(home, { recursive: true });
  mkdirSync(cache, { recursive: true });
  mkdirSync(hostDir, { recursive: true });
  mkdirSync(otherDir, { recursive: true });
  writeFileSync(join(work, 'app/package.json'), JSON.stringify({ type: 'module' }));

  const probe = [
    "import { readlinkSync } from 'node:fs';",
    'let exe = "";',
    'try { exe = readlinkSync("/proc/self/exe"); } catch {}',
    'console.log(JSON.stringify({ exe, execPath: process.execPath, argv0: process.argv[0] }));',
    '',
  ].join('\n');
  const hostScript = join(hostDir, 'index.js');
  const otherScript = join(otherDir, 'index.js');
  writeFileSync(hostScript, probe);
  writeFileSync(otherScript, probe);

  // Clean environment: NO EMOON_REQUIRE_CHILD_RUNTIME_HANDOFF!
  const cleanEnv = {
    PATH: '/nonexistent',
    LANG: 'C.UTF-8',
    TZ: 'UTC',
    HOME: home,
    XDG_CACHE_HOME: cache,
    ELECTRON_RUN_AS_NODE: '1',
  };

  // 1. -p always stays on embedded libnode
  const evalRes = spawnSync(packedBin, ['-p', '2 ** 10'], {
    env: cleanEnv, encoding: 'utf8', timeout: 30000,
  });
  assert.equal(evalRes.status, 0, evalRes.stderr);
  assert.equal(evalRes.stdout.trim(), '1024');

  // 2. Non-target script always stays on embedded libnode
  const otherRes = spawnSync(packedBin, [otherScript], {
    env: cleanEnv, encoding: 'utf8', timeout: 30000,
  });
  assert.equal(otherRes.status, 0, otherRes.stderr);
  const otherInfo = JSON.parse(otherRes.stdout.trim());
  assert.ok(!otherInfo.exe.endsWith('/runtime/node-mbt'), `non-target should stay on libnode: ${otherRes.stdout}`);

  if (mode === 'required') {
    // 3a. Missing config (EMOON_CHILD_RUNTIME_CONFIG points to nonexistent path) -> fail closed (127)
    const missingCfg = spawnSync(packedBin, ['--expose-internals', hostScript], {
      env: { ...cleanEnv, EMOON_CHILD_RUNTIME_CONFIG: join(work, 'does-not-exist.json') },
      encoding: 'utf8', timeout: 30000,
    });
    assert.equal(missingCfg.status, 127, `expected 127 on missing config, got ${missingCfg.status}\n${missingCfg.stdout}\n${missingCfg.stderr}`);
    assert.match(missingCfg.stdout + missingCfg.stderr, /fail-closed/i);

    // 3b. Target mismatch config -> fail closed (127) even without EMOON_REQUIRE_CHILD_RUNTIME_HANDOFF
    const mismatchCfgPath = join(work, 'mismatch.json');
    writeFileSync(mismatchCfgPath, JSON.stringify({
      schema: 1,
      helper: 'runtime/node-mbt',
      helperSha256: 'a'.repeat(64),
      prependArgs: ['--node-mbt-compat=dsh'],
      matchEntrySuffixes: ['/unrelated/entry.js'],
    }));
    const mismatchRes = spawnSync(packedBin, ['--expose-internals', hostScript], {
      env: { ...cleanEnv, EMOON_CHILD_RUNTIME_CONFIG: mismatchCfgPath },
      encoding: 'utf8', timeout: 30000,
    });
    assert.equal(mismatchRes.status, 127, `expected 127 on target mismatch, got ${mismatchRes.status}\n${mismatchRes.stdout}\n${mismatchRes.stderr}`);
    assert.match(mismatchRes.stdout + mismatchRes.stderr, /fail-closed/i);

    // 3c. Helper SHA-256 mismatch config -> fail closed (127)
    const badShaCfgPath = join(work, 'bad-sha.json');
    writeFileSync(badShaCfgPath, JSON.stringify({
      schema: 1,
      helper: 'runtime/node-mbt',
      helperSha256: '0'.repeat(64),
      prependArgs: ['--node-mbt-compat=dsh'],
      matchEntrySuffixes: ['/dsh-desktop-host/lib/index.js'],
    }));
    const badShaRes = spawnSync(packedBin, ['--expose-internals', hostScript], {
      env: { ...cleanEnv, EMOON_CHILD_RUNTIME_CONFIG: badShaCfgPath },
      encoding: 'utf8', timeout: 30000,
    });
    assert.equal(badShaRes.status, 127, `expected 127 on helper SHA mismatch, got ${badShaRes.status}\n${badShaRes.stdout}\n${badShaRes.stderr}`);
    assert.match(badShaRes.stdout + badShaRes.stderr, /fail-closed/i);

    // 3d. Clean-env target script hands off directly to bundled node-mbt helper
    const cleanHostRes = spawnSync(packedBin, [hostScript], {
      env: cleanEnv, encoding: 'utf8', timeout: 60000,
    });
    assert.equal(cleanHostRes.status, 0, `expected 0 on clean-env handoff, got ${cleanHostRes.status}\n${cleanHostRes.stdout}\n${cleanHostRes.stderr}`);
    const hostInfo = JSON.parse(cleanHostRes.stdout.trim());
    const observedPath = hostInfo.exe || hostInfo.execPath || hostInfo.argv0 || '';
    assert.ok(observedPath.endsWith('/runtime/node-mbt'), `expected node-mbt helper, got ${cleanHostRes.stdout}`);

    console.log(JSON.stringify({
      ok: true,
      mode: 'required',
      binary: packedBin,
      checks: {
        evalLibnode: true,
        nonTargetLibnode: true,
        missingConfigExit: missingCfg.status,
        targetMismatchExit: mismatchRes.status,
        helperShaMismatchExit: badShaRes.status,
        cleanEnvHandoffToNodeMbt: true,
      },
    }));
  } else {
    // Config A / C: target script runs normally on embedded libnode
    const hostRes = spawnSync(packedBin, [hostScript], {
      env: cleanEnv, encoding: 'utf8', timeout: 30000,
    });
    assert.equal(hostRes.status, 0, hostRes.stderr);
    const hostInfo = JSON.parse(hostRes.stdout.trim());
    assert.ok(!hostInfo.exe.endsWith('/runtime/node-mbt'), `Config A/C should stay on libnode: ${hostRes.stdout}`);

    console.log(JSON.stringify({
      ok: true,
      mode: 'optional',
      binary: packedBin,
      checks: {
        evalLibnode: true,
        nonTargetLibnode: true,
        hostLibnode: true,
      },
    }));
  }
} finally {
  rmSync(work, { recursive: true, force: true });
}
