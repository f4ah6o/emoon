#!/usr/bin/env node
// Verifies the renderer DOM shim's native-IME bridge exposed to cmd/emoon:
// preedit composition events, single commit insertion (input + contenteditable),
// cancel without edits, and isComposing on keyboard events during composition.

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
const sandbox = vm.createContext({
  __emoonMarkDirty() {
    dirtyCount++
  },
  __emoonSyncRect() {
    return { x: 0, y: 0, width: 0, height: 0 }
  },
})
vm.runInContext(bootstrapJs, sandbox, { filename: 'emoon-react19-bootstrap.js' })

const result = await vm.runInContext(
  String.raw`
  (() => {
    const check = (condition, message) => {
      if (!condition) throw new Error(message);
    };
    check(typeof __emoonImeUpdate === 'function', '__emoonImeUpdate is not exposed');
    check(typeof __emoonImeCommit === 'function', '__emoonImeCommit is not exposed');
    check(typeof __emoonImeCancel === 'function', '__emoonImeCancel is not exposed');
    check(typeof __emoonImeComposing === 'function', '__emoonImeComposing is not exposed');

    __emoonSetBodyHtml('<div id="root"><input id="in" value="ab"></div>');
    const root = document.getElementById('root');
    const input = document.getElementById('in');
    const events = [];
    input.addEventListener('compositionstart', e => events.push('start:' + e.data));
    input.addEventListener('compositionupdate', e => events.push('update:' + e.data));
    input.addEventListener('compositionend', e => events.push('end:' + e.data));
    input.addEventListener('beforeinput', e => events.push('beforeinput:' + e.inputType + ':' + e.data + ':' + e.isComposing));
    input.addEventListener('input', e => events.push('input:' + e.inputType + ':' + e.data));
    root.addEventListener('keydown', e => events.push('keydown:' + e.key + ':' + e.isComposing));

    input.focus();
    check(document.activeElement === input, 'focus did not activate input');
    input.setSelectionRange(2, 2);

    // 1. Preedit updates dispatch composition events only; committed value is not edited.
    check(__emoonImeUpdate('にほんご') === true, 'preedit update returned false');
    check(__emoonImeComposing() === true, 'composing flag was not set by preedit');
    check(input.value === 'ab', 'preedit mutated the committed input value');
    check(__emoonImeUpdate('日本語') === true, 'conversion update returned false');
    check(input.value === 'ab', 'conversion update mutated the committed input value');

    // Keyboard events emitted during composition carry isComposing=true.
    check(__emoonDispatchKey('Escape') === true, 'composing key dispatch failed');
    check(events.includes('keydown:Escape:true'), 'keydown during composition lacked isComposing=true');

    // 2. Commit dispatches compositionend then one insertText edit at the caret.
    events.length = 0;
    check(__emoonImeCommit('日本語') === true, 'commit returned false');
    check(__emoonImeComposing() === false, 'composing flag remained set after commit');
    check(input.value === 'ab日本語', 'commit did not insert once: ' + input.value);
    check(input.selectionStart === 5 && input.selectionEnd === 5, 'commit caret mismatch');
    check(events.join('|') === 'end:日本語|beforeinput:insertText:日本語:true|input:insertText:日本語',
      'commit event order mismatch: ' + events.join('|'));

    // A second plain key after commit is no longer composing (so DSH's next
    // Enter follows the normal submit path rather than an IME confirm).
    events.length = 0;
    check(__emoonDispatchKey('Enter') === true, 'plain Enter after commit failed');
    check(events.includes('keydown:Enter:false'), 'plain Enter after commit still had isComposing=true');
    check(input.value === 'ab日本語', 'plain Enter inserted text into single-line input');

    // 3. Cancel clears composition without editing committed text.
    events.length = 0;
    check(__emoonImeUpdate('とりけし') === true, 'second preedit failed');
    check(__emoonImeCancel() === true, 'cancel returned false');
    check(__emoonImeComposing() === false, 'composing flag remained set after cancel');
    check(input.value === 'ab日本語', 'cancel changed the committed value');
    check(events.join('|') === 'start:|update:とりけし|end:', 'cancel event order mismatch: ' + events.join('|'));

    // 4. contenteditable target receives compositionend and one inserted run.
    __emoonSetBodyHtml('<div id="ce" contenteditable="true">あ</div>');
    const ce = document.getElementById('ce');
    const ceEvents = [];
    ce.addEventListener('compositionstart', e => ceEvents.push('start:' + e.data));
    ce.addEventListener('compositionupdate', e => ceEvents.push('update:' + e.data));
    ce.addEventListener('compositionend', e => ceEvents.push('end:' + e.data));
    ce.addEventListener('beforeinput', e => ceEvents.push('beforeinput:' + e.inputType + ':' + e.data + ':' + e.getTargetRanges().length));
    ce.addEventListener('input', e => ceEvents.push('input:' + e.inputType + ':' + e.data));
    ce.focus();
    check(document.activeElement === ce, 'contenteditable focus failed');
    check(__emoonImeUpdate('へんかん') === true, 'contenteditable preedit failed');
    check(ce.textContent === 'あ', 'contenteditable preedit edited text');
    events.length = 0;
    check(__emoonImeCommit('日本😀') === true, 'contenteditable commit failed');
    check(ce.textContent.endsWith('日本😀'), 'contenteditable commit text missing: ' + ce.textContent);
    check(ceEvents.includes('end:日本😀'), 'contenteditable compositionend missing');
    check(ceEvents.some(e => e.startsWith('beforeinput:insertText:日本😀:') && !e.endsWith(':0')),
      'contenteditable beforeinput target ranges missing: ' + ceEvents.join('|'));
    check(ceEvents.some(e => e === 'input:insertText:日本😀'), 'contenteditable input event missing');
    check(ceEvents.filter(e => e.startsWith('input:')).length === 1, 'contenteditable commit inserted more than once');

    return { inputValue: input.value, contenteditable: ce.textContent, committedTwice: false };
  })()
  `,
  sandbox,
  { filename: 'ime-bridge.js' },
)

if (result.inputValue !== 'ab日本語') throw new Error('unexpected input value: ' + result.inputValue)
console.log('IME_BRIDGE_PASS', JSON.stringify(result))
