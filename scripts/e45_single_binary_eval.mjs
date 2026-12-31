#!/usr/bin/env node
// Phase E4.5: Pure MoonBit heme standalone + embedded-app single-binary
// verification harness (Linux x86_64 X11/Xvfb).
//
// Proves that single-file executables built from `emoon-heme-standalone.exe`
// + `emoon-pack` run in an empty isolated working directory (independent of
// the original app directory, with empty PATH and zero child JS processes)
// through launch -> first frame -> Preload/Renderer/Main IPC -> clean exit,
// for both the minimal vertical IPC fixture and the pinned unmodified
// third-party Electron app (`electron/minimal-repro`), plus fail-closed
// negative controls (corrupt payload, corrupt footer, invalid entry).
import assert from 'node:assert/strict'
import { spawn, spawnSync } from 'node:child_process'
import {
  chmodSync,
  copyFileSync,
  cpSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readdirSync,
  readFileSync,
  realpathSync,
  rmSync,
  writeFileSync,
} from 'node:fs'
import os from 'node:os'
import { basename, join, resolve } from 'node:path'
import { performance } from 'node:perf_hooks'
import { parsePackedV1Metadata } from './bench/distribution.mjs'

const ROOT = resolve(import.meta.dirname, '..')
const args = process.argv.slice(2)
function opt(name, fallback = '') {
  const i = args.indexOf(name)
  return i >= 0 && i + 1 < args.length ? args[i + 1] : fallback
}
const hasFlag = (name) => args.includes(name)

const defaultRuntime = existsSync(join(ROOT, '_build/native/release/build/f4ah6o/emoon/cmd/emoon/emoon.exe'))
  ? join(ROOT, '_build/native/release/build/f4ah6o/emoon/cmd/emoon/emoon.exe')
  : join(ROOT, '_build/native/release/build/cmd/emoon/emoon.exe')
const runtimeArg = opt('--runtime', defaultRuntime)
const runtimeBin = realpathSync(resolve(runtimeArg))
const packerBin = resolve(opt('--packer', join(ROOT, 'native/packed/build/emoon-pack')))
const verticalPackedArg = opt('--vertical-packed', '')
const verticalFixture = resolve(opt('--vertical-fixture', join(ROOT, 'tests/fixtures/app-dir-e0-vertical')))
const thirdPartyDir = resolve(opt('--third-party-dir', '/tmp/third-party-minimal-repro'))
const expectedThirdPartyCommit = opt('--expected-third-party-commit', '')
const deleteThirdPartyDir = hasFlag('--delete-third-party-dir')
const runs = Number(opt('--runs', '5'))
const packLevel = Number(opt('--pack-level', '3'))
const outDir = resolve(opt('--out', join(ROOT, '_work/e45-single-binary')))

