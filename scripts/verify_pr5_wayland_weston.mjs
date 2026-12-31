#!/usr/bin/env node
/**
 * PR 5 Headless Weston Native Wayland Verification Harness.
 *
 * Verifies against the real release `emoon.exe`:
 * 1. Native Wayland launch with DISPLAY unset and XWayland disabled
 *    (`EMOON_DISPLAY_BACKEND=wayland`, `WAYLAND_DISPLAY=<weston-socket>`).
 * 2. Repeated launches & live `/proc/<pid>/fd` stability check (no FD leak).
 * 3. Negative control: explicit `EMOON_DISPLAY_BACKEND=wayland` with a broken
 *    `WAYLAND_DISPLAY` while a live Xvfb `DISPLAY` exists MUST fail closed
 *    (non-zero exit) and NEVER fall back to X11.
 */
import { spawn, spawnSync } from 'node:child_process'
import { existsSync, mkdirSync, readdirSync, writeFileSync } from 'node:fs'
import { resolve } from 'node:path'

function parseArgs(argv) {
  const opts = {
    binary: '',
    appDir: '',
    waylandDisplay: process.env.WAYLAND_DISPLAY || '',
    xdgRuntimeDir: process.env.XDG_RUNTIME_DIR || '',
    x11DisplayForNegControl: '',
    runs: 3,
    outDir: '_work/pr5-wayland-weston',
  }
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i]
    if (a === '--binary') opts.binary = resolve(argv[++i])
    else if (a === '--app-dir') opts.appDir = resolve(argv[++i])
    else if (a === '--wayland-display') opts.waylandDisplay = argv[++i]
    else if (a === '--xdg-runtime-dir') opts.xdgRuntimeDir = argv[++i]
    else if (a === '--x11-display-neg') opts.x11DisplayForNegControl = argv[++i]
    else if (a === '--runs') opts.runs = Number(argv[++i])
    else if (a === '--out') opts.outDir = resolve(argv[++i])
    else throw new Error(`Unknown argument: ${a}`)
  }
  if (!opts.binary) throw new Error('--binary is required')
  if (!opts.appDir) throw new Error('--app-dir is required')
  if (!opts.waylandDisplay) throw new Error('--wayland-display (or WAYLAND_DISPLAY) is required')
  return opts
}

function countFds(pid) {
  try {
    return readdirSync(`/proc/${pid}/fd`).length
  } catch {
    return null
  }
}

async function runNativeWaylandOnce(opts, runIndex) {
  const env = { ...process.env }
  delete env.DISPLAY
  delete env.XAUTHORITY
  env.WAYLAND_DISPLAY = opts.waylandDisplay
  if (opts.xdgRuntimeDir) env.XDG_RUNTIME_DIR = opts.xdgRuntimeDir
  env.XDG_SESSION_TYPE = 'wayland'
  env.EMOON_DISPLAY_BACKEND = 'wayland'
  env.EMOON_STARTUP_PROFILE = '1'
  env.LIBGL_ALWAYS_SOFTWARE = '1'
  env.MESA_GL_VERSION_OVERRIDE = '3.3'

  const stdbuf = existsSync('/usr/bin/stdbuf')
  const child = spawn(
    stdbuf ? '/usr/bin/stdbuf' : opts.binary,
    stdbuf ? ['-oL', '-eL', opts.binary, '--app-dir', opts.appDir] : ['--app-dir', opts.appDir],
    {
      env,
      stdio: ['ignore', 'pipe', 'pipe'],
    },
  )

  let stdout = ''
  let stderr = ''
  child.stdout.on('data', (d) => { stdout += d.toString('utf8') })
  child.stderr.on('data', (d) => { stderr += d.toString('utf8') })

  const fdSamples = []
  let exited = false
  let exitCode = null
  let exitSignal = null
  child.on('exit', (code, signal) => {
    exited = true
    exitCode = code
    exitSignal = signal
  })

  const deadline = Date.now() + 15000
  while (!exited && Date.now() < deadline) {
    const fds = countFds(child.pid)
    if (fds !== null) fdSamples.push(fds)
    if (stdout.includes('emoon: executed renderer id=1') || stdout.includes('emoon: renderer_backend id=1 backend=heme')) {
      // Let it settle for 300ms then sample FD again before clean SIGTERM
      await new Promise((r) => setTimeout(r, 300))
      const fdsAfter = countFds(child.pid)
      if (fdsAfter !== null) fdSamples.push(fdsAfter)
      break
    }
    await new Promise((r) => setTimeout(r, 100))
  }

  if (!exited) {
    child.kill('SIGTERM')
    const termDeadline = Date.now() + 4000
    while (!exited && Date.now() < termDeadline) {
      await new Promise((r) => setTimeout(r, 50))
    }
    if (!exited) {
      child.kill('SIGKILL')
      await new Promise((r) => setTimeout(r, 200))
    }
  }

  const combined = `${stdout}\n${stderr}`
  const fellBackToX11 = combined.includes('gpui-x11') || combined.includes('XWayland')
  const fellBackToHeadless = combined.includes('gpui-headless-egl')
  const hasWaylandError = combined.includes('gpui wayland Host::start failed')
  const rendered = stdout.includes('emoon: renderer_backend id=1 backend=heme') && stdout.includes('emoon: submitted document id=1')
  const cleanTermination = exited && (exitCode === 0 || exitSignal === 'SIGTERM')

  return {
    run: runIndex,
    exitCode,
    exitSignal,
    rendered,
    fellBackToX11,
    fellBackToHeadless,
    hasWaylandError,
    cleanTermination,
    fdMin: fdSamples.length ? Math.min(...fdSamples) : null,
    fdMax: fdSamples.length ? Math.max(...fdSamples) : null,
    fdSamples,
    pass: rendered && cleanTermination && !fellBackToX11 && !fellBackToHeadless && !hasWaylandError,
    stdoutTail: stdout.split('\n').slice(-20),
    stderrTail: stderr.split('\n').slice(-20),
  }
}

