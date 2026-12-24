import { test } from 'node:test'
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import {
  buildIntegrationEvidence,
  describeArtifactFile,
  evaluateAdoptionEvidence,
  evaluateD05Summary,
  getAdoptionRequirements,
  mapNodecuteStatusToEvidence,
  sha256Buffer,
  validateIntegrationEvidence,
} from './integration_evidence.mjs'

const SHA_EMOON = 'a'.repeat(40)
const SHA_NODE = 'b'.repeat(40)
const SHA_GPUI = 'c'.repeat(40)
const SHA_NODECUTE = 'd'.repeat(40)
const HASH_HELPER = '1'.repeat(64)
const HASH_EMOON = '2'.repeat(64)
const HASH_LIBNODE = '3'.repeat(64)
const HASH_SDK = '4'.repeat(64)

function makeValid4RepoBundle() {
  const nodeDoc = buildIntegrationEvidence({
    repository: 'f4ah6o/node.mbt',
    sourceSha: SHA_NODE,
    dirty: false,
    measured: true,
    os: 'linux',
    arch: 'x64',
    toolchain: { moon: '0.1.20261207', gcc: '13.3.0' },
    profile: 'dsh-host-release',
    dependencies: {},
    artifacts: [{ name: 'node-mbt', sha256: HASH_HELPER, bytes: 100 }],
    checks: [
      { id: 'node.host.roundtrip', status: 'PASS', detail: 'ok', evidence: 'host.json' },
      { id: 'node.host.cleanExit', status: 'PASS', detail: 'exit=0', evidence: 'host.json' },
      { id: 'node.verify', status: 'PASS', detail: 'rc=0', evidence: 'verification.json' },
    ],
    metrics: {},
  })
  const gpuiDoc = buildIntegrationEvidence({
    repository: 'gpui-mbt/gpui.mbt',
    sourceSha: SHA_GPUI,
    dirty: false,
    measured: true,
    os: 'linux',
    arch: 'x64',
    toolchain: { moon: '0.1.20261207', clang: '18.1.3' },
    profile: 'x11-egl',
    dependencies: {},
    artifacts: [],
    checks: [
      { id: 'gpui.window.lifecycle', status: 'PASS', detail: 'ok', evidence: 'x11.log' },
      { id: 'gpui.scene.readback', status: 'PASS', detail: 'ok', evidence: 'readback.json' },
      { id: 'gpui.text.ime', status: 'PASS', detail: 'ok', evidence: 'ime.log' },
    ],
    metrics: {},
  })
  const nodecuteDoc = buildIntegrationEvidence({
    repository: 'f4ah6o/nodecute',
    sourceSha: SHA_NODECUTE,
    dirty: false,
    measured: true,
    os: 'linux',
    arch: 'x64',
    toolchain: { moon: '0.1.20261207', node: 'v26.15.0' },
    profile: 'cute-emoon',
    dependencies: {},
    artifacts: [
      { name: 'lib/libnode.a', sha256: HASH_LIBNODE, bytes: 500 },
      { name: 'sdk-manifest.json', sha256: HASH_SDK, bytes: 50 },
    ],
    checks: [
      { id: 'nodecute.plan', status: 'PASS', detail: 'ok', evidence: 'plan.json' },
      { id: 'nodecute.bootstrap', status: 'PASS', detail: 'ok', evidence: 'bootstrap.log' },
      { id: 'nodecute.libnode.link', status: 'PASS', detail: 'ok', evidence: 'link.log' },
    ],
    metrics: {},
  })
  const emoonDoc = buildIntegrationEvidence({
    repository: 'f4ah6o/emoon',
    sourceSha: SHA_EMOON,
    dirty: false,
    measured: true,
    os: 'linux',
    arch: 'x64',
    toolchain: { moon: '0.1.20261207', node: 'v24.24.0' },
    profile: 'config-b',
    dependencies: { nodecute: SHA_NODECUTE, nodeMbt: SHA_NODE, gpui: SHA_GPUI },
    artifacts: [
      { name: 'dist/dsh', sha256: HASH_EMOON, bytes: 200 },
      { name: 'node-mbt', sha256: HASH_HELPER, bytes: 100 },
      { name: 'lib/libnode.a', sha256: HASH_LIBNODE, bytes: 500 },
      { name: 'sdk-manifest.json', sha256: HASH_SDK, bytes: 50 },
    ],
    checks: [
      { id: 'emoon.d05', status: 'PASS', detail: 'ok', evidence: 'd05.log' },
      { id: 'emoon.child.exit', status: 'PASS', detail: 'exit=0', evidence: 'd05.log' },
    ],
    metrics: {},
  })
  const expectedRevisions = {
    'f4ah6o/emoon': SHA_EMOON,
    'f4ah6o/node.mbt': SHA_NODE,
    'gpui-mbt/gpui.mbt': SHA_GPUI,
    'f4ah6o/nodecute': SHA_NODECUTE,
  }
  const expectedProfiles = {
    'f4ah6o/emoon': 'config-b',
    'f4ah6o/node.mbt': 'dsh-host-release',
    'gpui-mbt/gpui.mbt': 'x11-egl',
    'f4ah6o/nodecute': 'cute-emoon',
  }
  const expectedArtifacts = {
    'f4ah6o/nodecute': {
      'lib/libnode.a': { sha256: HASH_LIBNODE, bytes: 500 },
      'sdk-manifest.json': { sha256: HASH_SDK, bytes: 50 },
    },
    'f4ah6o/emoon': {
      'dist/dsh': { sha256: HASH_EMOON, bytes: 200 },
      'lib/libnode.a': { sha256: HASH_LIBNODE, bytes: 500 },
      'sdk-manifest.json': { sha256: HASH_SDK, bytes: 50 },
      'node-mbt': { sha256: HASH_HELPER, bytes: 100 },
    },
    'f4ah6o/node.mbt': { 'node-mbt': { sha256: HASH_HELPER, bytes: 100 } },
  }
  return { nodeDoc, gpuiDoc, nodecuteDoc, emoonDoc, expectedRevisions, expectedProfiles, expectedArtifacts }
}

