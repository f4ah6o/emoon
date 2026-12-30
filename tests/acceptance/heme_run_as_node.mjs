#!/usr/bin/env node
// Minimal acceptance test for ELECTRON_RUN_AS_NODE=1 on heme standalone
// (zero external Node on PATH).
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'

const args = process.argv.slice(2)
const binIdx = args.indexOf('--binary')
const binary = resolve(binIdx >= 0 ? args[binIdx + 1] : args[0])

function runNode(cliArgs, extraEnv = {}) {
  return spawnSync(binary, cliArgs, {
    env: { PATH: '/nonexistent', ELECTRON_RUN_AS_NODE: '1', ...extraEnv },
    encoding: 'utf8',
    timeout: 15000,
  })
}

// 1. --version
{
  const r = runNode(['-v'])
  assert.ifError(r.error)
  assert.equal(r.status, 0, r.stderr)
  assert.match(r.stdout.trim(), /^v\d+\.\d+\.\d+/)
}

// 2. -p expression
{
  const r = runNode(['-p', 'JSON.stringify({ ok: true, sum: 20 + 22 })'])
  assert.ifError(r.error)
  assert.equal(r.status, 0, r.stderr)
  assert.deepEqual(JSON.parse(r.stdout.trim()), { ok: true, sum: 42 })
}

// 3. -e non-zero exit code propagation
{
  const r = runNode(['-e', 'process.exit(7)'])
  assert.ifError(r.error)
  assert.equal(r.status, 7, `expected exit 7, got ${r.status}: ${r.stderr}`)
}

// 4. script execution with argv + timers
{
  const dir = mkdtempSync(join(tmpdir(), 'emoon-heme-cli-'))
  try {
    const script = join(dir, 'hello.cjs')
    writeFileSync(
      script,
      `setTimeout(() => {
        process.stdout.write(JSON.stringify({ args: process.argv.slice(2), marker: process.env.TEST_MARKER }) + '\\n')
      }, 15)\n`,
    )
    const r = runNode([script, 'alpha', 'beta'], { TEST_MARKER: 'heme-ok' })
    assert.ifError(r.error)
    assert.equal(r.status, 0, r.stderr)
    assert.deepEqual(JSON.parse(r.stdout.trim()), { args: ['alpha', 'beta'], marker: 'heme-ok' })
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
}

console.log('heme_run_as_node PASS')