assert.ok(existsSync(runtimeBin), `runtime binary missing: ${runtimeBin}`)
assert.ok(existsSync(packerBin), `emoon-pack binary missing: ${packerBin}`)
assert.ok(existsSync(join(verticalFixture, 'package.json')), `vertical fixture missing: ${verticalFixture}`)
assert.ok(existsSync(join(thirdPartyDir, 'package.json')), `third-party app missing: ${thirdPartyDir}`)
assert.ok(Number.isInteger(runs) && runs >= 1, `invalid --runs: ${runs}`)
assert.ok(Number.isInteger(packLevel) && packLevel >= 1 && packLevel <= 19, `invalid --pack-level: ${packLevel}`)
if (process.platform !== 'linux' || !process.env.DISPLAY) {
  throw Error('requires Linux X11 DISPLAY')
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
const round2 = (n) => Number(n.toFixed(2))

function summarizeMetric(values) {
  const sorted = [...values].sort((a, b) => a - b)
  const n = sorted.length
  const mid = Math.floor(n / 2)
  const p50 = n % 2 === 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2
  const p95Idx = Math.min(n - 1, Math.ceil(n * 0.95) - 1)
  const mean = sorted.reduce((a, b) => a + b, 0) / n
  return {
    n,
    min: round2(sorted[0]),
    p50: round2(p50),
    mean: round2(mean),
    p95: round2(sorted[p95Idx]),
    max: round2(sorted[n - 1]),
  }
}

function readProcMemoryKb(pid) {
  try {
    const status = readFileSync(`/proc/${pid}/status`, 'utf8')
    const rss = Number(/^VmRSS:\s+(\d+)\s+kB/m.exec(status)?.[1] ?? 0)
    const hwm = Number(/^VmHWM:\s+(\d+)\s+kB/m.exec(status)?.[1] ?? 0)
    return { vmRssKb: rss, vmHwmKb: hwm }
  } catch {
    return null
  }
}

function findChildPids(parentPid) {
  const children = []
  for (const entry of readdirSync('/proc')) {
    if (!/^\d+$/.test(entry)) continue
    try {
      const status = readFileSync(`/proc/${entry}/status`, 'utf8')
      const m = /^PPid:\s+(\d+)/m.exec(status)
      if (m && Number(m[1]) === parentPid) {
        const name = /^Name:\s+(.+)/m.exec(status)?.[1]?.trim() ?? 'unknown'
        children.push({ pid: Number(entry), name })
      }
    } catch {
      // Process may have exited concurrently.
    }
  }
  return children
}

async function waitFor(fn, timeoutMs = 20000, intervalMs = 20, label = 'condition') {
  const deadline = Date.now() + timeoutMs
  while (Date.now() < deadline) {
    const value = await fn()
    if (value) return value
    await sleep(intervalMs)
  }
  throw Error(`timeout waiting for ${label}`)
}

function parseXwdPixel(path, x, y) {
  const buf = readFileSync(path)
  const be = (off) => buf.readUInt32BE(off)
  const bpl = be(48)
  const ncolors = be(76)
  const off = be(0) + ncolors * 12
  const s = off + y * bpl + x * 4
  return `${buf[s + 2]},${buf[s + 1]},${buf[s]}`
}

function parseXwdStats(path) {
  const buf = readFileSync(path)
  const be = (off) => buf.readUInt32BE(off)
  const width = be(16)
  const height = be(20)
  const bpl = be(48)
  const ncolors = be(76)
  const off = be(0) + ncolors * 12
  const colors = new Set()
  let nonWhitePixels = 0
  let nonBlackPixels = 0
  for (let y = 0; y < Math.min(height, 260); y += 2) {
    for (let x = 0; x < Math.min(width, 640); x += 2) {
      const s = off + y * bpl + x * 4
      const r = buf[s + 2]
      const g = buf[s + 1]
      const b = buf[s]
      colors.add((r << 16) | (g << 8) | b)
      if (r < 250 || g < 250 || b < 250) nonWhitePixels++
      if (r > 5 || g > 5 || b > 5) nonBlackPixels++
    }
  }
  return { width, height, distinctColors: colors.size, nonWhitePixels, nonBlackPixels }
}

function savePngFromXwd(xwdPath, pngPath, tmpDir) {
  const png = spawnSync(process.execPath, [join(ROOT, 'scripts/xwd_to_png.mjs'), '--in', xwdPath, '--out', pngPath], {
    encoding: 'utf8',
    env: { ...process.env, TMPDIR: tmpDir },
  })
  assert.equal(png.status, 0, png.stderr)
}

function findVisibleWindow(pid, expectedWidth, expectedHeight, exactTitle = '') {
  const argv = exactTitle
    ? ['search', '--onlyvisible', '--pid', String(pid), '--name', `^${exactTitle}$`]
    : ['search', '--onlyvisible', '--pid', String(pid)]
  const r = spawnSync('xdotool', argv, { encoding: 'utf8' })
  if (r.status !== 0) return null
  const ids = r.stdout.trim().split(/\s+/).filter(Boolean)
  for (const id of ids) {
    const info = spawnSync('xwininfo', ['-id', id], { encoding: 'utf8' })
    const width = Number(/Width:\s+(\d+)/.exec(info.stdout)?.[1])
    const height = Number(/Height:\s+(\d+)/.exec(info.stdout)?.[1])
    if (width === expectedWidth && height === expectedHeight) {
      const nameOut = spawnSync('xdotool', ['getwindowname', id], { encoding: 'utf8' })
      return { id, width, height, title: (nameOut.stdout ?? '').trim() }
    }
  }
  return null
}

async function clickOnce(win, x, y) {
  for (let attempt = 0; attempt < 12; attempt++) {
    spawnSync('xdotool', ['windowactivate', '--sync', String(win)], { encoding: 'utf8', timeout: 1500 })
    spawnSync('xdotool', ['windowraise', String(win)], { encoding: 'utf8' })
    spawnSync('xdotool', ['windowfocus', '--sync', String(win)], { encoding: 'utf8', timeout: 1500 })
    if ((spawnSync('xdotool', ['getwindowfocus'], { encoding: 'utf8' }).stdout ?? '').trim() !== String(win)) {
      await sleep(50)
      continue
    }
    spawnSync('xdotool', ['mousemove', '--window', String(win), String(x), String(y)], { encoding: 'utf8' })
    const loc = spawnSync('xdotool', ['getmouselocation', '--shell'], { encoding: 'utf8' }).stdout ?? ''
    const under = /WINDOW=(\d+)/.exec(loc)?.[1]
    if (under !== String(win)) {
      await sleep(50)
      continue
    }
    const click = spawnSync('xdotool', ['click', '1'], { encoding: 'utf8' })
    assert.equal(click.status, 0, click.stderr)
    return
  }
  throw Error(`could not click window ${win}`)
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

function packAppDir(srcAppDir, outBinPath) {
  const stageDir = mkdtempSync(join(os.tmpdir(), 'emoon-e45-stage-'))
  try {
    mkdirSync(join(stageDir, 'resources'), { recursive: true })
    cpSync(srcAppDir, join(stageDir, 'resources', 'app'), {
      recursive: true,
      filter: (p) => basename(p) !== '.git',
    })
    const res = spawnSync(
      packerBin,
      ['--runtime', runtimeBin, '--dir', stageDir, '--level', String(packLevel), '--out', outBinPath],
      { encoding: 'utf8', maxBuffer: 16 * 1024 * 1024 },
    )
    assert.equal(res.status, 0, `emoon-pack failed: ${res.stderr || res.stdout}`)
    chmodSync(outBinPath, 0o755)
  } finally {
    rmSync(stageDir, { recursive: true, force: true })
  }
}

function runNoLibnodeAudit(binPath, auditOutPath) {
  const r = spawnSync(
    process.execPath,
    [join(ROOT, 'scripts/audit_no_libnode.mjs'), '--binary', binPath, '--out', auditOutPath],
    { encoding: 'utf8', maxBuffer: 16 * 1024 * 1024 },
  )
  assert.equal(r.status, 0, `audit_no_libnode failed for ${binPath}:\n${r.stderr}\n${r.stdout}`)
  const report = JSON.parse(readFileSync(auditOutPath, 'utf8'))
  assert.equal(report.passed, true, `audit report not passed for ${binPath}`)
  assert.equal(report.totalFindingCategories, 0, `prohibited findings in ${binPath}`)
  return report
}

function describePackedBinary(binPath, auditReport) {
  const meta = parsePackedV1Metadata(binPath)
  return {
    path: binPath,
    sha256: auditReport.sha256,
    totalBytes: meta.totalBytes,
    totalMiB: round2(meta.totalBytes / (1024 * 1024)),
    runtimeBytes: meta.runtimeBytes,
    imageBytes: meta.imageBytes,
    payloadBytes: meta.payloadBytes,
    manifestBytes: meta.manifestBytes,
    footerBytes: meta.footerBytes,
    entryCount: meta.entryCount,
    neededLibsCount: auditReport.neededLibs.length,
    prohibitedFindingCategories: auditReport.totalFindingCategories,
  }
}

function verifyCachePublished(xdgCacheHome) {
  const base = join(xdgCacheHome, 'emoon', 'packed-v1')
  assert.ok(existsSync(base), `expected extraction cache dir missing: ${base}`)
  const hashes = readdirSync(base).filter((d) => /^[0-9a-f]{64}$/.test(d))
  assert.equal(hashes.length, 1, `expected exactly 1 extracted hash dir, found: ${JSON.stringify(hashes)}`)
  const pkgPath = join(base, hashes[0], 'resources', 'app', 'package.json')
  assert.ok(existsSync(pkgPath), `extracted package.json missing: ${pkgPath}`)
  return hashes[0]
}

async function runVerticalPackedSample({ binPath, cwdDir, sampleDir, xdgCacheHome, cacheState, saveEvidence }) {
  const home = join(sampleDir, 'home')
  const tmp = join(sampleDir, 'tmp')
  const userdata = join(sampleDir, 'userdata')
  const emptyPathDir = join(sampleDir, 'empty-path')
  for (const dir of [sampleDir, home, tmp, userdata, emptyPathDir, xdgCacheHome]) {
    mkdirSync(dir, { recursive: true })
  }
  const xwdBefore = join(sampleDir, 'before.xwd')
  const xwdAfter = join(sampleDir, 'after.xwd')
  const stdbuf = existsSync('/usr/bin/stdbuf')

  const t0 = performance.now()
  const child = spawn(
    stdbuf ? '/usr/bin/stdbuf' : binPath,
    stdbuf ? ['-oL', '-eL', binPath] : [],
    {
      cwd: cwdDir,
      env: {
        PATH: emptyPathDir,
        HOME: home,
        XDG_CACHE_HOME: xdgCacheHome,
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

  let stdout = ''
  let stderr = ''
  child.stdout.on('data', (chunk) => { stdout += chunk })
  child.stderr.on('data', (chunk) => { stderr += chunk })
  let exited = null
  let tExit = 0
  child.once('exit', (code, signal) => {
    tExit = performance.now()
    exited = { code, signal }
  })

  try {
    const win = await waitFor(
      () => findVisibleWindow(child.pid, 420, 240, 'emoon E0 Vertical'),
      30000,
      15,
      `vertical(${cacheState}) window`,
    )
    const tWin = performance.now()

    await waitFor(() => {
      const r = spawnSync('xwd', ['-silent', '-id', String(win.id), '-out', xwdBefore], { encoding: 'utf8' })
      if (r.status !== 0) return false
      return parseXwdPixel(xwdBefore, 400, 15) === '22,27,34'
    }, 15000, 20, `vertical(${cacheState}) initial frame`)
    const tFirstFrame = performance.now()

    if (saveEvidence) savePngFromXwd(xwdBefore, join(sampleDir, 'before.png'), tmp)
    const childrenBeforeIpc = findChildPids(child.pid)
    assert.deepEqual(childrenBeforeIpc, [], `unexpected child processes before IPC: ${JSON.stringify(childrenBeforeIpc)}`)

    const tClickStart = performance.now()
    await clickOnce(win.id, 100, 70)
    await waitFor(() => {
      const r = spawnSync('xwd', ['-silent', '-id', String(win.id), '-out', xwdAfter], { encoding: 'utf8' })
      if (r.status !== 0) return false
      return parseXwdPixel(xwdAfter, 400, 15) === '130,80,223'
    }, 15000, 20, `vertical(${cacheState}) post-IPC frame`)
    const tIpcRender = performance.now()

    if (saveEvidence) savePngFromXwd(xwdAfter, join(sampleDir, 'after.png'), tmp)

    await waitFor(() => {
      const log = `${stdout}\n${stderr}`
      return /emoon: ipc stage window=1 .* channel="e0:compute" mode=live/.test(log) &&
        /emoon: ipc main-handler-start window=1 .* channel="e0:compute"/.test(log) &&
        /emoon: ipc main-handler-done window=1 .* channel="e0:compute" ok=true type=string/.test(log) &&
        /emoon: ipc preload-settled window=1 .* channel="e0:compute" ok=true type=string/.test(log)
    }, 10000, 25, `vertical(${cacheState}) compute IPC diagnostics`)

    const childrenAfterIpc = findChildPids(child.pid)
    assert.deepEqual(childrenAfterIpc, [], `unexpected child processes after IPC: ${JSON.stringify(childrenAfterIpc)}`)

    const mem = readProcMemoryKb(child.pid)
    assert.ok(mem && mem.vmHwmKb > 0, `failed to sample /proc/${child.pid}/status`)

    const tQuitStart = performance.now()
    await clickOnce(win.id, 100, 120)
    await waitFor(() => exited !== null, 15000, 20, `vertical(${cacheState}) clean exit`)
    assert.equal(exited.code, 0, `expected exit 0, got ${JSON.stringify(exited)}\n${stdout}\n${stderr}`)
    assert.equal(exited.signal, null, `expected null signal, got ${JSON.stringify(exited)}`)

    const log = `${stdout}\n${stderr}`
    assert.match(log, /emoon: main_backend backend=heme libnode=false v8_main_contexts=0(?:\s|$)/)
    assert.match(log, /emoon: preload_backend id=1 backend=heme v8_preload_contexts=0(?:\s|$)/)
    assert.match(log, /emoon: renderer_backend id=1 backend=heme v8_renderer_contexts=0(?:\s|$)/)

    const cacheKey = verifyCachePublished(xdgCacheHome)
    if (saveEvidence) {
      writeFileSync(join(sampleDir, 'stdout.log'), stdout)
      writeFileSync(join(sampleDir, 'stderr.log'), stderr)
    }

    return {
      status: 'PASS',
      cacheState,
      cacheKey,
      childProcessesObserved: 0,
      launchToWindowMs: round2(tWin - t0),
      launchToFirstFrameMs: round2(tFirstFrame - t0),
      clickToIpcRenderMs: round2(tIpcRender - tClickStart),
      quitToExitMs: round2(tExit - tQuitStart),
      totalLifecycleMs: round2(tExit - t0),
      vmRssKb: mem.vmRssKb,
      peakRssKb: mem.vmHwmKb,
      exit: exited,
    }
  } catch (err) {
    if (exited === null) {
      try { child.kill('SIGTERM') } catch {}
      await sleep(300)
      if (exited === null) {
        try { child.kill('SIGKILL') } catch {}
      }
    }
    writeFileSync(join(sampleDir, 'stdout.log'), stdout)
    writeFileSync(join(sampleDir, 'stderr.log'), stderr)
    throw err
  } finally {
    rmSync(xwdBefore, { force: true })
    rmSync(xwdAfter, { force: true })
  }
}

async function runThirdPartyPackedSample({ binPath, cwdDir, sampleDir, xdgCacheHome, cacheState, saveEvidence }) {
  const home = join(sampleDir, 'home')
  const tmp = join(sampleDir, 'tmp')
  const userdata = join(sampleDir, 'userdata')
  const emptyPathDir = join(sampleDir, 'empty-path')
  for (const dir of [sampleDir, home, tmp, userdata, emptyPathDir, xdgCacheHome]) {
    mkdirSync(dir, { recursive: true })
  }
  const xwdPath = join(sampleDir, 'rendered.xwd')
  const stdbuf = existsSync('/usr/bin/stdbuf')

  const t0 = performance.now()
  const child = spawn(
    stdbuf ? '/usr/bin/stdbuf' : binPath,
    stdbuf ? ['-oL', '-eL', binPath] : [],
    {
      cwd: cwdDir,
      env: {
        PATH: emptyPathDir,
        HOME: home,
        XDG_CACHE_HOME: xdgCacheHome,
        TMPDIR: tmp,
        LANG: 'C.UTF-8',
        DISPLAY: process.env.DISPLAY,
        XAUTHORITY: process.env.XAUTHORITY,
        EMOON_USER_DATA_DIR: userdata,
      },
      stdio: ['ignore', 'pipe', 'pipe'],
    },
  )

  let stdout = ''
  let stderr = ''
  child.stdout.on('data', (chunk) => { stdout += chunk })
  child.stderr.on('data', (chunk) => { stderr += chunk })
  let exited = null
  let tExit = 0
  child.once('exit', (code, signal) => {
    tExit = performance.now()
    exited = { code, signal }
  })

  try {
    const win = await waitFor(
      () => findVisibleWindow(child.pid, 800, 600),
      30000,
      15,
      `third-party(${cacheState}) 800x600 window`,
    )
    const tWin = performance.now()

    const renderStats = await waitFor(() => {
      const r = spawnSync('xwd', ['-silent', '-id', String(win.id), '-out', xwdPath], { encoding: 'utf8' })
      if (r.status !== 0) return null
      const stats = parseXwdStats(xwdPath)
      if (stats.distinctColors >= 2 && stats.nonWhitePixels > 50 && stats.nonBlackPixels > 50) {
        return stats
      }
      return null
    }, 15000, 25, `third-party(${cacheState}) non-blank rendered frame`)
    const tFirstFrame = performance.now()

    if (saveEvidence) savePngFromXwd(xwdPath, join(sampleDir, 'rendered.png'), tmp)
    const children = findChildPids(child.pid)
    assert.deepEqual(children, [], `unexpected child processes: ${JSON.stringify(children)}`)

    const mem = readProcMemoryKb(child.pid)
    assert.ok(mem && mem.vmHwmKb > 0, `failed to sample /proc/${child.pid}/status`)

    const tQuitStart = performance.now()
    sendWmDeleteWindow(win.id)
    await waitFor(() => exited !== null, 15000, 20, `third-party(${cacheState}) clean exit`)
    assert.equal(exited.code, 0, `expected exit 0, got ${JSON.stringify(exited)}\n${stdout}\n${stderr}`)
    assert.equal(exited.signal, null, `expected null signal, got ${JSON.stringify(exited)}`)

    const log = `${stdout}\n${stderr}`
    assert.match(log, /emoon: main_backend backend=heme libnode=false v8_main_contexts=0(?:\s|$)/)
    assert.match(log, /emoon: preload_backend id=1 backend=heme v8_preload_contexts=0(?:\s|$)/)
    assert.match(log, /emoon: renderer_backend id=1 backend=heme v8_renderer_contexts=0(?:\s|$)/)

    const cacheKey = verifyCachePublished(xdgCacheHome)
    if (saveEvidence) {
      writeFileSync(join(sampleDir, 'stdout.log'), stdout)
      writeFileSync(join(sampleDir, 'stderr.log'), stderr)
    }

    return {
      status: 'PASS',
      cacheState,
      cacheKey,
      childProcessesObserved: 0,
      window: { width: win.width, height: win.height, title: win.title },
      renderStats,
      launchToWindowMs: round2(tWin - t0),
      launchToFirstFrameMs: round2(tFirstFrame - t0),
      quitToExitMs: round2(tExit - tQuitStart),
      totalLifecycleMs: round2(tExit - t0),
      vmRssKb: mem.vmRssKb,
      peakRssKb: mem.vmHwmKb,
      exit: exited,
    }
  } catch (err) {
    if (exited === null) {
      try { child.kill('SIGTERM') } catch {}
      await sleep(300)
      if (exited === null) {
        try { child.kill('SIGKILL') } catch {}
      }
    }
    writeFileSync(join(sampleDir, 'stdout.log'), stdout)
    writeFileSync(join(sampleDir, 'stderr.log'), stderr)
    throw err
  } finally {
    rmSync(xwdPath, { force: true })
  }
}

function runFailClosedNegativeControl(name, binPath, negDir, expectedPattern, expectNoCache) {
  const home = join(negDir, 'home')
  const cache = join(negDir, 'cache')
  const tmp = join(negDir, 'tmp')
  const userdata = join(negDir, 'userdata')
  const emptyPathDir = join(negDir, 'empty-path')
  for (const dir of [negDir, home, cache, tmp, userdata, emptyPathDir]) {
    mkdirSync(dir, { recursive: true })
  }
  const r = spawnSync(binPath, [], {
    cwd: negDir,
    encoding: 'utf8',
    timeout: 15000,
    env: {
      PATH: emptyPathDir,
      HOME: home,
      XDG_CACHE_HOME: cache,
      TMPDIR: tmp,
      LANG: 'C.UTF-8',
      DISPLAY: process.env.DISPLAY,
      XAUTHORITY: process.env.XAUTHORITY,
      EMOON_USER_DATA_DIR: userdata,
    },
  })
  const combined = `${r.stdout ?? ''}\n${r.stderr ?? ''}`.trim()
  writeFileSync(join(negDir, 'output.log'), combined + '\n')
  assert.notEqual(r.status, 0, `negative control ${name} unexpectedly exited 0:\n${combined}`)
  assert.equal(r.signal, null, `negative control ${name} crashed with signal ${r.signal}:\n${combined}`)
  assert.match(combined, expectedPattern, `negative control ${name} output mismatch:\n${combined}`)
  if (expectNoCache) {
    const packedDir = join(cache, 'emoon', 'packed-v1')
    const published = existsSync(packedDir)
      ? readdirSync(packedDir).filter((d) => /^[0-9a-f]{64}$/.test(d))
      : []
    assert.deepEqual(published, [], `negative control ${name} published cache entries: ${JSON.stringify(published)}`)
  }
  return {
    name,
    status: 'PASS',
    failClosed: true,
    exitCode: r.status,
    signal: r.signal,
    matchedDiagnostic: expectedPattern.exec(combined)?.[0] ?? '',
  }
}

// ---------------------------------------------------------------------------
// Main execution
// ---------------------------------------------------------------------------
rmSync(outDir, { recursive: true, force: true })
mkdirSync(outDir, { recursive: true })

// Verify third-party checkout is clean and at the expected pinned commit.
let actualThirdPartyCommit = ''
if (expectedThirdPartyCommit) {
  assert.ok(existsSync(join(thirdPartyDir, '.git')), `expected git repo in ${thirdPartyDir}`)
}
if (existsSync(join(thirdPartyDir, '.git'))) {
  const rev = spawnSync('git', ['-C', thirdPartyDir, 'rev-parse', 'HEAD'], { encoding: 'utf8' })
  assert.equal(rev.status, 0, rev.stderr)
  actualThirdPartyCommit = rev.stdout.trim()
  const st = spawnSync('git', ['-C', thirdPartyDir, 'status', '--porcelain'], { encoding: 'utf8' })
  assert.equal(st.status, 0, st.stderr)
  assert.equal(st.stdout.trim(), '', `third-party app dir must be unmodified:\n${st.stdout}`)
  if (expectedThirdPartyCommit) {
    assert.equal(actualThirdPartyCommit, expectedThirdPartyCommit, `commit mismatch: ${actualThirdPartyCommit} !== ${expectedThirdPartyCommit}`)
  }
}

// 1. Audit base standalone runtime.
const runtimeAudit = runNoLibnodeAudit(runtimeBin, join(outDir, 'audit-runtime.json'))

// 2. Materialize isolated single binary #1 (minimal vertical IPC fixture).
const isolatedVerticalDir = join(outDir, 'isolated-vertical')
mkdirSync(isolatedVerticalDir, { recursive: true })
const isolatedVerticalBin = join(isolatedVerticalDir, 'app-bin')
let verticalPackedSourceDeleted = false
if (verticalPackedArg) {
  copyFileSync(resolve(verticalPackedArg), isolatedVerticalBin)
  chmodSync(isolatedVerticalBin, 0o755)
} else {
  const tmpVerticalSrc = join(outDir, 'tmp-vertical-src')
  cpSync(verticalFixture, tmpVerticalSrc, { recursive: true })
  packAppDir(tmpVerticalSrc, isolatedVerticalBin)
  rmSync(tmpVerticalSrc, { recursive: true, force: true })
  verticalPackedSourceDeleted = !existsSync(tmpVerticalSrc)
}
assert.deepEqual(readdirSync(isolatedVerticalDir), ['app-bin'], 'isolated-vertical dir must contain only app-bin')
const verticalAudit = runNoLibnodeAudit(isolatedVerticalBin, join(outDir, 'audit-vertical-single.json'))
const verticalMeta = describePackedBinary(isolatedVerticalBin, verticalAudit)

// 3. Materialize isolated single binary #2 (pinned unmodified electron/minimal-repro).
const isolatedThirdPartyDir = join(outDir, 'isolated-third-party')
mkdirSync(isolatedThirdPartyDir, { recursive: true })
const isolatedThirdPartyBin = join(isolatedThirdPartyDir, 'app-bin')
packAppDir(thirdPartyDir, isolatedThirdPartyBin)
let thirdPartySourceDeleted = false
if (deleteThirdPartyDir) {
  rmSync(thirdPartyDir, { recursive: true, force: true })
  thirdPartySourceDeleted = !existsSync(thirdPartyDir)
  assert.equal(thirdPartySourceDeleted, true, `failed to delete source third-party dir: ${thirdPartyDir}`)
}
assert.deepEqual(readdirSync(isolatedThirdPartyDir), ['app-bin'], 'isolated-third-party dir must contain only app-bin')
const thirdPartyAudit = runNoLibnodeAudit(isolatedThirdPartyBin, join(outDir, 'audit-third-party-single.json'))
const thirdPartyMeta = describePackedBinary(isolatedThirdPartyBin, thirdPartyAudit)

// 4. Execute isolated single binary #1 (5 cold-cache runs + 2 warm-cache runs).
const verticalColdRuns = []
let lastVerticalCache = ''
for (let i = 1; i <= runs; i++) {
  const sampleDir = join(outDir, 'vertical', `cold-${i}`)
  const cacheDir = join(sampleDir, 'xdg-cache')
  lastVerticalCache = cacheDir
  verticalColdRuns.push(await runVerticalPackedSample({
    binPath: isolatedVerticalBin,
    cwdDir: isolatedVerticalDir,
    sampleDir,
    xdgCacheHome: cacheDir,
    cacheState: 'cold',
    saveEvidence: i === 1,
  }))
}
const verticalWarmRuns = []
for (let i = 1; i <= 2; i++) {
  const sampleDir = join(outDir, 'vertical', `warm-${i}`)
  verticalWarmRuns.push(await runVerticalPackedSample({
    binPath: isolatedVerticalBin,
    cwdDir: isolatedVerticalDir,
    sampleDir,
    xdgCacheHome: lastVerticalCache,
    cacheState: 'warm',
    saveEvidence: i === 1,
  }))
}

// 5. Execute isolated single binary #2 (5 cold-cache runs + 1 warm-cache run).
if (deleteThirdPartyDir) {
  assert.equal(existsSync(thirdPartyDir), false, 'third-party source dir must remain absent during execution')
}
const thirdPartyColdRuns = []
let lastThirdPartyCache = ''
for (let i = 1; i <= runs; i++) {
  const sampleDir = join(outDir, 'third-party', `cold-${i}`)
  const cacheDir = join(sampleDir, 'xdg-cache')
  lastThirdPartyCache = cacheDir
  thirdPartyColdRuns.push(await runThirdPartyPackedSample({
    binPath: isolatedThirdPartyBin,
    cwdDir: isolatedThirdPartyDir,
    sampleDir,
    xdgCacheHome: cacheDir,
    cacheState: 'cold',
    saveEvidence: i === 1,
  }))
}
const thirdPartyWarmRuns = [
  await runThirdPartyPackedSample({
    binPath: isolatedThirdPartyBin,
    cwdDir: isolatedThirdPartyDir,
    sampleDir: join(outDir, 'third-party', 'warm-1'),
    xdgCacheHome: lastThirdPartyCache,
    cacheState: 'warm',
    saveEvidence: true,
  }),
]

// 6. Fail-closed negative controls.
const negRoot = join(outDir, 'negative-controls')
mkdirSync(negRoot, { recursive: true })
const negativeControls = []

// 6a. Corrupted payload byte.
const corruptPayloadDir = join(negRoot, 'corrupt-payload')
mkdirSync(corruptPayloadDir, { recursive: true })
const corruptPayloadBin = join(corruptPayloadDir, 'app-bin')
{
  const buf = readFileSync(isolatedVerticalBin)
  const flipPos = verticalMeta.runtimeBytes + Math.floor(verticalMeta.payloadBytes / 2)
  buf[flipPos] ^= 0xff
  writeFileSync(corruptPayloadBin, buf)
  chmodSync(corruptPayloadBin, 0o755)
}
negativeControls.push(runFailClosedNegativeControl(
  'corrupt_payload',
  corruptPayloadBin,
  corruptPayloadDir,
  /emoon: invalid distribution or extraction failure/,
  true,
))

// 6b. Corrupted footer byte.
const corruptFooterDir = join(negRoot, 'corrupt-footer')
mkdirSync(corruptFooterDir, { recursive: true })
const corruptFooterBin = join(corruptFooterDir, 'app-bin')
{
  const buf = readFileSync(isolatedVerticalBin)
  buf[buf.length - 10] ^= 0xff
  writeFileSync(corruptFooterBin, buf)
  chmodSync(corruptFooterBin, 0o755)
}
negativeControls.push(runFailClosedNegativeControl(
  'corrupt_footer',
  corruptFooterBin,
  corruptFooterDir,
  /emoon: invalid distribution or extraction failure/,
  true,
))

// 6c. Packed app with missing main entry.
const invalidEntryDir = join(negRoot, 'invalid-entry')
mkdirSync(invalidEntryDir, { recursive: true })
const invalidEntrySrc = join(negRoot, 'invalid-entry-src')
mkdirSync(invalidEntrySrc, { recursive: true })
writeFileSync(
  join(invalidEntrySrc, 'package.json'),
  JSON.stringify({ name: 'e45-invalid-entry', version: '0.1.0', main: 'does-not-exist.js' }, null, 2) + '\n',
)
const invalidEntryBin = join(invalidEntryDir, 'app-bin')
packAppDir(invalidEntrySrc, invalidEntryBin)
rmSync(invalidEntrySrc, { recursive: true, force: true })
negativeControls.push(runFailClosedNegativeControl(
  'invalid_entry',
  invalidEntryBin,
  invalidEntryDir,
  /emoon: (?:heme main entry error|manifest resolve error)/,
  false,
))

const summary = {
  phase: 'E4.5-heme-standalone-single-binary',
  timestampUtc: new Date().toISOString(),
  environment: {
    platform: process.platform,
    arch: process.arch,
    cpus: os.cpus().length,
    cpuModel: os.cpus()[0]?.model ?? 'unknown',
    totalMemMiB: Math.round(os.totalmem() / (1024 * 1024)),
    display: process.env.DISPLAY,
  },
  packFormat: 'emoon-pack-v1-zstd',
  runtime: {
    path: runtimeBin,
    sha256: runtimeAudit.sha256,
    sizeBytes: runtimeAudit.sizeBytes,
    sizeMiB: runtimeAudit.sizeMiB,
    neededLibsCount: runtimeAudit.neededLibs.length,
    prohibitedFindingCategories: runtimeAudit.totalFindingCategories,
  },
  verticalFixture: {
    app: 'tests/fixtures/app-dir-e0-vertical',
    builtViaBuildScript: Boolean(verticalPackedArg),
    sourceDirDeleted: verticalPackedSourceDeleted,
    binary: verticalMeta,
    coldCacheMetrics: {
      runs: verticalColdRuns.length,
      launchToWindowMs: summarizeMetric(verticalColdRuns.map((r) => r.launchToWindowMs)),
      launchToFirstFrameMs: summarizeMetric(verticalColdRuns.map((r) => r.launchToFirstFrameMs)),
      clickToIpcRenderMs: summarizeMetric(verticalColdRuns.map((r) => r.clickToIpcRenderMs)),
      quitToExitMs: summarizeMetric(verticalColdRuns.map((r) => r.quitToExitMs)),
      totalLifecycleMs: summarizeMetric(verticalColdRuns.map((r) => r.totalLifecycleMs)),
      peakRssKb: summarizeMetric(verticalColdRuns.map((r) => r.peakRssKb)),
    },
    warmCacheMetrics: {
      runs: verticalWarmRuns.length,
      launchToWindowMs: summarizeMetric(verticalWarmRuns.map((r) => r.launchToWindowMs)),
      launchToFirstFrameMs: summarizeMetric(verticalWarmRuns.map((r) => r.launchToFirstFrameMs)),
      clickToIpcRenderMs: summarizeMetric(verticalWarmRuns.map((r) => r.clickToIpcRenderMs)),
      peakRssKb: summarizeMetric(verticalWarmRuns.map((r) => r.peakRssKb)),
    },
    allPassed: verticalColdRuns.every((r) => r.status === 'PASS') && verticalWarmRuns.every((r) => r.status === 'PASS'),
  },
  thirdPartyApp: {
    app: 'electron/minimal-repro',
    commit: actualThirdPartyCommit,
    unmodified: true,
    sourceDirDeletedBeforeLaunch: thirdPartySourceDeleted,
    binary: thirdPartyMeta,
    coldCacheMetrics: {
      runs: thirdPartyColdRuns.length,
      launchToWindowMs: summarizeMetric(thirdPartyColdRuns.map((r) => r.launchToWindowMs)),
      launchToFirstFrameMs: summarizeMetric(thirdPartyColdRuns.map((r) => r.launchToFirstFrameMs)),
      quitToExitMs: summarizeMetric(thirdPartyColdRuns.map((r) => r.quitToExitMs)),
      totalLifecycleMs: summarizeMetric(thirdPartyColdRuns.map((r) => r.totalLifecycleMs)),
      peakRssKb: summarizeMetric(thirdPartyColdRuns.map((r) => r.peakRssKb)),
    },
    warmCacheMetrics: {
      runs: thirdPartyWarmRuns.length,
      launchToWindowMs: summarizeMetric(thirdPartyWarmRuns.map((r) => r.launchToWindowMs)),
      launchToFirstFrameMs: summarizeMetric(thirdPartyWarmRuns.map((r) => r.launchToFirstFrameMs)),
      peakRssKb: summarizeMetric(thirdPartyWarmRuns.map((r) => r.peakRssKb)),
    },
    allPassed: thirdPartyColdRuns.every((r) => r.status === 'PASS') && thirdPartyWarmRuns.every((r) => r.status === 'PASS'),
  },
  negativeControls,
  allNegativeControlsPassed: negativeControls.every((c) => c.status === 'PASS' && c.failClosed),
}

writeFileSync(join(outDir, 'summary.json'), JSON.stringify(summary, null, 2) + '\n')
console.log(JSON.stringify(summary, null, 2))
