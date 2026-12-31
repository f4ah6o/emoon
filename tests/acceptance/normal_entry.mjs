// Run against an emoon binary with the embedded minimal Electron app.
// Modes:
//   --minimal           embedded app normal interactive launch + disabled host failure
//   --renderer          renderer-diagnostic fixture via --app-dir (successful lifecycle)
//   --renderer-failure  isolated copy of renderer-diagnostic with the expected value changed
import assert from 'node:assert/strict'
import { spawn, spawnSync } from 'node:child_process'
import { cpSync, existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { resolve } from 'node:path'

const root = resolve(import.meta.dirname, '../..')
const defaultBin = existsSync(resolve(root, '_build/native/release/build/f4ah6o/emoon/cmd/emoon/emoon.exe'))
  ? resolve(root, '_build/native/release/build/f4ah6o/emoon/cmd/emoon/emoon.exe')
  : resolve(root, '_build/native/release/build/cmd/emoon/emoon.exe')
const binary = resolve(process.argv[2] ?? defaultBin)
const mode = process.argv[3] ?? '--minimal'
assert.ok(['--minimal', '--renderer', '--renderer-failure'].includes(mode))
const stdbuf = existsSync('/usr/bin/stdbuf')

const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
async function waitFor(fn, timeoutMs, label) {
  const deadline = Date.now() + timeoutMs
  while (Date.now() < deadline) {
    const value = fn()
    if (value) return value
    await sleep(25)
  }
  throw Error(`timeout waiting for ${label}`)
}
function spawnApp(extraArgs, env) {
  const cwd = mkdtempSync(resolve(root, '.entry-test-'))
  const outPath = resolve(cwd, 'stdout')
  const errPath = resolve(cwd, 'stderr')
  const child = spawn(stdbuf ? '/usr/bin/stdbuf' : binary,
    stdbuf ? ['-oL', '-eL', binary, ...extraArgs] : [...extraArgs], {
      cwd,
      env: { EMOON_USER_DATA_DIR: cwd, TMPDIR: process.env.TMPDIR, ...env },
      stdio: ['ignore', 'pipe', 'pipe'],
    })
  let output = ''
  let errors = ''
  let exited = null
  child.stdout.setEncoding('utf8')
  child.stderr.setEncoding('utf8')
  child.stdout.on('data', (chunk) => { output += chunk; writeFileSync(outPath, output) })
  child.stderr.on('data', (chunk) => { errors += chunk; writeFileSync(errPath, errors) })
  child.once('exit', (code, signal) => { exited = { code, signal } })
  return {
    child, cwd, outPath, errPath,
    get output() { return output },
    get errors() { return errors },
    get exited() { return exited },
    async dispose() {
      if (exited === null) {
        child.kill('SIGTERM')
        await waitFor(() => exited !== null, 5000, 'child termination').catch(() => child.kill('SIGKILL'))
      }
      rmSync(cwd, { recursive: true, force: true })
    },
  }
}
function runToExit(extraArgs, env, timeoutMs = 10000) {
  const cwd = mkdtempSync(resolve(root, '.entry-test-'))
  try {
    const result = spawnSync(binary, extraArgs, {
      cwd,
      env: { EMOON_USER_DATA_DIR: cwd, TMPDIR: process.env.TMPDIR, ...env },
      encoding: 'utf8',
      timeout: timeoutMs,
      killSignal: 'SIGKILL',
    })
    assert.ifError(result.error)
    return { result, output: result.stdout, errors: result.stderr }
  } finally {
    rmSync(cwd, { recursive: true, force: true })
  }
}

async function interactive(extraArgs, env, readyRegex, label) {
  const app = spawnApp(extraArgs, env)
  try {
    await waitFor(() => readyRegex.test(app.output) || app.exited, 15000, label)
    assert.match(app.output, readyRegex, `${label}: missing expected renderer lifecycle log`)
    assert.equal(app.exited, null, `${label}: application exited instead of staying interactive`)
    await sleep(150)
    assert.equal(app.exited, null, `${label}: application did not remain alive with its window`)
    return { output: app.output, errors: app.errors, cwd: app.cwd }
  } finally {
    await app.dispose()
  }
}

if (mode === '--renderer') {
  const fixture = resolve(root, 'tests/fixtures/renderer-diagnostic')
  const { output, errors } = await interactive(
    ['--app-dir', fixture], {}, /emoon: executed renderer id=1 path=pages\/renderer\.js\n/, 'renderer diagnostic')
  assert.match(output, /emoon: managed window id=1 size=480x320 count=1\s+emoon: executed preload id=1 exposed=1\s+emoon: submitted document id=1 commands=[1-9]\d*\s+emoon: rendered document id=1 commands=[1-9]\d*\s+emoon: executed renderer id=1 path=pages\/renderer\.js/)
  assert.doesNotMatch(output, /app execution or teardown failed/)
  assert.doesNotMatch(errors, /First load rejected/)
  console.log('Renderer diagnostic lifecycle and preload bridge PASS. Interactive window remains active.')
  process.exit(0)
}

if (mode === '--renderer-failure') {
  const tmp = mkdtempSync(resolve(root, '.renderer-failure-'))
  try {
    const fixture = resolve(root, 'tests/fixtures/renderer-diagnostic')
    const copy = resolve(tmp, 'app')
    cpSync(fixture, copy, { recursive: true })
    const rendererPath = resolve(copy, 'pages/renderer.js')
    const source = readFileSync(rendererPath, 'utf8')
    assert.ok(source.includes('increment(41) !== 42'))
    writeFileSync(rendererPath, source.replace('increment(41) !== 42', 'increment(41) !== 43'))
    const { result, output, errors } = runToExit(['--app-dir', copy], {}, 15000)
    assert.equal(result.status, 1)
    assert.equal(output.match(/emoon: submitted document id=1 commands=[1-9]\d*/g)?.length, 2)
    assert.equal(output.match(/emoon: executed preload id=1 exposed=1/g)?.length, 2)
    assert.doesNotMatch(output, /executed renderer/)
    assert.match(output, /emoon: app execution or teardown failed/)
    assert.match(errors, /^First load rejected: Renderer script failed$/m)
    assert.match(errors, /^Error: Renderer script failed$/m)
  } finally {
    rmSync(tmp, { recursive: true, force: true })
  }
  console.log('Renderer exception propagated through loadFile and retry was rejected.')
  process.exit(0)
}

{
  const { output } = await interactive([], {}, /emoon: executed renderer id=1 path=index\.html\n/, 'embedded minimal app')
  assert.match(output, /emoon: managed window id=1 size=640x400 count=1\s+emoon: executed preload id=1 exposed=1\s+emoon: submitted document id=1 commands=[1-9]\d*\s+emoon: rendered document id=1 commands=[1-9]\d*\s+emoon: executed renderer id=1 path=index\.html/)
  assert.doesNotMatch(output, /app execution or teardown failed/)
  console.log('Embedded minimal app interactive window and document submission PASS.')
}

{
  const cwd = mkdtempSync(resolve(root, '.entry-test-'))
  try {
    const result = spawnSync(binary, [], {
      cwd,
      env: { EMOON_USER_DATA_DIR: cwd, EMOON_DISABLE_WINDOW_HOST: '1', TMPDIR: process.env.TMPDIR },
      encoding: 'utf8',
      timeout: 10000,
      killSignal: 'SIGKILL',
    })
    assert.ifError(result.error)
    assert.equal(result.status, 1, 'expected controlled failure at the missing window host')
    const combined = `${result.stdout}\n${result.stderr}`
    assert.match(combined, /emoon: ipcMain\.handle registered[\s\S]*emoon: BrowserWindow host unavailable/)
    assert.doesNotMatch(result.stdout, /executed renderer|exited cleanly/)
    assert.doesNotMatch(result.stdout, /managed window|submitted document/)
  } finally {
    rmSync(cwd, { recursive: true, force: true })
  }
  console.log('Disconnected host rejected cleanly. Embedded application checks PASS.')
}
