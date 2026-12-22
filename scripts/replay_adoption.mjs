#!/usr/bin/env node
// Offline only. Expected revisions and hashes come from reviewed pins, not the download.
import { lstatSync, mkdirSync, readdirSync, readFileSync, realpathSync, writeFileSync } from 'node:fs'
import { join, resolve } from 'node:path'
import { parseArgs } from 'node:util'
import { resolveArtifactBindings } from './adoption_artifact_bindings.mjs'
import { evaluateAdoptionEvidence, getAdoptionRequirements, sha256Buffer } from './integration_evidence.mjs'
import { selectProducerEvidence } from './select_producer_evidence.mjs'

const EMOON = 'f4ah6o/emoon'
const NODECUTE = 'f4ah6o/nodecute'
const NODE_MBT = 'f4ah6o/node.mbt'
const producers = {
  [NODECUTE]: id => `nodecute-${id}-artifact`,
  'gpui-mbt/gpui.mbt': id => `gpui-${id}`,
  [NODE_MBT]: id => `node-mbt-${id}`,
}

function directory(path) {
  if (!lstatSync(path).isDirectory() || realpathSync(path) !== resolve(path)) {
    throw Error(`Expected a directory without symlinks: ${path}`)
  }
  return path
}

function artifactDirectory(path) {
  directory(path)
  for (const entry of readdirSync(path, { recursive: true, withFileTypes: true })) {
    if (entry.isSymbolicLink()) throw Error(`Symlink in artifact: ${join(entry.parentPath, entry.name)}`)
  }
  return path
}

function replay(config, args) {
  const name = `config-${config.toLowerCase()}`
  const file = join(directory(args['manifest-dir']), `${name}.manifest.json`)
  if (!lstatSync(file).isFile()) throw Error(`Expected a regular manifest: ${file}`)
  const manifest = JSON.parse(readFileSync(file, 'utf8'))
  if (manifest.config !== config || manifest.expectedProfiles?.[EMOON] !== name) {
    throw Error(`Expected ${name} manifest and delivery profile`)
  }
  const roots = { [EMOON]: artifactDirectory(join(args['delivery-root'], `${config}-deliv`)) }
  const documents = []
  for (const repo of getAdoptionRequirements({ config }).repositories) {
    let root
    if (repo === EMOON) {
      root = artifactDirectory(join(args['delivery-root'], `${config}-report`))
    } else {
      const id = manifest.producerRunIds?.[repo]
      if (!Number.isSafeInteger(id) || id <= 0) throw Error(`Missing or invalid producer run ID: ${repo}`)
      root = artifactDirectory(join(args['producer-root'], producers[repo](id)))
      // Do not bind an incidental helper copy from a diagnostic report.
      roots[repo] = repo === NODE_MBT ? directory(join(root, 'node-mbt-binary')) : root
    }
    const selected = selectProducerEvidence({ manifest, repo, root })
    if (!selected.ok) throw Error(selected.errors.join('; '))
    const bytes = readFileSync(selected.path)
    if (sha256Buffer(bytes) !== manifest.expectedEvidenceSha256?.[repo]) {
      throw Error(`${repo}: evidence digest mismatch`)
    }
    const doc = JSON.parse(bytes)
    // These two H10 workflows ran on pull requests, not push refs.
    if ((repo === EMOON || repo === NODECUTE) && doc.prHeadSha !== manifest.expectedRevisions[repo]) {
      throw Error(`${repo}: missing or incorrect PR head`)
    }
    documents.push(doc)
  }

  // The general gate only mandates libnode.a and sdk-manifest.json. H10 also
  // ships the plan and export list, pinned on both sides of the SDK handoff.
  for (const key of ['build-plan.json', 'lib/nodecute-napi.dynamic-list']) {
    const delivered = manifest.expectedArtifacts?.[EMOON]?.[key]
    const produced = manifest.expectedArtifacts?.[NODECUTE]?.[key]
    if (!delivered || !produced || delivered.sha256 !== produced.sha256 || delivered.bytes !== produced.bytes) {
      throw Error(`Missing or inconsistent SDK pins: ${key}`)
    }
  }
  const { ok, bindings, errors, missing, mismatched } = resolveArtifactBindings({ manifest, roots })
  if (!ok) {
    for (const item of missing) errors.push(`Missing: ${item.repo}:${item.name}`)
    for (const item of mismatched) errors.push(`Mismatch: ${item.repo}:${item.name}`)
    throw Error(errors.join('; '))
  }
  // Only producers may rename files during upload; the delivered tree is the product.
  for (const [key, path] of Object.entries(bindings[EMOON] ?? {})) {
    if (path !== resolve(roots[EMOON], key)) throw Error(`Missing canonical deliverable: ${key}`)
  }
  if (config === 'B' && (bindings[NODE_MBT]?.['dist/node-mbt'] !== resolve(roots[NODE_MBT], 'node-mbt') ||
      bindings[EMOON]?.['node-mbt'] !== resolve(roots[EMOON], 'node-mbt'))) {
    throw Error('Expected producer node-mbt-binary/node-mbt and delivered node-mbt')
  }
  const planBytes = readFileSync(bindings[EMOON]['build-plan.json'])
  const planSha256 = sha256Buffer(planBytes)
  if (planSha256 !== manifest.expectedBuildPlanSha256) throw Error('Build plan digest mismatch')
  const buildPlan = JSON.parse(planBytes)
  if (!buildPlan || typeof buildPlan !== 'object' || Array.isArray(buildPlan)) throw Error('Expected a build plan object')
  return evaluateAdoptionEvidence({
    ...manifest, documents, buildPlan: { ...buildPlan, planSha256 }, artifactFiles: bindings, requireArtifactFiles: true,
  })
}

const options = Object.fromEntries(['config', 'manifest-dir', 'delivery-root', 'producer-root', 'out']
  .map(key => [key, { type: 'string' }]))
const { values } = parseArgs({ options })
if (!['A', 'B', 'both'].includes(values.config) || Object.keys(options).some(key => !values[key])) {
  console.error('Usage: replay_adoption.mjs --config A|B|both --manifest-dir DIR --delivery-root DIR --producer-root DIR --out DIR')
  process.exit(2)
}
mkdirSync(values.out, { recursive: true })
for (const config of values.config === 'both' ? ['A', 'B'] : [values.config]) {
  let result
  try {
    result = replay(config, values)
  } catch (err) {
    result = { config, ok: false, errors: [err.message] }
  }
  result.classification = result.ok ? 'adoption-approved' : 'adoption-rejected'
  if (!result.ok) process.exitCode = 1
  const path = join(values.out, `config-${config.toLowerCase()}-result.json`)
  try {
    writeFileSync(path, JSON.stringify(result, null, 2) + '\n', { flag: 'wx' })
    console.log(`${config}: ${result.classification} (${path})`)
  } catch (err) {
    console.error(err.message)
    process.exitCode = 1
  }
}
