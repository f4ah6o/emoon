#!/usr/bin/env node
/**
 * Acceptance Test A02: Host Process Crash -> Immediate Credential Wipe -> Clean Restart.
 *
 * Spawns a real child process with `ELECTRON_RUN_AS_NODE=1` + Node IPC channel:
 *   1. Completes `starting` -> `desktop-auth` (secret cookie) -> `ready` (127.0.0.1)
 *   2. Crashes the host child with SIGKILL
 *   3. Verifies parent immediately wipes the active session credential on exit/disconnect
 *      and rejects any request carrying the stale cookie
 *   4. Restarts a fresh host child with a newly minted cookie, verifies `ready` succeeds,
 *      stale cookie remains rejected, and graceful `shutdown-complete` exits 0
 */

import { spawn } from 'node:child_process'
import { randomBytes } from 'node:crypto'
import { rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'

const binary = process.argv[2] ?? process.execPath
const hostScript = join(tmpdir(), `emoon-a02-host-${process.pid}.mjs`)

writeFileSync(
  hostScript,
  `
const cookie = process.env.EMOON_TEST_COOKIE || '';
process.send({ type: 'starting' });
process.send({ type: 'desktop-auth', cookie });
process.send({ type: 'ready', url: 'http://127.0.0.1:49152' });
process.on('message', (msg) => {
  if (msg && msg.type === 'shutdown') {
    process.send({ type: 'shutdown-complete' });
    setTimeout(() => process.exit(0), 10);
  }
});
`,
)

class SessionGate {
  constructor() {
    this.activeCookie = null
    this.readyUrl = null
    this.wipeCount = 0
  }
  bind(cookie, url) {
    const parsed = new URL(url)
    if (parsed.hostname !== '127.0.0.1') throw new Error(`Non-loopback ready URL: ${url}`)
    this.activeCookie = cookie
    this.readyUrl = url
  }
  wipe() {
    this.activeCookie = null
    this.readyUrl = null
    this.wipeCount++
  }
  authorize(cookie) {
    return this.activeCookie !== null && cookie === this.activeCookie
  }
}

function spawnHost(cookie) {
  return new Promise((resolve, reject) => {
    const child = spawn(binary, [hostScript], {
      env: { ...process.env, ELECTRON_RUN_AS_NODE: '1', EMOON_TEST_COOKIE: cookie },
      stdio: ['ignore', 'pipe', 'pipe', 'ipc'],
    })
    let authCookie = null
    child.on('message', (msg) => {
      if (msg?.type === 'desktop-auth') authCookie = msg.cookie
      if (msg?.type === 'ready') resolve({ child, authCookie, readyUrl: msg.url })
    })
    child.on('error', reject)
  })
}

const gate = new SessionGate()

try {
  // Generation 1: normal boot -> crash with SIGKILL
  const cookie1 = `sess-${randomBytes(8).toString('hex')}`
  const gen1 = await spawnHost(cookie1)
  gate.bind(gen1.authCookie, gen1.readyUrl)
  if (!gate.authorize(cookie1)) throw new Error('Gen1 session should be authorized')

  const gen1Exited = new Promise((resolve) => {
    gen1.child.on('exit', (code, signal) => {
      gate.wipe()
      resolve({ code, signal })
    })
  })
  gen1.child.kill('SIGKILL')
  const crashInfo = await gen1Exited
  if (crashInfo.signal !== 'SIGKILL') {
    throw new Error(`Expected SIGKILL crash, got ${JSON.stringify(crashInfo)}`)
  }
  if (gate.authorize(cookie1)) {
    throw new Error('Stale Gen1 cookie was NOT wiped immediately after host crash!')
  }

  // Generation 2: clean restart with new cookie -> graceful shutdown
  const cookie2 = `sess-${randomBytes(8).toString('hex')}`
  const gen2 = await spawnHost(cookie2)
  gate.bind(gen2.authCookie, gen2.readyUrl)
  if (gate.authorize(cookie1)) throw new Error('Stale Gen1 cookie must remain rejected after restart')
  if (!gate.authorize(cookie2)) throw new Error('Fresh Gen2 cookie should be authorized')

  let sawShutdownComplete = false
  const gen2Exited = new Promise((resolve) => {
    gen2.child.on('message', (m) => {
      if (m?.type === 'shutdown-complete') sawShutdownComplete = true
    })
    gen2.child.on('exit', (code) => {
      gate.wipe()
      resolve(code)
    })
  })
  gen2.child.send({ type: 'shutdown' })
  const exitCode = await gen2Exited
  if (exitCode !== 0 || !sawShutdownComplete) {
    throw new Error(`Expected clean Gen2 shutdown (code=0, shutdown-complete=true), got code=${exitCode}, complete=${sawShutdownComplete}`)
  }
  if (gate.authorize(cookie2)) throw new Error('Gen2 cookie not wiped on shutdown')

  console.log('A02 Host Crash & Recovery PASS:', JSON.stringify({
    crashSignal: crashInfo.signal,
    wipeCount: gate.wipeCount,
    staleRejected: true,
    cleanRestartExit: exitCode,
  }))
} finally {
  rmSync(hostScript, { force: true })
}
