#!/usr/bin/env node
// Minimal acceptance test for M2 Node builtins on heme standalone
// (crypto, fs/promises, Buffer, assert, os, child_process, process.env spread).
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { mkdtempSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'

const args = process.argv.slice(2)
const binIdx = args.indexOf('--binary')
const binary = resolve(binIdx >= 0 ? args[binIdx + 1] : args[0])
const workDir = mkdtempSync(join(tmpdir(), 'emoon-heme-builtins-'))

const probe = `
const assert = require('node:assert/strict')
const crypto = require('node:crypto')
const fs = require('node:fs')
const fsp = require('node:fs/promises')
const os = require('node:os')
const path = require('node:path')

;(async () => {
  // crypto.createHash('sha256') NIST vector for "abc"
  const hash = crypto.createHash('sha256').update('abc').digest('hex')
  assert.equal(hash, 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad')

  // crypto.randomBytes + randomUUID
  const rb = crypto.randomBytes(16)
  assert.equal(Buffer.isBuffer(rb), true)
  assert.equal(rb.length, 16)
  assert.match(crypto.randomUUID(), /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/)

  // Buffer round-trips
  const b = Buffer.from('hello-heme', 'utf8')
  assert.equal(Buffer.from(b.toString('base64'), 'base64').toString('utf8'), 'hello-heme')
  assert.equal(Buffer.from(b.toString('hex'), 'hex').toString('utf8'), 'hello-heme')
  assert.equal(Buffer.concat([Buffer.from('ab'), Buffer.from('cd')]).toString('utf8'), 'abcd')

  // process.env spread & os.platform/arch
  const envCopy = { ...process.env }
  assert.equal(envCopy.EMOON_TEST_WORK_DIR, process.env.EMOON_TEST_WORK_DIR)
  assert.ok(os.platform() === 'linux' || os.platform() === 'darwin')
  assert.ok(os.arch() === 'x64' || os.arch() === 'arm64')

  // fs + fs/promises
  const root = process.env.EMOON_TEST_WORK_DIR
  const sub = path.join(root, 'a', 'b')
  await fsp.mkdir(sub, { recursive: true })
  const f1 = path.join(sub, 'one.txt')
  const f2 = path.join(sub, 'two.txt')
  await fsp.writeFile(f1, 'line1\\n')
  fs.appendFileSync(f1, 'line2\\n')
  const st = await fsp.stat(f1)
  assert.equal(st.isFile(), true)
  assert.equal(st.size, 12)
  await fsp.rename(f1, f2)
  assert.equal(fs.existsSync(f1), false)
  assert.equal(await fsp.readFile(f2, 'utf8'), 'line1\\nline2\\n')
  await fsp.rm(path.join(root, 'a'), { recursive: true, force: true })
  assert.equal(fs.existsSync(path.join(root, 'a')), false)

  process.stdout.write(JSON.stringify({ ok: true, platform: os.platform(), arch: os.arch() }) + '\\n')
})().catch((e) => {
  process.stderr.write(String(e && e.stack ? e.stack : e) + '\\n')
  process.exit(1)
})
`

try {
  const r = spawnSync(binary, ['-e', probe], {
    env: {
      PATH: '/nonexistent',
      ELECTRON_RUN_AS_NODE: '1',
      EMOON_TEST_WORK_DIR: workDir,
    },
    encoding: 'utf8',
    timeout: 15000,
  })
  assert.ifError(r.error)
  assert.equal(r.status, 0, `stderr:\n${r.stderr}\nstdout:\n${r.stdout}`)
  const out = JSON.parse(r.stdout.trim())
  assert.equal(out.ok, true)
  console.log('heme_builtins_m2 PASS:', out.platform, out.arch)
} finally {
  rmSync(workDir, { recursive: true, force: true })
}
