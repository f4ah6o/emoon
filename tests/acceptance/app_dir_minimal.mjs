#!/usr/bin/env node
// Generic `--app-dir` launch test: unmodified Electron app directory, real
// preload/renderer, native X11 presentation and a real pointer click.
import assert from 'node:assert/strict'
import { spawn, spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { join, resolve } from 'node:path'
import { createRequire } from 'node:module'
import { openSync, closeSync, readdirSync } from 'node:fs'

const ROOT = resolve(import.meta.dirname, '../..')
const binary = resolve(process.argv[2] ?? join(ROOT, '_build/native/release/build/cmd/emoon/emoon.exe'))
const keys = process.argv.includes('--keys')
const anonymous = process.argv.includes('--anonymous')
if (anonymous) assert.ok(keys, 'use --anonymous with --keys')
const menuQuit = process.argv.includes('--menu-quit')
if (menuQuit) assert.ok(keys && !process.argv.includes('--wm-close'), 'use --menu-quit with --keys instead of --wm-close')
const fixture = join(ROOT, keys ? 'tests/fixtures/app-dir-edit' : 'tests/fixtures/app-dir-minimal')
if (!existsSync(binary)) {
  console.log('app-dir minimal test skipped: binary not built')
  process.exit(0)
}
if (process.platform !== 'linux' || !process.env.DISPLAY ||
    spawnSync('xdotool', ['version'], { stdio: 'ignore' }).status !== 0 ||
    spawnSync('xwd', ['-help'], { stdio: 'ignore' }).error?.code === 'ENOENT') {
  console.log('app-dir minimal test skipped: requires Linux X11 display, xdotool and xwd')
  process.exit(0)
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
function hashDir(dir) {
  const out = {}
  const walk = (current) => {
    for (const entry of readdirSorted(current)) {
      const path = join(current, entry.name)
      if (entry.isDirectory()) walk(path)
      else if (entry.isFile()) out[path.slice(dir.length + 1)] = createHash('sha256').update(readFileSync(path)).digest('hex')
    }
  }
  // deterministic sorted listing without adding dependencies
  const readdirSorted = (directory) =>
    readdirSync(directory, { withFileTypes: true }).sort((a, b) => a.name < b.name ? -1 : a.name > b.name ? 1 : 0)
  walk(dir)
  return out
}
const require = createRequire(import.meta.url)

function parseXwd(path) {
  const buf = readFileSync(path)
  const be = (off) => buf.readUInt32BE(off)
  const width = be(16), height = be(20), bpl = be(48), ncolors = be(76)
  const off = be(0) + ncolors * 12
  const pixel = (x, y) => {
    const s = off + y * bpl + x * 4
    return [buf[s + 2], buf[s + 1], buf[s], buf[s + 3]]
  }
  return { width, height, pixel, buf }
}
async function clickAt(win, x, y) {
  // Shared display: the window manager may still be placing/reparenting the
  // new window. Wait for a stable geometry, activate/raise it, verify the
  // pointer is over our client window, then issue the real X11 click.
  for (let attempt = 0; attempt < 12; attempt++) {
    spawnSync('xdotool', ['windowactivate', '--sync', String(win)], { encoding: 'utf8', timeout: 1500 })
    spawnSync('xdotool', ['windowraise', String(win)], { encoding: 'utf8' })
    spawnSync('xdotool', ['windowfocus', '--sync', String(win)], { encoding: 'utf8', timeout: 1500 })
    if ((spawnSync('xdotool', ['getwindowfocus'], { encoding: 'utf8' }).stdout ?? '').trim() !== String(win)) {
      await sleep(100)
      continue
    }
    const geometry = () =>
      (spawnSync('xdotool', ['getwindowgeometry', '--shell', String(win)], { encoding: 'utf8' }).stdout ?? '')
        .split('\n').filter((line) => /^(X|Y|WIDTH|HEIGHT)=/.test(line)).join(';')
    const first = geometry()
    await sleep(100)
    if (geometry() !== first) continue
    spawnSync('xdotool', ['windowactivate', String(win)], { encoding: 'utf8' })
    spawnSync('xdotool', ['windowraise', String(win)], { encoding: 'utf8' })
    spawnSync('xdotool', ['mousemove', '--window', String(win), String(x), String(y)], { encoding: 'utf8' })
    const loc = spawnSync('xdotool', ['getmouselocation', '--shell'], { encoding: 'utf8' }).stdout ?? ''
    const under = /WINDOW=(\d+)/.exec(loc)?.[1]
    if (under !== String(win)) continue
    const r = spawnSync('xdotool', ['click', '1'], { encoding: 'utf8' })
    assert.equal(r.status, 0, r.stderr)
    return
  }
  throw Error(`could not place pointer over a stable window ${win}`)
}
function capture(win, out) {
  const r = spawnSync('xwd', ['-silent', '-id', String(win), '-out', out], { encoding: 'utf8' })
  assert.equal(r.status, 0, r.stderr)
  return parseXwd(out)
}
function findVisibleWindow(title) {
  const r = spawnSync('xdotool', ['search', '--onlyvisible', '--name', `^${title}$`], { encoding: 'utf8' })
  if (r.status !== 0) return null
  const ids = r.stdout.trim().split(/\s+/).filter(Boolean)
  return ids.length > 0 ? ids[0] : null
}
async function waitFor(fn, timeoutMs = 30000, intervalMs = 50) {
  const deadline = Date.now() + timeoutMs
  while (Date.now() < deadline) {
    const value = await fn()
    if (value) return value
    await sleep(intervalMs)
  }
  return null
}

const packed = process.argv.includes('--packed')
const isolated = process.argv.includes('--landlock')
if (isolated) assert.ok(packed && process.env.XAUTHORITY, '--landlock requires --packed and XAUTHORITY')
async function runOnce(label, appDir, tempRoot) {
  const work = join(tempRoot, label)
  const home = join(work, 'home'), tmp = join(work, 'tmp'), userdata = join(work, 'userdata')
  for (const dir of [home, tmp, join(work, 'config'), join(work, 'cache'), join(work, 'data'), join(work, 'state'), userdata]) mkdirSync(dir, { recursive: true })
  const beforeHashes = hashDir(appDir)
  const stdoutPath = join(work, 'stdout.log'), stderrPath = join(work, 'stderr.log')
  const fdOut = openSync(stdoutPath, 'w'), fdErr = openSync(stderrPath, 'w')
  const stdbuf = existsSync('/usr/bin/stdbuf')
  const exe = packed ? join(appDir, 'app') : binary
  const args = packed ? [] : ['--app-dir', appDir]
  const command = isolated ? '/usr/bin/python3' : stdbuf ? '/usr/bin/stdbuf' : exe
  const argv = isolated
    ? ['-I', join(import.meta.dirname, 'packed_landlock.py'), exe, work, join(ROOT, 'cmd/emoon/main.mbt')]
    : stdbuf ? ['-oL', '-eL', exe, ...args] : args
  const child = spawn(command, argv, {
    cwd: work,
    env: {
      PATH: packed ? '/no-node' : '/usr/bin:/bin',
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
  })
  let exited = false
  child.once('exit', () => { exited = true })
  try {
    const win = await waitFor(() => findVisibleWindow('emoon AppDir Fixture'))
    assert.ok(win, `${label}: native window did not appear; stderr=${readFileSync(stderrPath, 'utf8')}`)
    const beforePath = join(work, 'before.xwd')
    // Sample the title background away from the label's antialiased pixels.
    const titleBackground = [300, 25]
    const before = await waitFor(() => {
      capture(win, beforePath)
      const shot = parseXwd(beforePath)
      return shot.pixel(...titleBackground).slice(0, 3).join(',') === '22,27,34' ? shot : null
    })
    assert.ok(before, `${label}: initial frame did not render`)
    // CSS flow: #title 36px, #toggle 36px, #status 40px at y=72..112.
    const afterPath = join(work, 'after.xwd')
    let after = null
    // On a shared X display another window can briefly take focus or overlap.
    // Re-send the same real click only if the rendered frame did not change.
    const attempts = keys ? 1 : 3
    for (let clickAttempt = 0; clickAttempt < attempts && !after; clickAttempt++) {
      await clickAt(win, 70, 54)
      if (keys) {
        const r = spawnSync('xdotool', ['windowfocus', '--sync', String(win), 'key', 'a', 'b', 'c', 'BackSpace', 'd'])
        assert.equal(r.status, 0, r.stderr?.toString())
      }
      try {
        after = await waitFor(() => {
          capture(win, afterPath)
          const shot = parseXwd(afterPath)
          const status = shot.pixel(310, 90)
          const toggle = shot.pixel(130, 54)
          return status[0] === 0x1f && status[1] === 0x6f && status[2] === 0xeb && toggle[0] === 0x23 ? shot : null
        }, 2000, 100)
      } catch (error) {
        if (clickAttempt === attempts - 1) throw error
      }
    }
    assert.ok(after, `${label}: click did not update the rendered frame; stdout=${readFileSync(stdoutPath, 'utf8')}`)
    // Background/header/button geometry unchanged outside the status region.
    assert.deepEqual(before.pixel(...titleBackground).slice(0, 3), [0x16, 0x1b, 0x22])
    assert.deepEqual(after.pixel(...titleBackground).slice(0, 3), [0x16, 0x1b, 0x22])
    const log = readFileSync(stdoutPath, 'utf8')
    assert.match(log, /emoon: managed window id=1 size=320x200 count=1/)
    assert.match(log, /emoon: executed preload id=1 exposed=1/)
    assert.match(log, /emoon: executed renderer id=1 path=renderer\.js/)
    if (!anonymous) assert.match(log, /emoon: dispatched click id=1 target=toggle/)
    assert.deepEqual(hashDir(appDir), beforeHashes, `${label}: application directory changed during run`)
    if (menuQuit || process.argv.includes('--wm-close')) {
      const shortcut = menuQuit ? 'ctrl+q' : 'alt+F4'
      const close = spawnSync('xdotool', ['windowactivate', '--sync', String(win), 'key', shortcut])
      assert.equal(close.status, 0, close.stderr?.toString())
      assert.ok(await waitFor(() => exited, 5000), `${label}: ${shortcut} did not exit`)
      assert.equal(child.signalCode, null)
      assert.equal(child.exitCode, 0, readFileSync(stderrPath, "utf8"))
      if (menuQuit) assert.match(readFileSync(stderrPath, 'utf8'), /^fixture: before-quit$/m)
    }
    return { win, work, before, after }
  } finally {
    try { closeSync(fdOut) } catch {}
    try { closeSync(fdErr) } catch {}
    if (!exited) {
      child.kill('SIGTERM')
      const ended = await waitFor(() => exited, 5000)
      if (!ended) child.kill('SIGKILL')
    }
  }
}

// Change only the temporary fixture. Require a real click on the unnamed field,
// not just a key sequence reaching a pre-focused element.
function copyFixture(dir) {
  cpSync(fixture, dir, { recursive: true })
  if (!anonymous) return
  const html = join(dir, 'index.html')
  const source = readFileSync(html, 'utf8')
  assert.match(source, /<textarea id="toggle">/)
  writeFileSync(html, source.replace('#toggle {', 'textarea {')
    .replace('<textarea id="toggle">', '<textarea data-anonymous>'))
}

const tempRoot = mkdtempSync(join(process.env.TMPDIR || ROOT, '.app-dir-test-'))
try {
  const copyA = join(tempRoot, 'fixture-original')
  const copyB = join(tempRoot, 'moved-location', 'fixture-app')
  if (packed) {
    const dist = join(tempRoot, 'dist')
    copyFixture(join(dist, 'resources/app'))
    mkdirSync(copyA)
    const pack = spawnSync(join(ROOT, 'native/packed/build/emoon-pack'), [
      '--runtime', binary, '--dir', dist, '--out', join(copyA, 'app'),
    ])
    assert.equal(pack.status, 0, String(pack.error || pack.stderr))
    rmSync(dist, { recursive: true })
  } else copyFixture(copyA)
  const originalHash = hashDir(copyA)
  mkdirSync(join(tempRoot, 'moved-location'), { recursive: true })
  cpSync(copyA, copyB, { recursive: true })
  const results = []
  for (const [label, dir] of [['run-a', copyA], ['run-b-moved', copyB]]) {
    const r = await runOnce(label, dir, tempRoot)
    results.push({ label, statusPixel: r.after.pixel(10, 90) })
    // X11 window is gone after the process exits.
    const gone = await waitFor(() => findVisibleWindow('emoon AppDir Fixture') === null, 5000)
    assert.ok(gone, `${label}: native window remained after exit`)
  }
  assert.deepEqual(hashDir(copyA), originalHash)
  assert.deepEqual(hashDir(copyB), originalHash)
  console.log('App-dir minimal native window/input PASS:', JSON.stringify(results))
} finally {
  rmSync(tempRoot, { recursive: true, force: true })
}
