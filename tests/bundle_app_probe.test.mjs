import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import test from 'node:test'
import { fileURLToPath } from 'node:url'

const script = fileURLToPath(new URL('../scripts/bundle_app_probe.mjs', import.meta.url))
const source = "import 'electron'; import './addon.node'; throw Error('never execute')"

function fixture(t) {
  const root = mkdtempSync(join(tmpdir(), 'bundle probe-'))
  t.after(() => rmSync(root, { recursive: true, force: true }))
  mkdirSync(join(root, 'app/lib'), { recursive: true })
  writeFileSync(join(root, 'app/lib/main.js'), source)
  function run(entry, out) {
    return spawnSync(process.execPath, [script, 'app', entry, out], { cwd: root, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] })
  }
  return { root, run }
}

test('rejects unsafe paths before creating output', t => {
  const { root, run } = fixture(t)
  symlinkSync('app/lib', join(root, 'alias'))
  writeFileSync(join(root, 'other.js'), source)
  symlinkSync('../other.js', join(root, 'app/link.js'))
  mkdirSync(join(root, 'existing'))
  for (const entry of ['../other.js', join(root, 'app/lib/main.js'), 'link.js', 'missing.js'])
    assert.equal(run(entry, 'out').status, 1)
  for (const out of ['app/out', 'alias/out', 'existing'])
    assert.equal(run('lib/main.js', out).status, 1)
  for (const path of ['out', 'app/out', 'alias/out', 'existing/main.mjs'])
    assert.equal(existsSync(join(root, path)), false)
})

test('bundles twice without executing or replacing the entry', {
  skip: spawnSync('esbuild', ['--version'], { stdio: 'ignore' }).error?.code === 'ENOENT' && 'requires trusted esbuild on PATH',
}, t => {
  const { root, run } = fixture(t)
  const read = path => readFileSync(join(root, path), 'utf8')
  for (const dir of ['one', 'two']) {
    const result = run('lib/main.js', dir)
    assert.equal(result.status, 0, result.stderr)
  }
  for (const file of ['main.mjs', 'metafile.json'])
    assert.equal(read('one/' + file), read('two/' + file))
  const output = JSON.parse(read('one/metafile.json')).outputs['main.mjs']
  assert.deepEqual(output.imports.filter(i => i.external).map(i => i.path), ['electron', './addon.node'])
  assert.equal(read('app/lib/main.js'), source)
})

test('passes an explicit file and checkpoint flags to esbuild, propagates failure', t => {
  const { root } = fixture(t)
  writeFileSync(join(root, 'esbuild'), `#!/bin/sh
printf '%s\\n' "$@" > ../args
exit 7
`, { mode: 0o700 })
  const result = spawnSync(process.execPath, [script, 'app', 'lib/main.js', 'out'],
    { cwd: root, env: { PATH: root } })
  assert.equal(result.status, 1)
  assert.deepEqual(readFileSync(join(root, 'args'), 'utf8').trim().split('\n'), [
    './lib/main.js', '--bundle', '--platform=node', '--target=node24', '--format=esm',
    '--external:electron', '--external:*.node', '--outfile=' + join(root, 'out/main.mjs'),
    '--metafile=' + join(root, 'out/metafile.json'),
  ])
})
