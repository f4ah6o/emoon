#!/usr/bin/env node
/**
 * Shared 4-repo integration-evidence.json (schemaVersion=1) builder, validator,
 * nodecute report adapter, and strict adoption evaluator for:
 *   - f4ah6o/emoon
 *   - f4ah6o/node.mbt
 *   - gpui-mbt/gpui.mbt
 *   - f4ah6o/nodecute
 */

import { createHash } from 'node:crypto'
import { execFileSync } from 'node:child_process'
import { readFileSync, statSync, writeFileSync } from 'node:fs'
import { basename, resolve } from 'node:path'

export const VALID_STATUSES = new Set(['PASS', 'FAIL', 'SKIP', 'NOT_RUN'])
export const VALID_OS = new Set(['linux', 'darwin'])
export const VALID_ARCH = new Set(['x64', 'arm64'])

export const CHECK_OWNER_BY_ID = Object.freeze({
  'node.host.roundtrip': 'f4ah6o/node.mbt',
  'node.host.cleanExit': 'f4ah6o/node.mbt',
  'node.verify': 'f4ah6o/node.mbt',
  'gpui.window.lifecycle': 'gpui-mbt/gpui.mbt',
  'gpui.scene.readback': 'gpui-mbt/gpui.mbt',
  'gpui.text.ime': 'gpui-mbt/gpui.mbt',
  'emoon.d05': 'f4ah6o/emoon',
  'emoon.child.exit': 'f4ah6o/emoon',
  'nodecute.plan': 'f4ah6o/nodecute',
  'nodecute.bootstrap': 'f4ah6o/nodecute',
  'nodecute.libnode.link': 'f4ah6o/nodecute',
  'nodecute.modules.diff': 'f4ah6o/nodecute',
})

export const REQUIRED_CHECKS_BY_REPO = Object.freeze({
  'f4ah6o/node.mbt': ['node.host.roundtrip', 'node.host.cleanExit', 'node.verify'],
  'gpui-mbt/gpui.mbt': ['gpui.window.lifecycle', 'gpui.scene.readback', 'gpui.text.ime'],
  'f4ah6o/emoon': ['emoon.d05', 'emoon.child.exit'],
  'f4ah6o/nodecute': ['nodecute.plan', 'nodecute.bootstrap', 'nodecute.libnode.link'],
})

export const REQUIRED_ADOPTION_CHECK_IDS = [
  'node.host.roundtrip',
  'node.host.cleanExit',
  'node.verify',
  'gpui.window.lifecycle',
  'gpui.scene.readback',
  'gpui.text.ime',
  'emoon.d05',
  'emoon.child.exit',
]

const HEX_40 = /^[0-9a-f]{40}$/
const HEX_64 = /^[0-9a-f]{64}$/

function isPlainObject(v) {
  return v !== null && typeof v === 'object' && !Array.isArray(v)
}

export function sha256Buffer(buf) {
  return createHash('sha256').update(buf).digest('hex')
}

export function describeArtifactFile(filePath, name = basename(filePath)) {
  const abs = resolve(filePath)
  const data = readFileSync(abs)
  return {
    name,
    sha256: sha256Buffer(data),
    bytes: statSync(abs).size,
  }
}

export function collectGitState(repoDir = process.cwd()) {
  const sourceSha = execFileSync('git', ['-C', repoDir, 'rev-parse', 'HEAD'], { encoding: 'utf8' }).trim()
  const statusOut = execFileSync('git', ['-C', repoDir, 'status', '--porcelain'], { encoding: 'utf8' }).trim()
  const dirty = statusOut.length > 0
  let diffDigest = null
  if (dirty) {
    const diffOut = execFileSync('git', ['-C', repoDir, 'diff', 'HEAD'], { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 })
    diffDigest = sha256Buffer(Buffer.from(`${statusOut}\n${diffOut}`, 'utf8'))
  }
  return { sourceSha, dirty, diffDigest }
}

/**
 * Convert raw nodecute report statuses (PASS / FAIL / SKIPPED / EXCLUDED)
 * into integration-evidence.json v1 checks.
 * SKIPPED and EXCLUDED are mapped to SKIP with original status and reason in detail,
 * so they never satisfy required PASS gates.
 */
export function mapNodecuteStatusToEvidence(rawStatus, detail = '') {
  if (rawStatus === 'PASS') return { status: 'PASS', detail: String(detail) }
  if (rawStatus === 'FAIL') return { status: 'FAIL', detail: String(detail) }
  if (rawStatus === 'SKIPPED' || rawStatus === 'EXCLUDED') {
    const reason = detail ? `: ${detail}` : ''
    return { status: 'SKIP', detail: `[nodecute:${rawStatus}]${reason}` }
  }
  return { status: 'NOT_RUN', detail: `[nodecute:${String(rawStatus)}]${detail ? `: ${detail}` : ''}` }
}