test('integration-evidence binds artifact binary content on disk and catches silent file replacement', () => {
  const dir = mkdtempSync(join(tmpdir(), 'emoon-ev-'))
  try {
    const helperPath = join(dir, 'node-mbt')
    const libnodePath = join(dir, 'libnode.a')
    const sdkManifestPath = join(dir, 'sdk-manifest.json')
    const dshPath = join(dir, 'dsh')
    writeFileSync(helperPath, 'helper-bytes')
    writeFileSync(libnodePath, 'libnode-archive-bytes')
    writeFileSync(sdkManifestPath, '{"schemaVersion":1}\n')
    writeFileSync(dshPath, 'dsh-packed-bytes')
    const art = describeArtifactFile(helperPath)
    const libArt = describeArtifactFile(libnodePath, 'lib/libnode.a')
    const sdkArt = describeArtifactFile(sdkManifestPath, 'sdk-manifest.json')
    const dshArt = describeArtifactFile(dshPath, 'dist/dsh')
    assert.equal(art.name, 'node-mbt')
    assert.equal(art.bytes, 12)
    assert.equal(art.sha256.length, 64)

    const bundle = makeValid4RepoBundle()
    bundle.nodeDoc.artifacts = [art]
    bundle.nodecuteDoc.artifacts = [libArt, sdkArt]
    bundle.emoonDoc.artifacts = [
      dshArt,
      art,
      libArt,
      sdkArt,
    ]
    bundle.expectedArtifacts['f4ah6o/nodecute'] = {
      'lib/libnode.a': { sha256: libArt.sha256, bytes: libArt.bytes },
      'sdk-manifest.json': { sha256: sdkArt.sha256, bytes: sdkArt.bytes },
    }
    bundle.expectedArtifacts['f4ah6o/node.mbt'] = { 'node-mbt': { sha256: art.sha256, bytes: art.bytes } }
    bundle.expectedArtifacts['f4ah6o/emoon'] = {
      'dist/dsh': { sha256: dshArt.sha256, bytes: dshArt.bytes },
      'lib/libnode.a': { sha256: libArt.sha256, bytes: libArt.bytes },
      'sdk-manifest.json': { sha256: sdkArt.sha256, bytes: sdkArt.bytes },
      'node-mbt': { sha256: art.sha256, bytes: art.bytes },
    }

    const okRes = evaluateAdoptionEvidence({
      os: 'linux',
      arch: 'x64',
      config: 'B',
      expectedRevisions: bundle.expectedRevisions,
      expectedProfiles: bundle.expectedProfiles,
      expectedArtifacts: bundle.expectedArtifacts,
      expectedHelperSha256: art.sha256,
      expectedHelperBytes: art.bytes,
      requireArtifactFiles: true,
      artifactFiles: {
        'f4ah6o/node.mbt': { 'node-mbt': helperPath },
        'f4ah6o/nodecute': { 'lib/libnode.a': libnodePath, 'sdk-manifest.json': sdkManifestPath },
        'f4ah6o/emoon': {
          'dist/dsh': dshPath,
          'lib/libnode.a': libnodePath,
          'sdk-manifest.json': sdkManifestPath,
          'node-mbt': helperPath,
        },
      },
      documents: [bundle.nodeDoc, bundle.gpuiDoc, bundle.nodecuteDoc, bundle.emoonDoc],
    })
    assert.equal(okRes.ok, true, okRes.errors.join('; '))

    // Missing on-disk file path when requireArtifactFiles=true -> MUST reject
    const missingDiskRes = evaluateAdoptionEvidence({
      os: 'linux',
      arch: 'x64',
      config: 'B',
      expectedRevisions: bundle.expectedRevisions,
      expectedProfiles: bundle.expectedProfiles,
      expectedArtifacts: bundle.expectedArtifacts,
      expectedHelperSha256: art.sha256,
      expectedHelperBytes: art.bytes,
      requireArtifactFiles: true,
      artifactFiles: { 'f4ah6o/node.mbt': { 'node-mbt': helperPath } },
      documents: [bundle.nodeDoc, bundle.gpuiDoc, bundle.nodecuteDoc, bundle.emoonDoc],
    })
    assert.equal(missingDiskRes.ok, false)
    assert.ok(missingDiskRes.errors.some(e => e.includes('requireArtifactFiles=true')))

    // Replace binary on disk after evidence creation -> MUST reject
    writeFileSync(helperPath, 'tampered-bin')
    const tamperedRes = evaluateAdoptionEvidence({
      os: 'linux',
      arch: 'x64',
      config: 'B',
      expectedRevisions: bundle.expectedRevisions,
      expectedProfiles: bundle.expectedProfiles,
      expectedArtifacts: bundle.expectedArtifacts,
      expectedHelperSha256: art.sha256,
      expectedHelperBytes: art.bytes,
      artifactFiles: { 'f4ah6o/node.mbt': { 'node-mbt': helperPath } },
      documents: [bundle.nodeDoc, bundle.gpuiDoc, bundle.nodecuteDoc, bundle.emoonDoc],
    })
    assert.equal(tamperedRes.ok, false)
    assert.ok(tamperedRes.errors.some(e => e.includes('on disk does not match evidence')))
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('integration-evidence rejects gpui #318 string toolchain / missing measured, and maps nodecute SKIPPED/EXCLUDED to SKIP', () => {
  const gpui318Old = {
    schemaVersion: 1,
    repository: 'gpui-mbt/gpui.mbt',
    sourceSha: SHA_GPUI,
    dirty: false,
    os: 'linux',
    arch: 'x64',
    toolchain: 'moon 0.1.20261207',
    profile: 'x11-egl',
    dependencies: {},
    artifacts: [],
    checks: [
      { id: 'gpui.window.lifecycle', status: 'PASS', detail: 'ok', evidence: 'x11.log' },
    ],
    metrics: {},
  }
  const v = validateIntegrationEvidence(gpui318Old)
  assert.equal(v.ok, false)
  assert.ok(v.errors.some(e => e.includes('measured')))
  assert.ok(v.errors.some(e => e.includes('toolchain')))

  assert.throws(() => buildIntegrationEvidence({
    repository: 'f4ah6o/emoon',
    sourceSha: SHA_EMOON,
    dirty: false,
    os: 'linux',
    arch: 'x64',
    toolchain: { moon: '0.1.20261207' },
    profile: 'config-b',
  }), /measured must be an explicit boolean/)

  const skipped = mapNodecuteStatusToEvidence('SKIPPED', 'not built')
  assert.equal(skipped.status, 'SKIP')
  assert.ok(skipped.detail.includes('[nodecute:SKIPPED]'))
  const excluded = mapNodecuteStatusToEvidence('EXCLUDED', 'disabled by profile')
  assert.equal(excluded.status, 'SKIP')
  assert.ok(excluded.detail.includes('[nodecute:EXCLUDED]'))
})

test('evaluateAdoptionEvidence passes 4-repo Config B (normal & reverse order) and single-mutation negative tests fail for exact reasons', () => {
  const b = makeValid4RepoBundle()
  const baseArgs = () => ({
    os: 'linux',
    arch: 'x64',
    config: 'B',
    expectedRevisions: { ...b.expectedRevisions },
    expectedProfiles: { ...b.expectedProfiles },
    expectedArtifacts: {
      'f4ah6o/nodecute': { ...b.expectedArtifacts['f4ah6o/nodecute'] },
      'f4ah6o/emoon': { ...b.expectedArtifacts['f4ah6o/emoon'] },
      'f4ah6o/node.mbt': { ...b.expectedArtifacts['f4ah6o/node.mbt'] },
    },
    expectedHelperSha256: HASH_HELPER,
    expectedHelperBytes: 100,
    documents: [b.nodeDoc, b.gpuiDoc, b.nodecuteDoc, b.emoonDoc],
  })

  // 1. Valid 4-repo bundle (forward & reverse order)
  assert.equal(evaluateAdoptionEvidence(baseArgs()).ok, true)
  const rev = baseArgs()
  rev.documents = [...rev.documents].reverse()
  assert.equal(evaluateAdoptionEvidence(rev).ok, true)

  // 2. Single-repo spoofing: emoon claims all 8 IDs -> MUST reject owner mismatch
  const spoofArgs = baseArgs()
  spoofArgs.documents = [{
    ...b.emoonDoc,
    checks: [
      ...b.emoonDoc.checks,
      ...b.nodeDoc.checks,
      ...b.gpuiDoc.checks,
      ...b.nodecuteDoc.checks,
    ],
  }]
  const spoofRes = evaluateAdoptionEvidence(spoofArgs)
  assert.equal(spoofRes.ok, false)
  assert.ok(spoofRes.errors.some(e => e.includes('must be issued by')))

  // 3. Duplicate check ID (FAIL then PASS in same doc) -> MUST reject (no Map overwrite)
  const dupArgs = baseArgs()
  dupArgs.documents = [
    b.nodeDoc,
    b.gpuiDoc,
    b.nodecuteDoc,
    {
      ...b.emoonDoc,
      checks: [
        { id: 'emoon.d05', status: 'FAIL', detail: 'failed first', evidence: 'd05.log' },
        { id: 'emoon.d05', status: 'PASS', detail: 'overwritten?', evidence: 'd05.log' },
        { id: 'emoon.child.exit', status: 'PASS', detail: 'ok', evidence: 'd05.log' },
      ],
    },
  ]
  const dupRes = evaluateAdoptionEvidence(dupArgs)
  assert.equal(dupRes.ok, false)
  assert.ok(dupRes.errors.some(e => e.includes("duplicate check id 'emoon.d05'")))

  // 4. Mixing Config A emoon profile into Config B -> MUST reject profile mismatch
  const mixArgs = baseArgs()
  mixArgs.documents = [
    b.nodeDoc,
    b.gpuiDoc,
    b.nodecuteDoc,
    { ...b.emoonDoc, profile: 'config-a' },
  ]
  const mixRes = evaluateAdoptionEvidence(mixArgs)
  assert.equal(mixRes.ok, false)
  assert.ok(mixRes.errors.some(e => e.includes('profile mismatch')))

  // 5. Extra unexpected issuer -> MUST reject
  const extraArgs = baseArgs()
  extraArgs.documents = [
    ...extraArgs.documents,
    buildIntegrationEvidence({
      repository: 'other/rogue',
      sourceSha: 'e'.repeat(40),
      dirty: false,
      measured: true,
      os: 'linux',
      arch: 'x64',
      toolchain: { node: 'v24.24.0' },
      profile: 'rogue',
      artifacts: [],
      checks: [],
    }),
  ]
  const extraRes = evaluateAdoptionEvidence(extraArgs)
  assert.equal(extraRes.ok, false)
  assert.ok(extraRes.errors.some(e => e.includes("unexpected issuer 'other/rogue'")))

  // 6. Missing expectedRevisions entry -> MUST reject
  const noRevArgs = baseArgs()
  delete noRevArgs.expectedRevisions['f4ah6o/nodecute']
  const noRevRes = evaluateAdoptionEvidence(noRevArgs)
  assert.equal(noRevRes.ok, false)
  assert.ok(noRevRes.errors.some(e => e.includes("expectedRevisions['f4ah6o/nodecute']")))

  // 7. Missing expectedHelperSha256 in Config B -> MUST reject
  const noHashArgs = baseArgs()
  noHashArgs.expectedHelperSha256 = ''
  const noHashRes = evaluateAdoptionEvidence(noHashArgs)
  assert.equal(noHashRes.ok, false)
  assert.ok(noHashRes.errors.some(e => e.includes('expectedHelperSha256')))

  // 8. Sample (measured: false) -> MUST reject
  const sampleArgs = baseArgs()
  sampleArgs.documents = [b.nodeDoc, b.gpuiDoc, b.nodecuteDoc, { ...b.emoonDoc, measured: false }]
  const sampleRes = evaluateAdoptionEvidence(sampleArgs)
  assert.equal(sampleRes.ok, false)
  assert.ok(sampleRes.errors.some(e => e.includes('non-measured/sample')))

  // 9. Dirty working tree (even with valid diffDigest) -> MUST reject for adoption
  const dirtyArgs = baseArgs()
  dirtyArgs.documents = [
    b.nodeDoc,
    b.gpuiDoc,
    b.nodecuteDoc,
    { ...b.emoonDoc, dirty: true, diffDigest: 'f'.repeat(64) },
  ]
  const dirtyRes = evaluateAdoptionEvidence(dirtyArgs)
  assert.equal(dirtyRes.ok, false)
  assert.ok(dirtyRes.errors.some(e => e.includes('dirty working tree')))

  // 10. Clean Config A bundle (3 repos, no node.mbt dependency/artifact, pinned SDK) passes cleanly
  const cleanEmoonA = {
    ...b.emoonDoc,
    profile: 'config-a',
    dependencies: { nodecute: SHA_NODECUTE, gpui: SHA_GPUI },
    artifacts: [
      { name: 'dist/dsh', sha256: HASH_EMOON, bytes: 200 },
      { name: 'lib/libnode.a', sha256: HASH_LIBNODE, bytes: 500 },
      { name: 'sdk-manifest.json', sha256: HASH_SDK, bytes: 50 },
    ],
  }
  const configAArgs = {
    os: 'linux',
    arch: 'x64',
    config: 'A',
    expectedRevisions: {
      'f4ah6o/emoon': SHA_EMOON,
      'gpui-mbt/gpui.mbt': SHA_GPUI,
      'f4ah6o/nodecute': SHA_NODECUTE,
    },
    expectedProfiles: {
      'f4ah6o/emoon': 'config-a',
      'gpui-mbt/gpui.mbt': 'x11-egl',
      'f4ah6o/nodecute': 'cute-emoon',
    },
    expectedArtifacts: {
      'f4ah6o/nodecute': {
        'lib/libnode.a': { sha256: HASH_LIBNODE, bytes: 500 },
        'sdk-manifest.json': { sha256: HASH_SDK, bytes: 50 },
      },
      'f4ah6o/emoon': {
        'dist/dsh': { sha256: HASH_EMOON, bytes: 200 },
        'lib/libnode.a': { sha256: HASH_LIBNODE, bytes: 500 },
        'sdk-manifest.json': { sha256: HASH_SDK, bytes: 50 },
      },
    },
    documents: [b.gpuiDoc, b.nodecuteDoc, cleanEmoonA],
  }
  const configARes = evaluateAdoptionEvidence(configAArgs)
  assert.equal(configARes.ok, true, configARes.errors.join('; '))

  // 11. Config A contaminated with node.mbt dependency or helper artifact -> MUST reject
  const taintedConfigA = evaluateAdoptionEvidence({
    ...configAArgs,
    documents: [b.gpuiDoc, b.nodecuteDoc, { ...b.emoonDoc, profile: 'config-a' }],
  })
  assert.equal(taintedConfigA.ok, false)
  assert.ok(taintedConfigA.errors.some(e => e.includes('Config A must not declare node.mbt')))
  assert.ok(taintedConfigA.errors.some(e => e.includes('Config A must not include node-mbt helper')))

  // 12. BuildPlan with replaced_modules forces nodecute.modules.diff even if caller sets usesReplacedModules=false
  const reqsFromPlan = getAdoptionRequirements({
    config: 'A',
    usesNodecute: true,
    usesReplacedModules: false,
    buildPlan: { replaced_modules: ['path', 'string_decoder'] },
  })
  assert.ok(reqsFromPlan.checkIds.includes('nodecute.modules.diff'))
  const missingDiffRes = evaluateAdoptionEvidence({
    ...configAArgs,
    buildPlan: { replaced_modules: ['path', 'string_decoder'] },
  })
  assert.equal(missingDiffRes.ok, false)
  assert.ok(missingDiffRes.missingChecks.includes('nodecute.modules.diff'))

  // 13. Malformed inputs return structured failure without throwing
  const malformedRes = evaluateAdoptionEvidence({
    os: 'linux',
    arch: 'x64',
    config: 'B',
    expectedRevisions: null,
    expectedProfiles: null,
    documents: [null, 'bad-entry', 42],
  })
  assert.equal(malformedRes.ok, false)
  assert.ok(malformedRes.errors.some(e => e.includes('documents[0]: must be a plain object')))
})

// R3 Appendix: 9 adoption counterexample tests (1 control + 8 strict mutations)
function r3Bundle() {
  const b = makeValid4RepoBundle()
  return {
    os: 'linux',
    arch: 'x64',
    config: 'B',
    usesNodecute: true,
    usesReplacedModules: false,
    expectedRevisions: b.expectedRevisions,
    expectedProfiles: b.expectedProfiles,
    expectedArtifacts: b.expectedArtifacts,
    expectedHelperSha256: HASH_HELPER,
    expectedHelperBytes: 100,
    documents: [b.nodeDoc, b.gpuiDoc, b.nodecuteDoc, b.emoonDoc],
  }
}

test('R3 control: matched metadata accepted', () => {
  const res = evaluateAdoptionEvidence(r3Bundle())
  assert.equal(res.ok, true, res.errors.join('; '))
})

for (const [label, mutate, expectedErrorPart] of [
  ['stale dependency pin', x => { x.documents[3].dependencies.nodecute = '9'.repeat(40) }, 'stale dependency pin'],
  ['null evidence on a required PASS', x => { x.documents[1].checks[0].evidence = null }, 'missing/empty evidence reference'],
  ['same helper digest but conflicting length', x => { x.documents[3].artifacts[1].bytes++ }, 'bytes mismatch'],
  ['two conflicting helper paths', x => {
    x.documents[3].artifacts.push({ name: 'resources/node-mbt', sha256: '9'.repeat(64), bytes: 99 })
  }, 'multiple conflicting node-mbt helper artifacts'],
  ['no expected libnode hash in the adoption manifest', x => { delete x.expectedArtifacts }, "expectedArtifacts['f4ah6o/nodecute']"],
  ['empty SDK artifacts without external pins', x => {
    delete x.expectedArtifacts
    x.documents[2].artifacts = []
  }, 'artifacts must not be empty'],
  ['control: wrong expected revision', x => { x.expectedRevisions['f4ah6o/emoon'] = '9'.repeat(40) }, 'stale sourceSha'],
  ['control: failed check', x => { x.documents[0].checks[0].status = 'FAIL' }, 'non-passing required checks'],
]) {
  test('R3 reject: ' + label, () => {
    const x = r3Bundle()
    assert.equal(evaluateAdoptionEvidence(x).ok, true)
    mutate(x)
    const res = evaluateAdoptionEvidence(x)
    assert.equal(res.ok, false)
    assert.ok(
      res.errors.some(e => e.includes(expectedErrorPart)),
      `expected error containing '${expectedErrorPart}', got: ${res.errors.join('; ')}`,
    )
  })
}

// R4 negative counterexamples: canonical moonbit_replacements, mandatory gpui pin,
// consumer SDK artifact presence, diagnostic-only producer rejection, and helper on-disk checks.
for (const [label, mutate, expectedErrorPart] of [
  ['R4a: buildPlan.moonbit_replacements requires nodecute.modules.diff', x => {
    x.buildPlan = { moonbit_replacements: [{ module: 'querystring', upstream_path: 'lib/querystring.js' }] }
  }, 'nodecute.modules.diff'],
  ['R4a-conflict: conflicting moonbit_replacements and legacy replaced_modules', x => {
    x.buildPlan = { moonbit_replacements: [{ module: 'querystring' }], replaced_modules: ['string_decoder'] }
  }, 'conflicting moonbit_replacements'],
  ['R4a-downgrade: usesNodecute=false conflicts with moonbit_replacements', x => {
    x.usesNodecute = false
    x.buildPlan = { moonbit_replacements: [{ module: 'querystring' }] }
  }, 'conflicts with non-empty buildPlan replacements'],
  ['R4a-digest: buildPlanSha256 mismatch rejected', x => {
    x.expectedBuildPlanSha256 = 'a'.repeat(64)
    x.documents[3].metrics.buildPlanSha256 = 'b'.repeat(64)
  }, 'buildPlanSha256 mismatch'],
  ['R4b: missing dependencies.gpui in f4ah6o/emoon', x => {
    delete x.documents[3].dependencies.gpui
  }, "missing required dependency pin 'gpui'"],
  ['R4c: missing SDK artifact in consumer f4ah6o/emoon', x => {
    delete x.expectedArtifacts['f4ah6o/emoon']['lib/libnode.a']
    x.documents[3].artifacts = x.documents[3].artifacts.filter(a => a.name !== 'lib/libnode.a')
  }, "missing required SDK artifact 'lib/libnode.a'"],
  ['R4d-flag: diagnostic-only producer (adoptionAllowed=false)', x => {
    x.documents[0].metrics.adoptionAllowed = false
  }, 'diagnostic-only evidence'],
  ['R4d-class: diagnostic-only producer (classification=diagnostic-only)', x => {
    x.documents[0].metrics.classification = 'diagnostic-only'
  }, 'diagnostic-only evidence'],
  ['R4d-emoon: source-rebuilt Config B helper marked diagnostic-only is not adoption evidence', x => {
    x.documents[3].metrics = {
      ...x.documents[3].metrics,
      nodeMbtHelperSource: 'source-rebuild',
      classification: 'diagnostic-only',
      adoptionAllowed: false,
    }
  }, 'diagnostic-only evidence'],
]) {
  test('R4 reject: ' + label, () => {
    const x = r3Bundle()
    assert.equal(evaluateAdoptionEvidence(x).ok, true)
    mutate(x)
    const res = evaluateAdoptionEvidence(x)
    assert.equal(res.ok, false)
    assert.ok(
      res.errors.some(e => e.includes(expectedErrorPart)),
      `expected error containing '${expectedErrorPart}', got: ${res.errors.join('; ')}`,
    )
  })
}

test('R4e: requireArtifactFiles=true requires on-disk helper files for both node.mbt and emoon even when not in expectedArtifacts', () => {
  const dir = mkdtempSync(join(tmpdir(), 'emoon-ev-r4e-'))
  try {
    const helperPath = join(dir, 'node-mbt')
    const libnodePath = join(dir, 'libnode.a')
    writeFileSync(helperPath, 'helper-bytes-r4e')
    writeFileSync(libnodePath, 'libnode-bytes-r4e')
    const helperArt = describeArtifactFile(helperPath, 'node-mbt')
    const libArt = describeArtifactFile(libnodePath, 'lib/libnode.a')

    const b = makeValid4RepoBundle()
    b.nodeDoc.artifacts = [helperArt]
    b.nodecuteDoc.artifacts = [libArt]
    b.emoonDoc.artifacts = [
      { name: 'dist/dsh', sha256: HASH_EMOON, bytes: 200 },
      helperArt,
      libArt,
    ]
    // Intentionally omit 'f4ah6o/node.mbt' and 'node-mbt' from expectedArtifacts
    const manifestOnlySdk = {
      'f4ah6o/nodecute': { 'lib/libnode.a': libArt.sha256 },
      'f4ah6o/emoon': { 'lib/libnode.a': libArt.sha256 },
    }
    const missingHelperFiles = evaluateAdoptionEvidence({
      os: 'linux',
      arch: 'x64',
      config: 'B',
      expectedRevisions: b.expectedRevisions,
      expectedProfiles: b.expectedProfiles,
      expectedArtifacts: manifestOnlySdk,
      expectedHelperSha256: helperArt.sha256,
      requireArtifactFiles: true,
      artifactFiles: {
        'f4ah6o/nodecute': { 'lib/libnode.a': libnodePath },
        'f4ah6o/emoon': { 'lib/libnode.a': libnodePath },
      },
      documents: [b.nodeDoc, b.gpuiDoc, b.nodecuteDoc, b.emoonDoc],
    })
    assert.equal(missingHelperFiles.ok, false)
    assert.ok(missingHelperFiles.errors.some(e => e.includes('f4ah6o/node.mbt: requireArtifactFiles=true')))
    assert.ok(missingHelperFiles.errors.some(e => e.includes('f4ah6o/emoon: requireArtifactFiles=true')))
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('integration_evidence CLI evaluates manifest and returns 0 on pass / 1 on failure', () => {
  const dir = mkdtempSync(join(tmpdir(), 'emoon-ev-cli-'))
  try {
    const b = makeValid4RepoBundle()
    const files = {
      node: join(dir, 'node.json'),
      gpui: join(dir, 'gpui.json'),
      nodecute: join(dir, 'nodecute.json'),
      emoon: join(dir, 'emoon.json'),
      manifest: join(dir, 'manifest.json'),
    }
    writeFileSync(files.node, JSON.stringify(b.nodeDoc))
    writeFileSync(files.gpui, JSON.stringify(b.gpuiDoc))
    writeFileSync(files.nodecute, JSON.stringify(b.nodecuteDoc))
    writeFileSync(files.emoon, JSON.stringify(b.emoonDoc))
    writeFileSync(files.manifest, JSON.stringify({
      os: 'linux',
      arch: 'x64',
      config: 'B',
      usesNodecute: true,
      usesReplacedModules: false,
      expectedRevisions: b.expectedRevisions,
      expectedProfiles: b.expectedProfiles,
      expectedArtifacts: b.expectedArtifacts,
      expectedHelperSha256: HASH_HELPER,
      expectedHelperBytes: 100,
    }))

    const cli = resolve('scripts/integration_evidence.mjs')
    const ok = spawnSync(process.execPath, [
      cli, 'evaluate', '--manifest', files.manifest,
      '--evidence', files.node, '--evidence', files.gpui,
      '--evidence', files.nodecute, '--evidence', files.emoon,
    ], { encoding: 'utf8' })
    assert.equal(ok.status, 0, ok.stdout + ok.stderr)
    assert.equal(JSON.parse(ok.stdout).ok, true)

    // Missing nodecute evidence -> exit 1
    const fail = spawnSync(process.execPath, [
      cli, 'evaluate', '--manifest', files.manifest,
      '--evidence', files.node, '--evidence', files.gpui, '--evidence', files.emoon,
    ], { encoding: 'utf8' })
    assert.equal(fail.status, 1)
    assert.equal(JSON.parse(fail.stdout).ok, false)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('Neon A reject: expectedBuildPlanSha256 rejects missing buildPlan.planSha256 and missing metrics.buildPlanSha256', () => {
  const b = makeValid4RepoBundle()
  const expectedPlanSha = '9'.repeat(64)
  const res = evaluateAdoptionEvidence({
    os: 'linux',
    arch: 'x64',
    config: 'B',
    buildPlan: { usesNodecute: true, moonbit_replacements: [] },
    expectedBuildPlanSha256: expectedPlanSha,
    expectedRevisions: b.expectedRevisions,
    expectedProfiles: b.expectedProfiles,
    expectedArtifacts: b.expectedArtifacts,
    expectedHelperSha256: HASH_HELPER,
    expectedHelperBytes: 100,
    documents: [b.nodeDoc, b.gpuiDoc, b.nodecuteDoc, b.emoonDoc],
  })
  assert.equal(res.ok, false)
  assert.ok(res.errors.some(e => e.includes('buildPlan.planSha256 missing')), res.errors.join('; '))
  assert.ok(res.errors.some(e => e.includes('f4ah6o/nodecute: missing or invalid metrics.buildPlanSha256')), res.errors.join('; '))
  assert.ok(res.errors.some(e => e.includes('f4ah6o/emoon: missing or invalid metrics.buildPlanSha256')), res.errors.join('; '))

  // Matching hashes on buildPlan and both repos -> PASS
  b.nodecuteDoc.metrics.buildPlanSha256 = expectedPlanSha
  b.emoonDoc.metrics.buildPlanSha256 = expectedPlanSha
  const okRes = evaluateAdoptionEvidence({
    os: 'linux',
    arch: 'x64',
    config: 'B',
    buildPlan: { usesNodecute: true, moonbit_replacements: [], planSha256: expectedPlanSha },
    expectedBuildPlanSha256: expectedPlanSha,
    expectedRevisions: b.expectedRevisions,
    expectedProfiles: b.expectedProfiles,
    expectedArtifacts: b.expectedArtifacts,
    expectedHelperSha256: HASH_HELPER,
    expectedHelperBytes: 100,
    documents: [b.nodeDoc, b.gpuiDoc, b.nodecuteDoc, b.emoonDoc],
  })
  assert.equal(okRes.ok, true, okRes.errors.join('; '))
})

test('Neon A reject: all-zero SHAs and nodecute metrics.fail > 0 are rejected', () => {
  const b = makeValid4RepoBundle()
  const zeroDoc = structuredClone(b.emoonDoc)
  zeroDoc.sourceSha = '0'.repeat(40)
  const vZero = validateIntegrationEvidence(zeroDoc)
  assert.equal(vZero.ok, false)
  assert.ok(vZero.errors.some(e => e.includes('non-zero 40-char')), vZero.errors.join('; '))

  const zeroArtDoc = structuredClone(b.emoonDoc)
  zeroArtDoc.artifacts[0].sha256 = '0'.repeat(64)
  const vZeroArt = validateIntegrationEvidence(zeroArtDoc)
  assert.equal(vZeroArt.ok, false)
  assert.ok(vZeroArt.errors.some(e => e.includes('non-zero 64-char')), vZeroArt.errors.join('; '))

  b.nodecuteDoc.metrics.fail = 1
  const failRes = evaluateAdoptionEvidence({
    os: 'linux',
    arch: 'x64',
    config: 'B',
    expectedRevisions: b.expectedRevisions,
    expectedProfiles: b.expectedProfiles,
    expectedArtifacts: b.expectedArtifacts,
    expectedHelperSha256: HASH_HELPER,
    expectedHelperBytes: 100,
    documents: [b.nodeDoc, b.gpuiDoc, b.nodecuteDoc, b.emoonDoc],
  })
  assert.equal(failRes.ok, false)
  assert.ok(failRes.errors.some(e => e.includes('metrics.fail=1 > 0')), failRes.errors.join('; '))
})

test('Neon A2: dist/dsh required deliverable enforcement (control, unpinned, missing, duplicate, size mismatch, missing path, cross-config)', () => {
  const dir = mkdtempSync(join(tmpdir(), 'emoon-dsh-req-'))
  try {
    const dshPath = join(dir, 'dsh')
    const libPath = join(dir, 'libnode.a')
    const sdkManifestPath = join(dir, 'sdk-manifest.json')
    const helperPath = join(dir, 'node-mbt')
    writeFileSync(dshPath, 'packed-dsh-v1')
    writeFileSync(libPath, 'libnode-v1')
    writeFileSync(sdkManifestPath, '{"schemaVersion":1}\n')
    writeFileSync(helperPath, 'helper-v1')
    const dshArt = describeArtifactFile(dshPath, 'dist/dsh')
    const libArt = describeArtifactFile(libPath, 'lib/libnode.a')
    const sdkArt = describeArtifactFile(sdkManifestPath, 'sdk-manifest.json')
    const helperArt = describeArtifactFile(helperPath, 'node-mbt')

    const makeCase = config => {
      const b = makeValid4RepoBundle()
      b.nodecuteDoc.artifacts = [libArt, sdkArt]
      b.nodeDoc.artifacts = [helperArt]
      b.emoonDoc.profile = config === 'B' ? 'config-b' : 'config-a'
      b.emoonDoc.dependencies = config === 'B'
        ? { nodecute: SHA_NODECUTE, gpui: SHA_GPUI, nodeMbt: SHA_NODE }
        : { nodecute: SHA_NODECUTE, gpui: SHA_GPUI }
      b.emoonDoc.artifacts = config === 'B'
        ? [dshArt, libArt, sdkArt, helperArt]
        : [dshArt, libArt, sdkArt]
      const expectedArtifacts = {
        'f4ah6o/nodecute': {
          'lib/libnode.a': { sha256: libArt.sha256, bytes: libArt.bytes },
          'sdk-manifest.json': { sha256: sdkArt.sha256, bytes: sdkArt.bytes },
        },
        'f4ah6o/emoon': {
          'dist/dsh': { sha256: dshArt.sha256, bytes: dshArt.bytes },
          'lib/libnode.a': { sha256: libArt.sha256, bytes: libArt.bytes },
          'sdk-manifest.json': { sha256: sdkArt.sha256, bytes: sdkArt.bytes },
          ...(config === 'B' ? { 'node-mbt': { sha256: helperArt.sha256, bytes: helperArt.bytes } } : {}),
        },
        ...(config === 'B' ? { 'f4ah6o/node.mbt': { 'node-mbt': { sha256: helperArt.sha256, bytes: helperArt.bytes } } } : {}),
      }
      const artifactFiles = {
        'f4ah6o/nodecute': { 'lib/libnode.a': libPath, 'sdk-manifest.json': sdkManifestPath },
        ...(config === 'B' ? { 'f4ah6o/node.mbt': { 'node-mbt': helperPath } } : {}),
        'f4ah6o/emoon': {
          'dist/dsh': dshPath,
          'lib/libnode.a': libPath,
          'sdk-manifest.json': sdkManifestPath,
          ...(config === 'B' ? { 'node-mbt': helperPath } : {}),
        },
      }
      const expectedRevisions = {
        'f4ah6o/emoon': SHA_EMOON,
        'gpui-mbt/gpui.mbt': SHA_GPUI,
        'f4ah6o/nodecute': SHA_NODECUTE,
        ...(config === 'B' ? { 'f4ah6o/node.mbt': SHA_NODE } : {}),
      }
      const expectedProfiles = {
        'f4ah6o/emoon': b.emoonDoc.profile,
        'gpui-mbt/gpui.mbt': 'x11-egl',
        'f4ah6o/nodecute': 'cute-emoon',
        ...(config === 'B' ? { 'f4ah6o/node.mbt': 'dsh-host-release' } : {}),
      }
      return {
        os: 'linux',
        arch: 'x64',
        config,
        expectedRevisions,
        expectedProfiles,
        expectedArtifacts,
        artifactFiles,
        requireArtifactFiles: true,
        ...(config === 'B' ? { expectedHelperSha256: helperArt.sha256, expectedHelperBytes: helperArt.bytes } : {}),
        documents: config === 'B'
          ? [b.nodeDoc, b.gpuiDoc, b.nodecuteDoc, b.emoonDoc]
          : [b.gpuiDoc, b.nodecuteDoc, b.emoonDoc],
      }
    }

    for (const cfg of ['A', 'B']) {
      // control passes
      const ok = evaluateAdoptionEvidence(makeCase(cfg))
      assert.equal(ok.ok, true, ok.errors.join('; '))

      // unpinned dist/dsh + missing file rejected specifically for dist/dsh
      const unpinned = makeCase(cfg)
      delete unpinned.expectedArtifacts['f4ah6o/emoon']['dist/dsh']
      delete unpinned.artifactFiles['f4ah6o/emoon']['dist/dsh']
      const rUnpinned = evaluateAdoptionEvidence(unpinned)
      assert.equal(rUnpinned.ok, false)
      assert.ok(rUnpinned.errors.some(e => e.includes("expectedArtifacts['f4ah6o/emoon']['dist/dsh']")), rUnpinned.errors.join('; '))
      assert.ok(rUnpinned.errors.some(e => e.includes("no on-disk file path provided for 'dist/dsh'")), rUnpinned.errors.join('; '))

      // duplicate dist/dsh records (normalized collision)
      const dup = makeCase(cfg)
      const emoonDoc = dup.documents.find(d => d.repository === 'f4ah6o/emoon')
      emoonDoc.artifacts.push({ ...dshArt, name: './dist/dsh' })
      const rDup = evaluateAdoptionEvidence(dup)
      assert.equal(rDup.ok, false)
      assert.ok(rDup.errors.some(e => e.includes("duplicate artifact name './dist/dsh'")), rDup.errors.join('; '))

      // expected bytes mismatch
      const badBytes = makeCase(cfg)
      badBytes.expectedArtifacts['f4ah6o/emoon']['dist/dsh'].bytes = dshArt.bytes + 1
      const rBytes = evaluateAdoptionEvidence(badBytes)
      assert.equal(rBytes.ok, false)
      assert.ok(rBytes.errors.some(e => e.includes('bytes mismatch')), rBytes.errors.join('; '))

      // missing on-disk path even when pinned
      const noPath = makeCase(cfg)
      delete noPath.artifactFiles['f4ah6o/emoon']['dist/dsh']
      const rNoPath = evaluateAdoptionEvidence(noPath)
      assert.equal(rNoPath.ok, false)
      assert.ok(rNoPath.errors.some(e => e.includes("no on-disk file path provided for 'dist/dsh'")), rNoPath.errors.join('; '))
    }

    // Cross-config mixup: Config A carrying Config B dist/dsh + helper rejected
    const crossA = makeCase('A')
    crossA.documents.find(d => d.repository === 'f4ah6o/emoon').artifacts.push(helperArt)
    const rCrossA = evaluateAdoptionEvidence(crossA)
    assert.equal(rCrossA.ok, false)
    assert.ok(rCrossA.errors.some(e => e.includes('Config A must not include node-mbt helper')), rCrossA.errors.join('; '))
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('Neon A2: evaluateD05Summary rejects missing/corrupt/contradicting summaries and incomplete childExit proofs', () => {
  const validSummary = () => ({
    engine: 'emoon-packed',
    ok: true,
    failedStage: null,
    childExitOk: true,
    childExit: {
      initial: {
        ok: true,
        parentPid: 101,
        parentExitCode: 0,
        parentSignal: null,
        liveDescendants: 0,
        expectedHostPid: 201,
        hostChildExit: { pid: 201, ppid: 101, exitCode: 0, signal: null, shutdownComplete: true },
      },
      restart: {
        ok: true,
        parentPid: 102,
        parentExitCode: 0,
        parentSignal: null,
        liveDescendants: 0,
        expectedHostPid: 202,
        hostChildExit: { pid: 202, ppid: 102, exitCode: 0, signal: null, shutdownComplete: true },
      },
    },
  })

  // Control: valid summary + success step
  const ok = evaluateD05Summary({ exists: true, jsonText: JSON.stringify(validSummary()), d05Outcome: 'success', hostRuntime: 'libnode' })
  assert.equal(ok.ok, true, ok.errors.join('; '))
  assert.equal(ok.d05Status, 'PASS')
  assert.equal(ok.childExitStatus, 'PASS')

  // Missing JSON when step reported success -> FAIL
  const missingOnSuccess = evaluateD05Summary({ exists: false, d05Outcome: 'success', hostRuntime: 'libnode' })
  assert.equal(missingOnSuccess.ok, false)
  assert.equal(missingOnSuccess.d05Status, 'FAIL')
  assert.equal(missingOnSuccess.childExitStatus, 'FAIL')

  // Missing JSON when step skipped -> NOT_RUN
  const skipped = evaluateD05Summary({ exists: false, d05Outcome: 'skipped', hostRuntime: 'libnode' })
  assert.equal(skipped.d05Status, 'NOT_RUN')
  assert.equal(skipped.childExitStatus, 'NOT_RUN')

  // Corrupt JSON -> FAIL
  const corrupt = evaluateD05Summary({ exists: true, jsonText: '{not-json', d05Outcome: 'success', hostRuntime: 'libnode' })
  assert.equal(corrupt.ok, false)
  assert.equal(corrupt.d05Status, 'FAIL')

  // Step outcome contradiction -> FAIL
  const contra = evaluateD05Summary({ exists: true, jsonText: JSON.stringify(validSummary()), d05Outcome: 'failure', hostRuntime: 'libnode' })
  assert.equal(contra.ok, false)
  assert.equal(contra.outcomeContradiction, true)

  // childExitOk=true without restart proof -> FAIL
  const noRestart = validSummary()
  noRestart.childExit.restart = null
  const rNoRestart = evaluateD05Summary({ exists: true, jsonText: JSON.stringify(noRestart), d05Outcome: 'success', hostRuntime: 'libnode' })
  assert.equal(rNoRestart.ok, false)
  assert.equal(rNoRestart.childExitStatus, 'FAIL')
  assert.ok(rNoRestart.errors.some(e => e.includes('childExit.restart')), rNoRestart.errors.join('; '))

  // shutdownComplete=false -> FAIL
  const noShutdown = validSummary()
  noShutdown.childExit.initial.hostChildExit.shutdownComplete = false
  const rNoShut = evaluateD05Summary({ exists: true, jsonText: JSON.stringify(noShutdown), d05Outcome: 'success', hostRuntime: 'libnode' })
  assert.equal(rNoShut.ok, false)
  assert.ok(rNoShut.errors.some(e => e.includes('shutdown-complete')), rNoShut.errors.join('; '))

  // Reused host PID on restart -> FAIL
  const reusedHost = validSummary()
  reusedHost.childExit.restart.expectedHostPid = 201
  reusedHost.childExit.restart.hostChildExit.pid = 201
  const rReusedHost = evaluateD05Summary({ exists: true, jsonText: JSON.stringify(reusedHost), d05Outcome: 'success', hostRuntime: 'libnode' })
  assert.equal(rReusedHost.ok, false)
  assert.ok(rReusedHost.errors.some(e => e.includes('reused previous quit host PID')), rReusedHost.errors.join('; '))

  // Reused parent PID on restart -> FAIL
  const reusedParent = validSummary()
  reusedParent.childExit.restart.parentPid = 101
  reusedParent.childExit.restart.hostChildExit.ppid = 101
  const rReusedParent = evaluateD05Summary({ exists: true, jsonText: JSON.stringify(reusedParent), d05Outcome: 'success', hostRuntime: 'libnode' })
  assert.equal(rReusedParent.ok, false)
  assert.ok(rReusedParent.errors.some(e => e.includes('reused initial parentPid')), rReusedParent.errors.join('; '))
})

test('Neon A integration: independent Config A/B rejection of A+B mix, cross-config dist/dsh swap, symlink files, and CLI --artifact-file bindings', async () => {
  const { symlinkSync } = await import('node:fs')
  const { collectGitState } = await import('./integration_evidence.mjs')
  const dir = mkdtempSync(join(tmpdir(), 'emoon-int-neg-'))
  try {
    const dshAPath = join(dir, 'dsh-a')
    const dshBPath = join(dir, 'dsh-b')
    const dshLinkPath = join(dir, 'dsh-link')
    const libPath = join(dir, 'libnode.a')
    const sdkManifestPath = join(dir, 'sdk-manifest.json')
    const helperPath = join(dir, 'node-mbt')
    writeFileSync(dshAPath, 'config-a-binary-bytes')
    writeFileSync(dshBPath, 'config-b-binary-bytes-with-host')
    symlinkSync(dshAPath, dshLinkPath)
    writeFileSync(libPath, 'libnode-archive-bytes')
    writeFileSync(sdkManifestPath, '{"schemaVersion":1}\n')
    writeFileSync(helperPath, 'node-mbt-helper-bytes')

    const dshAArt = describeArtifactFile(dshAPath, 'dist/dsh')
    const dshBArt = describeArtifactFile(dshBPath, 'dist/dsh')
    const libArt = describeArtifactFile(libPath, 'lib/libnode.a')
    const sdkArt = describeArtifactFile(sdkManifestPath, 'sdk-manifest.json')
    const helperArt = describeArtifactFile(helperPath, 'node-mbt')

    const base = makeValid4RepoBundle()
    base.nodecuteDoc.artifacts = [libArt, sdkArt]
    base.nodeDoc.artifacts = [helperArt]
    const emoonA = {
      ...base.emoonDoc,
      profile: 'config-a',
      dependencies: { nodecute: SHA_NODECUTE, gpui: SHA_GPUI },
      artifacts: [dshAArt, libArt, sdkArt],
    }
    const emoonB = {
      ...base.emoonDoc,
      profile: 'config-b',
      dependencies: { nodecute: SHA_NODECUTE, gpui: SHA_GPUI, nodeMbt: SHA_NODE },
      artifacts: [dshBArt, libArt, sdkArt, helperArt],
    }

    const manifestA = {
      os: 'linux',
      arch: 'x64',
      config: 'A',
      usesNodecute: true,
      usesReplacedModules: false,
      expectedRevisions: {
        'f4ah6o/emoon': SHA_EMOON,
        'gpui-mbt/gpui.mbt': SHA_GPUI,
        'f4ah6o/nodecute': SHA_NODECUTE,
      },
      expectedProfiles: {
        'f4ah6o/emoon': 'config-a',
        'gpui-mbt/gpui.mbt': 'x11-egl',
        'f4ah6o/nodecute': 'cute-emoon',
      },
      expectedArtifacts: {
        'f4ah6o/nodecute': {
          'lib/libnode.a': { sha256: libArt.sha256, bytes: libArt.bytes },
          'sdk-manifest.json': { sha256: sdkArt.sha256, bytes: sdkArt.bytes },
        },
        'f4ah6o/emoon': {
          'dist/dsh': { sha256: dshAArt.sha256, bytes: dshAArt.bytes },
          'lib/libnode.a': { sha256: libArt.sha256, bytes: libArt.bytes },
          'sdk-manifest.json': { sha256: sdkArt.sha256, bytes: sdkArt.bytes },
        },
      },
    }

    // 1. Passing both Config A and Config B emoon evidence into one evaluate call -> duplicate repo rejected
    const mixRes = evaluateAdoptionEvidence({
      ...manifestA,
      requireArtifactFiles: true,
      artifactFiles: {
        'f4ah6o/nodecute': { 'lib/libnode.a': libPath, 'sdk-manifest.json': sdkManifestPath },
        'f4ah6o/emoon': { 'dist/dsh': dshAPath, 'lib/libnode.a': libPath, 'sdk-manifest.json': sdkManifestPath },
      },
      documents: [base.gpuiDoc, base.nodecuteDoc, emoonA, emoonB],
    })
    assert.equal(mixRes.ok, false)
    assert.ok(mixRes.errors.some(e => e.includes("duplicate evidence document for repository 'f4ah6o/emoon'")), mixRes.errors.join('; '))

    // 2. Swapped Config B dist/dsh file supplied against Config A manifest -> rejected
    const swappedRes = evaluateAdoptionEvidence({
      ...manifestA,
      requireArtifactFiles: true,
      artifactFiles: {
        'f4ah6o/nodecute': { 'lib/libnode.a': libPath, 'sdk-manifest.json': sdkManifestPath },
        'f4ah6o/emoon': { 'dist/dsh': dshBPath, 'lib/libnode.a': libPath, 'sdk-manifest.json': sdkManifestPath },
      },
      documents: [base.gpuiDoc, base.nodecuteDoc, emoonA],
    })
    assert.equal(swappedRes.ok, false)
    assert.ok(swappedRes.errors.some(e => e.includes("artifact 'dist/dsh' on disk does not match evidence")), swappedRes.errors.join('; '))

    // 3. Symlink deliverable file supplied with requireArtifactFiles=true -> rejected
    const symRes = evaluateAdoptionEvidence({
      ...manifestA,
      requireArtifactFiles: true,
      artifactFiles: {
        'f4ah6o/nodecute': { 'lib/libnode.a': libPath, 'sdk-manifest.json': sdkManifestPath },
        'f4ah6o/emoon': { 'dist/dsh': dshLinkPath, 'lib/libnode.a': libPath, 'sdk-manifest.json': sdkManifestPath },
      },
      documents: [base.gpuiDoc, base.nodecuteDoc, emoonA],
    })
    assert.equal(symRes.ok, false)
    assert.ok(symRes.errors.some(e => e.includes('refusing symlink artifact file')), symRes.errors.join('; '))

    // 4. CLI --artifact-file happy path + duplicate/tamper/invalid rejection
    const mAPath = join(dir, 'manifest-a.json')
    const evGpui = join(dir, 'gpui.json')
    const evNc = join(dir, 'nodecute.json')
    const evEmA = join(dir, 'emoon-a.json')
    // Real non-empty check proof files for the positive baseline
    for (const proof of ['x11.log', 'readback.json', 'ime.log', 'plan.json', 'bootstrap.log', 'link.log', 'd05.log']) {
      writeFileSync(join(dir, proof), `verified:${proof}\n`)
    }
    writeFileSync(mAPath, JSON.stringify(manifestA))
    writeFileSync(evGpui, JSON.stringify(base.gpuiDoc))
    writeFileSync(evNc, JSON.stringify(base.nodecuteDoc))
    writeFileSync(evEmA, JSON.stringify(emoonA))

    const cli = resolve('scripts/integration_evidence.mjs')
    const runBoundCase = (extraArgs = []) => spawnSync(process.execPath, [
      cli, 'evaluate',
      '--manifest', mAPath,
      '--require-files',
      '--evidence', evGpui,
      '--evidence', evNc,
      '--evidence', evEmA,
      '--artifact-file', `f4ah6o/nodecute:lib/libnode.a=${libPath}`,
      '--artifact-file', `f4ah6o/nodecute:sdk-manifest.json=${sdkManifestPath}`,
      '--artifact-file', `f4ah6o/emoon:dist/dsh=${dshAPath}`,
      '--artifact-file', `f4ah6o/emoon:lib/libnode.a=${libPath}`,
      '--artifact-file', `f4ah6o/emoon:sdk-manifest.json=${sdkManifestPath}`,
      ...extraArgs,
    ], { encoding: 'utf8' })
    const okCli = runBoundCase()
    assert.equal(okCli.status, 0, okCli.stdout + okCli.stderr)
    const okParsed = JSON.parse(okCli.stdout)
    assert.equal(okParsed.ok, true)
    assert.equal(okParsed.classification, 'adoption-approved')

    // R6 regression: keep all declared binary bindings correct while mutating
    // expectedEvidenceSha256, check proof files, run IDs, config, and issuers.
    const pin = obj => sha256Buffer(Buffer.from(JSON.stringify(obj)))
    const pins = {
      'f4ah6o/emoon': pin(emoonA),
      'f4ah6o/nodecute': pin(base.nodecuteDoc),
      'gpui-mbt/gpui.mbt': pin(base.gpuiDoc),
    }
    const checked = child => {
      assert.ok([0, 1].includes(child.status), child.stderr)
      const result = JSON.parse(child.stdout)
      assert.equal(result.ok, child.status === 0)
      return result
    }
    const withPins = (override = {}, manifestExtra = {}) => writeFileSync(mAPath, JSON.stringify({
      ...manifestA,
      ...manifestExtra,
      expectedEvidenceSha256: { ...pins, ...override },
    }))
    withPins({})
    const pinnedBaseline = checked(runBoundCase()).classification
    withPins({ 'f4ah6o/emoon': pin({ other: true }) })
    const wrongEvidenceDigestRes = checked(runBoundCase())
    const absent = {
      ...emoonA, checks: emoonA.checks.map(c => ({ ...c, evidence: 'no-such-d05-proof.json' })),
    }
    writeFileSync(evEmA, JSON.stringify(absent))
    withPins({ 'f4ah6o/emoon': pin(absent) })
    const missingD05ProofRes = checked(runBoundCase())

    // Empty (0-byte) proof file rejected
    writeFileSync(join(dir, 'empty-d05.log'), '')
    const emptyProofDoc = {
      ...emoonA, checks: emoonA.checks.map(c => ({ ...c, evidence: 'empty-d05.log' })),
    }
    writeFileSync(evEmA, JSON.stringify(emptyProofDoc))
    withPins({ 'f4ah6o/emoon': pin(emptyProofDoc) })
    const emptyProofRes = checked(runBoundCase())

    // Different runId rejected when expectedRunIds is pinned
    const otherRunDoc = { ...emoonA, metrics: { ...emoonA.metrics, runId: '99999999999', runAttempt: '1' } }
    writeFileSync(evEmA, JSON.stringify(otherRunDoc))
    withPins({ 'f4ah6o/emoon': pin(otherRunDoc) }, { expectedRunIds: { 'f4ah6o/emoon': '51002015932' } })
    const wrongRunRes = checked(runBoundCase())

    // Different config JSON (Config B emoon doc under Config A manifest) rejected
    writeFileSync(evEmA, JSON.stringify(emoonB))
    withPins({ 'f4ah6o/emoon': pin(emoonB) })
    const wrongConfigRes = checked(runBoundCase())

    // Duplicate issuer rejected
    writeFileSync(evEmA, JSON.stringify(emoonA))
    withPins({})
    const dupIssuerRes = checked(runBoundCase(['--evidence', evEmA]))

    writeFileSync(evEmA, JSON.stringify(emoonA))
    writeFileSync(mAPath, JSON.stringify(manifestA))
    assert.deepEqual({
      pinnedBaseline,
      wrongEvidenceDigest: wrongEvidenceDigestRes.classification,
      missingD05Proof: missingD05ProofRes.classification,
      emptyProof: emptyProofRes.classification,
      wrongRun: wrongRunRes.classification,
      wrongConfig: wrongConfigRes.classification,
      dupIssuer: dupIssuerRes.classification,
    }, {
      pinnedBaseline: 'adoption-approved',
      wrongEvidenceDigest: 'adoption-rejected',
      missingD05Proof: 'adoption-rejected',
      emptyProof: 'adoption-rejected',
      wrongRun: 'adoption-rejected',
      wrongConfig: 'adoption-rejected',
      dupIssuer: 'adoption-rejected',
    })
    assert.ok(wrongEvidenceDigestRes.errors.some(e => e.includes('evidence digest mismatch')))
    assert.ok(missingD05ProofRes.errors.some(e => e.includes('no-such-d05-proof.json')))
    assert.ok(emptyProofRes.errors.some(e => e.includes('empty (0 bytes)')))
    assert.ok(wrongRunRes.errors.some(e => e.includes('runId mismatch')))
    assert.ok(wrongConfigRes.errors.some(e => e.includes('profile mismatch')))
    assert.ok(dupIssuerRes.errors.some(e => e.includes("duplicate evidence document for repository 'f4ah6o/emoon'")))

    // Duplicate --artifact-file binding rejected with exit 2
    const dupCli = spawnSync(process.execPath, [
      cli, 'evaluate',
      '--manifest', mAPath,
      '--require-files',
      '--evidence', evGpui,
      '--evidence', evNc,
      '--evidence', evEmA,
      '--artifact-file', `f4ah6o/emoon:dist/dsh=${dshAPath}`,
      '--artifact-file', `f4ah6o/emoon:./dist/dsh=${dshAPath}`,
    ], { encoding: 'utf8' })
    assert.equal(dupCli.status, 2)
    assert.ok(dupCli.stderr.includes('Duplicate --artifact-file'))

    // Missing dist/dsh file binding -> exit 1 + adoption-rejected
    const missCli = spawnSync(process.execPath, [
      cli, 'evaluate',
      '--manifest', mAPath,
      '--require-files',
      '--evidence', evGpui,
      '--evidence', evNc,
      '--evidence', evEmA,
      '--artifact-file', `f4ah6o/nodecute:lib/libnode.a=${libPath}`,
      '--artifact-file', `f4ah6o/nodecute:sdk-manifest.json=${sdkManifestPath}`,
      '--artifact-file', `f4ah6o/emoon:lib/libnode.a=${libPath}`,
      '--artifact-file', `f4ah6o/emoon:sdk-manifest.json=${sdkManifestPath}`,
    ], { encoding: 'utf8' })
    assert.equal(missCli.status, 1)
    const missParsed = JSON.parse(missCli.stdout)
    assert.equal(missParsed.classification, 'adoption-rejected')
    assert.ok(missParsed.errors.some(e => e.includes("no on-disk file path provided for 'dist/dsh'")))

    // 5. collectGitState reports exact dirtyFiles
    const gitDir = join(dir, 'repo')
    spawnSync('git', ['init', gitDir], { encoding: 'utf8' })
    spawnSync('git', ['-C', gitDir, 'config', 'user.email', 'test@example.com'], { encoding: 'utf8' })
    spawnSync('git', ['-C', gitDir, 'config', 'user.name', 'Test'], { encoding: 'utf8' })
    writeFileSync(join(gitDir, 'tracked.txt'), 'v1\n')
    spawnSync('git', ['-C', gitDir, 'add', 'tracked.txt'], { encoding: 'utf8' })
    spawnSync('git', ['-C', gitDir, 'commit', '-m', 'init'], { encoding: 'utf8' })
    assert.equal(collectGitState(gitDir).dirty, false)
    assert.deepEqual(collectGitState(gitDir).dirtyFiles, [])
    writeFileSync(join(gitDir, 'untracked.mbti'), 'pkg\n')
    const dirtyState = collectGitState(gitDir)
    assert.equal(dirtyState.dirty, true)
    assert.equal(dirtyState.dirtyFileCount, 1)
    assert.ok(dirtyState.dirtyFiles[0].includes('untracked.mbti'))
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('Neon A3: adoption rejects partial nodecute omission, missing byte pins, rebuilt artifacts, stale pins, dirty and zero-SHA evidence', () => {
  const b = makeValid4RepoBundle()
  const baseB = () => ({
    os: 'linux',
    arch: 'x64',
    config: 'B',
    expectedRevisions: { ...b.expectedRevisions },
    expectedProfiles: { ...b.expectedProfiles },
    expectedArtifacts: structuredClone(b.expectedArtifacts),
    expectedHelperSha256: HASH_HELPER,
    expectedHelperBytes: 100,
    documents: structuredClone([b.nodeDoc, b.gpuiDoc, b.nodecuteDoc, b.emoonDoc]),
  })
  assert.equal(evaluateAdoptionEvidence(baseB()).ok, true)

  // Partial Config A that drops nodecute entirely must be rejected, not treated
  // as a 2-repo adoption bundle.
  const partial = {
    os: 'linux',
    arch: 'x64',
    config: 'A',
    usesNodecute: false,
    expectedRevisions: { 'f4ah6o/emoon': SHA_EMOON, 'gpui-mbt/gpui.mbt': SHA_GPUI },
    expectedProfiles: { 'f4ah6o/emoon': 'config-a', 'gpui-mbt/gpui.mbt': 'x11-egl' },
    expectedArtifacts: { 'f4ah6o/emoon': { 'dist/dsh': { sha256: HASH_EMOON, bytes: 200 } } },
    documents: [
      b.gpuiDoc,
      { ...b.emoonDoc, profile: 'config-a', dependencies: { gpui: SHA_GPUI } },
    ],
  }
  const partialRes = evaluateAdoptionEvidence(partial)
  assert.equal(partialRes.ok, false)
  assert.ok(partialRes.errors.some(e => e.includes('requires nodecute static libnode')), partialRes.errors.join('; '))
  assert.throws(() => getAdoptionRequirements({ config: 'A', usesNodecute: false }), /requires nodecute static libnode/)
  assert.throws(() => getAdoptionRequirements({ config: 'B', buildPlan: { usesNodecute: false } }), /requires nodecute static libnode/)

  // Missing byte pins: expectedArtifacts string or absent bytes must fail.
  const noBytes = baseB()
  delete noBytes.expectedArtifacts['f4ah6o/emoon']['dist/dsh'].bytes
  let r = evaluateAdoptionEvidence(noBytes)
  assert.equal(r.ok, false)
  assert.ok(r.errors.some(e => e.includes('must pin sha256 and non-negative bytes')), r.errors.join('; '))

  const stringPin = baseB()
  stringPin.expectedArtifacts['f4ah6o/nodecute']['lib/libnode.a'] = HASH_LIBNODE
  r = evaluateAdoptionEvidence(stringPin)
  assert.equal(r.ok, false)
  assert.ok(r.errors.some(e => e.includes('must pin sha256 and non-negative bytes')), r.errors.join('; '))

  // Missing mandatory SDK pins.
  const noSdkPin = baseB()
  delete noSdkPin.expectedArtifacts['f4ah6o/nodecute']['sdk-manifest.json']
  r = evaluateAdoptionEvidence(noSdkPin)
  assert.equal(r.ok, false)
  assert.ok(r.errors.some(e => e.includes("['f4ah6o/nodecute']['sdk-manifest.json']")), r.errors.join('; '))

  const noEmoonSdkPin = baseB()
  delete noEmoonSdkPin.expectedArtifacts['f4ah6o/emoon']['lib/libnode.a']
  r = evaluateAdoptionEvidence(noEmoonSdkPin)
  assert.equal(r.ok, false)
  assert.ok(r.errors.some(e => e.includes("['f4ah6o/emoon']['lib/libnode.a']")), r.errors.join('; '))

  // Config B helper byte-length pin is mandatory.
  const noHelperBytes = baseB()
  delete noHelperBytes.expectedHelperBytes
  r = evaluateAdoptionEvidence(noHelperBytes)
  assert.equal(r.ok, false)
  assert.ok(r.errors.some(e => e.includes('Config B requires expectedHelperBytes')), r.errors.join('; '))

  // Rebuild-as-same: both producer and consumer evidence carry a newly
  // rebuilt SDK archive (different sha256 + bytes) while the manifest pins the
  // original. It must not be accepted as the adopted artifact.
  const rebuilt = baseB()
  for (const doc of rebuilt.documents) {
    if (doc.repository === 'f4ah6o/nodecute' || doc.repository === 'f4ah6o/emoon') {
      const a = doc.artifacts.find(x => x.name === 'lib/libnode.a')
      a.sha256 = '5'.repeat(64)
      a.bytes = 777
    }
  }
  r = evaluateAdoptionEvidence(rebuilt)
  assert.equal(r.ok, false)
  assert.ok(r.errors.some(e => e.includes("artifact 'lib/libnode.a' sha256 mismatch")), r.errors.join('; '))

  const rebuiltDsh = baseB()
  const dshArt = rebuiltDsh.documents.find(d => d.repository === 'f4ah6o/emoon')
    .artifacts.find(a => a.name === 'dist/dsh')
  dshArt.sha256 = '6'.repeat(64)
  dshArt.bytes = 999
  r = evaluateAdoptionEvidence(rebuiltDsh)
  assert.equal(r.ok, false)
  assert.ok(r.errors.some(e => e.includes("artifact 'dist/dsh' sha256 mismatch")), r.errors.join('; '))

  // Rebuild of the node.mbt helper (same bytes length, different hash).
  const rebuiltHelper = baseB()
  for (const doc of rebuiltHelper.documents) {
    if (doc.repository === 'f4ah6o/node.mbt' || doc.repository === 'f4ah6o/emoon') {
      const a = doc.artifacts.find(x => x.name === 'node-mbt')
      if (a) a.sha256 = '8'.repeat(64)
    }
  }
  r = evaluateAdoptionEvidence(rebuiltHelper)
  assert.equal(r.ok, false)
  assert.ok(r.errors.some(e => e.includes("artifact 'node-mbt' sha256 mismatch")), r.errors.join('; '))

  // Old/stale revision, dirty tree, zero SHA, zero artifact hash.
  const stale = baseB()
  stale.expectedRevisions['f4ah6o/emoon'] = '7'.repeat(40)
  r = evaluateAdoptionEvidence(stale)
  assert.equal(r.ok, false)
  assert.ok(r.errors.some(e => e.includes('stale sourceSha')), r.errors.join('; '))

  const dirty = baseB()
  dirty.documents[3].dirty = true
  dirty.documents[3].diffDigest = 'f'.repeat(64)
  r = evaluateAdoptionEvidence(dirty)
  assert.equal(r.ok, false)
  assert.ok(r.errors.some(e => e.includes('dirty working tree')), r.errors.join('; '))

  const zeroSha = baseB()
  zeroSha.documents[3].sourceSha = '0'.repeat(40)
  r = evaluateAdoptionEvidence(zeroSha)
  assert.equal(r.ok, false)
  assert.ok(r.errors.some(e => e.includes('non-zero 40-char')), r.errors.join('; '))

  const zeroArt = baseB()
  zeroArt.documents[3].artifacts[0].sha256 = '0'.repeat(64)
  r = evaluateAdoptionEvidence(zeroArt)
  assert.equal(r.ok, false)
  assert.ok(r.errors.some(e => e.includes('non-zero 64-char')), r.errors.join('; '))

  // Real node.mbt producer naming (dist/node-mbt) is accepted for the helper
  // pin while the emoon consumer keeps its staged artifact name (node-mbt).
  const distNamed = baseB()
  distNamed.documents.find(d => d.repository === 'f4ah6o/node.mbt').artifacts = [
    { name: 'dist/node-mbt', sha256: HASH_HELPER, bytes: 100 },
  ]
  distNamed.expectedArtifacts['f4ah6o/node.mbt'] = {
    'dist/node-mbt': { sha256: HASH_HELPER, bytes: 100 },
  }
  r = evaluateAdoptionEvidence(distNamed)
  assert.equal(r.ok, true, r.errors.join('; '))

  // Producer-only report pinned under f4ah6o/nodecute travels in the same
  // artifact but must not be required to appear in emoon's evidence.
  const producerReport = baseB()
  const reportSha = 'a'.repeat(64)
  producerReport.documents.find(d => d.repository === 'f4ah6o/nodecute').artifacts.push({
    name: 'verify-report-cute-emoon-dsh.json', sha256: reportSha, bytes: 10,
  })
  producerReport.expectedArtifacts['f4ah6o/nodecute']['verify-report-cute-emoon-dsh.json'] = {
    sha256: reportSha, bytes: 10,
  }
  r = evaluateAdoptionEvidence(producerReport)
  assert.equal(r.ok, true, r.errors.join('; '))

  // An SDK archive published by nodecute must still be mirrored by emoon.
  const missingMirror = baseB()
  const uvSha = 'b'.repeat(64)
  missingMirror.documents.find(d => d.repository === 'f4ah6o/nodecute').artifacts.push({
    name: 'lib/libuv.a', sha256: uvSha, bytes: 20,
  })
  missingMirror.expectedArtifacts['f4ah6o/nodecute']['lib/libuv.a'] = { sha256: uvSha, bytes: 20 }
  r = evaluateAdoptionEvidence(missingMirror)
  assert.equal(r.ok, false)
  assert.ok(r.errors.some(e => e.includes("missing required SDK artifact 'lib/libuv.a'")), r.errors.join('; '))
})

test('Neon A4: PR merge-commit sourceSha and prHeadSha stay distinct during adoption pinning', () => {
  const b = makeValid4RepoBundle()
  const mergeNodecute = 'e'.repeat(40)
  const mergeEmoon = 'f'.repeat(40)
  const base = () => ({
    os: 'linux',
    arch: 'x64',
    config: 'B',
    expectedRevisions: { ...b.expectedRevisions },
    expectedProfiles: { ...b.expectedProfiles },
    expectedArtifacts: structuredClone(b.expectedArtifacts),
    expectedHelperSha256: HASH_HELPER,
    expectedHelperBytes: 100,
    documents: structuredClone([b.nodeDoc, b.gpuiDoc, b.nodecuteDoc, b.emoonDoc]),
  })

  // PR workflow evidence records the temporary merge commit as sourceSha and
  // the real PR head as prHeadSha. Adoption pins the PR head and records both.
  const control = base()
  const ncDoc = control.documents.find(d => d.repository === 'f4ah6o/nodecute')
  ncDoc.sourceSha = mergeNodecute
  ncDoc.prHeadSha = SHA_NODECUTE
  const emDoc = control.documents.find(d => d.repository === 'f4ah6o/emoon')
  emDoc.sourceSha = mergeEmoon
  emDoc.prHeadSha = SHA_EMOON
  let r = evaluateAdoptionEvidence(control)
  assert.equal(r.ok, true, r.errors.join('; '))
  assert.equal(r.revisions['f4ah6o/nodecute'].adoptedSha, SHA_NODECUTE)
  assert.equal(r.revisions['f4ah6o/nodecute'].sourceSha, mergeNodecute)
  assert.equal(r.revisions['f4ah6o/nodecute'].sourceIsTemporaryMergeCommit, true)
  assert.equal(r.revisions['f4ah6o/emoon'].adoptedSha, SHA_EMOON)

  // Pinning the ephemeral merge commit instead of the PR head is rejected.
  const badPin = base()
  for (const doc of badPin.documents) {
    if (doc.repository === 'f4ah6o/nodecute') {
      doc.sourceSha = mergeNodecute
      doc.prHeadSha = SHA_NODECUTE
    } else if (doc.repository === 'f4ah6o/emoon') {
      doc.sourceSha = mergeEmoon
      doc.prHeadSha = SHA_EMOON
    }
  }
  badPin.expectedRevisions['f4ah6o/nodecute'] = mergeNodecute
  badPin.expectedRevisions['f4ah6o/emoon'] = mergeEmoon
  r = evaluateAdoptionEvidence(badPin)
  assert.equal(r.ok, false)
  assert.ok(r.errors.some(e => e.includes('adoption must pin the PR head')), r.errors.join('; '))

  // Invalid zero prHeadSha is a schema error, not a silent fallback.
  const invalid = base()
  invalid.documents.find(d => d.repository === 'f4ah6o/nodecute').prHeadSha = '0'.repeat(40)
  r = evaluateAdoptionEvidence(invalid)
  assert.equal(r.ok, false)
  assert.ok(r.errors.some(e => e.includes('prHeadSha')), r.errors.join('; '))

  // A different PR head than the pinned revision is stale.
  const stale = base()
  stale.documents.find(d => d.repository === 'f4ah6o/nodecute').prHeadSha = '9'.repeat(40)
  r = evaluateAdoptionEvidence(stale)
  assert.equal(r.ok, false)
  assert.ok(r.errors.some(e => e.includes('stale sourceSha')), r.errors.join('; '))

  // Evidence that runs on the source commit itself (or records prHeadSha=null)
  // keeps working.
  const noPr = base()
  noPr.documents[0].prHeadSha = null
  r = evaluateAdoptionEvidence(noPr)
  assert.equal(r.ok, true, r.errors.join('; '))

  // D's clean gpui evidence marks gpui.text.ime PASS for the deterministic
  // adapter/protocol/X11-direct scope while the real physical/OS IME is
  // NOT_RUN. Adoption must record that scope caveat, not present it as a real
  // IME pass.
  const scopedIme = base()
  const imeCheck = scopedIme.documents
    .find(d => d.repository === 'gpui-mbt/gpui.mbt')
    .checks.find(c => c.id === 'gpui.text.ime')
  imeCheck.detail = 'deterministic adapter/text tests; real physical-keyboard/OS IME = NOT_RUN'
  r = evaluateAdoptionEvidence(scopedIme)
  assert.equal(r.ok, true, r.errors.join('; '))
  assert.equal(r.caveats.length, 1)
  assert.equal(r.caveats[0].check, 'gpui.text.ime')
  assert.equal(r.caveats[0].realPhysicalIme, 'NOT_RUN')
})

test('R6: node.verify distinguishes clean rc=0 from known-diff allowance and enforces requireCleanNodeVerifyRc0', () => {
  const b = makeValid4RepoBundle()
  const base = () => ({
    os: 'linux',
    arch: 'x64',
    config: 'B',
    expectedRevisions: { ...b.expectedRevisions },
    expectedProfiles: { ...b.expectedProfiles },
    expectedArtifacts: structuredClone(b.expectedArtifacts),
    expectedHelperSha256: HASH_HELPER,
    expectedHelperBytes: 100,
    documents: structuredClone([b.nodeDoc, b.gpuiDoc, b.nodecuteDoc, b.emoonDoc]),
  })

  // Clean rc=0 baseline
  const cleanRes = evaluateAdoptionEvidence(base())
  assert.equal(cleanRes.ok, true, cleanRes.errors.join('; '))
  assert.equal(cleanRes.nodeVerifyCompatibility.mode, 'clean-rc0')
  assert.equal(cleanRes.nodeVerifyCompatibility.rawRc, 0)

  // Known-diff tolerated (rawRc=1, 13 known diffs): approved with explicit caveat,
  // but rejected if requireCleanNodeVerifyRc0=true
  const tolerated = base()
  const nodeDoc = tolerated.documents.find(d => d.repository === 'f4ah6o/node.mbt')
  nodeDoc.metrics = { verifyRawRc: 1, knownDiffCount: 13 }
  nodeDoc.checks.find(c => c.id === 'node.verify').detail = 'raw_rc=1; 13 known diffs tolerated'
  const tolRes = evaluateAdoptionEvidence(tolerated)
  assert.equal(tolRes.ok, true, tolRes.errors.join('; '))
  assert.equal(tolRes.nodeVerifyCompatibility.mode, 'known-diff-tolerated')
  assert.equal(tolRes.nodeVerifyCompatibility.rawRc, 1)
  assert.equal(tolRes.nodeVerifyCompatibility.knownDiffCount, 13)
  assert.ok(tolRes.caveats.some(c => c.check === 'node.verify' && c.rawRc === 1))

  const strictRes = evaluateAdoptionEvidence({ ...tolerated, requireCleanNodeVerifyRc0: true })
  assert.equal(strictRes.ok, false)
  assert.ok(strictRes.errors.some(e => e.includes('requireCleanNodeVerifyRc0=true')))
})
