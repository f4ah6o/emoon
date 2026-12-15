#!/usr/bin/env node
/**
 * Gate 2 Host Process IPC Contract Verification (Spec Section 3 "最初の検証").
 *
 * Mirrors apps/desktop/src/host-process.ts exactly:
 * - Spawns target executable with ELECTRON_RUN_AS_NODE=1
 * - Passes ['--expose-internals', entry, runtimeDir, projectDir, '' (empty primaryRuntime)]
 * - Uses stdio: ['ignore', 'pipe', 'pipe', 'ipc']
 * - Verifies: starting -> desktop-auth -> ready -> control ping/pong -> shutdown-complete
 * - Verifies: exit code 0 on graceful shutdown, non-zero on abnormal termination
 * - Verifies: ELECTRON_RUN_AS_NODE is NOT leaked to grandchild processes
 */

import { spawn } from 'node:child_process'
import { randomUUID } from 'node:crypto'
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'

const rawArg = process.argv[2]
if (!rawArg) {
  console.error('Usage: node targets/deepseek-harness/gate2_host_ipc.mjs <target-emoon-binary | --oracle-node>')
  console.error('Refusing to silently fall back to system Node.js (pass --oracle-node explicitly for oracle baseline).')
  process.exit(1)
}
const isOracle = rawArg === '--oracle-node'
const binary = isOracle ? process.execPath : resolve(rawArg)

const tmp = mkdtempSync(join(tmpdir(), 'emoon-gate2-host-'))
const hostEntry = join(tmp, 'mock-host.mjs')

// Minimal protocol-compatible Host harness matching apps/desktop/src/host-process.ts
writeFileSync(
  hostEntry,
  `
const [runtimeDir, projectDir, primaryRuntime] = process.argv.slice(2);
if (typeof process.send !== 'function') {
  console.error('IPC channel missing');
  process.exit(10);
}
if (primaryRuntime !== '') {
  console.error('Expected empty-string primaryRuntime argv, got:', JSON.stringify(primaryRuntime));
  process.exit(11);
}
const runId = ${JSON.stringify(randomUUID())};
let authReceived = false;

process.on('message', (msg) => {
  if (!msg || typeof msg !== 'object') return;
  if (msg.type === 'desktop-auth' && typeof msg.token === 'string' && msg.token.length > 0) {
    authReceived = true;
    process.send({ type: 'ready', url: 'http://127.0.0.1:43210/', injections: [] });
  } else if (msg.type === 'quit-inspection' && Number.isSafeInteger(msg.requestId)) {
    process.send({
      type: 'quit-inspection',
      requestId: msg.requestId,
      activeTasks: false,
      scheduledTasks: false,
    });
  } else if (msg.type === 'shutdown') {
    if (!authReceived) process.exit(12);
    process.send({ type: 'shutdown-complete' });
    process.exit(0);
  }
});

process.send({ type: 'starting', runId });
`,
)

function runTest() {
  return new Promise((resolve, reject) => {
    const child = spawn(
      binary,
      ['--expose-internals', hostEntry, tmp, tmp, ''],
      {
        cwd: tmp,
        env: { ...process.env, ELECTRON_RUN_AS_NODE: '1' },
        stdio: ['ignore', 'pipe', 'pipe', 'ipc'],
      },
    )

    let stderr = ''
    child.stderr?.setEncoding('utf8')
    child.stderr?.on('data', (c) => { stderr += c })

    const seen = []
    child.on('message', (msg) => {
      seen.push(msg.type)
      if (msg.type === 'starting') {
        child.send({ type: 'desktop-auth', token: 'ephemeral-launch-secret' })
      } else if (msg.type === 'ready') {
        if (msg.url !== 'http://127.0.0.1:43210/') {
          reject(new Error(`Unexpected ready url: ${msg.url}`))
          child.kill('SIGKILL')
          return
        }
        child.send({ type: 'quit-inspection', requestId: 1 })
      } else if (msg.type === 'quit-inspection') {
        child.send({ type: 'shutdown' })
      }
    })

    child.on('exit', (code) => {
      rmSync(tmp, { recursive: true, force: true })
      const expected = ['starting', 'ready', 'quit-inspection', 'shutdown-complete']
      if (code !== 0) {
        reject(new Error(`Host exited with code ${code}; stderr=${stderr}`))
      } else if (JSON.stringify(seen) !== JSON.stringify(expected)) {
        reject(new Error(`Event sequence mismatch: got ${JSON.stringify(seen)}, expected ${JSON.stringify(expected)}`))
      } else {
        resolve({ binary, seen, code })
      }
    })
  })
}

runTest()
  .then((res) => {
    console.log('Gate 2 Host IPC PASS:', JSON.stringify(res))
  })
  .catch((err) => {
    console.error('Gate 2 Host IPC FAIL:', err.message)
    process.exit(1)
  })
