#!/usr/bin/env node
/**
 * Select and authenticate the producer-owned node.mbt helper binary from a
 * node.mbt CI run, without rebuilding it in emoon's CI.
 *
 * Enforces 3-way integrity in locked mode:
 *   1. integration.lock.json expected values (sha256, bytes, revision, runId, artifact)
 *   2. Producer integration-evidence.json
 *   3. Downloaded regular file on disk (no symlinks)
 *
 * Explicit override mode (--mode override) is strictly separated from locked
 * formal integration mode and is tagged in the emitted report.
 */

import { createHash } from 'node:crypto'
import { lstatSync, mkdirSync, readdirSync, readFileSync, writeFileSync } from 'node:fs'
import { basename, join, relative, resolve, sep } from 'node:path'
import { pathToFileURL } from 'node:url'
import { selectProducerEvidence } from './select_producer_evidence.mjs'

const SHA256_RE = /^[0-9a-f]{64}$/
const DIGITS_RE = /^\d+$/

function sha256File(path) {
  const data = readFileSync(path)
  return { sha256: createHash('sha256').update(data).digest('hex'), bytes: data.length }
}

function isHelperName(name) {
  const n = String(name ?? '').replace(/\\/g, '/').replace(/^(\.\/)+/, '')
  return n === 'node-mbt' || n.endsWith('/node-mbt')
}