export function buildIntegrationEvidence({
  repository = 'f4ah6o/emoon',
  sourceSha,
  dirty,
  diffDigest = null,
  measured,
  os,
  arch,
  toolchain,
  profile,
  dependencies = {},
  artifacts = [],
  checks = [],
  metrics = {},
}) {
  if (typeof measured !== 'boolean') {
    throw Error('measured must be an explicit boolean')
  }
  if (typeof dirty !== 'boolean') {
    throw Error('dirty must be an explicit boolean')
  }
  const doc = {
    schemaVersion: 1,
    repository,
    sourceSha,
    dirty,
    ...(dirty ? { diffDigest } : {}),
    measured,
    os,
    arch,
    toolchain,
    profile,
    dependencies,
    artifacts,
    checks,
    metrics,
  }
  const validation = validateIntegrationEvidence(doc)
  if (!validation.ok) {
    throw Error(`Invalid integration-evidence.json: ${validation.errors.join('; ')}`)
  }
  return doc
}

export function validateIntegrationEvidence(doc, opts = {}) {
  const errors = []
  if (!isPlainObject(doc)) {
    return { ok: false, errors: ['document must be a plain JSON object'] }
  }
  if (doc.schemaVersion !== 1) errors.push('schemaVersion must be 1')
  if (typeof doc.repository !== 'string' || !/^[^/\s]+\/[^/\s]+$/.test(doc.repository)) {
    errors.push('repository must be in owner/repo format')
  }
  if (typeof doc.sourceSha !== 'string' || !HEX_40.test(doc.sourceSha)) {
    errors.push('sourceSha must be a 40-char lowercase hex git SHA')
  }
  if (typeof doc.dirty !== 'boolean') {
    errors.push('dirty must be a boolean')
  } else if (doc.dirty && (typeof doc.diffDigest !== 'string' || !HEX_64.test(doc.diffDigest))) {
    errors.push('dirty evidence must include a 64-char sha256 diffDigest')
  }
  if (!Object.hasOwn(doc, 'measured') || typeof doc.measured !== 'boolean') {
    errors.push('measured must be an explicit boolean')
  }
  if (!VALID_OS.has(doc.os)) errors.push(`os must be one of linux/darwin, got ${String(doc.os)}`)
  if (!VALID_ARCH.has(doc.arch)) errors.push(`arch must be one of x64/arm64, got ${String(doc.arch)}`)

  if (!isPlainObject(doc.toolchain)) {
    errors.push('toolchain must be a non-null plain object of tool names to versions')
  } else {
    for (const [k, v] of Object.entries(doc.toolchain)) {
      if (typeof v !== 'string' || !v.trim()) {
        errors.push(`toolchain.${k} must be a non-empty version string`)
      }
    }
  }

  if (typeof doc.profile !== 'string' || !doc.profile.trim()) {
    errors.push('profile must be a non-empty string')
  }
  if (!isPlainObject(doc.dependencies)) {
    errors.push('dependencies must be a plain object')
  }

  const seenArtifacts = new Set()
  if (!Array.isArray(doc.artifacts)) {
    errors.push('artifacts must be an array')
  } else {
    for (const [i, a] of doc.artifacts.entries()) {
      if (!isPlainObject(a)) {
        errors.push(`artifacts[${i}] must be a plain object`)
        continue
      }
      if (typeof a.name !== 'string' || !a.name) {
        errors.push(`artifacts[${i}].name must be non-empty`)
      } else if (seenArtifacts.has(a.name)) {
        errors.push(`duplicate artifact name '${a.name}'`)
      } else {
        seenArtifacts.add(a.name)
      }
      if (typeof a.sha256 !== 'string' || !HEX_64.test(a.sha256)) {
        errors.push(`artifacts[${i}].sha256 must be 64-char hex`)
      }
      if (!Number.isInteger(a.bytes) || a.bytes < 0) {
        errors.push(`artifacts[${i}].bytes must be a non-negative integer`)
      }
    }
  }

  const seenChecks = new Set()
  if (!Array.isArray(doc.checks)) {
    errors.push('checks must be an array')
  } else {
    for (const [i, c] of doc.checks.entries()) {
      if (!isPlainObject(c)) {
        errors.push(`checks[${i}] must be a plain object`)
        continue
      }
      if (typeof c.id !== 'string' || !c.id) {
        errors.push(`checks[${i}].id must be non-empty`)
      } else {
        if (seenChecks.has(c.id)) {
          errors.push(`duplicate check id '${c.id}' within ${doc.repository}`)
        }
        seenChecks.add(c.id)
        const owner = CHECK_OWNER_BY_ID[c.id]
        if (owner && doc.repository !== owner) {
          errors.push(`check id '${c.id}' must be issued by '${owner}', not '${doc.repository}'`)
        }
      }
      if (!VALID_STATUSES.has(c.status)) errors.push(`checks[${i}].status invalid: ${String(c.status)}`)
      if (typeof c.detail !== 'string') errors.push(`checks[${i}].detail must be a string`)
      if (!Object.hasOwn(c, 'evidence') || c.evidence === undefined) {
        errors.push(`checks[${i}].evidence must be present`)
      }
    }
  }

  if (!isPlainObject(doc.metrics)) errors.push('metrics must be a plain object')

  if (opts.expectedSourceSha && doc.sourceSha !== opts.expectedSourceSha) {
    errors.push(`stale sourceSha: got ${doc.sourceSha}, expected ${opts.expectedSourceSha}`)
  }
  if (opts.expectedProfile && doc.profile !== opts.expectedProfile) {
    errors.push(`profile mismatch for ${doc.repository}: got '${doc.profile}', expected '${opts.expectedProfile}'`)
  }
  if (opts.expectedArtifacts && Array.isArray(doc.artifacts)) {
    for (const [name, expectedSha] of Object.entries(opts.expectedArtifacts)) {
      if (typeof expectedSha !== 'string' || !HEX_64.test(expectedSha)) {
        errors.push(`invalid expected sha256 for artifact '${name}'`)
        continue
      }
      const found = doc.artifacts.find(a => a.name === name)
      if (!found) {
        errors.push(`missing expected artifact '${name}'`)
      } else if (found.sha256 !== expectedSha) {
        errors.push(`artifact '${name}' sha256 mismatch: got ${found.sha256}, expected ${expectedSha}`)
      }
    }
  }
  if (opts.artifactFiles && Array.isArray(doc.artifacts)) {
    for (const [name, filePath] of Object.entries(opts.artifactFiles)) {
      const found = doc.artifacts.find(a => a.name === name)
      if (!found) {
        errors.push(`artifact '${name}' missing from evidence for disk verification`)
        continue
      }
      try {
        const actual = describeArtifactFile(filePath, name)
        if (actual.sha256 !== found.sha256 || actual.bytes !== found.bytes) {
          errors.push(
            `artifact '${name}' on disk does not match evidence (disk=${actual.sha256}/${actual.bytes}B, evidence=${found.sha256}/${found.bytes}B)`,
          )
        }
      } catch (err) {
        errors.push(`artifact '${name}' file verification failed: ${err.message}`)
      }
    }
  }
  if (opts.requireMeasured && doc.measured !== true) {
    errors.push('evidence is marked as non-measured/sample and cannot be used for adoption')
  }
  if (opts.forbidDirty && doc.dirty) {
    errors.push('dirty working tree evidence is rejected for adoption')
  }

  return { ok: errors.length === 0, errors }
}

