#!/usr/bin/env node
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync,
  statSync, symlinkSync, writeFileSync } from 'node:fs'
import { join, resolve } from 'node:path'
import { pathToFileURL } from 'node:url'

const ROOT = resolve(import.meta.dirname, '../..')
const SCRIPT = join(ROOT, 'scripts/stage_electron_dist.mjs')
import { tmpdir } from 'node:os'
assert.ok(process.argv[2], 'pass the path to the installed @electron/asar module')
const ASAR_MODULE = resolve(process.argv[2])
const SCRATCH = tmpdir()

assert.ok(existsSync(ASAR_MODULE), `required @electron/asar module not found: ${ASAR_MODULE}`)
const imported = await import(pathToFileURL(ASAR_MODULE).href)
const asar = imported.default ?? imported
assert.equal(typeof asar.createPackageWithOptions, 'function')

function writeFakeElf(path, mode = 0o755) {
  writeFileSync(path, Buffer.concat([
    Buffer.from([0x7f, 0x45, 0x4c, 0x46, 2, 1, 1, 0]),
    Buffer.from('fixture executable, not a runnable ELF\n'),
  ]))
  chmodSync(path, mode)
}

async function makeFixture(caseDir) {
  const input = join(caseDir, 'linux-unpacked')
  mkdirSync(join(input, 'resources', 'locales'), { recursive: true })
  writeFakeElf(join(input, 'fixture-app'))
  writeFakeElf(join(input, 'chrome-sandbox'))
  writeFakeElf(join(input, 'chrome_crashpad_handler'))
  writeFakeElf(join(input, 'libEGL.so'))
  writeFileSync(join(input, 'libffmpeg.so'), 'fixture ffmpeg\n')
  writeFileSync(join(input, 'resources.pak'), 'fixture resources pak\n')
  writeFileSync(join(input, 'LICENSE'), 'fixture license\n')
  writeFileSync(join(input, 'LICENSE.electron.txt'), 'fixture electron license\n')
  writeFileSync(join(input, 'LICENSES.chromium.html'), '<html>fixture chromium license</html>\n')
  writeFileSync(join(input, 'resources', 'keep.bin'), 'resource copied beside the archive\n')
  writeFileSync(join(input, 'resources', 'locales', 'en-US.pak'), 'fixture locale\n')
  symlinkSync('fixture-app', join(input, 'exec-alias'))
  symlinkSync('LICENSE', join(input, 'license-copy'))

  const app = join(caseDir, 'app-src')
  mkdirSync(join(app, 'bin'), { recursive: true })
  mkdirSync(join(app, 'native'), { recursive: true })
  writeFileSync(join(app, 'package.json'), JSON.stringify({
    name: 'staged-fixture', version: '1.0.0', main: 'main.js', type: 'module',
  }) + '\n')
  writeFileSync(join(app, 'main.js'), "console.log('staged fixture')\n")
  writeFileSync(join(app, 'aa'), 'archive entry patched by negative tests\n')
  writeFileSync(join(app, 'zz'), 'second archive entry patched by negative tests\n')
  writeFileSync(join(app, 'native', 'addon.node'), 'fixture native addon\n')
  writeFileSync(join(app, 'bin', 'tool.sh'), '#!/bin/sh\nexit 0\n')
  chmodSync(join(app, 'bin', 'tool.sh'), 0o755)
  writeFileSync(join(app, 'bin', 'tool-packed'), '#!/bin/sh\nexit 0\n')
  chmodSync(join(app, 'bin', 'tool-packed'), 0o755)
  await asar.createPackageWithOptions(app, join(input, 'resources', 'app.asar'), { unpack: '*.sh' })
  return input
}

function runStage(input, out) {
  return runStageArgs(['--dir', input, '--out', out, '--asar', ASAR_MODULE])
}

function runStageArgs(args, timeout = 30000) {
  return spawnSync(process.execPath, [SCRIPT, ...args], { encoding: 'utf8', timeout })
}

