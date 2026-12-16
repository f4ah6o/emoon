#!/usr/bin/env node
// Isolated compatibility verification for an unmodified DeepSeek Harness
// Desktop compiled application directory on Linux/X11.
// Usage:
//   node tests/acceptance/dsh_desktop_startup.mjs \
//     --app-dir /path/to/apps/desktop --dsh-root /path/to/dsh-checkout \
//     --out ./.dsh-verify --runs 3
import assert from 'node:assert/strict'
import { spawn, spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import {
  existsSync, lstatSync, mkdirSync, readFileSync, readdirSync, readlinkSync, rmSync,
  writeFileSync,
} from 'node:fs'
import { dirname, join, relative, resolve, sep } from 'node:path'

const ROOT = resolve(import.meta.dirname, '../..')
const args = process.argv.slice(2)
function opt(name, fallback) {
  const i = args.indexOf(name)
  return i >= 0 && i + 1 < args.length ? args[i + 1] : fallback
}
const binary = resolve(opt('--binary', join(ROOT, '_build/native/release/build/cmd/emoon/emoon.exe')))
const appDir = resolve(opt('--app-dir', '../../deepseek-harness/.worktrees/latest/apps/desktop'))
const dshRoot = resolve(opt('--dsh-root', dirname(appDir) + '/../..'))
const outDir = resolve(opt('--out', join(ROOT, '_work/dsh-desktop-verify')))
const runs = Number(opt('--runs', '3'))
const addKey = opt('--add-key', '300,596').split(',').map(Number)
const back = opt('--back', '241,648').split(',').map(Number)
const skipKey = opt('--skip', '300,595').split(',').map(Number)
const TITLE = 'DeepSeek Harness'
const TAKE_NOTICE = 'dsh-welcome:take-notice'
const ANALYTICS_ENABLED = 'dsh-welcome:analytics-enabled'
const SKIP_CHANNEL = 'dsh-welcome:skip'
if (!existsSync(binary)) throw Error(`emoon binary not found: ${binary}`)
if (!existsSync(join(appDir, 'package.json'))) throw Error(`app dir missing package.json: ${appDir}`)
const appPackage = JSON.parse(readFileSync(join(appDir, 'package.json'), 'utf8'))
if (process.platform !== 'linux' || !process.env.DISPLAY) throw Error('requires Linux X11 DISPLAY')
mkdirSync(outDir, { recursive: true })
const tmpDir = join(outDir, 'tmp')
mkdirSync(tmpDir, { recursive: true })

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
function sha256File(path) {
  return createHash('sha256').update(readFileSync(path)).digest('hex')
}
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
function snapshotSha(snapshot) {
  return createHash('sha256').update(JSON.stringify(snapshot)).digest('hex')
}

function prepareRuntime() {
  const runtimeDir = join(outDir, 'runtime-project')
  if (existsSync(join(runtimeDir, 'desktop-runtime.json'))) return runtimeDir
  const tsx = join(dshRoot, 'node_modules/.bin/tsx')
  const prepareSource = join(dshRoot, 'apps/desktop/scripts/development-project.ts')
  assert.ok(existsSync(tsx), `DSH tsx not found: ${tsx}`)
  assert.ok(existsSync(prepareSource), `DSH development-project.ts not found: ${prepareSource}`)
  const script = join(outDir, 'prepare-runtime.ts')
  writeFileSync(script, `import { prepareDevelopmentProject } from ${JSON.stringify(prepareSource)}
const runtimeDir = process.argv[2]
const dshRoot = process.argv[3]
prepareDevelopmentProject({
  projectDir: runtimeDir,
  cliDir: joinPath(dshRoot, 'apps/cli'),
  hostDir: joinPath(dshRoot, 'apps/desktop-host'),
  dependencyDir: joinPath(dshRoot, 'node_modules/.pnpm/node_modules'),
  release: { schemaVersion: 1, version: process.env.APP_VERSION, hostProtocolVersion: 5, nodeVersion: '24.22.3', pnpmVersion: process.env.PNPM_VERSION },
  target: 'linux-x64',
})
function joinPath(a, b) { return a.replace(/\\/+$/, '') + '/' + b }
`)
  const prepareHome = join(outDir, 'prepare-home')
  mkdirSync(prepareHome, { recursive: true })
  const pnpmManifest = JSON.parse(readFileSync(join(appDir, 'node_modules/pnpm/package.json'), 'utf8'))
  const result = spawnSync(tsx, [script, runtimeDir, dshRoot], {
    encoding: 'utf8',
    env: {
      APP_VERSION: String(appPackage.version),
      PNPM_VERSION: String(pnpmManifest.version),
      PATH: `${dirname(process.execPath)}:/usr/bin:/bin`,
      HOME: prepareHome,
      TMPDIR: tmpDir,
      LANG: 'C.UTF-8',
    },
  })
  assert.equal(result.status, 0, `prepareDevelopmentProject failed: ${result.stderr || result.stdout}`)
  return runtimeDir
}

function parseXwd(path) {
  const buf = readFileSync(path)
  const be = (off) => buf.readUInt32BE(off)
  const width = be(16), height = be(20), bpl = be(48), ncolors = be(76)
  const off = be(0) + ncolors * 12
  const rgba = Buffer.alloc(width * height * 4)
  for (let y = 0; y < height; y++) {
    for (let x = 0; x < width; x++) {
      const s = off + y * bpl + x * 4, d = (y * width + x) * 4
      rgba[d] = buf[s + 2]; rgba[d + 1] = buf[s + 1]; rgba[d + 2] = buf[s]; rgba[d + 3] = 255
    }
  }
  return { width, height, rgba, sha256: createHash('sha256').update(rgba).digest('hex') }
}
function pixelDiff(a, b) {
  assert.equal(a.width, b.width); assert.equal(a.height, b.height)
  let changed = 0
  for (let i = 0; i < a.rgba.length; i += 4) {
    if (a.rgba[i] !== b.rgba[i] || a.rgba[i + 1] !== b.rgba[i + 1] || a.rgba[i + 2] !== b.rgba[i + 2]) changed++
  }
  return changed
}
function capture(win, xwdPath, pngPath) {
  const xwd = spawnSync('xwd', ['-silent', '-id', String(win), '-out', xwdPath], { encoding: 'utf8' })
  assert.equal(xwd.status, 0, xwd.stderr)
  const png = spawnSync(process.execPath, [join(ROOT, 'scripts/xwd_to_png.mjs'), '--in', xwdPath, '--out', pngPath], {
    encoding: 'utf8', env: { ...process.env, TMPDIR: tmpDir },
  })
  assert.equal(png.status, 0, png.stderr)
  return parseXwd(xwdPath)
}
function visibleWindow(pid, title) {
  const r = spawnSync('xdotool', ['search', '--onlyvisible', '--pid', String(pid), '--name', `^${title}$`], { encoding: 'utf8' })
  if (r.status !== 0) return null
  const id = r.stdout.trim().split(/\s+/).filter(Boolean)[0]
  if (!id) return null
  const info = spawnSync('xwininfo', ['-id', id], { encoding: 'utf8' })
  const width = Number(/Width:\s+(\d+)/.exec(info.stdout)?.[1])
  const height = Number(/Height:\s+(\d+)/.exec(info.stdout)?.[1])
  return { id, width, height }
}
function visibleWindows(pid) {
  const r = spawnSync('xdotool', ['search', '--onlyvisible', '--pid', String(pid)], { encoding: 'utf8' })
  if (r.status !== 0) return []
  return r.stdout.trim().split(/\s+/).filter(Boolean).map((id) => {
    const info = spawnSync('xwininfo', ['-id', id], { encoding: 'utf8' })
    const width = Number(/Width:\s+(\d+)/.exec(info.stdout)?.[1])
    const height = Number(/Height:\s+(\d+)/.exec(info.stdout)?.[1])
    const name = spawnSync('xdotool', ['getwindowname', id], { encoding: 'utf8' }).stdout?.trim() ?? ''
    return { id, title: name, width, height }
  })
}
async function clickOnce(win, [x, y]) {
  // Shared display: the window manager may still be placing/reparenting the
  // new window. Activate/focus it, verify stable geometry and pointer target,
  // then issue exactly one real X11 click. No operation-level resend.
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
    const under = /WINDOW=(\d+)/.exec(loc)?.[1]
    if (under !== String(win)) continue
    const info = spawnSync('xwininfo', ['-id', String(win)], { encoding: 'utf8' }).stdout ?? ''
    const absX = Number(/Absolute upper-left X:\s+(\d+)/.exec(info)?.[1])
    const absY = Number(/Absolute upper-left Y:\s+(\d+)/.exec(info)?.[1])
    const mouseX = Number(/X=(\d+)/.exec(loc)?.[1]), mouseY = Number(/Y=(\d+)/.exec(loc)?.[1])
    if (Math.abs(mouseX - (absX + x)) > 2 || Math.abs(mouseY - (absY + y)) > 2) continue
    const r = spawnSync('xdotool', ['windowraise', String(win), 'click', '1'], { encoding: 'utf8' })
    assert.equal(r.status, 0, r.stderr)
    // Best-effort pointer parking must not reference a window that the click
    // may have closed (for example Set Up Later closing Welcome).
    spawnSync('xdotool', ['mousemove', '0', '0'], { encoding: 'utf8' })
    return
  }
  throw Error(`could not place pointer over a stable window ${win}`)
}
function readLog(path) {
  try { return readFileSync(path, 'utf8') } catch { return '' }
}
function redactSecrets(text) {
  return text.replace(/([?&]token=)[^\s&]+/g, '$1<redacted>')
}
function hostProcesses(profileDir) {
  const r = spawnSync('ps', ['-eo', 'pid,args'], { encoding: 'utf8' })
  return r.stdout.split('\n').filter((line) => line.includes(profileDir) && line.includes('dsh-desktop-host'))
}

