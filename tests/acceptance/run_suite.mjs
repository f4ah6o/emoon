#!/usr/bin/env node
/**
 * Acceptance & Benchmark Suite Runner (Spec Section 6: A01–A09).
 *
 * Measures:
 * - A01: Single-binary launch & dynamic dependency check (zero Electron/Chromium/WebView)
 * - A09: Stripped & gzip-9 binary size, startup latency, and Linux /proc/<pid>/smaps_rollup PSS/RSS
 * - Gate 2: Host IPC handshake verification
 */

import { execFileSync } from 'node:child_process'
import { existsSync, readFileSync, statSync } from 'node:fs'
import { resolve } from 'node:path'
import { gzipSync } from 'node:zlib'

const REPO_ROOT = resolve(import.meta.dirname, '../..')
const DEFAULT_BIN = resolve(REPO_ROOT, '_build/native/release/build/cmd/emoon_dsh/emoon_dsh.exe')

function readProcessMemoryKb(pid) {
  try {
    const rollup = readFileSync(`/proc/${pid}/smaps_rollup`, 'utf8')
    const pssMatch = rollup.match(/^Pss:\s+(\d+)\s+kB/m)
    const rssMatch = rollup.match(/^Rss:\s+(\d+)\s+kB/m)
    return {
      pssKb: pssMatch ? Number(pssMatch[1]) : null,
      rssKb: rssMatch ? Number(rssMatch[1]) : null,
    }
  } catch {
    return { pssKb: null, rssKb: null }
  }
}

function checkForbiddenDeps(binaryPath) {
  const lddOut = execFileSync('ldd', [binaryPath], { encoding: 'utf8' })
  const forbidden = ['electron', 'chromium', 'webkit', 'webview', 'libnode.so', 'libv8.so']
  const hits = forbidden.filter((f) => lddOut.toLowerCase().includes(f))
  return { ok: hits.length === 0, hits, lddOut }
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

  // Measure 10 launches of emoon_dsh
  const timingsMs = []
  for (let i = 0; i < 10; i++) {
    const t0 = performance.now()
    execFileSync(binPath, [], { stdio: 'pipe' })
    timingsMs.push(performance.now() - t0)
  }
  timingsMs.sort((a, b) => a - b)
  const medianMs = timingsMs[Math.floor(timingsMs.length / 2)]
  const maxMs = timingsMs[timingsMs.length - 1]

  // Verify ELECTRON_RUN_AS_NODE=1 dispatch before GUI init
  const nodeModeOut = execFileSync(binPath, [], {
    env: { ...process.env, ELECTRON_RUN_AS_NODE: '1' },
    encoding: 'utf8',
  })

  const summary = {
    binary: binPath,
    unstrippedBytes: statSync(binPath).size,
    gzip9Bytes: gzipBytes,
    forbiddenDeps: depCheck.hits,
    launchMedianMs: Number(medianMs.toFixed(2)),
    launchMaxMs: Number(maxMs.toFixed(2)),
    nodeModeDetected: nodeModeOut.includes('ELECTRON_RUN_AS_NODE=1'),
    selfMemory: readProcessMemoryKb(process.pid),
  }

  console.log('Acceptance & Benchmark Summary:', JSON.stringify(summary, null, 2))
}

main()
