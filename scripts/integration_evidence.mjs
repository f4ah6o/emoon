#!/usr/bin/env node
/**
 * Shared 4-repo integration-evidence.json (schemaVersion=1) builder, validator,
 * nodecute report adapter, strict adoption evaluator, and CLI for:
 *   - f4ah6o/emoon
 *   - f4ah6o/node.mbt
 *   - gpui-mbt/gpui.mbt
 *   - f4ah6o/nodecute
 */

import { createHash } from 'node:crypto'
import { execFileSync } from 'node:child_process'
import { existsSync, lstatSync, readFileSync, realpathSync, statSync, writeFileSync } from 'node:fs'
import { basename, dirname, isAbsolute, relative, resolve, sep } from 'node:path'
import { pathToFileURL } from 'node:url'
import { evaluateQuitOutcome } from './vrt/d05-host-child.mjs'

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

const DEPENDENCY_KEY_TO_REPO = Object.freeze({
  nodecute: 'f4ah6o/nodecute',
  'f4ah6o/nodecute': 'f4ah6o/nodecute',
  nodeMbt: 'f4ah6o/node.mbt',
  node_mbt: 'f4ah6o/node.mbt',
  'node.mbt': 'f4ah6o/node.mbt',
  'f4ah6o/node.mbt': 'f4ah6o/node.mbt',
  gpui: 'gpui-mbt/gpui.mbt',
  'gpui.mbt': 'gpui-mbt/gpui.mbt',
  'gpui-mbt/gpui.mbt': 'gpui-mbt/gpui.mbt',
  emoon: 'f4ah6o/emoon',
  'f4ah6o/emoon': 'f4ah6o/emoon',
})

const HEX_40 = /^[0-9a-f]{40}$/
const HEX_64 = /^[0-9a-f]{64}$/
const ZERO_40 = '0'.repeat(40)
const ZERO_64 = '0'.repeat(64)

function isValidSha40(v) {
  return typeof v === 'string' && HEX_40.test(v) && v !== ZERO_40
}

function isValidSha64(v) {
  return typeof v === 'string' && HEX_64.test(v) && v !== ZERO_64
}

function isPlainObject(v) {
  return v !== null && typeof v === 'object' && !Array.isArray(v)
}

export function normalizeArtifactPath(name) {
  return String(name ?? '')
    .replace(/\\/g, '/')
    .replace(/^(\.\/)+/, '')
    .replace(/\/+/g, '/')
}

export function isHelperArtifactName(name) {
  const norm = normalizeArtifactPath(name)
  return norm === 'node-mbt' || norm.endsWith('/node-mbt')
}

function hasNonEmptyEvidence(ev) {
  if (typeof ev === 'string') return ev.trim().length > 0
  if (Array.isArray(ev)) return ev.length > 0 && ev.every(item => typeof item === 'string' && item.trim().length > 0)
  if (isPlainObject(ev)) return Object.keys(ev).length > 0
  return false
}

function normalizeRootDirs(rawRoots) {
  const list = typeof rawRoots === 'string'
    ? [rawRoots]
    : Array.isArray(rawRoots)
      ? rawRoots
      : []
  const seen = new Set()
  const out = []
  for (const item of list) {
    if (typeof item !== 'string' || !item.trim()) continue
    const abs = resolve(item)
    if (!seen.has(abs)) {
      seen.add(abs)
      out.push(abs)
    }
  }
  return out
}

function extractEvidenceRefs(ev) {
  if (typeof ev === 'string') {
    const trimmed = ev.trim()
    return trimmed ? [{ ref: trimmed, expectedSha256: null, expectedBytes: null }] : []
  }
  if (Array.isArray(ev)) {
    return ev.flatMap(item => extractEvidenceRefs(item))
  }
  if (isPlainObject(ev)) {
    const pathVal = typeof ev.path === 'string' ? ev.path : typeof ev.file === 'string' ? ev.file : ''
    const trimmed = pathVal.trim()
    if (!trimmed) return []
    return [{
      ref: trimmed,
      expectedSha256: typeof ev.sha256 === 'string' ? ev.sha256 : null,
      expectedBytes: Number.isInteger(ev.bytes) ? ev.bytes : null,
    }]
  }
  return []
}

export function resolveCheckEvidenceOnDisk({ repo, check, roots } = {}) {
  const errors = []
  const files = []
  const refs = extractEvidenceRefs(check?.evidence)
  if (refs.length === 0) {
    return {
      ok: false,
      files,
      errors: [`${repo}: required check '${String(check?.id)}' has no resolvable evidence file reference`],
    }
  }
  const rootDirs = normalizeRootDirs(roots)
  if (rootDirs.length === 0) {
    return {
      ok: false,
      files,
      errors: [`${repo}: no evidence root directory configured to verify check '${String(check?.id)}' evidence`],
    }
  }
  for (const entry of refs) {
    const rawRef = entry.ref
    if (isAbsolute(rawRef) || rawRef.startsWith('\\') || rawRef.replace(/\\/g, '/').split('/').includes('..')) {
      errors.push(`${repo}: check '${check.id}' evidence path '${rawRef}' must be a relative path without '..' traversal`)
      continue
    }
    const normRef = normalizeArtifactPath(rawRef)
    let matched = null
    let fatalError = null
    for (const rootDir of rootDirs) {
      let realRoot
      try {
        const rootStat = lstatSync(rootDir)
        if (!rootStat.isDirectory()) continue
        realRoot = realpathSync(rootDir)
      } catch {
        continue
      }
      const candidate = resolve(rootDir, normRef)
      const relToRoot = relative(rootDir, candidate)
      if (!relToRoot || relToRoot.startsWith('..') || isAbsolute(relToRoot)) continue
      let lst
      try {
        lst = lstatSync(candidate)
      } catch {
        continue
      }
      if (lst.isSymbolicLink()) {
        fatalError = `${repo}: check '${check.id}' evidence '${rawRef}' is a symlink (${candidate})`
        break
      }
      if (!lst.isFile()) {
        fatalError = `${repo}: check '${check.id}' evidence '${rawRef}' is not a regular file (${candidate})`
        break
      }
      let realCandidate
      try {
        realCandidate = realpathSync(candidate)
      } catch (err) {
        fatalError = `${repo}: check '${check.id}' evidence '${rawRef}' realpath failed: ${err.message}`
        break
      }
      const realRel = relative(realRoot, realCandidate)
      if (!realRel || realRel.startsWith('..') || isAbsolute(realRel)) {
        fatalError = `${repo}: check '${check.id}' evidence '${rawRef}' escapes evidence root via symlink`
        break
      }
      const data = readFileSync(candidate)
      if (data.length === 0) {
        fatalError = `${repo}: check '${check.id}' evidence file '${rawRef}' is empty (0 bytes)`
        break
      }
      const sha256 = sha256Buffer(data)
      if (entry.expectedSha256 !== null && sha256 !== entry.expectedSha256) {
        fatalError = `${repo}: check '${check.id}' evidence '${rawRef}' sha256 mismatch (disk=${sha256}, expected=${entry.expectedSha256})`
        break
      }
      if (entry.expectedBytes !== null && data.length !== entry.expectedBytes) {
        fatalError = `${repo}: check '${check.id}' evidence '${rawRef}' bytes mismatch (disk=${data.length}B, expected=${entry.expectedBytes}B)`
        break
      }
      matched = {
        ref: normRef,
        path: candidate,
        sha256,
        bytes: data.length,
      }
      break
    }
    if (fatalError) {
      errors.push(fatalError)
    } else if (matched) {
      files.push(matched)
    } else {
      errors.push(`${repo}: check '${check.id}' evidence file '${rawRef}' not found on disk`)
    }
  }
  return { ok: errors.length === 0, files, errors }
}

function inspectNodeVerifyCompatibility(nodeDoc) {
  const check = Array.isArray(nodeDoc?.checks)
    ? nodeDoc.checks.find(c => c && c.id === 'node.verify')
    : null
  const detail = String(check?.detail ?? '')
  const metrics = isPlainObject(nodeDoc?.metrics) ? nodeDoc.metrics : {}
  let rawRc = null
  if (Number.isInteger(metrics.verifyRawRc)) rawRc = metrics.verifyRawRc
  else if (Number.isInteger(metrics.rawRc)) rawRc = metrics.rawRc
  else {
    const m = detail.match(/(?:raw_?rc|rc)\s*=\s*(-?\d+)/i)
    if (m) rawRc = Number.parseInt(m[1], 10)
  }
  let knownDiffCount = null
  if (Number.isInteger(metrics.knownDiffCount)) knownDiffCount = metrics.knownDiffCount
  else if (Number.isInteger(metrics.allowedKnownDiffs)) knownDiffCount = metrics.allowedKnownDiffs
  else if (Array.isArray(metrics.knownDiffs)) knownDiffCount = metrics.knownDiffs.length
  else {
    const m = detail.match(/(\d+)\s+known[- ]?diffs?/i)
    if (m) knownDiffCount = Number.parseInt(m[1], 10)
  }
  let mode = 'unspecified'
  if (rawRc === 0 && (knownDiffCount === null || knownDiffCount === 0)) {
    mode = 'clean-rc0'
  } else if ((rawRc !== null && rawRc !== 0) || (knownDiffCount !== null && knownDiffCount > 0)) {
    mode = 'known-diff-tolerated'
  }
  return {
    status: check?.status ?? null,
    rawRc,
    knownDiffCount,
    mode,
  }
}