function parsePositiveInt(val, label) {
  if (val === null || val === undefined || val === '') return { ok: true, value: null }
  if (typeof val === 'string') {
    if (!DIGITS_RE.test(val)) return { ok: false, error: `${label} must be a positive integer (got '${val}')` }
    const n = Number(val)
    if (!Number.isSafeInteger(n) || n <= 0) return { ok: false, error: `${label} must be a positive integer (got '${val}')` }
    return { ok: true, value: n }
  }
  if (typeof val === 'number') {
    if (!Number.isSafeInteger(val) || val <= 0) return { ok: false, error: `${label} must be a positive integer (got ${val})` }
    return { ok: true, value: val }
  }
  return { ok: false, error: `${label} must be a positive integer` }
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

function matchesArtifactScope(absArtifact, filePath, expectedArtifactName) {
  if (!expectedArtifactName) return true
  const rel = relative(absArtifact, filePath)
  const parts = rel.split(sep).filter(Boolean)
  // Single-artifact flat download places files directly under absArtifact (parts.length === 1),
  // whereas multi-artifact or named-subdir download places them under <expectedArtifactName>/...
  if (parts.length === 1) return true
  return parts[0] === expectedArtifactName
}

export function verifyStagedBinary({ path, expectedSha256, expectedBytes } = {}) {
  const errors = []
  if (!path) errors.push('staged binary path is required')
  if (typeof expectedSha256 !== 'string' || !SHA256_RE.test(expectedSha256)) {
    errors.push(`expectedSha256 must be a 64-char lowercase hex SHA-256 (got '${String(expectedSha256)}')`)
  }
  const parsedBytes = parsePositiveInt(expectedBytes, 'expectedBytes')
  if (!parsedBytes.ok || parsedBytes.value === null) {
    errors.push(parsedBytes.error ?? 'expectedBytes is required')
  }
  if (errors.length > 0) return { ok: false, errors }

  let st
  try {
    st = lstatSync(path)
  } catch (err) {
    return { ok: false, errors: [`cannot stat staged binary '${path}': ${err.message}`] }
  }
  if (st.isSymbolicLink() || !st.isFile()) {
    return { ok: false, errors: [`staged binary '${path}' must be a regular non-symlink file`] }
  }
  const actual = sha256File(path)
  if (actual.bytes !== parsedBytes.value) {
    errors.push(`staged binary byte length mismatch for '${path}': actual=${actual.bytes}, expected=${parsedBytes.value}`)
  }
  if (actual.sha256 !== expectedSha256) {
    errors.push(`staged binary SHA-256 mismatch for '${path}': actual=${actual.sha256}, expected=${expectedSha256}`)
  }
  if (errors.length > 0) {
    return { ok: false, path: resolve(path), actualSha256: actual.sha256, actualBytes: actual.bytes, errors }
  }
  return { ok: true, path: resolve(path), sha256: actual.sha256, bytes: actual.bytes, errors: [] }
}

export function stageProducerNodeMbt({
  artifactDir,
  expectedRevision,
  expectedProfile = 'desktop-host-dsh-compat',
  expectedBinarySha256 = null,
  expectedBinaryBytes = null,
  expectedRunId = null,
  expectedArtifactName = null,
  mode = 'locked',
  outPath = null,
} = {}) {
  const errors = []
  if (!artifactDir) errors.push('--artifact-dir is required')
  if (!expectedRevision) errors.push('--expected-revision is required')
  if (mode !== 'locked' && mode !== 'override') {
    errors.push(`--mode must be 'locked' or 'override' (got '${String(mode)}')`)
  }
  if (expectedBinarySha256 !== null && expectedBinarySha256 !== undefined && expectedBinarySha256 !== '') {
    if (typeof expectedBinarySha256 !== 'string' || !SHA256_RE.test(expectedBinarySha256)) {
      errors.push(`--expected-binary-sha256 must be a 64-char lowercase hex SHA-256 (got '${String(expectedBinarySha256)}')`)
    }
  } else if (mode === 'locked') {
    errors.push('--expected-binary-sha256 is required in locked mode')
  }

  const parsedBytes = parsePositiveInt(expectedBinaryBytes, '--expected-binary-bytes')
  if (!parsedBytes.ok) {
    errors.push(parsedBytes.error)
  } else if (parsedBytes.value === null && mode === 'locked') {
    errors.push('--expected-binary-bytes is required in locked mode')
  }

  let normalizedRunId = null
  if (expectedRunId !== null && expectedRunId !== undefined && expectedRunId !== '') {
    const runStr = String(expectedRunId)
    if (!DIGITS_RE.test(runStr) || Number(runStr) <= 0) {
      errors.push(`--expected-run-id must be a positive integer string (got '${runStr}')`)
    } else {
      normalizedRunId = runStr
    }
  }

  if (errors.length > 0) return { ok: false, mode, errors }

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
    return { ok: false, mode, errors: selection.errors, candidates: selection.candidates }
  }
  const evidencePath = selection.path
  let doc
  try {
    doc = JSON.parse(readFileSync(evidencePath, 'utf8'))
  } catch (err) {
    return { ok: false, mode, errors: [`cannot parse node.mbt evidence: ${err.message}`] }
  }

  const evidenceRunId = doc.metrics?.runId ?? doc.runId ?? doc.workflowRunId ?? null
  if (normalizedRunId !== null) {
    if (evidenceRunId === null || String(evidenceRunId) !== normalizedRunId) {
      return {
        ok: false,
        mode,
        errors: [`producer evidence runId mismatch: evidence=${String(evidenceRunId)}, expected=${normalizedRunId}`],
        evidencePath,
      }
    }
  }

  const helperArtifacts = (Array.isArray(doc.artifacts) ? doc.artifacts : []).filter(a => a && isHelperName(a.name))
  if (helperArtifacts.length === 0) {
    return { ok: false, mode, errors: ['node.mbt evidence has no node-mbt helper artifact'], evidencePath }
  }
  if (helperArtifacts.length > 1) {
    return {
      ok: false,
      mode,
      errors: [`node.mbt evidence has multiple helper artifacts: ${helperArtifacts.map(a => a.name).join(', ')}`],
      evidencePath,
    }
  }
  const helperArt = helperArtifacts[0]
  if (
    typeof helperArt.sha256 !== 'string' ||
    !SHA256_RE.test(helperArt.sha256) ||
    !Number.isInteger(helperArt.bytes) ||
    helperArt.bytes <= 0
  ) {
    return { ok: false, mode, errors: ['node.mbt helper artifact has invalid sha256/bytes'], evidencePath }
  }

  // 3-way check step 1: Lock expected values vs Producer Evidence
  if (expectedBinarySha256 && helperArt.sha256 !== expectedBinarySha256) {
    return {
      ok: false,
      mode,
      errors: [
        `producer evidence binary SHA-256 mismatch vs lock: evidence=${helperArt.sha256}, expected=${expectedBinarySha256}`,
      ],
      evidencePath,
      helperArtifact: helperArt,
    }
  }
  if (parsedBytes.value !== null && helperArt.bytes !== parsedBytes.value) {
    return {
      ok: false,
      mode,
      errors: [
        `producer evidence binary byte length mismatch vs lock: evidence=${helperArt.bytes}, expected=${parsedBytes.value}`,
      ],
      evidencePath,
      helperArtifact: helperArt,
    }
  }

  const targetSha256 = expectedBinarySha256 || helperArt.sha256
  const targetBytes = parsedBytes.value ?? helperArt.bytes

  // 3-way check step 2: Disk regular file vs Lock & Producer Evidence
  let found = null
  const rejectedDiagnostics = []
  for (const file of listRegularFiles(absArtifact)) {
    let st
    try {
      st = lstatSync(file)
    } catch {
      continue
    }
    if (st.isSymbolicLink() || !st.isFile()) continue
    if (!matchesArtifactScope(absArtifact, file, expectedArtifactName)) {
      if (basename(file) === 'node-mbt') {
        rejectedDiagnostics.push(`ignored helper outside expected artifact '${expectedArtifactName}': ${relative(absArtifact, file)}`)
      }
      continue
    }
    if (st.size !== targetBytes) {
      if (basename(file) === 'node-mbt') {
        rejectedDiagnostics.push(`byte length mismatch at ${relative(absArtifact, file)}: actual=${st.size}, expected=${targetBytes}`)
      }
      continue
    }
    const info = sha256File(file)
    if (info.sha256 === targetSha256 && info.bytes === targetBytes) {
      if (basename(file) === 'node-mbt') {
        found = file
        break
      }
      found ??= file
    } else if (basename(file) === 'node-mbt') {
      rejectedDiagnostics.push(`SHA-256 mismatch (same byte length ${info.bytes}) at ${relative(absArtifact, file)}: actual=${info.sha256}, expected=${targetSha256}`)
    }
  }
  if (!found) {
    const detail = rejectedDiagnostics.length > 0 ? `; diagnostics: ${rejectedDiagnostics.join(' | ')}` : ''
    return {
      ok: false,
      mode,
      errors: [
        `no downloaded file matches node.mbt helper artifact '${helperArt.name}' (sha256=${targetSha256}, bytes=${targetBytes}${expectedArtifactName ? `, artifact=${expectedArtifactName}` : ''}); rebuilding in emoon is not accepted${detail}`,
      ],
      evidencePath,
      helperArtifact: helperArt,
    }
  }

  const evidenceInfo = sha256File(evidencePath)
  const res = {
    ok: true,
    mode,
    adoptionEligible: mode === 'locked',
    path: resolve(found),
    name: helperArt.name,
    sha256: targetSha256,
    bytes: targetBytes,
    expectedBinarySha256: expectedBinarySha256 || null,
    expectedBinaryBytes: parsedBytes.value,
    expectedRunId: normalizedRunId,
    expectedArtifactName: expectedArtifactName || null,
    evidenceRunId: evidenceRunId !== null ? String(evidenceRunId) : null,
    evidenceBinarySha256: helperArt.sha256,
    evidenceBinaryBytes: helperArt.bytes,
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
  let expectedBinarySha256 = null
  let expectedBinaryBytes = null
  let expectedRunId = null
  let expectedArtifactName = null
  let mode = 'locked'
  let outPath = null
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i]
    if (a === '--artifact-dir') artifactDir = argv[++i] ?? ''
    else if (a === '--expected-revision') expectedRevision = argv[++i] ?? ''
    else if (a === '--expected-profile') expectedProfile = argv[++i] ?? expectedProfile
    else if (a === '--expected-binary-sha256') expectedBinarySha256 = argv[++i] ?? ''
    else if (a === '--expected-binary-bytes') expectedBinaryBytes = argv[++i] ?? ''
    else if (a === '--expected-run-id') expectedRunId = argv[++i] ?? ''
    else if (a === '--expected-artifact-name') expectedArtifactName = argv[++i] ?? ''
    else if (a === '--mode') mode = argv[++i] ?? ''
    else if (a === '--out') outPath = argv[++i] ?? null
    else {
      console.error(`Unknown argument: ${a}`)
      process.exit(2)
    }
  }
  if (!artifactDir || !expectedRevision) {
    console.error(
      'Usage: stage_producer_node_mbt.mjs --artifact-dir <dir> --expected-revision <sha> [--expected-profile <profile>] [--expected-binary-sha256 <hex64>] [--expected-binary-bytes <int>] [--expected-run-id <id>] [--expected-artifact-name <name>] [--mode locked|override] [--out <report.json>]',
    )
    process.exit(2)
  }
  const res = stageProducerNodeMbt({
    artifactDir,
    expectedRevision,
    expectedProfile,
    expectedBinarySha256,
    expectedBinaryBytes,
    expectedRunId,
    expectedArtifactName,
    mode,
    outPath,
  })
  if (!res.ok) {
    for (const e of res.errors) console.error(`ERROR: ${e}`)
    process.exit(1)
  }
  console.log(JSON.stringify({
    ok: true,
    mode: res.mode,
    adoptionEligible: res.adoptionEligible,
    path: res.path,
    name: res.name,
    sha256: res.sha256,
    bytes: res.bytes,
    profile: res.profile,
    adoptedSha: res.adoptedSha,
    evidenceRunId: res.evidenceRunId,
    evidencePath: res.evidencePath,
    evidenceSha256: res.evidenceSha256,
  }, null, 2))
  process.exit(0)
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  runCli(process.argv.slice(2))
}
