#!/usr/bin/env node
/**
 * Inert image/svg+xml DOMParser acceptance checks.
 *
 * Runs the real embedded React DOM bootstrap followed by the embedded SVG
 * parser in a bare Node vm context. Assertions cover XML well-formedness,
 * namespace/case preservation, entity handling, sprite import behavior, and
 * linear-time parsing of large icon documents without any Node API exposure.
 */

import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import vm from 'node:vm'

const ROOT = resolve(import.meta.dirname, '../..')
const shimPath = resolve(ROOT, 'electron_v2/react_dom_shim.mbt')
const parserPath = resolve(ROOT, 'electron_v2/svg_parser.mbt')
const shimSrc = readFileSync(shimPath, 'utf8')
const parserSrc = readFileSync(parserPath, 'utf8')

function embeddedJs(src) {
  return src
    .split('\n')
    .filter((line) => line.trimStart().startsWith('#|'))
    .map((line) => line.replace(/^\s*#\|/, ''))
    .join('\n')
}

assert.match(parserSrc, /pub fn svg_parser_js\(\) -> String/)
const bootstrapJs = embeddedJs(shimSrc)
const parserJs = embeddedJs(parserSrc)
assert.ok(parserJs.includes('class DOMParser'))
assert.ok(!/\beval\s*\(/.test(parserJs))
assert.ok(!/\bFunction\s*\(/.test(parserJs))
assert.ok(!/\bfetch\s*\(|XMLHttpRequest|import\s*\(/.test(parserJs))

const sandbox = vm.createContext({
  __emoonMarkDirty() {},
  __emoonSyncRect() {
    return { x: 0, y: 0, width: 0, height: 0 }
  },
})
vm.runInContext(bootstrapJs, sandbox, { filename: 'emoon-react19-bootstrap.js' })
vm.runInContext(parserJs, sandbox, { filename: 'emoon-svg-parser.js' })
const run = (source) => vm.runInContext(source, sandbox, { filename: 'svg-parser-check.js' })

const validSummary = JSON.parse(JSON.stringify(run(`
(() => {
  const SVG_NS = 'http://www.w3.org/2000/svg';
  const XLINK_NS = 'http://www.w3.org/1999/xlink';
  const markup = '<?xml version="1.0"?><svg xmlns="' + SVG_NS + '" xmlns:xlink="' + XLINK_NS + '" viewBox="0 0 16 16" fill="none" data-entities="A &amp; B &#x41;&#65;"><linearGradient id="dsw-icon-test-gradient"><stop offset="0" stop-color="currentColor"/></linearGradient><use xlink:href="#dsw-icon-test-gradient" xml:space="preserve"/><text>5 &lt; 6 &amp; 7</text></svg>';
  const parsed = new DOMParser().parseFromString(markup, 'image/svg+xml');
  const root = parsed.documentElement;
  const gradient = root.querySelector('linearGradient');
  const use = root.querySelector('use');
  const text = root.querySelector('text');
  const rootAttrs = [];
  for (const attr of root.attributes) rootAttrs.push(attr.name + '=' + attr.value);

  const symbol = document.createElementNS(SVG_NS, 'symbol');
  for (const { name, value } of root.attributes) {
    if (!new Set(['width', 'height', 'xmlns', 'class', 'aria-hidden']).has(name)) symbol.setAttribute(name, value);
  }
  symbol.id = 'dsw-icon-test-regular';
  symbol.append(...[...root.childNodes].map((node) => document.importNode(node, true)));
  const importedGradient = symbol.querySelector('linearGradient');
  const importedUse = symbol.querySelector('use');

  const entityMarkup = '<!DOCTYPE svg [<!ENTITY brand "A &amp; B">]><svg xmlns="' + SVG_NS + '" viewBox="0 0 16 16" data-brand="&brand;"><text>&brand;</text></svg>';
  const entityRoot = new DOMParser().parseFromString(entityMarkup, 'image/svg+xml').documentElement;
  const cdataRoot = new DOMParser().parseFromString('<svg xmlns="' + SVG_NS + '" viewBox="0 0 16 16"><text><![CDATA[a < b & c]]></text></svg>', 'image/svg+xml').documentElement;

  let htmlRejected = false;
  try { new DOMParser().parseFromString('<html></html>', 'text/html'); }
  catch (error) { htmlRejected = error instanceof TypeError; }

  return {
    api: typeof DOMParser,
    htmlRejected,
    contentType: parsed.contentType,
    ownerDocument: root.ownerDocument === parsed,
    validationShape: root.namespaceURI === SVG_NS && root.localName === 'svg' && root.querySelector('parsererror') === null && root.hasAttribute('viewBox') && root.querySelector('style, script') === null,
    rootAttrs: rootAttrs.join('|'),
    gradientCase: gradient && gradient.localName + '/' + gradient.tagName,
    gradientNamespace: gradient && gradient.namespaceURI,
    caseSensitiveSelector: root.querySelector('linearGradient') === gradient,
    useHref: use && use.getAttribute('xlink:href'),
    xmlSpace: use && use.getAttribute('xml:space'),
    textContent: text && text.textContent,
    idCount: root.querySelectorAll('[id]').length,
    symbolAttrs: [...symbol.attributes].map((attr) => attr.name + '=' + attr.value).join('|'),
    importedGradientCase: importedGradient && importedGradient.localName + '/' + importedGradient.tagName,
    importedGradientNamespace: importedGradient && importedGradient.namespaceURI,
    importedGradientOwner: importedGradient && importedGradient.ownerDocument === document,
    importedUseHref: importedUse && importedUse.getAttribute('xlink:href'),
    entityAttribute: entityRoot.getAttribute('data-brand'),
    entityText: entityRoot.querySelector('text').textContent,
    cdataText: cdataRoot.querySelector('text').textContent,
  };
})()
`)))

assert.deepEqual(validSummary, {
  api: 'function',
  htmlRejected: true,
  contentType: 'image/svg+xml',
  ownerDocument: true,
  validationShape: true,
  rootAttrs: 'xmlns=http://www.w3.org/2000/svg|xmlns:xlink=http://www.w3.org/1999/xlink|viewBox=0 0 16 16|fill=none|data-entities=A & B AA',
  gradientCase: 'linearGradient/linearGradient',
  gradientNamespace: 'http://www.w3.org/2000/svg',
  caseSensitiveSelector: true,
  useHref: '#dsw-icon-test-gradient',
  xmlSpace: 'preserve',
  textContent: '5 < 6 & 7',
  idCount: 1,
  symbolAttrs: 'xmlns:xlink=http://www.w3.org/1999/xlink|viewBox=0 0 16 16|fill=none|data-entities=A & B AA|id=dsw-icon-test-regular',
  importedGradientCase: 'linearGradient/linearGradient',
  importedGradientNamespace: 'http://www.w3.org/2000/svg',
  importedGradientOwner: true,
  importedUseHref: '#dsw-icon-test-gradient',
  entityAttribute: 'A & B',
  entityText: 'A & B',
  cdataText: 'a < b & c',
})

const malformedSummary = JSON.parse(JSON.stringify(run(`
(() => {
  const cases = {
    mismatched: '<svg xmlns="http://www.w3.org/2000/svg"><path></svg>',
    unclosed: '<svg xmlns="http://www.w3.org/2000/svg">',
    multipleRoots: '<svg/><svg/>',
    duplicateAttribute: '<svg a="1" a="2"/>',
    duplicateExpandedAttribute: '<svg xmlns:a="urn:x" xmlns:b="urn:x" a:href="1" b:href="2"/>',
    undefinedEntity: '<svg>&missing;</svg>',
    externalEntity: '<!DOCTYPE svg [<!ENTITY xxe SYSTEM "file:///etc/passwd">]><svg>&xxe;</svg>',
    recursiveEntity: '<!DOCTYPE svg [<!ENTITY a "&b;"><!ENTITY b "&a;">]><svg>&a;</svg>',
    unsupportedMarkupEntity: '<!DOCTYPE svg [<!ENTITY markup "<path/>">]><svg>&markup;</svg>',
    badCharReference: '<svg>&#0;</svg>',
    unboundPrefix: '<svg><x:path/></svg>',
    unquotedAttribute: '<svg a=1/>',
    trailingText: '<svg/>text',
    badComment: '<svg><!-- bad -- comment --></svg>',
  };
  cases.controlCharacter = '<svg>' + String.fromCharCode(1) + '</svg>';
  const out = {};
  for (const [name, source] of Object.entries(cases)) {
    const root = new DOMParser().parseFromString(source, 'image/svg+xml').documentElement;
    out[name] = root.localName + '@' + root.namespaceURI;
  }
  return out;
})()
`)))
const parserErrorShape = 'parsererror@http://www.mozilla.org/newlayout/xml/parsererror.xml'
for (const [name, shape] of Object.entries(malformedSummary)) {
  assert.equal(shape, parserErrorShape, `${name} must produce a parsererror document`)
}

const inertSummary = JSON.parse(JSON.stringify(run(`
(() => {
  const source = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16" onclick="globalThis.__svgParserExecuted = true"><script>globalThis.__svgParserExecuted = true</script><image href="javascript:globalThis.__svgParserExecuted = true"/></svg>';
  const parsed = new DOMParser().parseFromString(source, 'image/svg+xml');
  const imported = document.importNode(parsed.documentElement, true);
  document.body.appendChild(imported);
  const scriptRetainedInertly = imported.querySelector('script') !== null;
  const handlerIsText = imported.getAttribute('onclick') === 'globalThis.__svgParserExecuted = true';
  const unexecuted = typeof globalThis.__svgParserExecuted === 'undefined';
  imported.remove();
  return { unexecuted, scriptRetainedInertly, handlerIsText };
})()
`)))
assert.deepEqual(inertSummary, {
  unexecuted: true,
  scriptRetainedInertly: true,
  handlerIsText: true,
})

const largeSummary = JSON.parse(JSON.stringify(run(`
(() => {
  const count = 10000;
  const parts = ['<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16">'];
  for (let i = 0; i < count; i++) {
    parts.push('<path id="p' + i + '" data-index="' + i + '" d="M0 0h16v16z"/>');
  }
  parts.push('</svg>');
  const started = Date.now();
  const root = new DOMParser().parseFromString(parts.join(''), 'image/svg+xml').documentElement;
  const elapsed = Date.now() - started;
  return {
    elapsed,
    ids: root.querySelectorAll('[id]').length,
    first: root.querySelector('#p0').getAttribute('data-index'),
    last: root.querySelector('#p9999').getAttribute('data-index'),
  };
})()
`)))
assert.equal(largeSummary.ids, 10000)
assert.equal(largeSummary.first, '0')
assert.equal(largeSummary.last, '9999')
assert.ok(largeSummary.elapsed < 3000, `large SVG parse became nonlinear or regressed: ${largeSummary.elapsed}ms`)

console.log('Inert SVG DOMParser PASS:', JSON.stringify({
  valid: true,
  malformed: Object.keys(malformedSummary).length,
  entities: true,
  namespaces: true,
  inert: true,
  imported: true,
  largeIds: largeSummary.ids,
  largeElapsedMs: largeSummary.elapsed,
}))
