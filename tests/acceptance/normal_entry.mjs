// Run against emoon packed with tests/fixtures/minimal-electron-app.
// Exercise both the disconnected host and normal managed-window path.
// Neither path currently supports a complete renderer or visible GUI.
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { closeSync, mkdtempSync, openSync, readFileSync, rmSync } from 'node:fs'
import { resolve } from 'node:path'

const root = resolve(import.meta.dirname, '../..')
const binary = resolve(process.argv[2] ?? resolve(root, '_build/native/release/build/cmd/emoon/emoon.exe'))
function launch(env) {
  const cwd = mkdtempSync(resolve(root, '.entry-test-'))
  try {
    const out = resolve(cwd, 'stdout')
    const err = resolve(cwd, 'stderr')
    const stdout = openSync(out, 'wx', 0o600)
    const stderr = openSync(err, 'wx', 0o600)
    const result = spawnSync(binary, [], {
      cwd,
      env: { EMOON_USER_DATA_DIR: cwd, ...env },
      stdio: ['ignore', stdout, stderr],
      timeout: 10000,
      killSignal: 'SIGKILL',
    })
    closeSync(stdout)
    closeSync(stderr)
    assert.ifError(result.error)
    const errors = readFileSync(err, 'utf8')
    const output = readFileSync(out, 'utf8')
    assert.equal(result.signal, null)
    return { result, errors, output }
  } finally {
    rmSync(cwd, { recursive: true, force: true })
  }
}

{
  const { result, errors, output } = launch({ EMOON_DISABLE_WINDOW_HOST: '1' })
  assert.equal(result.status, 1, 'expected controlled failure at the missing window host')
  assert.match(errors, /emoon: ipcMain\.handle registered[\s\S]*emoon: BrowserWindow host unavailable/)
  assert.match(errors, /at file:\/\/\/emoon-app\/main\.js:\d+:\d+/, 'missing fixture call site')
  assert.match(output, /emoon: app execution or teardown failed/)
  assert.doesNotMatch(output, /exited cleanly/)
  assert.doesNotMatch(output, /managed window|submitted document/)
}

{
  const { result, errors, output } = launch({})
  assert.equal(result.status, 1, 'expected controlled failure at renderer')
  assert.match(errors, /emoon: ipcMain\.handle registered[\s\S]*Error: emoon: renderer execution unavailable/)
  assert.match(errors, /at BrowserWindow\.loadFile[\s\S]*at file:\/\/\/emoon-app\/main\.js:\d+:\d+/)
  assert.doesNotMatch(errors, /BrowserWindow host unavailable/)
  assert.match(output, /emoon: managed window id=1 size=640x400 count=1\s+emoon: executed preload id=1 exposed=1\s+emoon: submitted document id=1 commands=[1-9]\d*\s+emoon: app execution or teardown failed/)
  assert.doesNotMatch(output, /exited cleanly/)
}
console.log('Disconnected host rejected. Managed window and document submission verified. Preload exposed one API. Renderer unavailable.')
