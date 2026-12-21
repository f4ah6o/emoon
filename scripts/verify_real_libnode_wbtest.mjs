#!/usr/bin/env node
/**
 * Run process-isolated real-libnode cmd/emoon whitebox tests and verify:
 *   1. emoon_node_smoke reports `version=libnode:...` (never `shim-stub:`).
 *   2. Every target `-f <filter>` matches at least 1 test (rejects 0-match filters).
 *   3. Every matched test passes with 0 failures and exit code 0.
 *   4. Emits a structured JSON report with test names, counts, libnode version, and exit codes.
 */

import { createHash } from 'node:crypto'
import { spawnSync } from 'node:child_process'
import { existsSync, readFileSync, statSync, writeFileSync } from 'node:fs'
import { join, resolve } from 'node:path'

const DEFAULT_FILTERS = [
  'dispatch returns runtime IDs*',
  'renderer DOM shim supports*',
  'find_node_script_entry*',
]

function parseArgs(argv) {
  const opts = {
    smokeBin: 'native/libnode_shim/build/emoon_node_smoke',
    pkg: 'f4ah6o/emoon/cmd/emoon',
    libnodeDir: '',
    emoonBin: '',
    reportOut: '',
    filters: [...DEFAULT_FILTERS],
  }
  const customFilters = []
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i]
    if (a === '--smoke') opts.smokeBin = argv[++i] ?? ''
    else if (a === '--package') opts.pkg = argv[++i] ?? ''
    else if (a === '--libnode-dir') opts.libnodeDir = argv[++i] ?? ''
    else if (a === '--emoon') opts.emoonBin = argv[++i] ?? ''
    else if (a === '--report-out') opts.reportOut = argv[++i] ?? ''
    else if (a === '--filter') customFilters.push(argv[++i] ?? '')
    else throw Error(`Unknown argument: ${a}`)
  }
  if (customFilters.length > 0) opts.filters = customFilters
  return opts
}

function readHeaderNodeVersion(libnodeDir) {
  const headerPath = join(resolve(libnodeDir), 'include/node/node_version.h')
  if (!existsSync(headerPath)) return null
  const text = readFileSync(headerPath, 'utf8')
  const major = /#define\s+NODE_MAJOR_VERSION\s+(\d+)/.exec(text)?.[1]
  const minor = /#define\s+NODE_MINOR_VERSION\s+(\d+)/.exec(text)?.[1]
  const patch = /#define\s+NODE_PATCH_VERSION\s+(\d+)/.exec(text)?.[1]
  if (!major || !minor || !patch) return null
  return `${major}.${minor}.${patch}`
}

function verifySdkManifest(libnodeDir) {
  const manifestPath = join(resolve(libnodeDir), 'sdk-manifest.json')
  if (!existsSync(manifestPath)) return { present: false, archiveCount: 0, totalBytes: 0 }
  const manifest = JSON.parse(readFileSync(manifestPath, 'utf8'))
  if (!Array.isArray(manifest.archives) || manifest.archives.length === 0) {
    throw Error(`sdk-manifest.json in ${libnodeDir} has empty archives list`)
  }
  let totalBytes = 0
  for (const entry of manifest.archives) {
    const abs = join(resolve(libnodeDir), entry.name)
    if (!existsSync(abs)) {
      throw Error(`sdk-manifest.json entry missing on disk: ${abs}`)
    }
    const data = readFileSync(abs)
    const sha256 = createHash('sha256').update(data).digest('hex')
    const bytes = statSync(abs).size
    if (sha256 !== entry.sha256 || bytes !== entry.bytes) {
      throw Error(`sdk-manifest.json mismatch for ${entry.name}: disk=${sha256}/${bytes}B manifest=${entry.sha256}/${entry.bytes}B`)
    }
    totalBytes += bytes
  }
  return { present: true, archiveCount: manifest.archives.length, totalBytes }
}

function parseMoonTestSummary(output) {
  const m = /Total tests:\s*(\d+),\s*passed:\s*(\d+),\s*failed:\s*(\d+)/.exec(output)
  if (!m) return null
  return {
    total: Number(m[1]),
    passed: Number(m[2]),
    failed: Number(m[3]),
  }
}

