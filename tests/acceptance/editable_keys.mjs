#!/usr/bin/env node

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
dirtyCount = 0

const result = await vm.runInContext(
  String.raw`
  (() => {
    const check = (condition, message) => {
      if (!condition) throw new Error(message);
    };
    check(typeof __emoonDispatchKey === 'function', '__emoonDispatchKey is not exposed');
    let keyActionDirtyCount = 0;
    const hostMarkDirty = globalThis.__emoonMarkDirty;
    globalThis.__emoonMarkDirty = () => {
      keyActionDirtyCount++;
      if (typeof hostMarkDirty === 'function') hostMarkDirty();
    };

    __emoonSetBodyHtml('<div id="root"><input id="in" value="ac"></div>');
    const root = document.getElementById('root');
    const input = document.getElementById('in');
    check(input.value === 'ac', 'parsed input value attribute did not initialize the value property');
    check(input.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true })) === true, 'manual input click dispatch was unexpectedly canceled');
    check(document.activeElement === input, 'click did not focus input');
    check(input.selectionStart === 2 && input.selectionEnd === 2, 'click did not move input caret to end');
    input.setSelectionRange(1, 1);

    const inputValueDescriptor = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value');
    let interceptedValueWrites = 0;
    Object.defineProperty(input, 'value', {
      configurable: true,
      enumerable: true,
      get: inputValueDescriptor.get,
      set(v) { interceptedValueWrites++; inputValueDescriptor.set.call(this, v); },
    });

    const events = [];
    root.addEventListener('keydown', (e) => events.push('keydown:' + e.key + ':' + e.cancelable));
    root.addEventListener('beforeinput', (e) => events.push('beforeinput:' + e.inputType + ':' + String(e.data) + ':' + e.cancelable));
    root.addEventListener('input', (e) => events.push('input:' + e.inputType + ':' + String(e.data) + ':' + e.cancelable + ':' + e.target.value));
    root.addEventListener('keyup', (e) => events.push('keyup:' + e.key));

    keyActionDirtyCount = 0;
    const insertAccepted = __emoonDispatchKey('b');
    const insertEvents = events.join('|');
    check(insertAccepted === true, 'printable key dispatch was unexpectedly canceled');
    check(insertEvents === 'keydown:b:true|beforeinput:insertText:b:true|input:insertText:b:false:abc|keyup:b', 'printable event order mismatch: ' + insertEvents);
    check(keyActionDirtyCount > 0, 'printable key edit did not mark the document dirty for repaint');
    check(input.value === 'abc', 'printable key did not update input value');
    check(input.selectionStart === 2 && input.selectionEnd === 2, 'printable key caret mismatch');
    check(interceptedValueWrites === 0, 'editable default action did not use the native value setter');
    const inputSerialized = __emoonSerializeDocument();
    check(inputSerialized.includes('<input id="in" value="ac">abc</input>'), 'input repaint serialization missing current value: ' + inputSerialized);

    events.length = 0;
    input.setSelectionRange(1, 2);
    check(__emoonDispatchKey('Backspace') === true, 'Backspace dispatch was unexpectedly canceled');
    check(input.value === 'ac', 'Backspace did not delete the selected input text');
    check(input.selectionStart === 1 && input.selectionEnd === 1, 'Backspace caret mismatch');
    const backspaceEvents = events.join('|');
    check(backspaceEvents === 'keydown:Backspace:true|beforeinput:deleteContentBackward:null:true|input:deleteContentBackward:null:false:ac|keyup:Backspace', 'Backspace event order mismatch: ' + backspaceEvents);

    events.length = 0;
    check(__emoonDispatchKey('ArrowLeft') === true, 'ArrowLeft dispatch was unexpectedly canceled');
    const arrowEvents = events.join('|');
    check(arrowEvents === 'keydown:ArrowLeft:true|keyup:ArrowLeft', 'ArrowLeft emitted edit events: ' + arrowEvents);
    check(input.selectionStart === 0 && input.selectionEnd === 0, 'ArrowLeft caret mismatch');
    check(__emoonDispatchKey('ArrowRight') === true, 'ArrowRight dispatch was unexpectedly canceled');
    check(input.selectionStart === 1 && input.selectionEnd === 1, 'ArrowRight caret mismatch');

    events.length = 0;
    check(__emoonDispatchKey('Delete') === true, 'Delete dispatch was unexpectedly canceled');
    check(input.value === 'a', 'Delete did not remove forward input text');
    const deleteEvents = events.join('|');
    check(deleteEvents === 'keydown:Delete:true|beforeinput:deleteContentForward:null:true|input:deleteContentForward:null:false:a|keyup:Delete', 'Delete event order mismatch: ' + deleteEvents);

    __emoonSetBodyHtml('<input id="cancel-keydown"><input id="cancel-before">');
    const cancelKeydown = document.getElementById('cancel-keydown');
    cancelKeydown.value = 'x';
    cancelKeydown.click();
    cancelKeydown.setSelectionRange(1, 1);
    const cancelKeydownEvents = [];
    cancelKeydown.addEventListener('keydown', (e) => { cancelKeydownEvents.push('keydown'); e.preventDefault(); });
    cancelKeydown.addEventListener('beforeinput', () => cancelKeydownEvents.push('beforeinput'));
    cancelKeydown.addEventListener('input', () => cancelKeydownEvents.push('input'));
    cancelKeydown.addEventListener('keyup', () => cancelKeydownEvents.push('keyup'));
    const keydownCancelResult = __emoonDispatchKey('z');
    check(keydownCancelResult === false, 'prevented keydown did not make dispatch return false');
    check(cancelKeydown.value === 'x', 'prevented keydown still edited the input');
    check(cancelKeydownEvents.join('|') === 'keydown|keyup', 'prevented keydown event sequence mismatch: ' + cancelKeydownEvents.join('|'));

    const cancelBefore = document.getElementById('cancel-before');
    cancelBefore.value = 'x';
    cancelBefore.click();
    cancelBefore.setSelectionRange(1, 1);
    const cancelBeforeEvents = [];
    cancelBefore.addEventListener('keydown', () => cancelBeforeEvents.push('keydown'));
    cancelBefore.addEventListener('beforeinput', (e) => { cancelBeforeEvents.push('beforeinput'); e.preventDefault(); });
    cancelBefore.addEventListener('input', () => cancelBeforeEvents.push('input'));
    cancelBefore.addEventListener('keyup', () => cancelBeforeEvents.push('keyup'));
    const beforeinputCancelResult = __emoonDispatchKey('z');
    check(beforeinputCancelResult === false, 'prevented beforeinput did not make dispatch return false');
    check(cancelBefore.value === 'x', 'prevented beforeinput still edited the input');
    check(cancelBeforeEvents.join('|') === 'keydown|beforeinput|keyup', 'prevented beforeinput event sequence mismatch: ' + cancelBeforeEvents.join('|'));

    __emoonSetBodyHtml('<input id="check" type="checkbox">');
    const checkbox = document.getElementById('check');
    checkbox.click();
    const checkboxValueBefore = checkbox.value;
    const checkboxEvents = [];
    checkbox.addEventListener('keydown', () => checkboxEvents.push('keydown'));
    checkbox.addEventListener('beforeinput', () => checkboxEvents.push('beforeinput'));
    checkbox.addEventListener('input', () => checkboxEvents.push('input'));
    checkbox.addEventListener('keyup', () => checkboxEvents.push('keyup'));
    check(__emoonDispatchKey('x') === true, 'checkbox key dispatch was unexpectedly canceled');
    check(checkbox.value === checkboxValueBefore, 'non-text input received text editing input');
    check(checkboxEvents.join('|') === 'keydown|keyup', 'non-text input emitted edit events: ' + checkboxEvents.join('|'));

    __emoonSetBodyHtml('<textarea id="ta">ab\ncd</textarea>');
    const textarea = document.getElementById('ta');
    check(textarea.value === 'ab\ncd', 'parsed textarea text did not initialize the value property');
    textarea.click();
    check(document.activeElement === textarea, 'click did not focus textarea');
    check(textarea.selectionStart === 5 && textarea.selectionEnd === 5, 'textarea click caret mismatch');
    textarea.setSelectionRange(2, 2);
    const textareaEvents = [];
    textarea.addEventListener('beforeinput', (e) => textareaEvents.push('beforeinput:' + e.inputType));
    textarea.addEventListener('input', (e) => textareaEvents.push('input:' + e.inputType));
    check(__emoonDispatchKey('Enter') === true, 'textarea Enter dispatch was unexpectedly canceled');
    check(textarea.value === 'ab\n\ncd', 'textarea Enter did not insert a line break');
    check(textarea.selectionStart === 3 && textarea.selectionEnd === 3, 'textarea Enter caret mismatch');
    check(textareaEvents.join('|') === 'beforeinput:insertLineBreak|input:insertLineBreak', 'textarea Enter inputType mismatch: ' + textareaEvents.join('|'));
    const textareaSerialized = __emoonSerializeDocument();
    check(textareaSerialized.includes('<textarea id="ta">ab\n\ncd</textarea>'), 'textarea repaint serialization missing line breaks: ' + textareaSerialized);

    __emoonSetBodyHtml('<input id="one"><button id="two">Two</button><div id="three" tabindex="0"></div>');
    const one = document.getElementById('one');
    const two = document.getElementById('two');
    const three = document.getElementById('three');
    const keyupTargets = [];
    one.addEventListener('keyup', () => keyupTargets.push('one'));
    two.addEventListener('keyup', () => keyupTargets.push('two'));
    three.addEventListener('keyup', () => keyupTargets.push('three'));
    one.click();
    check(__emoonDispatchKey('Tab') === true, 'Tab dispatch was unexpectedly canceled');
    check(document.activeElement === two, 'Tab did not move focus to the second control');
    check(keyupTargets.join('|') === 'two', 'keyup did not move with focus after Tab: ' + keyupTargets.join('|'));
    check(__emoonDispatchKey('Tab') === true, 'second Tab dispatch was unexpectedly canceled');
    check(document.activeElement === three, 'Tab did not move focus to a tabindex element');
    check(keyupTargets.join('|') === 'two|three', 'second keyup did not move with focus after Tab: ' + keyupTargets.join('|'));

    for (const C of [KeyboardEvent, MouseEvent]) {
      const ev = new C('test', { ctrlKey: true, shiftKey: true, modifierAltGraph: true });
      check(ev.getModifierState('Control') && ev.getModifierState('Shift') && ev.getModifierState('AltGraph'), 'active modifiers');
      check(!ev.getModifierState('Alt') && !ev.getModifierState('Meta') && !ev.getModifierState('ctrl') && !ev.getModifierState('constructor'), 'inactive modifiers');
    }
    __emoonSetBodyHtml('<div id="emoonHit1"></div><div id="" contenteditable="true"></div>');
    const unnamedHost = document.body.children[1];
    const layout = __emoonSerializeLayout();
    check(layout.includes('id="emoonHit2"') && __emoonHitTarget('emoonHit2') === unnamedHost, 'anonymous editable layout target');
    check(!__emoonSerializeDocument().includes('emoonHit2') && unnamedHost.id === '', 'no public id mutation');
    // A private line box follows the host's own font and line height.
    check(layout.includes('>\u200b</div>') && !layout.includes('min-height:'),
          'empty editing host needs a caret line without an imposed minimum');
    check(!unnamedHost.style.cssText && unnamedHost.childNodes.length === 0 &&
          !__emoonSerializeDocument().includes('\u200b'), 'caret placeholder leaked into the DOM');
    unnamedHost.style.minHeight = '54px';
    const authored = __emoonSerializeLayout();
    check(/min-height:\s*54px/.test(authored) && authored.includes('>\u200b</div>'),
          'caret line should preserve an authored minimum');
    const measured = document.createRange();
    check(measured.getBoundingClientRect().height === 0, 'empty range');
    unnamedHost.getBoundingClientRect = () => ({left:5, right:25, width:20, height:16});
    unnamedHost.textContent = 'test';
    check(!__emoonSerializeLayout().includes('\u200b'), 'placeholder remained after typing');
    measured.setStart(unnamedHost.firstChild, 1);
    measured.setEnd(unnamedHost.firstChild, 2);
    check(measured.getBoundingClientRect().width === 20, 'range enclosing box');
    measured.collapse(true);
    check(measured.getBoundingClientRect().width === 0 && measured.getBoundingClientRect().right === 5, 'collapsed range');
    check(__emoonHitTarget('emoonHit1') === document.body.children[0], 'preserve explicit id');
    document.body.removeChild(unnamedHost);
    check(__emoonHitTarget('emoonHit2') === null, 'reject detached layout target');
    const mixed = document.createElement('div');
    mixed.setAttribute('contentEditable', 'true');
    check(mixed.isContentEditable && mixed.getAttribute('CONTENTEDITABLE') === 'true', 'HTML attribute case');
    mixed.toggleAttribute('ContentEditable', false);
    check(!mixed.hasAttribute('contenteditable'), 'mixed case toggle');
    mixed.setAttribute('DATA-Ä', '1');
    check(mixed.hasAttribute('data-Ä') && !mixed.hasAttribute('data-ä'), 'ASCII folding only');
    mixed.removeAttribute('Data-Ä');
    check(!mixed.hasAttribute('data-Ä'), 'mixed case removal');
    const vector = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
    vector.setAttribute('viewBox', '0 0 1 1');
    check(!vector.hasAttribute('viewbox') && vector.hasAttribute('viewBox'), 'SVG case');
    __emoonSetBodyHtml('<div id="ce" contenteditable="true">a<b>bc</b>d<span id="inner"></span></div>');
    const ce = document.getElementById('ce');
    const bold = ce.querySelector('b');
    const inner = document.getElementById('inner');
    inner.click();
    check(document.activeElement === ce, 'click inside contenteditable did not focus the editing host');
    const ceEvents = [];
    ce.addEventListener('keydown', (e) => ceEvents.push('keydown:' + e.key));
    ce.addEventListener('beforeinput', (e) => ceEvents.push('beforeinput:' + e.inputType + ':' + String(e.data)));
    ce.addEventListener('input', (e) => ceEvents.push('input:' + e.inputType + ':' + String(e.data)));
    ce.addEventListener('keyup', (e) => ceEvents.push('keyup:' + e.key));

    check(__emoonDispatchKey('X') === true, 'contenteditable printable dispatch was unexpectedly canceled');
    check(ce.textContent === 'abcdX', 'contenteditable printable insertion mismatch: ' + ce.textContent);
    check(ceEvents.join('|') === 'keydown:X|beforeinput:insertText:X|input:insertText:X|keyup:X', 'contenteditable printable event order mismatch: ' + ceEvents.join('|'));

    const boldText = bold.firstChild;
    getSelection().collapse(boldText, 1);
    ceEvents.length = 0;
    check(__emoonDispatchKey('Y') === true, 'contenteditable nested insertion was unexpectedly canceled');
    check(ce.textContent === 'abYcdX', 'contenteditable nested insertion mismatch: ' + ce.textContent);
    check(getSelection().anchorNode === boldText && getSelection().anchorOffset === 2, 'contenteditable nested caret mismatch');
    check(ceEvents.join('|') === 'keydown:Y|beforeinput:insertText:Y|input:insertText:Y|keyup:Y', 'contenteditable nested event order mismatch: ' + ceEvents.join('|'));

    ceEvents.length = 0;
    check(__emoonDispatchKey('ArrowLeft') === true, 'contenteditable ArrowLeft was unexpectedly canceled');
    check(getSelection().anchorNode === boldText && getSelection().anchorOffset === 1, 'contenteditable ArrowLeft caret mismatch');
    check(ceEvents.join('|') === 'keydown:ArrowLeft|keyup:ArrowLeft', 'contenteditable ArrowLeft emitted edit events: ' + ceEvents.join('|'));
    check(__emoonDispatchKey('ArrowRight') === true, 'contenteditable ArrowRight was unexpectedly canceled');
    check(getSelection().anchorNode === boldText && getSelection().anchorOffset === 2, 'contenteditable ArrowRight caret mismatch');

    const firstText = ce.firstChild;
    const lastText = bold.nextSibling;
    getSelection().setBaseAndExtent(lastText, 1, firstText, 1);
    check(getSelection().toString() === 'bYcd', 'contenteditable selection text mismatch: ' + getSelection().toString());
    ceEvents.length = 0;
    check(__emoonDispatchKey('Backspace') === true, 'contenteditable Backspace was unexpectedly canceled');
    check(ce.textContent === 'aX', 'contenteditable cross-node deletion mismatch: ' + ce.textContent);
    check(ceEvents.join('|') === 'keydown:Backspace|beforeinput:deleteContentBackward:null|input:deleteContentBackward:null|keyup:Backspace', 'contenteditable deletion event order mismatch: ' + ceEvents.join('|'));
    const ceSerialized = __emoonSerializeDocument();
    check(ceSerialized.includes('a<b></b>X'), 'contenteditable repaint serialization missing edited text: ' + ceSerialized);
    check(ceSerialized.includes('<span id="inner"></span>'), 'contenteditable serialization lost sibling structure: ' + ceSerialized);

    ceEvents.length = 0;
    check(__emoonDispatchKey('Enter') === true, 'contenteditable Enter was unexpectedly canceled');
    check(ce.textContent === 'a\nX', 'contenteditable Enter insertion mismatch: ' + ce.textContent);
    check(ceEvents.join('|') === 'keydown:Enter|beforeinput:insertParagraph:null|input:insertParagraph:null|keyup:Enter', 'contenteditable Enter event order mismatch: ' + ceEvents.join('|'));
    check(__emoonSerializeDocument().includes('a\n<b></b>X'), 'contenteditable repaint serialization missing inserted line break');

    __emoonSetBodyHtml('<input id="target-control" value="ab"><div id="target-ce" contenteditable="true">ab</div>');
    const targetControl = document.getElementById('target-control');
    targetControl.click();
    targetControl.setSelectionRange(1, 1);
    let controlTargetRanges = null;
    let controlInputTargetRanges = null;
    targetControl.addEventListener('beforeinput', (e) => { controlTargetRanges = e.getTargetRanges(); });
    targetControl.addEventListener('input', (e) => { controlInputTargetRanges = e.getTargetRanges(); });
    check(__emoonDispatchKey('q') === true, 'target-range control dispatch was unexpectedly canceled');
    check(Array.isArray(controlTargetRanges) && controlTargetRanges.length === 0, 'control beforeinput target ranges were not empty');
    check(Array.isArray(controlInputTargetRanges) && controlInputTargetRanges.length === 0, 'control input target ranges were not empty');

    const targetCe = document.getElementById('target-ce');
    const targetCeText = targetCe.firstChild;
    targetCe.click();
    getSelection().collapse(targetCeText, 1);
    let ceTargetRanges = null;
    let ceInputTargetRanges = null;
    targetCe.addEventListener('beforeinput', (e) => {
      getSelection().collapse(targetCeText, 2);
      ceTargetRanges = e.getTargetRanges();
    });
    targetCe.addEventListener('input', (e) => { ceInputTargetRanges = e.getTargetRanges(); });
    check(__emoonDispatchKey('q') === true, 'target-range contenteditable dispatch was unexpectedly canceled');
    check(targetCe.textContent === 'abq', 'beforeinput selection mutation was not reflected by the edit');
    check(Array.isArray(ceTargetRanges) && ceTargetRanges.length === 1, 'contenteditable beforeinput target range missing');
    const targetSnapshot = ceTargetRanges[0];
    check(targetSnapshot instanceof StaticRange, 'contenteditable target range was not static');
    check(targetSnapshot.startContainer === targetCeText && targetSnapshot.startOffset === 1 &&
      targetSnapshot.endContainer === targetCeText && targetSnapshot.endOffset === 1 && targetSnapshot.collapsed,
      'contenteditable target range was not a pre-dispatch selection snapshot');
    check(Array.isArray(ceInputTargetRanges) && ceInputTargetRanges.length === 0, 'contenteditable input target ranges were not empty');
    check(new InputEvent('beforeinput').getTargetRanges().length === 0, 'detached InputEvent target ranges were not empty');

    __emoonSetBodyHtml('<span>out</span><div id="mod-ce" contenteditable="true">a😀b<b>cd</b>e</div><span>tail</span>');
    const modCe = document.getElementById('mod-ce');
    const modFirst = modCe.firstChild;
    const modBoldText = modCe.querySelector('b').firstChild;
    const modLast = modCe.lastChild;
    const selection = getSelection();
    modCe.click();
    selection.collapse(modFirst, 1);
    selection.modify('move', 'forward', 'character');
    check(selection.focusNode === modFirst && selection.focusOffset === 3, 'forward character movement split a surrogate pair');
    selection.modify('move', 'backward', 'character');
    check(selection.focusNode === modFirst && selection.focusOffset === 1, 'backward character movement split a surrogate pair');
    selection.modify('move', 'right', 'character');
    check(selection.focusNode === modFirst && selection.focusOffset === 3, 'right character movement mismatch');
    selection.modify('move', 'left', 'character');
    check(selection.focusNode === modFirst && selection.focusOffset === 1, 'left character movement mismatch');

    selection.collapse(modFirst, 4);
    selection.modify('move', 'forward', 'character');
    check(selection.focusNode === modBoldText && selection.focusOffset === 1, 'forward character movement did not cross into the nested text node');
    selection.modify('move', 'backward', 'character');
    check(selection.focusNode === modFirst && selection.focusOffset === 4, 'backward character movement did not cross back to the preceding text node');

    selection.collapse(modFirst, 3);
    selection.modify('extend', 'backward', 'character');
    check(selection.anchorNode === modFirst && selection.anchorOffset === 3 &&
      selection.focusNode === modFirst && selection.focusOffset === 1 && selection.toString() === '😀',
      'backward character extension did not select the whole surrogate pair');
    selection.modify('extend', 'backward', 'character');
    check(selection.focusOffset === 0 && selection.toString() === 'a😀', 'repeated backward character extension mismatch');
    selection.modify('extend', 'right', 'character');
    check(selection.focusOffset === 1 && selection.toString() === '😀', 'right character extension did not shrink toward the anchor');
    check(__emoonDispatchKey('Backspace') === true, 'Backspace after character extension was unexpectedly canceled');
    check(modCe.textContent === 'abcde', 'Backspace after character extension mismatch: ' + modCe.textContent);

    selection.setBaseAndExtent(modFirst, 0, modFirst, 1);
    selection.modify('move', 'forward', 'character');
    check(selection.isCollapsed && selection.focusNode === modFirst && selection.focusOffset === 1, 'forward move did not collapse a non-collapsed selection to its end');
    selection.collapse(modFirst, 0);
    selection.modify('extend', 'backward', 'character');
    check(selection.isCollapsed && selection.focusNode === modFirst && selection.focusOffset === 0, 'backward extension escaped the start of the editable root');
    selection.collapse(modLast, modLast.data.length);
    selection.modify('move', 'forward', 'character');
    check(selection.focusNode === modLast && selection.focusOffset === modLast.data.length, 'forward movement escaped the end of the editable root');

    __emoonSetBodyHtml('<div id="cancel-ce" contenteditable="true">ab</div>');
    const cancelCe = document.getElementById('cancel-ce');
    cancelCe.click();
    const cancelCeEvents = [];
    cancelCe.addEventListener('keydown', () => cancelCeEvents.push('keydown'));
    cancelCe.addEventListener('beforeinput', (e) => { cancelCeEvents.push('beforeinput'); e.preventDefault(); });
    cancelCe.addEventListener('input', () => cancelCeEvents.push('input'));
    cancelCe.addEventListener('keyup', () => cancelCeEvents.push('keyup'));
    check(__emoonDispatchKey('z') === false, 'prevented contenteditable beforeinput did not make dispatch return false');
    check(cancelCe.textContent === 'ab', 'prevented contenteditable beforeinput still edited the root');
    check(cancelCeEvents.join('|') === 'keydown|beforeinput|keyup', 'prevented contenteditable beforeinput event sequence mismatch: ' + cancelCeEvents.join('|'));

    __emoonSetBodyHtml('<input id="click-lock">');
    const locked = document.getElementById('click-lock');
    document.body.focus();
    const preventer = (e) => e.preventDefault();
    locked.addEventListener('click', preventer);
    check(locked.click() === false, 'prevented click did not return false');
    check(document.activeElement === document.body, 'prevented click still focused input');
    locked.removeEventListener('click', preventer);
    check(locked.click() === true, 'unprevented click did not complete');
    check(document.activeElement === locked, 'unprevented click did not focus input');

    return {
      insertEvents,
      backspaceEvents,
      deleteEvents,
      inputValue: input.value,
      nativeSetterBypassed: interceptedValueWrites === 0,
      keydownCancelEvents: cancelKeydownEvents.join('|'),
      beforeinputCancelEvents: cancelBeforeEvents.join('|'),
      checkboxEvents: checkboxEvents.join('|'),
      textareaValue: textarea.value,
      textareaEvents: textareaEvents.join('|'),
      keyupTargets: keyupTargets.join('|'),
      contentEditableText: ce.textContent,
      contentEditableSerialized: ceSerialized,
      keyActionDirtyCount,
    };
  })()
  `,
  sandbox,
  { filename: 'editable-keys.js' },
)

if (!result.nativeSetterBypassed) {
  throw new Error('native setter bypass regression')
}
if (result.textareaValue !== 'ab\n\ncd' || result.contentEditableText !== 'a\nX') {
  throw new Error(`editable value regression: ${JSON.stringify(result)}`)
}
if (dirtyCount === 0) {
  throw new Error('editable key actions did not mark the document dirty')
}

console.log('Editable key DOM defaults PASS:', JSON.stringify({ ...result, dirtyCount }))