export function sha256Buffer(buf) {
  return createHash('sha256').update(buf).digest('hex')
}

export function describeArtifactFile(filePath, name = basename(filePath), opts = {}) {
  const abs = resolve(filePath)
  if (opts.rejectSymlink) {
    const lst = lstatSync(abs)
    if (lst.isSymbolicLink()) {
      throw Error(`refusing symlink artifact file: ${abs}`)
    }
    if (!lst.isFile()) {
      throw Error(`artifact path is not a regular file: ${abs}`)
    }
  }
  const data = readFileSync(abs)
  return {
    name,
    sha256: sha256Buffer(data),
    bytes: statSync(abs).size,
  }
}

export function collectGitState(repoDir = process.cwd()) {
  const sourceSha = execFileSync('git', ['-C', repoDir, 'rev-parse', 'HEAD'], { encoding: 'utf8' }).trim()
  const statusOut = execFileSync('git', ['-C', repoDir, 'status', '--porcelain'], { encoding: 'utf8' }).trimEnd()
  const dirtyLines = statusOut ? statusOut.split('\n').filter(Boolean) : []
  const dirty = dirtyLines.length > 0
  let diffDigest = null
  if (dirty) {
    const diffOut = execFileSync('git', ['-C', repoDir, 'diff', 'HEAD'], { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 })
    diffDigest = sha256Buffer(Buffer.from(`${statusOut.trim()}\n${diffOut}`, 'utf8'))
  }
  return {
    sourceSha,
    dirty,
    diffDigest,
    dirtyFileCount: dirtyLines.length,
    dirtyFiles: dirtyLines.slice(0, 100),
  }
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
  prHeadSha = null,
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
  const normalizedArch = arch === 'amd64' ? 'x64' : arch
  const doc = {
    schemaVersion: 1,
    repository,
    sourceSha,
    ...(prHeadSha !== null && prHeadSha !== undefined ? { prHeadSha } : {}),
    dirty,
    ...(dirty ? { diffDigest } : {}),
    measured,
    os,
    arch: normalizedArch,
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
  if (!isValidSha40(doc.sourceSha)) {
    errors.push('sourceSha must be a non-zero 40-char lowercase hex git SHA')
  }
  if (Object.hasOwn(doc, 'prHeadSha') && doc.prHeadSha !== null && !isValidSha40(doc.prHeadSha)) {
    errors.push('prHeadSha must be a non-zero 40-char lowercase hex git SHA or null when present')
  }
  if (typeof doc.dirty !== 'boolean') {
    errors.push('dirty must be a boolean')
  } else if (doc.dirty && !isValidSha64(doc.diffDigest)) {
    errors.push('dirty evidence must include a non-zero 64-char sha256 diffDigest')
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
  const artifactsByNorm = new Map()
  if (!Array.isArray(doc.artifacts)) {
    errors.push('artifacts must be an array')
  } else {
    for (const [i, a] of doc.artifacts.entries()) {
      if (!isPlainObject(a)) {
        errors.push(`artifacts[${i}] must be a plain object`)
        continue
      }
      if (typeof a.name !== 'string' || !a.name.trim()) {
        errors.push(`artifacts[${i}].name must be non-empty`)
      } else {
        const norm = normalizeArtifactPath(a.name)
        if (seenArtifacts.has(norm)) {
          errors.push(`duplicate artifact name '${a.name}' (normalized '${norm}')`)
        } else {
          seenArtifacts.add(norm)
          artifactsByNorm.set(norm, a)
        }
      }
      if (!isValidSha64(a.sha256)) {
        errors.push(`artifacts[${i}].sha256 must be non-zero 64-char hex`)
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
      } else if (opts.requirePassEvidence && c.status === 'PASS' && !hasNonEmptyEvidence(c.evidence)) {
        errors.push(`checks[${i}] ('${String(c.id)}') has status PASS but missing/empty evidence reference`)
      }
    }
  }

  if (!isPlainObject(doc.metrics)) errors.push('metrics must be a plain object')

  if (opts.expectedSourceSha) {
    // On pull_request runs the workflow may check out GitHub's temporary merge
    // commit as sourceSha while recording the real PR head in prHeadSha. The
    // adoption manifest must pin that real head; pinning the ephemeral merge
    // commit is rejected so the two revisions are never confused.
    const distinctPrHead = isValidSha40(doc.prHeadSha) && doc.prHeadSha !== doc.sourceSha
    if (distinctPrHead) {
      if (doc.prHeadSha !== opts.expectedSourceSha) {
        errors.push(
          `stale sourceSha: evidence sourceSha=${doc.sourceSha} is a temporary merge commit with prHeadSha=${doc.prHeadSha}; adoption must pin the PR head ${opts.expectedSourceSha}`,
        )
      }
    } else if (doc.sourceSha !== opts.expectedSourceSha) {
      errors.push(`stale sourceSha: got ${doc.sourceSha}, expected ${opts.expectedSourceSha}`)
    }
  }
  if (opts.expectedProfile && doc.profile !== opts.expectedProfile) {
    errors.push(`profile mismatch for ${doc.repository}: got '${doc.profile}', expected '${opts.expectedProfile}'`)
  }
  if (opts.expectedArtifacts !== undefined) {
    if (!isPlainObject(opts.expectedArtifacts)) {
      errors.push('expectedArtifacts must be a plain object')
    } else if (Array.isArray(doc.artifacts)) {
      const seenExpectedNorm = new Map()
      for (const [name, spec] of Object.entries(opts.expectedArtifacts)) {
        const norm = normalizeArtifactPath(name)
        if (seenExpectedNorm.has(norm)) {
          errors.push(`duplicate expectedArtifacts key '${name}' (conflicts with '${seenExpectedNorm.get(norm)}' -> '${norm}')`)
          continue
        }
        seenExpectedNorm.set(norm, name)
        const expectedSha = isPlainObject(spec) ? spec.sha256 : spec
        const expectedBytes = isPlainObject(spec) && Object.hasOwn(spec, 'bytes') ? spec.bytes : null
        if (!isValidSha64(expectedSha)) {
          errors.push(`invalid expected sha256 for artifact '${name}'`)
          continue
        }
        if (expectedBytes !== null && (!Number.isInteger(expectedBytes) || expectedBytes < 0)) {
          errors.push(`invalid expected bytes for artifact '${name}'`)
          continue
        }
        const found = artifactsByNorm.get(norm)
        if (!found) {
          errors.push(`missing expected artifact '${name}'`)
        } else {
          if (found.sha256 !== expectedSha) {
            errors.push(`artifact '${name}' sha256 mismatch: got ${found.sha256}, expected ${expectedSha}`)
          }
          if (expectedBytes !== null && found.bytes !== expectedBytes) {
            errors.push(`artifact '${name}' bytes mismatch: got ${found.bytes}, expected ${expectedBytes}`)
          }
        }
      }
    }
  }
  if (opts.artifactFiles !== undefined) {
    if (!isPlainObject(opts.artifactFiles)) {
      errors.push('artifactFiles must be a plain object')
    } else if (Array.isArray(doc.artifacts)) {
      const seenFileNorm = new Map()
      for (const [name, filePath] of Object.entries(opts.artifactFiles)) {
        const norm = normalizeArtifactPath(name)
        if (seenFileNorm.has(norm)) {
          errors.push(`duplicate artifactFiles key '${name}' (conflicts with '${seenFileNorm.get(norm)}' -> '${norm}')`)
          continue
        }
        seenFileNorm.set(norm, name)
        const found = artifactsByNorm.get(norm)
        if (!found) {
          errors.push(`artifact '${name}' missing from evidence for disk verification`)
          continue
        }
        try {
          const actual = describeArtifactFile(filePath, name, { rejectSymlink: Boolean(opts.requireRegularFiles) })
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
 * When `buildPlan` is supplied, `usesNodecute` and `usesReplacedModules` are
 * derived from the actual BuildPlan so caller flags cannot drop required gates.
 */
function extractReplacementModules(raw, fieldName) {
  if (!Array.isArray(raw)) {
    throw Error(`buildPlan.${fieldName} must be an array`)
  }
  const names = []
  for (const [idx, item] of raw.entries()) {
    if (typeof item === 'string' && item.trim()) {
      names.push(item.trim())
    } else if (isPlainObject(item) && typeof item.module === 'string' && item.module.trim()) {
      names.push(item.module.trim())
    } else {
      throw Error(`buildPlan.${fieldName}[${idx}] must be a non-empty string or object with non-empty 'module'`)
    }
  }
  return [...new Set(names)].sort()
}

export function getAdoptionRequirements({
  config = 'B',
  usesNodecute = true,
  usesReplacedModules = false,
  buildPlan = null,
} = {}) {
  if (config !== 'A' && config !== 'B') {
    throw Error(`Unsupported adoption config: ${String(config)} (expected 'A' or 'B')`)
  }
  let effectiveUsesNodecute = Boolean(usesNodecute)
  let effectiveUsesReplacedModules = Boolean(usesReplacedModules)
  let replacementModules = []
  if (buildPlan !== null && buildPlan !== undefined) {
    if (!isPlainObject(buildPlan)) {
      throw Error('buildPlan must be a plain object when provided')
    }
    if (Object.hasOwn(buildPlan, 'usesNodecute')) {
      if (typeof buildPlan.usesNodecute !== 'boolean') {
        throw Error('buildPlan.usesNodecute must be a boolean')
      }
      if (buildPlan.usesNodecute === true && usesNodecute === false) {
        throw Error('caller flag usesNodecute=false cannot downgrade buildPlan.usesNodecute=true')
      }
      effectiveUsesNodecute = buildPlan.usesNodecute
    }
    const hasCanonical = Object.hasOwn(buildPlan, 'moonbit_replacements')
    const hasLegacySnake = Object.hasOwn(buildPlan, 'replaced_modules')
    const hasLegacyCamel = Object.hasOwn(buildPlan, 'replacedModules')
    const canonicalMods = hasCanonical ? extractReplacementModules(buildPlan.moonbit_replacements, 'moonbit_replacements') : null
    const legacySnakeMods = hasLegacySnake ? extractReplacementModules(buildPlan.replaced_modules, 'replaced_modules') : null
    const legacyCamelMods = hasLegacyCamel ? extractReplacementModules(buildPlan.replacedModules, 'replacedModules') : null
    const definedSets = [canonicalMods, legacySnakeMods, legacyCamelMods].filter(s => s !== null)
    for (let i = 1; i < definedSets.length; i++) {
      if (JSON.stringify(definedSets[i]) !== JSON.stringify(definedSets[0])) {
        throw Error('buildPlan has conflicting moonbit_replacements and legacy replaced_modules/replacedModules')
      }
    }
    if (definedSets.length > 0) {
      replacementModules = definedSets[0]
      if (replacementModules.length > 0) {
        if (usesNodecute === false) {
          throw Error('caller flag usesNodecute=false conflicts with non-empty buildPlan replacements')
        }
        effectiveUsesNodecute = true
        effectiveUsesReplacedModules = true
      } else {
        effectiveUsesReplacedModules = false
      }
    }
  }

  // Both DSH delivery configurations ship emoon with the selective static
  // nodecute libnode: Config A runs all Node.js work on it, and Config B only
  // swaps the Desktop Host child entry to node.mbt. A caller or BuildPlan that
  // tries to drop nodecute would turn adoption into a partial 2-repo check, so
  // it is rejected instead of being silently accepted.
  if (!effectiveUsesNodecute) {
    throw Error(`Config ${config} requires nodecute static libnode; usesNodecute=false or buildPlan.usesNodecute=false is not allowed`)
  }

  const repositories = ['f4ah6o/emoon', 'gpui-mbt/gpui.mbt']
  if (config === 'B') repositories.push('f4ah6o/node.mbt')
  if (effectiveUsesNodecute) repositories.push('f4ah6o/nodecute')

  const checkIds = []
  for (const repo of repositories) {
    checkIds.push(...REQUIRED_CHECKS_BY_REPO[repo])
  }
  if (effectiveUsesNodecute && effectiveUsesReplacedModules) {
    checkIds.push('nodecute.modules.diff')
  }
  return {
    repositories,
    checkIds,
    usesNodecute: effectiveUsesNodecute,
    usesReplacedModules: effectiveUsesReplacedModules,
    replacementModules,
  }
}

/**
 * Aggregate evidence documents across repositories for a single OS/arch/config
 * without last-write-wins overwrites. Enforces exact issuer ownership, unique IDs,
 * exact repository set, per-repo revisions/profiles, cross-repo dependency pin
 * consistency, non-empty PASS evidence references, exact helper path/digest/bytes
 * identity, mandatory SDK artifact pinning, and optional on-disk binary verification.
 *
 * Always returns a structured evaluation object (never throws on malformed input).
 */
export function evaluateAdoptionEvidence(rawInput) {
  const errors = []
  const caveats = []
  if (!isPlainObject(rawInput)) {
    return {
      ok: false,
      config: null,
      os: null,
      arch: null,
      missingChecks: [],
      failedChecks: [],
      errors: ['adoption evaluation input must be a plain object'],
    }
  }

  const {
    os,
    arch,
    config = 'B',
    usesNodecute = true,
    usesReplacedModules = false,
    buildPlan = null,
    expectedBuildPlanSha256 = '',
    expectedRevisions,
    expectedProfiles,
    expectedArtifacts,
    expectedEvidenceSha256,
    evidenceDigests = {},
    expectedRunIds,
    expectedRunAttempts,
    expectedHelperSha256 = '',
    expectedHelperBytes = null,
    artifactFiles = {},
    evidenceRoots = {},
    requireArtifactFiles = false,
    requireCheckEvidenceFiles = false,
    requireCleanNodeVerifyRc0 = false,
    documents,
  } = rawInput

  let reqs
  try {
    reqs = getAdoptionRequirements({ config, usesNodecute, usesReplacedModules, buildPlan })
  } catch (err) {
    return {
      ok: false,
      config,
      os,
      arch,
      missingChecks: [],
      failedChecks: [],
      errors: [err.message],
    }
  }
  const { repositories: requiredRepos, checkIds: requiredCheckIds } = reqs
  const requiredRepoSet = new Set(requiredRepos)

  if (!VALID_OS.has(os)) errors.push(`invalid target os: ${String(os)}`)
  if (!VALID_ARCH.has(arch)) errors.push(`invalid target arch: ${String(arch)}`)

  if (!isPlainObject(expectedRevisions)) {
    errors.push('expectedRevisions must be a plain object')
  }
  if (!isPlainObject(expectedProfiles)) {
    errors.push('expectedProfiles must be a plain object')
  }

  for (const repo of requiredRepos) {
    const rev = isPlainObject(expectedRevisions) ? expectedRevisions[repo] : undefined
    if (!isValidSha40(rev)) {
      errors.push(`missing or invalid expectedRevisions['${repo}']`)
    }
    const prof = isPlainObject(expectedProfiles) ? expectedProfiles[repo] : undefined
    if (typeof prof !== 'string' || !prof.trim()) {
      errors.push(`missing or invalid expectedProfiles['${repo}']`)
    }
  }

  if (config === 'B' && !isValidSha64(expectedHelperSha256)) {
    errors.push('Config B requires a valid non-zero 64-char expectedHelperSha256')
  }
  if (expectedHelperBytes !== null && (!Number.isInteger(expectedHelperBytes) || expectedHelperBytes < 0)) {
    errors.push('expectedHelperBytes must be a non-negative integer when provided')
  }

  if (expectedBuildPlanSha256 && !isValidSha64(expectedBuildPlanSha256)) {
    errors.push('expectedBuildPlanSha256 must be a valid non-zero 64-char sha256 when provided')
  }
  if (expectedBuildPlanSha256 && isPlainObject(buildPlan)) {
    if (!isValidSha64(buildPlan.planSha256)) {
      errors.push(`buildPlan.planSha256 missing or invalid when expectedBuildPlanSha256 is set (expected ${expectedBuildPlanSha256})`)
    } else if (buildPlan.planSha256 !== expectedBuildPlanSha256) {
      errors.push(`buildPlan.planSha256 mismatch: got ${buildPlan.planSha256}, expected ${expectedBuildPlanSha256}`)
    }
  }

  if (expectedEvidenceSha256 !== undefined) {
    if (!isPlainObject(expectedEvidenceSha256)) {
      errors.push('expectedEvidenceSha256 must be a plain object when provided')
    } else {
      for (const repo of requiredRepos) {
        if (!isValidSha64(expectedEvidenceSha256[repo])) {
          errors.push(`missing or invalid expectedEvidenceSha256['${repo}']`)
        }
      }
      for (const repo of Object.keys(expectedEvidenceSha256)) {
        if (!requiredRepoSet.has(repo)) {
          errors.push(`unexpected expectedEvidenceSha256 entry for '${repo}' in Config ${config}`)
        }
      }
    }
  }

  if (expectedRunIds !== undefined) {
    if (!isPlainObject(expectedRunIds)) {
      errors.push('expectedRunIds must be a plain object when provided')
    } else {
      for (const repo of Object.keys(expectedRunIds)) {
        if (!requiredRepoSet.has(repo)) {
          errors.push(`unexpected expectedRunIds entry for '${repo}' in Config ${config}`)
        }
      }
    }
  }
  if (expectedRunAttempts !== undefined) {
    if (!isPlainObject(expectedRunAttempts)) {
      errors.push('expectedRunAttempts must be a plain object when provided')
    } else {
      for (const repo of Object.keys(expectedRunAttempts)) {
        if (!requiredRepoSet.has(repo)) {
          errors.push(`unexpected expectedRunAttempts entry for '${repo}' in Config ${config}`)
        }
      }
    }
  }

  // Every pinned adoption artifact must carry both its content hash and byte
  // length so a rebuilt file can never be treated as the same deliverable.
  if (expectedArtifacts !== undefined) {
    if (!isPlainObject(expectedArtifacts)) {
      errors.push('expectedArtifacts must be a plain object when provided')
    } else {
      for (const [repo, map] of Object.entries(expectedArtifacts)) {
        if (!isPlainObject(map)) {
          errors.push(`expectedArtifacts['${repo}'] must be a plain object`)
          continue
        }
        for (const [name, spec] of Object.entries(map)) {
          if (
            !isPlainObject(spec) ||
            !isValidSha64(spec.sha256) ||
            !Number.isInteger(spec.bytes) ||
            spec.bytes < 0
          ) {
            errors.push(`expectedArtifacts['${repo}']['${name}'] must pin sha256 and non-negative bytes`)
          }
        }
      }
    }
  }

  const pinnedEntries = (repo, artifactName) => {
    const map = isPlainObject(expectedArtifacts) ? expectedArtifacts[repo] : undefined
    if (!isPlainObject(map)) return []
    const norm = normalizeArtifactPath(artifactName)
    return Object.entries(map).filter(([k]) => normalizeArtifactPath(k) === norm)
  }
  const requirePinned = (repo, artifactName, reason) => {
    const entries = pinnedEntries(repo, artifactName)
    if (entries.length === 0) {
      errors.push(
        `adoption manifest must pin expectedArtifacts['${repo}']['${artifactName}']${reason ? ` (${reason})` : ''}`,
      )
      return null
    }
    if (entries.length > 1) {
      errors.push(
        `adoption manifest has duplicate expectedArtifacts entries for '${repo}':'${artifactName}' (${entries.map(([k]) => k).join(', ')})`,
      )
      return null
    }
    const spec = entries[0][1]
    if (!isPlainObject(spec) || !isValidSha64(spec.sha256) || !Number.isInteger(spec.bytes) || spec.bytes < 0) {
      return null
    }
    return spec
  }

  // DSH distribution adoption always requires dist/dsh to be pinned in expectedArtifacts['f4ah6o/emoon']
  const emoonExpectedMap = isPlainObject(expectedArtifacts) && isPlainObject(expectedArtifacts['f4ah6o/emoon'])
    ? expectedArtifacts['f4ah6o/emoon']
    : null
  const emoonExpectedDshEntries = emoonExpectedMap
    ? Object.entries(emoonExpectedMap).filter(([k]) => normalizeArtifactPath(k) === 'dist/dsh')
    : []
  let pinnedDshSha = null
  let pinnedDshBytes = null
  if (emoonExpectedDshEntries.length === 0) {
    errors.push("adoption manifest must pin non-empty expectedArtifacts['f4ah6o/emoon']['dist/dsh']")
  } else if (emoonExpectedDshEntries.length > 1) {
    errors.push(`f4ah6o/emoon: duplicate expectedArtifacts entries for 'dist/dsh' (${emoonExpectedDshEntries.map(([k]) => k).join(', ')})`)
  } else {
    const [, dshSpec] = emoonExpectedDshEntries[0]
    const shaCandidate = isPlainObject(dshSpec) ? dshSpec.sha256 : dshSpec
    const bytesCandidate = isPlainObject(dshSpec) && Object.hasOwn(dshSpec, 'bytes') ? dshSpec.bytes : null
    if (!isValidSha64(shaCandidate)) {
      errors.push("f4ah6o/emoon: invalid expected sha256 for required artifact 'dist/dsh'")
    } else {
      pinnedDshSha = shaCandidate
    }
    if (bytesCandidate === null) {
      errors.push("f4ah6o/emoon: expectedArtifacts['dist/dsh'] must pin bytes")
    } else if (!Number.isInteger(bytesCandidate) || bytesCandidate < 0) {
      errors.push("f4ah6o/emoon: invalid expected bytes for required artifact 'dist/dsh'")
    } else {
      pinnedDshBytes = bytesCandidate
    }
  }

  // Manifest must pin the exact static-libnode SDK artifacts delivered by
  // f4ah6o/nodecute. Config A and B both consume them; the emoon pins must
  // match the nodecute pins so a rebuilt archive cannot be paired with them.
  if (reqs.usesNodecute) {
    const nodecuteExpected = isPlainObject(expectedArtifacts) ? expectedArtifacts['f4ah6o/nodecute'] : undefined
    if (!isPlainObject(nodecuteExpected) || Object.keys(nodecuteExpected).length === 0) {
      errors.push("adoption manifest must pin non-empty expectedArtifacts['f4ah6o/nodecute'] when usesNodecute=true")
    } else {
      for (const requiredSdkName of ['lib/libnode.a', 'sdk-manifest.json']) {
        requirePinned('f4ah6o/nodecute', requiredSdkName, 'static libnode SDK artifact')
      }
    }
    for (const requiredSdkName of ['lib/libnode.a', 'sdk-manifest.json']) {
      const emoonPin = requirePinned('f4ah6o/emoon', requiredSdkName, 'SDK artifact consumed by emoon')
      const nodecutePin = pinnedEntries('f4ah6o/nodecute', requiredSdkName)
      if (emoonPin && nodecutePin.length === 1 && isPlainObject(nodecutePin[0][1])) {
        const nc = nodecutePin[0][1]
        if (emoonPin.sha256 !== nc.sha256 || emoonPin.bytes !== nc.bytes) {
          errors.push(`expectedArtifacts: '${requiredSdkName}' pins differ between f4ah6o/nodecute and f4ah6o/emoon`)
        }
      }
    }
  } else if (expectedArtifacts !== undefined && !isPlainObject(expectedArtifacts)) {
    errors.push('expectedArtifacts must be a plain object when provided')
  }

  // Config B must pin the node.mbt helper hash AND byte length in both the
  // producer and consumer evidence; expectedHelperBytes closes the byte half.
  if (config === 'B') {
    if (expectedHelperBytes === null) {
      errors.push('Config B requires expectedHelperBytes')
    } else if (!Number.isInteger(expectedHelperBytes) || expectedHelperBytes < 0) {
      errors.push('expectedHelperBytes must be a non-negative integer when provided')
    }
    for (const helperRepo of ['f4ah6o/node.mbt', 'f4ah6o/emoon']) {
      const helperMap = isPlainObject(expectedArtifacts) ? expectedArtifacts[helperRepo] : undefined
      const helperEntries = isPlainObject(helperMap)
        ? Object.entries(helperMap).filter(([k]) => isHelperArtifactName(k))
        : []
      if (helperEntries.length === 0) {
        errors.push(`adoption manifest must pin a node-mbt helper artifact in expectedArtifacts['${helperRepo}'] for Config B`)
        continue
      }
      if (helperEntries.length > 1) {
        errors.push(
          `adoption manifest has multiple node-mbt helper pins in expectedArtifacts['${helperRepo}'] (${helperEntries.map(([k]) => k).join(', ')})`,
        )
        continue
      }
      const helperSpec = helperEntries[0][1]
      if (isPlainObject(helperSpec)) {
        if (isValidSha64(expectedHelperSha256) && helperSpec.sha256 !== expectedHelperSha256) {
          errors.push(`expectedArtifacts['${helperRepo}']['${helperEntries[0][0]}'] sha256 does not match expectedHelperSha256`)
        }
        if (Number.isInteger(expectedHelperBytes) && helperSpec.bytes !== expectedHelperBytes) {
          errors.push(`expectedArtifacts['${helperRepo}']['${helperEntries[0][0]}'] bytes does not match expectedHelperBytes`)
        }
      }
    }
  }

  if (!Array.isArray(documents)) {
    errors.push('documents must be an array')
  }

  const seenRepos = new Set()
  const docsByRepo = new Map()
  const seenCheckIds = new Map() // checkId -> { repo, status, evidence }
  const revisions = new Map()

  for (const [idx, doc] of (Array.isArray(documents) ? documents : []).entries()) {
    if (!isPlainObject(doc)) {
      errors.push(`documents[${idx}]: must be a plain object`)
      continue
    }
    const repo = doc.repository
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

    const repoExpectedArtifacts = isPlainObject(expectedArtifacts) ? expectedArtifacts[repo] : undefined
    const repoArtifactFiles = isPlainObject(artifactFiles) ? artifactFiles[repo] : undefined
    if (requireArtifactFiles && isPlainObject(repoExpectedArtifacts)) {
      for (const artName of Object.keys(repoExpectedArtifacts)) {
        const normArt = normalizeArtifactPath(artName)
        const hasPath = isPlainObject(repoArtifactFiles) && Object.entries(repoArtifactFiles).some(
          ([k, v]) => normalizeArtifactPath(k) === normArt && typeof v === 'string' && v.trim().length > 0,
        )
        if (!hasPath) {
          errors.push(`${repo}: requireArtifactFiles=true but no on-disk file path provided for '${artName}'`)
        }
      }
    }

    if (isPlainObject(expectedEvidenceSha256) && typeof expectedEvidenceSha256[repo] === 'string' && expectedEvidenceSha256[repo].trim()) {
      const actualDigest = isPlainObject(evidenceDigests) ? evidenceDigests[repo] : undefined
      if (!isValidSha64(actualDigest)) {
        errors.push(`${repo}: expectedEvidenceSha256 requires raw evidence sha256 digest verification`)
      } else if (actualDigest !== expectedEvidenceSha256[repo]) {
        errors.push(`${repo}: evidence digest mismatch (got ${actualDigest}, expected ${expectedEvidenceSha256[repo]})`)
      }
    }

    if (isPlainObject(expectedRunIds) && Object.hasOwn(expectedRunIds, repo)) {
      const expectedRunId = expectedRunIds[repo]
      const actualRunId = doc.metrics?.runId ?? doc.runId ?? null
      if (actualRunId === null || String(actualRunId).trim() === '') {
        errors.push(`${repo}: missing runId in evidence (expected ${String(expectedRunId)})`)
      } else if (String(actualRunId) !== String(expectedRunId)) {
        errors.push(`${repo}: runId mismatch (got ${String(actualRunId)}, expected ${String(expectedRunId)})`)
      }
    }
    if (isPlainObject(expectedRunAttempts) && Object.hasOwn(expectedRunAttempts, repo)) {
      const expectedAttempt = expectedRunAttempts[repo]
      const actualAttempt = doc.metrics?.runAttempt ?? doc.runAttempt ?? null
      if (actualAttempt === null || String(actualAttempt).trim() === '') {
        errors.push(`${repo}: missing runAttempt in evidence (expected ${String(expectedAttempt)})`)
      } else if (String(actualAttempt) !== String(expectedAttempt)) {
        errors.push(`${repo}: runAttempt mismatch (got ${String(actualAttempt)}, expected ${String(expectedAttempt)})`)
      }
    }

    const v = validateIntegrationEvidence(doc, {
      expectedSourceSha: isPlainObject(expectedRevisions) ? expectedRevisions[repo] : undefined,
      expectedProfile: isPlainObject(expectedProfiles) ? expectedProfiles[repo] : undefined,
      expectedArtifacts: repoExpectedArtifacts,
      artifactFiles: repoArtifactFiles,
      requireMeasured: true,
      forbidDirty: true,
      requirePassEvidence: true,
      requireRegularFiles: Boolean(requireArtifactFiles),
    })
    if (!v.ok) {
      errors.push(`${repo}: ${v.errors.join('; ')}`)
      continue
    }
    // Record scope caveats explicitly instead of presenting a scoped PASS as a
    // fully verified one. In particular gpui's IME check covers deterministic
    // adapter/Ubuntu-protocol/X11-direct-text scope while the real physical
    // keyboard / OS Japanese IME path is NOT_RUN unless explicitly verified.
    if (repo === 'gpui-mbt/gpui.mbt') {
      for (const check of doc.checks) {
        if (check.id !== 'gpui.text.ime' || check.status !== 'PASS') continue
        let text = String(check.detail ?? '')
        const repoFiles = isPlainObject(artifactFiles) ? artifactFiles[repo] : undefined
        if (isPlainObject(repoFiles)) {
          const evidencePath = Object.entries(repoFiles).find(
            ([k]) => normalizeArtifactPath(k) === normalizeArtifactPath(check.evidence),
          )?.[1]
          if (typeof evidencePath === 'string' && evidencePath && existsSync(evidencePath)) {
            try {
              text += `\n${readFileSync(evidencePath, 'utf8')}`
            } catch {}
          }
        }
        const realImeVerified =
          /real[ _-]?physical[ _-]?ime\s*=\s*PASS/i.test(text) ||
          /os[ _-]?ime\s*=\s*PASS/i.test(text)
        if (!realImeVerified) {
          caveats.push({
            check: 'gpui.text.ime',
            scope: 'deterministic adapter/Ubuntu protocol/X11 direct-text',
            realPhysicalIme: 'NOT_RUN',
            note: 'gpui.text.ime PASS does not verify a real physical/OS IME; real physical/OS Japanese IME is NOT_RUN and must be reported as unverified.',
          })
        }
      }
    }
    if (doc.os !== os || doc.arch !== arch) {
      errors.push(`${repo}: platform mismatch (${doc.os}/${doc.arch} != ${os}/${arch})`)
      continue
    }

    // Reject diagnostic-only producer evidence in adoption mode
    if (
      doc.metrics?.adoptionAllowed === false ||
      (typeof doc.metrics?.classification === 'string' && doc.metrics.classification.toLowerCase() === 'diagnostic-only')
    ) {
      errors.push(`${repo}: diagnostic-only evidence cannot be used for adoption`)
    }
    if (expectedBuildPlanSha256 && (repo === 'f4ah6o/nodecute' || repo === 'f4ah6o/emoon')) {
      const actualPlanSha = doc.metrics?.buildPlanSha256
      if (!isValidSha64(actualPlanSha)) {
        errors.push(`${repo}: missing or invalid metrics.buildPlanSha256 (expected ${expectedBuildPlanSha256})`)
      } else if (actualPlanSha !== expectedBuildPlanSha256) {
        errors.push(`${repo}: buildPlanSha256 mismatch (got ${String(actualPlanSha)}, expected ${expectedBuildPlanSha256})`)
      }
    }
    if (repo === 'f4ah6o/nodecute' && typeof doc.metrics?.fail === 'number' && doc.metrics.fail > 0) {
      errors.push(`f4ah6o/nodecute: metrics.fail=${doc.metrics.fail} > 0 cannot be used for adoption`)
    }

    // Non-empty artifact requirement for binary/SDK producers
    if ((repo === 'f4ah6o/nodecute' || repo === 'f4ah6o/emoon' || repo === 'f4ah6o/node.mbt') && doc.artifacts.length === 0) {
      errors.push(`${repo}: artifacts must not be empty for adoption`)
    }

    // Dependency pin cross-checking against expectedRevisions & config boundaries
    for (const [depKey, depVal] of Object.entries(doc.dependencies)) {
      const targetRepo = DEPENDENCY_KEY_TO_REPO[depKey]
      if (!targetRepo) continue
      if (config === 'A' && targetRepo === 'f4ah6o/node.mbt') {
        errors.push(`${repo}: Config A must not declare node.mbt dependency ('${depKey}')`)
        continue
      }
      if (requiredRepoSet.has(targetRepo) && isPlainObject(expectedRevisions)) {
        const expectedDepSha = expectedRevisions[targetRepo]
        if (expectedDepSha && depVal !== expectedDepSha) {
          errors.push(`${repo}: stale dependency pin '${depKey}'=${String(depVal)} (expected ${expectedDepSha} for ${targetRepo})`)
        }
      }
    }
    if (repo === 'f4ah6o/emoon') {
      const hasGpuiDep = ['gpui', 'gpui.mbt', 'gpui-mbt/gpui.mbt'].some(k => Object.hasOwn(doc.dependencies, k))
      if (!hasGpuiDep) {
        errors.push("f4ah6o/emoon: missing required dependency pin 'gpui'")
      }
      if (reqs.usesNodecute && !Object.hasOwn(doc.dependencies, 'nodecute')) {
        errors.push("f4ah6o/emoon: missing required dependency pin 'nodecute'")
      }
      if (config === 'B') {
        const hasNodeMbtDep = ['nodeMbt', 'node_mbt', 'node.mbt', 'f4ah6o/node.mbt'].some(k => Object.hasOwn(doc.dependencies, k))
        if (!hasNodeMbtDep) {
          errors.push("f4ah6o/emoon: missing required dependency pin 'nodeMbt' for Config B")
        }
      }
    }

    docsByRepo.set(repo, doc)
    const adoptedSha = isValidSha40(doc.prHeadSha) && doc.prHeadSha !== doc.sourceSha
      ? doc.prHeadSha
      : doc.sourceSha
    revisions.set(repo, {
      sourceSha: doc.sourceSha,
      prHeadSha: doc.prHeadSha ?? null,
      adoptedSha,
      sourceIsTemporaryMergeCommit: adoptedSha !== doc.sourceSha,
    })

    for (const check of doc.checks) {
      if (seenCheckIds.has(check.id)) {
        const prev = seenCheckIds.get(check.id)
        errors.push(`duplicate check id '${check.id}' across documents (already seen from ${prev.repository} with status=${prev.status})`)
        continue
      }
      seenCheckIds.set(check.id, { ...check, repository: repo })
    }
  }

  // Mandatory dist/dsh deliverable verification for both Config A and Config B
  const emoonDocForDsh = docsByRepo.get('f4ah6o/emoon')
  if (emoonDocForDsh) {
    const dshMatches = emoonDocForDsh.artifacts.filter(a => normalizeArtifactPath(a.name) === 'dist/dsh')
    if (dshMatches.length === 0) {
      errors.push("f4ah6o/emoon: missing required deliverable artifact 'dist/dsh'")
    } else if (dshMatches.length > 1) {
      errors.push(`f4ah6o/emoon: duplicate deliverable artifact 'dist/dsh' (${dshMatches.map(a => a.name).join(', ')})`)
    } else {
      const dshArt = dshMatches[0]
      if (pinnedDshSha && dshArt.sha256 !== pinnedDshSha) {
        errors.push(`f4ah6o/emoon: artifact 'dist/dsh' sha256 mismatch (got ${dshArt.sha256}, expected ${pinnedDshSha})`)
      }
      if (pinnedDshBytes !== null && dshArt.bytes !== pinnedDshBytes) {
        errors.push(`f4ah6o/emoon: artifact 'dist/dsh' bytes mismatch (got ${dshArt.bytes}, expected ${pinnedDshBytes})`)
      }
      if (requireArtifactFiles) {
        const repoFiles = isPlainObject(artifactFiles) ? artifactFiles['f4ah6o/emoon'] : undefined
        const dshFileEntries = isPlainObject(repoFiles)
          ? Object.entries(repoFiles).filter(([k]) => normalizeArtifactPath(k) === 'dist/dsh')
          : []
        if (dshFileEntries.length === 0 || typeof dshFileEntries[0][1] !== 'string' || !dshFileEntries[0][1].trim()) {
          errors.push("f4ah6o/emoon: requireArtifactFiles=true but no on-disk file path provided for 'dist/dsh'")
        } else if (dshFileEntries.length > 1) {
          errors.push(`f4ah6o/emoon: conflicting on-disk file paths provided for 'dist/dsh' (${dshFileEntries.map(([k]) => k).join(', ')})`)
        } else {
          const dshPath = dshFileEntries[0][1]
          try {
            const actual = describeArtifactFile(dshPath, 'dist/dsh', { rejectSymlink: true })
            if (actual.sha256 !== dshArt.sha256 || actual.bytes !== dshArt.bytes) {
              errors.push(
                `f4ah6o/emoon: artifact 'dist/dsh' on disk does not match evidence (disk=${actual.sha256}/${actual.bytes}B, evidence=${dshArt.sha256}/${dshArt.bytes}B)`,
              )
            } else if (pinnedDshSha && actual.sha256 !== pinnedDshSha) {
              errors.push(`f4ah6o/emoon: artifact 'dist/dsh' on disk does not match expected sha256 (${actual.sha256} != ${pinnedDshSha})`)
            } else if (pinnedDshBytes !== null && actual.bytes !== pinnedDshBytes) {
              errors.push(`f4ah6o/emoon: artifact 'dist/dsh' on disk does not match expected bytes (${actual.bytes} != ${pinnedDshBytes})`)
            }
          } catch (err) {
            errors.push(`f4ah6o/emoon: artifact 'dist/dsh' file verification failed: ${err.message}`)
          }
        }
      }
    }
  }

  // Exact helper artifact resolution & cross-repo byte-length identity
  if (config === 'A') {
    const emoonDoc = docsByRepo.get('f4ah6o/emoon')
    if (emoonDoc) {
      const strayHelpers = emoonDoc.artifacts.filter(a => isHelperArtifactName(a.name))
      if (strayHelpers.length > 0) {
        errors.push(`f4ah6o/emoon: Config A must not include node-mbt helper artifacts (${strayHelpers.map(a => a.name).join(', ')})`)
      }
    }
  } else if (config === 'B') {
    const helperByRepo = new Map()
    for (const repo of ['f4ah6o/node.mbt', 'f4ah6o/emoon']) {
      const doc = docsByRepo.get(repo)
      if (!doc) continue
      const helpers = doc.artifacts.filter(a => isHelperArtifactName(a.name))
      if (helpers.length === 0) {
        errors.push(`${repo}: node-mbt helper artifact missing`)
      } else if (helpers.length > 1) {
        errors.push(`${repo}: multiple conflicting node-mbt helper artifacts (${helpers.map(a => a.name).join(', ')})`)
      } else {
        const helper = helpers[0]
        if (expectedHelperSha256 && helper.sha256 !== expectedHelperSha256) {
          errors.push(`${repo}: node-mbt helper artifact SHA-256 mismatch (got ${helper.sha256}, expected ${expectedHelperSha256})`)
        }
        if (expectedHelperBytes !== null && helper.bytes !== expectedHelperBytes) {
          errors.push(`${repo}: node-mbt helper artifact bytes mismatch (got ${helper.bytes}, expected ${expectedHelperBytes})`)
        }
        if (requireArtifactFiles) {
          const repoFiles = isPlainObject(artifactFiles) ? artifactFiles[repo] : undefined
          const helperFilePath = isPlainObject(repoFiles)
            ? (repoFiles[helper.name] ?? repoFiles[normalizeArtifactPath(helper.name)] ?? repoFiles['node-mbt'])
            : undefined
          if (!helperFilePath) {
            errors.push(`${repo}: requireArtifactFiles=true but no on-disk file path provided for helper '${helper.name}'`)
          } else {
            try {
              const actual = describeArtifactFile(helperFilePath, helper.name, { rejectSymlink: true })
              if (actual.sha256 !== helper.sha256 || actual.bytes !== helper.bytes) {
                errors.push(
                  `${repo}: helper '${helper.name}' on disk does not match evidence (disk=${actual.sha256}/${actual.bytes}B, evidence=${helper.sha256}/${helper.bytes}B)`,
                )
              }
            } catch (err) {
              errors.push(`${repo}: helper '${helper.name}' file verification failed: ${err.message}`)
            }
          }
        }
        helperByRepo.set(repo, helper)
      }
    }
    if (helperByRepo.has('f4ah6o/node.mbt') && helperByRepo.has('f4ah6o/emoon')) {
      const nodeHelper = helperByRepo.get('f4ah6o/node.mbt')
      const emoonHelper = helperByRepo.get('f4ah6o/emoon')
      if (nodeHelper.sha256 !== emoonHelper.sha256) {
        errors.push(`helper digest mismatch between f4ah6o/node.mbt (${nodeHelper.sha256}) and f4ah6o/emoon (${emoonHelper.sha256})`)
      }
      if (nodeHelper.bytes !== emoonHelper.bytes) {
        errors.push(`helper byte length mismatch between f4ah6o/node.mbt (${nodeHelper.bytes}B) and f4ah6o/emoon (${emoonHelper.bytes}B)`)
      }
    }
  }

  // Cross-repo SDK artifact presence, byte-length & digest consistency (nodecute vs emoon)
  if (reqs.usesNodecute && docsByRepo.has('f4ah6o/nodecute') && docsByRepo.has('f4ah6o/emoon')) {
    const nodecuteArts = new Map(docsByRepo.get('f4ah6o/nodecute').artifacts.map(a => [normalizeArtifactPath(a.name), a]))
    const emoonArts = new Map(docsByRepo.get('f4ah6o/emoon').artifacts.map(a => [normalizeArtifactPath(a.name), a]))
    // Only SDK files actually consumed by emoon must be mirrored in its
    // evidence. Producer-only reports (verification logs, embedded evidence,
    // telemetry, ...) stay pinned under f4ah6o/nodecute and are not required in
    // the emoon document even though they travel in the same artifact.
    const isConsumedSdkArtifact = normName =>
      normName.endsWith('.a') ||
      normName === 'sdk-manifest.json' ||
      normName === 'build-plan.json' ||
      normName.startsWith('lib/') ||
      normName.startsWith('include/')
    for (const [normName, sdkArt] of nodecuteArts.entries()) {
      const emoonArt = emoonArts.get(normName)
      if (!emoonArt) {
        if (isConsumedSdkArtifact(normName)) {
          errors.push(`f4ah6o/emoon: missing required SDK artifact '${normName}' published by f4ah6o/nodecute`)
        }
        continue
      }
      if (sdkArt.sha256 !== emoonArt.sha256 || sdkArt.bytes !== emoonArt.bytes) {
        errors.push(
          `SDK artifact '${normName}' mismatch between f4ah6o/nodecute (${sdkArt.sha256}/${sdkArt.bytes}B) and f4ah6o/emoon (${emoonArt.sha256}/${emoonArt.bytes}B)`,
        )
      }
    }
  }

  for (const repo of requiredRepos) {
    if (!seenRepos.has(repo)) {
      errors.push(`missing evidence document from required repository '${repo}'`)
    }
  }

  let nodeVerifyCompatibility = null
  if (config === 'B' && docsByRepo.has('f4ah6o/node.mbt')) {
    nodeVerifyCompatibility = inspectNodeVerifyCompatibility(docsByRepo.get('f4ah6o/node.mbt'))
    if (nodeVerifyCompatibility.mode === 'known-diff-tolerated') {
      caveats.push({
        check: 'node.verify',
        mode: nodeVerifyCompatibility.mode,
        rawRc: nodeVerifyCompatibility.rawRc,
        knownDiffCount: nodeVerifyCompatibility.knownDiffCount,
        note: 'node.verify passed under known-diff allowance; full upstream parity requires raw rc=0 with 0 known diffs.',
      })
    }
    if (requireCleanNodeVerifyRc0 && nodeVerifyCompatibility.mode !== 'clean-rc0') {
      errors.push(
        `f4ah6o/node.mbt: requireCleanNodeVerifyRc0=true requires node.verify raw rc=0 with 0 known diffs (got mode=${nodeVerifyCompatibility.mode}, rawRc=${String(nodeVerifyCompatibility.rawRc)}, knownDiffCount=${String(nodeVerifyCompatibility.knownDiffCount)})`,
      )
    }
  }

  const missingChecks = []
  const failedChecks = []
  const checkEvidence = {}
  for (const id of requiredCheckIds) {
    const c = seenCheckIds.get(id)
    const expectedOwner = CHECK_OWNER_BY_ID[id]
    if (!c) {
      missingChecks.push(id)
    } else if (expectedOwner && c.repository !== expectedOwner) {
      errors.push(`check '${id}' owned by '${expectedOwner}' was issued by '${c.repository}'`)
    } else if (c.status !== 'PASS') {
      failedChecks.push(`${id}=${c.status}`)
    } else if (!hasNonEmptyEvidence(c.evidence)) {
      errors.push(`required check '${id}' passed without a non-empty evidence reference`)
    } else if (requireCheckEvidenceFiles) {
      const resolved = resolveCheckEvidenceOnDisk({
        repo: c.repository,
        check: c,
        roots: isPlainObject(evidenceRoots) ? evidenceRoots[c.repository] : undefined,
      })
      if (!resolved.ok) {
        errors.push(...resolved.errors)
      } else {
        checkEvidence[id] = resolved.files
      }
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
    caveats,
    ...(nodeVerifyCompatibility ? { nodeVerifyCompatibility } : {}),
    ...(Object.keys(checkEvidence).length > 0 ? { checkEvidence } : {}),
    revisions: Object.fromEntries(revisions.entries()),
  }
}

/**
 * Shared disk-backed adoption evaluation used by both `integration_evidence.mjs evaluate`
 * and `replay_adoption.mjs`. Reads raw evidence bytes to verify `expectedEvidenceSha256`,
 * reads the actual on-disk `build-plan.json` (ignoring any manifest.buildPlan override),
 * and verifies required check proof files under each issuer's evidence root(s).
 */
export function evaluateAdoptionFromDisk({
  manifest,
  evidenceFiles = [],
  evidenceRoots = {},
  artifactFiles = {},
  requireArtifactFiles = false,
  requireCheckEvidenceFiles = false,
  buildPlanPath = '',
} = {}) {
  const preErrors = []
  if (!isPlainObject(manifest)) {
    return {
      ok: false,
      classification: 'adoption-rejected',
      config: null,
      os: null,
      arch: null,
      missingChecks: [],
      failedChecks: [],
      errors: ['manifest must be a plain JSON object'],
      caveats: [],
      revisions: {},
    }
  }

  const mergedEvidenceRoots = {}
  const addEvidenceRoot = (repo, dirPath) => {
    if (!repo || typeof dirPath !== 'string' || !dirPath.trim()) return
    const abs = resolve(dirPath)
    mergedEvidenceRoots[repo] ??= []
    if (!mergedEvidenceRoots[repo].includes(abs)) mergedEvidenceRoots[repo].push(abs)
  }
  if (isPlainObject(evidenceRoots)) {
    for (const [repo, dirs] of Object.entries(evidenceRoots)) {
      for (const dirPath of normalizeRootDirs(dirs)) addEvidenceRoot(repo, dirPath)
    }
  }

  const documents = []
  const evidenceDigests = {}
  const rejectSymlinks = Boolean(requireArtifactFiles || requireCheckEvidenceFiles)
  for (const rawPath of evidenceFiles) {
    const abs = resolve(rawPath)
    try {
      if (rejectSymlinks) {
        const lst = lstatSync(abs)
        if (lst.isSymbolicLink()) {
          preErrors.push(`refusing symlink evidence file: ${abs}`)
          continue
        }
        if (!lst.isFile()) {
          preErrors.push(`evidence path is not a regular file: ${abs}`)
          continue
        }
      }
      const bytes = readFileSync(abs)
      const digest = sha256Buffer(bytes)
      const doc = JSON.parse(bytes.toString('utf8'))
      documents.push(doc)
      if (isPlainObject(doc) && typeof doc.repository === 'string' && doc.repository) {
        if (!Object.hasOwn(evidenceDigests, doc.repository)) {
          evidenceDigests[doc.repository] = digest
        }
        addEvidenceRoot(doc.repository, dirname(abs))
      }
    } catch (err) {
      preErrors.push(`failed to read evidence file '${rawPath}': ${err.message}`)
    }
  }

  let effectiveBuildPlan = manifest.buildPlan ?? null
  const resolvedPlanPath = buildPlanPath
    || artifactFiles?.['f4ah6o/emoon']?.['build-plan.json']
    || artifactFiles?.['f4ah6o/nodecute']?.['build-plan.json']
    || ''
  if (resolvedPlanPath) {
    const absPlan = resolve(resolvedPlanPath)
    try {
      if (rejectSymlinks) {
        const lst = lstatSync(absPlan)
        if (lst.isSymbolicLink()) {
          preErrors.push(`refusing symlink build-plan.json: ${absPlan}`)
        } else if (!lst.isFile()) {
          preErrors.push(`build-plan.json is not a regular file: ${absPlan}`)
        }
      }
      const planBytes = readFileSync(absPlan)
      const planSha256 = sha256Buffer(planBytes)
      if (manifest.expectedBuildPlanSha256 && planSha256 !== manifest.expectedBuildPlanSha256) {
        preErrors.push(
          `build-plan.json digest mismatch on disk (got ${planSha256}, expected ${manifest.expectedBuildPlanSha256})`,
        )
      }
      const parsedPlan = JSON.parse(planBytes.toString('utf8'))
      if (!isPlainObject(parsedPlan)) {
        preErrors.push(`build-plan.json must be a plain JSON object: ${absPlan}`)
      } else {
        effectiveBuildPlan = { ...parsedPlan, planSha256 }
      }
    } catch (err) {
      preErrors.push(`failed to read build-plan.json '${resolvedPlanPath}': ${err.message}`)
    }
  }

  const evalRes = evaluateAdoptionEvidence({
    ...manifest,
    buildPlan: effectiveBuildPlan,
    evidenceDigests,
    evidenceRoots: mergedEvidenceRoots,
    artifactFiles,
    requireArtifactFiles: Boolean(requireArtifactFiles),
    requireCheckEvidenceFiles: Boolean(requireCheckEvidenceFiles),
    documents,
  })
  const errors = [...preErrors, ...evalRes.errors]
  const ok = preErrors.length === 0 && evalRes.ok
  return {
    ...evalRes,
    ok,
    classification: ok ? 'adoption-approved' : 'adoption-rejected',
    errors,
  }
}

/**
 * Strictly evaluate a D05 summary JSON payload (from `d05-desktop.mjs`) against
 * the enclosing CI step outcome and host/child exit proofs for both initial and
 * restart runs.
 */
export function evaluateD05Summary({
  exists = true,
  jsonText = '',
  d05Outcome = 'skipped',
  logExists = false,
  hostRuntime = 'libnode',
  jsonFileName = 'd05-emoon-packed.json',
  logFileName = 'dsh-d05-packed.log',
} = {}) {
  const requireHostChildExit = hostRuntime !== 'Electron'
  const errors = []
  let summary = null
  let parseError = null
  let outcomeContradiction = false

  if (!exists) {
    if (d05Outcome === 'success') {
      errors.push(`D05 step reported success but summary JSON '${jsonFileName}' is missing`)
    } else if (d05Outcome === 'failure') {
      errors.push(`D05 step failed and summary JSON '${jsonFileName}' is missing`)
    } else if (d05Outcome !== 'skipped') {
      errors.push(`D05 step outcome '${String(d05Outcome)}' has no summary JSON '${jsonFileName}'`)
    }
    const status = (d05Outcome === 'skipped') ? 'NOT_RUN' : 'FAIL'
    return {
      ok: status === 'PASS',
      d05Status: status,
      childExitStatus: status,
      evidenceRef: logExists ? logFileName : null,
      parseError: null,
      outcomeContradiction: false,
      failedStage: null,
      initialOk: null,
      restartOk: null,
      errors,
    }
  }

  try {
    const parsed = JSON.parse(jsonText)
    if (!isPlainObject(parsed)) {
      parseError = 'invalid D05 summary JSON: root must be a plain object'
    } else {
      summary = parsed
    }
  } catch (err) {
    parseError = `corrupt D05 JSON: ${err.message}`
  }

  if (parseError) {
    errors.push(parseError)
    return {
      ok: false,
      d05Status: 'FAIL',
      childExitStatus: 'FAIL',
      evidenceRef: jsonFileName,
      parseError,
      outcomeContradiction: false,
      failedStage: null,
      initialOk: null,
      restartOk: null,
      errors,
    }
  }

  if (typeof summary.ok !== 'boolean') {
    parseError = 'invalid D05 summary schema: ok must be a boolean'
    errors.push(parseError)
  }
  if (typeof summary.childExitOk !== 'boolean') {
    const msg = 'invalid D05 summary schema: childExitOk must be a boolean'
    parseError = parseError ? `${parseError}; ${msg}` : msg
    errors.push(msg)
  }
  if (!isPlainObject(summary.childExit)) {
    const msg = 'invalid D05 summary schema: childExit must be a plain object with initial and restart'
    parseError = parseError ? `${parseError}; ${msg}` : msg
    errors.push(msg)
  }

  if (typeof summary.ok === 'boolean') {
    if ((d05Outcome === 'success' && !summary.ok) || (d05Outcome === 'failure' && summary.ok)) {
      outcomeContradiction = true
      errors.push(`D05 outcome contradiction: step=${d05Outcome} but summary.ok=${String(summary.ok)}`)
    }
  }

  let initialOk = false
  let restartOk = false
  if (isPlainObject(summary.childExit)) {
    const initRec = summary.childExit.initial
    const restartRec = summary.childExit.restart
    const evalPhase = (phase, rec, priorHostPids) => {
      if (!isPlainObject(rec)) {
        errors.push(`childExit.${phase} proof is missing or not a plain object`)
        return false
      }
      if (typeof rec.ok !== 'boolean') {
        errors.push(`childExit.${phase}.ok must be a boolean`)
        return false
      }
      const quitRes = evaluateQuitOutcome({
        parentExitCode: rec.parentExitCode,
        parentSignal: rec.parentSignal,
        liveDescendants: rec.liveDescendants,
        requireHostChildExit,
        expectedParentPid: rec.parentPid,
        expectedHostPid: rec.expectedHostPid,
        hostChildExit: Array.isArray(rec.hostChildExit) ? null : rec.hostChildExit,
        hostChildExits: Array.isArray(rec.hostChildExit) ? rec.hostChildExit : null,
        previouslyQuitHostPids: priorHostPids,
      })
      if (!quitRes.ok) {
        for (const f of quitRes.failures) {
          errors.push(`childExit.${phase}: ${f}`)
        }
      }
      if (!rec.ok) {
        errors.push(`childExit.${phase}.ok is false`)
      }
      return rec.ok && quitRes.ok
    }

    initialOk = evalPhase('initial', initRec, new Set())
    const priorHosts = new Set()
    if (isPlainObject(initRec) && Number.isInteger(initRec.expectedHostPid) && initRec.expectedHostPid > 0) {
      priorHosts.add(initRec.expectedHostPid)
    }
    restartOk = evalPhase('restart', restartRec, priorHosts)

    if (
      isPlainObject(initRec) &&
      isPlainObject(restartRec) &&
      Number.isInteger(initRec.parentPid) &&
      Number.isInteger(restartRec.parentPid) &&
      initRec.parentPid === restartRec.parentPid
    ) {
      restartOk = false
      errors.push(`childExit.restart reused initial parentPid ${restartRec.parentPid}`)
    }
  }

  const childExitVerified = summary.childExitOk === true && initialOk && restartOk
  if (summary.childExitOk === true && (!initialOk || !restartOk)) {
    errors.push('childExitOk=true contradicts missing or invalid initial/restart exit proof')
  }
  if (summary.ok === true && !childExitVerified) {
    errors.push('summary.ok=true contradicts unverified childExit proofs')
  }

  const childExitStatus = (!parseError && !outcomeContradiction && childExitVerified) ? 'PASS' : 'FAIL'
  const d05Status = (!parseError && !outcomeContradiction && summary.ok === true && childExitVerified) ? 'PASS' : 'FAIL'

  return {
    ok: d05Status === 'PASS' && childExitStatus === 'PASS',
    d05Status,
    childExitStatus,
    evidenceRef: jsonFileName,
    parseError,
    outcomeContradiction,
    failedStage: summary.failedStage ?? null,
    initialOk,
    restartOk,
    errors,
  }
}

export function writeIntegrationEvidence(outPath, doc) {
  const v = validateIntegrationEvidence(doc)
  if (!v.ok) throw Error(`Refusing to write invalid evidence: ${v.errors.join('; ')}`)
  writeFileSync(resolve(outPath), JSON.stringify(doc, null, 2) + '\n')
}

function runCli(argv) {
  const [cmd, ...rest] = argv
  if (cmd === 'validate') {
    const file = rest[0]
    if (!file) {
      console.error('Usage: integration_evidence.mjs validate <evidence.json>')
      process.exit(2)
    }
    const doc = JSON.parse(readFileSync(resolve(file), 'utf8'))
    const res = validateIntegrationEvidence(doc, { requirePassEvidence: true })
    console.log(JSON.stringify(res, null, 2))
    process.exit(res.ok ? 0 : 1)
  }
  if (cmd === 'evaluate-d05') {
    let summaryPath = ''
    let d05Outcome = 'skipped'
    let logPath = ''
    let hostRuntime = 'libnode'
    for (let i = 0; i < rest.length; i++) {
      const a = rest[i]
      if (a === '--summary') summaryPath = rest[++i] ?? ''
      else if (a === '--outcome') d05Outcome = rest[++i] ?? ''
      else if (a === '--log') logPath = rest[++i] ?? ''
      else if (a === '--host-runtime') hostRuntime = rest[++i] ?? ''
      else {
        console.error(`Unknown argument: ${a}`)
        process.exit(2)
      }
    }
    let exists = false
    let jsonText = ''
    if (summaryPath) {
      try {
        statSync(resolve(summaryPath))
        exists = true
        jsonText = readFileSync(resolve(summaryPath), 'utf8')
      } catch {
        exists = false
      }
    }
    let logExists = false
    if (logPath) {
      try {
        statSync(resolve(logPath))
        logExists = true
      } catch {
        logExists = false
      }
    }
    const res = evaluateD05Summary({
      exists,
      jsonText,
      d05Outcome,
      logExists,
      hostRuntime,
      jsonFileName: summaryPath ? basename(summaryPath) : 'd05-emoon-packed.json',
      logFileName: logPath ? basename(logPath) : 'dsh-d05-packed.log',
    })
    console.log(JSON.stringify(res, null, 2))
    process.exit(res.ok ? 0 : 1)
  }
  if (cmd === 'evaluate') {
    let manifestPath = ''
    let outPath = ''
    let buildPlanPath = ''
    let requireFiles = false
    const evidencePaths = []
    const cliArtifactFiles = {}
    const cliEvidenceRoots = {}
    const seenArtifactBindings = new Set()
    for (let i = 0; i < rest.length; i++) {
      const a = rest[i]
      if (a === '--manifest') {
        if (manifestPath) {
          console.error('Duplicate --manifest argument')
          process.exit(2)
        }
        manifestPath = rest[++i] ?? ''
      } else if (a === '--evidence') {
        const p = rest[++i] ?? ''
        if (!p) {
          console.error('Missing path for --evidence')
          process.exit(2)
        }
        evidencePaths.push(p)
      } else if (a === '--evidence-root') {
        const spec = rest[++i] ?? ''
        const eqIdx = spec.indexOf('=')
        if (eqIdx <= 0) {
          console.error(`Invalid --evidence-root format (expected <owner/repo>=<dir>): ${spec}`)
          process.exit(2)
        }
        const repo = spec.slice(0, eqIdx).trim()
        const dirPath = spec.slice(eqIdx + 1).trim()
        if (!/^[^/\s]+\/[^/\s]+$/.test(repo) || !dirPath) {
          console.error(`Invalid --evidence-root binding: ${spec}`)
          process.exit(2)
        }
        cliEvidenceRoots[repo] ??= []
        cliEvidenceRoots[repo].push(resolve(dirPath))
      } else if (a === '--build-plan') {
        buildPlanPath = rest[++i] ?? ''
      } else if (a === '--artifact-file') {
        const spec = rest[++i] ?? ''
        const eqIdx = spec.indexOf('=')
        const colonIdx = spec.indexOf(':')
        if (eqIdx <= 0 || colonIdx <= 0 || colonIdx >= eqIdx) {
          console.error(`Invalid --artifact-file format (expected <owner/repo>:<artifactName>=<path>): ${spec}`)
          process.exit(2)
        }
        const repo = spec.slice(0, colonIdx).trim()
        const artName = spec.slice(colonIdx + 1, eqIdx).trim()
        const filePath = spec.slice(eqIdx + 1).trim()
        if (!/^[^/\s]+\/[^/\s]+$/.test(repo) || !artName || !filePath) {
          console.error(`Invalid --artifact-file binding: ${spec}`)
          process.exit(2)
        }
        const normKey = `${repo}:${normalizeArtifactPath(artName)}`
        if (seenArtifactBindings.has(normKey)) {
          console.error(`Duplicate --artifact-file binding for ${normKey}`)
          process.exit(2)
        }
        seenArtifactBindings.add(normKey)
        cliArtifactFiles[repo] ??= {}
        cliArtifactFiles[repo][artName] = resolve(filePath)
      } else if (a === '--out') {
        outPath = rest[++i] ?? ''
      } else if (a === '--require-files') {
        requireFiles = true
      } else {
        console.error(`Unknown argument: ${a}`)
        process.exit(2)
      }
    }
    if (!manifestPath) {
      console.error('Usage: integration_evidence.mjs evaluate --manifest <manifest.json> --evidence <file.json>... [--evidence-root <owner/repo>=<dir>]... [--artifact-file <owner/repo>:<name>=<path>]... [--build-plan <build-plan.json>] [--require-files] [--out <out.json>]')
      process.exit(2)
    }
    const manifest = JSON.parse(readFileSync(resolve(manifestPath), 'utf8'))
    const mergedArtifactFiles = isPlainObject(manifest.artifactFiles)
      ? structuredClone(manifest.artifactFiles)
      : {}
    const bindErrors = []
    for (const [repo, entries] of Object.entries(cliArtifactFiles)) {
      if (mergedArtifactFiles[repo] !== undefined && !isPlainObject(mergedArtifactFiles[repo])) {
        bindErrors.push(`manifest.artifactFiles['${repo}'] must be a plain object`)
        continue
      }
      mergedArtifactFiles[repo] ??= {}
      for (const [artName, filePath] of Object.entries(entries)) {
        const normArt = normalizeArtifactPath(artName)
        const existingKey = Object.keys(mergedArtifactFiles[repo]).find(k => normalizeArtifactPath(k) === normArt)
        if (existingKey !== undefined && resolve(String(mergedArtifactFiles[repo][existingKey])) !== filePath) {
          bindErrors.push(`conflicting artifact-file binding for ${repo}:${artName} (manifest=${String(mergedArtifactFiles[repo][existingKey])}, cli=${filePath})`)
          continue
        }
        mergedArtifactFiles[repo][artName] = filePath
      }
    }
    const effectiveRequireFiles = requireFiles || Boolean(manifest.requireArtifactFiles)
    const evalRes = evaluateAdoptionFromDisk({
      manifest,
      evidenceFiles: evidencePaths,
      evidenceRoots: cliEvidenceRoots,
      artifactFiles: mergedArtifactFiles,
      requireArtifactFiles: effectiveRequireFiles,
      requireCheckEvidenceFiles: effectiveRequireFiles || Boolean(manifest.requireCheckEvidenceFiles),
      buildPlanPath,
    })
    const errors = [...bindErrors, ...evalRes.errors]
    const ok = bindErrors.length === 0 && evalRes.ok
    const res = {
      ...evalRes,
      ok,
      classification: ok ? 'adoption-approved' : 'adoption-rejected',
      errors,
    }
    const payload = JSON.stringify(res, null, 2) + '\n'
    if (outPath) writeFileSync(resolve(outPath), payload)
    console.log(payload.trim())
    process.exit(ok ? 0 : 1)
  }
  console.error('Usage: integration_evidence.mjs <validate|evaluate|evaluate-d05> ...')
  process.exit(2)
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  runCli(process.argv.slice(2))
}
