import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

test('CP56 fractional and CP58 image fixtures route to their own strict assertions', () => {
  const source=readFileSync(new URL('./x11-cp21.mjs',import.meta.url),'utf8')
  // Both scenarios share the runner and startup diagnostics, not box names
  // or strict pixel expectations. Make the assertion branch routing explicit.
  const fractional=source.match(/^      if\(([^\n]+)\)\{\n        const offsets=\[0,40,40,40,0,0,0\]/m)
  const sizing=source.match(/^      if\(([^\n]+)\)\{\n        const large=i===2\|\|i===3/m)
  assert.ok(fractional && sizing)
  assert.equal(fractional[1],"name==='cp56-fractional-svg'")
  assert.equal(sizing[1],"name==='cp58-image-sizing'")
})
