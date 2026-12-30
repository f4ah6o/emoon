#!/usr/bin/env node
// E2 real X11/Xvfb explicit-only contextBridge negative-control & send/on/removeListener test.
import assert from 'node:assert/strict'
import { spawn, spawnSync } from 'node:child_process'
import { existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { join, resolve } from 'node:path'

const ROOT = resolve(import.meta.dirname, '../..')
const args = process.argv.slice(2)
function opt(name, fallback) {
  const i = args.indexOf(name)
  return i >= 0 && i + 1 < args.length ? args[i + 1] : fallback
}

const binary = resolve(opt('--binary', join(ROOT, '_build/native/release/build/cmd/emoon/emoon.exe')))
const fixture = resolve(opt('--fixture', join(ROOT, 'tests/fixtures/app-dir-e2-isolation')))
const outDir = resolve(opt('--out', join(ROOT, '_work/e2-isolation-verify')))
const expectBackend = opt('--expect-backend', 'heme')

assert.ok(existsSync(binary), `emoon binary not found: ${binary}`)
assert.ok(existsSync(join(fixture, 'package.json')), `fixture missing: ${fixture}`)
if (process.platform !== 'linux' || !process.env.DISPLAY) {
  throw Error('requires Linux X11 DISPLAY')
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
async function waitFor(fn, timeoutMs = 15000, intervalMs = 50, label = 'condition') {
  const deadline = Date.now() + timeoutMs
  while (Date.now() < deadline) {
    const value = await fn()
    if (value) return value
    await sleep(intervalMs)
  }
  throw Error(`timeout waiting for ${label}`)
}

function parseXwd(path) {
  const buf = readFileSync(path)
  const be = (off) => buf.readUInt32BE(off)
  const width = be(16), height = be(20), bpl = be(48), ncolors = be(76)
  const off = be(0) + ncolors * 12
  const pixel = (x, y) => {
    const s = off + y * bpl + x * 4
    return [buf[s + 2], buf[s + 1], buf[s], 255]
  }
  return { width, height, pixel }
}

function capture(runDir, tmp, win, name) {
  const xwdPath = join(runDir, `${name}.xwd`)
  const r = spawnSync('xwd', ['-silent', '-id', String(win), '-out', xwdPath], { encoding: 'utf8' })
  assert.equal(r.status, 0, r.stderr)
  return parseXwd(xwdPath)
}

function findVisibleWindow(pid, title) {
  const r = spawnSync('xdotool', ['search', '--onlyvisible', '--pid', String(pid), '--name', `^${title}$`], { encoding: 'utf8' })
  if (r.status !== 0) return null
  const id = r.stdout.trim().split(/\s+/).filter(Boolean)[0]
  if (!id) return null
  const info = spawnSync('xwininfo', ['-id', id], { encoding: 'utf8' })
  const width = Number(/Width:\s+(\d+)/.exec(info.stdout)?.[1])
  const height = Number(/Height:\s+(\d+)/.exec(info.stdout)?.[1])
  return { id, width, height }
}

async function clickOnce(win, x, y) {
  for (let attempt = 0; attempt < 12; attempt++) {
    spawnSync('xdotool', ['windowactivate', '--sync', String(win)], { encoding: 'utf8', timeout: 1500 })
    spawnSync('xdotool', ['windowraise', String(win)], { encoding: 'utf8' })
    spawnSync('xdotool', ['windowfocus', '--sync', String(win)], { encoding: 'utf8', timeout: 1500 })
    if ((spawnSync('xdotool', ['getwindowfocus'], { encoding: 'utf8' }).stdout ?? '').trim() !== String(win)) {
      await sleep(100)
      continue
    }
    spawnSync('xdotool', ['mousemove', '--window', String(win), String(x), String(y)], { encoding: 'utf8' })
    const loc = spawnSync('xdotool', ['getmouselocation', '--shell'], { encoding: 'utf8' }).stdout ?? ''
    const under = /WINDOW=(\d+)/.exec(loc)?.[1]
    if (under !== String(win)) continue
    const click = spawnSync('xdotool', ['click', '1'], { encoding: 'utf8' })
    assert.equal(click.status, 0, click.stderr)
    return
  }
  throw Error(`could not click window ${win}`)
}

rmSync(outDir, { recursive: true, force: true })
const home = join(outDir, 'home')
const tmp = join(outDir, 'tmp')
const userdata = join(outDir, 'userdata')
for (const dir of [outDir, home, tmp, userdata]) mkdirSync(dir, { recursive: true })

const stdbuf = existsSync('/usr/bin/stdbuf')
const child = spawn(
  stdbuf ? '/usr/bin/stdbuf' : binary,
  stdbuf ? ['-oL', '-eL', binary, '--app-dir', fixture] : ['--app-dir', fixture],
  {
    cwd: home,
    env: {
      PATH: '/usr/bin:/bin',
      HOME: home,
      TMPDIR: tmp,
      LANG: 'C.UTF-8',
      DISPLAY: process.env.DISPLAY,
      XAUTHORITY: process.env.XAUTHORITY,
      EMOON_IPC_DIAGNOSTICS: '1',
      EMOON_USER_DATA_DIR: userdata,
    },
    stdio: ['ignore', 'pipe', 'pipe'],
  },
)
let stdout = '', stderr = ''
child.stdout.on('data', (c) => { stdout += c; writeFileSync(join(outDir, 'stdout.log'), stdout) })
child.stderr.on('data', (c) => { stderr += c; writeFileSync(join(outDir, 'stderr.log'), stderr) })
let exited = null
child.once('exit', (code, signal) => { exited = { code, signal } })

try {
  const win = await waitFor(() => {
    const w = findVisibleWindow(child.pid, 'emoon E2 Isolation')
    return w && w.width === 420 && w.height === 240 ? w : null
  }, 30000, 100, 'E2 isolation window')

  await waitFor(() => {
    const shot = capture(outDir, tmp, win.id, 'before')
    return shot.pixel(400, 15).slice(0, 3).join(',') === '22,27,34'
  }, 15000, 100, 'initial dark bar')

  await clickOnce(win.id, 100, 80)

  const afterRgb = await waitFor(() => {
    const shot = capture(outDir, tmp, win.id, 'after')
    const rgb = shot.pixel(400, 15).slice(0, 3)
    if (rgb.join(',') === '207,34,46') {
      throw Error(`E2 isolation check failed in renderer (red bar):\n${stdout}\n${stderr}`)
    }
    return rgb.join(',') === '35,134,54' ? rgb : null
  }, 15000, 100, 'E2 green pass bar')

  await clickOnce(win.id, 100, 130)
  await waitFor(() => exited !== null, 15000, 50, 'clean exit')
  assert.equal(exited.code, 0, `expected exit 0, got ${JSON.stringify(exited)}`)
  assert.equal(exited.signal, null)

  const log = `${stdout}\n${stderr}`
  if (expectBackend) {
    const escaped = expectBackend.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
    assert.match(log, new RegExp(`emoon: preload_backend id=1 backend=${escaped} v8_preload_contexts=0(?:\\s|$)`))
    assert.match(log, new RegExp(`emoon: renderer_backend id=1 backend=${escaped} v8_renderer_contexts=0(?:\\s|$)`))
  }

  const summary = {
    phase: 'E2-isolation',
    backend: expectBackend,
    v8PreloadContexts: 0,
    v8RendererContexts: 0,
    afterRgb,
    exit: exited,
    status: 'PASS',
  }
  writeFileSync(join(outDir, 'summary.json'), JSON.stringify(summary, null, 2) + '\n')
  console.log(JSON.stringify(summary, null, 2))
} catch (err) {
  if (exited === null) {
    child.kill('SIGTERM')
    await sleep(300)
    if (exited === null) child.kill('SIGKILL')
  }
  throw err
}
