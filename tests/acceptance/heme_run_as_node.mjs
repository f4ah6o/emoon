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

// 5. Node compatibility helpers used by desktop Node-mode children
{
  const probe = `
    const assert = require('node:assert/strict')
    const { parseArgs } = require('node:util')
    const moduleApi = require('node:module')
    const parsed = parseArgs({
      args: ['positional', '--flag', '--name=value', 'tail'],
      allowPositionals: true,
      options: { flag: { type: 'boolean' }, name: { type: 'string' } },
    })
    assert.equal(parsed.values.flag, true)
    assert.equal(parsed.values.name, 'value')
    assert.deepEqual(parsed.positionals, ['positional', 'tail'])
    const u = new URL('http://127.0.0.1:50303/')
    assert.equal(u.username, '')
    assert.equal(u.password, '')
    assert.equal(moduleApi.isBuiltin('node:fs'), true)
    assert.equal(moduleApi.isBuiltin('not-a-builtin'), false)
    const req = moduleApi.createRequire('/tmp/emoon-probe.cjs')
    assert.ok(req.resolve.paths('some-package').some((p) => p.endsWith('/node_modules')))
    process.stdout.write('compat-ok\\n')
  `
  const r = runNode(['-e', probe])
  assert.ifError(r.error)
  assert.equal(r.status, 0, r.stderr)
  assert.match(r.stdout, /compat-ok/)
}

// 6. child_process IPC handshake (parent and child both run on emoon)
{
  const dir = mkdtempSync(join(tmpdir(), 'emoon-heme-ipc-'))
  try {
    const childScript = join(dir, 'child.cjs')
    const parentScript = join(dir, 'parent.cjs')
    writeFileSync(childScript, `
      process.on('message', (message) => {
        if (message && message.type === 'desktop-auth') process.send({ type: 'done' })
      })
      process.send({ type: 'starting' })
    `)
    writeFileSync(parentScript, `
      const { spawn } = require('node:child_process')
      const { join } = require('node:path')
      const child = spawn(process.execPath, [join(__dirname, 'child.cjs')], {
        stdio: ['ignore', 'pipe', 'pipe', 'ipc'],
        env: { ...process.env, ELECTRON_RUN_AS_NODE: '1' },
      })
      let done = false
      child.stdout.on('data', (chunk) => process.stdout.write(chunk))
      child.stderr.on('data', (chunk) => process.stderr.write(chunk))
      child.on('message', (message) => {
        if (message && message.type === 'starting') child.send({ type: 'desktop-auth', secret: 'x' })
        if (message && message.type === 'done') {
          done = true
          process.stdout.write('ipc-ok\\n')
          child.disconnect()
        }
      })
      child.on('exit', (code) => process.exit(done ? (code || 0) : 3))
      setTimeout(() => {
        console.error('ipc timeout')
        process.kill(child.pid, 'SIGKILL')
        process.exit(2)
      }, 5000)
    `)
    const r = runNode([parentScript])
    assert.ifError(r.error)
    assert.equal(r.status, 0, r.stderr)
    assert.match(r.stdout, /ipc-ok/)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
}

console.log('heme_run_as_node PASS')
