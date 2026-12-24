import { test } from 'node:test'
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { mkdtempSync, readFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import { resolveDeliveryPlan } from './resolve_delivery_plan.mjs'

test('PR diagnostic mode builds both A and B and never runs adoption or Config R', () => {
  const plan = resolveDeliveryPlan({
    eventName: 'pull_request',
    hostRuntime: 'node-mbt',
    verifyAdoption: true,
    runConfigR: true,
  })
  assert.equal(plan.ok, true)
  assert.equal(plan.mode, 'pr-diagnostic')
  assert.equal(plan.runPack, true)
  assert.equal(plan.runAdoption, false)
  assert.equal(plan.runConfigR, false)
  assert.deepEqual(plan.buildRuntimes, ['libnode', 'node-mbt'])
  assert.deepEqual(plan.adoptionConfigs, [])
})

test('manual diagnostic mode supports A (libnode), B (node-mbt), both, and opt-in Config R', () => {
  const onlyA = resolveDeliveryPlan({ eventName: 'workflow_dispatch', hostRuntime: 'libnode' })
  assert.equal(onlyA.ok, true)
  assert.deepEqual(onlyA.buildRuntimes, ['libnode'])
  assert.equal(onlyA.runAdoption, false)

  const onlyB = resolveDeliveryPlan({ eventName: 'workflow_dispatch', hostRuntime: 'node-mbt' })
  assert.equal(onlyB.ok, true)
  assert.deepEqual(onlyB.buildRuntimes, ['node-mbt'])

  const both = resolveDeliveryPlan({ eventName: 'workflow_dispatch', hostRuntime: 'both', runConfigR: true })
  assert.equal(both.ok, true)
  assert.deepEqual(both.buildRuntimes, ['libnode', 'node-mbt'])
  assert.equal(both.runConfigR, true)
})

test('manual adoption mode aligns build and adoption matrices for A, B, and both', () => {
  const adoptA = resolveDeliveryPlan({
    eventName: 'workflow_dispatch',
    hostRuntime: 'both',
    verifyAdoption: true,
    adoptionConfig: 'A',
    adoptionManifestAPath: 'adoption/candidate/config-a.manifest.json',
  })
  assert.equal(adoptA.ok, true, adoptA.errors.join('; '))
  assert.equal(adoptA.mode, 'manual-build-and-adopt')
  assert.deepEqual(adoptA.buildRuntimes, ['libnode'])
  assert.deepEqual(adoptA.adoptionConfigs, ['A'])

  const adoptB = resolveDeliveryPlan({
    eventName: 'workflow_dispatch',
    hostRuntime: 'node-mbt',
    verifyAdoption: true,
    adoptionConfig: 'B',
    adoptionManifestBPath: 'adoption/candidate/config-b.manifest.json',
  })
  assert.equal(adoptB.ok, true, adoptB.errors.join('; '))
  assert.deepEqual(adoptB.buildRuntimes, ['node-mbt'])
  assert.deepEqual(adoptB.adoptionConfigs, ['B'])

  const adoptBoth = resolveDeliveryPlan({
    eventName: 'workflow_dispatch',
    hostRuntime: 'both',
    verifyAdoption: true,
    adoptionConfig: 'both',
    adoptionManifestAPath: 'a.json',
    adoptionManifestBPath: 'b.json',
  })
  assert.equal(adoptBoth.ok, true, adoptBoth.errors.join('; '))
  assert.deepEqual(adoptBoth.buildRuntimes, ['libnode', 'node-mbt'])
  assert.deepEqual(adoptBoth.adoptionConfigs, ['A', 'B'])
})

test('post-build adoption re-verification skips pack when delivery_run_id is provided', () => {
  const plan = resolveDeliveryPlan({
    eventName: 'workflow_dispatch',
    verifyAdoption: true,
    adoptionConfig: 'both',
    deliveryRunId: '51002015932',
    adoptionManifestRef: 'refs/heads/review-pins',
    adoptionManifestAPath: 'pins/config-a.manifest.json',
    adoptionManifestBPath: 'pins/config-b.manifest.json',
  })
  assert.equal(plan.ok, true, plan.errors.join('; '))
  assert.equal(plan.mode, 'manual-adopt-existing-run')
  assert.equal(plan.runPack, false)
  assert.equal(plan.runAdoption, true)
  assert.equal(plan.deliveryRunId, '51002015932')
  assert.equal(plan.adoptionManifestRef, 'refs/heads/review-pins')
  assert.deepEqual(plan.buildRuntimes, [])
  assert.deepEqual(plan.adoptionConfigs, ['A', 'B'])
})

test('contradictory workflow_dispatch inputs are rejected early', () => {
  const cases = [
    [
      'adoption A + host_runtime node-mbt',
      { eventName: 'workflow_dispatch', verifyAdoption: true, adoptionConfig: 'A', hostRuntime: 'node-mbt' },
      /adoption_config='A'/,
    ],
    [
      'adoption B + host_runtime libnode',
      { eventName: 'workflow_dispatch', verifyAdoption: true, adoptionConfig: 'B', hostRuntime: 'libnode' },
      /adoption_config='B'/,
    ],
    [
      'adoption both + host_runtime node-mbt (old default mismatch)',
      { eventName: 'workflow_dispatch', verifyAdoption: true, adoptionConfig: 'both', hostRuntime: 'node-mbt' },
      /adoption_config='both'/,
    ],
    [
      'adoption A + manifest B path',
      { eventName: 'workflow_dispatch', verifyAdoption: true, adoptionConfig: 'A', adoptionManifestBPath: 'b.json' },
      /adoption_manifest_b_path/,
    ],
    [
      'delivery_run_id without verify_adoption',
      { eventName: 'workflow_dispatch', deliveryRunId: '51002015932' },
      /delivery_run_id requires verify_adoption/,
    ],
    [
      'non-numeric delivery_run_id',
      { eventName: 'workflow_dispatch', verifyAdoption: true, deliveryRunId: 'abc123' },
      /Invalid delivery_run_id/,
    ],
    [
      'invalid host_runtime',
      { eventName: 'workflow_dispatch', hostRuntime: 'electron' },
      /Invalid host_runtime/,
    ],
  ]
  for (const [label, input, pattern] of cases) {
    const res = resolveDeliveryPlan(input)
    assert.equal(res.ok, false, `expected failure for ${label}`)
    assert.match(res.errors.join('; '), pattern, label)
  }
})

test('resolve_delivery_plan CLI writes GITHUB_OUTPUT on success and exits 1 on contradiction', () => {
  const dir = mkdtempSync(join(tmpdir(), 'emoon-plan-'))
  try {
    const outFile = join(dir, 'github_output.txt')
    const cli = resolve('scripts/resolve_delivery_plan.mjs')
    const ok = spawnSync(process.execPath, [
      cli,
      '--event', 'workflow_dispatch',
      '--host-runtime', 'both',
      '--verify-adoption', 'true',
      '--adoption-config', 'A',
      '--manifest-a', 'pins/a.json',
      '--github-output', outFile,
    ], { encoding: 'utf8' })
    assert.equal(ok.status, 0, ok.stdout + ok.stderr)
    const lines = readFileSync(outFile, 'utf8')
    assert.match(lines, /^build_matrix=\["libnode"\]$/m)
    assert.match(lines, /^adoption_matrix=\["A"\]$/m)
    assert.match(lines, /^run_pack=true$/m)
    assert.match(lines, /^run_adoption=true$/m)

    const bad = spawnSync(process.execPath, [
      cli,
      '--event', 'workflow_dispatch',
      '--host-runtime', 'node-mbt',
      '--verify-adoption', 'true',
      '--adoption-config', 'both',
    ], { encoding: 'utf8' })
    assert.equal(bad.status, 1)
    assert.match(bad.stderr, /Contradictory inputs/)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})