function mode(path) {
  return statSync(path).mode & 0o777
}

function objectEnd(bytes, start) {
  let depth = 0
  let inString = false
  let escaped = false
  for (let i = start; i < bytes.length; i++) {
    const byte = bytes[i]
    if (inString) {
      if (escaped) escaped = false
      else if (byte === 0x5c) escaped = true
      else if (byte === 0x22) inString = false
      continue
    }
    if (byte === 0x22) inString = true
    else if (byte === 0x7b) depth++
    else if (byte === 0x7d) {
      depth--
      if (depth === 0) return i
    }
  }
  throw Error('patched archive fixture has no object end')
}

function patchArchiveEntry(input, name, value) {
  const archive = join(input, 'resources', 'app.asar')
  const bytes = readFileSync(archive)
  const key = JSON.stringify(name) + ':{'
  const index = bytes.indexOf(key)
  assert.notEqual(index, -1, `archive fixture entry not found: ${name}`)
  const start = index + key.length - 1
  const end = objectEnd(bytes, start)
  const replacement = Buffer.from(JSON.stringify(value))
  assert.ok(replacement.length <= end - start + 1, `replacement too long for ${name}`)
  replacement.copy(bytes, start)
  bytes.fill(0x20, start + replacement.length, end + 1)
  writeFileSync(archive, bytes)
}

function patchEscapingPath(input) {
  const archive = join(input, 'resources', 'app.asar')
  const bytes = readFileSync(archive)
  const needle = Buffer.from('"aa":{')
  const index = bytes.indexOf(needle)
  assert.notEqual(index, -1, 'archive fixture entry aa not found')
  bytes.write('"..":{', index)
  writeFileSync(archive, bytes)
}

function patchMissingPackageJson(input) {
  const archive = join(input, 'resources', 'app.asar')
  const bytes = readFileSync(archive)
  const needle = Buffer.from('"package.json":{')
  const index = bytes.indexOf(needle)
  assert.notEqual(index, -1, 'archive fixture package.json not found')
  bytes.write('"package.jsoq":{', index)
  writeFileSync(archive, bytes)
}

