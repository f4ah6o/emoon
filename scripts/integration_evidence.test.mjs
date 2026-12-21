import { test } from 'node:test'
import assert from 'node:assert/strict'
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import {
  buildIntegrationEvidence,
  describeArtifactFile,
  evaluateAdoptionEvidence,
  mapNodecuteStatusToEvidence,
  validateIntegrationEvidence,
} from './integration_evidence.mjs'

const SHA_EMOON = 'a'.repeat(40)
const SHA_NODE = 'b'.repeat(40)
const SHA_GPUI = 'c'.repeat(40)
const SHA_NODECUTE = 'd'.repeat(40)
const HASH_HELPER = '1'.repeat(64)
const HASH_EMOON = '2'.repeat(64)
const HASH_LIBNODE = '3'.repeat(64)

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
    artifacts: [{ name: 'lib/libnode.a', sha256: HASH_LIBNODE, bytes: 500 }],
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
    'f4ah6o/nodecute': { 'lib/libnode.a': HASH_LIBNODE },
    'f4ah6o/emoon': { 'lib/libnode.a': HASH_LIBNODE, 'node-mbt': HASH_HELPER },
  }
  return { nodeDoc, gpuiDoc, nodecuteDoc, emoonDoc, expectedRevisions, expectedProfiles, expectedArtifacts }
}

test('integration-evidence binds artifact binary content on disk and catches silent file replacement', () => {
  const dir = mkdtempSync(join(tmpdir(), 'emoon-ev-'))
  try {
    const helperPath = join(dir, 'node-mbt')
    writeFileSync(helperPath, 'helper-bytes')
    const art = describeArtifactFile(helperPath)
    assert.equal(art.name, 'node-mbt')
    assert.equal(art.bytes, 12)
    assert.equal(art.sha256.length, 64)

    const bundle = makeValid4RepoBundle()
    bundle.nodeDoc.artifacts = [art]
    bundle.emoonDoc.artifacts = [
      { name: 'dist/dsh', sha256: HASH_EMOON, bytes: 200 },
      art,
      { name: 'lib/libnode.a', sha256: HASH_LIBNODE, bytes: 500 },
    ]
    bundle.expectedArtifacts['f4ah6o/emoon']['node-mbt'] = art.sha256

    const okRes = evaluateAdoptionEvidence({
      os: 'linux',
      arch: 'x64',
      config: 'B',
      expectedRevisions: bundle.expectedRevisions,
      expectedProfiles: bundle.expectedProfiles,
      expectedArtifacts: bundle.expectedArtifacts,
      expectedHelperSha256: art.sha256,
      artifactFiles: { 'f4ah6o/node.mbt': { 'node-mbt': helperPath } },
      documents: [bundle.nodeDoc, bundle.gpuiDoc, bundle.nodecuteDoc, bundle.emoonDoc],
    })
    assert.equal(okRes.ok, true, okRes.errors.join('; '))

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
  // Exact shape of gpui #318 old output (string toolchain, missing measured)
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

  // Explicit measured required in builder
  assert.throws(() => buildIntegrationEvidence({
    repository: 'f4ah6o/emoon',
    sourceSha: SHA_EMOON,
    dirty: false,
    os: 'linux',
    arch: 'x64',
    toolchain: { moon: '0.1.20261207' },
    profile: 'config-b',
  }), /measured must be an explicit boolean/)

  // nodecute SKIPPED / EXCLUDED conversion -> SKIP (cannot satisfy PASS)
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
    expectedArtifacts: { ...b.expectedArtifacts },
    expectedHelperSha256: HASH_HELPER,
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

  // 10. Config A valid bundle (3 repos, no node.mbt) passes cleanly
  const configARes = evaluateAdoptionEvidence({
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
    documents: [
      b.gpuiDoc,
      b.nodecuteDoc,
      { ...b.emoonDoc, profile: 'config-a' },
    ],
  })
  assert.equal(configARes.ok, true, configARes.errors.join('; '))
})
