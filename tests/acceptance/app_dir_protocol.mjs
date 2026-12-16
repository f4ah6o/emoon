#!/usr/bin/env node
// Generic `--app-dir` custom-protocol navigation regression: asynchronous
// Main protocol.handle responses, binary bodies, status/headers, preload,
// external CSS, ES modules, dynamic import, location and senderFrame metadata.
import assert from 'node:assert/strict'
import { spawn, spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, readdirSync, openSync, closeSync } from 'node:fs'
import { join, resolve } from 'node:path'

const ROOT = resolve(import.meta.dirname, '../..')
const binary = resolve(process.argv[2] ?? join(ROOT, '_build/native/release/build/cmd/emoon/emoon.exe'))
const fixture = join(ROOT, 'tests/fixtures/app-dir-protocol')
if (!existsSync(binary)) {
  if (process.argv[2] !== undefined) assert.fail(`explicit runtime does not exist: ${binary}`)
  console.log('app-dir protocol test skipped: binary not built')
  process.exit(0)
}
if (process.platform !== 'linux' || !process.env.DISPLAY ||
    spawnSync('xdotool', ['version'], { stdio: 'ignore' }).status !== 0 ||
    spawnSync('xwd', ['-help'], { stdio: 'ignore' }).error?.code === 'ENOENT') {
  console.log('app-dir protocol test skipped: requires Linux X11 display, xdotool and xwd')
  process.exit(0)
}

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms))
async function waitFor(fn, timeoutMs = 30000, intervalMs = 50) {
  const deadline = Date.now() + timeoutMs
  while (Date.now() < deadline) {
    const value = await fn()
    if (value) return value
    await sleep(intervalMs)
  }
  return null
}
function readdirSorted(directory) {
  return readdirSync(directory, { withFileTypes: true })
    .sort((a, b) => a.name < b.name ? -1 : a.name > b.name ? 1 : 0)
}
function hashDir(dir) {
  const out = {}
  const walk = (current) => {
    for (const entry of readdirSorted(current)) {
      const path = join(current, entry.name)
      if (entry.isDirectory()) walk(path)
      else if (entry.isFile()) {
        out[path.slice(dir.length + 1)] = createHash('sha256').update(readFileSync(path)).digest('hex')
      }
    }
  }
  walk(dir)
  return out
}
function parseXwd(path) {
  const buf = readFileSync(path)
  const be = (off) => buf.readUInt32BE(off)
  const width = be(16)
  const height = be(20)
  const bpl = be(48)
  const ncolors = be(76)
  const off = be(0) + ncolors * 12
  const pixel = (x, y) => {
    const s = off + y * bpl + x * 4
    return [buf[s + 2], buf[s + 1], buf[s], buf[s + 3]]
  }
  return { width, height, pixel, buf }
}
function capture(win, out) {
  const result = spawnSync('xwd', ['-silent', '-id', String(win), '-out', out], { encoding: 'utf8' })
  assert.equal(result.status, 0, result.stderr)
  return parseXwd(out)
}
function findVisibleWindow(pid, title) {
  const result = spawnSync('xdotool', ['search', '--onlyvisible', '--pid', String(pid), '--name', `^${title}$`], { encoding: 'utf8' })
  if (result.status !== 0) return null
  const ids = result.stdout.trim().split(/\s+/).filter(Boolean)
  return ids.length > 0 ? ids[0] : null
}

const scratch = process.env.TMPDIR || ROOT
mkdirSync(scratch, { recursive: true })
const tempRoot = mkdtempSync(join(scratch, '.app-dir-protocol-'))
try {
  const appDir = join(tempRoot, 'fixture-app')
  cpSync(fixture, appDir, { recursive: true })
  const originalHash = hashDir(appDir)
  const work = join(tempRoot, 'run')
  const home = join(work, 'home')
  const tmp = join(work, 'tmp')
  const userdata = join(work, 'userdata')
  for (const dir of [home, tmp, join(work, 'config'), join(work, 'cache'), join(work, 'data'), join(work, 'state'), userdata]) {
    mkdirSync(dir, { recursive: true })
  }
  const stdoutPath = join(work, 'stdout.log')
  const stderrPath = join(work, 'stderr.log')
  const fdOut = openSync(stdoutPath, 'w')
  const fdErr = openSync(stderrPath, 'w')
  const stdbuf = existsSync('/usr/bin/stdbuf')
  const child = spawn(
    stdbuf ? '/usr/bin/stdbuf' : binary,
    stdbuf ? ['-oL', '-eL', binary, '--app-dir', appDir] : ['--app-dir', appDir],
    {
      cwd: work,
      env: {
        PATH: '/usr/bin:/bin',
        HOME: home,
        TMPDIR: tmp,
        LANG: 'C.UTF-8',
        DISPLAY: process.env.DISPLAY,
        XAUTHORITY: process.env.XAUTHORITY,
        XDG_CONFIG_HOME: join(work, 'config'),
        XDG_CACHE_HOME: join(work, 'cache'),
        XDG_DATA_HOME: join(work, 'data'),
        XDG_STATE_HOME: join(work, 'state'),
        EMOON_USER_DATA_DIR: userdata,
      },
      stdio: ['ignore', fdOut, fdErr],
    },
  )
  let exited = false
  child.once('exit', () => { exited = true })
  try {
    const win = await waitFor(() => findVisibleWindow(child.pid, 'emoon Protocol Fixture'))
    assert.ok(win, `native window did not appear; stderr=${readFileSync(stderrPath, 'utf8')}`)
    const ready = await waitFor(() =>
      readFileSync(stderrPath, 'utf8').includes('protocol-fixture-preload loaded') &&
      readFileSync(stderrPath, 'utf8').includes('protocol-fixture-renderer ready'), 15000)
    assert.ok(ready, `renderer/module/sender probe did not complete; stdout=${readFileSync(stdoutPath, 'utf8')} stderr=${readFileSync(stderrPath, 'utf8')}`)
    const shotPath = join(work, 'frame.xwd')
    const shot = await waitFor(() => {
      capture(win, shotPath)
      const image = parseXwd(shotPath)
      const body = image.pixel(10, 10).slice(0, 3)
      const status = image.pixel(300, 40).slice(0, 3)
      return body.join(',') === '13,17,23' && status.join(',') === '33,38,45' ? image : null
    }, 5000, 100)
    assert.ok(shot, 'external CSS frame did not render with expected colors')
    const stdout = readFileSync(stdoutPath, 'utf8')
    assert.match(stdout, /emoon: managed window id=1 size=320x160 count=1/)
    assert.match(stdout, /emoon: executed preload id=1 exposed=1/)
    assert.match(stdout, /emoon: executed renderer id=1 path=fixture:\/\/fixture\/assets\/main\.js/)
    assert.deepEqual(hashDir(appDir), originalHash, 'application directory changed during run')
    console.log('App-dir custom protocol navigation PASS')
  } finally {
    try { closeSync(fdOut) } catch {}
    try { closeSync(fdErr) } catch {}
    if (!exited) {
      child.kill('SIGTERM')
      const ended = await waitFor(() => exited, 5000)
      if (!ended) child.kill('SIGKILL')
    }
  }
} finally {
  rmSync(tempRoot, { recursive: true, force: true })
}
