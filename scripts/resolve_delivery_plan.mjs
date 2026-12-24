#!/usr/bin/env node
/**
 * Resolve and validate the delivery/adoption execution matrix for
 * `.github/workflows/dsh-delivery-verify.yml`.
 *
 * Enforces a single source of truth so build targets and adoption targets
 * never diverge, rejects contradictory workflow_dispatch inputs fail-fast,
 * and supports post-build adoption re-verification against an existing
 * immutable candidate run (`delivery_run_id`).
 */

import { appendFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { pathToFileURL } from 'node:url'

const VALID_HOST_RUNTIMES = new Set(['', 'both', 'libnode', 'node-mbt'])
const VALID_ADOPTION_CONFIGS = new Set(['', 'both', 'A', 'B'])
const POSITIVE_INT = /^[1-9][0-9]*$/

function toBool(v) {
  if (typeof v === 'boolean') return v
  return String(v ?? '').trim().toLowerCase() === 'true'
}

export function resolveDeliveryPlan({
  eventName = 'pull_request',
  hostRuntime = '',
  verifyAdoption = false,
  adoptionConfig = 'both',
  adoptionManifestAPath = '',
  adoptionManifestBPath = '',
  deliveryRunId = '',
  adoptionManifestRef = '',
  runConfigR = false,
  uploadFailedDist = false,
} = {}) {
  const errors = []
  const event = String(eventName || '').trim()
  const rawHost = String(hostRuntime ?? '').trim()
  const rawAdoptCfg = String(adoptionConfig ?? '').trim()
  const manifestA = String(adoptionManifestAPath ?? '').trim()
  const manifestB = String(adoptionManifestBPath ?? '').trim()
  const runId = String(deliveryRunId ?? '').trim()
  const manifestRef = String(adoptionManifestRef ?? '').trim()
  const wantConfigR = toBool(runConfigR)
  const wantUploadFailed = toBool(uploadFailedDist)
  const wantAdoption =
    event === 'workflow_dispatch' &&
    (toBool(verifyAdoption) || manifestA !== '' || manifestB !== '')

  if (event !== 'workflow_dispatch') {
    // PR diagnostic mode: always build and verify both Config A and B;
    // never run adoption or Config R.
    return {
      ok: true,
      mode: 'pr-diagnostic',
      runPack: true,
      runAdoption: false,
      runConfigR: false,
      uploadFailedDist: false,
      deliveryRunId: '',
      adoptionManifestRef: '',
      buildRuntimes: ['libnode', 'node-mbt'],
      adoptionConfigs: [],
      // Non-empty placeholder for skipped GitHub Actions matrix jobs
      buildMatrix: ['libnode', 'node-mbt'],
      adoptionMatrix: ['A'],
      errors: [],
    }
  }

  if (!VALID_HOST_RUNTIMES.has(rawHost)) {
    errors.push(`Invalid host_runtime '${rawHost}' (expected 'both', 'libnode', or 'node-mbt')`)
  }
  if (!VALID_ADOPTION_CONFIGS.has(rawAdoptCfg)) {
    errors.push(`Invalid adoption_config '${rawAdoptCfg}' (expected 'both', 'A', or 'B')`)
  }
  if (runId !== '' && !POSITIVE_INT.test(runId)) {
    errors.push(`Invalid delivery_run_id '${runId}' (expected a positive numeric Actions run ID)`)
  }
  if (runId !== '' && !wantAdoption) {
    errors.push('delivery_run_id requires verify_adoption=true (or an adoption manifest path)')
  }
  if (manifestRef !== '' && !wantAdoption) {
    errors.push('adoption_manifest_ref requires verify_adoption=true (or an adoption manifest path)')
  }

  const effectiveHost = rawHost || 'both'
  const effectiveAdoptCfg = rawAdoptCfg || 'both'

  let buildRuntimes = []
  let adoptionConfigs = []
  let runPack = true

  if (wantAdoption) {
    adoptionConfigs = effectiveAdoptCfg === 'A'
      ? ['A']
      : effectiveAdoptCfg === 'B'
        ? ['B']
        : ['A', 'B']

    const requiredRuntimes = adoptionConfigs.map(cfg => (cfg === 'A' ? 'libnode' : 'node-mbt'))

    // Reject contradictory host_runtime vs adoption_config when building in the same run
    if (runId === '') {
      if (effectiveAdoptCfg === 'A' && effectiveHost === 'node-mbt') {
        errors.push("Contradictory inputs: adoption_config='A' cannot be paired with host_runtime='node-mbt'")
      } else if (effectiveAdoptCfg === 'B' && effectiveHost === 'libnode') {
        errors.push("Contradictory inputs: adoption_config='B' cannot be paired with host_runtime='libnode'")
      } else if (effectiveAdoptCfg === 'both' && effectiveHost !== 'both') {
        errors.push(`Contradictory inputs: adoption_config='both' requires host_runtime='both' (got '${effectiveHost}')`)
      }
      buildRuntimes = requiredRuntimes
      runPack = true
    } else {
      // Post-build adoption re-verification: consume immutable artifacts from delivery_run_id
      buildRuntimes = []
      runPack = false
    }

    if (adoptionConfigs.includes('A') && !adoptionConfigs.includes('B') && manifestB !== '') {
      errors.push("Contradictory inputs: adoption_manifest_b_path provided while adoption_config='A'")
    }
    if (adoptionConfigs.includes('B') && !adoptionConfigs.includes('A') && manifestA !== '') {
      errors.push("Contradictory inputs: adoption_manifest_a_path provided while adoption_config='B'")
    }
  } else {
    buildRuntimes = effectiveHost === 'libnode'
      ? ['libnode']
      : effectiveHost === 'node-mbt'
        ? ['node-mbt']
        : ['libnode', 'node-mbt']
    adoptionConfigs = []
    runPack = true
  }

  return {
    ok: errors.length === 0,
    mode: wantAdoption
      ? (runPack ? 'manual-build-and-adopt' : 'manual-adopt-existing-run')
      : 'manual-diagnostic',
    runPack,
    runAdoption: wantAdoption,
    runConfigR: wantConfigR,
    uploadFailedDist: wantUploadFailed,
    deliveryRunId: runId,
    adoptionManifestRef: manifestRef,
    buildRuntimes,
    adoptionConfigs,
    buildMatrix: buildRuntimes.length > 0 ? buildRuntimes : ['libnode'],
    adoptionMatrix: adoptionConfigs.length > 0 ? adoptionConfigs : ['A'],
    errors,
  }
}

function runCli(argv) {
  const args = {}
  let githubOutput = ''
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i]
    if (a === '--event') args.eventName = argv[++i] ?? ''
    else if (a === '--host-runtime') args.hostRuntime = argv[++i] ?? ''
    else if (a === '--verify-adoption') args.verifyAdoption = argv[++i] ?? ''
    else if (a === '--adoption-config') args.adoptionConfig = argv[++i] ?? ''
    else if (a === '--manifest-a') args.adoptionManifestAPath = argv[++i] ?? ''
    else if (a === '--manifest-b') args.adoptionManifestBPath = argv[++i] ?? ''
    else if (a === '--delivery-run-id') args.deliveryRunId = argv[++i] ?? ''
    else if (a === '--manifest-ref') args.adoptionManifestRef = argv[++i] ?? ''
    else if (a === '--run-config-r') args.runConfigR = argv[++i] ?? ''
    else if (a === '--upload-failed-dist') args.uploadFailedDist = argv[++i] ?? ''
    else if (a === '--github-output') githubOutput = argv[++i] ?? ''
    else {
      console.error(`Unknown argument: ${a}`)
      process.exit(2)
    }
  }
  const plan = resolveDeliveryPlan(args)
  console.log(JSON.stringify(plan, null, 2))
  if (!plan.ok) {
    for (const err of plan.errors) console.error(`ERROR: ${err}`)
    process.exit(1)
  }
  if (githubOutput) {
    const lines = [
      `mode=${plan.mode}`,
      `run_pack=${plan.runPack ? 'true' : 'false'}`,
      `run_adoption=${plan.runAdoption ? 'true' : 'false'}`,
      `run_config_r=${plan.runConfigR ? 'true' : 'false'}`,
      `upload_failed_dist=${plan.uploadFailedDist ? 'true' : 'false'}`,
      `delivery_run_id=${plan.deliveryRunId}`,
      `adoption_manifest_ref=${plan.adoptionManifestRef}`,
      `build_matrix=${JSON.stringify(plan.buildMatrix)}`,
      `adoption_matrix=${JSON.stringify(plan.adoptionMatrix)}`,
    ]
    appendFileSync(resolve(githubOutput), lines.join('\n') + '\n')
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  runCli(process.argv.slice(2))
}
