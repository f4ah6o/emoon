#!/usr/bin/env node
// Phase 7 acceptance for scripts/build_macos_dsh.sh.
//
// Uses the real Phase7 runtime (built by scripts/build_macos_runtime.sh) and a
// small synthetic packaged .app so the complete staging -> emoon-pack image ->
// Mach-O relink -> ad-hoc sign/verify -> strict probe -> self-extraction path
// runs quickly. Pass the installed @electron/asar module path as argv[2] or
// EMOON_ASAR_MODULE.
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync,
  realpathSync, rmSync, statSync, symlinkSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import { pathToFileURL } from 'node:url'

const ROOT = resolve(import.meta.dirname, '../..')
const SCRIPT = join(ROOT, 'scripts/build_macos_dsh.sh')
const RUNTIME_BUILD = resolve(process.env.EMOON_DSH_RUNTIME_BUILD || join(ROOT, '_build/check/phase7-macos-dsh-runtime'))
const RUNTIME_EXE = join(RUNTIME_BUILD, 'moon/native/release/build/cmd/emoon/emoon.exe')
const ASAR_MODULE = process.argv[2] || process.env.EMOON_ASAR_MODULE
const PACKER = join(ROOT, '_build/native/release/build/cmd/emoon_pack/emoon_pack.exe')
const PROBE = join(ROOT, '_build/native/release/build/cmd/emoon_unpack_probe/emoon_unpack_probe.exe')

if (process.platform !== 'darwin' || process.arch !== 'arm64') {
  console.log('macos_dsh_build test skipped: requires native macOS arm64')
  process.exit(0)
}
if (!existsSync(RUNTIME_EXE) || !existsSync(join(RUNTIME_BUILD, 'relink/plan.json')) ||
    !existsSync(join(RUNTIME_BUILD, 'moon/native/release/build/cmd/emoon/emoon-open-dialog'))) {
  console.log(`macos_dsh_build test skipped: runtime build not found at ${RUNTIME_BUILD} (run scripts/build_macos_runtime.sh)`)
  process.exit(0)
}
assert.ok(ASAR_MODULE, 'pass the installed @electron/asar module path as argv[2] or EMOON_ASAR_MODULE')
assert.ok(existsSync(ASAR_MODULE), `@electron/asar module not found: ${ASAR_MODULE}`)
assert.ok(existsSync(PACKER) && existsSync(PROBE), 'emoon-pack and emoon-unpack-probe must be built')
const imported = await import(pathToFileURL(ASAR_MODULE).href)
const asar = imported.default ?? imported
assert.equal(typeof asar.createPackageWithOptions, 'function')

const CPU_TYPE_ARM64 = 0x0100000c
function fakeMachO(cpuType = CPU_TYPE_ARM64, extra = '') {
  const header = Buffer.alloc(32)
  header.writeUInt32LE(0xfeedfacf, 0)
  header.writeUInt32LE(cpuType, 4)
  header.writeUInt32LE(3, 8)
  header.writeUInt32LE(0x85, 12)
  return Buffer.concat([header, Buffer.from(extra)])
}
function sha256(path) {
  return createHash('sha256').update(readFileSync(path)).digest('hex')
}
function run(args, options = {}) {
  const started = performance.now()
  const result = spawnSync('bash', [SCRIPT, ...args], {
    encoding: 'utf8', timeout: 180000, ...options,
  })
  result.elapsedMs = Math.round(performance.now() - started)
  return result
}