// Generic IPC diagnostics. Only request/window/document IDs, channel names,
// outcome and value type are logged; arguments and returned values are not.
function parseIpc(stdout, stderr) {
  const out = {
    stages: [], replies: [], settlements: [], starts: [], dones: [], drops: [], stageFailures: [],
    mainSends: [], sendDrops: [], notifications: [], notifyDrops: [], navigationRequests: [],
    navigationDones: [], pendingReleases: [],
  }
  const combined = stdout + '\n' + stderr
  const lines = combined.split('\n')
  for (let lineNo = 0; lineNo < lines.length; lineNo++) {
    const line = lines[lineNo]
    let m
    if ((m = /^emoon: ipc stage window=(\d+) document=(\d+) request=(\d+) js_id=(\d+) channel=("(?:[^"\\]|\\.)*") mode=(load|live)$/.exec(line))) {
      out.stages.push({ line: lineNo, window: m[1], document: m[2], request: m[3], jsId: m[4], channel: JSON.parse(m[5]), mode: m[6] })
    } else if ((m = /^emoon: ipc reply window=(\d+) document=(\d+) request=(\d+) js_id=(\d+) channel=("(?:[^"\\]|\\.)*") success=(true|false)$/.exec(line))) {
      out.replies.push({ line: lineNo, window: m[1], document: m[2], request: m[3], jsId: m[4], channel: JSON.parse(m[5]), success: m[6] })
    } else if ((m = /^emoon: ipc preload-settled window=(\d+) document=(\d+) request=(\d+) js_id=(\d+) channel=("(?:[^"\\]|\\.)*") ok=(true|false) type=(\w+)$/.exec(line))) {
      out.settlements.push({ line: lineNo, window: m[1], document: m[2], request: m[3], jsId: m[4], channel: JSON.parse(m[5]), ok: m[6], type: m[7] })
    } else if ((m = /^emoon: ipc main-handler-start window=(\d+) generation=(\d+) document=(\d+) request=(\d+) channel=("(?:[^"\\]|\\.)*")$/.exec(line))) {
      out.starts.push({ line: lineNo, window: m[1], generation: m[2], document: m[3], request: m[4], channel: JSON.parse(m[5]) })
    } else if ((m = /^emoon: ipc main-handler-done window=(\d+) generation=(\d+) document=(\d+) request=(\d+) channel=("(?:[^"\\]|\\.)*") ok=(true|false) type=(\w+)$/.exec(line))) {
      out.dones.push({ line: lineNo, window: m[1], generation: m[2], document: m[3], request: m[4], channel: JSON.parse(m[5]), ok: m[6], type: m[7] })
    } else if ((m = /^emoon: ipc main-send window=(\d+) generation=(\d+) send_id=(\d+) channel=("(?:[^"\\]|\\.)*")$/.exec(line))) {
      out.mainSends.push({ line: lineNo, window: m[1], generation: m[2], sendId: m[3], channel: JSON.parse(m[4]) })
    } else if ((m = /^emoon: ipc main-send-drop window=(\d+) generation=(\d+) send_id=(\d+) channel=("(?:[^"\\]|\\.)*") reason=([\w-]+)$/.exec(line))) {
      out.sendDrops.push({ line: lineNo, window: m[1], generation: m[2], sendId: m[3], channel: JSON.parse(m[4]), reason: m[5] })
    } else if ((m = /^emoon: ipc notify-delivered window=(\d+) document=(\d+) send_id=(\d+) channel=("(?:[^"\\]|\\.)*") listeners=(\d+) errors=(\d+)$/.exec(line))) {
      out.notifications.push({ line: lineNo, window: m[1], document: m[2], sendId: m[3], channel: JSON.parse(m[4]), listeners: Number(m[5]), errors: Number(m[6]) })
    } else if ((m = /^emoon: ipc notify-drop window=(\d+) document=(\d+) send_id=(\d+) channel=("(?:[^"\\]|\\.)*") reason=([\w-]+)$/.exec(line))) {
      out.notifyDrops.push({ line: lineNo, window: m[1], document: m[2], sendId: m[3], channel: JSON.parse(m[4]), reason: m[5] })
    } else if ((m = /^emoon: navigation-request window=(\d+) generation=(\d+) kind=(\w+) origin=("(?:[^"\\]|\\.)*") path=("(?:[^"\\]|\\.)*")$/.exec(line))) {
      out.navigationRequests.push({ line: lineNo, window: m[1], generation: m[2], kind: m[3], origin: JSON.parse(m[4]), path: JSON.parse(m[5]) })
    } else if ((m = /^emoon: navigation-done window=(\d+) generation=(\d+) kind=(\w+) ok=(true|false)(?: code=("(?:[^"\\]|\\.)*"))?$/.exec(line))) {
      out.navigationDones.push({ line: lineNo, window: m[1], generation: m[2], kind: m[3], ok: m[4], code: m[5] ? JSON.parse(m[5]) : null })
    } else if ((m = /^emoon: ipc pending-release window=(\d+) reason=([\w-]+) before=(\d+) after=(\d+) windows=(\d+) total=(\d+)$/.exec(line))) {
      out.pendingReleases.push({ line: lineNo, window: m[1], reason: m[2], before: Number(m[3]), after: Number(m[4]), windows: Number(m[5]), total: Number(m[6]) })
    } else if (/^emoon: ipc drop /.test(line)) {
      out.drops.push(line)
    } else if (/^emoon: ipc stage-failed /.test(line)) {
      out.stageFailures.push(line)
    }
  }
  return out
}
function chainReady(ipc, stage, expectedType) {
  const key = (x) => x.request === stage.request && x.document === stage.document && x.channel === stage.channel
  const starts = ipc.starts.filter((x) => key(x))
  const dones = ipc.dones.filter((x) => key(x) && x.ok === 'true' && x.type === expectedType)
  const replies = ipc.replies.filter((x) => key(x) && x.success === 'true')
  const settled = ipc.settlements.filter((x) => key(x) && x.ok === 'true' && x.type === expectedType)
  return starts.length === 1 && dones.length === 1 && replies.length === 1 && settled.length === 1 &&
    starts[0].window === dones[0].window && dones[0].line > starts[0].line &&
    replies[0].window === stage.window && replies[0].line > stage.line &&
    settled[0].window === stage.window && settled[0].line > replies[0].line
}
function allStagesSettled(ipc) {
  return ipc.stages.length > 0 && ipc.stages.every((stage) => {
    const key = (x) => x.request === stage.request && x.document === stage.document && x.channel === stage.channel
    if (ipc.replies.filter(key).length === 1 && ipc.settlements.filter(key).length === 1) return true
    // Closing the Welcome window after the skip handler starts may discard the
    // invocation without a preload settlement; the handler completion and the
    // window-destroy release still mark that stage complete.
    return stage.channel === SKIP_CHANNEL &&
      ipc.dones.some((d) => key(d) && d.ok === 'true') &&
      ipc.pendingReleases.some((p) => p.reason === 'destroy' && p.window === stage.window && p.after === 0)
  })
}
function verifyStageChain(ipc, stage, expectedType) {
  const key = (x) => x.request === stage.request && x.document === stage.document && x.channel === stage.channel
  const starts = ipc.starts.filter(key)
  const dones = ipc.dones.filter(key)
  const replies = ipc.replies.filter(key)
  const settled = ipc.settlements.filter(key)
  assert.equal(starts.length, 1, `${stage.channel} request ${stage.request}: handler start count`)
  assert.equal(dones.length, 1, `${stage.channel} request ${stage.request}: handler done count`)
  assert.equal(replies.length, 1, `${stage.channel} request ${stage.request}: reply count`)
  assert.equal(settled.length, 1, `${stage.channel} request ${stage.request}: preload settlement count`)
  assert.equal(starts[0].window, dones[0].window, `${stage.channel} request ${stage.request}: handler window changed`)
  assert.ok(dones[0].line > starts[0].line, `${stage.channel} request ${stage.request}: handler completion order`)
  assert.equal(dones[0].ok, 'true', `${stage.channel} request ${stage.request}: handler failed`)
  assert.equal(replies[0].success, 'true', `${stage.channel} request ${stage.request}: reply failed`)
  assert.equal(replies[0].window, stage.window, `${stage.channel} request ${stage.request}: reply window`)
  assert.ok(replies[0].line > stage.line, `${stage.channel} request ${stage.request}: reply before stage`)
  assert.equal(settled[0].ok, 'true', `${stage.channel} request ${stage.request}: preload rejected`)
  assert.equal(settled[0].window, stage.window, `${stage.channel} request ${stage.request}: settlement window`)
  assert.ok(settled[0].line > replies[0].line, `${stage.channel} request ${stage.request}: settlement before reply`)
  assert.equal(dones[0].type, settled[0].type, `${stage.channel} request ${stage.request}: value type changed`)
  if (expectedType !== undefined) {
    assert.equal(dones[0].type, expectedType, `${stage.channel} request ${stage.request}: handler type`)
    assert.equal(settled[0].type, expectedType, `${stage.channel} request ${stage.request}: preload type`)
  }
  return {
    channel: stage.channel,
    request: stage.request,
    window: stage.window,
    handlerWindow: starts[0].window,
    document: stage.document,
    jsId: stage.jsId,
    mode: stage.mode,
    handlerType: dones[0].type,
    preloadType: settled[0].type,
  }
}
function verifyFailedStageChain(ipc, stage, expectedType) {
  const key = (x) => x.request === stage.request && x.document === stage.document && x.channel === stage.channel
  const starts = ipc.starts.filter(key)
  const dones = ipc.dones.filter(key)
  const replies = ipc.replies.filter(key)
  const settled = ipc.settlements.filter(key)
  assert.equal(starts.length, 1, `${stage.channel} request ${stage.request}: handler start count`)
  assert.equal(dones.length, 1, `${stage.channel} request ${stage.request}: handler done count`)
  assert.equal(replies.length, 1, `${stage.channel} request ${stage.request}: reply count`)
  assert.equal(settled.length, 1, `${stage.channel} request ${stage.request}: preload settlement count`)
  assert.equal(starts[0].window, dones[0].window)
  assert.ok(dones[0].line > starts[0].line)
  assert.equal(dones[0].ok, 'false', `${stage.channel} request ${stage.request}: expected handler failure`)
  assert.equal(replies[0].success, 'false', `${stage.channel} request ${stage.request}: expected reply failure`)
  assert.equal(replies[0].window, stage.window)
  assert.ok(replies[0].line > stage.line)
  assert.equal(settled[0].ok, 'false', `${stage.channel} request ${stage.request}: expected preload rejection`)
  assert.equal(settled[0].window, stage.window)
  assert.ok(settled[0].line > replies[0].line)
  assert.equal(dones[0].type, settled[0].type)
  if (expectedType !== undefined) {
    assert.equal(dones[0].type, expectedType)
    assert.equal(settled[0].type, expectedType)
  }
  return {
    channel: stage.channel,
    request: stage.request,
    window: stage.window,
    handlerWindow: starts[0].window,
    document: stage.document,
    jsId: stage.jsId,
    mode: stage.mode,
    handlerType: dones[0].type,
    preloadType: settled[0].type,
    handlerStartLine: starts[0].line,
    handlerDoneLine: dones[0].line,
  }
}

const runtimeDir = prepareRuntime()
const inputBefore = snapshotDir(appDir)
const inputBeforeSha = snapshotSha(inputBefore)
const runRecords = []

async function runOnce(run) {
  const work = join(outDir, `run-${run}`)
  rmSync(work, { recursive: true, force: true })
  const home = join(work, 'home'), tmp = join(work, 'tmp'), userdata = join(work, 'userdata')
  for (const dir of [home, tmp, join(work, 'config'), join(work, 'cache'), join(work, 'data'), join(work, 'state'), userdata, join(work, 'primary-runtime')]) mkdirSync(dir, { recursive: true })
  const stdoutLog = join(work, 'stdout.log'), stderrLog = join(work, 'stderr.log')
  const profileDir = join(home, '.dsh', 'profiles', 'desktop')
  const record = { run }
  const cleanupFailures = []
  let failure = null
  let child = null
  let exited = false
  let exitInfo = null
  let killSent = false
  let forcedKill = false
  const runInputBefore = snapshotDir(appDir)
  const runInputSha = snapshotSha(runInputBefore)
  try {
    if (runInputSha !== inputBeforeSha) throw Error(`run ${run}: input snapshot changed before launch`)
    const stdbuf = existsSync('/usr/bin/stdbuf')
    child = spawn(stdbuf ? '/usr/bin/stdbuf' : binary, stdbuf ? ['-oL', '-eL', binary, '--app-dir', appDir] : ['--app-dir', appDir], {
      cwd: home,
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
        EMOON_IPC_DIAGNOSTICS: '1',
        // Keep DSH unmodified while preventing any external telemetry egress:
        // the supported collector override points at a closed loopback port
        // and the session telemetry opt-out is set for the isolated profile.
        DSH_PRODUCT_ANALYTICS_OTLP_URL: 'http://127.0.0.1:9/v1/logs',
        DSH_TELEMETRY_DISABLED: '1',
        DSH_HOME: join(home, '.dsh'),
        DSH_DESKTOP_DSH_DIR: runtimeDir,
        DSH_DESKTOP_PRIMARY_RUNTIME_DIR: join(work, 'primary-runtime'),
        DSH_DESKTOP_OPEN_DEVTOOLS: '0',
      },
      stdio: ['ignore', 'pipe', 'pipe'],
    })
    let stdout = '', stderr = ''
    child.stdout.on('data', (chunk) => { stdout += chunk; writeFileSync(stdoutLog, redactSecrets(stdout)) })
    child.stderr.on('data', (chunk) => { stderr += chunk; writeFileSync(stderrLog, redactSecrets(stderr)) })
    child.once('exit', (code, signal) => { exited = true; exitInfo = { code, signal } })
    const waitForQuietIpc = async (label) => {
      let stableCount = -1
      let stableAt = 0
      await waitFor(() => {
        const ipc = parseIpc(readLog(stdoutLog), readLog(stderrLog))
        if (ipc.stageFailures.length || ipc.drops.length) return true
        const count = ipc.stages.length
        if (count === 0 || !allStagesSettled(ipc)) {
          stableCount = -1
          return false
        }
        if (count !== stableCount) {
          stableCount = count
          stableAt = Date.now()
          return false
        }
        return Date.now() - stableAt >= 300
      }, 20000, 100, label)
    }

    const window = await waitFor(() => {
      const w = visibleWindow(child.pid, TITLE)
      return w && w.width === 600 && w.height === 700 ? w : null
    }, 60000, 100, `run ${run}: welcome window`)
    await waitFor(() => /emoon: executed renderer id=\d+ path=lib\/welcome\/welcome\.js/.test(readLog(stdoutLog)) || null, 30000, 50, `run ${run}: welcome renderer`)

    // Welcome initialization calls takeNotice through the real Main handler
    // into the original preload Promise before interaction. This build calls
    // analyticsEnabled when the welcome entry interaction runs.
    const initialIpc = await waitFor(() => {
      const ipc = parseIpc(readLog(stdoutLog), readLog(stderrLog))
      const notice = ipc.stages.filter((s) => s.channel === TAKE_NOTICE)
      if (notice.length < 1) return null
      if (!notice.every((s) => chainReady(ipc, s, 'undefined'))) return null
      return ipc
    }, 30000, 100, `run ${run}: welcome takeNotice IPC round-trip`)
    record.initialIpc = {
      takeNoticeRequests: initialIpc.stages.filter((s) => s.channel === TAKE_NOTICE).map((s) => s.request),
      takeNoticeModes: initialIpc.stages.filter((s) => s.channel === TAKE_NOTICE).map((s) => s.mode),
    }
    const before = capture(window.id, join(work, '01-initial.xwd'), join(work, '01-initial.png'))

    // Exactly one real click for Add API Key.
    await clickOnce(window.id, addKey)
    await waitFor(() => /emoon: dispatched click id=2 target=api-key/.test(readLog(stdoutLog)) || null, 5000, 50, `run ${run}: add API key click`)
    const afterAdd = await waitFor(() => {
      const shot = capture(window.id, join(work, '02-api-key.xwd'), join(work, '02-api-key.png'))
      return pixelDiff(before, shot) > 500 ? shot : null
    }, 10000, 100, `run ${run}: API key form frame`)
    await waitFor(() => {
      const ipc = parseIpc(readLog(stdoutLog), readLog(stderrLog))
      const analytics = ipc.stages.filter((s) => s.channel === ANALYTICS_ENABLED)
      return ipc.stageFailures.length === 0 && ipc.drops.length === 0 &&
        analytics.length >= 1 && analytics.every((s) => chainReady(ipc, s, 'boolean')) &&
        allStagesSettled(ipc)
    }, 15000, 100, `run ${run}: analyticsEnabled IPC round-trip`)
    const afterAddIpc = parseIpc(readLog(stdoutLog), readLog(stderrLog))
    record.analyticsEnabledAfterAddRequests = afterAddIpc.stages
      .filter((s) => s.channel === ANALYTICS_ENABLED).map((s) => s.request)
    await waitForQuietIpc(`run ${run}: API key phase IPC quiet`)

    // Exactly one real click for Back.
    await clickOnce(window.id, back)
    await waitFor(() => /emoon: dispatched click id=2 target=back-to-login/.test(readLog(stdoutLog)) || null, 5000, 50, `run ${run}: back click`)
    const afterBack = await waitFor(() => {
      const shot = capture(window.id, join(work, '03-back-to-signin.xwd'), join(work, '03-back-to-signin.png'))
      return pixelDiff(before, shot) <= 50 ? shot : null
    }, 10000, 100, `run ${run}: restored sign-in frame`)

    // Wait for all IPC triggered by Back (for example analyticsEnabled) to
    // settle, then move back to the key screen for Set Up Later.
    await waitForQuietIpc(`run ${run}: IPC quiet after Back`)
    const afterBackIpc = parseIpc(readLog(stdoutLog), readLog(stderrLog))
    record.analyticsEnabledAfterBackRequests = afterBackIpc.stages
      .filter((s) => s.channel === ANALYTICS_ENABLED).map((s) => s.request)

    // Exactly one more real click for Add API Key: move to the key screen.
    await clickOnce(window.id, addKey)
    await waitFor(() => {
      const clicks = [...readLog(stdoutLog).matchAll(/emoon: dispatched click id=2 target=api-key/g)]
      return clicks.length >= 2 || null
    }, 5000, 50, `run ${run}: second add API key click`)
    const afterAddSecond = await waitFor(() => {
      const shot = capture(window.id, join(work, '03b-api-key.xwd'), join(work, '03b-api-key.png'))
      return pixelDiff(before, shot) > 500 ? shot : null
    }, 10000, 100, `run ${run}: second API key form frame`)
    await waitForQuietIpc(`run ${run}: IPC quiet after second Add API Key`)

    // Exactly one real click on Set Up Later. DSH startup already issued the
    // loadURL request for the main window; it is honestly aborted with
    // ERR_ABORTED (no document committed). The skip handler reuses that
    // existing navigation entry, shows the main window, closes Welcome and
    // sends DESKTOP_IPC.enterWorkspace to the still-undocumented main window.
    await clickOnce(window.id, skipKey)
    await waitFor(() => /emoon: dispatched click id=2 target=skip-key/.test(readLog(stdoutLog)) || null, 5000, 50, `run ${run}: Set Up Later click`)
    const skipState = await waitFor(() => {
      const ipc = parseIpc(readLog(stdoutLog), readLog(stderrLog))
      const skipStages = ipc.stages.filter((stage) => stage.channel === SKIP_CHANNEL)
      if (skipStages.length !== 1) return null
      const skipStage = skipStages[0]
      const skipDone = ipc.dones.some((d) => d.request === skipStage.request && d.ok === 'true')
      const enterSends = ipc.mainSends.filter((s) => s.channel === 'dsh-desktop:enter-workspace' && s.window === '1')
      const enterDrops = ipc.sendDrops.filter((s) => s.channel === 'dsh-desktop:enter-workspace' &&
        s.window === '1' && s.reason === 'not-sent')
      const release = ipc.pendingReleases.some((p) => p.reason === 'destroy' &&
        p.window === skipStage.window && p.before >= 1 && p.after === 0)
      const visible = visibleWindows(child.pid)
      const mainVisible = visible.length === 1 && visible[0].width === 1280 && visible[0].height === 820 ? visible[0] : null
      return skipDone && enterSends.length === 1 && enterDrops.length === 1 && release && mainVisible
        ? { ipc, visible, mainVisible, skipStages, enterSends, enterDrops } : null
    }, 20000, 100, `run ${run}: Set Up Later handler, window transition, and notification send`)
    const afterSkip = capture(skipState.mainVisible.id, join(work, '05-main-window.xwd'), join(work, '05-main-window.png'))
    await waitForQuietIpc(`run ${run}: IPC quiet after Skip`)
    const finalIpc = parseIpc(readLog(stdoutLog), readLog(stderrLog))
    const log = readLog(stdoutLog)
    const errLog = readLog(stderrLog)
    const allLog = log + '\n' + errLog
    assert.equal(finalIpc.stageFailures.length, 0, `run ${run}: IPC stage failures: ${finalIpc.stageFailures.join(' | ')}`)
    assert.equal(finalIpc.drops.length, 0, `run ${run}: dropped IPC replies: ${finalIpc.drops.join(' | ')}`)
    assert.doesNotMatch(allLog, /IPC unavailable/, `run ${run}: IPC unavailable stub still reached`)
    const skipStages = finalIpc.stages.filter((stage) => stage.channel === SKIP_CHANNEL)
    assert.equal(skipStages.length, 1, `run ${run}: expected one skip IPC stage`)
    const skipStage = skipStages[0]
    const skipStart = finalIpc.starts.find((d) => d.request === skipStage.request && d.document === skipStage.document)
    const skipDone = finalIpc.dones.find((d) => d.request === skipStage.request && d.document === skipStage.document)
    assert.ok(skipStart && skipDone, `run ${run}: skip handler start/done missing`)
    assert.equal(skipDone.ok, 'true', `run ${run}: skip handler did not complete`)
    assert.equal(skipDone.type, 'undefined', `run ${run}: skip handler type`)
    assert.ok(skipDone.line > skipStart.line)
    assert.equal(finalIpc.replies.filter((r) => r.request === skipStage.request).length, 0, `run ${run}: closed Welcome reply unexpectedly settled`)
    assert.equal(finalIpc.settlements.filter((s) => s.request === skipStage.request).length, 0, `run ${run}: closed Welcome preload unexpectedly settled`)
    const skipVerified = {
      request: skipStage.request,
      window: skipStage.window,
      handlerWindow: skipStart.window,
      document: skipStage.document,
      jsId: skipStage.jsId,
      mode: skipStage.mode,
      handlerType: skipDone.type,
      preloadType: null,
      handlerStartLine: skipStart.line,
      handlerDoneLine: skipDone.line,
    }
    const verifiedStages = []
    for (const stage of finalIpc.stages) {
      if (stage.channel === SKIP_CHANNEL) continue
      const expected = stage.channel === TAKE_NOTICE ? 'undefined'
        : stage.channel === ANALYTICS_ENABLED ? 'boolean' : undefined
      verifiedStages.push(verifyStageChain(finalIpc, stage, expected))
    }
    assert.equal(finalIpc.settlements.filter((s) => s.ok === 'false').length, 0, `run ${run}: unexpected preload rejection`)
    assert.equal(finalIpc.dones.filter((d) => d.ok === 'false').length, 0, `run ${run}: unexpected handler failure`)
    assert.equal(finalIpc.replies.filter((r) => r.success === 'false').length, 0, `run ${run}: unexpected reply failure`)
    const noticeVerified = verifiedStages.filter((s) => s.channel === TAKE_NOTICE)
    const analyticsVerified = verifiedStages.filter((s) => s.channel === ANALYTICS_ENABLED)
    assert.ok(noticeVerified.length >= 1, `run ${run}: no verified takeNotice round-trip`)
    assert.ok(analyticsVerified.length >= 1, `run ${run}: no verified analyticsEnabled round-trip`)
    assert.ok(noticeVerified.every((s) => s.handlerType === 'undefined' && s.preloadType === 'undefined'))
    assert.ok(analyticsVerified.every((s) => s.handlerType === 'boolean' && s.preloadType === 'boolean'))
    assert.ok(verifiedStages.every((s) => s.handlerType === s.preloadType))
    assert.equal(finalIpc.notifyDrops.length, 0, `run ${run}: DSH notification drops: ${JSON.stringify(finalIpc.notifyDrops)}`)
    assert.ok(finalIpc.notifications.every((n) => n.errors === 0), `run ${run}: DSH listener errors`)

    const navRequests = finalIpc.navigationRequests.filter((n) => n.window === '1' && n.kind === 'loadURL')
    const navDones = finalIpc.navigationDones.filter((n) => n.window === '1' && n.kind === 'loadURL')
    assert.equal(navRequests.length, 1, `run ${run}: expected one existing loadURL navigation request`)
    assert.equal(navDones.length, 1, `run ${run}: expected one loadURL navigation result`)
    assert.equal(navDones[0].ok, 'false', `run ${run}: loadURL must abort honestly`)
    assert.equal(navDones[0].code, 'ERR_ABORTED', `run ${run}: unexpected loadURL error code`)
    assert.match(navRequests[0].origin, /^[a-z][a-z0-9+.-]*:\/\/[^/?#]+$/, `run ${run}: unexpected navigation origin`)
    assert.equal(navRequests[0].path, '/', `run ${run}: unexpected navigation path`)
    assert.ok(!navRequests[0].origin.includes('?') && !navRequests[0].path.includes('?') && !navRequests[0].path.includes('#'))
    assert.equal(finalIpc.navigationDones.some((n) => n.ok === 'true'), false, `run ${run}: unexpected successful navigation`)
    // The startup navigation entry is reused by the skip handler: no new
    // loadURL request exists and the click/skip handler occurs after it.
    assert.ok(navRequests[0].line < skipStart.line, `run ${run}: navigation request after skip handler start`)
    assert.ok(navDones[0].line < skipStart.line, `run ${run}: navigation result after skip handler start`)
    const enterSends = finalIpc.mainSends.filter((s) => s.channel === 'dsh-desktop:enter-workspace' && s.window === '1')
    const enterDrops = finalIpc.sendDrops.filter((s) => s.channel === 'dsh-desktop:enter-workspace' && s.window === '1')
    assert.equal(enterSends.length, 1, `run ${run}: expected one enter-workspace send`)
    assert.equal(enterDrops.length, 1, `run ${run}: expected one enter-workspace main-send drop`)
    assert.equal(enterDrops[0].reason, 'not-sent', `run ${run}: unexpected enter-workspace drop reason`)
    assert.equal(enterDrops[0].sendId, enterSends[0].sendId, `run ${run}: enter-workspace send/drop id mismatch`)
    const updateSendsMain = finalIpc.mainSends.filter((s) => s.channel === 'dsh-desktop:updates-presentation' && s.window === '1')
    const updateSendsWelcome = finalIpc.mainSends.filter((s) => s.channel === 'dsh-desktop:updates-presentation' && s.window === '2')
    const updateDropsMain = finalIpc.sendDrops.filter((s) => s.channel === 'dsh-desktop:updates-presentation' && s.window === '1')
    const updateDeliveriesWelcome = finalIpc.notifications.filter((n) => n.channel === 'dsh-desktop:updates-presentation' && n.window === '2')
    assert.equal(updateSendsMain.length, 1, `run ${run}: expected one updates-presentation send to main window`)
    assert.equal(updateSendsWelcome.length, 1, `run ${run}: expected one updates-presentation send to welcome window`)
    assert.equal(updateDropsMain.length, 1, `run ${run}: expected one updates-presentation drop for undocumented main window`)
    assert.equal(updateDropsMain[0].reason, 'not-sent')
    assert.equal(updateDeliveriesWelcome.length, 1, `run ${run}: welcome update notification delivery`)
    assert.equal(updateDeliveriesWelcome[0].listeners, 0, `run ${run}: welcome update listener count`)
    assert.equal(updateDeliveriesWelcome[0].errors, 0)
    assert.ok(finalIpc.sendDrops.every((d) => d.window === '1' && d.reason === 'not-sent' &&
      (d.channel === 'dsh-desktop:enter-workspace' || d.channel === 'dsh-desktop:updates-presentation')),
    `run ${run}: unexpected main-send drop: ${JSON.stringify(finalIpc.sendDrops)}`)
    assert.ok(skipStart.line < enterSends[0].line, `run ${run}: send before skip handler start`)
    assert.ok(enterSends[0].line < enterDrops[0].line, `run ${run}: send drop before send`)
    assert.ok(enterDrops[0].line < skipDone.line, `run ${run}: skip handler completed before send`)
    assert.equal(finalIpc.notifications.some((n) => n.channel === 'dsh-desktop:enter-workspace'), false, `run ${run}: enter-workspace notification delivered without a document`)
    assert.equal(finalIpc.mainSends.filter((s) => s.channel === 'dsh-desktop:enter-workspace').length, 1)
    const welcomeRelease = finalIpc.pendingReleases.find((p) => p.reason === 'destroy' && p.window === skipStage.window)
    assert.ok(welcomeRelease, `run ${run}: missing Welcome destroy pending release`)
    assert.equal(welcomeRelease.before >= 1, true, `run ${run}: Welcome pending was not released on close`)
    assert.equal(welcomeRelease.after, 0)
    assert.equal(welcomeRelease.total, 0)
    assert.equal(welcomeRelease.windows, 1)
    assert.doesNotMatch(log, /emoon: executed preload id=1 /, `run ${run}: main window preload unexpectedly executed`)
    assert.doesNotMatch(log, /emoon: executed renderer id=1 /, `run ${run}: main window renderer unexpectedly executed`)
    const visibleAfter = visibleWindows(child.pid)
    assert.equal(visibleAfter.length, 1, `run ${run}: expected only the main window visible after skip: ${JSON.stringify(visibleAfter)}`)
    assert.equal(visibleAfter[0].width, 1280)
    assert.equal(visibleAfter[0].height, 820)
    assert.equal(visibleAfter[0].id, skipState.mainVisible.id)

    const addClicks = [...log.matchAll(/emoon: dispatched click id=2 target=api-key/g)].length
    const backClicks = [...log.matchAll(/emoon: dispatched click id=2 target=back-to-login/g)].length
    const skipClicks = [...log.matchAll(/emoon: dispatched click id=2 target=skip-key/g)].length
    assert.equal(addClicks, 2, `run ${run}: expected two Add API Key clicks`)
    assert.equal(backClicks, 1, `run ${run}: expected one Back click`)
    assert.equal(skipClicks, 1, `run ${run}: expected one Set Up Later click`)

    const testEndSnapshot = snapshotDir(appDir)
    if (snapshotSha(testEndSnapshot) !== runInputSha) throw Error(`run ${run}: input snapshot mismatch during run`)
    record.inputUnchanged = true
    record.inputSnapshotSha256 = runInputSha

    Object.assign(record, {
      window: { id: window.id, title: TITLE, width: window.width, height: window.height },
      managedWindow2: /emoon: managed window id=2 size=600x700 count=2/.test(log),
      preloadWelcome: /emoon: executed preload id=2 exposed=1/.test(log),
      rendererWelcome: /emoon: executed renderer id=2 path=lib\/welcome\/welcome\.js/.test(log),
      clickAddTarget: /emoon: dispatched click id=2 target=api-key/.test(log),
      clickBackTarget: /emoon: dispatched click id=2 target=back-to-login/.test(log),
      clickSkipTarget: /emoon: dispatched click id=2 target=skip-key/.test(log),
      clickAddAttempts: 2,
      clickBackAttempts: 1,
      clickSkipAttempts: 1,
      initialRgbaSha256: before.sha256,
      apiKeyRgbaSha256: afterAdd.sha256,
      restoredRgbaSha256: afterBack.sha256,
      apiKeySecondRgbaSha256: afterAddSecond.sha256,
      mainWindowRgbaSha256: afterSkip.sha256,
      apiKeyChangedPixels: pixelDiff(before, afterAdd),
      restoredChangedPixels: pixelDiff(before, afterBack),
      mainWindowVisible: true,
      welcomeClosed: true,
      loadReached: false,
      documentCommitted: false,
      takeNotice: {
        verified: true,
        requests: noticeVerified.map((s) => s.request),
        modes: noticeVerified.map((s) => s.mode),
        handlerType: 'undefined',
        preloadType: 'undefined',
      },
      analyticsEnabled: {
        verified: true,
        requests: analyticsVerified.map((s) => s.request),
        modes: analyticsVerified.map((s) => s.mode),
        handlerType: 'boolean',
        preloadType: 'boolean',
      },
      skip: {
        verified: true,
        request: skipVerified.request,
        window: skipVerified.window,
        document: skipVerified.document,
        mode: skipVerified.mode,
        handlerType: skipVerified.handlerType,
        preloadType: skipVerified.preloadType,
        preloadSettled: false,
        clickTarget: /emoon: dispatched click id=2 target=skip-key/.test(log),
        pendingReleased: welcomeRelease.before >= 1 && welcomeRelease.after === 0,
      },
      navigation: {
        boundary: 'loadURL',
        aborted: true,
        errorCode: 'ERR_ABORTED',
        reused: true,
        loadReached: false,
        documentCommitted: false,
        workspaceReached: false,
        requests: navRequests,
        dones: navDones,
      },
      enterWorkspace: {
        sent: true,
        window: '1',
        sendId: enterSends[0].sendId,
        dropped: true,
        dropReason: enterDrops[0].reason,
        delivered: false,
        listeners: 0,
      },
      dsMainSends: finalIpc.mainSends.map((s) => ({ window: s.window, sendId: s.sendId, channel: s.channel })),
      dsSendDrops: finalIpc.sendDrops.map((s) => ({ window: s.window, sendId: s.sendId, channel: s.channel, reason: s.reason })),
      workspaceReached: false,
      firstUnsupportedBoundary: 'loadURL',
      mainWindow: {
        id: visibleAfter[0].id,
        title: visibleAfter[0].title,
        width: visibleAfter[0].width,
        height: visibleAfter[0].height,
      },
      visibleWindowsAfterSkip: visibleAfter,
      dsNotifications: finalIpc.notifications.map((n) => ({
        window: n.window, document: n.document, sendId: n.sendId, channel: n.channel,
        listeners: n.listeners, errors: n.errors,
      })),
      ipc: {
        stages: finalIpc.stages.length,
        verified: verifiedStages.length + 1,
        takeNoticeCount: noticeVerified.length,
        analyticsEnabledCount: analyticsVerified.length,
        skipCount: 1,
        expectedUnsettled: 1,
        expectedFailures: 0,
        failures: 0,
        drops: finalIpc.drops.length,
        stageFailures: finalIpc.stageFailures.length,
        sendDrops: finalIpc.sendDrops.length,
      },
      stdoutBytes: Buffer.byteLength(redactSecrets(stdout)),
      stderrBytes: Buffer.byteLength(redactSecrets(stderr)),
      artifacts: {
        initialPng: join(work, '01-initial.png'),
        apiKeyPng: join(work, '02-api-key.png'),
        restoredPng: join(work, '03-back-to-signin.png'),
        secondApiKeyPng: join(work, '03b-api-key.png'),
        mainWindowPng: join(work, '05-main-window.png'),
      },
    })
    assert.ok(record.managedWindow2, `run ${run}: missing managed welcome window log`)
    assert.ok(record.preloadWelcome, `run ${run}: missing welcome preload log`)
    assert.ok(record.rendererWelcome, `run ${run}: missing welcome renderer log`)
    assert.ok(record.clickAddTarget, `run ${run}: missing target=api-key click log`)
    assert.ok(record.clickBackTarget, `run ${run}: missing target=back-to-login click log`)
    assert.ok(record.clickSkipTarget, `run ${run}: missing target=skip-key click log`)
    assert.equal(exited, false, `run ${run}: application exited before test completion`)
  } catch (error) {
    failure = error
  }

  // Cleanup always runs. Forced kill, residual window/host processes, an
  // unexpected self-exit, and input mutation are failures, not just notes.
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
      const windowGone = await waitFor(() => visibleWindow(child.pid, TITLE) === null, 5000, 50, `run ${run}: window cleanup`)
        .then(() => true).catch(() => false)
      if (!windowGone) cleanupFailures.push('welcome window remained after process termination')
      if (hostProcesses(profileDir).length > 0) {
        const hostGone = await waitFor(() => hostProcesses(profileDir).length === 0, 5000, 100, `run ${run}: host cleanup`)
          .then(() => true).catch(() => false)
        if (!hostGone) {
          const leftover = hostProcesses(profileDir)
          cleanupFailures.push(`desktop host processes remained: ${leftover.map((l) => l.trim().split(/\s+/)[0]).join(',')}`)
          for (const line of leftover) {
            const pid = Number(line.trim().split(/\s+/)[0])
            if (Number.isInteger(pid) && pid > 1 && pid !== process.pid) {
              try { process.kill(pid, 'SIGTERM') } catch {}
            }
          }
          await sleep(300)
          for (const line of hostProcesses(profileDir)) {
            const pid = Number(line.trim().split(/\s+/)[0])
            if (Number.isInteger(pid) && pid > 1 && pid !== process.pid) {
              try { process.kill(pid, 'SIGKILL') } catch {}
            }
          }
          await sleep(200)
        }
      }
      record.hostProcessesRemaining = hostProcesses(profileDir).length
      if (record.hostProcessesRemaining > 0)
        cleanupFailures.push(`desktop host processes remained after cleanup: ${record.hostProcessesRemaining}`)
      const afterCleanup = snapshotDir(appDir)
      if (snapshotSha(afterCleanup) !== runInputSha) {
        cleanupFailures.push('input snapshot mismatch after run cleanup')
        record.inputUnchanged = false
      }
    }
  } catch (cleanupError) {
    cleanupFailures.push(String(cleanupError))
  } finally {
    rmSync(join(home, '.dsh', '.credentials.yaml'), { force: true })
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

const inputAfter = snapshotDir(appDir)
const inputUnchanged = JSON.stringify(inputBefore) === JSON.stringify(inputAfter)
assert.ok(inputUnchanged, 'DSH application input changed during verification')
const results = {
  binary,
  binarySha256: sha256File(binary),
  appDir,
  appMainSha256: inputBefore['lib/main.js']?.sha256,
  runtimeDir,
  inputFiles: Object.keys(inputBefore).length,
  inputUnchanged,
  runs: runRecords,
}
writeFileSync(join(outDir, 'results.json'), JSON.stringify(results, null, 2) + '\n')
writeFileSync(join(outDir, 'input-snapshot.json'), JSON.stringify(inputBefore, null, 2) + '\n')
console.log(JSON.stringify({ inputUnchanged, inputFiles: results.inputFiles, appMainSha256: results.appMainSha256, runs: runRecords.length, outDir }))
