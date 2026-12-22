#!/usr/bin/env node
/**
 * Select the producer integration-evidence.json that matches a pre-pinned
 * adoption manifest for one repository.
 *
 * Matching requires BOTH the effective source revision (prHeadSha when it is a
 * distinct real PR head, otherwise sourceSha) and the pinned profile, and also
 * the pinned buildPlanSha256 when the manifest provides one. Runs that upload
 * multiple profile evidences (e.g. f4ah6o/nodecute) therefore cannot be matched
 * by filesystem order, and a stale revision / wrong profile is rejected early.
 */

import { readdirSync, readFileSync, statSync } from 'node:fs'
import { join, resolve } from 'node:path'
import { pathToFileURL } from 'node:url'

const HEX_40 = /^[0-9a-f]{40}$/

function listJsonFiles(root) {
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
      else if (entry.isFile() && entry.name.endsWith('.json')) out.push(p)
    }
  }
  if (root) walk(root)
  return out
}

export function effectiveRevisionOf(doc) {
  if (
    doc &&
    typeof doc.prHeadSha === 'string' &&
    HEX_40.test(doc.prHeadSha) &&
    doc.prHeadSha !== doc.sourceSha
  ) {
    return doc.prHeadSha
  }
  return doc?.sourceSha ?? null
}

export function selectProducerEvidence({ manifest, repo, root = null, file = null } = {}) {
  const errors = []
  if (!manifest || typeof manifest !== 'object') errors.push('manifest must be a plain object')
  const expectedRevision = manifest?.expectedRevisions?.[repo]
  const expectedProfile = manifest?.expectedProfiles?.[repo]
  if (!HEX_40.test(String(expectedRevision))) {
    errors.push(`manifest.expectedRevisions['${repo}'] must be a 40-char lowercase hex SHA`)
  }
  if (typeof expectedProfile !== 'string' || !expectedProfile.trim()) {
    errors.push(`manifest.expectedProfiles['${repo}'] must be a non-empty string`)
  }
  const expectedPlanSha = manifest?.expectedBuildPlanSha256 ?? null
  if (errors.length > 0) return { ok: false, path: null, candidates: [], errors }

  const files = file ? [resolve(file)] : listJsonFiles(root ? resolve(root) : null)
  const candidates = []
  const matches = []
  for (const f of files) {
    let doc
    try {
      if (!statSync(f).isFile()) continue
      doc = JSON.parse(readFileSync(f, 'utf8'))
    } catch {
      continue
    }
    if (!doc || typeof doc !== 'object' || Array.isArray(doc)) continue
    if (doc.repository !== repo) continue
    const candidate = {
      path: f,
      sourceSha: doc.sourceSha ?? null,
      prHeadSha: doc.prHeadSha ?? null,
      effectiveRevision: effectiveRevisionOf(doc),
      profile: doc.profile ?? null,
      buildPlanSha256: doc.metrics?.buildPlanSha256 ?? null,
    }
    candidates.push(candidate)
    const revisionOk = candidate.effectiveRevision === expectedRevision
    const profileOk = candidate.profile === expectedProfile
    // expectedBuildPlanSha256 is the nodecute static-libnode plan; only repos
    // that publish that plan (nodecute/emoon) are subject to it. Applying it to
    // node.mbt or gpui evidence would reject every producer run.
    const planApplies = Boolean(expectedPlanSha) && (repo === 'f4ah6o/nodecute' || repo === 'f4ah6o/emoon')
    const planOk = !planApplies || candidate.buildPlanSha256 === expectedPlanSha
    if (revisionOk && profileOk && planOk) matches.push(candidate)
  }

  if (matches.length === 1) {
    return { ok: true, path: resolve(matches[0].path), candidates, errors: [] }
  }
  if (matches.length > 1) {
    errors.push(
      `ambiguous evidence for '${repo}': ${matches.length} files match revision ${expectedRevision} / profile ${expectedProfile} (${matches.map(m => m.path).join(', ')})`,
    )
  } else {
    errors.push(
      `no evidence for '${repo}' matches expected revision ${expectedRevision} and profile '${expectedProfile}' (candidates: ${candidates.length})`,
    )
  }
  return { ok: false, path: null, candidates, errors }
}

function runCli(argv) {
  let manifestPath = ''
  let repo = ''
  let root = null
  let file = null
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i]
    if (a === '--manifest') manifestPath = argv[++i] ?? ''
    else if (a === '--repo') repo = argv[++i] ?? ''
    else if (a === '--root') root = argv[++i] ?? ''
    else if (a === '--file') file = argv[++i] ?? ''
    else {
      console.error(`Unknown argument: ${a}`)
      process.exit(2)
    }
  }
  if (!manifestPath || !repo || (!root && !file)) {
    console.error('Usage: select_producer_evidence.mjs --manifest <manifest.json> --repo <owner/repo> (--root <artifact-dir> | --file <evidence.json>)')
    process.exit(2)
  }
  let manifest
  try {
    manifest = JSON.parse(readFileSync(resolve(manifestPath), 'utf8'))
  } catch (err) {
    console.error(`Invalid manifest: ${err.message}`)
    process.exit(2)
  }
  const res = selectProducerEvidence({ manifest, repo, root, file })
  if (res.ok) {
    console.log(res.path)
    process.exit(0)
  }
  for (const c of res.candidates) {
    console.error(
      `candidate: ${c.path} sourceSha=${c.sourceSha} prHeadSha=${c.prHeadSha} effective=${c.effectiveRevision} profile=${c.profile} buildPlanSha256=${c.buildPlanSha256}`,
    )
  }
  for (const e of res.errors) console.error(`ERROR: ${e}`)
  process.exit(1)
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  runCli(process.argv.slice(2))
}
