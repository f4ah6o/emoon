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

  const timings = {};
  const runStep = (label, args, env, timeoutMs) => {
    const t0 = Date.now();
    const res = spawnSync(packedBin, args, {
      env,
      encoding: 'utf8',
      timeout: timeoutMs,
    });
    const elapsedMs = Date.now() - t0;
    timings[label] = elapsedMs;
    const diag = {
      label,
      elapsedMs,
      status: res.status,
      signal: res.signal,
      error: res.error ? `${res.error.code || 'ERR'}: ${res.error.message}` : null,
      stdoutTail: (res.stdout || '').slice(-400),
      stderrTail: (res.stderr || '').slice(-400),
    };
    console.error('PACKED_NEG_STEP', JSON.stringify(diag));
    return { res, diag };
  };

  // 1. -p always stays on embedded libnode
  const { res: evalRes, diag: evalDiag } = runStep('eval-libnode', ['-p', '2 ** 10'], cleanEnv, 30000);
  assert.equal(evalRes.status, 0, JSON.stringify(evalDiag));
  assert.equal(evalRes.stdout.trim(), '1024');

  // 2. Non-target script always stays on embedded libnode (must not trigger 408MB cold unpack)
  const { res: otherRes, diag: otherDiag } = runStep('non-target-libnode', [otherScript], cleanEnv, 30000);
  assert.equal(otherRes.status, 0, JSON.stringify(otherDiag));
  const otherInfo = JSON.parse(otherRes.stdout.trim());
  assert.ok(!otherInfo.exe.endsWith('/runtime/node-mbt'), `non-target should stay on libnode: ${otherRes.stdout}`);

  if (mode === 'required') {
    // 3a. Missing config (EMOON_CHILD_RUNTIME_CONFIG points to nonexistent path) -> fail closed (127)
    const { res: missingCfg, diag: missingDiag } = runStep(
      'missing-config',
      ['--expose-internals', hostScript],
      { ...cleanEnv, EMOON_CHILD_RUNTIME_CONFIG: join(work, 'does-not-exist.json') },
      30000,
    );
    assert.equal(missingCfg.status, 127, JSON.stringify(missingDiag));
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
    const { res: mismatchRes, diag: mismatchDiag } = runStep(
      'target-mismatch',
      ['--expose-internals', hostScript],
      { ...cleanEnv, EMOON_CHILD_RUNTIME_CONFIG: mismatchCfgPath },
      30000,
    );
    assert.equal(mismatchRes.status, 127, JSON.stringify(mismatchDiag));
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
    const { res: badShaRes, diag: badShaDiag } = runStep(
      'helper-sha-mismatch',
      ['--expose-internals', hostScript],
      { ...cleanEnv, EMOON_CHILD_RUNTIME_CONFIG: badShaCfgPath },
      30000,
    );
    assert.equal(badShaRes.status, 127, JSON.stringify(badShaDiag));
    assert.match(badShaRes.stdout + badShaRes.stderr, /fail-closed/i);

    // 3d. Clean-env target script hands off directly to bundled node-mbt helper (cold unpack + warm cache)
    const { res: cleanHostRes, diag: cleanHostDiag } = runStep('clean-handoff-cold', [hostScript], cleanEnv, 120000);
    assert.equal(cleanHostRes.status, 0, JSON.stringify(cleanHostDiag));
    const hostInfo = JSON.parse(cleanHostRes.stdout.trim());
    const observedPath = hostInfo.exe || hostInfo.execPath || hostInfo.argv0 || '';
    assert.ok(observedPath.endsWith('/runtime/node-mbt'), `expected node-mbt helper, got ${cleanHostRes.stdout}`);

    const { res: warmHostRes, diag: warmHostDiag } = runStep('clean-handoff-warm', [hostScript], cleanEnv, 30000);
    assert.equal(warmHostRes.status, 0, JSON.stringify(warmHostDiag));

    console.log(JSON.stringify({
      ok: true,
      mode: 'required',
      binary: packedBin,
      timingsMs: timings,
      checks: {
        evalLibnode: true,
        nonTargetLibnode: true,
        missingConfigExit: missingCfg.status,
        targetMismatchExit: mismatchRes.status,
        helperShaMismatchExit: badShaRes.status,
        cleanEnvHandoffToNodeMbt: true,
        warmHandoffToNodeMbt: true,
      },
    }));
  } else {
    // Config A / C: target script runs normally on embedded libnode (without triggering cold unpack)
    const { res: hostRes, diag: hostDiag } = runStep('host-libnode', [hostScript], cleanEnv, 30000);
    assert.equal(hostRes.status, 0, JSON.stringify(hostDiag));
    const hostInfo = JSON.parse(hostRes.stdout.trim());
    assert.ok(!hostInfo.exe.endsWith('/runtime/node-mbt'), `Config A/C should stay on libnode: ${hostRes.stdout}`);

    console.log(JSON.stringify({
      ok: true,
      mode: 'optional',
      binary: packedBin,
      timingsMs: timings,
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
