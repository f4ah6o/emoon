// Reuse the fixture's own Playwright selector engine and matchers. Nothing
// from the upstream dependency, spec files or app is copied into this repo.
import { createHash } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import { join, resolve } from 'node:path'
import { unsupported } from './transport.mjs'

const supported = new Map([
  ['1.64.0', 'e3746813d02dd1cc791c11b90b4e143b94f3076f1e46ab45fee3ddfb8fa26f18'],
  ['1.64.1', 'e3746813d02dd1cc791c11b90b4e143b94f3076f1e46ab45fee3ddfb8fa26f18'],
  ['1.66.0', 'a4531bf2756f5bd5a23724905f13046fcd1aab5ed5c58621925f6ac4e2ff74bd'],
])

export function playwrightAt(cwd) {
  const local = createRequire(resolve(cwd, 'package.json'))
  const runner = createRequire(local.resolve('@playwright/test'))
  const pw = createRequire(runner.resolve('playwright'))
  const version = pw('playwright-core/package.json').version
  const cli = join(local.resolve('@playwright/test/package.json'), '../cli.js')
  return { version, cli, pw, runner }
}

export function loadInjected(cwd, standaloneCore = false) {
  // Only the repository's synthetic native fixture opts into the already
  // lockfile-pinned core directly; upstream test runs still require their
  // actual Playwright Test package and its CLI.
  const { version, pw } = standaloneCore
    ? (() => {
        const pw = createRequire(resolve(cwd, 'package.json'))
        return { version: pw('playwright-core/package.json').version, pw }
      })()
    : playwrightAt(cwd)
  const bundle = pw.resolve('playwright-core/lib/coreBundle')
  const line = readFileSync(bundle, 'utf8').split('src/generated/injectedScriptSource.ts')[2]
    ?.split('\n').find(line => /^\s*source\d* = '/.test(line))
  if (!line?.endsWith("';")) unsupported('Unknown Playwright bundle layout ' + version)
  const raw = line.slice(line.indexOf("'") + 1, -2)
  const sha = createHash('sha256').update(raw).digest('hex')
  if (supported.get(version) !== sha) unsupported('Unverified Playwright injection ' + version)
  // Decode only the escapes used by these pinned generated JS literals.
  // Never evaluate the bundle or a string literal from it on the driver.
  const source = raw.replace(/\\(.)/g, (_, c) => {
    if (c === 'n') return '\n'
    if (c === '\\' || c === "'") return c
    unsupported('Unknown injected escape')
  })
  const { iso } = pw('playwright-core/lib/coreBundle')
  return { iso, sha, version, source }
}

export function bootstrap(source, key, frameSeq) {
  const settings = {
    isUnderTest: false, sdkLanguage: 'javascript', frameSeq, testIdAttributeName: 'data-testid',
    stableRafCount: 1, browserName: 'chromium', shouldPrependErrorPrefix: false,
    isUtilityWorld: false, customEngines: [],
  }
  return '(() => { const module = {}; ' + source + '\n' +
    'const injected = new (module.exports.InjectedScript())(globalThis, ' + JSON.stringify(settings) + ');' +
    'Object.defineProperty(globalThis, Symbol.for(' + JSON.stringify(key) + '), { value: injected });' +
    'return true })()'
}

// This function is serialized and runs inside the real renderer. Do not
// close over any Node or test-worker state.
export function operation(key, selector, name, data, fn) {
  const pw = globalThis[Symbol.for(key)]
  if (!pw) throw Error('[PAIR_INFRA] Renderer navigation during locator operation')
  if (name === 'clicked') return pw.clickSeen === data
  const elements = selector === null ? [document.documentElement]
    : pw.querySelectorAll(pw.parseSelector(selector), document)
  const el = elements[0]
  if (name === 'count') return elements.length
  if (name === 'all') return fn(elements, data)
  const multi = name === 'expect' &&
    (data.expression === 'to.have.count' || data.expression.endsWith('.array'))
  if (elements.length > 1 && !multi) throw Error('Strict locator matched ' + elements.length + ' elements')
  if (name === 'expect') {
    if (el || multi) return pw.expect(el, data, elements, true)
    // Playwright handles a missing selector in Frame.expect before calling
    // its injected matcher. A negated text assertion still needs a node.
    if (!data.isNot && ['to.be.hidden', 'to.be.detached'].includes(data.expression)) return { matches: true }
    if (data.isNot && ['to.be.visible', 'to.be.attached', 'to.be.in.viewport'].includes(data.expression))
      return { matches: false }
    return { matches: data.isNot, missingReceived: true }
  }
  if (name === 'state') {
    if (data === 'attached') return !!el
    if (data === 'detached') return !el
    if (!el) return data === 'hidden'
    const result = pw.elementState(el, data, true)
    return result.matches
  }
  if (name === 'arm') {
    const target = data.hit && globalThis.__emoonHitTarget(data.hit)
    if (!el || !target || !el.contains(target)) return false
    el.addEventListener('click', () => { pw.clickSeen = data.serial }, { capture: true, once: true })
    return true
  }
  if (!el) return { retry: 'waiting for an element' }
  if (name === 'evaluate') return Promise.resolve(fn(el, data)).then(value => ({ value }))
  if (name === 'action') {
    for (const state of data.states) {
      const result = pw.elementState(el, state, true)
      if (!result.matches) return { retry: 'element is not ' + state }
    }
    if (data.kind === 'fill') return { value: pw.fill(el, data.text) }
    if (data.kind === 'focus') return { value: pw.focusNode(el, true) }
    if (data.kind === 'select') return { value: pw.selectText(el) }
    const { x, y, width, height } = el.getBoundingClientRect()
    if (!(width > 0 && height > 0)) return { retry: 'empty target rectangle' }
    if (x + width <= 0 || y + height <= 0 || x >= innerWidth || y >= innerHeight) {
      if (typeof el.scrollIntoView !== 'function') throw Error('[PAIR_UNSUPPORTED] Offscreen target')
      el.scrollIntoView({ block: 'center', inline: 'center' })
      return { retry: 'offscreen target' }
    }
    return { value: { x, y, width, height } }
  }
  throw Error('[PAIR_UNSUPPORTED] Unknown renderer operation')
}
