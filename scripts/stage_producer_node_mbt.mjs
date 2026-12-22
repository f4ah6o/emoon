#!/usr/bin/env node
/**
 * Select and authenticate the producer-owned node.mbt helper binary from a
 * node.mbt CI run, without rebuilding it in emoon's CI.
 *
 * The node.mbt evidence must match the pinned revision (real PR head when
 * sourceSha is a temporary merge commit) and profile. Its node-mbt artifact
 * (node-mbt or dist/node-mbt) is then matched to a downloaded regular file by
 * exact sha256 AND bytes. A rebuilt helper with different bytes is rejected.
 */

import { createHash } from 'node:crypto'
import { lstatSync, mkdirSync, readdirSync, readFileSync, writeFileSync } from 'node:fs'
import { basename, join, resolve } from 'node:path'
import { pathToFileURL } from 'node:url'
import { selectProducerEvidence } from './select_producer_evidence.mjs'

function sha256File(path) {
  const data = readFileSync(path)
  return { sha256: createHash('sha256').update(data).digest('hex'), bytes: data.length }
}

function isHelperName(name) {
  const n = String(name ?? '').replace(/\\/g, '/').replace(/^(\.\/)+/, '')
  return n === 'node-mbt' || n.endsWith('/node-mbt')
}

function listRegularFiles(root) {
  const out = []
  const walk = dir => {
    let entries
    try {
      entries = readdirSync(dir, { withFileTypes: true })
    } catch {
      return
    }
    for (const entry of entries) {
      const p = join(dir, entry.name)
      if (entry.isSymbolicLink()) continue
      if (entry.isDirectory()) walk(p)
      else if (entry.isFile()) out.push(p)
    }
  }
  walk(root)
  return out
}

export function stageProducerNodeMbt({
  artifactDir,
  expectedRevision,
  expectedProfile = 'desktop-host-dsh-compat',
  outPath = null,
} = {}) {
  const errors = []
  if (!artifactDir) return { ok: false, errors: ['--artifact-dir is required'] }
  if (!expectedRevision) return { ok: false, errors: ['--expected-revision is required'] }
  const absArtifact = resolve(artifactDir)
  const selection = selectProducerEvidence({
    manifest: {
      expectedRevisions: { 'f4ah6o/node.mbt': expectedRevision },
      expectedProfiles: { 'f4ah6o/node.mbt': expectedProfile },
    },
    repo: 'f4ah6o/node.mbt',
    root: absArtifact,
  })
  if (!selection.ok) {
    return { ok: false, errors: selection.errors, candidates: selection.candidates }
  }
  const evidencePath = selection.path
  let doc
  try {
    doc = JSON.parse(readFileSync(evidencePath, 'utf8'))
  } catch (err) {
    return { ok: false, errors: [`cannot parse node.mbt evidence: ${err.message}`] }
  }
  const helperArtifacts = (Array.isArray(doc.artifacts) ? doc.artifacts : []).filter(a => a && isHelperName(a.name))
  if (helperArtifacts.length === 0) {
    return { ok: false, errors: ['node.mbt evidence has no node-mbt helper artifact'], evidencePath }
  }
  if (helperArtifacts.length > 1) {
    return {
      ok: false,
      errors: [`node.mbt evidence has multiple helper artifacts: ${helperArtifacts.map(a => a.name).join(', ')}`],
      evidencePath,
    }
  }
  const helperArt = helperArtifacts[0]
  if (
    typeof helperArt.sha256 !== 'string' ||
    !/^[0-9a-f]{64}$/.test(helperArt.sha256) ||
    !Number.isInteger(helperArt.bytes) ||
    helperArt.bytes <= 0
  ) {
    return { ok: false, errors: ['node.mbt helper artifact has invalid sha256/bytes'], evidencePath }
  }

  let found = null
  for (const file of listRegularFiles(absArtifact)) {
    let st
    try {
      st = lstatSync(file)
    } catch {
      continue
    }
    if (st.isSymbolicLink() || !st.isFile()) continue
    if (st.size !== helperArt.bytes) continue
    const info = sha256File(file)
    if (info.sha256 === helperArt.sha256 && info.bytes === helperArt.bytes) {
      if (basename(file) === 'node-mbt') {
        found = file
        break
      }
      found ??= file
    }
  }
  if (!found) {
    return {
      ok: false,
      errors: [
        `no downloaded file matches node.mbt helper artifact '${helperArt.name}' (sha256=${helperArt.sha256}, bytes=${helperArt.bytes}); rebuilding in emoon is not accepted`,
      ],
      evidencePath,
      helperArtifact: helperArt,
    }
  }
  const evidenceInfo = sha256File(evidencePath)
  const res = {
    ok: true,
    path: resolve(found),
    name: helperArt.name,
    sha256: helperArt.sha256,
    bytes: helperArt.bytes,
    profile: doc.profile ?? null,
    sourceSha: doc.sourceSha ?? null,
    prHeadSha: doc.prHeadSha ?? null,
    adoptedSha: doc.prHeadSha && doc.prHeadSha !== doc.sourceSha ? doc.prHeadSha : doc.sourceSha,
    evidencePath: resolve(evidencePath),
    evidenceSha256: evidenceInfo.sha256,
    evidenceBytes: evidenceInfo.bytes,
    errors: [],
  }
  if (outPath) {
    mkdirSync(resolve(outPath, '..'), { recursive: true })
    writeFileSync(resolve(outPath), JSON.stringify(res, null, 2) + '\n')
  }
  return res
}

function runCli(argv) {
  let artifactDir = ''
  let expectedRevision = ''
  let expectedProfile = 'desktop-host-dsh-compat'
  let outPath = null
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i]
    if (a === '--artifact-dir') artifactDir = argv[++i] ?? ''
    else if (a === '--expected-revision') expectedRevision = argv[++i] ?? ''
    else if (a === '--expected-profile') expectedProfile = argv[++i] ?? expectedProfile
    else if (a === '--out') outPath = argv[++i] ?? null
    else {
      console.error(`Unknown argument: ${a}`)
      process.exit(2)
    }
  }
  if (!artifactDir || !expectedRevision) {
    console.error('Usage: stage_producer_node_mbt.mjs --artifact-dir <downloaded-node.mbt-run> --expected-revision <sha> [--expected-profile <profile>] [--out <report.json>]')
    process.exit(2)
  }
  const res = stageProducerNodeMbt({ artifactDir, expectedRevision, expectedProfile, outPath })
  if (!res.ok) {
    for (const e of res.errors) console.error(`ERROR: ${e}`)
    process.exit(1)
  }
  console.log(JSON.stringify({
    ok: true,
    path: res.path,
    name: res.name,
    sha256: res.sha256,
    bytes: res.bytes,
    profile: res.profile,
    adoptedSha: res.adoptedSha,
    evidencePath: res.evidencePath,
    evidenceSha256: res.evidenceSha256,
  }, null, 2))
  process.exit(0)
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  runCli(process.argv.slice(2))
}
