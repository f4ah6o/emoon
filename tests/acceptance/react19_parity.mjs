#!/usr/bin/env node
/**
 * React 19 DOM primitive and event parity checks for the renderer bootstrap.
 *
 * Mirrors the non-network assertions from the reference runtime_wbtest.mbt
 * React 19 tests: mutation ordering, root-delegated capture/bubble events,
 * DOM constructors, select.options, getRootNode, and getAnimations.
 * Fetch/URL/host networking assertions are intentionally out of scope here.
 */

import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import vm from 'node:vm'

const mbtPath = resolve(import.meta.dirname, '../../electron_v2/react_dom_shim.mbt')
const mbtSrc = readFileSync(mbtPath, 'utf8')
const bootstrapJs = mbtSrc
  .split('\n')
  .filter((line) => line.trimStart().startsWith('#|'))
  .map((line) => line.replace(/^\s*#\|/, ''))
  .join('\n')

const sandbox = vm.createContext({
  __emoonMarkDirty() {},
  __emoonSyncRect() {
    return { x: 0, y: 0, width: 0, height: 0 }
  },
})

vm.runInContext(bootstrapJs, sandbox, { filename: 'emoon-react19-bootstrap.js' })

if (!vm.runInContext(`(() => {
  const ns = 'http://www.w3.org/2000/svg'
  const svg = document.createElementNS(ns, 'svg')
  const [a,b,c] = ['linearGradient','symbol','clipPath'].map(t => document.createElementNS(ns,t))
  svg.append(a,b,c)
  a.replaceWith(b, 'text', a)
  if (svg.firstChild !== b || b.nextSibling.data !== 'text' || a.nextSibling !== c) return false
  if (svg.querySelector('clipPath') !== c || svg.querySelector('clippath')) return false
  b.replaceWith()
  b.replaceWith(c)
  return !b.parentNode && svg.lastChild === c && a.cloneNode().localName === 'linearGradient' && c.tagName === 'clipPath'
})()`, sandbox)) throw Error('SVG case or sibling replacement mismatch')

if (!vm.runInContext(`(() => {
  const host = document.createElement('div'), style = host.style
  style.setProperty('--Token', 'blue', 'IMPORTANT')
  style.setProperty('--Token', 'red', 'bogus')
  if (style.getPropertyPriority('--Token') !== 'important' || style.getPropertyValue('--Token') !== 'blue' || style.getPropertyValue('--token')) return false
  style.cssText = style.cssText + ';color:green !important'
  if (style.getPropertyPriority('color') !== 'important' || style.color !== 'green') return false
  style.color = 'black'
  if (style.getPropertyPriority('color') || style.removeProperty('--Token') !== 'blue' || style.getPropertyPriority('--Token')) return false
  const first = document.createElement('script'), second = document.createElement('style')
  first.setAttribute('id', 'item')
  host.append(first, second)
  host.setAttribute('data-owner', 'yes')
  if (!first.matches('SCRIPT, style') || first.closest('#item') !== first ||
      first.closest('[data-owner]') !== host || first.closest('style') !== null) return false
  const matches = host.querySelectorAll('style, script, [id]')
  return matches.length === 2 && matches[0] === first && host.querySelector('[id]') === first && !host.querySelector('[hidden]')
})()`, sandbox)) throw Error('style priority or selector list mismatch')

if (!vm.runInContext(`(() => {
  const el = document.createElement('div')
  const data = el.dataset
  const span = document.createElement('span')
  span.append('x')
  el.append('a', span, 3)
  el.prepend('b', span)
  if (el.textContent !== 'bxa3') return false
  el.replaceChildren(span, 'z')
  if (el.textContent !== 'xz' || span.parentNode !== el) return false
  data.appMode = 'test'
  if (el.getAttribute('data-app-mode') !== 'test') return false
  el.setAttribute('data-app-mode', 'updated')
  if (data.appMode !== 'updated' || Object.keys(data).join() !== 'appMode') return false
  delete data.appMode
  return data === el.dataset && !el.hasAttribute('data-app-mode')
})()`, sandbox)) throw new Error('dataset reflection mismatch')

const result = await vm.runInContext(
  `
  (async () => {
    // Reference parity: DocumentFragment, Text, Comment, insertBefore, replaceChild.
    __emoonSetBodyHtml('<div id="root"></div>');
    const root = document.getElementById('root');
    const frag = document.createDocumentFragment();
    const a = document.createElement('div');
    a.id = 'a';
    a.appendChild(document.createTextNode('first'));
    const b = document.createElement('div');
    b.id = 'b';
    b.appendChild(document.createTextNode('second'));
    frag.appendChild(a);
    frag.appendChild(b);
    frag.appendChild(document.createComment('react-marker'));
    root.appendChild(frag);
    const c = document.createElement('div');
    c.id = 'c';
    c.textContent = 'inserted';
    root.insertBefore(c, b);
    const r = document.createElement('button');
    r.id = 'btn';
    r.textContent = 'Click';
    root.replaceChild(r, b);
    const order = Array.from(root.children).map((e) => e.id).join(',');

    // Reference parity: root-level delegated capture and bubble listeners.
    const log = [];
    let seenEvent = null;
    root.addEventListener('click', (ev) => { log.push('root-cap:' + ev.target.id); }, true);
    r.addEventListener('click', (ev) => { seenEvent = ev; log.push('target:' + ev.target.id); });
    root.addEventListener('click', (ev) => { log.push('root-bub:' + ev.target.id); });
    const clicked = r.click();
    const evLog = log.join('|');
    const currentTargetCleared = clicked === true && seenEvent && seenEvent.currentTarget === null && seenEvent.eventPhase === 0;

    // Reference parity: constructors, Node constants, select.options,
    // getRootNode, and getAnimations.
    __emoonSetBodyHtml('<select id="sel"><option value="a">A</option><option value="b">B</option></select>');
    const sel = document.getElementById('sel');
    const primitiveCheck = [
      String(document instanceof Document),
      String(!(sel instanceof window.HTMLIFrameElement)),
      String(Node.ELEMENT_NODE === 1),
      String(sel.options.length),
      String(sel.getRootNode() === document),
      String(Array.isArray(sel.getAnimations())),
    ].join(',');

    // Event behavior ported with the same reference semantics: duplicate
    // registrations are ignored, once listeners are removed, capture listeners
    // run at the target, and stopImmediatePropagation stops the remaining batch.
    const eventTarget = document.createElement('button');
    document.body.appendChild(eventTarget);
    const semantics = [];
    const nested = document.createElement('button');
    let calls = 0;
    const handler = () => { calls++; };
    nested.addEventListener('click', () => nested.click(), { once: true });
    nested.addEventListener('click', handler, { once: true });
    nested.click();
    if (calls !== 1) throw Error('once listener repeated across nested dispatch');
    const deduped = () => semantics.push('dedupe');
    eventTarget.addEventListener('click', deduped);
    eventTarget.addEventListener('click', deduped);
    eventTarget.addEventListener('click', () => semantics.push('capture-target'), true);
    eventTarget.addEventListener('click', () => semantics.push('once'), { once: true });
    eventTarget.click();
    eventTarget.click();
    const stopTarget = document.createElement('button');
    document.body.appendChild(stopTarget);
    stopTarget.addEventListener('click', (ev) => { semantics.push('stop-first'); ev.stopImmediatePropagation(); });
    stopTarget.addEventListener('click', () => semantics.push('stop-second'));
    stopTarget.click();

    return {
      order,
      clicked,
      evLog,
      currentTargetCleared,
      primitiveCheck,
      eventSemantics: semantics.join('|'),
    };
  })()
  `,
  sandbox,
  { filename: 'react19-parity.js' },
)

if (result.order !== 'a,c,btn') {
  throw new Error(`mutation order mismatch: ${result.order}`)
}
if (result.clicked !== true || result.evLog !== 'root-cap:btn|target:btn|root-bub:btn') {
  throw new Error(`delegated event mismatch: clicked=${result.clicked}, log=${result.evLog}`)
}
if (!result.currentTargetCleared) {
  throw new Error('event dispatch did not complete cleanly')
}
if (result.primitiveCheck !== 'true,true,true,2,true,true') {
  throw new Error(`DOM primitive parity mismatch: ${result.primitiveCheck}`)
}
if (result.eventSemantics !== 'capture-target|dedupe|once|capture-target|dedupe|stop-first') {
  throw new Error(`event semantics mismatch: ${result.eventSemantics}`)
}

if (!vm.runInContext(`(() => {
  const el = document.createElementNS('http://www.w3.org/2000/svg', 'svg')
  el.setAttribute('viewBox', '0 0 24 24')
  el.setAttribute('aria-hidden', 'true')
  const attrs = el.attributes, [box, aria] = [...attrs]
  if (attrs.length !== 2 || box.name !== 'viewBox' || box.value !== '0 0 24 24' || aria.name !== 'aria-hidden') return false
  const copy = el.cloneNode(true)
  el.removeAttribute('viewBox')
  return attrs.length === 1 && attrs.item(0).name === 'aria-hidden' && attrs.item(1) === null &&
    attrs.getNamedItem('viewBox') === null && copy.attributes.getNamedItem('viewBox').value === '0 0 24 24'
})()`, sandbox)) throw Error('DOM attribute iteration mismatch')

if (!vm.runInContext(`(() => {
  const ns = 'http://www.w3.org/2000/svg'
  const other = new Document()
  const src = document.createElementNS(ns, 'linearGradient')
  src.setAttribute('id', 'a')
  src.append('content', document.createComment('hidden'))
  const shallow = other.importNode(src)
  const deep = other.importNode(src, true)
  src.removeAttribute('id')
  if (shallow.firstChild || deep === src || deep.firstChild === src.firstChild) return false
  if (deep.namespaceURI !== ns || deep.localName !== 'linearGradient' || deep.id !== 'a') return false
  if (deep.ownerDocument !== other || deep.firstChild.ownerDocument !== other || deep.parentNode) return false
  if (deep.firstChild.data !== 'content' || deep.lastChild.nodeType !== 8) return false
  try { other.importNode(document); return false } catch (e) { return e.name === 'NotSupportedError' }
})()`, sandbox)) throw Error('Document import mismatch')

console.log('React 19 DOM parity PASS:', JSON.stringify(result))
