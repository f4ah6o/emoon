#!/usr/bin/env node
// Run against either the runtime or the packed executable. No external Node on PATH.
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { resolve } from 'node:path'

const binary = resolve(process.argv[2])
const probe = `
  const { execFileSync } = require('node:child_process')
  const child = execFileSync(process.execPath, [
    '-p', 'JSON.stringify([process.execPath, process.version])'
  ], {
    env: { ...process.env, ELECTRON_RUN_AS_NODE: '1' },
    timeout: 5000, encoding: 'utf8'
  })
  process.stdout.write(child)
`
const result = spawnSync(binary, ['-e', probe], {
  env: { PATH: '/nonexistent', ELECTRON_RUN_AS_NODE: '1' },
  encoding: 'utf8', timeout: 10000
})
assert.ifError(result.error)
assert.equal(result.status, 0, result.stderr)
const [executable, version] = JSON.parse(result.stdout)
assert.equal(executable, binary)
assert.match(version, /^v\d+\./)
console.log('Node reentry PASS:', version)
