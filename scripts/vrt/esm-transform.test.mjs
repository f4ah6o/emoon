import test from 'node:test'
import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'

function loadTransform() {
  const src = readFileSync(new URL('../../heme_renderer/heme_renderer.mbt', import.meta.url), 'utf8')
  const lines = src.split('\n')
  const start = lines.findIndex(l => l.startsWith('pub fn esm_transform_js()'))
  assert.ok(start >= 0, 'esm_transform_js not found')
  const body = []
  for (let i = start + 1; i < lines.length; i++) {
    const l = lines[i]
    if (l.startsWith('}')) break
    const m = /^\s*#\|\s?(.*)$/.exec(l)
    if (m) body.push(m[1])
  }
  return new Function(body.join('\n') + '\nreturn transformEsm;')()
}
const transformEsm = loadTransform()
const compile = (code) => new Function('__exports', '__emoonImport', '__emoonDynImport', code)
const mod = (source, imp = {}) => {
  const out = transformEsm(source, 'file:///test/entry.mjs', false, true)
  const fn = compile(out)
  const exports = {}
  fn(exports, (_parent, spec) => imp[spec] ?? {}, () => {})
  return { out, exports }
}

test('live binding is still rewritten for reads and object shorthand', () => {
  const { out } = mod("import { x } from './m.js'; export function f(){ return [x, { x }]; }", { './m.js': { x: 7 } })
  assert.match(out, /__emoonMod0\["x"\]/)
  compile(out)
})

test('destructuring shadowing of an imported name compiles and stays local', () => {
  const { out, exports } = mod("import { x } from './m.js'; export function f(o){ const { x } = o; return x; } export function g(a){ const [x] = a; return x; } export function h(o){ const { y: x } = o; return x; }", { './m.js': { x: 1 } })
  assert.doesNotThrow(() => compile(out))
  assert.equal(exports.f({ x: 2 }), 2)
  assert.equal(exports.g([3]), 3)
  assert.equal(exports.h({ y: 4 }), 4)
})

test('catch and for-of destructuring bindings compile', () => {
  const { out } = mod("import { x } from './m.js'; try { throw { x: 1 }; } catch ({ x }) { x; } for (const { x } of []) { x; }", { './m.js': { x: 9 } })
  assert.doesNotThrow(() => compile(out))
})

test('throw object literal containing imported shorthand stays object literal', () => {
  const { out } = mod("import { x } from './m.js'; export function f(){ throw { x }; }", { './m.js': { x: 5 } })
  assert.doesNotThrow(() => compile(out))
  const fn = compile(out); const exports = {}; fn(exports, () => ({ x: 5 }), () => {})
  assert.throws(() => exports.f(), (e) => e && e.x === 5)
})

test('assignment to an imported binding does not write a global or mutate the export object', () => {
  const { out } = mod("import { x } from './m.js'; export function f(){ x = 2; } export function g(){ x += 1; }", { './m.js': { x: 5 } })
  const fn = compile(out); const exports = {}; const imp = { x: 5 }; fn(exports, () => imp, () => {})
  assert.throws(() => exports.f())
  assert.throws(() => exports.g())
  assert.equal(imp.x, 5)
})

test('labels are not rewritten', () => {
  const { out } = mod("import { x } from './m.js'; export function f(){ let n = 0; x: for (;;) { n++; break x; } return n; }", { './m.js': { x: 5 } })
  assert.doesNotThrow(() => compile(out))
  const fn = compile(out); const exports = {}; fn(exports, () => ({ x: 5 }), () => {})
  assert.equal(exports.f(), 1)
})

test('function and arrow parameter destructuring shadows imports', () => {
  const { out, exports } = mod("import { x } from './m.js'; export function f({ x }){ return x; } export function h(a, { x }){ return x; } export const g = ({ x }) => x;", { './m.js': { x: 1 } })
  assert.doesNotThrow(() => compile(out))
  assert.equal(exports.f({ x: 7 }), 7)
  assert.equal(exports.h(0, { x: 8 }), 8)
  assert.equal(exports.g({ x: 9 }), 9)
})

test('default value expressions inside patterns still read imports', () => {
  const { out, exports } = mod("import { x } from './m.js'; export function f(){ const { y = x } = {}; return y; } export const g = (o = { x }) => o.x;", { './m.js': { x: 11 } })
  assert.doesNotThrow(() => compile(out))
  assert.equal(exports.f(), 11)
  assert.equal(exports.g(), 11)
})

test('default and computed key expressions in patterns read imports without other shadowing', () => {
  const { out, exports } = mod("import { x, key, fn } from './m.js'; export function f(){ const { y = x, [key]: v = fn() } = {}; return [y, v]; } export function g(){ const [z = x] = []; return z; }", { './m.js': { x: 3, key: 'k', fn: () => 9 } })
  assert.doesNotThrow(() => compile(out))
  assert.deepEqual(exports.f(), [3, 9])
  assert.equal(exports.g(), 3)
})

