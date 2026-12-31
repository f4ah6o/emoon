#!/usr/bin/env node
/**
 * Acceptance & Benchmark Suite Runner (Spec Section 6: A01–A09).
 *
 * Measures:
 * - A01: Single-binary launch, strict VFS manifest verification (M02/M03), and dynamic dep check
 * - A09: Unstripped & gzip-9 binary size, startup-to-first-frame latency (--self-test),
 *        and actual target child process peak RSS (NOT Node.js runner PID — M04)
 * - B02: Real ELECTRON_RUN_AS_NODE=1 execution check (exit code verification)
 */

import { execFileSync, spawnSync } from 'node:child_process'
import { existsSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs'
import { join, resolve } from 'node:path'
import { gzipSync } from 'node:zlib'

const REPO_ROOT = resolve(import.meta.dirname, '../..')
const DEFAULT_BIN = existsSync(resolve(REPO_ROOT, '_build/native/release/build/f4ah6o/emoon/cmd/emoon/emoon.exe'))
  ? resolve(REPO_ROOT, '_build/native/release/build/f4ah6o/emoon/cmd/emoon/emoon.exe')
  : resolve(REPO_ROOT, '_build/native/release/build/cmd/emoon/emoon.exe')
const FIXTURE_MANIFEST = resolve(REPO_ROOT, 'tests/fixtures/minimal-electron-app-vfs.manifest.json')

function checkForbiddenDeps(binaryPath) {
  const lddOut = execFileSync('ldd', [binaryPath], { encoding: 'utf8' })
  const forbidden = ['electron', 'chromium', 'webkit', 'webview', 'libnode.so', 'libv8.so']
  const hits = forbidden.filter((f) => lddOut.toLowerCase().includes(f))
  return { ok: hits.length === 0, hits, lddOut }
}

function measureChildPeakRssKb(binPath, args) {
  if (!existsSync('/usr/bin/time')) return null
  const res = spawnSync('/usr/bin/time', ['-f', '%M', binPath, ...args], {
    encoding: 'utf8',
    stdio: ['ignore', 'pipe', 'pipe'],
  })
  if (res.status !== 0) {
    throw new Error(`Child process failed (status=${res.status}): ${res.stdout}\n${res.stderr}`)
  }
  const lines = (res.stderr || '').trim().split('\n')
  const last = Number(lines[lines.length - 1]?.trim())
  return Number.isFinite(last) ? last : null
}

function main() {
  const binPath = resolve(process.argv[2] ?? DEFAULT_BIN)
  if (!existsSync(binPath)) {
    console.error(`Binary not found: ${binPath}`)
    process.exit(1)
  }

  const rawBytes = readFileSync(binPath)
  const gzipBytes = gzipSync(rawBytes, { level: 9 }).byteLength
  const depCheck = checkForbiddenDeps(binPath)
  if (!depCheck.ok) {
    console.error(`Forbidden dynamic dependencies detected: ${depCheck.hits.join(', ')}`)
    process.exit(1)
  }

  // M02 + M03: Verify valid embedded VFS manifest passes (exit 0) and empty manifest fails (non-zero)
  const validManifestRes = spawnSync(binPath, ['--verify-manifest', FIXTURE_MANIFEST], { encoding: 'utf8' })
  if (validManifestRes.status !== 0 || !validManifestRes.stdout.includes('manifest_verified')) {
    console.error(`Expected valid manifest to pass, got status=${validManifestRes.status}: ${validManifestRes.stdout}`)
    process.exit(1)
  }
  const emptyManifestPath = join(process.env.TMPDIR || '/tmp', `emoon-empty-manifest-check-${process.pid}.json`)
  writeFileSync(emptyManifestPath, '{"files":[]}\n')
  const emptyManifestRes = spawnSync(binPath, ['--verify-manifest', emptyManifestPath], { encoding: 'utf8' })
  rmSync(emptyManifestPath, { force: true })
  if (emptyManifestRes.status === 0) {
    console.error('M02/M03 VIOLATION: empty manifest returned exit code 0!')
    process.exit(1)
  }

  // M04: Measure 10 launches to first rendered & pixel-verified frame (--self-test)
  const timingsMs = []
  for (let i = 0; i < 10; i++) {
    const t0 = performance.now()
    execFileSync(binPath, ['--self-test'], { stdio: 'pipe' })
    timingsMs.push(performance.now() - t0)
  }
  timingsMs.sort((a, b) => a - b)
  const medianMs = timingsMs[Math.floor(timingsMs.length / 2)]
  const maxMs = timingsMs[timingsMs.length - 1]
  const childPeakRssKb = measureChildPeakRssKb(binPath, ['--self-test'])

  // B02: Verify ELECTRON_RUN_AS_NODE=1 executes on heme and preserves exit code
  const nodeExecRes = spawnSync(binPath, ['-e', 'process.exit(42)'], {
    env: { ...process.env, ELECTRON_RUN_AS_NODE: '1' },
    encoding: 'utf8',
  })
  const nodeModeStatus = nodeExecRes.status
  if (nodeModeStatus !== 42) {
    console.error(`B02 VIOLATION: ELECTRON_RUN_AS_NODE=1 with process.exit(42) returned exit code ${nodeModeStatus}!`)
    process.exit(1)
  }

  const summary = {
    binary: binPath,
    unstrippedBytes: statSync(binPath).size,
    gzip9Bytes: gzipBytes,
    forbiddenDeps: depCheck.hits,
    manifestStrictCheckPassed: true,
    firstFrameMedianMs: Number(medianMs.toFixed(2)),
    firstFrameMaxMs: Number(maxMs.toFixed(2)),
    targetChildPeakRssKb: childPeakRssKb,
    runAsNodeExitCode: nodeModeStatus,
    hemeRunAsNodePassed: nodeModeStatus === 42,
  }

  console.log('Acceptance & Benchmark Summary:', JSON.stringify(summary, null, 2))
}

main()
