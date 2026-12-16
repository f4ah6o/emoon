#!/usr/bin/env node
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync,
  statSync, symlinkSync, writeFileSync } from 'node:fs'
import { join, resolve } from 'node:path'
import { pathToFileURL } from 'node:url'

const ROOT = resolve(import.meta.dirname, '../..')
const SCRIPT = join(ROOT, 'scripts/stage_electron_dist.mjs')
import { tmpdir } from 'node:os'
assert.ok(process.argv[2], 'pass the path to the installed @electron/asar module')
const ASAR_MODULE = resolve(process.argv[2])
const SCRATCH = tmpdir()

if (process.platform !== 'linux') {
  console.log('stage_electron_dist test skipped: requires Linux')
  process.exit(0)
}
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
  return spawnSync(process.execPath, [
    SCRIPT, '--dir', input, '--out', out, '--asar', ASAR_MODULE,
  ], { encoding: 'utf8', timeout: 10000 })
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

  console.log('stage_electron_dist acceptance PASS')
} finally {
  rmSync(base, { recursive: true, force: true })
}
