///|
/// Bare-V8 web platform primitives for renderer realms.
///
/// This source is dependency-free JavaScript embedded in MoonBit. It must not
/// import modules or depend on Node.js globals: renderer contexts only provide
/// ECMAScript intrinsics plus host-installed timer hooks.
pub fn web_primitives_js() -> String {
  let s =
    #|(() => {
    #|  const g = globalThis;
    #|  const objectToString = Object.prototype.toString;
    #|
    #|  const domExceptionCodes = {
    #|    IndexSizeError: 1,
    #|    DOMStringSizeError: 2,
    #|    HierarchyRequestError: 3,
    #|    WrongDocumentError: 4,
    #|    InvalidCharacterError: 5,
    #|    NoDataAllowedError: 6,
    #|    NoModificationAllowedError: 7,
    #|    NotFoundError: 8,
    #|    NotSupportedError: 9,
    #|    InUseAttributeError: 10,
    #|    InvalidStateError: 11,
    #|    SyntaxError: 12,
    #|    InvalidModificationError: 13,
    #|    NamespaceError: 14,
    #|    InvalidAccessError: 15,
    #|    ValidationError: 16,
    #|    TypeMismatchError: 17,
    #|    SecurityError: 18,
    #|    NetworkError: 19,
    #|    AbortError: 20,
    #|    URLMismatchError: 21,
    #|    QuotaExceededError: 22,
    #|    TimeoutError: 23,
    #|    InvalidNodeTypeError: 24,
    #|    DataCloneError: 25,
    #|  };
    #|  const domExceptionConstantNames = {
    #|    IndexSizeError: 'INDEX_SIZE_ERR',
    #|    DOMStringSizeError: 'DOMSTRING_SIZE_ERR',
    #|    HierarchyRequestError: 'HIERARCHY_REQUEST_ERR',
    #|    WrongDocumentError: 'WRONG_DOCUMENT_ERR',
    #|    InvalidCharacterError: 'INVALID_CHARACTER_ERR',
    #|    NoDataAllowedError: 'NO_DATA_ALLOWED_ERR',
    #|    NoModificationAllowedError: 'NO_MODIFICATION_ALLOWED_ERR',
    #|    NotFoundError: 'NOT_FOUND_ERR',
    #|    NotSupportedError: 'NOT_SUPPORTED_ERR',
    #|    InUseAttributeError: 'INUSE_ATTRIBUTE_ERR',
    #|    InvalidStateError: 'INVALID_STATE_ERR',
    #|    SyntaxError: 'SYNTAX_ERR',
    #|    InvalidModificationError: 'INVALID_MODIFICATION_ERR',
    #|    NamespaceError: 'NAMESPACE_ERR',
    #|    InvalidAccessError: 'INVALID_ACCESS_ERR',
    #|    ValidationError: 'VALIDATION_ERR',
    #|    TypeMismatchError: 'TYPE_MISMATCH_ERR',
    #|    SecurityError: 'SECURITY_ERR',
    #|    NetworkError: 'NETWORK_ERR',
    #|    AbortError: 'ABORT_ERR',
    #|    URLMismatchError: 'URL_MISMATCH_ERR',
    #|    QuotaExceededError: 'QUOTA_EXCEEDED_ERR',
    #|    TimeoutError: 'TIMEOUT_ERR',
    #|    InvalidNodeTypeError: 'INVALID_NODE_TYPE_ERR',
    #|    DataCloneError: 'DATA_CLONE_ERR',
    #|  };
    #|
    #|  class DOMExceptionPolyfill extends Error {
    #|    constructor(message = '', name = 'Error') {
    #|      super(String(message));
    #|      this.name = String(name);
    #|      this.code = domExceptionCodes[this.name] || 0;
    #|    }
    #|  }
    #|  for (const [errorName, errorCode] of Object.entries(domExceptionCodes)) {
    #|    const constantName = domExceptionConstantNames[errorName];
    #|    if (!constantName) continue;
    #|    Object.defineProperty(DOMExceptionPolyfill, constantName, { value: errorCode });
    #|    Object.defineProperty(DOMExceptionPolyfill.prototype, constantName, { value: errorCode });
    #|  }
    #|
    #|  const DOMExceptionCtor = typeof g.DOMException === 'function' ? g.DOMException : DOMExceptionPolyfill;
    #|  if (typeof g.DOMException !== 'function') g.DOMException = DOMExceptionPolyfill;
    #|
    #|  function makeDOMException(name, message) {
    #|    try {
    #|      return new DOMExceptionCtor(String(message), String(name));
    #|    } catch (_) {
    #|      const err = new Error(String(message));
    #|      err.name = String(name);
    #|      err.code = domExceptionCodes[err.name] || 0;
    #|      return err;
    #|    }
    #|  }
    #|  function makeAbortError() {
    #|    return makeDOMException('AbortError', 'The operation was aborted.');
    #|  }
    #|  function makeTimeoutError() {
    #|    return makeDOMException('TimeoutError', 'The operation timed out.');
    #|  }
    #|
    #|  class WebPrimitiveEvent {
    #|    constructor(type, init = {}) {
    #|      if (arguments.length === 0) throw new TypeError('Event requires a type');
    #|      this.type = String(type);
    #|      this.bubbles = Boolean(init && init.bubbles);
    #|      this.cancelable = Boolean(init && init.cancelable);
    #|      this.defaultPrevented = false;
    #|      this.target = null;
    #|      this.currentTarget = null;
    #|      this.eventPhase = 0;
    #|      this.timeStamp = Date.now();
    #|      this._stopped = false;
    #|      this._stoppedImmediate = false;
    #|    }
    #|    preventDefault() { if (this.cancelable) this.defaultPrevented = true; }
    #|    stopPropagation() { this._stopped = true; }
    #|    stopImmediatePropagation() { this._stopped = true; this._stoppedImmediate = true; }
    #|    composedPath() { return this.target ? [this.target] : []; }
    #|  }
    #|  WebPrimitiveEvent.NONE = 0;
    #|  WebPrimitiveEvent.CAPTURING_PHASE = 1;
    #|  WebPrimitiveEvent.AT_TARGET = 2;
    #|  WebPrimitiveEvent.BUBBLING_PHASE = 3;
    #|
    #|  const listenerRegistry = new WeakMap();
    #|  function listenerMapFor(target) {
    #|    let registry = listenerRegistry.get(target);
    #|    if (!registry) {
    #|      registry = new Map();
    #|      listenerRegistry.set(target, registry);
    #|    }
    #|    return registry;
    #|  }
    #|  function listenerOptions(options) {
    #|    const objectLike = options !== null && (typeof options === 'object' || typeof options === 'function');
    #|    return {
    #|      capture: options === true || Boolean(objectLike && options.capture),
    #|      once: Boolean(objectLike && options.once),
    #|      passive: Boolean(objectLike && options.passive),
    #|      signal: objectLike ? options.signal : undefined,
    #|    };
    #|  }
    #|  function validListenerCallback(callback) {
    #|    return typeof callback === 'function' ||
    #|      (callback !== null && typeof callback === 'object' && typeof callback.handleEvent === 'function');
    #|  }
    #|  function detachListenerEntry(entry) {
    #|    if (entry && typeof entry.abortRemove === 'function') {
    #|      entry.abortRemove();
    #|      entry.abortRemove = null;
    #|    }
    #|  }
    #|  function removeEventListenerImpl(target, type, callback, options) {
    #|    const capture = listenerOptions(options).capture;
    #|    const registry = listenerRegistry.get(target);
    #|    const list = registry && registry.get(String(type));
    #|    if (!list) return;
    #|    for (let i = 0; i < list.length; i++) {
    #|      const entry = list[i];
    #|      if (entry.callback === callback && entry.capture === capture) {
    #|        detachListenerEntry(entry);
    #|        list.splice(i, 1);
    #|        return;
    #|      }
    #|    }
    #|  }
    #|  function addEventListenerImpl(target, type, callback, options) {
    #|    if (callback === null || callback === undefined) return;
    #|    if (!validListenerCallback(callback)) throw new TypeError('Event listener callback is not callable');
    #|    const parsed = listenerOptions(options);
    #|    const eventType = String(type);
    #|    const registry = listenerMapFor(target);
    #|    if (!registry.has(eventType)) registry.set(eventType, []);
    #|    const list = registry.get(eventType);
    #|    if (list.some((entry) => entry.callback === callback && entry.capture === parsed.capture)) return;
    #|    const abortOption = parsed.signal;
    #|    if (abortOption !== undefined && abortOption !== null) {
    #|      if (typeof abortOption !== 'object' || typeof abortOption.aborted !== 'boolean' ||
    #|          typeof abortOption.addEventListener !== 'function' || typeof abortOption.removeEventListener !== 'function') {
    #|        throw new TypeError('addEventListener signal option must be an AbortSignal');
    #|      }
    #|      if (abortOption.aborted) return;
    #|    }
    #|    const entry = {
    #|      callback,
    #|      capture: parsed.capture,
    #|      once: parsed.once,
    #|      passive: parsed.passive,
    #|      abortRemove: null,
    #|    };
    #|    list.push(entry);
    #|    if (abortOption !== undefined && abortOption !== null) {
    #|      const removeListener = () => {
    #|        removeEventListenerImpl(target, eventType, callback, { capture: parsed.capture });
    #|      };
    #|      abortOption.addEventListener('abort', removeListener, { once: true });
    #|      entry.abortRemove = () => {
    #|        abortOption.removeEventListener('abort', removeListener, { capture: false });
    #|      };
    #|    }
    #|  }
    #|  function reportListenerException(err) {
    #|    if (g.console && typeof g.console.error === 'function') {
    #|      try { g.console.error(err); } catch (_) {}
    #|    }
    #|  }
    #|  function invokeListener(target, entry, event) {
    #|    try {
    #|      if (typeof entry.callback === 'function') entry.callback.call(target, event);
    #|      else entry.callback.handleEvent.call(entry.callback, event);
    #|    } catch (err) {
    #|      reportListenerException(err);
    #|    }
    #|  }
    #|  function dispatchEventImpl(target, event) {
    #|    if (!event || typeof event.type !== 'string' || event.type.length === 0) {
    #|      throw new TypeError('dispatchEvent requires an event with a type');
    #|    }
    #|    const eventType = event.type;
    #|    const originalStop = event.stopPropagation;
    #|    const originalStopImmediate = event.stopImmediatePropagation;
    #|    let stoppedImmediate = false;
    #|    try {
    #|      event.stopImmediatePropagation = function () {
    #|        stoppedImmediate = true;
    #|        if (typeof originalStopImmediate === 'function') originalStopImmediate.call(event);
    #|      };
    #|      event.stopPropagation = function () {
    #|        if (typeof originalStop === 'function') originalStop.call(event);
    #|      };
    #|    } catch (_) {}
    #|    try { if (event.target === null || event.target === undefined) event.target = target; } catch (_) {}
    #|    try { event.currentTarget = target; } catch (_) {}
    #|    try { event.eventPhase = 2; } catch (_) {}
    #|
    #|    const snapshot = (listenerMapFor(target).get(eventType) || []).slice();
    #|    let stopAll = false;
    #|    for (const capturePhase of [true, false]) {
    #|      for (const entry of snapshot) {
    #|        if (entry.capture !== capturePhase) continue;
    #|        const active = listenerMapFor(target).get(eventType) || [];
    #|        if (!active.includes(entry)) continue;
    #|        if (entry.once) removeEventListenerImpl(target, eventType, entry.callback, { capture: entry.capture });
    #|        invokeListener(target, entry, event);
    #|        if (stoppedImmediate || event._stoppedImmediate) {
    #|          stopAll = true;
    #|          break;
    #|        }
    #|      }
    #|      if (stopAll) break;
    #|    }
    #|    try {
    #|      event.stopPropagation = originalStop;
    #|      event.stopImmediatePropagation = originalStopImmediate;
    #|    } catch (_) {}
    #|    try { event.currentTarget = null; } catch (_) {}
    #|    try { event.eventPhase = 0; } catch (_) {}
    #|    return !event.defaultPrevented;
    #|  }
    #|
    #|  class SimpleEventTarget {
    #|    constructor() { listenerMapFor(this); }
    #|    addEventListener(type, callback, options) { addEventListenerImpl(this, type, callback, options); }
    #|    removeEventListener(type, callback, options) { removeEventListenerImpl(this, type, callback, options); }
    #|    dispatchEvent(event) { return dispatchEventImpl(this, event); }
    #|  }
    #|
    #|  function setOnAbortHandler(target, value) {
    #|    const registry = listenerMapFor(target);
    #|    if (!registry.has('abort')) registry.set('abort', []);
    #|    const list = registry.get('abort');
    #|    target._onabort = typeof value === 'function' ? value : null;
    #|    if (target._onabortEntry) {
    #|      if (target._onabort) return;
    #|      const index = list.indexOf(target._onabortEntry);
    #|      if (index >= 0) list.splice(index, 1);
    #|      target._onabortEntry = null;
    #|      return;
    #|    }
    #|    if (!target._onabort) return;
    #|    const entry = {
    #|      callback: (event) => {
    #|        if (typeof target._onabort === 'function') target._onabort.call(target, event);
    #|      },
    #|      capture: false,
    #|      once: false,
    #|      passive: false,
    #|      abortRemove: null,
    #|    };
    #|    list.push(entry);
    #|    target._onabortEntry = entry;
    #|  }
    #|
    #|  if (typeof g.Event !== 'function') g.Event = WebPrimitiveEvent;
    #|  const BaseEventTarget = typeof g.EventTarget === 'function' ? g.EventTarget : SimpleEventTarget;
    #|  if (typeof g.EventTarget !== 'function') g.EventTarget = SimpleEventTarget;
    #|
    #|  function createEvent(type) {
    #|    if (typeof g.Event === 'function') {
    #|      try { return new g.Event(type, { bubbles: false, cancelable: false }); } catch (_) {}
    #|    }
    #|    return new WebPrimitiveEvent(type, { bubbles: false, cancelable: false });
    #|  }
    #|
    #|  const abortSignalToken = Symbol('emoon AbortSignal constructor');
    #|  function abortSignalWithReason(signal, reason, useDefaultWhenUndefined) {
    #|    if (!signal || signal._aborted) return;
    #|    signal._aborted = true;
    #|    signal._reason = useDefaultWhenUndefined && reason === undefined ? makeAbortError() : reason;
    #|    dispatchEventImpl(signal, createEvent('abort'));
    #|  }
    #|
    #|  const fallbackAbortTimers = new Map();
    #|  let nextFallbackAbortTimerId = 1;
    #|  function runFallbackAbortTimers(now) {
    #|    const clock = now === undefined ? Date.now() : Number(now);
    #|    let ran = false;
    #|    for (const [id, timer] of [...fallbackAbortTimers]) {
    #|      if (timer.due > clock) continue;
    #|      fallbackAbortTimers.delete(id);
    #|      ran = true;
    #|      timer.fire();
    #|    }
    #|    return ran;
    #|  }
    #|  if (typeof g.__emoonRunAbortTimeouts !== 'function') {
    #|    g.__emoonRunAbortTimeouts = runFallbackAbortTimers;
    #|  }
    #|  function scheduleAbortTimeout(signal, milliseconds) {
    #|    const fire = () => abortSignalWithReason(signal, makeTimeoutError(), false);
    #|    if (typeof g.setTimeout === 'function') {
    #|      try {
    #|        g.setTimeout(fire, milliseconds);
    #|        return;
    #|      } catch (_) {}
    #|    }
    #|    const id = nextFallbackAbortTimerId++;
    #|    fallbackAbortTimers.set(id, { due: Date.now() + milliseconds, fire });
    #|  }
    #|  function timeoutMilliseconds(value) {
    #|    const number = Number(value);
    #|    if (!Number.isFinite(number) || number === 0) return 0;
    #|    const unsigned64 = 18446744073709551616;
    #|    let converted = Math.trunc(number) % unsigned64;
    #|    if (converted < 0) converted += unsigned64;
    #|    return Math.min(converted, Number.MAX_SAFE_INTEGER);
    #|  }
    #|
    #|  class AbortSignal extends BaseEventTarget {
    #|    constructor(token) {
    #|      if (token !== abortSignalToken) throw new TypeError('Illegal constructor');
    #|      super();
    #|      listenerMapFor(this);
    #|      this._aborted = false;
    #|      this._reason = undefined;
    #|      this._onabort = null;
    #|      this._onabortEntry = null;
    #|    }
    #|    get aborted() { return this._aborted === true; }
    #|    get reason() { return this._reason; }
    #|    get onabort() { return this._onabort; }
    #|    set onabort(value) { setOnAbortHandler(this, value); }
    #|    addEventListener(type, callback, options) { addEventListenerImpl(this, type, callback, options); }
    #|    removeEventListener(type, callback, options) { removeEventListenerImpl(this, type, callback, options); }
    #|    dispatchEvent(event) { return dispatchEventImpl(this, event); }
    #|    throwIfAborted() { if (this.aborted) throw this.reason; }
    #|    static abort(reason) {
    #|      const signal = new AbortSignal(abortSignalToken);
    #|      abortSignalWithReason(signal, reason, true);
    #|      return signal;
    #|    }
    #|    static timeout(milliseconds) {
    #|      if (arguments.length === 0) throw new TypeError('AbortSignal.timeout requires 1 argument');
    #|      const signal = new AbortSignal(abortSignalToken);
    #|      scheduleAbortTimeout(signal, timeoutMilliseconds(milliseconds));
    #|      return signal;
    #|    }
    #|    static any(signals) {
    #|      if (arguments.length === 0) throw new TypeError('AbortSignal.any requires 1 argument');
    #|      if (signals === null || signals === undefined || typeof signals[Symbol.iterator] !== 'function') {
    #|        throw new TypeError('AbortSignal.any requires an iterable of AbortSignal objects');
    #|      }
    #|      const sources = [];
    #|      for (const source of signals) {
    #|        if (!(source instanceof AbortSignal)) throw new TypeError('AbortSignal.any item is not an AbortSignal');
    #|        sources.push(source);
    #|      }
    #|      const dependent = new AbortSignal(abortSignalToken);
    #|      for (const source of sources) {
    #|        if (dependent._aborted) continue;
    #|        if (source.aborted) {
    #|          abortSignalWithReason(dependent, source.reason, false);
    #|          continue;
    #|        }
    #|        source.addEventListener('abort', () => {
    #|          abortSignalWithReason(dependent, source.reason, false);
    #|        }, { once: true });
    #|      }
    #|      return dependent;
    #|    }
    #|  }
    #|
    #|  class AbortController {
    #|    constructor() { this._signal = new AbortSignal(abortSignalToken); }
    #|    get signal() { return this._signal; }
    #|    abort(reason) { abortSignalWithReason(this._signal, reason, true); }
    #|  }
    #|
    #|  function toDOMString(value) {
    #|    if (typeof value === 'symbol') throw new TypeError('Cannot convert a Symbol value to a string');
    #|    return String(value);
    #|  }
    #|  function toUSVString(value) {
    #|    const input = toDOMString(value);
    #|    let firstLoneSurrogate = -1;
    #|    for (let i = 0; i < input.length; i++) {
    #|      const code = input.charCodeAt(i);
    #|      if (code >= 0xD800 && code <= 0xDBFF) {
    #|        if (i + 1 < input.length) {
    #|          const next = input.charCodeAt(i + 1);
    #|          if (next >= 0xDC00 && next <= 0xDFFF) {
    #|            i++;
    #|            continue;
    #|          }
    #|        }
    #|        firstLoneSurrogate = i;
    #|        break;
    #|      }
    #|      if (code >= 0xDC00 && code <= 0xDFFF) {
    #|        firstLoneSurrogate = i;
    #|        break;
    #|      }
    #|    }
    #|    if (firstLoneSurrogate < 0) return input;
    #|    const parts = [input.slice(0, firstLoneSurrogate)];
    #|    for (let i = firstLoneSurrogate; i < input.length; i++) {
    #|      const code = input.charCodeAt(i);
    #|      if (code >= 0xD800 && code <= 0xDBFF) {
    #|        if (i + 1 < input.length) {
    #|          const next = input.charCodeAt(i + 1);
    #|          if (next >= 0xDC00 && next <= 0xDFFF) {
    #|            parts.push(input[i], input[i + 1]);
    #|            i++;
    #|            continue;
    #|          }
    #|        }
    #|        parts.push('\uFFFD');
    #|      } else if (code >= 0xDC00 && code <= 0xDFFF) {
    #|        parts.push('\uFFFD');
    #|      } else {
    #|        parts.push(input[i]);
    #|      }
    #|    }
    #|    return parts.join('');
    #|  }
    #|  function readUnicodeScalar(input, index) {
    #|    const first = input.charCodeAt(index);
    #|    if (first >= 0xD800 && first <= 0xDBFF && index + 1 < input.length) {
    #|      const second = input.charCodeAt(index + 1);
    #|      if (second >= 0xDC00 && second <= 0xDFFF) {
    #|        return {
    #|          scalar: ((first - 0xD800) * 0x400) + (second - 0xDC00) + 0x10000,
    #|          units: 2,
    #|        };
    #|      }
    #|    }
    #|    return { scalar: first, units: 1 };
    #|  }
    #|  function utf8Length(scalar) {
    #|    if (scalar <= 0x7F) return 1;
    #|    if (scalar <= 0x7FF) return 2;
    #|    if (scalar <= 0xFFFF) return 3;
    #|    return 4;
    #|  }
    #|  function writeUtf8Bytes(write, scalar) {
    #|    if (scalar <= 0x7F) {
    #|      write(scalar);
    #|    } else if (scalar <= 0x7FF) {
    #|      write(0xC0 | (scalar >> 6));
    #|      write(0x80 | (scalar & 0x3F));
    #|    } else if (scalar <= 0xFFFF) {
    #|      write(0xE0 | (scalar >> 12));
    #|      write(0x80 | ((scalar >> 6) & 0x3F));
    #|      write(0x80 | (scalar & 0x3F));
    #|    } else {
    #|      write(0xF0 | (scalar >> 18));
    #|      write(0x80 | ((scalar >> 12) & 0x3F));
    #|      write(0x80 | ((scalar >> 6) & 0x3F));
    #|      write(0x80 | (scalar & 0x3F));
    #|    }
    #|  }
    #|  function isUint8Array(value) {
    #|    return ArrayBuffer.isView(value) && objectToString.call(value) === '[object Uint8Array]';
    #|  }
    #|
    #|  class TextEncoder {
    #|    get encoding() { return 'utf-8'; }
    #|    encode(input = '') {
    #|      const source = toUSVString(input);
    #|      let byteLength = 0;
    #|      for (let index = 0; index < source.length;) {
    #|        const item = readUnicodeScalar(source, index);
    #|        byteLength += utf8Length(item.scalar);
    #|        index += item.units;
    #|      }
    #|      const bytes = new Uint8Array(byteLength);
    #|      let offset = 0;
    #|      for (let index = 0; index < source.length;) {
    #|        const item = readUnicodeScalar(source, index);
    #|        writeUtf8Bytes((byte) => { bytes[offset++] = byte; }, item.scalar);
    #|        index += item.units;
    #|      }
    #|      return bytes;
    #|    }
    #|    encodeInto(source, destination) {
    #|      if (arguments.length < 2) throw new TypeError('TextEncoder.encodeInto requires 2 arguments');
    #|      const input = toUSVString(source);
    #|      if (!isUint8Array(destination)) throw new TypeError('destination must be a Uint8Array');
    #|      let read = 0;
    #|      let written = 0;
    #|      for (let index = 0; index < input.length;) {
    #|        const item = readUnicodeScalar(input, index);
    #|        const length = utf8Length(item.scalar);
    #|        if (written + length > destination.length) break;
    #|        let offset = written;
    #|        writeUtf8Bytes((byte) => { destination[offset++] = byte; }, item.scalar);
    #|        written = offset;
    #|        index += item.units;
    #|        read += item.units;
    #|      }
    #|      return { read, written };
    #|    }
    #|  }
    #|
    #|  const utf8Labels = new Set([
    #|    'unicode-1-1-utf-8',
    #|    'unicode11utf8',
    #|    'unicode20utf8',
    #|    'utf-8',
    #|    'utf8',
    #|    'x-unicode20utf8',
    #|  ]);
    #|  function normalizeEncodingLabel(label) {
    #|    return toDOMString(label).replace(/^[\t\n\f\r ]+|[\t\n\f\r ]+$/g, '').toLowerCase();
    #|  }
    #|  function resetDecoderSequence(decoder) {
    #|    decoder._codepoint = 0;
    #|    decoder._bytesNeeded = 0;
    #|    decoder._lowerBound = 0x80;
    #|    decoder._upperBound = 0xBF;
    #|  }
    #|  function resetDecoderState(decoder) {
    #|    resetDecoderSequence(decoder);
    #|    decoder._seenScalar = false;
    #|  }
    #|  function emitDecoderScalar(decoder, output, scalar) {
    #|    if (!decoder._seenScalar) {
    #|      decoder._seenScalar = true;
    #|      if (scalar === 0xFEFF && !decoder._ignoreBOM) return;
    #|    }
    #|    output.push(String.fromCodePoint(scalar));
    #|  }
    #|  function emitDecoderError(decoder, output) {
    #|    resetDecoderSequence(decoder);
    #|    decoder._seenScalar = true;
    #|    if (decoder._fatal) throw new TypeError('The encoded data was not valid');
    #|    output.push('\uFFFD');
    #|  }
    #|  function decodeUtf8Bytes(decoder, bytes, output) {
    #|    let index = 0;
    #|    while (index < bytes.length) {
    #|      const byte = bytes[index];
    #|      if (decoder._bytesNeeded === 0) {
    #|        if (byte <= 0x7F) {
    #|          emitDecoderScalar(decoder, output, byte);
    #|          index++;
    #|        } else if (byte >= 0xC2 && byte <= 0xDF) {
    #|          decoder._codepoint = byte & 0x1F;
    #|          decoder._bytesNeeded = 1;
    #|          decoder._lowerBound = 0x80;
    #|          decoder._upperBound = 0xBF;
    #|          index++;
    #|        } else if (byte >= 0xE0 && byte <= 0xEF) {
    #|          decoder._codepoint = byte & 0x0F;
    #|          decoder._bytesNeeded = 2;
    #|          decoder._lowerBound = byte === 0xE0 ? 0xA0 : 0x80;
    #|          decoder._upperBound = byte === 0xED ? 0x9F : 0xBF;
    #|          index++;
    #|        } else if (byte >= 0xF0 && byte <= 0xF4) {
    #|          decoder._codepoint = byte & 0x07;
    #|          decoder._bytesNeeded = 3;
    #|          decoder._lowerBound = byte === 0xF0 ? 0x90 : 0x80;
    #|          decoder._upperBound = byte === 0xF4 ? 0x8F : 0xBF;
    #|          index++;
    #|        } else {
    #|          emitDecoderError(decoder, output);
    #|          index++;
    #|        }
    #|      } else if (byte < decoder._lowerBound || byte > decoder._upperBound) {
    #|        emitDecoderError(decoder, output);
    #|      } else {
    #|        decoder._codepoint = (decoder._codepoint << 6) | (byte & 0x3F);
    #|        decoder._bytesNeeded--;
    #|        decoder._lowerBound = 0x80;
    #|        decoder._upperBound = 0xBF;
    #|        index++;
    #|        if (decoder._bytesNeeded === 0) {
    #|          emitDecoderScalar(decoder, output, decoder._codepoint);
    #|          decoder._codepoint = 0;
    #|        }
    #|      }
    #|    }
    #|  }
    #|  function isArrayBufferObject(value) {
    #|    if (!value || (typeof value !== 'object' && typeof value !== 'function')) return false;
    #|    if (typeof ArrayBuffer === 'function' && value instanceof ArrayBuffer) return true;
    #|    const tag = objectToString.call(value);
    #|    return tag === '[object ArrayBuffer]' || tag === '[object SharedArrayBuffer]';
    #|  }
    #|  function bufferSourceBytes(input) {
    #|    if (ArrayBuffer.isView(input)) return new Uint8Array(input.buffer, input.byteOffset, input.byteLength);
    #|    if (isArrayBufferObject(input)) return new Uint8Array(input);
    #|    throw new TypeError('The provided value is not a BufferSource');
    #|  }
    #|
    #|  class TextDecoder {
    #|    constructor(label = 'utf-8', options = {}) {
    #|      const normalized = normalizeEncodingLabel(label);
    #|      if (!utf8Labels.has(normalized)) {
    #|        throw new RangeError(`The encoding label provided ('${normalized}') is invalid`);
    #|      }
    #|      this._fatal = Boolean(options && options.fatal);
    #|      this._ignoreBOM = Boolean(options && options.ignoreBOM);
    #|      resetDecoderState(this);
    #|    }
    #|    get encoding() { return 'utf-8'; }
    #|    get fatal() { return this._fatal; }
    #|    get ignoreBOM() { return this._ignoreBOM; }
    #|    decode(input, options) {
    #|      const bytes = input === undefined ? new Uint8Array(0) : bufferSourceBytes(input);
    #|      const stream = Boolean(options && options.stream);
    #|      const output = [];
    #|      try {
    #|        decodeUtf8Bytes(this, bytes, output);
    #|        if (!stream) {
    #|          if (this._bytesNeeded > 0) emitDecoderError(this, output);
    #|          resetDecoderState(this);
    #|        }
    #|      } catch (err) {
    #|        resetDecoderState(this);
    #|        throw err;
    #|      }
    #|      return output.join('');
    #|    }
    #|  }
    #|
    #|  function defineToStringTag(constructor, name) {
    #|    Object.defineProperty(constructor.prototype, Symbol.toStringTag, {
    #|      value: name,
    #|      configurable: true,
    #|    });
    #|  }
    #|  defineToStringTag(AbortController, 'AbortController');
    #|  defineToStringTag(AbortSignal, 'AbortSignal');
    #|  defineToStringTag(TextEncoder, 'TextEncoder');
    #|  defineToStringTag(TextDecoder, 'TextDecoder');
    #|  defineToStringTag(SimpleEventTarget, 'EventTarget');
    #|  defineToStringTag(WebPrimitiveEvent, 'Event');
    #|  defineToStringTag(DOMExceptionPolyfill, 'DOMException');
    #|
    #|  g.AbortController = AbortController;
    #|  g.AbortSignal = AbortSignal;
    #|  g.TextEncoder = TextEncoder;
    #|  g.TextDecoder = TextDecoder;
    #|  if (typeof g.crypto?.__emoonDigest === 'function') {
    #|    const computeDigest = g.crypto.__emoonDigest;
    #|    delete g.crypto.__emoonDigest;
    #|    const subtle = {
    #|      async digest(algorithm, data) {
    #|        const raw = typeof algorithm === 'string' ? algorithm : algorithm?.name;
    #|        if (raw == null) throw new TypeError('Missing algorithm name');
    #|        const name = String(raw).toUpperCase();
    #|        if (!['SHA-1','SHA-256','SHA-384','SHA-512'].includes(name))
    #|          throw new DOMExceptionCtor('Unknown digest algorithm', 'NotSupportedError');
    #|        return computeDigest(name, data);
    #|      },
    #|    };
    #|    Object.defineProperty(g.crypto, 'subtle', {value: subtle, enumerable: true});
    #|  }
    #|})();
    #|
  s
}