test('catch and for destructuring shadows are restored after their scope', () => {
  const { out, exports } = mod("import { x } from './m.js'; export function f(){ try { throw { x: 1 }; } catch ({ x }) { if (x !== 1) throw new Error('catch'); } return x; } export function g(list){ let s = 0; for (const { x } of list) { s += x; } return s + x; }", { './m.js': { x: 5 } })
  assert.doesNotThrow(() => compile(out))
  assert.equal(exports.f(), 5)
  assert.equal(exports.g([{ x: 1 }, { x: 2 }]), 8)
})

test('for-of assignment target to an imported binding throws and leaves export intact', () => {
  const { out } = mod("import { x } from './m.js'; export function f(list){ for (x of list) {} }", { './m.js': { x: 5 } })
  const fn = compile(out); const exports = {}; const imp = { x: 5 }; fn(exports, () => imp, () => {})
  assert.throws(() => exports.f([1]))
  assert.equal(imp.x, 5)
})

test('import remains usable after function and arrow parameter destructuring shadows', () => {
  const { out, exports } = mod("import { x } from './m.js'; export function f({ x }){ return x; } export const a = ({ x }) => x; export function g(){ return x; }", { './m.js': { x: 5 } })
  assert.doesNotThrow(() => compile(out))
  assert.equal(exports.f({ x: 7 }), 7)
  assert.equal(exports.a({ x: 8 }), 8)
  assert.equal(exports.g(), 5)
})

test('destructuring assignment target to imported binding throws and leaves export intact', () => {
  const { out } = mod("import { x } from './m.js'; export function f(o){ ({ x } = o); } export function g(o){ [x] = o; }", { './m.js': { x: 5 } })
  const fn = compile(out); const exports = {}; const imp = { x: 5 }; fn(exports, () => imp, () => {})
  assert.throws(() => exports.f({ x: 9 }))
  assert.throws(() => exports.g([9]))
  assert.equal(imp.x, 5)
})

test('unbraced for-of body restores imported binding after the loop', () => {
  const { out, exports } = mod("import { x } from './m.js'; export function f(list){ let s = 0; for (const { x } of list) s += x; return s + x; } export function g(list){ let s = 0; for (const [x] of list) s += x; return s + x; }", { './m.js': { x: 5 } })
  assert.doesNotThrow(() => compile(out))
  assert.equal(exports.f([{ x: 1 }, { x: 2 }]), 8)
  assert.equal(exports.g([[1], [2]]), 8)
})

test('for loop with blocks in iterable/body and if-else body uses loop bindings', () => {
  const { out, exports } = mod("import { x } from './m.js'; export function f(items){ const acc = []; for (const { x } of items.map(v => { return v; })) { acc.push(x); } return acc; } export function g(list, cond){ for (const { x } of list) if (cond) { return x; } else { return x + 1; } }", { './m.js': { x: 5 } })
  assert.doesNotThrow(() => compile(out))
  assert.deepEqual(exports.f([{ x: 1 }, { x: 2 }]), [1, 2])
  assert.equal(exports.g([{ x: 3 }], true), 3)
  assert.equal(exports.g([{ x: 3 }], false), 4)
})

test('object and class method parameter destructuring shadows imports', async () => {
  const source = "import { x } from './m.js'; const name = 'c'; export const o = { a() {}, m({ x }) { return x; }, async am({ x }) { return x; }, *g({ x }) { yield x; }, async *ag({ x }) { yield x; }, 'q'({ x }) { return x; }, [name]({ x }) { return x; } }; export class C { m({ x }) { return x; } static s({ x }) { return x; } }"
  const { out, exports } = mod(source, { './m.js': { x: 5 } })
  assert.doesNotThrow(() => compile(out))
  assert.equal(exports.o.m({ x: 1 }), 1)
  assert.equal(await exports.o.am({ x: 2 }), 2)
  assert.equal(exports.o.g({ x: 3 }).next().value, 3)
  assert.equal((await exports.o.ag({ x: 4 }).next()).value, 4)
  assert.equal(exports.o.q({ x: 6 }), 6)
  assert.equal(exports.o.c({ x: 7 }), 7)
  assert.equal(new exports.C().m({ x: 8 }), 8)
  assert.equal(exports.C.s({ x: 9 }), 9)
})

test('live bindings stay live when imported names are only keys or default/computed expressions', () => {
  const src = "import { x, key, fn } from './m.js'; const { x: local } = { x: 10 }; export function g(){ return x; } export function h(){ return local; } export function f(){ const { y = x, [key]: v = fn() } = {}; return [y, v]; }"
  const { out, exports } = mod(src, { './m.js': { x: 1, key: 'k', fn: () => 9 } })
  assert.doesNotThrow(() => compile(out))
  assert.match(out, /__emoonMod0\["x"\]/)
  assert.equal(exports.h(), 10)
  assert.equal(exports.g(), 1)
  const fn = compile(out); const live = {}; const imp = { x: 1, key: 'k', fn: () => 9 }; fn(live, () => imp, () => {})
  imp.x = 2; imp.fn = () => 11
  assert.equal(live.g(), 2)
  assert.deepEqual(live.f(), [2, 11])
})
