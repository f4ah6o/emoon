#!/usr/bin/env node
/**
 * Shared 3-repo integration-evidence.json (schemaVersion=1) builder and validator
 * for f4ah6o/emoon, f4ah6o/node.mbt, and gpui-mbt/gpui.mbt.
 */

import { createHash } from 'node:crypto'
import { execFileSync } from 'node:child_process'
import { readFileSync, statSync, writeFileSync } from 'node:fs'
import { basename, resolve } from 'node:path'

export const VALID_STATUSES = new Set(['PASS', 'FAIL', 'SKIP', 'NOT_RUN'])
export const VALID_OS = new Set(['linux', 'darwin'])
export const VALID_ARCH = new Set(['x64', 'arm64'])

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

export function buildIntegrationEvidence({
  repository = 'f4ah6o/emoon',
  sourceSha,
  dirty = false,
  diffDigest = null,
  os,
  arch,
  toolchain = {},
  profile,
  dependencies = {},
  artifacts = [],
  checks = [],
  metrics = {},
  measured = true,
}) {
  const doc = {
    schemaVersion: 1,
    repository,
    sourceSha,
    dirty: Boolean(dirty),
    ...(dirty ? { diffDigest } : {}),
    os,
    arch,
    toolchain,
    profile,
    dependencies,
    artifacts,
    checks,
    metrics,
    measured: Boolean(measured),
  }
  const validation = validateIntegrationEvidence(doc)
  if (!validation.ok) {
    throw Error(`Invalid integration-evidence.json: ${validation.errors.join('; ')}`)
  }
  return doc
}

export function validateIntegrationEvidence(doc, opts = {}) {
  const errors = []
  if (!doc || typeof doc !== 'object') {
    return { ok: false, errors: ['document must be a JSON object'] }
  }
  if (doc.schemaVersion !== 1) errors.push('schemaVersion must be 1')
  if (typeof doc.repository !== 'string' || !doc.repository.includes('/')) {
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
  if (!VALID_OS.has(doc.os)) errors.push(`os must be one of linux/darwin, got ${doc.os}`)
  if (!VALID_ARCH.has(doc.arch)) errors.push(`arch must be one of x64/arm64, got ${doc.arch}`)
  if (!doc.toolchain || typeof doc.toolchain !== 'object') errors.push('toolchain must be an object')
  if (typeof doc.profile !== 'string' || !doc.profile.trim()) errors.push('profile must be a non-empty string')
  if (!doc.dependencies || typeof doc.dependencies !== 'object') errors.push('dependencies must be an object')

  if (!Array.isArray(doc.artifacts)) {
    errors.push('artifacts must be an array')
  } else {
    for (const [i, a] of doc.artifacts.entries()) {
      if (!a || typeof a !== 'object') {
        errors.push(`artifacts[${i}] must be an object`)
        continue
      }
      if (typeof a.name !== 'string' || !a.name) errors.push(`artifacts[${i}].name must be non-empty`)
      if (typeof a.sha256 !== 'string' || !HEX_64.test(a.sha256)) errors.push(`artifacts[${i}].sha256 must be 64-char hex`)
      if (!Number.isInteger(a.bytes) || a.bytes < 0) errors.push(`artifacts[${i}].bytes must be a non-negative integer`)
    }
  }

  if (!Array.isArray(doc.checks)) {
    errors.push('checks must be an array')
  } else {
    for (const [i, c] of doc.checks.entries()) {
      if (!c || typeof c !== 'object') {
        errors.push(`checks[${i}] must be an object`)
        continue
      }
      if (typeof c.id !== 'string' || !c.id) errors.push(`checks[${i}].id must be non-empty`)
      if (!VALID_STATUSES.has(c.status)) errors.push(`checks[${i}].status invalid: ${c.status}`)
      if (typeof c.detail !== 'string') errors.push(`checks[${i}].detail must be a string`)
      if (c.evidence === undefined) errors.push(`checks[${i}].evidence must be present`)
    }
  }

  if (!doc.metrics || typeof doc.metrics !== 'object') errors.push('metrics must be an object')

  if (opts.expectedSourceSha && doc.sourceSha !== opts.expectedSourceSha) {
    errors.push(`stale sourceSha: got ${doc.sourceSha}, expected ${opts.expectedSourceSha}`)
  }
  if (opts.expectedArtifacts && Array.isArray(doc.artifacts)) {
    for (const [name, expectedSha] of Object.entries(opts.expectedArtifacts)) {
      const found = doc.artifacts.find(a => a.name === name)
      if (!found) {
        errors.push(`missing expected artifact '${name}'`)
      } else if (found.sha256 !== expectedSha) {
        errors.push(`artifact '${name}' sha256 mismatch: got ${found.sha256}, expected ${expectedSha}`)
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
 * Aggregate evidence documents from emoon, node.mbt, and gpui.mbt for a single OS/arch/profile
 * and determine whether all required adoption gates are satisfied.
 */
export function evaluateAdoptionEvidence({
  os,
  arch,
  expectedRevisions = {},
  expectedHelperSha256 = '',
  documents = [],
}) {
  const errors = []
  const checkMap = new Map()

  for (const doc of documents) {
    const repo = doc?.repository
    const expectedSourceSha = repo ? expectedRevisions[repo] : undefined
    const v = validateIntegrationEvidence(doc, {
      expectedSourceSha,
      requireMeasured: true,
      forbidDirty: true,
    })
    if (!v.ok) {
      errors.push(`${repo || 'unknown'}: ${v.errors.join('; ')}`)
      continue
    }
    if (doc.os !== os || doc.arch !== arch) {
      errors.push(`${repo}: platform mismatch (${doc.os}/${doc.arch} != ${os}/${arch})`)
      continue
    }
    if (expectedHelperSha256 && (repo === 'f4ah6o/node.mbt' || repo === 'f4ah6o/emoon')) {
      const helper = doc.artifacts.find(a => a.name === 'node-mbt' || a.name.endsWith('/node-mbt'))
      if (!helper || helper.sha256 !== expectedHelperSha256) {
        errors.push(`${repo}: node-mbt helper artifact SHA-256 missing or mismatched`)
      }
    }
    for (const check of doc.checks) {
      checkMap.set(check.id, { ...check, repository: repo })
    }
  }

  const missingChecks = []
  const failedChecks = []
  for (const id of REQUIRED_ADOPTION_CHECK_IDS) {
    const c = checkMap.get(id)
    if (!c) {
      missingChecks.push(id)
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
