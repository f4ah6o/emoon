#!/usr/bin/env node
/**
 * Stage a producer-owned nodecute SDK artifact without rebuilding it.
 *
 * The adoption decision uses the exact bytes produced by f4ah6o/nodecute:
 * lib/libnode.a, every archive listed in the SDK manifest link order, headers,
 * sdk-manifest.json, build-plan.json, the export list, and the embedded
 * integration evidence. This script locates the SDK root inside the downloaded
 * artifact, authenticates the plan/export/archive layout, verifies that the
 * embedded evidence matches the pinned nodecute revision/profile/plan, and
 * copies the tree into the emoon LIBNODE_STAGE_DIR for linking.
 *
 * It never invokes a compiler or nodecute's build; a rebuilt SDK can therefore
 * never be substituted for the producer bytes.
 */

import { createHash } from 'node:crypto'
import { cpSync, existsSync, lstatSync, mkdirSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { dirname, join, relative, resolve, sep } from 'node:path'
import { pathToFileURL } from 'node:url'
import { selectProducerEvidence } from './select_producer_evidence.mjs'

function normalizeRel(p) {
  return String(p ?? '').replace(/\\/g, '/').replace(/^(\.\/)+/, '').replace(/\/+/g, '/')
}

function sha256File(path) {
  const data = readFileSync(path)
  return { sha256: createHash('sha256').update(data).digest('hex'), bytes: data.length }
}

function isPlainObject(v) {
  return v !== null && typeof v === 'object' && !Array.isArray(v)
}

function walkRegularFiles(dir) {
  const out = []
  const walk = d => {
    let entries
    try {
      entries = readdirSync(d, { withFileTypes: true })
    } catch {
      return
    }
    for (const entry of entries) {
      const p = join(d, entry.name)
      if (entry.isSymbolicLink()) continue
      if (entry.isDirectory()) walk(p)
      else if (entry.isFile()) out.push(p)
    }
  }
  walk(dir)
  return out
}

function containsSymlink(dir) {
  let entries
  try {
    entries = readdirSync(dir, { withFileTypes: true })
  } catch {
    return false
  }
  for (const entry of entries) {
    const p = join(dir, entry.name)
    if (entry.isSymbolicLink()) return true
    if (entry.isDirectory() && containsSymlink(p)) return true
  }
  return false
}

function findSdkRoots(artifactDir) {
  const roots = []
  const walk = d => {
    if (
      existsSync(join(d, 'lib/libnode.a')) &&
      existsSync(join(d, 'sdk-manifest.json')) &&
      existsSync(join(d, 'build-plan.json'))
    ) {
      roots.push(d)
    }
    let entries
    try {
      entries = readdirSync(d, { withFileTypes: true })
    } catch {
      return
    }
    for (const entry of entries) {
      if (entry.isSymbolicLink()) continue
      if (entry.isDirectory()) walk(join(d, entry.name))
    }
  }
  walk(artifactDir)
  return roots
}

export function stageProducerSdk({
  artifactDir,
  stageDir,
  expectedProfile = null,
  expectedRevision = null,
  expectedEvidenceSha256 = null,
  outPath = null,
} = {}) {
  const errors = []
  if (!artifactDir) return { ok: false, errors: ['--artifact-dir is required'], files: [] }
  if (!stageDir) return { ok: false, errors: ['--stage-dir is required'], files: [] }
  const absArtifact = resolve(artifactDir)
  const absStage = resolve(stageDir)
  if (!existsSync(absArtifact)) {
    return { ok: false, errors: [`artifact directory does not exist: ${absArtifact}`], files: [] }
  }

  const roots = findSdkRoots(absArtifact)
  if (roots.length !== 1) {
    errors.push(
      `expected exactly one nodecute SDK root (lib/libnode.a + sdk-manifest.json + build-plan.json) under ${absArtifact}, found ${roots.length}${roots.length ? `: ${roots.join(', ')}` : ''}`,
    )
    return { ok: false, errors, files: [] }
  }
  const root = roots[0]
  if (containsSymlink(root)) {
    errors.push(`SDK root contains a symlink: ${root}`)
  }

  for (const required of ['lib/libnode.a', 'sdk-manifest.json', 'build-plan.json', 'include/node.h']) {
    if (!existsSync(join(root, required))) errors.push(`SDK root is missing required file: ${required}`)
  }
  const includeVersionCandidates = ['include/node_version.h', 'include/node/node_version.h']
  const includeVersion = includeVersionCandidates.find(rel => existsSync(join(root, rel))) ?? null
  if (!includeVersion) {
    errors.push('SDK root is missing node_version.h (include/node_version.h or include/node/node_version.h)')
  }

  let sdkManifest = null
  let buildPlan = null
  try {
    sdkManifest = JSON.parse(readFileSync(join(root, 'sdk-manifest.json'), 'utf8'))
    if (!isPlainObject(sdkManifest)) {
      errors.push('sdk-manifest.json root must be a plain object')
      sdkManifest = null
    }
  } catch (err) {
    errors.push(`cannot parse sdk-manifest.json: ${err.message}`)
  }
  try {
    buildPlan = JSON.parse(readFileSync(join(root, 'build-plan.json'), 'utf8'))
    if (!isPlainObject(buildPlan)) {
      errors.push('build-plan.json root must be a plain object')
      buildPlan = null
    }
  } catch (err) {
    errors.push(`cannot parse build-plan.json: ${err.message}`)
  }

  const planInfo = existsSync(join(root, 'build-plan.json')) ? sha256File(join(root, 'build-plan.json')) : null
  const libnodeInfo = existsSync(join(root, 'lib/libnode.a')) ? sha256File(join(root, 'lib/libnode.a')) : null
  const sdkManifestInfo = existsSync(join(root, 'sdk-manifest.json')) ? sha256File(join(root, 'sdk-manifest.json')) : null

  const profile = sdkManifest?.profile ?? buildPlan?.profile ?? null
  if (expectedProfile && sdkManifest?.profile && sdkManifest.profile !== expectedProfile) {
    errors.push(`sdk-manifest profile ${JSON.stringify(sdkManifest.profile)} != expected ${JSON.stringify(expectedProfile)}`)
  }
  if (expectedProfile && buildPlan?.profile && buildPlan.profile !== expectedProfile) {
    errors.push(`build-plan profile ${JSON.stringify(buildPlan.profile)} != expected ${JSON.stringify(expectedProfile)}`)
  }
  if (planInfo && sdkManifest?.build_plan_sha256 && sdkManifest.build_plan_sha256 !== planInfo.sha256) {
    errors.push(`sdk-manifest build_plan_sha256 ${sdkManifest.build_plan_sha256} != build-plan.json sha256 ${planInfo.sha256}`)
  }
  if (planInfo && Number.isInteger(sdkManifest?.build_plan_bytes) && sdkManifest.build_plan_bytes !== planInfo.bytes) {
    errors.push(`sdk-manifest build_plan_bytes ${sdkManifest.build_plan_bytes} != build-plan.json bytes ${planInfo.bytes}`)
  }

  if (sdkManifest?.export_list_path) {
    const exportRel = normalizeRel(sdkManifest.export_list_path)
    const exportPath = join(root, exportRel)
    if (!existsSync(exportPath)) {
      errors.push(`sdk-manifest export_list_path is missing: ${exportRel}`)
    } else {
      const info = sha256File(exportPath)
      if (sdkManifest.export_list_sha256 && info.sha256 !== sdkManifest.export_list_sha256) {
        errors.push(`export list sha256 mismatch: ${info.sha256} != ${sdkManifest.export_list_sha256}`)
      }
      if (Number.isInteger(sdkManifest.export_list_bytes) && info.bytes !== sdkManifest.export_list_bytes) {
        errors.push(`export list bytes mismatch: ${info.bytes} != ${sdkManifest.export_list_bytes}`)
      }
    }
  }
  if (Array.isArray(sdkManifest?.link_order)) {
    for (const relRaw of sdkManifest.link_order) {
      const rel = normalizeRel(relRaw)
      if (!rel || !existsSync(join(root, rel))) {
        errors.push(`missing archive listed in sdk-manifest link_order: ${String(relRaw)}`)
      }
    }
  }
  if (Array.isArray(sdkManifest?.headers)) {
    for (const relRaw of sdkManifest.headers) {
      const rel = normalizeRel(relRaw)
      if (!rel || !existsSync(join(root, rel))) {
        errors.push(`missing header listed in sdk-manifest headers: ${String(relRaw)}`)
      }
    }
  }

  // The embedded evidence must describe the same nodecute revision (real PR
  // head when sourceSha is a merge commit), the same profile, and the same plan.
  let evidence = null
  if (expectedRevision && planInfo) {
    const effectiveProfile = expectedProfile ?? profile ?? 'cute-emoon-dsh'
    const selection = selectProducerEvidence({
      manifest: {
        expectedRevisions: { 'f4ah6o/nodecute': expectedRevision },
        expectedProfiles: { 'f4ah6o/nodecute': effectiveProfile },
        expectedBuildPlanSha256: planInfo.sha256,
      },
      repo: 'f4ah6o/nodecute',
      root: absArtifact,
    })
    if (!selection.ok) {
      errors.push(...selection.errors.map(e => `embedded evidence: ${e}`))
    } else {
      evidence = {
        path: selection.path,
        sha256: sha256File(selection.path).sha256,
        bytes: sha256File(selection.path).bytes,
      }
    }
  }

  if (expectedEvidenceSha256) {
    if (!evidence) {
      errors.push(`expected embedded evidence sha256 ${expectedEvidenceSha256}, but no embedded evidence was verified (pass --expected-revision)`)
    } else if (evidence.sha256 !== expectedEvidenceSha256) {
      errors.push(`embedded evidence sha256 mismatch: ${evidence.sha256} != expected ${expectedEvidenceSha256}`)
    }
  }

  const fileList = errors.length === 0 && !containsSymlink(root)
    ? walkRegularFiles(root).map(f => {
      const info = sha256File(f)
      return { name: normalizeRel(relative(root, f).split(sep).join('/')), sha256: info.sha256, bytes: info.bytes }
    })
    : []

  if (errors.length > 0) {
    return { ok: false, errors, artifactDir: absArtifact, sdkRoot: root, files: [] }
  }

  // Stage the exact producer bytes into LIBNODE_STAGE_DIR. Remove any existing
  // build/cache output first so self-built archives can never mix in.
  rmSync(absStage, { recursive: true, force: true })
  mkdirSync(dirname(absStage), { recursive: true })
  cpSync(root, absStage, { recursive: true, dereference: false, force: true, errorOnExist: false })

  for (const f of fileList) {
    const stagedPath = join(absStage, f.name)
    if (!existsSync(stagedPath)) {
      errors.push(`staged file is missing: ${f.name}`)
      continue
    }
    const info = sha256File(stagedPath)
    if (info.sha256 !== f.sha256 || info.bytes !== f.bytes) {
      errors.push(`staged file mismatch after copy: ${f.name}`)
    }
  }
  if (errors.length > 0) {
    return { ok: false, errors, artifactDir: absArtifact, sdkRoot: root, stageDir: absStage, files: fileList }
  }

  const report = {
    ok: true,
    artifactDir: absArtifact,
    sdkRoot: root,
    stageDir: absStage,
    expectedProfile,
    expectedRevision,
    profile,
    planPath: join(absStage, 'build-plan.json'),
    planSha256: planInfo.sha256,
    planBytes: planInfo.bytes,
    sdkManifest: { sha256: sdkManifestInfo.sha256, bytes: sdkManifestInfo.bytes },
    libnode: { sha256: libnodeInfo.sha256, bytes: libnodeInfo.bytes },
    includeVersion,
    evidence,
    archiveCount: fileList.filter(f => f.name.endsWith('.a')).length,
    totalBytes: fileList.reduce((sum, f) => sum + f.bytes, 0),
    files: fileList,
    errors: [],
  }
  if (outPath) {
    mkdirSync(dirname(resolve(outPath)), { recursive: true })
    writeFileSync(resolve(outPath), JSON.stringify(report, null, 2) + '\n')
  }
  return report
}

function runCli(argv) {
  let artifactDir = ''
  let stageDir = ''
  let expectedProfile = null
  let expectedRevision = null
  let expectedEvidenceSha256 = null
  let outPath = null
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i]
    if (a === '--artifact-dir') artifactDir = argv[++i] ?? ''
    else if (a === '--stage-dir') stageDir = argv[++i] ?? ''
    else if (a === '--expected-profile') expectedProfile = argv[++i] ?? null
    else if (a === '--expected-revision') expectedRevision = argv[++i] ?? null
    else if (a === '--expected-evidence-sha256') expectedEvidenceSha256 = argv[++i] ?? null
    else if (a === '--out') outPath = argv[++i] ?? null
    else {
      console.error(`Unknown argument: ${a}`)
      process.exit(2)
    }
  }
  if (!artifactDir || !stageDir) {
    console.error('Usage: stage_producer_sdk.mjs --artifact-dir <downloaded-artifact> --stage-dir <LIBNODE_STAGE_DIR> [--expected-profile <profile>] [--expected-revision <sha>] [--expected-evidence-sha256 <sha256>] [--out <report.json>]')
    process.exit(2)
  }
  const res = stageProducerSdk({ artifactDir, stageDir, expectedProfile, expectedRevision, expectedEvidenceSha256, outPath })
  if (!res.ok) {
    for (const e of res.errors) console.error(`ERROR: ${e}`)
    process.exit(1)
  }
  console.log(JSON.stringify({
    ok: true,
    stageDir: res.stageDir,
    planPath: res.planPath,
    planSha256: res.planSha256,
    profile: res.profile,
    archiveCount: res.archiveCount,
    totalBytes: res.totalBytes,
    libnode: res.libnode,
    sdkManifest: res.sdkManifest,
    evidence: res.evidence,
  }, null, 2))
  process.exit(0)
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  runCli(process.argv.slice(2))
}
