// Run against emoon packed with tests/fixtures/minimal-electron-app.
// For renderer-diagnostic pass --renderer after the binary path.
// For --renderer-failure pack a copy with the expected 42 changed to 43.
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

const mode = process.argv[3] ?? '--minimal'
assert.ok(['--minimal', '--renderer', '--renderer-failure'].includes(mode))
if (mode !== '--minimal') {
  const { result, errors, output } = launch({})
  assert.equal(result.status, 1)
  assert.match(output, /managed window id=1 size=480x320 count=1\s+emoon: executed preload id=1 exposed=1\s+emoon: submitted document id=1 commands=[1-9]\d*/)
  assert.match(errors, /at BrowserWindow\.loadFile[\s\S]*at file:\/\/\/emoon-app\/main\.js:\d+:\d+/)
  assert.match(output, /emoon: app execution or teardown failed/)
  assert.doesNotMatch(output, /exited cleanly/)
  assert.equal(output.match(/executed preload id=1 exposed=1/g)?.length, 2)
  assert.equal(output.match(/submitted document id=1 commands=[1-9]\d*/g)?.length, 2)
  if (mode === '--renderer-failure') {
    assert.match(errors, /^First load rejected: Renderer script failed$/m)
    assert.match(errors, /^Error: Renderer script failed$/m)
    assert.doesNotMatch(output, /executed renderer/)
    console.log('Renderer exception propagated through loadFile.')
  } else {
    assert.match(errors, /^First load rejected: Interactive GUI unavailable$/m)
    assert.equal(output.match(/^emoon: executed renderer id=1 path=pages\/renderer\.js$/gm)?.length, 2)
    assert.match(errors, /^Error: Interactive GUI unavailable$/m)
    console.log('Renderer and preload bridge verified. Interactive GUI unavailable.')
  }
  process.exit(0)
}

{
  const { result, errors, output } = launch({ EMOON_DISABLE_WINDOW_HOST: '1' })
  assert.equal(result.status, 1, 'expected controlled failure at the missing window host')
  assert.match(errors, /emoon: ipcMain\.handle registered[\s\S]*emoon: BrowserWindow host unavailable/)
  assert.match(errors, /at file:\/\/\/emoon-app\/main\.js:\d+:\d+/, 'missing fixture call site')
  assert.match(output, /emoon: app execution or teardown failed/)
  assert.doesNotMatch(output, /executed renderer|exited cleanly/)
  assert.doesNotMatch(output, /managed window|submitted document/)
}

{
  const { result, errors, output } = launch({})
  assert.equal(result.status, 1, 'expected controlled failure at renderer')
  assert.match(errors, /emoon: ipcMain\.handle registered[\s\S]*Error: emoon: expected one local classic renderer script/)
  assert.match(errors, /at BrowserWindow\.loadFile[\s\S]*at file:\/\/\/emoon-app\/main\.js:\d+:\d+/)
  assert.doesNotMatch(errors, /BrowserWindow host unavailable/)
  assert.match(output, /emoon: managed window id=1 size=640x400 count=1\s+emoon: executed preload id=1 exposed=1\s+emoon: submitted document id=1 commands=[1-9]\d*\s+emoon: app execution or teardown failed/)
  assert.doesNotMatch(output, /executed renderer|exited cleanly/)
}
console.log('Disconnected host rejected. Managed window and document submission verified. Preload exposed one API. No renderer script declared.')