function main() {
  const opts = parseArgs(process.argv.slice(2))
  const smoke = spawnSync(resolve(opts.smokeBin), [], { encoding: 'utf8', timeout: 30000 })
  const smokeOut = `${smoke.stdout ?? ''}\n${smoke.stderr ?? ''}`
  if (smoke.status !== 0) {
    throw Error(`emoon_node_smoke failed (rc=${smoke.status}):\n${smokeOut}`)
  }
  const verMatch = /version=([^\s]+)/.exec(smokeOut)
  const libnodeVersion = verMatch ? verMatch[1] : ''
  if (!libnodeVersion.startsWith('libnode:')) {
    throw Error(`Refusing stub or unknown shim for real-libnode whitebox run: version='${libnodeVersion}'`)
  }
  const reportedNodeVer = libnodeVersion.slice('libnode:'.length)

  let headerNodeVersion = null
  let runtimeNodeVersion = null
  let sdkManifestCheck = null
  if (opts.libnodeDir) {
    headerNodeVersion = readHeaderNodeVersion(opts.libnodeDir)
    if (headerNodeVersion && reportedNodeVer !== headerNodeVersion) {
      throw Error(`libnode shim version mismatch: smoke reported '${libnodeVersion}' but node_version.h is '${headerNodeVersion}'`)
    }
    const nodecuteManifestPath = join(resolve(opts.libnodeDir), 'nodecute-manifest.json')
    if (existsSync(nodecuteManifestPath)) {
      const nc = JSON.parse(readFileSync(nodecuteManifestPath, 'utf8'))
      if (nc.upstream_tag && headerNodeVersion && nc.upstream_tag !== `v${headerNodeVersion}`) {
        throw Error(`nodecute-manifest.json upstream_tag '${nc.upstream_tag}' != header 'v${headerNodeVersion}'`)
      }
    }
    sdkManifestCheck = verifySdkManifest(opts.libnodeDir)
  }
  if (opts.emoonBin) {
    const probe = spawnSync(resolve(opts.emoonBin), ['-p', 'process.versions.node'], {
      env: { ...process.env, ELECTRON_RUN_AS_NODE: '1' },
      encoding: 'utf8',
      timeout: 30000,
    })
    if (probe.status !== 0) {
      throw Error(`emoon ELECTRON_RUN_AS_NODE=1 version probe failed (rc=${probe.status}): ${probe.stderr}`)
    }
    runtimeNodeVersion = (probe.stdout ?? '').trim()
    if (runtimeNodeVersion !== reportedNodeVer) {
      throw Error(`runtime process.versions.node '${runtimeNodeVersion}' != shim '${reportedNodeVer}'`)
    }
  }

  const results = []
  let allOk = true
  for (const filter of opts.filters) {
    const res = spawnSync('moon', ['test', '--target', 'native', '-p', opts.pkg, '-f', filter, '-v'], {
      encoding: 'utf8',
      timeout: 180000,
    })
    const combined = `${res.stdout ?? ''}\n${res.stderr ?? ''}`
    const summary = parseMoonTestSummary(combined)
    const entry = {
      filter,
      exitCode: res.status,
      total: summary?.total ?? 0,
      passed: summary?.passed ?? 0,
      failed: summary?.failed ?? -1,
      ok: res.status === 0 && summary !== null && summary.total >= 1 && summary.passed === summary.total && summary.failed === 0,
    }
    if (!entry.ok) {
      allOk = false
      console.error(`FAIL whitebox filter='${filter}' rc=${res.status} summary=${JSON.stringify(summary)}\n${combined}`)
    } else {
      console.log(`PASS whitebox filter='${filter}' total=${entry.total} passed=${entry.passed} version=${libnodeVersion}`)
    }
    results.push(entry)
  }

  const report = {
    ok: allOk,
    libnodeVersion,
    headerNodeVersion,
    runtimeNodeVersion,
    sdkManifestCheck,
    package: opts.pkg,
    results,
  }
  if (opts.reportOut) {
    writeFileSync(resolve(opts.reportOut), JSON.stringify(report, null, 2) + '\n')
  }
  if (!allOk) {
    process.exit(1)
  }
}

main()