const FIXTURE_MAIN = `
import { app } from 'electron'
import { writeFileSync, statSync, existsSync } from 'node:fs'
import { join } from 'node:path'
try {
  const resources = process.resourcesPath
  const helper = join(resources, 'helpers', 'emoon-open-dialog')
  const helperStat = statSync(helper)
  const report = {
    resourcesPath: resources,
    appPath: app.getAppPath(),
    isPackaged: app.isPackaged,
    helperPath: helper,
    helperMode: '0' + (helperStat.mode & 0o777).toString(8),
    helperSize: helperStat.size,
    runtimeNodeExists: existsSync(join(resources, 'runtime', 'primary-runtime', 'dependencies', 'node', 'bin', 'node')),
    unpackedAddonExists: existsSync(join(resources, 'app.asar.unpacked', 'dsh', 'native', 'addon.node')),
    iconExists: existsSync(join(resources, 'icon.png')),
    updateYmlExists: existsSync(join(resources, 'app-update.yml')),
    electronIcnsAbsent: !existsSync(join(resources, 'electron.icns')),
    legacyNodeModeMarker: existsSync(join(resources, 'helpers', 'legacy-only')),
    dshAppDirEnv: process.env.DSH_APP_DIR ?? null,
    emoonBinEnv: process.env.EMOON_BIN ?? null,
    electronRunAsNode: process.env.ELECTRON_RUN_AS_NODE ?? null,
  }
  writeFileSync(process.env.EMOON_FIXTURE_REPORT, JSON.stringify(report))
  app.exit(0)
} catch (error) {
  writeFileSync(process.env.EMOON_FIXTURE_REPORT + '.error', String(error && error.stack || error))
  app.exit(1)
}
`

async function makeFixture(caseDir) {
  const dshDir = join(caseDir, 'deepseek-harness')
  mkdirSync(join(dshDir, 'apps/desktop'), { recursive: true })
  writeFileSync(join(dshDir, 'package.json'), JSON.stringify({ name: 'deepseek-harness', version: '0.0.1-fixture' }) + '\n')
  writeFileSync(join(dshDir, 'apps/desktop/package.json'), JSON.stringify({ name: '@deepseek-ai/dsh-desktop', version: '0.0.1-fixture', main: 'lib/main.js' }) + '\n')

  const bundle = join(caseDir, 'DeepSeek Harness.app')
  const contents = join(bundle, 'Contents')
  const resources = join(contents, 'Resources')
  const unpacked = join(resources, 'app.asar.unpacked')
  mkdirSync(join(contents, 'MacOS'), { recursive: true })
  mkdirSync(join(contents, 'Frameworks', 'Electron Framework.framework', 'Versions', 'A'), { recursive: true })
  mkdirSync(join(contents, 'Frameworks', 'Electron Helper.app', 'Contents', 'MacOS'), { recursive: true })
  writeFileSync(join(contents, 'Info.plist'), '<?xml version="1.0"?><plist version="1.0"><dict/></plist>\n')
  writeFileSync(join(contents, 'MacOS', 'DeepSeek Harness'), fakeMachO())
  chmodSync(join(contents, 'MacOS', 'DeepSeek Harness'), 0o755)
  writeFileSync(join(contents, 'Frameworks', 'Electron Framework.framework', 'Versions', 'A', 'Electron Framework'), fakeMachO())
  writeFileSync(join(contents, 'Frameworks', 'Electron Helper.app', 'Contents', 'MacOS', 'Electron Helper'), fakeMachO())
  mkdirSync(join(resources, 'runtime', 'primary-runtime', 'dependencies', 'node', 'bin'), { recursive: true })
  mkdirSync(join(resources, 'licenses'), { recursive: true })
  mkdirSync(join(unpacked, 'dsh', 'native'), { recursive: true })
  writeFileSync(join(resources, 'electron.icns'), 'fixture electron icon\n')
  writeFileSync(join(resources, 'resources.pak'), 'fixture chromium resources pak\n')
  writeFileSync(join(resources, 'default_app.asar'), 'fixture electron default app\n')
  writeFileSync(join(resources, 'LICENSE.electron.txt'), 'fixture electron license\n')
  writeFileSync(join(resources, 'LICENSES.chromium.html'), '<html>fixture chromium license</html>\n')
  writeFileSync(join(resources, 'licenses', 'THIRD-PARTY-LICENSES.txt'), 'fixture third party licenses\n')
  writeFileSync(join(resources, 'icon.png'), 'fixture icon\n')
  writeFileSync(join(resources, 'app-update.yml'), 'provider: fixture\n')
  const runtimeNode = join(resources, 'runtime', 'primary-runtime', 'dependencies', 'node', 'bin', 'node')
  writeFileSync(runtimeNode, fakeMachO(CPU_TYPE_ARM64, 'fixture runtime node\n'))
  chmodSync(runtimeNode, 0o755)
  writeFileSync(join(resources, 'runtime', 'versions.json'), '{"node":"fixture","pnpm":"fixture"}\n')
  writeFileSync(join(unpacked, 'dsh', 'native', 'addon.node'), fakeMachO(CPU_TYPE_ARM64, 'napi_register_module_v1\0'))

  const appSource = join(caseDir, 'app-src')
  mkdirSync(join(appSource, 'lib'), { recursive: true })
  mkdirSync(join(appSource, 'native'), { recursive: true })
  mkdirSync(join(appSource, 'node_modules', 'fixture-pkg'), { recursive: true })
  writeFileSync(join(appSource, 'package.json'), JSON.stringify({
    name: '@deepseek-ai/dsh-desktop-fixture', version: '0.0.1-fixture', type: 'module', main: 'lib/main.js',
  }) + '\n')
  writeFileSync(join(appSource, 'lib', 'main.js'), FIXTURE_MAIN)
  writeFileSync(join(appSource, 'native', 'addon.node'), fakeMachO(CPU_TYPE_ARM64, 'napi_register_module_v1\0'))
  writeFileSync(join(appSource, 'node_modules', 'fixture-pkg', 'LICENSE'), 'fixture dependency license\n')
  await asar.createPackageWithOptions(appSource, join(resources, 'app.asar'), { unpack: '**/*.node' })
  return { dshDir, bundle }
}