mkdirSync(SCRATCH, { recursive: true })
const base = mkdtempSync(join(SCRATCH, 'acceptance-'))
try {
  const validDir = join(base, 'valid')
  const input = await makeFixture(validDir)
  const out = join(validDir, 'staged')
  const staged = runStage(input, out)
  assert.equal(staged.status, 0, staged.stderr)

  assert.equal(existsSync(join(out, 'fixture-app')), false, 'Electron executable must not be copied')
  assert.equal(existsSync(join(out, 'exec-alias')), false, 'an internal alias must not copy the Electron executable')
  assert.equal(existsSync(join(out, 'resources', 'app.asar')), false, 'app.asar must not be copied')
  assert.equal(readFileSync(join(out, 'license-copy'), 'utf8'), 'fixture license\n')
  assert.ok(statSync(join(out, 'license-copy')).isFile(), 'safe internal links are materialized as files')
  assert.equal(readFileSync(join(out, 'chrome-sandbox'), 'utf8'), readFileSync(join(input, 'chrome-sandbox'), 'utf8'))
  assert.equal(readFileSync(join(out, 'chrome_crashpad_handler'), 'utf8'), readFileSync(join(input, 'chrome_crashpad_handler'), 'utf8'))
  assert.equal(readFileSync(join(out, 'libffmpeg.so'), 'utf8'), 'fixture ffmpeg\n')
  assert.equal(mode(join(out, 'libEGL.so')), 0o755)
  assert.equal(readFileSync(join(out, 'resources.pak'), 'utf8'), 'fixture resources pak\n')
  assert.equal(readFileSync(join(out, 'LICENSE'), 'utf8'), 'fixture license\n')
  assert.equal(readFileSync(join(out, 'LICENSE.electron.txt'), 'utf8'), 'fixture electron license\n')
  assert.equal(readFileSync(join(out, 'LICENSES.chromium.html'), 'utf8'), '<html>fixture chromium license</html>\n')
  assert.equal(readFileSync(join(out, 'resources', 'keep.bin'), 'utf8'), 'resource copied beside the archive\n')
  assert.equal(readFileSync(join(out, 'resources', 'locales', 'en-US.pak'), 'utf8'), 'fixture locale\n')
  assert.equal(JSON.parse(readFileSync(join(out, 'resources', 'app', 'package.json'), 'utf8')).name, 'staged-fixture')
  assert.equal(readFileSync(join(out, 'resources', 'app', 'main.js'), 'utf8'), "console.log('staged fixture')\n")
  assert.equal(readFileSync(join(out, 'resources', 'app', 'native', 'addon.node'), 'utf8'), 'fixture native addon\n')
  assert.equal(readFileSync(join(out, 'resources', 'app', 'bin', 'tool.sh'), 'utf8'), '#!/bin/sh\nexit 0\n')
  assert.equal(readFileSync(join(out, 'resources', 'app', 'bin', 'tool-packed'), 'utf8'), '#!/bin/sh\nexit 0\n')
  assert.equal(mode(join(out, 'chrome-sandbox')), 0o755)
  assert.equal(mode(join(out, 'resources', 'app.asar.unpacked', 'bin', 'tool.sh')), 0o755)
  assert.equal(mode(join(out, 'resources', 'app', 'bin', 'tool.sh')), 0o755)
  assert.equal(mode(join(out, 'resources', 'app', 'bin', 'tool-packed')), 0o755)

  const rerun = runStage(input, out)
  assert.equal(rerun.status, 1, 'an existing output must be rejected')
  assert.match(rerun.stderr, /fresh output|already exists/)

  async function expectReject(name, mutate, pattern) {
    const caseDir = join(base, name)
    const fixture = await makeFixture(caseDir)
    mutate(fixture, caseDir)
    const rejectedOut = join(caseDir, 'staged')
    const result = runStage(fixture, rejectedOut)
    assert.equal(result.status, 1, `${name}: expected rejection, stdout=${result.stdout}`)
    assert.match(result.stderr, pattern, `${name}: stderr`)
    assert.equal(existsSync(rejectedOut), false, `${name}: output created despite rejection`)
  }

  await expectReject('outside-link', (fixture, caseDir) => {
    writeFileSync(join(caseDir, 'outside.txt'), 'outside the input tree\n')
    symlinkSync(join(caseDir, 'outside.txt'), join(fixture, 'resources', 'outside-link'))
  }, /outside link/)

  await expectReject('missing-link', (fixture) => {
    symlinkSync('absent-target', join(fixture, 'missing-link'))
  }, /missing link/)

  await expectReject('link-cycle', (fixture) => {
    symlinkSync('b', join(fixture, 'a'))
    symlinkSync('a', join(fixture, 'b'))
  }, /link cycle/)

  await expectReject('copy-recursion-cycle', (fixture) => {
    mkdirSync(join(fixture, 'nested'))
    symlinkSync('..', join(fixture, 'nested', 'up'))
  }, /link cycle/)

  await expectReject('archive-escaping-path', (fixture) => {
    patchEscapingPath(fixture)
  }, /escaping path/)

  await expectReject('archive-outside-link', (fixture) => {
    patchArchiveEntry(fixture, 'aa', { link: '/outside' })
  }, /outside link/)

  await expectReject('archive-escaping-link', (fixture) => {
    patchArchiveEntry(fixture, 'aa', { link: '../outside' })
  }, /escaping path/)

  await expectReject('archive-missing-link', (fixture) => {
    patchArchiveEntry(fixture, 'aa', { link: 'x' })
  }, /missing link/)

  await expectReject('archive-link-cycle', (fixture) => {
    patchArchiveEntry(fixture, 'aa', { link: 'zz' })
    patchArchiveEntry(fixture, 'zz', { link: 'aa' })
  }, /link cycle/)

  await expectReject('missing-package-json', (fixture) => {
    patchMissingPackageJson(fixture)
  }, /app\/package\.json/)

  // macOS .app fixture: Contents/Frameworks and Contents/MacOS carry the
  // Electron runtime and must never be staged; only Resources are materialized.
  const CPU_TYPE_ARM64 = 0x0100000c
  const CPU_TYPE_X86_64 = 0x01000007
  function fakeMachO(cpuType = CPU_TYPE_ARM64, extra = '') {
    const header = Buffer.alloc(32)
    header.writeUInt32LE(0xfeedfacf, 0)
    header.writeUInt32LE(cpuType, 4)
    header.writeUInt32LE(3, 8)
    header.writeUInt32LE(0x85, 12)
    header.writeUInt32LE(0, 16)
    header.writeUInt32LE(0, 20)
    header.writeUInt32LE(0, 24)
    header.writeUInt32LE(0, 28)
    return Buffer.concat([header, Buffer.from(extra)])
  }
  async function makeMacFixture(caseDir, { addonCpu = CPU_TYPE_ARM64, main = 'lib/main.js', omitMain = false } = {}) {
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
    mkdirSync(join(unpacked, 'bin'), { recursive: true })
    writeFileSync(join(contents, 'Frameworks', 'Electron Framework.framework', 'Versions', 'A', 'Info.plist'), 'framework\n')
    // Electron/Chromium runtime payloads that may appear in Resources are excluded.
    writeFileSync(join(resources, 'electron.icns'), 'fixture electron icon\n')
    writeFileSync(join(resources, 'resources.pak'), 'fixture chromium resources pak\n')
    writeFileSync(join(resources, 'icudtl.dat'), 'fixture icu data\n')
    writeFileSync(join(resources, 'default_app.asar'), 'fixture electron default app\n')
    // License notices and application resources are kept.
    writeFileSync(join(resources, 'LICENSE.electron.txt'), 'fixture electron license\n')
    writeFileSync(join(resources, 'LICENSES.chromium.html'), '<html>fixture chromium license</html>\n')
    writeFileSync(join(resources, 'licenses', 'THIRD-PARTY-LICENSES.txt'), 'fixture third party licenses\n')
    writeFileSync(join(resources, 'icon.png'), 'fixture icon\n')
    writeFileSync(join(resources, 'app-update.yml'), 'provider: fixture\n')
    const runtimeNode = join(resources, 'runtime', 'primary-runtime', 'dependencies', 'node', 'bin', 'node')
    writeFileSync(runtimeNode, fakeMachO(CPU_TYPE_ARM64, 'fixture runtime node\n'))
    chmodSync(runtimeNode, 0o755)
    writeFileSync(join(resources, 'runtime', 'versions.json'), '{"node":"fixture","pnpm":"fixture"}\n')
    const unpackedAddon = join(unpacked, 'dsh', 'native', 'addon.node')
    writeFileSync(unpackedAddon, fakeMachO(addonCpu, 'napi_register_module_v1\0'))
    const unpackedScript = join(unpacked, 'bin', 'tool.sh')
    writeFileSync(unpackedScript, '#!/bin/sh\nexit 0\n')
    chmodSync(unpackedScript, 0o755)

    const appSource = join(caseDir, 'mac-app-src')
    mkdirSync(join(appSource, 'lib'), { recursive: true })
    mkdirSync(join(appSource, 'renderer'), { recursive: true })
    mkdirSync(join(appSource, 'native'), { recursive: true })
    mkdirSync(join(appSource, 'native', 'prebuilds', 'win32-x64'), { recursive: true })
    mkdirSync(join(appSource, 'bin'), { recursive: true })
    mkdirSync(join(appSource, 'node_modules', 'fixture-pkg'), { recursive: true })
    writeFileSync(join(appSource, 'package.json'), JSON.stringify({
      name: '@deepseek-ai/dsh-desktop-fixture', version: '0.0.1-fixture', main, type: 'module',
    }) + '\n')
    if (!omitMain) writeFileSync(join(appSource, 'lib', 'main.js'), "console.log('mac staged fixture')\n")
    writeFileSync(join(appSource, 'renderer', 'welcome.html'), '<!doctype html><title>fixture</title>\n')
    writeFileSync(join(appSource, 'native', 'addon.node'), fakeMachO(addonCpu, 'napi_register_module_v1\0'))
    writeFileSync(join(appSource, 'native', 'prebuilds', 'win32-x64', 'foreign.node'), fakeMachO(CPU_TYPE_X86_64, 'napi_register_module_v1\0'))
    writeFileSync(join(appSource, 'bin', 'tool.sh'), '#!/bin/sh\nexit 0\n')
    chmodSync(join(appSource, 'bin', 'tool.sh'), 0o755)
    writeFileSync(join(appSource, 'bin', 'runtime-tool'), '#!/bin/sh\nexit 0\n')
    chmodSync(join(appSource, 'bin', 'runtime-tool'), 0o755)
    writeFileSync(join(appSource, 'node_modules', 'fixture-pkg', 'LICENSE'), 'fixture dependency license\n')
    await asar.createPackageWithOptions(appSource, join(resources, 'app.asar'), { unpack: '**/*.{node,sh}' })
    return { bundle, resources, unpacked }
  }
  async function makeHelper(caseDir, name = 'emoon-open-dialog', mode = 0o755) {
    const dir = join(caseDir, 'built-helper')
    mkdirSync(dir, { recursive: true })
    const helper = join(dir, name)
    writeFileSync(helper, fakeMachO(CPU_TYPE_ARM64, 'fixture dialog helper\n'))
    chmodSync(helper, mode)
    return helper
  }
  function walkFiles(root, prefix = '') {
    const result = []
    for (const name of readdirSync(join(root, prefix)).sort()) {
      const rel = prefix ? `${prefix}/${name}` : name
      const stat = statSync(join(root, rel))
      if (stat.isDirectory()) result.push(...walkFiles(root, rel))
      else result.push(rel)
    }
    return result
  }

  {
    const caseDir = join(base, 'mac-valid')
    const { bundle, resources } = await makeMacFixture(caseDir)
    const helper = await makeHelper(caseDir)
    const dryOut = join(caseDir, 'dry-staged')
    const dryMetadata = join(caseDir, 'dry-metadata.json')
    const dry = runStageArgs([
      '--dir', bundle, '--out', dryOut, '--asar', ASAR_MODULE,
      '--platform', 'macos', '--helper', helper, '--dry-run', '--metadata', dryMetadata,
    ])
    assert.equal(dry.status, 0, dry.stderr)
    assert.equal(existsSync(dryOut), false, 'dry-run must not create the output directory')
    const dryReport = JSON.parse(dry.stdout)
    assert.equal(dryReport.layout, 'macos')
    assert.equal(dryReport.dryRun, true)
    assert.equal(dryReport.helper.stagedPath, 'resources/helpers/emoon-open-dialog')
    assert.ok(dryReport.planned.copiedFiles >= 8)
    assert.ok(dryReport.excluded.resources.some(entry => entry.path === 'Contents/Resources/electron.icns'))
    assert.ok(dryReport.excluded.resources.some(entry => entry.path === 'Contents/Resources/resources.pak'))
    assert.ok(dryReport.excluded.resources.some(entry => entry.path === 'Contents/Resources/default_app.asar'))
    assert.ok(dryReport.excluded.appBundleEntries.some(entry => entry.path === 'Contents/Frameworks'))
    assert.ok(dryReport.excluded.appBundleEntries.some(entry => entry.path === 'Contents/MacOS'))
    assert.deepEqual(JSON.parse(readFileSync(dryMetadata, 'utf8')), dryReport)

    const out = join(caseDir, 'staged')
    const metadata = join(caseDir, 'stage-metadata.json')
    const staged = runStageArgs([
      '--dir', bundle, '--out', out, '--asar', ASAR_MODULE,
      '--helper', helper, '--metadata', metadata,
    ])
    assert.equal(staged.status, 0, staged.stderr)
    assert.deepEqual(readdirSync(out), ['resources'])
    for (const absent of ['Frameworks', 'MacOS', '_CodeSignature', 'Info.plist']) {
      assert.equal(existsSync(join(out, absent)), false, `mac stage must not copy ${absent}`)
      assert.equal(existsSync(join(out, 'resources', absent)), false, `mac stage must not copy resources/${absent}`)
    }
    const stagedFiles = walkFiles(out)
    for (const rel of stagedFiles) {
      assert.doesNotMatch(rel, /(?:^|\/)(?:Electron Framework\.framework|Electron Helper[^/]*\.app|Electron\.app|Electron Framework|electron\.icns|resources\.pak|icudtl\.dat|default_app\.asar)(?:\/|$)/,
        `Electron/Chromium runtime artifact leaked into staging: ${rel}`)
    }
    assert.equal(readFileSync(join(out, 'resources', 'app', 'package.json'), 'utf8').includes('@deepseek-ai/dsh-desktop-fixture'), true)
    assert.equal(JSON.parse(readFileSync(join(out, 'resources', 'app', 'package.json'), 'utf8')).main, 'lib/main.js')
    assert.match(readFileSync(join(out, 'resources', 'app', 'lib', 'main.js'), 'utf8'), /mac staged fixture/)
    assert.equal(mode(join(out, 'resources', 'app', 'bin', 'tool.sh')), 0o755)
    assert.equal(mode(join(out, 'resources', 'app', 'bin', 'runtime-tool')), 0o755)
    assert.equal(mode(join(out, 'resources', 'app', 'native', 'addon.node')), 0o644)
    assert.equal(mode(join(out, 'resources', 'app.asar.unpacked', 'bin', 'tool.sh')), 0o755)
    assert.equal(mode(join(out, 'resources', 'app.asar.unpacked', 'dsh', 'native', 'addon.node')), 0o644)
    assert.equal(existsSync(join(out, 'resources', 'app.asar')), false, 'app.asar must be materialized, not copied')
    assert.equal(mode(join(out, 'resources', 'runtime', 'primary-runtime', 'dependencies', 'node', 'bin', 'node')), 0o755)
    assert.equal(readFileSync(join(out, 'resources', 'app-update.yml'), 'utf8'), 'provider: fixture\n')
    assert.equal(readFileSync(join(out, 'resources', 'LICENSE.electron.txt'), 'utf8'), 'fixture electron license\n')
    assert.equal(readFileSync(join(out, 'resources', 'LICENSES.chromium.html'), 'utf8'), '<html>fixture chromium license</html>\n')
    assert.equal(readFileSync(join(out, 'resources', 'licenses', 'THIRD-PARTY-LICENSES.txt'), 'utf8'), 'fixture third party licenses\n')
    const stagedHelper = join(out, 'resources', 'helpers', 'emoon-open-dialog')
    assert.ok(statSync(stagedHelper).isFile())
    assert.equal(mode(stagedHelper), 0o755)
    assert.match(readFileSync(stagedHelper).toString('latin1'), /fixture dialog helper/)

    const report = JSON.parse(readFileSync(metadata, 'utf8'))
    assert.equal(report.layout, 'macos')
    assert.equal(report.dryRun, false)
    assert.equal(report.counts.files, stagedFiles.length)
    assert.equal(report.helper.mode, '0755')
    assert.equal(report.helper.stagedMode, '0755')
    assert.equal(report.helper.stagedPath, 'resources/helpers/emoon-open-dialog')
    assert.equal(report.package.name, '@deepseek-ai/dsh-desktop-fixture')
    assert.equal(report.package.main, 'lib/main.js')
    assert.equal(report.package.entryExists, true)
    assert.ok(report.asar.unpackedFiles >= 2)
    assert.ok(report.licenses.count >= 4, 'licenses inside app and resources are reported')
    const activeModules = report.nativeModules.filter(entry => entry.active !== false)
    const inactiveModules = report.nativeModules.filter(entry => entry.active === false)
    assert.ok(activeModules.length >= 2)
    assert.ok(activeModules.every(entry => entry.format === 'mach-o' && entry.archs.includes('arm64') && entry.nodeApi))
    assert.equal(inactiveModules.length, 2, 'foreign-platform prebuild is recorded in materialized app and asar.unpacked only as inactive package data')
    assert.ok(inactiveModules.every(entry => /prebuilds\/win32-x64\/foreign\.node$/.test(entry.path)))
    assert.deepEqual(inactiveModules[0].archs, ['x86_64'])
    assert.equal(report.verification.inactiveForeignPrebuilds, 2)
    assert.equal(report.verification.electronChromiumArtifactsAbsent, true)
    assert.equal(report.verification.helperExecutable, true)
    assert.ok(report.excluded.appBundleEntries.some(entry => entry.path === 'Contents/Frameworks'))

    const rerun = runStageArgs(['--dir', bundle, '--out', out, '--asar', ASAR_MODULE, '--helper', helper])
    assert.equal(rerun.status, 1, 'an existing macOS output must be rejected')
    assert.match(rerun.stderr, /fresh output|already exists/)

    // A Resources directory input is accepted and resolves the enclosing bundle.
    const resourcesOut = join(caseDir, 'staged-from-resources')
    const fromResources = runStageArgs(['--dir', resources, '--out', resourcesOut, '--asar', ASAR_MODULE])
    assert.equal(fromResources.status, 0, fromResources.stderr)
    assert.ok(existsSync(join(resourcesOut, 'resources', 'app', 'package.json')))
    assert.equal(existsSync(join(resourcesOut, 'resources', 'helpers')), false)
  }

  {
    const caseDir = join(base, 'mac-wrong-arch')
    const { bundle } = await makeMacFixture(caseDir, { addonCpu: CPU_TYPE_X86_64 })
    const helper = await makeHelper(caseDir)
    const out = join(caseDir, 'staged')
    const rejected = runStageArgs(['--dir', bundle, '--out', out, '--asar', ASAR_MODULE, '--helper', helper])
    assert.equal(rejected.status, 1, 'an x86_64-only native module must be rejected for macOS arm64 staging')
    assert.match(rejected.stderr, /native module is not arm64/)
    assert.equal(existsSync(out), false, 'rejected output must be cleaned')
  }

  {
    const caseDir = join(base, 'mac-helper-mode')
    const { bundle } = await makeMacFixture(caseDir)
    const helper = await makeHelper(caseDir, 'emoon-open-dialog', 0o644)
    const out = join(caseDir, 'staged')
    const rejected = runStageArgs(['--dir', bundle, '--out', out, '--asar', ASAR_MODULE, '--helper', helper])
    assert.equal(rejected.status, 1)
    assert.match(rejected.stderr, /helper must be executable/)
    assert.equal(existsSync(out), false)
  }

  {
    const caseDir = join(base, 'mac-missing-entry')
    const { bundle } = await makeMacFixture(caseDir, { omitMain: true })
    const out = join(caseDir, 'staged')
    const rejected = runStageArgs(['--dir', bundle, '--out', out, '--asar', ASAR_MODULE])
    assert.equal(rejected.status, 1)
    assert.match(rejected.stderr, /missing application entry point/)
    assert.equal(existsSync(out), false, 'missing entry output must be cleaned')
  }

  {
    const caseDir = join(base, 'mac-platform-mismatch')
    const { bundle } = await makeMacFixture(caseDir)
    const out = join(caseDir, 'staged')
    const rejected = runStageArgs(['--dir', bundle, '--out', out, '--asar', ASAR_MODULE, '--platform', 'linux'])
    assert.equal(rejected.status, 1)
    assert.match(rejected.stderr, /does not match input layout/)
    assert.equal(existsSync(out), false)
  }

  console.log('stage_electron_dist acceptance PASS')
} finally {
  rmSync(base, { recursive: true, force: true })
}
