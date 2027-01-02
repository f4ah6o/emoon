import test from 'node:test'
import assert from 'node:assert/strict'
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { CACHE_DIR_NAME, CACHE_HEADER, CACHE_URL, isEsmFile, loadTransform, precompileEsm } from '../precompile_esm.mjs'

const transform = loadTransform()

function fixture() {
  const root = mkdtempSync(join(tmpdir(), 'emoon-esm-cache-test-'))
  const app = join(root, 'app')
  mkdirSync(join(app, 'sub'), { recursive: true })
  writeFileSync(join(app, 'package.json'), JSON.stringify({ type: 'module' }))
  writeFileSync(join(app, 'main.mjs'), "import { x } from './dep.mjs'; export const y = x + import.meta.url;\n")
  writeFileSync(join(app, 'dep.mjs'), 'export const x = 41;\n')
  writeFileSync(join(app, 'entry-only.mjs'), 'export const v = import.meta.main;\n')
  writeFileSync(join(app, 'sub', 'package.json'), JSON.stringify({ type: 'commonjs' }))
  writeFileSync(join(app, 'sub', 'a.js'), 'module.exports = 1;\n')
  writeFileSync(join(app, 'plain.js'), 'export const plain = 1;\n')
  writeFileSync(join(app, 'data.json'), '{}\n')
  return { root, app }
}

test('precompileEsm caches only ESM files and matches the live transform', () => {
  const { root, app } = fixture()
  try {
    const stats = precompileEsm(app, { log: false })
    assert.equal(stats.errors.length, 0)
    assert.equal(stats.esm, 4)
    assert.equal(stats.cached, 4)
    const cache = join(app, CACHE_DIR_NAME)
    assert.ok(existsSync(join(cache, 'main.mjs.n')))
    assert.ok(existsSync(join(cache, 'main.mjs.e')), 'entry variant is stored when it differs')
    assert.ok(existsSync(join(cache, 'dep.mjs.n')))
    assert.ok(!existsSync(join(cache, 'dep.mjs.e')), 'identical entry variant is not duplicated')
    assert.ok(existsSync(join(cache, 'plain.js.n')))
    assert.ok(!existsSync(join(cache, 'sub', 'a.js.n')), 'CJS under a commonjs package is skipped')
    assert.ok(!existsSync(join(cache, 'data.json.n')))
    for (const [rel, isEntry, cachedFile] of [
      ['main.mjs', false, 'main.mjs.n'],
      ['main.mjs', true, 'main.mjs.e'],
      ['dep.mjs', false, 'dep.mjs.n'],
      ['dep.mjs', true, 'dep.mjs.n'],
      ['entry-only.mjs', true, 'entry-only.mjs.e'],
    ]) {
      const actualUrl = 'file:///extracted/app/' + rel
      const raw = readFileSync(join(cache, cachedFile), 'utf8')
      assert.ok(raw.startsWith(CACHE_HEADER))
      let body = raw.slice(CACHE_HEADER.length)
      const sentinel = JSON.stringify(CACHE_URL)
      if (body.includes(sentinel)) body = body.split(sentinel).join(JSON.stringify(actualUrl))
      const src = readFileSync(join(app, rel), 'utf8')
      const expected = transform(src, actualUrl, false, isEntry)
      assert.equal(body, expected, `${rel} entry=${isEntry} cache matches live transform`)
    }
  } finally {
    rmSync(root, { recursive: true, force: true })
  }
})

test('isEsmFile follows nearest package.json type and extensions', () => {
  const cache = new Map()
  assert.equal(isEsmFile('/a/b.mjs', cache), true)
  assert.equal(isEsmFile('/a/b.cjs', cache), false)
  assert.equal(isEsmFile('/a/b.json', cache), false)
  const { root, app } = fixture()
  try {
    assert.equal(isEsmFile(join(app, 'plain.js'), cache), true)
    assert.equal(isEsmFile(join(app, 'sub', 'a.js'), cache), false)
  } finally {
    rmSync(root, { recursive: true, force: true })
  }
})

test('runtime loader cache constants match the precompile tool', () => {
  const vfsPath = fileURLToPath(new URL('../../cmd/emoon/heme_main_vfs.mbt', import.meta.url))
  const vfs = readFileSync(vfsPath, 'utf8')
  assert.ok(vfs.includes("'/*emoon-esm-cache-v1*/\\n'"), 'header literal matches CACHE_HEADER')
  assert.ok(vfs.includes("'" + CACHE_URL + "'"), 'sentinel literal matches CACHE_URL')
  assert.equal(CACHE_HEADER, '/*emoon-esm-cache-v1*/\n')
})

test('manifest mode caches only listed startup modules and tolerates stale paths', () => {
  const { root, app } = fixture()
  try {
    const stats = precompileEsm(app, { log: false, manifest: ['main.mjs', 'dep.mjs', 'gone.mjs', '../escape.mjs'] })
    assert.equal(stats.errors.length, 0)
    assert.equal(stats.cached, 2)
    assert.equal(stats.missing, 2)
    assert.ok(existsSync(join(app, CACHE_DIR_NAME, 'main.mjs.n')))
    assert.ok(existsSync(join(app, CACHE_DIR_NAME, 'dep.mjs.n')))
    assert.ok(!existsSync(join(app, CACHE_DIR_NAME, 'plain.js.n')))
  } finally {
    rmSync(root, { recursive: true, force: true })
  }
})
