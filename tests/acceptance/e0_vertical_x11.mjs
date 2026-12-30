#!/usr/bin/env node
// E0 real X11/Xvfb vertical slice baseline on unmodified linked emoon:
// button click -> renderer JS -> preload contextBridge -> ipcRenderer.invoke
// -> main ipcMain.handle -> Promise resolve -> DOM update -> real X11 render
// -> clean app.quit() exit (code 0), repeated 5 consecutive times.
import assert from 'node:assert/strict'
import { spawn, spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { join, resolve } from 'node:path'

const ROOT = resolve(import.meta.dirname, '../..')
const args = process.argv.slice(2)
function opt(name, fallback) {
  const i = args.indexOf(name)
  return i >= 0 && i + 1 < args.length ? args[i + 1] : fallback
}

const binary = resolve(opt('--binary', join(ROOT, '_build/native/release/build/cmd/emoon/emoon.exe')))
const smokeBin = resolve(opt('--smoke', join(ROOT, 'native/libnode_shim/build/emoon_node_smoke')))
const fixture = resolve(opt('--fixture', join(ROOT, 'tests/fixtures/app-dir-e0-vertical')))
const outDir = resolve(opt('--out', join(ROOT, '_work/e0-vertical-verify')))
const runs = Number(opt('--runs', '5'))
const expectRendererBackend = opt('--expect-renderer-backend', '')
const expectPreloadBackend = opt('--expect-preload-backend', '')
const expectMainBackend = opt('--expect-main-backend', '')
const isStandaloneHeme = expectMainBackend === 'heme'

assert.ok(Number.isInteger(runs) && runs >= 1, `invalid --runs: ${runs}`)
assert.ok(existsSync(binary), `emoon binary not found: ${binary}`)
if (!isStandaloneHeme) {
  assert.ok(existsSync(smokeBin), `emoon_node_smoke not found (stub build rejected): ${smokeBin}`)
}
assert.ok(existsSync(join(fixture, 'package.json')), `fixture missing: ${fixture}`)
if (process.platform !== 'linux' || !process.env.DISPLAY) {
  throw Error('requires Linux X11 DISPLAY')
}

// Pre-flight linked-libnode identity gate (rejects stub builds; skipped on E3 standalone heme).
let smokeText = 'none (standalone heme)'
if (!isStandaloneHeme) {
  const smokeOut = spawnSync(smokeBin, [], { encoding: 'utf8' })
  assert.equal(smokeOut.status, 0, `emoon_node_smoke failed: ${smokeOut.stderr}`)
  smokeText = `${smokeOut.stdout}\n${smokeOut.stderr}`
  assert.match(smokeText, /version=libnode:/, `refusing stub shim: ${smokeText}`)
  assert.doesNotMatch(smokeText, /shim-stub:/, `stub shim detected: ${smokeText}`)
}

const lddOut = spawnSync('ldd', [binary], { encoding: 'utf8' })
assert.equal(lddOut.status, 0, `ldd failed: ${lddOut.stderr}`)
assert.doesNotMatch(lddOut.stdout, /libnode|libv8|electron|chromium|webkit/i, `unexpected dynamic JS dependency:\n${lddOut.stdout}`)

const binarySha256 = createHash('sha256').update(readFileSync(binary)).digest('hex')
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
  const pngPath = join(runDir, `${name}.png`)
  const png = spawnSync(process.execPath, [join(ROOT, 'scripts/xwd_to_png.mjs'), '--in', xwdPath, '--out', pngPath], {
    encoding: 'utf8',
    env: { ...process.env, TMPDIR: tmp },
  })
  assert.equal(png.status, 0, png.stderr)
  return { shot: parseXwd(xwdPath), pngPath, xwdPath }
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
    const click = spawnSync('xdotool', ['click', '1'], { encoding: 'utf8' })
    assert.equal(click.status, 0, click.stderr)
    return
  }
  throw Error(`could not place pointer over a stable window ${win}`)
}

