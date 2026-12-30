#!/usr/bin/env node
// E3 real X11/Xvfb acceptance test for pinned unmodified third-party Electron app
// (`electron/minimal-repro`, official Electron quick-start template) running on
// standalone Pure MoonBit `emoon-heme-standalone.exe` (0 libnode, 0 V8, 0 QuickJS).
import assert from 'node:assert/strict'
import { spawn, spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { join, resolve } from 'node:path'

const ROOT = resolve(import.meta.dirname, '../..')
const args = process.argv.slice(2)
function opt(name, fallback = '') {
  const i = args.indexOf(name)
  return i >= 0 && i + 1 < args.length ? args[i + 1] : fallback
}

const binary = resolve(opt('--binary', '/tmp/emoon-heme-standalone/emoon-heme-standalone.exe'))
const appDir = resolve(opt('--app-dir', '/tmp/third-party-minimal-repro'))
const expectedCommit = opt('--expected-commit', '')
const outDir = resolve(opt('--out', join(ROOT, '_work/e3-third-party-minimal-repro')))
const runs = Number(opt('--runs', '5'))
const expectBackend = opt('--expect-backend', 'heme')

assert.ok(expectBackend === 'heme' || expectBackend === 'libnode', `invalid --expect-backend: ${expectBackend}`)

assert.ok(Number.isInteger(runs) && runs >= 1, `invalid --runs: ${runs}`)
assert.ok(existsSync(binary), `emoon binary not found: ${binary}`)
assert.ok(existsSync(join(appDir, 'package.json')), `third-party app missing: ${appDir}`)
if (process.platform !== 'linux' || !process.env.DISPLAY) {
  throw Error('requires Linux X11 DISPLAY')
}

let actualCommit = ''
if (expectedCommit) {
  assert.ok(existsSync(join(appDir, '.git')), `expected git repository in ${appDir} to verify commit ${expectedCommit}`)
}
if (existsSync(join(appDir, '.git'))) {
  const rev = spawnSync('git', ['-C', appDir, 'rev-parse', 'HEAD'], { encoding: 'utf8' })
  assert.equal(rev.status, 0, `git rev-parse failed: ${rev.stderr}`)
  actualCommit = rev.stdout.trim()
  const st = spawnSync('git', ['-C', appDir, 'status', '--porcelain'], { encoding: 'utf8' })
  assert.equal(st.status, 0, `git status failed: ${st.stderr}`)
  assert.equal(st.stdout.trim(), '', `third-party app directory must be unmodified, got:\n${st.stdout}`)
  if (expectedCommit) {
    assert.equal(actualCommit, expectedCommit, `third-party commit mismatch: ${actualCommit} !== ${expectedCommit}`)
  }
}

const binarySha256 = createHash('sha256').update(readFileSync(binary)).digest('hex')
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

async function waitFor(fn, timeoutMs = 20000, intervalMs = 100, label = 'condition') {
  const deadline = Date.now() + timeoutMs
  while (Date.now() < deadline) {
    const value = await fn()
    if (value) return value
    await sleep(intervalMs)
  }
  throw Error(`timeout waiting for ${label}`)
}

function parseXwdStats(path) {
  const buf = readFileSync(path)
  const be = (off) => buf.readUInt32BE(off)
  const width = be(16), height = be(20), bpl = be(48), ncolors = be(76)
  const off = be(0) + ncolors * 12
  const colors = new Set()
  let nonWhitePixels = 0
  let nonBlackPixels = 0
  // Sample a dense grid across the rendered top-left content region where
  // `Hello World!` and version text render.
  for (let y = 0; y < Math.min(height, 260); y += 2) {
    for (let x = 0; x < Math.min(width, 640); x += 2) {
      const s = off + y * bpl + x * 4
      const r = buf[s + 2], g = buf[s + 1], b = buf[s]
      colors.add((r << 16) | (g << 8) | b)
      if (r < 250 || g < 250 || b < 250) nonWhitePixels++
      if (r > 5 || g > 5 || b > 5) nonBlackPixels++
    }
  }
  return { width, height, distinctColors: colors.size, nonWhitePixels, nonBlackPixels }
}

function capture(runDir, tmp, win, name) {
  const xwdPath = join(runDir, `${name}.xwd`)
  const r = spawnSync('xwd', ['-silent', '-id', String(win), '-out', xwdPath], { encoding: 'utf8' })
  assert.equal(r.status, 0, r.stderr)
  const pngPath = join(runDir, `${name}.png`)
  const png = spawnSync(process.execPath, [join(ROOT, 'scripts/xwd_to_png.mjs'), '--in', xwdPath, '--out', pngPath], {
    encoding: 'utf8',
    env: { ...process.env, TMPDIR: tmp },
  })
  assert.equal(png.status, 0, png.stderr)
  return { stats: parseXwdStats(xwdPath), pngPath, xwdPath }
}

function findVisibleWindow(pid) {
  const r = spawnSync('xdotool', ['search', '--onlyvisible', '--pid', String(pid)], { encoding: 'utf8' })
  if (r.status !== 0) return null
  const ids = r.stdout.trim().split(/\s+/).filter(Boolean)
  for (const id of ids) {
    const info = spawnSync('xwininfo', ['-id', id], { encoding: 'utf8' })
    const width = Number(/Width:\s+(\d+)/.exec(info.stdout)?.[1])
    const height = Number(/Height:\s+(\d+)/.exec(info.stdout)?.[1])
    const nameOut = spawnSync('xdotool', ['getwindowname', id], { encoding: 'utf8' })
    const title = (nameOut.stdout ?? '').trim()
    if (width === 800 && height === 600) {
      return { id, width, height, title }
    }
  }
  return null
}

function sendWmDeleteWindow(winId) {
  const py = [
    'import ctypes, os, sys',
    "x11 = ctypes.CDLL('libX11.so.6')",
    'x11.XOpenDisplay.restype = ctypes.c_void_p',
    'x11.XOpenDisplay.argtypes = [ctypes.c_char_p]',
    'x11.XInternAtom.restype = ctypes.c_ulong',
    'x11.XInternAtom.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_int]',
    'x11.XSendEvent.restype = ctypes.c_int',
    'x11.XSendEvent.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.c_int, ctypes.c_long, ctypes.c_void_p]',
    'x11.XFlush.argtypes = [ctypes.c_void_p]',
    'x11.XCloseDisplay.argtypes = [ctypes.c_void_p]',
    'class XClientMessageEvent(ctypes.Structure):',
    '  _fields_ = [("type", ctypes.c_int), ("serial", ctypes.c_ulong), ("send_event", ctypes.c_int), ("display", ctypes.c_void_p), ("window", ctypes.c_ulong), ("message_type", ctypes.c_ulong), ("format", ctypes.c_int), ("data", ctypes.c_long * 5), ("_pad", ctypes.c_long * 12)]',
    "dpy = x11.XOpenDisplay(os.environ['DISPLAY'].encode())",
    "assert dpy, 'XOpenDisplay failed'",
    'win = int(sys.argv[1])',
    "wm_protocols = x11.XInternAtom(dpy, b'WM_PROTOCOLS', 0)",
    "wm_delete = x11.XInternAtom(dpy, b'WM_DELETE_WINDOW', 0)",
    'ev = XClientMessageEvent()',
    'ev.type = 33',
    'ev.send_event = 1',
    'ev.display = dpy',
    'ev.window = win',
    'ev.message_type = wm_protocols',
    'ev.format = 32',
    'ev.data[0] = wm_delete',
    'ev.data[1] = 0',
    'rc = x11.XSendEvent(dpy, win, 0, 0, ctypes.byref(ev))',
    "assert rc != 0, 'XSendEvent failed'",
    'x11.XFlush(dpy)',
    'x11.XCloseDisplay(dpy)',
  ].join('\n')
  const r = spawnSync('python3', ['-c', py, String(winId)], { encoding: 'utf8' })
  assert.equal(r.status, 0, `WM_DELETE_WINDOW send failed: ${r.stderr}`)
}

rmSync(outDir, { recursive: true, force: true })
mkdirSync(outDir, { recursive: true })
const results = []

for (let i = 1; i <= runs; i++) {
  const runDir = join(outDir, `run-${i}`)
  const home = join(runDir, 'home')
  const tmp = join(runDir, 'tmp')
  const userdata = join(runDir, 'userdata')
  for (const dir of [runDir, home, tmp, userdata]) mkdirSync(dir, { recursive: true })
  const stdoutLog = join(runDir, 'stdout.log')
  const stderrLog = join(runDir, 'stderr.log')

  const stdbuf = existsSync('/usr/bin/stdbuf')
  const startedAt = Date.now()
  const child = spawn(
    stdbuf ? '/usr/bin/stdbuf' : binary,
    stdbuf ? ['-oL', '-eL', binary, '--app-dir', appDir] : ['--app-dir', appDir],
    {
      cwd: home,
      env: {
        PATH: '/usr/bin:/bin',
        HOME: home,
        TMPDIR: tmp,
        LANG: 'C.UTF-8',
        DISPLAY: process.env.DISPLAY,
        XAUTHORITY: process.env.XAUTHORITY,
        EMOON_USER_DATA_DIR: userdata,
      },
      stdio: ['ignore', 'pipe', 'pipe'],
    },
  )
  let stdout = '', stderr = ''
  child.stdout.on('data', (chunk) => { stdout += chunk; writeFileSync(stdoutLog, stdout) })
  child.stderr.on('data', (chunk) => { stderr += chunk; writeFileSync(stderrLog, stderr) })
  let exited = null
  child.once('exit', (code, signal) => { exited = { code, signal } })

  try {
    const win = await waitFor(() => findVisibleWindow(child.pid), 30000, 100, `run-${i} 800x600 X11 window`)

    // Wait for non-blank rendered frame (text glyphs drawn on background).
    const rendered = await waitFor(() => {
      const cap = capture(runDir, tmp, win.id, 'rendered')
      if (cap.stats.distinctColors >= 2 && cap.stats.nonWhitePixels > 50 && cap.stats.nonBlackPixels > 50) {
        return cap
      }
      return null
    }, 15000, 150, `run-${i} non-blank rendered frame`)

    // Send real ICCCM X11 WM_DELETE_WINDOW ClientMessage directly to the
    // window (works on bare Xvfb without an EWMH window manager) so unmodified
    // main.js receives window-all-closed and calls app.quit().
    sendWmDeleteWindow(win.id)

    await waitFor(() => exited !== null, 15000, 50, `run-${i} clean exit after WM_DELETE_WINDOW`)
    assert.equal(exited.code, 0, `run-${i} expected exit code 0, got ${JSON.stringify(exited)}\n${stdout}\n${stderr}`)
    assert.equal(exited.signal, null, `run-${i} expected null signal, got ${JSON.stringify(exited)}`)

    const log = `${stdout}\n${stderr}`
    if (expectBackend === 'heme') {
      assert.match(log, /emoon: main_backend backend=heme libnode=false v8_main_contexts=0(?:\s|$)/, `missing heme main marker:\n${log}`)
      assert.match(log, /emoon: preload_backend id=1 backend=heme v8_preload_contexts=0(?:\s|$)/, `missing heme preload marker:\n${log}`)
      assert.match(log, /emoon: renderer_backend id=1 backend=heme v8_renderer_contexts=0(?:\s|$)/, `missing heme renderer marker:\n${log}`)
    }

    results.push({
      run: i,
      status: 'PASS',
      durationMs: Date.now() - startedAt,
      window: { width: win.width, height: win.height, title: win.title },
      renderStats: rendered.stats,
      exit: exited,
      renderedPng: rendered.pngPath,
    })
  } catch (err) {
    if (exited === null) {
      child.kill('SIGTERM')
      await sleep(300)
      if (exited === null) child.kill('SIGKILL')
    }
    throw err
  }
}

const summary = {
  phase: expectBackend === 'heme' ? 'E3-third-party-unmodified' : 'E4-third-party-libnode',
  app: 'electron/minimal-repro',
  commit: actualCommit,
  unmodified: true,
  mainBackend: expectBackend,
  preloadBackend: expectBackend === 'heme' ? 'heme' : 'v8',
  rendererBackend: expectBackend === 'heme' ? 'heme' : 'v8',
  libnode: expectBackend !== 'heme',
  v8MainContexts: expectBackend === 'heme' ? 0 : undefined,
  v8PreloadContexts: expectBackend === 'heme' ? 0 : undefined,
  v8RendererContexts: expectBackend === 'heme' ? 0 : undefined,
  binary,
  binarySha256,
  runs,
  passed: results.length,
  results,
}
writeFileSync(join(outDir, 'summary.json'), JSON.stringify(summary, null, 2) + '\n')
console.log(JSON.stringify(summary, null, 2))