/**
 * Resolve required repositories and check IDs for a given adoption configuration.
 * - Config A: emoon + gpui.mbt + nodecute (no node.mbt)
 * - Config B: emoon + node.mbt + gpui.mbt + nodecute
 */
export function getAdoptionRequirements({
  config = 'B',
  usesNodecute = true,
  usesReplacedModules = false,
} = {}) {
  if (config !== 'A' && config !== 'B') {
    throw Error(`Unsupported adoption config: ${String(config)} (expected 'A' or 'B')`)
  }
  const repositories = ['f4ah6o/emoon', 'gpui-mbt/gpui.mbt']
  if (config === 'B') repositories.push('f4ah6o/node.mbt')
  if (usesNodecute) repositories.push('f4ah6o/nodecute')

  const checkIds = []
  for (const repo of repositories) {
    checkIds.push(...REQUIRED_CHECKS_BY_REPO[repo])
  }
  if (usesNodecute && usesReplacedModules) {
    checkIds.push('nodecute.modules.diff')
  }
  return { repositories, checkIds }
}

/**
 * Aggregate evidence documents across repositories for a single OS/arch/config
 * without last-write-wins overwrites. Enforces exact issuer ownership, unique IDs,
 * exact repository set, per-repo revisions/profiles, artifact hashes, and optional
 * on-disk binary verification.
 */
