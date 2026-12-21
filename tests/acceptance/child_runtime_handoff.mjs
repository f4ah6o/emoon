#!/usr/bin/env node
// Acceptance test for generic opt-in child-runtime handoff:
// 1. Non-selected entries (-e, -p, non-matching script) stay on embedded libnode.
// 2. Selected entry matching matchEntrySuffixes execs the verified helper in-place,
//    preserving prependArgs ordering, empty-string args, IPC channel, and node.mbt runtime identity.
// 3. Tampered SHA-256 or missing helper fails closed (exit 127) without libnode fallback.
// 4. Out-of-config mandatory handoff expectation (EMOON_REQUIRE_CHILD_RUNTIME_HANDOFF)
//    fails closed (exit 127) on missing config or mismatched target while keeping non-target on libnode.
import assert from 'node:assert/strict';
import { spawn, spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { once } from 'node:events';
import { chmodSync, copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';

const emoonBin = resolve(process.argv[2]);
const helperSrc = resolve(process.argv[3]);
const prependArg = process.argv[4] || '--node-mbt-compat=dsh';

const work = mkdtempSync(join(tmpdir(), 'emoon-child-rt-test-'));
try {
  const resources = join(work, 'resources');
  const runtimeDir = join(resources, 'runtime');
  const selectedDir = join(work, 'app/desktop-host/lib');
  const otherDir = join(work, 'app/other/lib');
  mkdirSync(runtimeDir, { recursive: true });
  mkdirSync(selectedDir, { recursive: true });
  mkdirSync(otherDir, { recursive: true });
  writeFileSync(join(work, 'app/package.json'), JSON.stringify({ type: 'module' }));

  const helperDst = join(runtimeDir, 'helper-bin');
  copyFileSync(helperSrc, helperDst);
  chmodSync(helperDst, 0o755);
  const helperSha256 = createHash('sha256').update(readFileSync(helperDst)).digest('hex');

  const cfgPath = join(resources, 'emoon-child-runtime.json');
  const writeCfg = overrides => writeFileSync(cfgPath, JSON.stringify({
    schema: 1,
    helper: 'runtime/helper-bin',
    helperSha256,
    prependArgs: [prependArg],
    matchEntrySuffixes: ['/desktop-host/lib/index.js'],
    failClosed: true,
    ...overrides,
  }, null, 2));
  writeCfg({});

  const selectedScript = join(selectedDir, 'index.js');
  const otherScript = join(otherDir, 'index.js');
  const probeScript = `
    import { readlinkSync, writeFileSync } from 'node:fs';
    if (process.env.EMOON_TEST_MARKER_FILE) {
      writeFileSync(process.env.EMOON_TEST_MARKER_FILE, String(process.pid));
    }
    const info = {
      pid: process.pid,
      exe: readlinkSync('/proc/self/exe'),
      argv: process.argv.slice(2),
      execArgv: process.execArgv,
      hasNodeMbt: Boolean(process.versions && process.versions.node_mbt),
      nodeMbtVersion: process.versions ? process.versions.node_mbt || null : null,
      nodeVersion: process.version,
    };
    if (typeof process.send === 'function') {
      process.send({ type: 'probe', info });
      process.once('message', msg => {
        if (msg && msg.type === 'ack') process.exit(0);
      });
    } else {
      console.log(JSON.stringify(info));
    }
  `;
  writeFileSync(selectedScript, probeScript);
  writeFileSync(otherScript, probeScript);

  const baseEnv = {
    PATH: '/nonexistent',
    ELECTRON_RUN_AS_NODE: '1',
    EMOON_CHILD_RUNTIME_CONFIG: cfgPath,
  };

  // 1a. Positive non-selected -p / --print / --eval= stay on embedded libnode even if target script follows
  for (const flagArgs of [
    ['-p', 'process.versions.node_mbt ? "mbt" : "libnode"'],
    ['-p', 'process.versions.node_mbt ? "mbt" : "libnode"', selectedScript],
    ['--print', 'process.versions.node_mbt ? "mbt" : "libnode"', selectedScript],
    ['--eval=console.log(process.versions.node_mbt ? "mbt" : "libnode")', selectedScript],
  ]) {
    const evalRes = spawnSync(emoonBin, flagArgs, {
      env: baseEnv, encoding: 'utf8', timeout: 10000,
    });
    assert.equal(evalRes.status, 0, `flagArgs=${JSON.stringify(flagArgs)} stderr=${evalRes.stderr}`);
    assert.equal(evalRes.stdout.trim(), 'libnode');
  }

  // 1b. Node 24/26 parity: `--print=expr` is parsed as boolean `-p`, so the following
  //     script path is evaluated as JS (SyntaxError, exit 1) rather than executed or handed off.
  const markerPath = join(work, 'print-eq-marker.txt');
  const printEqArgs = ['--print=process.versions.node_mbt ? "mbt" : "libnode"', selectedScript];
  const stockPrintEq = spawnSync(process.execPath, printEqArgs, {
    env: { ...baseEnv, EMOON_TEST_MARKER_FILE: markerPath },
    encoding: 'utf8',
    timeout: 10000,
  });
  const emoonPrintEq = spawnSync(emoonBin, printEqArgs, {
    env: { ...baseEnv, EMOON_TEST_MARKER_FILE: markerPath },
    encoding: 'utf8',
    timeout: 10000,
  });
  assert.equal(
    emoonPrintEq.status,
    stockPrintEq.status,
    `--print= exit parity mismatch: emoon=${emoonPrintEq.status} stock=${stockPrintEq.status}\nemoon stderr=${emoonPrintEq.stderr}\nstock stderr=${stockPrintEq.stderr}`,
  );
  assert.notEqual(emoonPrintEq.status, 0, '--print= with script path must fail like stock Node');
  assert.match(emoonPrintEq.stderr, /SyntaxError/i);
  assert.equal(existsSync(markerPath), false, '--print= must not execute or hand off selectedScript');

  // 2. Non-selected script stays on embedded libnode
  const otherRes = spawnSync(emoonBin, [otherScript, 'arg1', ''], {
    env: baseEnv, encoding: 'utf8', timeout: 10000,
  });
  assert.equal(otherRes.status, 0, otherRes.stderr);
  const otherInfo = JSON.parse(otherRes.stdout);
  assert.equal(otherInfo.hasNodeMbt, false);
  assert.equal(otherInfo.exe, emoonBin);

  // 3. Selected script hands off via execv to verified helper, preserving empty arg + IPC + node.mbt identity
  const child = spawn(emoonBin, ['--expose-internals', '--max-old-space-size', '256', '--', selectedScript, 'first', '', '日本語'], {
    env: {
      ...baseEnv,
      EMOON_REQUIRE_CHILD_RUNTIME_HANDOFF: '/desktop-host/lib/index.js',
    },
    stdio: ['ignore', 'pipe', 'pipe', 'ipc'],
    timeout: 15000,
  });
  let probeMsg = null;
  let childErr = '';
  child.stderr.on('data', d => { childErr += d.toString('utf8'); });
  child.on('message', msg => {
    if (msg && msg.type === 'probe') {
      probeMsg = msg.info;
      child.send({ type: 'ack' });
    }
  });
  const [code, signal] = await once(child, 'close');
  assert.equal(signal, null);
  assert.equal(code, 0, childErr);
  assert.ok(probeMsg, 'missing IPC probe message from handed-off child');
  assert.equal(probeMsg.pid, child.pid, 'handoff must execv in-place (same PID)');
  assert.equal(probeMsg.exe, helperDst, '/proc/self/exe must be the verified helper');
  assert.equal(probeMsg.hasNodeMbt, true, 'handed-off child must identify as node.mbt');
  assert.deepEqual(probeMsg.argv, ['first', '', '日本語'], 'empty-string and Unicode args must be preserved');

  // 4. Fail-closed on SHA-256 mismatch (never falls back to libnode)
  writeCfg({ helperSha256: '0'.repeat(64) });
  const tamperRes = spawnSync(emoonBin, ['--expose-internals', selectedScript], {
    env: baseEnv, encoding: 'utf8', timeout: 10000,
  });
  assert.equal(tamperRes.status, 127, `expected fail-closed exit 127, got ${tamperRes.status}`);
  assert.match(tamperRes.stdout + tamperRes.stderr, /fail-closed/i);

  // 5. Fail-closed on missing helper
  writeCfg({ helper: 'runtime/does-not-exist', helperSha256 });
  const missingRes = spawnSync(emoonBin, ['--expose-internals', selectedScript], {
    env: baseEnv, encoding: 'utf8', timeout: 10000,
  });
  assert.equal(missingRes.status, 127, `expected fail-closed exit 127, got ${missingRes.status}`);
  assert.match(missingRes.stdout + missingRes.stderr, /fail-closed/i);

  // 6. Out-of-config mandatory handoff: missing config fails closed (exit 127) for required target,
  //    while non-target script still runs on embedded libnode.
  const noCfgEnv = {
    PATH: '/nonexistent',
    ELECTRON_RUN_AS_NODE: '1',
    EMOON_REQUIRE_CHILD_RUNTIME_HANDOFF: '/desktop-host/lib/index.js',
  };
  const missingCfgRes = spawnSync(emoonBin, ['--expose-internals', selectedScript], {
    env: noCfgEnv, encoding: 'utf8', timeout: 10000,
  });
  assert.equal(missingCfgRes.status, 127, `expected fail-closed exit 127 on missing config, got ${missingCfgRes.status}`);
  assert.match(missingCfgRes.stdout + missingCfgRes.stderr, /fail-closed/i);

  const nonTargetRes = spawnSync(emoonBin, [otherScript, 'ok'], {
    env: noCfgEnv, encoding: 'utf8', timeout: 10000,
  });
  assert.equal(nonTargetRes.status, 0, nonTargetRes.stderr);
  assert.equal(JSON.parse(nonTargetRes.stdout).hasNodeMbt, false);

  // 7. Out-of-config mandatory handoff: config target mismatch fails closed (exit 127).
  writeCfg({ matchEntrySuffixes: ['/unrelated/entry.js'] });
  const mismatchRes = spawnSync(emoonBin, ['--expose-internals', selectedScript], {
    env: {
      ...baseEnv,
      EMOON_REQUIRE_CHILD_RUNTIME_HANDOFF: '/desktop-host/lib/index.js',
    },
    encoding: 'utf8', timeout: 10000,
  });
  assert.equal(mismatchRes.status, 127, `expected fail-closed exit 127 on target mismatch, got ${mismatchRes.status}`);
  assert.match(mismatchRes.stdout + mismatchRes.stderr, /fail-closed/i);

  console.log('Child runtime handoff acceptance PASS:', JSON.stringify({
    helperExe: probeMsg.exe,
    hasNodeMbt: probeMsg.hasNodeMbt,
    nodeMbtVersion: probeMsg.nodeMbtVersion,
    argvPreserved: probeMsg.argv,
  }));
} finally {
  rmSync(work, { recursive: true, force: true });
}
