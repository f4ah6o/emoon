#!/usr/bin/env node
/**
 * Bare-V8 web primitive acceptance checks.
 *
 * Extracts the JavaScript embedded in electron_v2/web_primitives.mbt and runs it
 * in a vm context with no Node.js globals. The only host timer hook used by the
 * fallback path is the explicit manual pump exported by the primitive itself.
 */

import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import vm from 'node:vm'

const mbtPath = resolve(import.meta.dirname, '../../electron_v2/web_primitives.mbt')
const mbtSrc = readFileSync(mbtPath, 'utf8')
const bootstrapJs = mbtSrc
  .split('\n')
  .filter((line) => line.trimStart().startsWith('#|'))
  .map((line) => line.replace(/^\s*#\|/, ''))
  .join('\n')

assert.ok(bootstrapJs.includes('class AbortController'))
assert.ok(bootstrapJs.includes('class TextEncoder'))
assert.ok(!/^import\s/m.test(bootstrapJs))
assert.ok(!/\brequire\s*\(/.test(bootstrapJs))
assert.ok(!/\bprocess\s*\./.test(bootstrapJs))
assert.ok(!/\bBuffer\b/.test(bootstrapJs))

const sandbox = vm.createContext({})
vm.runInContext(bootstrapJs, sandbox, { filename: 'emoon-web-primitives.js' })
const run = (source) => vm.runInContext(source, sandbox, { filename: 'web-primitives-check.js' })

const environment = JSON.parse(JSON.stringify(run(`({
  processType: typeof process,
  requireType: typeof require,
  bufferType: typeof Buffer,
  cryptoType: typeof crypto,
  setTimeoutType: typeof setTimeout,
  abortControllerType: typeof AbortController,
  abortSignalType: typeof AbortSignal,
  textEncoderType: typeof TextEncoder,
  textDecoderType: typeof TextDecoder,
  domExceptionType: typeof DOMException,
  eventType: typeof Event,
  eventTargetType: typeof EventTarget,
})`)))
assert.deepEqual(environment, {
  processType: 'undefined',
  requireType: 'undefined',
  bufferType: 'undefined',
  cryptoType: 'undefined',
  setTimeoutType: 'undefined',
  abortControllerType: 'function',
  abortSignalType: 'function',
  textEncoderType: 'function',
  textDecoderType: 'function',
  domExceptionType: 'function',
  eventType: 'function',
  eventTargetType: 'function',
})

const abortBehavior = JSON.parse(JSON.stringify(run(`
(() => {
  const out = {};
  const controller = new AbortController();
  out.sameSignal = controller.signal === controller.signal;
  out.instance = controller.signal instanceof AbortSignal;
  out.eventTargetInstance = controller.signal instanceof EventTarget;
  out.initialAborted = controller.signal.aborted;
  out.initialReasonUndefined = controller.signal.reason === undefined;
  try { new AbortSignal(); out.illegalConstructor = false; }
  catch (err) { out.illegalConstructor = err instanceof TypeError; }

  const events = [];
  controller.signal.onabort = (event) => {
    events.push('handler:' + event.type + ':' + (event.target === controller.signal));
  };
  controller.signal.addEventListener('abort', () => events.push('listener'), { once: true });
  const customReason = { why: 'stop' };
  controller.abort(customReason);
  controller.abort('ignored second reason');
  out.events = events.join('|');
  out.aborted = controller.signal.aborted;
  out.reasonIdentity = controller.signal.reason === customReason;
  let thrown = null;
  try { controller.signal.throwIfAborted(); } catch (err) { thrown = err; }
  out.throwIdentity = thrown === customReason;

  let onceCount = 0;
  const onceListener = () => {
    onceCount++;
    controller.signal.dispatchEvent(new Event('x'));
  };
  controller.signal.addEventListener('x', onceListener, { once: true });
  controller.signal.dispatchEvent(new Event('x'));
  controller.signal.dispatchEvent(new Event('x'));
  out.nestedOnceCount = onceCount;

  let dedupeCount = 0;
  const dedupeListener = () => { dedupeCount++; };
  controller.signal.addEventListener('dedupe', dedupeListener);
  controller.signal.addEventListener('dedupe', dedupeListener);
  controller.signal.dispatchEvent(new Event('dedupe'));
  out.dedupeCount = dedupeCount;

  let removeCount = 0;
  const removedListener = () => { removeCount++; };
  controller.signal.addEventListener('removed', removedListener);
  controller.signal.removeEventListener('removed', removedListener);
  controller.signal.dispatchEvent(new Event('removed'));
  out.removeCount = removeCount;

  const defaultController = new AbortController();
  defaultController.abort();
  out.defaultReasonName = defaultController.signal.reason.name;
  out.defaultReasonCode = defaultController.signal.reason.code;
  out.defaultReasonDOMException = defaultController.signal.reason instanceof DOMException;

  const staticCustom = { staticReason: true };
  const staticSignal = AbortSignal.abort(staticCustom);
  out.staticAborted = staticSignal.aborted;
  out.staticReasonIdentity = staticSignal.reason === staticCustom;
  const staticDefault = AbortSignal.abort();
  out.staticDefaultName = staticDefault.reason.name;

  let notThrown = true;
  try { new AbortController().signal.throwIfAborted(); } catch (_) { notThrown = false; }
  out.notThrownWhenActive = notThrown;
  return out;
})()
`)))
assert.deepEqual(abortBehavior, {
  sameSignal: true,
  instance: true,
  eventTargetInstance: true,
  initialAborted: false,
  initialReasonUndefined: true,
  illegalConstructor: true,
  events: 'handler:abort:true|listener',
  aborted: true,
  reasonIdentity: true,
  throwIdentity: true,
  nestedOnceCount: 1,
  dedupeCount: 1,
  removeCount: 0,
  defaultReasonName: 'AbortError',
  defaultReasonCode: 20,
  defaultReasonDOMException: true,
  staticAborted: true,
  staticReasonIdentity: true,
  staticDefaultName: 'AbortError',
  notThrownWhenActive: true,
})

const abortAny = JSON.parse(JSON.stringify(run(`
(() => {
  const first = new AbortController();
  const second = new AbortController();
  const dependent = AbortSignal.any([first.signal, second.signal]);
  const before = dependent.aborted;
  const reason = { source: 'first' };
  first.abort(reason);
  const after = dependent.aborted;
  const sameReason = dependent.reason === reason;
  const already = AbortSignal.any([second.signal, AbortSignal.abort('already')]);
  const empty = AbortSignal.any([]);
  return {
    before,
    after,
    sameReason,
    alreadyAborted: already.aborted,
    alreadyReason: already.reason,
    emptyActive: !empty.aborted,
  };
})()
`)))
assert.deepEqual(abortAny, {
  before: false,
  after: true,
  sameReason: true,
  alreadyAborted: true,
  alreadyReason: 'already',
  emptyActive: true,
})

const fallbackTimeout = JSON.parse(JSON.stringify(run(`
(() => {
  const signal = AbortSignal.timeout(10000);
  const start = Date.now();
  const initially = signal.aborted;
  __emoonRunAbortTimeouts(start + 1000);
  const early = signal.aborted;
  __emoonRunAbortTimeouts(start + 10000);
  return {
    initially,
    early,
    aborted: signal.aborted,
    reasonName: signal.reason && signal.reason.name,
    reasonCode: signal.reason && signal.reason.code,
    reasonDOMException: signal.reason instanceof DOMException,
  };
})()
`)))
assert.deepEqual(fallbackTimeout, {
  initially: false,
  early: false,
  aborted: true,
  reasonName: 'TimeoutError',
  reasonCode: 23,
  reasonDOMException: true,
})

const schedulerSandbox = vm.createContext({})
vm.runInContext(`
  var __scheduledTimeouts = [];
  function setTimeout(callback, milliseconds) {
    __scheduledTimeouts.push({ callback, milliseconds });
    return __scheduledTimeouts.length;
  }
`, schedulerSandbox, { filename: 'scheduler-host.js' })
vm.runInContext(bootstrapJs, schedulerSandbox, { filename: 'emoon-web-primitives.js' })
const scheduled = JSON.parse(JSON.stringify(vm.runInContext(`
(() => {
  globalThis.__timeoutSignal = AbortSignal.timeout(7);
  return {
    count: __scheduledTimeouts.length,
    milliseconds: __scheduledTimeouts[0] && __scheduledTimeouts[0].milliseconds,
    before: __timeoutSignal.aborted,
  };
})()
`, schedulerSandbox, { filename: 'web-primitives-scheduler-check.js' })))
assert.deepEqual(scheduled, { count: 1, milliseconds: 7, before: false })
vm.runInContext('__scheduledTimeouts[0].callback()', schedulerSandbox)
assert.equal(vm.runInContext('__timeoutSignal.aborted', schedulerSandbox), true)
assert.equal(vm.runInContext('__timeoutSignal.reason.name', schedulerSandbox), 'TimeoutError')

const encoderBehavior = JSON.parse(JSON.stringify(run(`
(() => {
  const encoder = new TextEncoder();
  const hex = (bytes) => Array.from(bytes, (byte) => byte.toString(16).padStart(2, '0')).join('');
  const out = {
    encoding: encoder.encoding,
    ascii: hex(encoder.encode('A')),
    mixed: hex(encoder.encode('aé中😀')),
    loneHigh: hex(encoder.encode('\\uD800')),
    loneLow: hex(encoder.encode('\\uDC00')),
    highThenAscii: hex(encoder.encode('\\uD800A')),
    validPair: hex(encoder.encode('😀')),
  };

  const small = new Uint8Array(4);
  const smallResult = encoder.encodeInto('A😀B', small);
  out.encodeIntoSmall = smallResult.read + '/' + smallResult.written + '/' + hex(small);
  const exact = new Uint8Array(5);
  const exactResult = encoder.encodeInto('A😀B', exact);
  out.encodeIntoExact = exactResult.read + '/' + exactResult.written + '/' + hex(exact);
  const full = new Uint8Array(6);
  const fullResult = encoder.encodeInto('A😀B', full);
  out.encodeIntoFull = fullResult.read + '/' + fullResult.written + '/' + hex(full);

  const backing = new Uint8Array(10);
  const view = backing.subarray(2, 8);
  const viewResult = encoder.encodeInto('é', view);
  out.encodeIntoView = viewResult.read + '/' + viewResult.written + '/' + backing[2].toString(16) + backing[3].toString(16);
  try {
    encoder.encodeInto('x', new DataView(new ArrayBuffer(2)));
    out.invalidDestinationTypeError = false;
  } catch (err) {
    out.invalidDestinationTypeError = err instanceof TypeError;
  }
  return out;
})()
`)))
assert.deepEqual(encoderBehavior, {
  encoding: 'utf-8',
  ascii: '41',
  mixed: '61c3a9e4b8adf09f9880',
  loneHigh: 'efbfbd',
  loneLow: 'efbfbd',
  highThenAscii: 'efbfbd41',
  validPair: 'f09f9880',
  encodeIntoSmall: '1/1/41000000',
  encodeIntoExact: '3/5/41f09f9880',
  encodeIntoFull: '4/6/41f09f988042',
  encodeIntoView: '1/2/c3a9',
  invalidDestinationTypeError: true,
})

const decoderBehavior = JSON.parse(JSON.stringify(run(`
(() => {
  const bytes = (items) => new Uint8Array(items);
  const decoder = new TextDecoder();
  const out = {
    encoding: decoder.encoding,
    fatalDefault: decoder.fatal,
    ignoreBOMDefault: decoder.ignoreBOM,
    empty: decoder.decode() === '',
    simple: decoder.decode(bytes([0x61, 0xC3, 0xA9, 0xE4, 0xB8, 0xAD, 0xF0, 0x9F, 0x98, 0x80])) === 'aé中😀',
    continuationMalformed: decoder.decode(bytes([0x80])) === '\\uFFFD',
    overlongMalformed: decoder.decode(bytes([0xC0, 0xAF])) === '\\uFFFD\\uFFFD',
    surrogateMalformed: decoder.decode(bytes([0xED, 0xA0, 0x80])) === '\\uFFFD\\uFFFD\\uFFFD',
    truncatedMalformed: decoder.decode(bytes([0xE2, 0x82])) === '\\uFFFD',
    invalidMiddle: decoder.decode(bytes([0xE2, 0x28, 0xA1])) === '\\uFFFD(\\uFFFD',
    validAfterMalformed: decoder.decode(bytes([0xE0, 0x80, 0x80, 0x41])) === '\\uFFFD\\uFFFD\\uFFFD' + 'A',
  };

  try {
    new TextDecoder('utf-8', { fatal: true }).decode(bytes([0x80]));
    out.fatalThrowsTypeError = false;
  } catch (err) {
    out.fatalThrowsTypeError = err instanceof TypeError;
  }
  out.fatalValid = new TextDecoder('utf8', { fatal: true }).decode(bytes([0xE2, 0x82, 0xAC])) === '€';

  const streamDecoder = new TextDecoder();
  const chunks = [];
  for (const byte of [0xF0, 0x9F, 0x98, 0x80]) {
    chunks.push(streamDecoder.decode(bytes([byte]), { stream: true }));
  }
  out.streamChunks = chunks.map((chunk) => chunk.length).join(',');
  out.streamResult = chunks.join('') === '😀';

  const flushing = new TextDecoder();
  out.streamPartialEmpty = flushing.decode(bytes([0xE2, 0x82]), { stream: true }) === '';
  out.streamFlushReplacement = flushing.decode() === '\\uFFFD';

  const bom = [0xEF, 0xBB, 0xBF, 0x61];
  out.bomStripped = new TextDecoder().decode(bytes(bom)) === 'a';
  out.bomPreserved = new TextDecoder('utf-8', { ignoreBOM: true }).decode(bytes(bom)) === '\\uFEFFa';
  const splitBom = new TextDecoder();
  const splitFirst = splitBom.decode(bytes([0xEF]), { stream: true });
  const splitSecond = splitBom.decode(bytes([0xBB, 0xBF, 0x61]), { stream: true });
  out.splitBom = splitFirst === '' && splitSecond === 'a';
  const midstream = new TextDecoder();
  out.midstreamFirst = midstream.decode(bytes([0x61]), { stream: true }) === 'a';
  out.midstreamBomKept = midstream.decode(bytes([0xEF, 0xBB, 0xBF]), { stream: true }) === '\\uFEFF';

  const backing = new ArrayBuffer(8);
  const backingBytes = new Uint8Array(backing);
  backingBytes.set([0x63, 0x20, 0xC3, 0xA9, 0x20, 0x64, 0x00, 0x00]);
  out.uint8Subarray = new TextDecoder().decode(new Uint8Array(backing, 1, 4)) === ' é ';
  out.dataView = new TextDecoder().decode(new DataView(backing, 1, 4)) === ' é ';
  const wideBacking = new ArrayBuffer(4);
  new Uint8Array(wideBacking).set([0x61, 0x00, 0x62, 0x00]);
  out.uint16ViewBytes = new TextDecoder().decode(new Uint16Array(wideBacking)) === 'a\\u0000b\\u0000';
  out.arrayBuffer = new TextDecoder().decode(bytes([0x41]).buffer) === 'A';

  try {
    new TextDecoder().decode(null);
    out.nullInputTypeError = false;
  } catch (err) {
    out.nullInputTypeError = err instanceof TypeError;
  }
  const labeled = new TextDecoder(' UTF8 ', { fatal: true, ignoreBOM: true });
  out.labelNormalized = labeled.encoding === 'utf-8' && labeled.fatal === true && labeled.ignoreBOM === true;
  try {
    new TextDecoder('utf-16');
    out.invalidLabelRangeError = false;
  } catch (err) {
    out.invalidLabelRangeError = err instanceof RangeError;
  }
  return out;
})()
`)))
assert.deepEqual(decoderBehavior, {
  encoding: 'utf-8',
  fatalDefault: false,
  ignoreBOMDefault: false,
  empty: true,
  simple: true,
  continuationMalformed: true,
  overlongMalformed: true,
  surrogateMalformed: true,
  truncatedMalformed: true,
  invalidMiddle: true,
  validAfterMalformed: true,
  fatalThrowsTypeError: true,
  fatalValid: true,
  streamChunks: '0,0,0,2',
  streamResult: true,
  streamPartialEmpty: true,
  streamFlushReplacement: true,
  bomStripped: true,
  bomPreserved: true,
  splitBom: true,
  midstreamFirst: true,
  midstreamBomKept: true,
  uint8Subarray: true,
  dataView: true,
  uint16ViewBytes: true,
  arrayBuffer: true,
  nullInputTypeError: true,
  labelNormalized: true,
  invalidLabelRangeError: true,
})

console.log('Bare V8 web primitives PASS:', JSON.stringify({
  abort: true,
  timeout: true,
  encoder: true,
  decoder: true,
  typedViews: true,
  malformed: true,
  surrogates: true,
}))