export function evaluateAdoptionEvidence({
  os,
  arch,
  config = 'B',
  usesNodecute = true,
  usesReplacedModules = false,
  expectedRevisions = {},
  expectedProfiles = {},
  expectedArtifacts = {},
  expectedHelperSha256 = '',
  artifactFiles = {},
  documents = [],
}) {
  const errors = []
  const { repositories: requiredRepos, checkIds: requiredCheckIds } = getAdoptionRequirements({
    config,
    usesNodecute,
    usesReplacedModules,
  })
  const requiredRepoSet = new Set(requiredRepos)

  if (!VALID_OS.has(os)) errors.push(`invalid target os: ${String(os)}`)
  if (!VALID_ARCH.has(arch)) errors.push(`invalid target arch: ${String(arch)}`)

  for (const repo of requiredRepos) {
    const rev = expectedRevisions?.[repo]
    if (typeof rev !== 'string' || !HEX_40.test(rev)) {
      errors.push(`missing or invalid expectedRevisions['${repo}']`)
    }
    const prof = expectedProfiles?.[repo]
    if (typeof prof !== 'string' || !prof.trim()) {
      errors.push(`missing or invalid expectedProfiles['${repo}']`)
    }
  }
  if (config === 'B' && (typeof expectedHelperSha256 !== 'string' || !HEX_64.test(expectedHelperSha256))) {
    errors.push('Config B requires a valid 64-char expectedHelperSha256')
  }

  const seenRepos = new Set()
  const seenCheckIds = new Map() // checkId -> { repo, status }

  for (const [idx, doc] of (Array.isArray(documents) ? documents : []).entries()) {
    const repo = doc?.repository
    if (typeof repo !== 'string' || !repo) {
      errors.push(`documents[${idx}]: missing repository`)
      continue
    }
    if (!requiredRepoSet.has(repo)) {
      errors.push(`unexpected issuer '${repo}' for Config ${config}`)
      continue
    }
    if (seenRepos.has(repo)) {
      errors.push(`duplicate evidence document for repository '${repo}'`)
      continue
    }
    seenRepos.add(repo)

    const repoArtifactFiles = artifactFiles?.[repo]
    const v = validateIntegrationEvidence(doc, {
      expectedSourceSha: expectedRevisions?.[repo],
      expectedProfile: expectedProfiles?.[repo],
      expectedArtifacts: expectedArtifacts?.[repo],
      artifactFiles: repoArtifactFiles,
      requireMeasured: true,
      forbidDirty: true,
    })
    if (!v.ok) {
      errors.push(`${repo}: ${v.errors.join('; ')}`)
      continue
    }
    if (doc.os !== os || doc.arch !== arch) {
      errors.push(`${repo}: platform mismatch (${doc.os}/${doc.arch} != ${os}/${arch})`)
      continue
    }
    if (config === 'B' && expectedHelperSha256 && (repo === 'f4ah6o/node.mbt' || repo === 'f4ah6o/emoon')) {
      const helper = doc.artifacts.find(a => a.name === 'node-mbt' || a.name.endsWith('/node-mbt'))
      if (!helper || helper.sha256 !== expectedHelperSha256) {
        errors.push(`${repo}: node-mbt helper artifact SHA-256 missing or mismatched`)
      }
    }

    for (const check of doc.checks) {
      if (seenCheckIds.has(check.id)) {
        const prev = seenCheckIds.get(check.id)
        errors.push(`duplicate check id '${check.id}' across documents (already seen from ${prev.repository} with status=${prev.status})`)
        continue
      }
      seenCheckIds.set(check.id, { ...check, repository: repo })
    }
  }

  for (const repo of requiredRepos) {
    if (!seenRepos.has(repo)) {
      errors.push(`missing evidence document from required repository '${repo}'`)
    }
  }

  const missingChecks = []
  const failedChecks = []
  for (const id of requiredCheckIds) {
    const c = seenCheckIds.get(id)
    const expectedOwner = CHECK_OWNER_BY_ID[id]
    if (!c) {
      missingChecks.push(id)
    } else if (expectedOwner && c.repository !== expectedOwner) {
      errors.push(`check '${id}' owned by '${expectedOwner}' was issued by '${c.repository}'`)
    } else if (c.status !== 'PASS') {
      failedChecks.push(`${id}=${c.status}`)
    }
  }
  if (missingChecks.length > 0) {
    errors.push(`missing required checks: ${missingChecks.join(', ')}`)
  }
  if (failedChecks.length > 0) {
    errors.push(`non-passing required checks: ${failedChecks.join(', ')}`)
  }

  return {
    ok: errors.length === 0,
    config,
    os,
    arch,
    missingChecks,
    failedChecks,
    errors,
  }
}

export function writeIntegrationEvidence(outPath, doc) {
  const v = validateIntegrationEvidence(doc)
  if (!v.ok) throw Error(`Refusing to write invalid evidence: ${v.errors.join('; ')}`)
  writeFileSync(resolve(outPath), JSON.stringify(doc, null, 2) + '\n')
}
