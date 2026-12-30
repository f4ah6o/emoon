import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

test('CP98 expected front geometry uses integer zero and exact nonzero offsets', () => {
  const source=readFileSync(new URL('./x11-cp21.mjs',import.meta.url),'utf8')
  // Exercise the actual runner expression, not a second implementation.
  const line=source.match(/^        assert\.deepEqual\(\[f\.boxes\.front\.x,f\.boxes\.front\.y,f\.boxes\.front\.width,f\.boxes\.front\.height\],(\[[^\n]+\])\)$/m)
  assert.ok(line,'expected exact CP98 front geometry assertion')
  const expected=Function('inn','out','return '+line[1])
  assert.deepEqual([0,0,240,70],expected(0,0))
  assert.deepEqual([0,-85,240,70],expected(85,0))
  assert.deepEqual([0,-105,240,70],expected(85,20))
  assert.throws(()=>assert.deepEqual([0,-104,240,70],expected(85,20)),{code:'ERR_ASSERTION'})
})
