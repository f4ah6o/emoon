import { test } from 'node:test'
import assert from 'node:assert/strict'
import { evaluateGpuiProvenance, parseGpuiDeclaredVersion, parseMoonTreeGpuiLine } from './resolve_gpui_provenance.mjs'

const SHA_OK = 'a'.repeat(40)
const SHA_OTHER = 'b'.repeat(40)

test('parseGpuiDeclaredVersion reads moon.mod DSL (not JSON)', () => {
  const txt = 'import {\n  "mizchi/crater-core@0.19.3",\n  "f4ah6o/gpui@0.10.10",\n}\n'
  assert.equal(parseGpuiDeclaredVersion(txt), '0.10.10')
  assert.equal(parseGpuiDeclaredVersion('name = "x"'), null)
})

test('parseMoonTreeGpuiLine distinguishes local workspace member vs registry fallback', () => {
  const localTree = 'f4ah6o/emoon@0.1.0 (local /tmp/ws/emoon) [workspace member]:\n├─ f4ah6o/gpui -> f4ah6o/gpui@0.10.11 (local /tmp/ws/gpui.mbt) [workspace member]\n'
  const parsedLocal = parseMoonTreeGpuiLine(localTree)
  assert.equal(parsedLocal.found, true)
  assert.equal(parsedLocal.resolvedVersion, '0.10.11')
  assert.equal(parsedLocal.resolvedSource, 'local')
  assert.equal(parsedLocal.resolvedPath, '/tmp/ws/gpui.mbt')

  const regTree = 'f4ah6o/emoon@0.1.0:\n├─ f4ah6o/gpui -> f4ah6o/gpui@0.10.10\n'
  const parsedReg = parseMoonTreeGpuiLine(regTree)
  assert.equal(parsedReg.found, true)
  assert.equal(parsedReg.resolvedVersion, '0.10.10')
  assert.equal(parsedReg.resolvedSource, 'registry')
  assert.equal(parsedReg.resolvedPath, null)
})

test('evaluateGpuiProvenance rejects registry fallback, wrong path, dirty tree, and SHA mismatch', () => {
  const moonModText = 'import {\n  "f4ah6o/gpui@0.10.10",\n}\n'
  const regTree = '├─ f4ah6o/gpui -> f4ah6o/gpui@0.10.10\n'
  const rReg = evaluateGpuiProvenance({ moonModText, moonTreeText: regTree, requireLocal: true })
  assert.equal(rReg.ok, false)
  assert.ok(rReg.errors.some(e => e.includes('resolved from registry')))

  const localTree = `├─ f4ah6o/gpui -> f4ah6o/gpui@0.10.11 (local ${process.cwd()}) [workspace member]\n`
  const rOk = evaluateGpuiProvenance({
    moonModText,
    moonTreeText: localTree,
    expectedLocalDir: process.cwd(),
    expectedSha: SHA_OK,
    gitCollector: () => ({ sourceSha: SHA_OK, dirty: false, diffDigest: null }),
  })
  assert.equal(rOk.ok, true, rOk.errors.join('; '))
  assert.equal(rOk.declaredVersion, '0.10.10')
  assert.equal(rOk.resolvedVersion, '0.10.11')
  assert.equal(rOk.resolvedSha, SHA_OK)

  const rDirty = evaluateGpuiProvenance({
    moonModText,
    moonTreeText: localTree,
    expectedLocalDir: process.cwd(),
    expectedSha: SHA_OK,
    gitCollector: () => ({ sourceSha: SHA_OK, dirty: true, diffDigest: 'c'.repeat(64) }),
  })
  assert.equal(rDirty.ok, false)
  assert.ok(rDirty.errors.some(e => e.includes('dirty')))

  const rSha = evaluateGpuiProvenance({
    moonModText,
    moonTreeText: localTree,
    expectedLocalDir: process.cwd(),
    expectedSha: SHA_OK,
    gitCollector: () => ({ sourceSha: SHA_OTHER, dirty: false, diffDigest: null }),
  })
  assert.equal(rSha.ok, false)
  assert.ok(rSha.errors.some(e => e.includes('SHA mismatch')))
})
