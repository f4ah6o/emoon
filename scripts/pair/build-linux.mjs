#!/usr/bin/env node
// Build only on explicit invocation.
// Uses emoon's standalone heme Linux build script (zero libnode/V8).
import { parseArgs } from 'node:util'
import { execFileSync } from 'node:child_process'
import { existsSync, realpathSync } from 'node:fs'
import { join, resolve } from 'node:path'

function build(args) {
  const { values } = parseArgs({
    args,
    options: { repo: { type: 'string' }, help: { type: 'boolean' } },
  })
  if (values.help) {
    console.log('node build-linux.mjs [--repo EMOON_DIR]')
    return
  }
  if (process.platform !== 'linux' || process.arch !== 'x64') throw Error('Expected Linux x64')
  const repo = realpathSync(values.repo ?? resolve(import.meta.dirname, '../..'))
  if (!existsSync(join(repo, 'electron_v2/frame_trace.mbt')))
    throw Error('Expected an emoon checkout with the frame trace patch applied. Use --repo.')
  execFileSync('bash', ['scripts/build_linux_runtime.sh'], {
    cwd: repo,
    env: process.env,
    stdio: 'inherit',
  })
  const suffix = '_build/native/release/build/'
  const exe = [
    resolve(repo, suffix, 'f4ah6o/emoon/cmd/emoon/emoon.exe'),
    resolve(repo, suffix, 'cmd/emoon/emoon.exe'),
    resolve(repo, '..', suffix, 'f4ah6o/emoon/cmd/emoon/emoon.exe'),
  ].find(existsSync)
  if (!exe) throw Error('Build finished without an emoon executable')
  console.log('EMOON_BIN=' + exe)
}
try {
  build(process.argv.slice(2))
} catch (e) {
  console.error(e.message)
  process.exitCode = 2
}
