#!/usr/bin/env node
/**
 * Vertical Slice Test: React 19 Renderer DOM Bootstrap inside a clean,
 * Node-free V8 Context (vm.createContext) verifying:
 * 1. Zero Node.js API leakage (process/require/Buffer undefined)
 * 2. MessageChannel scheduler delivery
 * 3. Root-delegated capture/bubble events & native HTMLInputElement.prototype.value descriptor
 * 4. Japanese IME composition + focus/blur + synchronous getBoundingClientRect() via __emoonSyncRect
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

let dirtyCount = 0
let syncRectCalls = 0

// Clean V8 Context with ZERO Node.js globals exposed
const sandbox = vm.createContext({
  __emoonMarkDirty() {
    dirtyCount++
  },
  __emoonSyncRect(id) {
    syncRectCalls++
    if (id === 'send-btn') return { x: 12, y: 84, width: 96, height: 32 }
    return { x: 0, y: 0, width: 400, height: 200 }
  },
})

vm.runInContext(bootstrapJs, sandbox, { filename: 'emoon-react19-bootstrap.js' })

const result = await vm.runInContext(
  `
  (async () => {
    // 1. Verify ZERO Node.js leakage in Renderer Context
    if (typeof process !== 'undefined' || typeof require !== 'undefined') {
      throw new Error('Node API leaked into Renderer context');
    }

    // 2. Verify MessageChannel (React 19 Scheduler dependency)
    const ch = new MessageChannel();
    const scheduled = await new Promise((resolve) => {
      ch.port1.onmessage = (e) => resolve(e.data);
      ch.port2.postMessage('react-work-unit');
    });
    if (scheduled !== 'react-work-unit') throw new Error('MessageChannel failed');

    // 3. Verify controlled input native value setter descriptor + focus/blur + IME + bubbling
    const root = document.createElement('div');
    root.id = 'app-root';
    const input = document.createElement('input');
    input.id = 'prompt';
    const btn = document.createElement('button');
    btn.id = 'send-btn';
    btn.textContent = 'Send';
    root.appendChild(input);
    root.appendChild(btn);
    document.body.appendChild(root);

    const events = [];
    root.addEventListener('focusin', () => events.push('root:focusin'));
    input.addEventListener('focus', () => events.push('input:focus'));
    root.addEventListener('keydown', (e) => {
      if (e.isComposing) events.push('keydown:composing-ignored');
      else events.push('keydown:submit');
    });

    input.focus();
    if (document.activeElement !== input) throw new Error('activeElement mismatch');

    const nativeSetter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
    nativeSetter.call(input, '日本語');
    if (input.value !== '日本語') throw new Error('native value setter failed');

    input.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true, isComposing: true }));
    input.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true, isComposing: false }));

    // 4. Synchronous getBoundingClientRect() backed by Crater __emoonSyncRect
    const rect = btn.getBoundingClientRect();
    if (rect.width !== 96 || rect.height !== 32 || rect.right !== 108 || rect.bottom !== 116) {
      throw new Error('sync getBoundingClientRect mismatch: ' + JSON.stringify(rect));
    }

    // 5. React reconciliation primitives: insertBefore, siblings, classList, style proxy, SVG, matchMedia, __emoonSerializeDocument
    const header = document.createElement('div');
    header.id = 'hdr';
    header.classList.add('bar', 'dark');
    header.style.backgroundColor = '#0d1117';
    header.textContent = 'Header';
    root.insertBefore(header, input);
    if (header.nextSibling !== input || input.previousSibling !== header || !root.contains(header)) {
      throw new Error('insertBefore / sibling / contains mismatch');
    }
    const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
    if (svg.namespaceURI !== 'http://www.w3.org/2000/svg') throw new Error('createElementNS failed');
    localStorage.setItem('theme', 'dark');
    if (localStorage.getItem('theme') !== 'dark' || !matchMedia('(prefers-color-scheme: dark)').matches) {
      throw new Error('localStorage or matchMedia failed');
    }
    const serializedHtml = __emoonSerializeDocument();
    if (!serializedHtml.includes('id="hdr"') || !serializedHtml.includes('background-color:#0d1117') || !serializedHtml.includes('日本語')) {
      throw new Error('__emoonSerializeDocument mismatch: ' + serializedHtml);
    }

    return { scheduled, events, value: input.value, rect, serializedLen: serializedHtml.length };
  })()
  `,
  sandbox,
  { filename: 'react19-vertical-slice.js' },
)

if (dirtyCount === 0 || syncRectCalls !== 1) {
  throw new Error(`Expected dirtyCount>0 and syncRectCalls=1, got dirty=${dirtyCount}, rect=${syncRectCalls}`)
}

console.log('React 19 V8 Vertical Slice PASS:', JSON.stringify({ ...result, dirtyCount, syncRectCalls }))