function runExplicitWaylandNegativeControl(opts) {
  const env = { ...process.env }
  env.WAYLAND_DISPLAY = 'emoon-nonexistent-wayland-socket-99999'
  if (opts.xdgRuntimeDir) env.XDG_RUNTIME_DIR = opts.xdgRuntimeDir
  env.XDG_SESSION_TYPE = 'wayland'
  env.EMOON_DISPLAY_BACKEND = 'wayland'
  if (opts.x11DisplayForNegControl) {
    env.DISPLAY = opts.x11DisplayForNegControl
  } else {
    env.DISPLAY = ':99'
  }
  env.LIBGL_ALWAYS_SOFTWARE = '1'

  const res = spawnSync(opts.binary, ['--app-dir', opts.appDir], {
    env,
    encoding: 'utf8',
    timeout: 15000,
  })
  const combined = `${res.stdout || ''}\n${res.stderr || ''}`
  const failedClosed = res.status !== 0 && res.status !== null
  const mentionedWaylandFailure = combined.includes('gpui wayland Host::start failed') || combined.includes('wayland')
  const fellBackToX11 = combined.includes('gpui-x11') || combined.includes('renderer_backend id=1')

  return {
    status: res.status,
    signal: res.signal,
    failedClosed,
    mentionedWaylandFailure,
    fellBackToX11,
    pass: failedClosed && mentionedWaylandFailure && !fellBackToX11,
    outputTail: combined.trim().split('\n').slice(-15),
  }
}

async function main() {
  const opts = parseArgs(process.argv.slice(2))
  mkdirSync(opts.outDir, { recursive: true })

  const runs = []
  for (let i = 1; i <= opts.runs; i++) {
    runs.push(await runNativeWaylandOnce(opts, i))
  }

  const negControl = runExplicitWaylandNegativeControl(opts)
  const fdMaxes = runs.map((r) => r.fdMax).filter((v) => v !== null)
  const fdSpread = fdMaxes.length >= 2 ? Math.max(...fdMaxes) - Math.min(...fdMaxes) : 0
  const fdStable = fdSpread <= 4

  const summary = {
    waylandDisplay: opts.waylandDisplay,
    x11DisplayForNegControl: opts.x11DisplayForNegControl || ':99',
    runs,
    fdSpread,
    fdStable,
    negativeControlNoX11Fallback: negControl,
    overallPass: runs.every((r) => r.pass) && fdStable && negControl.pass,
  }

  writeFileSync(resolve(opts.outDir, 'summary.json'), JSON.stringify(summary, null, 2) + '\n', 'utf8')
  console.log(JSON.stringify(summary, null, 2))
  if (!summary.overallPass) {
    process.exit(1)
  }
}

main().catch((err) => {
  console.error(err)
  process.exit(1)
})