rmSync(outDir, { recursive: true, force: true })
mkdirSync(outDir, { recursive: true })
const results = []
const BAR_X = 400
const STATUS_Y = 15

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
  child.stdout.on('data', (chunk) => { stdout += chunk; writeFileSync(stdoutLog, stdout) })
  child.stderr.on('data', (chunk) => { stderr += chunk; writeFileSync(stderrLog, stderr) })
  let exited = null
  child.once('exit', (code, signal) => { exited = { code, signal } })

  try {
    const win = await waitFor(() => {
      const w = findVisibleWindow(child.pid, 'emoon E0 Vertical')
      return w && w.width === 420 && w.height === 240 ? w : null
    }, 30000, 100, `run-${i} window`)

    const before = await waitFor(() => {
      const shot = capture(runDir, tmp, win.id, 'before')
      const rgb = shot.shot.pixel(BAR_X, STATUS_Y).slice(0, 3).join(',')
      return rgb === '22,27,34' ? shot : null
    }, 15000, 100, `run-${i} initial frame`)

    await clickOnce(win.id, 100, 70)

    const after = await waitFor(() => {
      const shot = capture(runDir, tmp, win.id, 'after')
      const rgb = shot.shot.pixel(BAR_X, STATUS_Y).slice(0, 3).join(',')
      return rgb === '130,80,223' ? shot : null
    }, 15000, 100, `run-${i} post-IPC rendered frame`)

    await waitFor(() => {
      const log = `${stdout}\n${stderr}`
      return /emoon: ipc stage window=1 .* channel="e0:compute" mode=live/.test(log) &&
        /emoon: ipc main-handler-start window=1 .* channel="e0:compute"/.test(log) &&
        /emoon: ipc main-handler-done window=1 .* channel="e0:compute" ok=true type=string/.test(log) &&
        /emoon: ipc preload-settled window=1 .* channel="e0:compute" ok=true type=string/.test(log)
    }, 10000, 50, `run-${i} compute IPC diagnostics`)

    await clickOnce(win.id, 100, 120)

    await waitFor(() => exited !== null, 15000, 50, `run-${i} clean exit`)
    assert.equal(exited.code, 0, `run-${i} expected exit code 0, got ${JSON.stringify(exited)}`)
    assert.equal(exited.signal, null, `run-${i} expected null signal, got ${JSON.stringify(exited)}`)

    const gone = await waitFor(
      () => findVisibleWindow(child.pid, 'emoon E0 Vertical') === null,
      5000,
      50,
      `run-${i} window close`,
    ).then(() => true).catch(() => false)
    assert.ok(gone, `run-${i} window remained visible after exit`)

    if (expectRendererBackend) {
      const log = `${stdout}\n${stderr}`
      const escaped = expectRendererBackend.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
      const re = new RegExp(`emoon: renderer_backend id=1 backend=${escaped} v8_renderer_contexts=0(?:\\s|$)`)
      assert.match(log, re, `run-${i} expected backend=${expectRendererBackend} with v8_renderer_contexts=0:\n${log}`)
    }

    if (expectMainBackend) {
      const log = `${stdout}\n${stderr}`
      const escaped = expectMainBackend.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
      const re = new RegExp(`emoon: main_backend backend=${escaped} libnode=false v8_main_contexts=0(?:\\s|$)`)
      assert.match(log, re, `run-${i} expected main backend=${expectMainBackend} with libnode=false v8_main_contexts=0:\n${log}`)
    }

    if (expectPreloadBackend) {
      const log = `${stdout}\n${stderr}`
      const escaped = expectPreloadBackend.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
      const re = new RegExp(`emoon: preload_backend id=1 backend=${escaped} v8_preload_contexts=0(?:\\s|$)`)
      assert.match(log, re, `run-${i} expected preload backend=${expectPreloadBackend} with v8_preload_contexts=0:\n${log}`)
    }

    results.push({
      run: i,
      status: 'PASS',
      durationMs: Date.now() - startedAt,
      beforeRgb: before.shot.pixel(BAR_X, STATUS_Y).slice(0, 3),
      afterRgb: after.shot.pixel(BAR_X, STATUS_Y).slice(0, 3),
      exit: exited,
      beforePng: before.pngPath,
      afterPng: after.pngPath,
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
  phase: expectMainBackend ? 'E3' : expectPreloadBackend ? 'E2' : expectRendererBackend ? 'E1' : 'E0',
  mainBackend: expectMainBackend || 'libnode',
  libnode: !isStandaloneHeme,
  v8MainContexts: expectMainBackend ? 0 : undefined,
  preloadBackend: expectPreloadBackend || 'v8',
  v8PreloadContexts: expectPreloadBackend ? 0 : undefined,
  rendererBackend: expectRendererBackend || 'v8',
  v8RendererContexts: expectRendererBackend ? 0 : undefined,
  binary,
  binarySha256,
  smokeVersion: smokeText.trim(),
  fixture,
  runs,
  passed: results.length,
  results,
}
writeFileSync(join(outDir, 'summary.json'), JSON.stringify(summary, null, 2) + '\n')
console.log(JSON.stringify(summary, null, 2))
