#!/usr/bin/env node
// Generic `--app-dir` IPC round-trip regression: real preload exposes limited
// APIs through contextBridge, real Main handlers return promises, and the
// renderer updates its DOM only after the preload Promise settles.
import assert from 'node:assert/strict'
import { chainEvidenceReady } from './ipc_chain_readiness.mjs'
import { spawn, spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { existsSync, lstatSync, mkdirSync, readFileSync, readdirSync, readlinkSync, rmSync, writeFileSync } from 'node:fs'
import { dirname, join, relative, resolve, sep } from 'node:path'

const ROOT = resolve(import.meta.dirname, '../..')
const args = process.argv.slice(2)
function opt(name, fallback) {
  const i = args.indexOf(name)
  return i >= 0 && i + 1 < args.length ? args[i + 1] : fallback
}
const binary = resolve(opt('--binary', join(ROOT, '_build/native/release/build/cmd/emoon/emoon.exe')))
const fixture = resolve(opt('--fixture', join(ROOT, 'tests/fixtures/app-dir-ipc')))
const outDir = resolve(opt('--out', join(ROOT, '_work/ipc-fixture-verify')))
assert.ok(existsSync(binary), `emoon binary not found: ${binary}`)
assert.ok(existsSync(join(fixture, 'package.json')), `fixture missing: ${fixture}`)
if (process.platform !== 'linux' || !process.env.DISPLAY)
  throw Error('requires Linux X11 DISPLAY')

const runDir = join(outDir, 'run-1')
rmSync(runDir, { recursive: true, force: true })
mkdirSync(runDir, { recursive: true })
const home = join(runDir, 'home')
const tmp = join(runDir, 'tmp')
for (const dir of [home, tmp, join(runDir, 'userdata')]) mkdirSync(dir, { recursive: true })
const stdoutLog = join(runDir, 'stdout.log')
const stderrLog = join(runDir, 'stderr.log')
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

function snapshotDir(dir) {
  const out = {}
  const visit = (current) => {
    for (const entry of readdirSync(current, { withFileTypes: true }).sort((a, b) => a.name.localeCompare(b.name))) {
      const path = join(current, entry.name)
      const rel = relative(dir, path).split(sep).join('/')
      const stat = lstatSync(path)
      if (stat.isSymbolicLink()) out[rel] = { type: 'symlink', target: readlinkSync(path) }
      else if (stat.isDirectory()) visit(path)
      else if (stat.isFile()) out[rel] = { type: 'file', bytes: stat.size, sha256: createHash('sha256').update(readFileSync(path)).digest('hex') }
    }
  }
  visit(dir)
  return out
}
function readLog(path) { try { return readFileSync(path, 'utf8') } catch { return '' } }
function combinedLog() { return readLog(stdoutLog) + '\n' + readLog(stderrLog) }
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
function capture(win, name) {
  const xwdPath = join(runDir, `${name}.xwd`)
  const r = spawnSync('xwd', ['-silent', '-id', String(win), '-out', xwdPath], { encoding: 'utf8' })
  assert.equal(r.status, 0, r.stderr)
  const pngPath = join(runDir, `${name}.png`)
  const png = spawnSync(process.execPath, [join(ROOT, 'scripts/xwd_to_png.mjs'), '--in', xwdPath, '--out', pngPath], {
    encoding: 'utf8', env: { ...process.env, TMPDIR: tmp },
  })
  assert.equal(png.status, 0, png.stderr)
  return { shot: parseXwd(xwdPath), pngPath, xwdPath }
}
// The fixture's full-width 420px status bars contain short, left-aligned
// text. Sample their blank right interior, not the glyph ink at x=10.
const BAR_X = 400
function checkBar(shot, name, probes) {
  assert.equal(shot.shot.width, 420, 'captured IPC viewport width')
  assert.equal(shot.shot.height, 360, 'captured IPC viewport height')
  const samples = probes.map(([label, y, expected]) => ({
    label, expected, y,
    previousX: 10, previousRgb: shot.shot.pixel(10, y).slice(0, 3),
    x: BAR_X, rgb: shot.shot.pixel(BAR_X, y).slice(0, 3),
  }))
  writeFileSync(join(runDir, name + '-sample.json'), JSON.stringify({
    width: shot.shot.width, height: shot.shot.height, samples,
  }, null, 2) + '\n')
  return samples.every((p) => p.rgb.join(',') === p.expected)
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
  // Shared display: activate/focus and wait for stable geometry, but issue
  // exactly one real X11 click. No click is retried in this test.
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

const beforeHashes = snapshotDir(fixture)
const stdbuf = existsSync('/usr/bin/stdbuf')
const child = spawn(stdbuf ? '/usr/bin/stdbuf' : binary,
  stdbuf ? ['-oL', '-eL', binary, '--app-dir', fixture] : ['--app-dir', fixture], {
    cwd: home,
    env: {
      PATH: '/usr/bin:/bin',
      HOME: home,
      TMPDIR: tmp,
      LANG: 'C.UTF-8',
      DISPLAY: process.env.DISPLAY,
      XAUTHORITY: process.env.XAUTHORITY,
      EMOON_IPC_DIAGNOSTICS: '1',
      EMOON_USER_DATA_DIR: join(runDir, 'userdata'),
    },
    stdio: ['ignore', 'pipe', 'pipe'],
  })
let stdout = '', stderr = ''
child.stdout.on('data', (chunk) => { stdout += chunk; writeFileSync(stdoutLog, stdout) })
child.stderr.on('data', (chunk) => { stderr += chunk; writeFileSync(stderrLog, stderr) })
let exited = null
child.once('exit', (code, signal) => { exited = { code, signal } })
const summary = { checks: [] }
try {
  const window = await waitFor(() => {
    const w = findVisibleWindow(child.pid, 'emoon IPC Fixture')
    return w && w.width === 420 && w.height === 360 ? w : null
  }, 30000, 100, 'primary window')
  const initial = await waitFor(() => {
    const shot = capture(window.id, 'initial')
    return checkBar(shot, 'initial', [['result', 10, '31,111,235'], ['who', 50, '110,64,201']]) ? shot : null
  }, 20000, 100, 'initial bootstrap + whoami UI')
  summary.initial = { png: initial.pngPath, resultPixel: initial.shot.pixel(BAR_X, 10), whoPixel: initial.shot.pixel(BAR_X, 50) }

  // Correlate initial load-time bootstrap and post-load whoami from both windows.
  await waitFor(() => {
    const log = combinedLog()
    return /emoon: ipc stage window=1 document=(\d+) request=(\d+) js_id=\d+ channel="ipc:bootstrap" mode=load/.test(log) &&
      /emoon: ipc main-handler-done window=1 .* channel="ipc:bootstrap" ok=true type=string/.test(log) &&
      /emoon: ipc preload-settled window=1 .* channel="ipc:bootstrap" ok=true type=string/.test(log) &&
      /emoon: ipc stage window=1 .* channel="ipc:whoami" mode=live/.test(log) &&
      /emoon: ipc preload-settled window=1 .* channel="ipc:whoami" ok=true type=string/.test(log) &&
      /emoon: ipc preload-settled window=2 .* channel="ipc:whoami" ok=true type=string/.test(log)
  }, 15000, 50, 'initial IPC diagnostics')
  const initialLog = combinedLog()
  const bootstrap = /emoon: ipc stage window=1 document=(\d+) request=(\d+) js_id=\d+ channel="ipc:bootstrap" mode=load/.exec(initialLog)
  assert.ok(bootstrap, 'missing load-time bootstrap stage')
  assert.match(initialLog, new RegExp(`emoon: ipc main-handler-start window=1 .* request=${bootstrap[2]} channel="ipc:bootstrap"`))
  assert.match(initialLog, new RegExp(`emoon: ipc main-handler-done window=1 .* request=${bootstrap[2]} channel="ipc:bootstrap" ok=true type=string`))
  assert.match(initialLog, new RegExp(`emoon: ipc preload-settled window=1 document=${bootstrap[1]} request=${bootstrap[2]} js_id=\\d+ channel="ipc:bootstrap" ok=true type=string`))

  // Basic post-load invoke.
  await clickOnce(window.id, 100, 90)
  const basic = await waitFor(() => {
    const shot = capture(window.id, 'basic')
    return checkBar(shot, 'basic', [['result', 10, '130,80,223']]) ? shot : null
  }, 10000, 100, 'basic IPC UI result')
  await waitFor(() => {
    const log = combinedLog()
    return /emoon: ipc stage window=1 .* channel="ipc:add" mode=live/.test(log) &&
      /emoon: ipc main-handler-done window=1 .* channel="ipc:add" ok=true type=string/.test(log) &&
      /emoon: ipc preload-settled window=1 .* channel="ipc:add" ok=true type=string/.test(log)
  }, 10000, 50, 'basic IPC diagnostics')
  summary.basic = { png: basic.pngPath, resultPixel: basic.shot.pixel(BAR_X, 10) }

  // Three concurrent requests completing out of order.
  const orderedBaseline = combinedLog()
  const beforeOrderRequests = [...orderedBaseline.matchAll(/emoon: ipc stage .* channel="ipc:ordered"/g)].length
  await clickOnce(window.id, 100, 130)
  const ordered = await waitFor(() => {
    const shot = capture(window.id, 'order')
    return checkBar(shot, 'order', [['result', 10, '191,135,0']]) ? shot : null
  }, 10000, 100, 'ordered IPC UI result')
  await waitFor(() => {
    const log = combinedLog()
    const stages = [...log.matchAll(/emoon: ipc stage window=1 document=\d+ request=(\d+) js_id=\d+ channel="ipc:ordered" mode=live/g)]
    const done = [...log.matchAll(/emoon: ipc main-handler-done window=1 .* request=(\d+) channel="ipc:ordered" ok=true type=string/g)]
    const settled = [...log.matchAll(/emoon: ipc preload-settled window=1 .* channel="ipc:ordered" ok=true type=string/g)]
    return stages.length >= beforeOrderRequests + 3 && done.length >= 3 && settled.length >= 3
  }, 15000, 50, 'ordered IPC diagnostics')
  const orderedLog = combinedLog()
  const orderedStages = [...orderedLog.matchAll(/emoon: ipc stage window=1 document=\d+ request=(\d+) js_id=\d+ channel="ipc:ordered" mode=live/g)].map((m) => m[1])
  const orderedDone = [...orderedLog.matchAll(/emoon: ipc main-handler-done window=1 .* request=(\d+) channel="ipc:ordered" ok=true type=string/g)].map((m) => m[1])
  assert.equal(orderedStages.length, 3)
  assert.equal(orderedDone.length, 3)
  assert.notDeepEqual(orderedDone, orderedStages, 'expected async replies to complete out of request order')
  assert.deepEqual([...orderedDone].sort(), [...orderedStages].sort())
  for (const request of orderedStages) {
    assert.match(orderedLog, new RegExp(`emoon: ipc preload-settled window=1 .* request=${request} .* channel="ipc:ordered" ok=true type=string`))
  }
  summary.ordered = { png: ordered.pngPath, requestOrder: orderedStages, completionOrder: orderedDone }

  // Errors: unregistered, throwing handler, unsupported BigInt/function return, undefined return.
  await clickOnce(window.id, 100, 170)
  const errors = await waitFor(() => {
    const shot = capture(window.id, 'errors')
    return checkBar(shot, 'errors', [['result', 10, '207,34,46']]) ? shot : null
  }, 15000, 100, 'errors IPC UI result')
  await waitFor(() => {
    const log = combinedLog()
    return /emoon: ipc preload-settled window=1 .* channel="ipc:missing-channel" ok=false type=error/.test(log) &&
      /emoon: ipc preload-settled window=1 .* channel="ipc:boom" ok=false type=error/.test(log) &&
      /emoon: ipc preload-settled window=1 .* channel="ipc:big" ok=false type=error/.test(log) &&
      /emoon: ipc preload-settled window=1 .* channel="ipc:function" ok=false type=error/.test(log) &&
      /emoon: ipc preload-settled window=1 .* channel="ipc:nothing" ok=true type=undefined/.test(log)
  }, 15000, 50, 'error IPC diagnostics')
  const errorLog = combinedLog()
  assert.doesNotMatch(errorLog, /emoon: ipc main-handler-(start|done) window=1 .* channel="ipc:missing-channel"/)
  assert.match(errorLog, /emoon: ipc stage window=1 .* channel="ipc:missing-channel" mode=live/)
  assert.match(errorLog, /emoon: ipc reply window=1 .* channel="ipc:missing-channel" success=false/)
  assert.match(errorLog, /emoon: ipc main-handler-done window=1 .* channel="ipc:boom" ok=false type=error/)
  assert.match(errorLog, /emoon: ipc main-handler-done window=1 .* channel="ipc:big" ok=true type=bigint/)
  assert.match(errorLog, /emoon: ipc main-handler-done window=1 .* channel="ipc:function" ok=true type=function/)
  assert.match(errorLog, /emoon: ipc main-handler-done window=1 .* channel="ipc:nothing" ok=true type=undefined/)
  assert.match(errorLog, /emoon: ipc reply window=1 .* channel="ipc:nothing" success=true/)
  summary.errors = { png: errors.pngPath, resultPixel: errors.shot.pixel(BAR_X, 10) }

  // Reload-like document replacement while a slow request is pending.
  const beforeReloadLog = combinedLog()
  assert.match(beforeReloadLog, /emoon: ipc stage window=2 .* channel="ipc:destroy-slow" mode=live/)
  const destroySlowStage = /emoon: ipc stage window=2 document=(\d+) request=(\d+) js_id=\d+ channel="ipc:destroy-slow" mode=live/.exec(beforeReloadLog)
  assert.ok(destroySlowStage, 'missing secondary destroy-slow stage')
  await clickOnce(window.id, 100, 210)
  const reloaded = await waitFor(() => {
    const log = combinedLog()
    const oldDoc = bootstrap[1]
    const newBoot = [...log.matchAll(/emoon: ipc stage window=1 document=(\d+) request=(\d+) js_id=\d+ channel="ipc:bootstrap" mode=load/g)].find((m) => m[1] !== oldDoc)
    if (!newBoot) return null
    const shot = capture(window.id, 'reloaded')
    return checkBar(shot, 'reloaded', [['result', 10, '31,111,235']]) ? { shot, newDoc: newBoot[1] } : null
  }, 15000, 100, 'reloaded document bootstrap UI')
  await waitFor(() => {
    const log = combinedLog()
    return /emoon: ipc main-handler-done window=1 .* channel="ipc:slow" ok=true type=string/.test(log) &&
      /emoon: ipc preload-settled window=1 .* channel="ipc:bootstrap" ok=true type=string/.test(log) &&
      /emoon: ipc main-handler-done window=2 .* channel="ipc:destroy-slow" ok=true type=string/.test(log)
  }, 15000, 50, 'late handler completion after reload/destroy')
  const finalLog = combinedLog()
  const slowStage = /emoon: ipc stage window=1 document=(\d+) request=(\d+) js_id=\d+ channel="ipc:slow" mode=live/.exec(finalLog)
  assert.ok(slowStage, 'missing old slow stage')
  assert.notEqual(slowStage[1], reloaded.newDoc, 'slow request should belong to the old document')
  assert.doesNotMatch(finalLog, new RegExp(`emoon: ipc reply window=1 .* request=${slowStage[2]} `))
  assert.doesNotMatch(finalLog, /emoon: ipc preload-settled window=1 .* channel="ipc:slow"/)
  assert.doesNotMatch(finalLog, new RegExp(`emoon: ipc reply window=2 .* request=${destroySlowStage[2]} `))
  assert.doesNotMatch(finalLog, /emoon: ipc preload-settled window=2 .* channel="ipc:destroy-slow"/)
  assert.match(finalLog, new RegExp(`emoon: ipc stage window=1 document=${reloaded.newDoc} .* channel="ipc:bootstrap" mode=load`))
  assert.match(finalLog, new RegExp(`emoon: ipc preload-settled window=1 document=${reloaded.newDoc} .* channel="ipc:bootstrap" ok=true type=string`))
  summary.reload = { png: reloaded.shot.pngPath, oldDocument: bootstrap[1], newDocument: reloaded.newDoc, slowRequest: slowStage[2], destroySlowRequest: destroySlowStage[2] }

  // Prove follow-up invokes, actual native input and renderer timers all
  // progress in the replacement document. Do not use synthetic JS input,
  // retry a click, or let the final request run after the stream ended.
  assert.doesNotMatch(finalLog, /emoon: ipc (stage|main-handler-start|preload-settled) .* channel="ipc:stale-followup"/)
  await clickOnce(window.id, 100, 250)
  const running = await waitFor(() => {
    const shot = capture(window.id, 'chain-running')
    return checkBar(shot, 'chain-running', [['result', 10, '210,153,34']]) ? shot : null
  }, 10000, 50, 'active follow-up invoke chain')
  await clickOnce(window.id, 100, 290)
  const chain = await waitFor(() => {
    const shot = capture(window.id, 'chain-pass')
    if (!checkBar(shot, 'chain-pass', [['result', 10, '35,134,54']])) return null
    // X11 pixels can be visible before stdout/stderr data callbacks run.
    // Wait for the actual terminal record without adding any timeout,
    // then verify every exact chain stage against this same log snapshot.
    const log = combinedLog()
    return chainEvidenceReady(log, reloaded.newDoc) ? { shot, log } : null
  }, 20000, 50, 'input and timer during invoke chain plus terminal diagnostics')
  const chainLog = chain.log
  const reports = [...chainLog.matchAll(/CP42_CHAIN_RESULT (\{[^\n]*\})/g)]
  assert.equal(reports.length, 1, 'one exact chain report')
  const counts = JSON.parse(reports[0][1])
  assert.ok(Number.isSafeInteger(counts.count) && counts.count >= 32 && counts.count <= 8192)
  for (const field of ['inputAt', 'timerAt'])
    assert.ok(Number.isSafeInteger(counts[field]) && counts[field] >= 8 && counts[field] < counts.count, field)
  const stages = [...chainLog.matchAll(/emoon: ipc stage window=1 document=(\d+) request=(\d+) js_id=\d+ channel="ipc:chain" mode=live/g)]
  const settlements = [...chainLog.matchAll(/emoon: ipc preload-settled window=1 document=(\d+) request=(\d+) js_id=\d+ channel="ipc:chain" ok=true type=string/g)]
  assert.equal(stages.length, counts.count)
  assert.equal(settlements.length, counts.count)
  assert.equal(new Set(stages.map(m => m[2])).size, counts.count)
  assert.deepEqual(stages.map(m => [m[1],m[2]]), settlements.map(m => [m[1],m[2]]), 'no lost, duplicated, reordered, or cross-document requests')
  assert.ok(stages.every(m => m[1] === reloaded.newDoc), 'chain belongs only to replacement document')
  assert.doesNotMatch(chainLog, /emoon: ipc (stage|main-handler-start|preload-settled) .* channel="ipc:stale-followup"/)
  summary.chain = { ...counts, document: reloaded.newDoc, staged: stages.length, settled: settlements.length, running: running.pngPath, completed: chain.shot.pngPath }
  assert.deepEqual(snapshotDir(fixture), beforeHashes, 'fixture changed during run')
  assert.equal(exited, null, 'fixture exited before the test finished')
} finally {
  if (exited === null) {
    child.kill('SIGTERM')
    await waitFor(() => exited !== null, 5000, 50, 'SIGTERM exit').catch(() => {
      if (exited === null) child.kill('SIGKILL')
    })
  }
  assert.ok(exited, 'fixture did not terminate')
  assert.equal(exited.signal, 'SIGTERM', `expected clean test-initiated SIGTERM, got ${JSON.stringify(exited)}`)
  const gone = await waitFor(() => findVisibleWindow(child.pid, 'emoon IPC Fixture') === null, 5000, 50, 'window cleanup').then(() => true).catch(() => false)
  assert.ok(gone, 'fixture window remained after SIGTERM')
  writeFileSync(join(runDir, 'summary.json'), JSON.stringify(summary, null, 2) + '\n')
}
console.log(JSON.stringify({ fixture, outDir, summary }, null, 2))