// The extractor opens cache components without following symlinks; use the
// canonical /private/var path rather than macOS's /var symlink.
const base = mkdtempSync(join(realpathSync(tmpdir()), 'emoon-dsh-build-test-'))
try {
  const caseDir = join(base, 'case')
  mkdirSync(caseDir, { recursive: true })

  // --- usage errors (exit 2) -------------------------------------------------
  for (const [label, args, pattern] of [
    ['missing both', [], /--dsh-dir is required/],
    ['missing out', ['--dsh-dir', caseDir], /--out is required/],
    ['missing value', ['--dsh-dir', caseDir, '--out'], /missing value for --out/],
    ['unknown flag', ['--dsh-dir', caseDir, '--out', join(caseDir, 'x'), '--bogus'], /unknown argument: --bogus/],
    ['bad compression', ['--dsh-dir', caseDir, '--out', join(caseDir, 'x'), '--compression', 'zstd'], /compression must be deflate or store/],
    ['bad level', ['--dsh-dir', caseDir, '--out', join(caseDir, 'x'), '--level', '10'], /level must be an integer 0-9/],
    ['bad level text', ['--dsh-dir', caseDir, '--out', join(caseDir, 'x'), '--level', 'fast'], /level must be an integer 0-9/],
  ]) {
    const result = run(args)
    assert.equal(result.status, 2, `${label}: expected usage exit 2, stderr=${result.stderr}`)
    assert.match(result.stderr, pattern, `${label}: stderr`)
    assert.match(result.stderr, /Usage: scripts\/build_macos_dsh\.sh/, `${label}: usage`)
  }
  const help = run(['--help'])
  assert.equal(help.status, 0)
  assert.match(help.stdout, /--dsh-dir DIR/)

  const { dshDir, bundle } = await makeFixture(caseDir)
  const outDir = join(caseDir, 'out')
  const out = join(outDir, 'dsh')
  const metadata = join(caseDir, 'build-evidence.json')
  const buildArgs = [
    '--dsh-dir', dshDir, '--out', out, '--app', bundle,
    '--runtime-build', RUNTIME_BUILD, '--asar-module', ASAR_MODULE, '--metadata', metadata,
  ]
  const built = run(buildArgs)
  assert.equal(built.status, 0, `build failed:\nSTDOUT:\n${built.stdout}\nSTDERR:\n${built.stderr}`)
  assert.ok(existsSync(out), 'final single file output must exist')
  assert.equal(statSync(out).isFile(), true)
  assert.ok((statSync(out).mode & 0o111) !== 0, 'output must be executable')
  assert.deepEqual(readdirSync(outDir), ['dsh'], 'output directory must contain only the single published file')
  assert.equal(existsSync(join(outDir, '.emoon-relink-anything')), false)
  assert.ok(statSync(out).size > 1000000, 'packed executable must contain the emoon runtime')

  // Independent signature, architecture and strict carrier probe checks.
  const codesign = spawnSync('/usr/bin/codesign', ['--verify', '--strict', '--verbose=2', out], { encoding: 'utf8' })
  assert.equal(codesign.status, 0, codesign.stderr)
  const lipo = spawnSync('/usr/bin/lipo', [out, '-verify_arch', 'arm64'], { encoding: 'utf8' })
  assert.equal(lipo.status, 0, lipo.stderr)
  const probe = spawnSync(PROBE, ['--probe', out], { encoding: 'utf8' })
  assert.equal(probe.status, 0, probe.stderr)
  assert.equal(probe.stdout.trim(), 'valid')
  const signatureInfo = spawnSync('/usr/bin/codesign', ['-dv', '--verbose=4', out], { encoding: 'utf8' })
  assert.match(`${signatureInfo.stderr}${signatureInfo.stdout}`, /Signature=adhoc/)
  assert.match(built.stderr, /relinked dsh:/)
  assert.match(built.stderr, /ad-hoc signed and strictly verified/)

  const evidence = JSON.parse(readFileSync(metadata, 'utf8'))
  assert.equal(evidence.schema, 'emoon.macos-arm64.dsh-build')
  assert.equal(evidence.version, 1)
  assert.equal(evidence.dsh.packaged_during_this_run, false)
  assert.equal(evidence.dsh.desktop_main, 'lib/main.js')
  assert.equal(evidence.dsh.version, '0.0.1-fixture')
  assert.equal(evidence.staging.layout, 'macos')
  assert.equal(evidence.staging.helper.stagedPath, 'resources/helpers/emoon-open-dialog')
  assert.equal(evidence.staging.helper.stagedMode, '0755')
  assert.equal(evidence.staging.verification.helperExecutable, true)
  assert.equal(evidence.staging.verification.electronChromiumArtifactsAbsent, true)
  assert.ok(evidence.staging.nativeModules.length >= 1)
  assert.ok(evidence.staging.nativeModules.filter(entry => entry.active !== false)
    .every(entry => entry.archs.includes('arm64') && entry.nodeApi === true))
  assert.ok(evidence.staging.licenses.count >= 4)
  assert.ok(evidence.staging.excluded.resources.some(entry => entry.path === 'Contents/Resources/electron.icns'))
  assert.ok(evidence.staging.excluded.resources.some(entry => entry.path === 'Contents/Resources/resources.pak'))
  assert.ok(evidence.staging.excluded.resources.some(entry => entry.path === 'Contents/Resources/default_app.asar'))
  assert.ok(evidence.staging.excluded.appBundleEntries.some(entry => entry.path === 'Contents/Frameworks'))
  assert.ok(evidence.staging.excluded.appBundleEntries.some(entry => entry.path === 'Contents/MacOS'))
  assert.equal(evidence.relink.compression, 'deflate')
  assert.equal(evidence.relink.level, 6)
  assert.equal(evidence.relink.codesign_verify_strict, true)
  assert.equal(evidence.relink.arch, 'arm64')
  assert.equal(evidence.relink.probe_result, 'valid')
  assert.equal(evidence.output.path, out)
  assert.equal(evidence.output.size, statSync(out).size)
  assert.equal(evidence.output.sha256, sha256(out))
  assert.equal(evidence.output.single_file, true)
  assert.deepEqual(evidence.output.temp_siblings_remaining, [])
  assert.equal(evidence.runtime.helper.resolution.includes('resources/helpers/emoon-open-dialog'), true)

  // --- Isolated real launch: no dev PATH, no DSH checkout env, fresh HOME ----
  async function launchIsolated(label, expectedHelperMode) {
    const home = join(caseDir, `home-${label}`)
    const tmp = join(caseDir, `tmp-${label}`)
    const reportPath = join(caseDir, `report-${label}.json`)
    mkdirSync(home, { recursive: true })
    mkdirSync(tmp, { recursive: true })
    const launchStarted = performance.now()
    const launched = spawnSync(out, [], {
      cwd: caseDir,
      encoding: 'utf8',
      timeout: 90000,
      env: { HOME: home, TMPDIR: tmp, PATH: '/usr/bin:/bin', EMOON_FIXTURE_REPORT: reportPath },
    })
    launched.elapsedMs = Math.round(performance.now() - launchStarted)
    const errorPath = `${reportPath}.error`
    const detail = existsSync(errorPath) ? readFileSync(errorPath, 'utf8') : ''
    assert.equal(launched.signal, null, `${label}: signal, stderr=${launched.stderr}`)
    assert.equal(launched.status, 0, `${label}: exit=${launched.status}\nSTDOUT:\n${launched.stdout}\nSTDERR:\n${launched.stderr}\nFIXTURE ERROR:\n${detail}`)
    assert.ok(existsSync(reportPath), `${label}: fixture report missing; stdout=${launched.stdout} stderr=${launched.stderr}`)
    const report = JSON.parse(readFileSync(reportPath, 'utf8'))
    const cacheParent = join(realpathSync(home), 'Library', 'Caches', 'emoon', 'packed-v2')
    assert.ok(existsSync(cacheParent), `${label}: packed-v2 cache directory missing at ${cacheParent}`)
    const keys = readdirSync(cacheParent).filter(name => !name.endsWith('.lock'))
    assert.equal(keys.length, 1, `${label}: expected one cache key, got ${keys.join(',')}`)
    const cacheRoot = join(cacheParent, keys[0])
    assert.equal(report.resourcesPath, join(cacheRoot, 'resources'))
    assert.equal(report.appPath, join(cacheRoot, 'resources', 'app'))
    assert.equal(report.isPackaged, true)
    assert.equal(report.helperPath, join(cacheRoot, 'resources', 'helpers', 'emoon-open-dialog'))
    assert.equal(report.helperMode, expectedHelperMode, `${label}: extracted helper must preserve the executable bit`)
    assert.ok((parseInt(report.helperMode, 8) & 0o111) !== 0)
    assert.equal(statSync(report.helperPath).size, report.helperSize)
    assert.equal(report.runtimeNodeExists, true)
    assert.equal(report.unpackedAddonExists, true)
    assert.equal(report.iconExists, true)
    assert.equal(report.updateYmlExists, true)
    assert.equal(report.electronIcnsAbsent, true)
    assert.equal(report.legacyNodeModeMarker, false)
    assert.equal(report.dshAppDirEnv, null)
    assert.equal(report.emoonBinEnv, null)
    assert.equal(report.electronRunAsNode, null)
    return { report, cacheRoot, stdout: launched.stdout, stderr: launched.stderr, launched }
  }
  const cold = await launchIsolated('cold', '0700')
  const cachedHelper = join(cold.cacheRoot, 'resources', 'helpers', 'emoon-open-dialog')
  assert.equal(statSync(cachedHelper).mode & 0o777, 0o700)
  assert.equal(sha256(cachedHelper), evidence.runtime.helper.sha256, 'extracted helper must equal the relink runtime helper')

  // --- Re-running replaces the output atomically and deterministically --------
  const metadata2 = join(caseDir, 'build-evidence-2.json')
  const rebuilt = run([...buildArgs.slice(0, -1), metadata2])
  assert.equal(rebuilt.status, 0, `rebuild failed:\n${rebuilt.stderr}`)
  assert.deepEqual(readdirSync(outDir), ['dsh'], 're-run must not leave temporary siblings')
  assert.equal(spawnSync('/usr/bin/codesign', ['--verify', '--strict', out], { encoding: 'utf8' }).status, 0)
  assert.equal(spawnSync(PROBE, ['--probe', out], { encoding: 'utf8' }).stdout.trim(), 'valid')
  const evidence2 = JSON.parse(readFileSync(metadata2, 'utf8'))
  assert.equal(evidence2.output.size, evidence.output.size)
  assert.equal(evidence2.output.sha256, evidence.output.sha256, 'default deflate relink must be deterministic for identical inputs')
  assert.notEqual(evidence2.output.sha256, undefined)
  const warm = await launchIsolated('warm', '0700')
  assert.equal(warm.report.helperMode, '0700')

  // --- Missing packaged app: invoke the DSH unsigned dir packaging command ---
  // A fake pnpm records the exact command/cwd and materializes the fixture app
  // at DSH's unsigned-artifacts location, so this exercises the script's
  // auto-packaging branch without a second full DSH build.
  const fakeBin = join(caseDir, 'fake-bin')
  mkdirSync(fakeBin, { recursive: true })
  const fakePnpm = join(fakeBin, 'pnpm')
  writeFileSync(fakePnpm, [
    '#!/bin/sh',
    'printf "%s|%s\\n" "$PWD" "$*" >> "$FAKE_PNPM_LOG"',
    'dest="$PWD/.desktop-build/targets/mac-arm64/unsigned-artifacts/mac-arm64"',
    'mkdir -p "$dest"',
    'rm -rf "$dest/DeepSeek Harness.app"',
    'cp -R "$FAKE_PACKAGED_APP" "$dest/DeepSeek Harness.app"',
    'exit 0',
    '',
  ].join('\n'))
  chmodSync(fakePnpm, 0o755)
  const fakeLog = join(caseDir, 'fake-pnpm.log')
  const autoMetadata = join(caseDir, 'build-evidence-auto-package.json')
  const autoOutDir = join(caseDir, 'auto-out')
  const autoOut = join(autoOutDir, 'dsh')
  assert.equal(existsSync(join(dshDir, 'apps/desktop/.desktop-build')), false, 'fixture DSH dir must start without packaged output')
  const auto = run([
    '--dsh-dir', dshDir, '--out', autoOut, '--runtime-build', RUNTIME_BUILD,
    '--asar-module', ASAR_MODULE, '--metadata', autoMetadata,
  ], {
    env: {
      ...process.env,
      DSH_PNPM: fakePnpm,
      FAKE_PNPM_LOG: fakeLog,
      FAKE_PACKAGED_APP: bundle,
    },
  })
  assert.equal(auto.status, 0, `auto-package branch failed:\nSTDOUT:\n${auto.stdout}\nSTDERR:\n${auto.stderr}`)
  assert.match(readFileSync(fakeLog, 'utf8'), /apps\/desktop\|run package:mac:arm64:unsigned -- --dir/)
  const autoEvidence = JSON.parse(readFileSync(autoMetadata, 'utf8'))
  assert.equal(autoEvidence.dsh.packaged_during_this_run, true)
  assert.equal(autoEvidence.dsh.packaging_command, 'pnpm run package:mac:arm64:unsigned -- --dir')
  assert.ok(autoEvidence.dsh.app_bundle.endsWith('/unsigned-artifacts/mac-arm64/DeepSeek Harness.app'))
  assert.ok(existsSync(`${autoMetadata}.package.log`), 'packaging log copied beside metadata')
  assert.deepEqual(readdirSync(autoOutDir), ['dsh'])
  assert.equal(spawnSync(PROBE, ['--probe', autoOut], { encoding: 'utf8' }).stdout.trim(), 'valid')

  // --- Failure after staging (bad relink plan): cleanup + existing output kept
  const badRuntime = join(caseDir, 'bad-runtime')
  const badEmoonDir = join(badRuntime, 'moon/native/release/build/cmd/emoon')
  mkdirSync(badEmoonDir, { recursive: true })
  mkdirSync(join(badRuntime, 'relink'), { recursive: true })
  symlinkSync(join(RUNTIME_BUILD, 'moon/native/release/build/cmd/emoon/emoon.exe'), join(badEmoonDir, 'emoon.exe'))
  symlinkSync(join(RUNTIME_BUILD, 'moon/native/release/build/cmd/emoon/emoon-open-dialog'), join(badEmoonDir, 'emoon-open-dialog'))
  writeFileSync(join(badRuntime, 'relink', 'plan.json'), '{"schema":"invalid"}\n')
  const controlledTmp = join(caseDir, 'controlled-tmp')
  mkdirSync(controlledTmp, { recursive: true })
  const failedOut = join(caseDir, 'failed-out', 'dsh')
  const failed = run([
    '--dsh-dir', dshDir, '--out', failedOut, '--app', bundle,
    '--runtime-build', badRuntime, '--asar-module', ASAR_MODULE,
  ], { env: { ...process.env, TMPDIR: controlledTmp } })
  assert.equal(failed.status, 1, `bad relink plan must fail, stderr=${failed.stderr}`)
  assert.match(failed.stderr, /pack\/relink failed/)
  assert.equal(existsSync(failedOut), false, 'failed build must not publish an output')
  assert.deepEqual(readdirSync(controlledTmp), [], 'failed build must clean its staging directory')
  if (existsSync(join(caseDir, 'failed-out'))) {
    assert.deepEqual(readdirSync(join(caseDir, 'failed-out')), [], 'no temp relink siblings may remain')
  }

  // A failing rebuild over an existing output leaves it byte-for-byte untouched.
  const beforeFailure = sha256(out)
  const overwriteFailure = run([
    '--dsh-dir', dshDir, '--out', out, '--app', bundle,
    '--runtime-build', badRuntime, '--asar-module', ASAR_MODULE,
  ], { env: { ...process.env, TMPDIR: controlledTmp } })
  assert.equal(overwriteFailure.status, 1)
  assert.equal(existsSync(out), true)
  assert.equal(sha256(out), beforeFailure, 'failed rebuild must leave the existing output untouched')
  assert.deepEqual(readdirSync(outDir), ['dsh'])
  assert.deepEqual(readdirSync(controlledTmp), [], 'failed rebuild must clean its staging directory')

  // --- Staging failure cleanup (unresolvable asar module) ---------------------
  const stageFailTmp = join(caseDir, 'stage-fail-tmp')
  mkdirSync(stageFailTmp, { recursive: true })
  const stageFailOut = join(caseDir, 'stage-fail-out', 'dsh')
  const stageFailed = run([
    '--dsh-dir', dshDir, '--out', stageFailOut, '--app', bundle,
    '--runtime-build', RUNTIME_BUILD, '--asar-module', join(caseDir, 'missing-asar.js'),
  ], { env: { ...process.env, TMPDIR: stageFailTmp } })
  assert.equal(stageFailed.status, 1)
  assert.match(stageFailed.stderr, /@electron\/asar module not found/)
  assert.equal(existsSync(stageFailOut), false)
  assert.deepEqual(readdirSync(stageFailTmp), [], 'staging failure must clean its temporary directory')

  console.log(JSON.stringify({
    result: 'macos_dsh_build acceptance PASS',
    output_size: evidence.output.size,
    output_sha256: evidence.output.sha256,
    staging_files: evidence.staging.counts.files,
    staging_bytes: evidence.staging.counts.bytes,
    native_modules: evidence.staging.nativeModules.length,
    licenses: evidence.staging.licenses.count,
    cold_launch_ms: cold.launched.elapsedMs,
    warm_launch_ms: warm.launched.elapsedMs,
    extracted_helper_mode: cold.report.helperMode,
    cache_root: cold.cacheRoot,
  }, null, 2))
} finally {
  rmSync(base, { recursive: true, force: true })
}
