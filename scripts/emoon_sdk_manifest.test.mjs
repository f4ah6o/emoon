import { test } from 'node:test'
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import {
  chmodSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import { generateEmoonSdkManifest } from './emoon_sdk_manifest.mjs'
import { resolveEmoonLinkPlan, writeLinkWrapper } from './prepare_emoon_link.mjs'
import { verifySdkManifest } from './verify_real_libnode_wbtest.mjs'

function arBytes(tag) {
  return Buffer.concat([Buffer.from('!<arch>\n', 'ascii'), Buffer.from(tag, 'utf8')])
}

function writePlan(dir, overrides = {}) {
  const plan = {
    lockfile_version: 1,
    profile: 'cute-emoon-dsh',
    target: 'linux-amd64',
    build_mode: 'libnode-static',
    upstream_tag: 'v26.15.0',
    upstream_commit: 'd818f1a89471e73fe9d139b743784b7a9d24224c',
    configure_flags: ['--enable-static', '--without-inspector'],
    patches: ['patches/v26.15.0/0001-without-wasi.patch'],
    js2c_excludes: ['lib/inspector.js'],
    moonbit_replacements: [],
    included_capabilities: ['core', 'zstd'],
    excluded_capabilities: ['inspector', 'wasi'],
    export_policy: 'napi-only',
    gc_sections: true,
    lto: 'none',
    compile_flags: ['-ffunction-sections', '-fdata-sections'],
    link_flags: ['-Wl,--gc-sections', '-Wl,--dynamic-list=nodecute-napi.dynamic-list'],
    strip_binary: true,
    ...overrides,
  }
  const planPath = join(dir, 'plan.json')
  writeFileSync(planPath, `${JSON.stringify(plan, null, 2)}\n`)
  return planPath
}

function makeStagedSdk(root, { flatHeaders = false } = {}) {
  mkdirSync(join(root, 'lib'), { recursive: true })
  mkdirSync(join(root, 'include', ...(flatHeaders ? [] : ['node'])), { recursive: true })
  writeFileSync(join(root, 'lib/libnode.a'), arBytes('libnode'))
  writeFileSync(join(root, 'lib/libfoo.a'), arBytes('libfoo'))
  const incDir = join(root, 'include', ...(flatHeaders ? [] : ['node']))
  writeFileSync(join(incDir, 'node.h'), '/* node.h */\n')
  writeFileSync(
    join(incDir, 'node_version.h'),
    '#define NODE_MAJOR_VERSION 26\n#define NODE_MODULE_VERSION 147\n',
  )
}

test('emoon_sdk_manifest emits a formal nodecute SDK manifest from staged files', () => {
  const dir = mkdtempSync(join(tmpdir(), 'emoon-sdk-manifest-'))
  try {
    const planPath = writePlan(dir)
    const sdk = join(dir, 'sdk')
    makeStagedSdk(sdk)
    const manifest = generateEmoonSdkManifest({ sdkDir: sdk, planPath, abi: '147' })
    assert.equal(manifest.schemaVersion, 1)
    assert.equal(manifest.profile, 'cute-emoon-dsh')
    assert.equal(manifest.os, 'linux')
    assert.equal(manifest.arch, 'x64')
    assert.equal(manifest.export_policy, 'napi-only')
    assert.equal(manifest.export_list_path, 'lib/nodecute-napi.dynamic-list')
    assert.equal(manifest.build_plan_path, 'build-plan.json')
    const planBytes = readFileSync(planPath)
    assert.equal(
      manifest.build_plan_sha256,
      createHash('sha256').update(planBytes).digest('hex'),
    )
    assert.equal(manifest.build_plan_bytes, planBytes.length)
    assert.deepEqual(manifest.link_order, ['lib/libfoo.a', 'lib/libnode.a'])
    assert.equal(manifest.archives.length, 2)
    assert.ok(manifest.archives.every((a) => a.relative_path.startsWith('lib/')))
    const verified = verifySdkManifest(sdk, { requireManifest: true })
    assert.equal(verified.archiveCount, 2)
    assert.equal(verified.buildPlanPath, 'build-plan.json')
    // The emitted manifest is regenerable (same generator) but an issuer
    // manifest without our marker must never be overwritten.
    generateEmoonSdkManifest({ sdkDir: sdk, planPath, abi: '147' })
    const issuerSdk = join(dir, 'issuer-sdk')
    makeStagedSdk(issuerSdk)
    writeFileSync(join(issuerSdk, 'sdk-manifest.json'), '{"schemaVersion":1}\n')
    assert.throws(
      () => generateEmoonSdkManifest({ sdkDir: issuerSdk, planPath, abi: '147' }),
      /refusing to overwrite issuer sdk-manifest\.json/,
    )
    assert.equal(readFileSync(join(issuerSdk, 'sdk-manifest.json'), 'utf8'), '{"schemaVersion":1}\n')
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('prepare_emoon_link defaults to DSH-compatible keep-rdynamic without GC/export restriction and keeps diagnostics opt-in', () => {
  const dir = mkdtempSync(join(tmpdir(), 'emoon-link-plan-'))
  try {
    const planPath = writePlan(dir)
    const sdk = join(dir, 'sdk')
    makeStagedSdk(sdk)
    generateEmoonSdkManifest({ sdkDir: sdk, planPath, abi: '147' })
    const plan = resolveEmoonLinkPlan({ sdkDir: sdk, env: {} })
    assert.equal(plan.sdkFormat, 'nodecute-sdk')
    assert.equal(plan.sdkManifestVerified, true)
    assert.equal(plan.profile, 'cute-emoon-dsh')
    assert.equal(plan.exportPolicy, 'napi-only')
    assert.equal(plan.gcSections, false)
    assert.deepEqual(plan.compileFlags, ['-ffunction-sections', '-fdata-sections'])
    // DSH compatibility default: -rdynamic is kept, GC is disabled and the
    // dynamic-list is not applied, so V8 current-context symbols and all code
    // used by real addons/DSH paths stay available.
    const expectedRelr = process.platform === 'linux' ? ['-Wl,-z,pack-relative-relocs'] : []
    assert.equal(plan.removeRdynamic, false)
    assert.equal(plan.strictExport, false)
    assert.equal(plan.dshCompatKeepRdynamic, true)
    assert.equal(plan.dshCompatGcDisabled, true)
    assert.deepEqual(plan.linkFlags, expectedRelr)
    const noRelr = resolveEmoonLinkPlan({
      sdkDir: sdk,
      env: { EMOON_LINK_DISABLE_RELR: '1' },
    })
    assert.deepEqual(noRelr.linkFlags, [])
    const exportAbs = resolve(sdk, 'lib/nodecute-napi.dynamic-list')

    // GC and strict export restriction are opt-in diagnostic modes.
    const gcOnly = resolveEmoonLinkPlan({
      sdkDir: sdk,
      env: { EMOON_LINK_ENABLE_GC_SECTIONS: '1' },
    })
    assert.equal(gcOnly.gcSections, true)
    assert.equal(gcOnly.removeRdynamic, false)
    assert.deepEqual(gcOnly.linkFlags, ['-Wl,--gc-sections', ...expectedRelr])
    const strict = resolveEmoonLinkPlan({
      sdkDir: sdk,
      env: { EMOON_LINK_STRICT_EXPORT: '1', EMOON_LINK_ENABLE_GC_SECTIONS: '1' },
    })
    assert.equal(strict.removeRdynamic, true)
    assert.equal(strict.strictExport, true)
    assert.ok(strict.linkFlags.includes('-Wl,--gc-sections'))
    assert.ok(strict.linkFlags.includes(`-Wl,--dynamic-list=${exportAbs}`))
    // Producer artifacts also carry a report copy of the export list at the
    // SDK root; identical content must resolve to the manifest's lib/ file.
    const rootCopy = join(sdk, 'nodecute-napi.dynamic-list')
    writeFileSync(rootCopy, readFileSync(exportAbs))
    const producerLayout = resolveEmoonLinkPlan({
      sdkDir: sdk,
      env: { EMOON_LINK_STRICT_EXPORT: '1', EMOON_LINK_ENABLE_GC_SECTIONS: '1' },
    })
    assert.ok(producerLayout.linkFlags.includes(`-Wl,--dynamic-list=${exportAbs}`))
    writeFileSync(rootCopy, readFileSync(exportAbs, 'utf8') + '/* stale */\n')
    assert.throws(
      () =>
        resolveEmoonLinkPlan({
          sdkDir: sdk,
          env: { EMOON_LINK_STRICT_EXPORT: '1', EMOON_LINK_ENABLE_GC_SECTIONS: '1' },
        }),
      /content does not match sdk-manifest export_list_path/,
    )
    writeFileSync(rootCopy, readFileSync(exportAbs))

    // Measurement overrides isolate export/GC/RDYNAMIC variants.
    const noGc = resolveEmoonLinkPlan({
      sdkDir: sdk,
      env: {
        EMOON_LINK_ENABLE_GC_SECTIONS: '1',
        EMOON_LINK_DISABLE_GC_SECTIONS: '1',
      },
    })
    assert.equal(noGc.gcSections, false)
    assert.ok(!noGc.linkFlags.includes('-Wl,--gc-sections'))
    const strictKeepRdynamic = resolveEmoonLinkPlan({
      sdkDir: sdk,
      env: {
        EMOON_LINK_STRICT_EXPORT: '1',
        EMOON_LINK_ENABLE_GC_SECTIONS: '1',
        EMOON_LINK_KEEP_RDYNAMIC: '1',
      },
    })
    assert.equal(strictKeepRdynamic.removeRdynamic, false)
    assert.ok(strictKeepRdynamic.linkFlags.includes(`-Wl,--dynamic-list=${exportAbs}`))
    const noList = resolveEmoonLinkPlan({
      sdkDir: sdk,
      env: {
        EMOON_LINK_STRICT_EXPORT: '1',
        EMOON_LINK_ENABLE_GC_SECTIONS: '1',
        EMOON_LINK_DISABLE_DYNAMIC_LIST: '1',
      },
    })
    assert.ok(!noList.linkFlags.some((f) => f.startsWith('-Wl,--dynamic-list=')))

    // Exercise the generated cc wrapper with a fake compiler.
    const wrapDir = join(dir, 'wrap')
    const { wrapperPath } = writeLinkWrapper({ wrapDir, plan: strict })
    const fakeCc = join(dir, 'fake-cc.sh')
    writeFileSync(fakeCc, '#!/usr/bin/env bash\nprintf "%s\\n" "$@"\nexit 0\n')
    chmodSync(fakeCc, 0o755)
    const compile = spawnSync(wrapperPath, ['-c', 'x.c', '-o', 'x.o'], {
      env: { ...process.env, EMOON_REAL_CC: fakeCc },
      encoding: 'utf8',
    })
    assert.equal(compile.status, 0)
    const compileArgs = compile.stdout.trim().split('\n')
    assert.ok(compileArgs.includes('-ffunction-sections'))
    assert.ok(compileArgs.includes('-fdata-sections'))
    assert.ok(!compileArgs.includes('-Wl,--gc-sections'))
    const link = spawnSync(wrapperPath, ['-rdynamic', '-o', 'emoon', 'emoon.o'], {
      env: { ...process.env, EMOON_REAL_CC: fakeCc },
      encoding: 'utf8',
    })
    assert.equal(link.status, 0)
    const linkArgs = link.stdout.trim().split('\n')
    assert.ok(!linkArgs.includes('-rdynamic'))
    assert.ok(linkArgs.includes('-Wl,--gc-sections'))
    assert.ok(linkArgs.includes(`-Wl,--dynamic-list=${exportAbs}`))
    assert.ok(!linkArgs.includes('-ffunction-sections'))

    // Default DSH-compatible wrapper keeps -rdynamic, omits gc-sections, and
    // does not apply a dynamic-list.
    const compatWrapDir = join(dir, 'wrap-compat')
    const { wrapperPath: compatWrapper } = writeLinkWrapper({ wrapDir: compatWrapDir, plan })
    const compatLink = spawnSync(compatWrapper, ['-rdynamic', '-o', 'emoon', 'emoon.o'], {
      env: { ...process.env, EMOON_REAL_CC: fakeCc },
      encoding: 'utf8',
    })
    assert.equal(compatLink.status, 0)
    const compatArgs = compatLink.stdout.trim().split('\n')
    assert.ok(compatArgs.includes('-rdynamic'))
    assert.ok(!compatArgs.includes('-Wl,--gc-sections'))
    assert.ok(!compatArgs.some((a) => a.startsWith('-Wl,--dynamic-list=')))

    // Diagnostic gc-only wrapper keeps -rdynamic, adds gc-sections, and still
    // does not apply a dynamic-list.
    const gcWrapDir = join(dir, 'wrap-gc')
    const { wrapperPath: gcWrapper } = writeLinkWrapper({ wrapDir: gcWrapDir, plan: gcOnly })
    const gcLink = spawnSync(gcWrapper, ['-rdynamic', '-o', 'emoon', 'emoon.o'], {
      env: { ...process.env, EMOON_REAL_CC: fakeCc },
      encoding: 'utf8',
    })
    assert.equal(gcLink.status, 0)
    const gcArgs = gcLink.stdout.trim().split('\n')
    assert.ok(gcArgs.includes('-rdynamic'))
    assert.ok(gcArgs.includes('-Wl,--gc-sections'))
    assert.ok(!gcArgs.some((a) => a.startsWith('-Wl,--dynamic-list=')))
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('prepare_emoon_link keeps legacy emoon nodecute manifest behavior and rejects missing export list', () => {
  const dir = mkdtempSync(join(tmpdir(), 'emoon-link-legacy-'))
  try {
    const legacy = join(dir, 'legacy')
    mkdirSync(join(legacy, 'lib'), { recursive: true })
    mkdirSync(join(legacy, 'include/node'), { recursive: true })
    writeFileSync(join(legacy, 'lib/libnode.a'), arBytes('libnode'))
    writeFileSync(
      join(legacy, 'nodecute-manifest.json'),
      JSON.stringify({ schema_version: 1, profile: 'cute-emoon' }),
    )
    const plan = resolveEmoonLinkPlan({ sdkDir: legacy, env: {} })
    const expectedRelr = process.platform === 'linux' ? ['-Wl,-z,pack-relative-relocs'] : []
    assert.equal(plan.sdkFormat, 'emoon-nodecute-manifest')
    assert.equal(plan.profile, 'cute-emoon')
    assert.equal(plan.exportPolicy, 'full')
    assert.equal(plan.removeRdynamic, false)
    assert.deepEqual(plan.linkFlags, expectedRelr)
    assert.deepEqual(plan.compileFlags, [])

    // napi-only SDK with no export list must fail closed.
    const broken = join(dir, 'broken')
    const planPath = writePlan(dir)
    makeStagedSdk(broken)
    generateEmoonSdkManifest({ sdkDir: broken, planPath, abi: '147' })
    rmSync(join(broken, 'lib/nodecute-napi.dynamic-list'))
    assert.throws(() => resolveEmoonLinkPlan({ sdkDir: broken, env: {} }), /missing on disk|missing/)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('verifySdkManifest validates build-plan bytes and accepts flat include layout', () => {
  const dir = mkdtempSync(join(tmpdir(), 'emoon-sdk-flat-'))
  try {
    const planPath = writePlan(dir)
    const sdk = join(dir, 'sdk')
    makeStagedSdk(sdk, { flatHeaders: true })
    generateEmoonSdkManifest({ sdkDir: sdk, planPath, abi: '147' })
    const verified = verifySdkManifest(sdk, { requireManifest: true })
    assert.equal(verified.archiveCount, 2)
    const manifestPath = join(sdk, 'sdk-manifest.json')
    const manifest = JSON.parse(readFileSync(manifestPath, 'utf8'))
    manifest.build_plan_sha256 = 'f'.repeat(64)
    writeFileSync(manifestPath, `${JSON.stringify(manifest, null, 2)}\n`)
    assert.throws(
      () => verifySdkManifest(sdk, { requireManifest: true }),
      /build plan sha256 mismatch/,
    )
    // Existing export list and include layout must be usable from the SDK root.
    assert.equal(existsSync(join(sdk, 'include/node.h')), true)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})
