#!/usr/bin/env node
// Generic one-way Main -> preload -> contextBridge -> renderer notification
// verification for a normal `emoon --app-dir` application. The fixture uses
// real listeners, real DOM updates and real X11 screenshots; diagnostics only
// carry IDs, generations, sequence numbers, channel names, counts and types.
import assert from 'node:assert/strict'
import { spawn, spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { existsSync, lstatSync, mkdirSync, readFileSync, readdirSync, readlinkSync, rmSync, writeFileSync } from 'node:fs'
import { join, relative, resolve, sep } from 'node:path'

const ROOT = resolve(import.meta.dirname, '../..')
const args = process.argv.slice(2)
function opt(name, fallback) {
  const i = args.indexOf(name)
  return i >= 0 && i + 1 < args.length ? args[i + 1] : fallback
}
const binary = resolve(opt('--binary', join(ROOT, '_build/native/release/build/cmd/emoon/emoon.exe')))
const fixture = resolve(opt('--fixture', join(ROOT, 'tests/fixtures/app-dir-notify')))
const outDir = resolve(opt('--out', join(ROOT, '_work/notify-fixture-verify')))
const runs = Number(opt('--runs', '3'))
if (!existsSync(binary)) throw Error(`emoon binary not found: ${binary}`)
if (!existsSync(join(fixture, 'package.json'))) throw Error(`fixture missing: ${fixture}`)
if (process.platform !== 'linux' || !process.env.DISPLAY) throw Error('requires Linux X11 DISPLAY')
mkdirSync(outDir, { recursive: true })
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
function sha256File(path) { return createHash('sha256').update(readFileSync(path)).digest('hex') }
function snapshotDir(dir) {
  const out = {}
  const visit = (current) => {
    for (const entry of readdirSync(current, { withFileTypes: true }).sort((a, b) => a.name.localeCompare(b.name))) {
      const path = join(current, entry.name)
      const rel = relative(dir, path).split(sep).join('/')
      const stat = lstatSync(path)
      if (stat.isSymbolicLink()) out[rel] = { type: 'symlink', target: readlinkSync(path) }
      else if (stat.isDirectory()) visit(path)
      else if (stat.isFile()) out[rel] = { type: 'file', bytes: stat.size, sha256: sha256File(path) }
    }
  }
  visit(dir)
  return out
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
function capture(win, runDir, name) {
  const xwdPath = join(runDir, `${name}.xwd`)
  const pngPath = join(runDir, `${name}.png`)
  const xwd = spawnSync('xwd', ['-silent', '-id', String(win), '-out', xwdPath], { encoding: 'utf8' })
  assert.equal(xwd.status, 0, xwd.stderr)
  const png = spawnSync(process.execPath, [join(ROOT, 'scripts/xwd_to_png.mjs'), '--in', xwdPath, '--out', pngPath], {
    encoding: 'utf8', env: { ...process.env, TMPDIR: process.env.TMPDIR },
  })
  assert.equal(png.status, 0, png.stderr)
  return { shot: parseXwd(xwdPath), pngPath, xwdPath }
}
// Each fixture status bar spans the full 520px window, with its label
// at the left. The right interior is free of text for all seven statuses.
const BAR_X = 500
function checkBars(shot, work, name, probes) {
  assert.equal(shot.shot.width, 520, 'captured notification viewport width')
  assert.equal(shot.shot.height, 260, 'captured notification viewport height')
  const samples = probes.map(([label, y]) => ({
    label, expected: GREEN, y,
    previousX: 10, previousRgb: shot.shot.pixel(10, y).slice(0, 3),
    x: BAR_X, rgb: shot.shot.pixel(BAR_X, y).slice(0, 3),
  }))
  writeFileSync(join(work, name + '-sample.json'), JSON.stringify({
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
  for (let attempt = 0; attempt < 20; attempt++) {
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
    if (/WINDOW=(\d+)/.exec(loc)?.[1] !== String(win)) continue
    const info = spawnSync('xwininfo', ['-id', String(win)], { encoding: 'utf8' }).stdout ?? ''
    const absX = Number(/Absolute upper-left X:\s+(\d+)/.exec(info)?.[1])
    const absY = Number(/Absolute upper-left Y:\s+(\d+)/.exec(info)?.[1])
    const mouseX = Number(/X=(\d+)/.exec(loc)?.[1]), mouseY = Number(/Y=(\d+)/.exec(loc)?.[1])
    if (Math.abs(mouseX - (absX + x)) > 2 || Math.abs(mouseY - (absY + y)) > 2) continue
    const click = spawnSync('xdotool', ['windowraise', String(win), 'click', '1'], { encoding: 'utf8' })
    assert.equal(click.status, 0, click.stderr)
    spawnSync('xdotool', ['mousemove', '0', '0'], { encoding: 'utf8' })
    return
  }
  throw Error(`could not place pointer over a stable window ${win}`)
}
function readLog(path) { try { return readFileSync(path, 'utf8') } catch { return '' } }

const CHANNEL = '("(?:[^"\\\\]|\\\\.)*")'
function parseNotify(stdout, stderr) {
  const out = {
    mainSends: [], overflow: [], sendFailed: [], sendDrops: [], deliveries: [],
    drops: [], pendingReleases: [], destroyed: [], executedPreload: [], executedRenderer: [],
    clicks: [], handlerStarts: [], handlerDones: [], stages: [], replies: [], settlements: [],
    managed: [],
  }
  const lines = (stdout + '\n' + stderr).split('\n')
  for (let lineNo = 0; lineNo < lines.length; lineNo++) {
    const line = lines[lineNo]
    let m
    if ((m = /^emoon: ipc main-send window=(\d+) generation=(\d+) send_id=(\d+) channel=("(?:[^"\\]|\\.)*")$/.exec(line))) {
      out.mainSends.push({ line: lineNo, window: m[1], generation: m[2], sendId: m[3], channel: JSON.parse(m[4]) })
    } else if ((m = /^emoon: ipc main-send-overflow window=(\d+) generation=(\d+) send_id=(\d+) channel=("(?:[^"\\]|\\.)*") capacity=(\d+)$/.exec(line))) {
      out.overflow.push({ line: lineNo, window: m[1], generation: m[2], sendId: m[3], channel: JSON.parse(m[4]), capacity: Number(m[5]) })
    } else if ((m = /^emoon: ipc main-send-failed window=(\d+) generation=(\d+) reason=(\w+)$/.exec(line))) {
      out.sendFailed.push({ line: lineNo, window: m[1], generation: m[2], reason: m[3] })
    } else if ((m = /^emoon: ipc main-send-drop window=(\d+) generation=(\d+) send_id=(\d+) channel=("(?:[^"\\]|\\.)*") reason=([\w-]+)$/.exec(line))) {
      out.sendDrops.push({ line: lineNo, window: m[1], generation: m[2], sendId: m[3], channel: JSON.parse(m[4]), reason: m[5] })
    } else if ((m = /^emoon: ipc notify-delivered window=(\d+) document=(\d+) send_id=(\d+) channel=("(?:[^"\\]|\\.)*") listeners=(\d+) errors=(\d+)$/.exec(line))) {
      out.deliveries.push({ line: lineNo, window: m[1], document: m[2], sendId: m[3], channel: JSON.parse(m[4]), listeners: Number(m[5]), errors: Number(m[6]) })
    } else if ((m = /^emoon: ipc notify-drop window=(\d+) document=(\d+) send_id=(\d+) channel=("(?:[^"\\]|\\.)*") reason=([\w-]+)$/.exec(line))) {
      out.drops.push({ line: lineNo, window: m[1], document: m[2], sendId: m[3], channel: JSON.parse(m[4]), reason: m[5] })
    } else if ((m = /^emoon: ipc pending-release window=(\d+) reason=([\w-]+) before=(\d+) after=(\d+) windows=(\d+) total=(\d+)$/.exec(line))) {
      out.pendingReleases.push({ line: lineNo, window: m[1], reason: m[2], before: Number(m[3]), after: Number(m[4]), windows: Number(m[5]), total: Number(m[6]) })
    } else if ((m = /^emoon: destroyed window id=(\d+) windows=(\d+)$/.exec(line))) {
      out.destroyed.push({ line: lineNo, window: m[1], windows: Number(m[2]) })
    } else if ((m = /^emoon: executed preload id=(\d+) exposed=(\d+)$/.exec(line))) {
      out.executedPreload.push({ line: lineNo, window: m[1], exposed: Number(m[2]) })
    } else if ((m = /^emoon: executed renderer id=(\d+) path=(\S+)$/.exec(line))) {
      out.executedRenderer.push({ line: lineNo, window: m[1], path: m[2] })
    } else if ((m = /^emoon: dispatched click id=(\d+) target=(\S+)$/.exec(line))) {
      out.clicks.push({ line: lineNo, window: m[1], target: m[2] })
    } else if ((m = /^emoon: ipc main-handler-start window=(\d+) generation=(\d+) document=(\d+) request=(\d+) channel=("(?:[^"\\]|\\.)*")$/.exec(line))) {
      out.handlerStarts.push({ line: lineNo, window: m[1], document: m[3], request: m[4], channel: JSON.parse(m[5]) })
    } else if ((m = /^emoon: ipc main-handler-done window=(\d+) generation=(\d+) document=(\d+) request=(\d+) channel=("(?:[^"\\]|\\.)*") ok=(true|false) type=(\w+)$/.exec(line))) {
      out.handlerDones.push({ line: lineNo, window: m[1], document: m[3], request: m[4], channel: JSON.parse(m[5]), ok: m[6], type: m[7] })
    } else if ((m = /^emoon: ipc stage window=(\d+) document=(\d+) request=(\d+) js_id=(\d+) channel=("(?:[^"\\]|\\.)*") mode=(\w+)$/.exec(line))) {
      out.stages.push({ line: lineNo, window: m[1], document: m[2], request: m[3], channel: JSON.parse(m[5]), mode: m[6] })
    } else if ((m = /^emoon: ipc reply window=(\d+) document=(\d+) request=(\d+) js_id=(\d+) channel=("(?:[^"\\]|\\.)*") success=(true|false)$/.exec(line))) {
      out.replies.push({ line: lineNo, window: m[1], document: m[2], request: m[3], channel: JSON.parse(m[5]), success: m[6] })
    } else if ((m = /^emoon: ipc preload-settled window=(\d+) document=(\d+) request=(\d+) js_id=(\d+) channel=("(?:[^"\\]|\\.)*") ok=(true|false) type=(\w+)$/.exec(line))) {
      out.settlements.push({ line: lineNo, window: m[1], document: m[2], request: m[3], channel: JSON.parse(m[5]), ok: m[6], type: m[7] })
    } else if ((m = /^emoon: managed window id=(\d+) size=(\d+)x(\d+) count=(\d+)$/.exec(line))) {
      out.managed.push({ line: lineNo, window: m[1], width: Number(m[2]), height: Number(m[3]), count: Number(m[4]) })
    }
  }
  return out
}

const STATUS = [
  ['basic', 14], ['contracts', 42], ['shared', 70], ['overflow', 98],
  ['errors', 126], ['interleave', 154], ['churn', 182],
]
const GREEN = '31,111,235'
const inputBefore = snapshotDir(fixture)
const inputBeforeSha = createHash('sha256').update(JSON.stringify(inputBefore)).digest('hex')
const runRecords = []

async function runOnce(run) {
  const work = join(outDir, `run-${run}`)
  rmSync(work, { recursive: true, force: true })
  const home = join(work, 'home'), tmp = join(work, 'tmp'), userdata = join(work, 'userdata')
  for (const dir of [home, tmp, join(work, 'config'), join(work, 'cache'), join(work, 'data'), join(work, 'state'), userdata]) mkdirSync(dir, { recursive: true })
  const stdoutLog = join(work, 'stdout.log'), stderrLog = join(work, 'stderr.log')
  const record = { run }
  const cleanupFailures = []
  let failure = null
  let child = null
  let exited = false
  let exitInfo = null
  let killSent = false
  let forcedKill = false
  try {
    const inputNow = snapshotDir(fixture)
    if (createHash('sha256').update(JSON.stringify(inputNow)).digest('hex') !== inputBeforeSha)
      throw Error(`run ${run}: fixture changed before launch`)
    const stdbuf = existsSync('/usr/bin/stdbuf')
    child = spawn(stdbuf ? '/usr/bin/stdbuf' : binary, stdbuf ? ['-oL', '-eL', binary, '--app-dir', fixture] : ['--app-dir', fixture], {
      cwd: home,
      env: {
        PATH: '/usr/bin:/bin', HOME: home, TMPDIR: tmp, LANG: 'C.UTF-8', DISPLAY: process.env.DISPLAY,
        XAUTHORITY: process.env.XAUTHORITY,
        XDG_CONFIG_HOME: join(work, 'config'), XDG_CACHE_HOME: join(work, 'cache'),
        XDG_DATA_HOME: join(work, 'data'), XDG_STATE_HOME: join(work, 'state'),
        EMOON_USER_DATA_DIR: userdata, EMOON_IPC_DIAGNOSTICS: '1',
      },
      stdio: ['ignore', 'pipe', 'pipe'],
    })
    let stdout = '', stderr = ''
    child.stdout.on('data', (chunk) => { stdout += chunk; writeFileSync(stdoutLog, stdout) })
    child.stderr.on('data', (chunk) => { stderr += chunk; writeFileSync(stderrLog, stderr) })
    child.once('exit', (code, signal) => { exited = true; exitInfo = { code, signal } })

    const window = await waitFor(() => {
      const w = findVisibleWindow(child.pid, 'emoon Notify Fixture')
      return w && w.width === 520 && w.height === 260 ? w : null
    }, 30000, 100, `run ${run}: primary window`)
    const initial = await waitFor(() => {
      const shot = capture(window.id, work, 'initial')
      return checkBars(shot, work, 'initial', STATUS) ? shot : null
    }, 30000, 100, `run ${run}: initial notification statuses`)
    record.initial = { png: initial.pngPath, pixels: Object.fromEntries(STATUS.map(([name, y]) => [name, initial.shot.pixel(BAR_X, y).slice(0, 3)])) }

    await waitFor(() => {
      const ipc = parseNotify(readLog(stdoutLog), readLog(stderrLog))
      const acks = ipc.handlerDones.filter((d) => d.channel === 'notify:secondary-ack' && d.ok === 'true')
      const destroys = ipc.pendingReleases.filter((p) => p.reason === 'destroy' && p.before >= 1 && p.after === 0)
      const churnDone = ipc.handlerDones.filter((d) => d.channel === 'notify:ready' && d.ok === 'true' && d.type === 'object')
      return acks.length >= 1 && destroys.length >= 4 && churnDone.length >= 1
    }, 15000, 100, `run ${run}: initial contract/ack/churn diagnostics`)
    const initialIpc = parseNotify(readLog(stdoutLog), readLog(stderrLog))
    assert.doesNotMatch(readLog(stdoutLog) + '\n' + readLog(stderrLog), /\bping\b|\balpha\b/,
      `run ${run}: notification payload values leaked into diagnostics`)
    record.initialIpc = {
      mainSends: initialIpc.mainSends.length,
      deliveries: initialIpc.deliveries.length,
      overflow: initialIpc.overflow.length,
      sendFailed: initialIpc.sendFailed.length,
    }

    // Initial phases: every accepted main send must have exactly one delivery,
    // with per-window order preserved and no errors.
    assert.equal(initialIpc.sendDrops.length, 0, `run ${run}: unexpected main-send-drop`)
    assert.equal(initialIpc.drops.length, 0, `run ${run}: unexpected notify-drop`)
    assert.ok(initialIpc.deliveries.every((d) => d.errors === 0), `run ${run}: listener errors`)
    const sendKey = (x) => `${x.window}:${x.sendId}:${x.channel}`
    assert.equal(initialIpc.deliveries.length, initialIpc.mainSends.length, `run ${run}: initial delivery count`)
    assert.deepEqual(initialIpc.deliveries.map(sendKey).sort(), initialIpc.mainSends.map(sendKey).sort(), `run ${run}: initial send/delivery mismatch`)
    for (const win of ['1', '2']) {
      const delivered = initialIpc.deliveries.filter((d) => d.window === win).map((d) => Number(d.sendId))
      assert.deepEqual(delivered, [...delivered].sort((a, b) => a - b), `run ${run}: window ${win} delivery order`)
      assert.equal(new Set(delivered).size, delivered.length, `run ${run}: window ${win} duplicate delivery`)
    }
    const deliveriesOf = (channel) => initialIpc.deliveries.filter((d) => d.channel === channel).map((d) => d.listeners)
    assert.deepEqual(deliveriesOf('notify:late'), [0, 1], `run ${run}: late listener counts`)
    assert.deepEqual(deliveriesOf('notify:basic'), [2, 1, 1], `run ${run}: basic listener counts`)
    assert.deepEqual(deliveriesOf('notify:contract-dupe'), [2])
    assert.deepEqual(deliveriesOf('notify:contract-remove'), [2, 1])
    assert.deepEqual(deliveriesOf('notify:contract-once'), [1, 0])
    assert.deepEqual(deliveriesOf('notify:contract-removeall-x'), [2, 0])
    assert.deepEqual(deliveriesOf('notify:contract-removeall-y'), [1])
    assert.deepEqual(deliveriesOf('notify:contract-off-removed'), [0])
    assert.deepEqual(deliveriesOf('notify:contract-off-kept'), [1])
    assert.deepEqual(deliveriesOf('notify:contract-once-off'), [0])
    assert.deepEqual(deliveriesOf('notify:contract-removeall-all-x'), [1, 0])
    assert.deepEqual(deliveriesOf('notify:contract-removeall-all-y'), [0])
    const sharedDeliveries = initialIpc.deliveries.filter((d) => d.channel === 'notify:shared')
    assert.equal(sharedDeliveries.filter((d) => d.window === '2').length, 2, `run ${run}: secondary shared count`)
    assert.equal(sharedDeliveries.filter((d) => d.window === '1').length, 1, `run ${run}: primary shared count`)
    assert.ok(sharedDeliveries.every((d) => d.listeners === 1))
    const overflowSends = initialIpc.mainSends.filter((s) => s.channel === 'notify:overflow')
    const overflowDeliveries = initialIpc.deliveries.filter((d) => d.channel === 'notify:overflow')
    const overflowDrops = initialIpc.overflow.filter((s) => s.channel === 'notify:overflow')
    assert.equal(overflowSends.length, 64, `run ${run}: overflow accepted count`)
    assert.equal(overflowDeliveries.length, 64, `run ${run}: overflow delivery count`)
    assert.equal(overflowDrops.length, 6, `run ${run}: overflow dropped count`)
    assert.equal(overflowDrops[0].capacity, 64)
    const allOverflowIds = [...overflowSends, ...overflowDrops].map((x) => Number(x.sendId)).sort((a, b) => a - b)
    for (let i = 1; i < allOverflowIds.length; i++) assert.equal(allOverflowIds[i], allOverflowIds[i - 1] + 1, `run ${run}: overflow send id continuity`)
    assert.ok(Math.max(...overflowSends.map((x) => Number(x.sendId))) < Math.min(...overflowDrops.map((x) => Number(x.sendId))), `run ${run}: overflow accepted prefix`)
    assert.equal(initialIpc.deliveries.filter((d) => d.channel === 'notify:bad').length, 0, `run ${run}: notify:bad delivery`)
    const failedReasons = initialIpc.sendFailed.map((x) => x.reason).sort()
    assert.deepEqual(failedReasons, ['channel', 'serialize', 'serialize', 'size'], `run ${run}: unsupported send failures`)
    assert.equal(deliveriesOf('notify:errors')[0], 1, `run ${run}: errors summary listener`)
    assert.ok(initialIpc.handlerDones.some((d) => d.channel === 'notify:echo' && d.ok === 'true'), `run ${run}: echo handler`)
    assert.ok(initialIpc.deliveries.some((d) => d.channel === 'notify:interleave' && d.listeners === 1), `run ${run}: interleave`)
    assert.ok(initialIpc.deliveries.some((d) => d.channel === 'notify:echo-reply' && d.listeners === 1), `run ${run}: echo reply`)
    assert.ok(initialIpc.handlerDones.some((d) => d.channel === 'notify:secondary-ack' && d.ok === 'true'), `run ${run}: secondary ack`)
    const churnReleases = initialIpc.pendingReleases.filter((p) => p.reason === 'destroy' && p.before >= 1 && p.after === 0 && p.total === 1)
    assert.ok(churnReleases.length >= 3, `run ${run}: churn pending release`)
    assert.ok(churnReleases.every((p) => p.windows === 1), `run ${run}: churn window baseline`)
    assert.ok(initialIpc.pendingReleases.some((p) => p.reason === 'destroy' && p.window === '2'), `run ${run}: secondary destroy release`)
    assert.equal(initialIpc.pendingReleases.some((p) => p.reason === 'destroy' && p.after !== 0), false, `run ${run}: destroy pending not released`)
    const oldDocSend = initialIpc.deliveries.find((d) => d.channel === 'notify:basic')
    assert.ok(oldDocSend, `run ${run}: missing initial basic delivery`)
    const oldDocument = oldDocSend.document

    // Exactly one real click on Replace, which begins document replacement
    // while slow invokes and stale notifications are pending.
    await clickOnce(window.id, 100, 216)
    const clickLog = await waitFor(() => {
      const ipc = parseNotify(readLog(stdoutLog), readLog(stderrLog))
      const clicks = ipc.clicks.filter((c) => c.target === 'replace')
      return clicks.length >= 1 ? ipc : null
    }, 5000, 50, `run ${run}: replace click`)
    assert.equal(clickLog.clicks.filter((c) => c.target === 'replace').length, 1, `run ${run}: replace click count`)

    const replaced = await waitFor(() => {
      const ipc = parseNotify(readLog(stdoutLog), readLog(stderrLog))
      const post = ipc.deliveries.find((d) => d.channel === 'notify:post-replace' && d.listeners === 1)
      if (!post) return null
      if (!ipc.executedRenderer.some((r) => r.window === '1' && r.path === 'renderer-replaced.js')) return null
      const shot = capture(window.id, work, 'replaced')
      return checkBars(shot, work, 'replaced', [['post', 14]]) ? { shot, post } : null
    }, 20000, 100, `run ${run}: replaced document notification UI`)
    const newDocument = replaced.post.document
    assert.notEqual(newDocument, oldDocument, `run ${run}: document token did not change`)

    await waitFor(() => {
      const ipc = parseNotify(readLog(stdoutLog), readLog(stderrLog))
      return ipc.handlerDones.some((d) => d.channel === 'notify:slow' && d.ok === 'true') &&
        ipc.pendingReleases.some((p) => p.reason === 'document-replacement' && p.before >= 1 && p.after === 0) &&
        ipc.deliveries.some((d) => d.channel === 'notify:done' && d.document === newDocument)
    }, 15000, 100, `run ${run}: late slow handler and replacement release`)

    const finalIpc = parseNotify(readLog(stdoutLog), readLog(stderrLog))
    assert.equal(finalIpc.sendDrops.length, 0, `run ${run}: main-send-drop after replace`)
    assert.ok(finalIpc.deliveries.every((d) => d.errors === 0), `run ${run}: listener errors after replace`)
    const staleDeliveries = finalIpc.deliveries.filter((d) => d.channel === 'notify:stale-marker')
    assert.equal(staleDeliveries.filter((d) => d.document === newDocument).length, 0, `run ${run}: old notification delivered to new document`)
    const staleDrops = finalIpc.drops.filter((d) => d.channel === 'notify:stale-marker')
    assert.ok(staleDrops.every((d) => d.reason === 'stale-document' && d.document !== newDocument), `run ${run}: unexpected notify drop`)
    assert.equal(finalIpc.drops.filter((d) => d.document === newDocument).length, 0, `run ${run}: new document drop`)
    const replacementRelease = finalIpc.pendingReleases.find((p) => p.reason === 'document-replacement' && p.before >= 1 && p.after === 0)
    assert.ok(replacementRelease, `run ${run}: missing replacement pending release`)
    assert.equal(replacementRelease.window, '1')
    assert.equal(replacementRelease.total, 0)
    assert.equal(replacementRelease.windows, 1)
    const slowStage = finalIpc.stages.find((s) => s.channel === 'notify:slow' && s.window === '1' && s.document === oldDocument)
    assert.ok(slowStage, `run ${run}: missing slow stage`)
    assert.equal(slowStage.document, oldDocument)
    assert.equal(finalIpc.replies.some((r) => r.request === slowStage.request), false, `run ${run}: stale slow reply`)
    assert.equal(finalIpc.settlements.some((s) => s.request === slowStage.request), false, `run ${run}: stale slow settlement`)
    assert.ok(finalIpc.executedPreload.filter((p) => p.window === '1').length >= 2, `run ${run}: primary preload executions`)
    assert.ok(finalIpc.executedRenderer.filter((r) => r.window === '1').length >= 2, `run ${run}: primary renderer executions`)
    assert.ok(finalIpc.deliveries.some((d) => d.channel === 'notify:post-replace' && d.document === newDocument && d.listeners === 1), `run ${run}: post replace delivery`)
    assert.equal(finalIpc.deliveries.filter((d) => d.document === newDocument && d.channel === 'notify:stale-marker').length, 0)
    assert.equal(finalIpc.clicks.filter((c) => c.target === 'replace').length, 1, `run ${run}: replace must be clicked once`)
    assert.equal(exited, false, `run ${run}: application exited before test completion`)
    record.clicks = { replace: 1 }
    record.documents = { oldDocument, newDocument }
    record.overflow = { accepted: overflowSends.length, dropped: overflowDrops.length, capacity: 64 }
    record.shared = { secondary: 2, primary: 1 }
    record.pendingReleases = {
      churnBeforeAfter: churnReleases.map((p) => ({ window: p.window, before: p.before, after: p.after, windows: p.windows })),
      replacement: { window: replacementRelease.window, before: replacementRelease.before, after: replacementRelease.after, windows: replacementRelease.windows, total: replacementRelease.total },
    }
    record.stale = { deliveredToNewDocument: 0, drops: staleDrops.length }
    record.deliveries = finalIpc.deliveries.length
    record.inputUnchanged = true
    record.inputSha256 = inputBeforeSha
    record.artifacts = { initialPng: initial.pngPath, replacedPng: replaced.shot.pngPath }
  } catch (error) {
    failure = error
  } finally {
    try {
      if (child) {
        if (!exited) {
          killSent = true
          child.kill('SIGTERM')
          try {
            await waitFor(() => exited, 5000, 50, `run ${run}: SIGTERM exit`)
          } catch {
            if (!exited) {
              child.kill('SIGKILL')
              forcedKill = true
              await waitFor(() => exited, 3000, 50, `run ${run}: SIGKILL exit`).catch(() => {})
            }
          }
        }
        if (!exited) cleanupFailures.push('application did not exit')
        if (forcedKill) cleanupFailures.push('application required forced SIGKILL')
        if (!killSent) cleanupFailures.push(`application exited on its own before test cleanup: ${JSON.stringify(exitInfo)}`)
        else if (exited && !(exitInfo && (exitInfo.signal === 'SIGTERM' || (exitInfo.signal === null && exitInfo.code === 0)))) {
          cleanupFailures.push(`unexpected termination after test SIGTERM: ${JSON.stringify(exitInfo)}`)
        }
        record.termination = { ...(exitInfo ?? {}), initiatedByTest: killSent, forcedKill }
        const gone = await waitFor(() => findVisibleWindow(child.pid, 'emoon Notify Fixture') === null, 5000, 50, `run ${run}: window cleanup`)
          .then(() => true).catch(() => false)
        if (!gone) cleanupFailures.push('primary window remained after process termination')
        const after = snapshotDir(fixture)
        if (createHash('sha256').update(JSON.stringify(after)).digest('hex') !== inputBeforeSha) {
          cleanupFailures.push('fixture input changed during run')
          record.inputUnchanged = false
        }
      }
    } catch (cleanupError) {
      cleanupFailures.push(String(cleanupError))
    }
  }
  if (failure) {
    if (cleanupFailures.length) failure.message = `${failure.message}; cleanup failures: ${cleanupFailures.join('; ')}`
    record.error = failure.message
    runRecords.push(record)
    throw failure
  }
  if (cleanupFailures.length) {
    record.error = `cleanup failures: ${cleanupFailures.join('; ')}`
    runRecords.push(record)
    throw Error(`run ${run}: ${record.error}`)
  }
  runRecords.push(record)
  console.log(`run ${run}:`, JSON.stringify(record))
  return record
}

for (let run = 1; run <= runs; run++) await runOnce(run)

const inputAfter = snapshotDir(fixture)
const inputUnchanged = JSON.stringify(inputBefore) === JSON.stringify(inputAfter)
assert.ok(inputUnchanged, 'notification fixture input changed during verification')
const results = {
  binary,
  binarySha256: sha256File(binary),
  fixture,
  inputFiles: Object.keys(inputBefore).length,
  inputSha256: inputBeforeSha,
  inputUnchanged,
  runs: runRecords,
}
writeFileSync(join(outDir, 'results.json'), JSON.stringify(results, null, 2) + '\n')
console.log(JSON.stringify({ inputUnchanged, inputFiles: results.inputFiles, inputSha256: inputBeforeSha, runs: runRecords.length, outDir }))
