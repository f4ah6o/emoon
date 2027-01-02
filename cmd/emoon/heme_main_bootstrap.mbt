///|
/// Bootstrap assembly for the `f4ah6o/heme` Main & CLI JS runtime.
/// Concatenates prologue, Node built-ins, IPC bridge, ESM helpers,
/// `@heme_renderer.esm_transform_js()`, process object, module loader,
/// base built-ins table, and Main/CLI boot entrypoints in exact byte order.

///|
fn heme_main_bootstrap_prologue_js() -> String {
  #|(() => {
  #|  const rawWindowCall = globalThis.__emoonMainWindowCall;
  #|  const rawFsRead = globalThis.__emoonMainFsRead;
  #|  const rawFsExists = globalThis.__emoonMainFsExists;
  #|  const rawFsIsDir = globalThis.__emoonMainFsIsDir;
  #|  const rawFsStatKind = globalThis.__emoonMainFsStatKind;
  #|  const rawFsWrite = globalThis.__emoonMainFsWrite;
  #|  const rawFsReaddir = globalThis.__emoonMainFsReaddir;
  #|  const rawFsMkdir = globalThis.__emoonMainFsMkdir;
  #|  const rawFsChmod = globalThis.__emoonMainFsChmod;
  #|  const rawFsWriteMode = globalThis.__emoonMainFsWriteMode;
  #|  const rawFsMkdirMode = globalThis.__emoonMainFsMkdirMode;
  #|  const rawFsUnlink = globalThis.__emoonMainFsUnlink;
  #|  const rawFsRename = globalThis.__emoonMainFsRename;
  #|  const rawFsStat = globalThis.__emoonMainFsStat;
  #|  const rawFsRealpath = globalThis.__emoonMainFsRealpath;
  #|  const rawEnv = globalThis.__emoonMainEnv;
  #|  const rawEnvAll = globalThis.__emoonMainEnvAll;
  #|  const rawPlatform = globalThis.__emoonMainPlatform;
  #|  const rawArch = globalThis.__emoonMainArch;
  #|  const rawStdout = globalThis.__emoonMainStdout;
  #|  const rawStderr = globalThis.__emoonMainStderr;
  #|  const rawRandomHex = globalThis.__emoonMainRandomHex;
  #|  const rawSha256Hex = globalThis.__emoonMainSha256Hex;
  #|  const rawHashHex = globalThis.__emoonMainHashHex;
  #|  const rawHmacHex = globalThis.__emoonMainHmacHex;
  #|  const rawPbkdf2Hex = globalThis.__emoonMainPbkdf2Hex;
  #|  const rawAesGcm = globalThis.__emoonMainAesGcm;
  #|  const rawAesCbc = globalThis.__emoonMainAesCbc;
  #|  const rawSafeStorageStatus = globalThis.__emoonMainSafeStorageStatus;
  #|  const rawSafeStorageEncrypt = globalThis.__emoonMainSafeStorageEncrypt;
  #|  const rawSafeStorageDecrypt = globalThis.__emoonMainSafeStorageDecrypt;
  #|  const rawHttpStart = globalThis.__emoonMainHttpStart;
  #|  const rawHttpPoll = globalThis.__emoonMainHttpPoll;
  #|  const rawHttpAbort = globalThis.__emoonMainHttpAbort;
  #|  const rawSpawnSync = globalThis.__emoonMainSpawnSync;
  #|  const rawSpawnAsync = globalThis.__emoonMainSpawnAsync;
  #|  const rawWaitpid = globalThis.__emoonMainWaitpid;
  #|  const rawKill = globalThis.__emoonMainKill;
  #|  const rawNowMs = globalThis.__emoonMainNowMs;
  #|  const rawLog = globalThis.__emoonMainLog;
  #|  const rawExit = globalThis.__emoonMainExit;
  #|  const rawPushReply = globalThis.__emoonMainPushReply;
  #|  const rawPushNotify = globalThis.__emoonMainPushNotify;
  #|  const rawTimerWake = globalThis.__emoonMainTimerWake;
  #|  const rawFdRead = globalThis.__emoonMainFdRead;
  #|  const rawFdWrite = globalThis.__emoonMainFdWrite;
  #|  const rawFdClose = globalThis.__emoonMainFdClose;
  #|  const rawFsOpen = globalThis.__emoonMainFsOpen;
  #|  const rawFdSync = globalThis.__emoonMainFdSync;
  #|  const rawFsReadlink = globalThis.__emoonMainFsReadlink;
  #|  const rawFdStat = globalThis.__emoonMainFdStat;
  #|  const rawFdTruncate = globalThis.__emoonMainFdTruncate;
  #|  const rawFdPreadB64 = globalThis.__emoonMainFdPreadB64;
  #|  const rawFdPwriteB64 = globalThis.__emoonMainFdPwriteB64;
  #|  const rawTcpListen = globalThis.__emoonMainTcpListen;
  #|  const rawTcpAccept = globalThis.__emoonMainTcpAccept;
  #|  const rawTcpListenerClose = globalThis.__emoonMainTcpListenerClose;
  #|  const rawFdReadB64 = globalThis.__emoonMainFdReadB64;
  #|  const rawFdWriteB64 = globalThis.__emoonMainFdWriteB64;
  #|  const rawFsReadB64 = globalThis.__emoonMainFsReadB64;
  #|  const rawTcpConnect = globalThis.__emoonMainTcpConnect;
  #|  const rawUtf8ByteLength = globalThis.__emoonMainUtf8ByteLength;
  #|  const rawGetEsmTransformJs = globalThis.__emoonGetEsmTransformJs;
  #|  const rawGetNodeExtraBuiltinsJs = globalThis.__emoonGetNodeExtraBuiltinsJs;
  #|  delete globalThis.__emoonMainWindowCall;
  #|  delete globalThis.__emoonMainFsRead;
  #|  delete globalThis.__emoonMainFsExists;
  #|  delete globalThis.__emoonMainFsIsDir;
  #|  delete globalThis.__emoonMainFsStatKind;
  #|  delete globalThis.__emoonMainFsWrite;
  #|  delete globalThis.__emoonMainFsReaddir;
  #|  delete globalThis.__emoonMainFsMkdir;
  #|  delete globalThis.__emoonMainFsChmod;
  #|  delete globalThis.__emoonMainFsWriteMode;
  #|  delete globalThis.__emoonMainFsMkdirMode;
  #|  delete globalThis.__emoonMainFsUnlink;
  #|  delete globalThis.__emoonMainFsRename;
  #|  delete globalThis.__emoonMainFsStat;
  #|  delete globalThis.__emoonMainFsRealpath;
  #|  delete globalThis.__emoonMainEnv;
  #|  delete globalThis.__emoonMainEnvAll;
  #|  delete globalThis.__emoonMainPlatform;
  #|  delete globalThis.__emoonMainArch;
  #|  delete globalThis.__emoonMainStdout;
  #|  delete globalThis.__emoonMainStderr;
  #|  delete globalThis.__emoonMainRandomHex;
  #|  delete globalThis.__emoonMainSha256Hex;
  #|  delete globalThis.__emoonMainHashHex;
  #|  delete globalThis.__emoonMainHmacHex;
  #|  delete globalThis.__emoonMainPbkdf2Hex;
  #|  delete globalThis.__emoonMainAesGcm;
  #|  delete globalThis.__emoonMainAesCbc;
  #|  delete globalThis.__emoonMainSafeStorageStatus;
  #|  delete globalThis.__emoonMainSafeStorageEncrypt;
  #|  delete globalThis.__emoonMainSafeStorageDecrypt;
  #|  delete globalThis.__emoonMainHttpStart;
  #|  delete globalThis.__emoonMainHttpPoll;
  #|  delete globalThis.__emoonMainHttpAbort;
  #|  delete globalThis.__emoonMainSpawnSync;
  #|  delete globalThis.__emoonMainSpawnAsync;
  #|  delete globalThis.__emoonMainWaitpid;
  #|  delete globalThis.__emoonMainKill;
  #|  delete globalThis.__emoonMainNowMs;
  #|  delete globalThis.__emoonMainLog;
  #|  delete globalThis.__emoonMainExit;
  #|  delete globalThis.__emoonMainPushReply;
  #|  delete globalThis.__emoonMainPushNotify;
  #|  delete globalThis.__emoonMainTimerWake;
  #|  delete globalThis.__emoonMainFdRead;
  #|  delete globalThis.__emoonMainFdWrite;
  #|  delete globalThis.__emoonMainFdClose;
  #|  delete globalThis.__emoonMainFsOpen;
  #|  delete globalThis.__emoonMainFdSync;
  #|  delete globalThis.__emoonMainFsReadlink;
  #|  delete globalThis.__emoonMainFdStat;
  #|  delete globalThis.__emoonMainFdTruncate;
  #|  delete globalThis.__emoonMainFdPreadB64;
  #|  delete globalThis.__emoonMainFdPwriteB64;
  #|  delete globalThis.__emoonMainTcpListen;
  #|  delete globalThis.__emoonMainTcpAccept;
  #|  delete globalThis.__emoonMainTcpListenerClose;
  #|  delete globalThis.__emoonMainFdReadB64;
  #|  delete globalThis.__emoonMainFdWriteB64;
  #|  delete globalThis.__emoonMainFsReadB64;
  #|  delete globalThis.__emoonMainTcpConnect;
  #|  delete globalThis.__emoonMainUtf8ByteLength;
  #|  delete globalThis.__emoonGetEsmTransformJs;
  #|  delete globalThis.__emoonGetNodeExtraBuiltinsJs;
  #|  let _lazyTransformEsm = null;
  #|  function transformEsm(source, modUrl, isEntry) {
  #|    if (!_lazyTransformEsm) {
  #|      if (typeof rawGetEsmTransformJs !== 'function') throw Error('ESM transformer unavailable');
  #|      _lazyTransformEsm = new Function(rawGetEsmTransformJs('') + '\nreturn transformEsm;')();
  #|    }
    #|    return _lazyTransformEsm(source, modUrl, false, isEntry);
  #|  }
  #|
  #|  const hostPlatform = (typeof rawPlatform === 'function' && rawPlatform('')) || 'linux';
  #|  const hostArch = (typeof rawArch === 'function' && rawArch('')) || 'x64';
  #|
  #|  const nowMs = () => Number(rawNowMs(''));
  #|  const bootWallMs = Date.now() || 1700000000000;
  #|  const bootMonoMs = nowMs();
  #|  Date.now = () => bootWallMs + (nowMs() - bootMonoMs);
  #|  if (typeof globalThis.performance !== 'object' || globalThis.performance === null) {
  #|    globalThis.performance = {
  #|      timeOrigin: bootWallMs,
  #|      now: () => nowMs() - bootMonoMs,
  #|      mark: () => {},
  #|      measure: () => {},
  #|      clearMarks: () => {},
  #|      clearMeasures: () => {},
  #|      getEntries: () => [],
  #|      getEntriesByName: () => [],
  #|      getEntriesByType: () => [],
  #|    };
  #|  }
  #|
  #|  function formatArg(v) {
  #|    if (typeof v === 'string') return v;
  #|    if (v instanceof Error) return v.stack || `${v.name}: ${v.message}`;
  #|    try { return JSON.stringify(v); } catch { return String(v); }
  #|  }
  #|  globalThis.global = globalThis;
  #|  if (typeof globalThis.EventTarget !== 'function') {
  #|    class EmoonEvent {
  #|      constructor(type, init) {
  #|        this.type = String(type);
  #|        this.bubbles = Boolean(init && init.bubbles);
  #|        this.cancelable = Boolean(init && init.cancelable);
  #|        this.composed = Boolean(init && init.composed);
  #|        this.defaultPrevented = false;
  #|        this.target = null;
  #|        this.currentTarget = null;
  #|        this.timeStamp = Date.now();
  #|        this.isTrusted = false;
  #|      }
  #|      preventDefault() { if (this.cancelable) this.defaultPrevented = true; }
  #|      stopPropagation() {}
  #|      stopImmediatePropagation() {}
  #|      composedPath() { return this.target ? [this.target] : []; }
  #|    }
  #|    class EmoonCustomEvent extends EmoonEvent {
  #|      constructor(type, init) { super(type, init); this.detail = init && 'detail' in init ? init.detail : null; }
  #|    }
  #|    class EmoonMessageEvent extends EmoonEvent {
  #|      constructor(type, init) {
  #|        super(type, init);
  #|        this.data = init && 'data' in init ? init.data : null;
  #|        this.origin = (init && init.origin) || '';
  #|        this.lastEventId = (init && init.lastEventId) || '';
  #|        this.source = (init && init.source) || null;
  #|        this.ports = (init && init.ports) || [];
  #|      }
  #|    }
  #|    class EmoonCloseEvent extends EmoonEvent {
  #|      constructor(type, init) {
  #|        super(type, init);
  #|        this.wasClean = Boolean(init && init.wasClean);
  #|        this.code = (init && init.code) || 0;
  #|        this.reason = (init && init.reason) || '';
  #|      }
  #|    }
  #|    class EmoonErrorEvent extends EmoonEvent {
  #|      constructor(type, init) {
  #|        super(type, init);
  #|        this.message = (init && init.message) || '';
  #|        this.filename = (init && init.filename) || '';
  #|        this.lineno = (init && init.lineno) || 0;
  #|        this.colno = (init && init.colno) || 0;
  #|        this.error = init && init.error;
  #|      }
  #|    }
  #|    class EmoonEventTarget {
  #|      constructor() {
  #|        Object.defineProperty(this, '__emoonEvents', { value: Object.create(null), enumerable: false, configurable: true, writable: true });
  #|      }
  #|      addEventListener(type, listener, options) {
  #|        if (!listener) return;
  #|        const key = String(type);
  #|        const list = this.__emoonEvents[key] || (this.__emoonEvents[key] = []);
  #|        if (list.some((entry) => entry.listener === listener)) return;
  #|        list.push({ listener: listener, once: Boolean(options && typeof options === 'object' && options.once) });
  #|      }
  #|      removeEventListener(type, listener) {
  #|        const list = this.__emoonEvents[String(type)];
  #|        if (!list) return;
  #|        const index = list.findIndex((entry) => entry.listener === listener);
  #|        if (index >= 0) list.splice(index, 1);
  #|      }
  #|      dispatchEvent(event) {
  #|        if (!event || typeof event.type !== 'string') throw new TypeError('Event required');
  #|        event.target = event.target || this;
  #|        event.currentTarget = this;
  #|        const handler = this['on' + event.type];
  #|        if (typeof handler === 'function') handler.call(this, event);
  #|        const list = (this.__emoonEvents[event.type] || []).slice();
  #|        for (const entry of list) {
  #|          if (entry.once) this.removeEventListener(event.type, entry.listener);
  #|          if (typeof entry.listener === 'function') entry.listener.call(this, event);
  #|          else if (entry.listener && typeof entry.listener.handleEvent === 'function') entry.listener.handleEvent(event);
  #|        }
  #|        event.currentTarget = null;
  #|        return !event.defaultPrevented;
  #|      }
  #|    }
  #|    globalThis.Event = EmoonEvent;
  #|    globalThis.CustomEvent = EmoonCustomEvent;
  #|    globalThis.MessageEvent = EmoonMessageEvent;
  #|    globalThis.CloseEvent = EmoonCloseEvent;
  #|    globalThis.ErrorEvent = EmoonErrorEvent;
  #|    globalThis.EventTarget = EmoonEventTarget;
  #|  }
  #|  if (typeof globalThis.DOMException !== 'function') {
  #|    globalThis.DOMException = class DOMException extends Error {
  #|      constructor(message, name) { super(message === undefined ? '' : String(message)); this.name = name ? String(name) : 'Error'; }
  #|    };
  #|  }
  #|  if (typeof globalThis.Blob !== 'function') {
  #|    globalThis.Blob = class Blob {
  #|      constructor(parts = [], options = {}) {
  #|        const chunks = [];
  #|        let size = 0;
  #|        for (const part of Array.from(parts || [])) {
  #|          let bytes;
  #|          if (part instanceof Uint8Array) bytes = part;
  #|          else if (part && part._bytes instanceof Uint8Array) bytes = part._bytes;
  #|          else if (part instanceof ArrayBuffer) bytes = new Uint8Array(part);
  #|          else bytes = new TextEncoder().encode(String(part));
  #|          chunks.push(bytes); size += bytes.length;
  #|        }
  #|        const merged = new Uint8Array(size);
  #|        let off = 0;
  #|        for (const c of chunks) { merged.set(c, off); off += c.length; }
  #|        Object.defineProperty(this, '_bytes', { value: merged, enumerable: false });
  #|        this.type = String((options && options.type) || '').toLowerCase();
  #|      }
  #|      get size() { return this._bytes.length; }
  #|      async text() { return new TextDecoder().decode(this._bytes); }
  #|      async arrayBuffer() { return this._bytes.buffer.slice(this._bytes.byteOffset, this._bytes.byteOffset + this._bytes.byteLength); }
  #|      async bytes() { return this._bytes.slice(); }
  #|      slice(start = 0, end = this._bytes.length, contentType = '') {
  #|        const s = start < 0 ? Math.max(this._bytes.length + start, 0) : Math.min(start, this._bytes.length);
  #|        const e = end < 0 ? Math.max(this._bytes.length + end, 0) : Math.min(end, this._bytes.length);
  #|        const b = new Blob([this._bytes.slice(s, Math.max(s, e))], { type: contentType });
  #|        return b;
  #|      }
  #|    };
  #|  }
  #|  if (typeof globalThis.FormData !== 'function') {
  #|    globalThis.FormData = class FormData {
  #|      constructor() { Object.defineProperty(this, '_entries', { value: [], enumerable: false, writable: true }); }
  #|      append(name, value) { this._entries.push([String(name), value]); }
  #|      set(name, value) { const key = String(name); const rest = this._entries.filter((e) => e[0] !== key); rest.push([key, value]); this._entries = rest; }
  #|      get(name) { const key = String(name); const found = this._entries.find((e) => e[0] === key); return found ? found[1] : null; }
  #|      getAll(name) { const key = String(name); return this._entries.filter((e) => e[0] === key).map((e) => e[1]); }
  #|      has(name) { const key = String(name); return this._entries.some((e) => e[0] === key); }
  #|      delete(name) { const key = String(name); this._entries = this._entries.filter((e) => e[0] !== key); }
  #|      forEach(cb, thisArg) { for (const [k, v] of this._entries) cb.call(thisArg, v, k, this); }
  #|      entries() { return this._entries[Symbol.iterator](); }
  #|      keys() { return this._entries.map((e) => e[0])[Symbol.iterator](); }
  #|      values() { return this._entries.map((e) => e[1])[Symbol.iterator](); }
  #|      [Symbol.iterator]() { return this.entries(); }
  #|    };
  #|  }
  #|  globalThis.console = {
  #|    log: (...a) => rawLog(JSON.stringify(['log', a.map(formatArg).join(' ')])),
  #|    info: (...a) => rawLog(JSON.stringify(['log', a.map(formatArg).join(' ')])),
  #|    warn: (...a) => rawLog(JSON.stringify(['err', a.map(formatArg).join(' ')])),
  #|    error: (...a) => rawLog(JSON.stringify(['err', a.map(formatArg).join(' ')])),
  #|    debug: (...a) => rawLog(JSON.stringify(['log', a.map(formatArg).join(' ')])),
  #|    dir: (v) => rawLog(JSON.stringify(['log', formatArg(v)])),
  #|    trace: (...a) => rawLog(JSON.stringify(['err', 'Trace: ' + a.map(formatArg).join(' ')])),
  #|    assert: (cond, ...a) => { if (!cond) rawLog(JSON.stringify(['err', 'Assertion failed: ' + a.map(formatArg).join(' ')])); },
  #|    time: () => {},
  #|    timeEnd: () => {},
  #|  };
  #|
  #|  // Timers backed by host monotonic clock.
  #|  let nextTimerId = 1;
  #|  const timers = new Map();
  #|  const immediates = [];
  #|  const cancelledImmediates = new Set();
  #|  let nextImmediateId = 1;
  #|  function syncTimerWake() {
  #|    if (typeof rawTimerWake !== 'function') return;
  #|    if (immediates.length > 0) {
  #|      rawTimerWake('0');
  #|      return;
  #|    }
  #|    let minDue = Infinity;
  #|    for (const entry of timers.values()) {
  #|      if (entry.due < minDue) minDue = entry.due;
  #|    }
  #|    rawTimerWake(minDue === Infinity ? '' : String(Math.floor(minDue)));
  #|  }
  #|  function makeTimerHandle(id, entry) {
  #|    return {
  #|      _id: id,
  #|      ref() { entry.keepAlive = true; return this; },
  #|      unref() { entry.keepAlive = false; return this; },
  #|      hasRef() { return Boolean(entry.keepAlive); },
  #|      refresh() { entry.due = nowMs() + entry.delay; syncTimerWake(); return this; },
  #|      [Symbol.toPrimitive]() { return id; },
  #|    };
  #|  }
  #|  function timerIdOf(id) {
  #|    return id && typeof id === 'object' && typeof id._id === 'number' ? id._id : Number(id);
  #|  }
  #|  globalThis.setTimeout = (fn, delay = 0, ...args) => {
  #|    const id = nextTimerId++;
  #|    const ms = Math.max(0, Number(delay) || 0);
  #|    const entry = { fn, args, delay: ms, due: nowMs() + ms, interval: 0, keepAlive: ms < 2147483000 };
  #|    timers.set(id, entry);
  #|    syncTimerWake();
  #|    return makeTimerHandle(id, entry);
  #|  };
  #|  globalThis.clearTimeout = (id) => { timers.delete(timerIdOf(id)); syncTimerWake(); };
  #|  globalThis.setInterval = (fn, delay = 0, ...args) => {
  #|    const id = nextTimerId++;
  #|    const ms = Math.max(1, Number(delay) || 1);
  #|    const entry = { fn, args, delay: ms, due: nowMs() + ms, interval: ms, keepAlive: ms < 2147483000 };
  #|    timers.set(id, entry);
  #|    syncTimerWake();
  #|    return makeTimerHandle(id, entry);
  #|  };
  #|  globalThis.clearInterval = (id) => { timers.delete(timerIdOf(id)); syncTimerWake(); };
  #|  globalThis.setImmediate = (fn, ...args) => {
  #|    const id = nextImmediateId++;
  #|    immediates.push({ id, fn, args });
  #|    syncTimerWake();
  #|    return { _id: id, ref() { return this; }, unref() { return this; }, hasRef() { return true; }, [Symbol.toPrimitive]() { return id; } };
  #|  };
  #|  globalThis.clearImmediate = (id) => { cancelledImmediates.add(timerIdOf(id)); syncTimerWake(); };
  #|  if (typeof globalThis.queueMicrotask !== 'function') {
  #|    globalThis.queueMicrotask = (fn) => { Promise.resolve().then(fn); };
  #|  }
  #|
  #|  globalThis.__emoonMainRunTimers = () => {
  #|    let ran = false;
  #|    if (immediates.length > 0) {
  #|      const batch = immediates.splice(0, immediates.length);
  #|      for (const item of batch) {
  #|        if (cancelledImmediates.delete(item.id)) continue;
  #|        ran = true;
  #|        try { item.fn(...item.args); } catch (e) { console.error(e); }
  #|      }
  #|    }
  #|    const t = nowMs();
  #|    const due = [];
  #|    for (const [id, entry] of timers.entries()) {
  #|      if (entry.due <= t) due.push([id, entry]);
  #|    }
  #|    for (const [id, entry] of due) {
  #|      if (!timers.has(id)) continue;
  #|      if (entry.interval > 0) {
  #|        entry.due = t + entry.interval;
  #|      } else {
  #|        timers.delete(id);
  #|      }
  #|      ran = true;
  #|      try { entry.fn(...entry.args); } catch (e) { console.error(e); }
  #|    }
  #|    syncTimerWake();
  #|    return ran;
  #|  };
  #|
}

///|
fn heme_main_ipc_bridge_js() -> String {
  #|  const activeDocs = new Map();
  #|  const latestDocByWindow = new Map();
  #|  const replyOutbox = [];
  #|  const notifyOutbox = [];
  #|
  #|  function pushReply(entry) {
  #|    if (typeof rawPushReply === 'function') rawPushReply(JSON.stringify(entry));
  #|    else replyOutbox.push(entry);
  #|  }
  #|  globalThis.__emoonMainDeliverInvoke = (winId, docStr, reqIdStr, channel, argsJson) => {
  #|    const numWinId = Number(winId);
  #|    const key = `${numWinId}:${docStr}`;
  #|    const enqueue = activeDocs.get(key);
  #|    if (typeof enqueue !== 'function') {
  #|      pushReply([numWinId, docStr, reqIdStr, false, '']);
  #|      return false;
  #|    }
  #|    let p;
  #|    try {
  #|      p = enqueue(channel, argsJson, BigInt(docStr), BigInt(reqIdStr));
  #|    } catch {
  #|      pushReply([numWinId, docStr, reqIdStr, false, '']);
  #|      return false;
  #|    }
  #|    Promise.resolve(p).then(
  #|      (replyJson) => {
  #|        pushReply([numWinId, docStr, reqIdStr, true, String(replyJson)]);
  #|      },
  #|      () => {
  #|        pushReply([numWinId, docStr, reqIdStr, false, '']);
  #|      },
  #|    );
  #|    return true;
  #|  };
  #|  globalThis.__emoonMainTakeReplies = () => {
  #|    if (replyOutbox.length === 0) return [];
  #|    return replyOutbox.splice(0, replyOutbox.length);
  #|  };
  #|  globalThis.__emoonMainTakeNotifications = () => {
  #|    if (notifyOutbox.length === 0) return [];
  #|    return notifyOutbox.splice(0, notifyOutbox.length);
  #|  };
  #|  globalThis.__emoonMainHasWork = () => {
  #|    try {
  #|    if (envObj.EMOON_IPC_DIAGNOSTICS === '1') {
  #|      const __now = nowMs();
  #|      if (!globalThis.__emoonHasWorkDiagAt || __now - globalThis.__emoonHasWorkDiagAt > 8000) {
  #|        globalThis.__emoonHasWorkDiagAt = __now;
  #|        const __t = [];
  #|        for (const [__id, __e] of timers) __t.push(String(__id) + ':' + String(Math.round(__e.due - __now)) + (__e.keepAlive ? 'k' : 'u'));
  #|        rawStdout('emoon-haswork-state timers=[' + __t.join(',') + '] connected=' + String(globalThis.process && globalThis.process.connected) + ' async=' + (typeof globalThis.__emoonDiagAsync === 'function' ? globalThis.__emoonDiagAsync() : 'na') + '\n');
  #|      }
  #|    }
  #|    if (globalThis.process && globalThis.process.connected) return true;
  #|    if (immediates.length > 0 || replyOutbox.length > 0 || notifyOutbox.length > 0) return true;
  #|    if (typeof globalThis.__emoonMainHasActiveFds === 'function' && globalThis.__emoonMainHasActiveFds()) return true;
  #|    if (typeof globalThis.__emoonMainHasAsyncWork === 'function' && globalThis.__emoonMainHasAsyncWork()) return true;
  #|    if (typeof globalThis.__emoonMainHasPendingEsm === 'function' && globalThis.__emoonMainHasPendingEsm()) return true;
  #|    for (const entry of timers.values()) {
  #|      if (entry.keepAlive) return true;
  #|    }
  #|    if (envObj.EMOON_IPC_DIAGNOSTICS === '1') rawStdout('emoon-haswork-false connected=' + String(globalThis.process && globalThis.process.connected) + ' imm=' + immediates.length + ' timers=' + timers.size + ' async=' + (typeof globalThis.__emoonMainHasAsyncWork === 'function' ? String(globalThis.__emoonMainHasAsyncWork()) : 'na') + ' fds=' + (typeof globalThis.__emoonMainHasActiveFds === 'function' ? String(globalThis.__emoonMainHasActiveFds()) : 'na') + ' esm=' + (typeof globalThis.__emoonMainHasPendingEsm === 'function' ? String(globalThis.__emoonMainHasPendingEsm()) : 'na') + '\n');
  #|    return false;
  #|    } catch (e) {
  #|      if (envObj.EMOON_IPC_DIAGNOSTICS === '1') rawStdout('emoon-haswork-threw ' + (e && e.stack ? String(e.stack) : String(e)) + '\n');
  #|      throw e;
  #|    }
  #|  };
  #|  globalThis.__emoonMainResourceCounts = () => ({
  #|    activeDocs: activeDocs.size,
  #|    latestDocByWindow: latestDocByWindow.size,
  #|    timers: timers.size,
  #|    immediates: immediates.length,
  #|    replyOutbox: replyOutbox.length,
  #|    notifyOutbox: notifyOutbox.length,
  #|  });
  #|  // Unified event-loop step: performs all ready JS-side polling, runs due
  #|  // timers, and returns a compact snapshot
  #|  // "ran|work|childAlive|fd1,fd2,..." so the host performs exactly one JS
  #|  // call per loop iteration and can then block in poll() on the active FDs.
  #|  globalThis.__emoonMainStep = (forceTimers) => {
  #|    let ran = false;
  #|    try {
  #|      if (typeof globalThis.__emoonMainPollIpc === 'function' && globalThis.__emoonMainPollIpc()) ran = true;
  #|      if (typeof globalThis.__emoonMainPollFds === 'function' && globalThis.__emoonMainPollFds()) ran = true;
  #|      if (typeof globalThis.__emoonMainPollAsync === 'function' && globalThis.__emoonMainPollAsync()) ran = true;
  #|      let timerDue = forceTimers === '1' || immediates.length > 0;
  #|      if (!timerDue) {
  #|        const t = nowMs();
  #|        for (const entry of timers.values()) {
  #|          if (entry.due <= t) { timerDue = true; break; }
  #|        }
  #|      }
  #|      if (timerDue && typeof globalThis.__emoonMainRunTimers === 'function' && globalThis.__emoonMainRunTimers()) ran = true;
  #|      const work = typeof globalThis.__emoonMainHasWork === 'function' ? globalThis.__emoonMainHasWork() === true : false;
  #|      const childAlive = typeof globalThis.__emoonMainHasActiveChildren === 'function' && globalThis.__emoonMainHasActiveChildren() === true;
  #|      let fds = [];
  #|      if (typeof globalThis.__emoonMainActiveFds === 'function') {
  #|        try { fds = globalThis.__emoonMainActiveFds() || []; } catch (_e) { fds = []; }
  #|      }
  #|      return (ran ? '1' : '0') + '|' + (work ? '1' : '0') + '|' + (childAlive ? '1' : '0') + '|' + fds.join(',');
  #|    } catch (e) {
  #|      if (envObj.EMOON_IPC_DIAGNOSTICS === '1') rawStdout('emoon-main-step-threw ' + (e && e.stack ? String(e.stack) : String(e)) + '\n');
  #|      return '0|1|0|';
  #|    }
  #|  };
  #|
}

///|
fn heme_main_process_object_js() -> String {
  #|  function createProcessObject(opts) {
  #|    const proc = new EventEmitter();
  #|    let currentCwd = opts.cwd;
  #|    const bootMs = nowMs();
  #|    const hrtime = (prev) => {
  #|      const elapsedMs = nowMs() - bootMs;
  #|      let sec = Math.floor(elapsedMs / 1000);
  #|      let ns = Math.floor((elapsedMs - sec * 1000) * 1e6);
  #|      if (Array.isArray(prev) && prev.length >= 2) {
  #|        sec -= prev[0];
  #|        ns -= prev[1];
  #|        if (ns < 0) { sec -= 1; ns += 1e9; }
  #|      }
  #|      return [sec, ns];
  #|    };
  #|    hrtime.bigint = () => BigInt(Math.floor(nowMs() - bootMs)) * 1000000n;
  #|    const stdout = new EventEmitter();
  #|    stdout.write = (s) => { rawStdout(String(s)); return true; };
  #|    stdout.isTTY = false;
  #|    stdout.columns = 80;
  #|    stdout.rows = 24;
  #|    const stderr = new EventEmitter();
  #|    stderr.write = (s) => { rawStderr(String(s)); return true; };
  #|    stderr.isTTY = false;
  #|    stderr.columns = 80;
  #|    stderr.rows = 24;
  #|    const stdin = new EventEmitter();
  #|    stdin.isTTY = false;
  #|    stdin.resume = () => stdin;
  #|    stdin.pause = () => stdin;
  #|    stdin.setEncoding = () => stdin;
  #|    Object.assign(proc, {
  #|      platform: hostPlatform,
  #|      arch: hostArch,
  #|      pid: 1000,
  #|      ppid: 1,
  #|      title: 'emoon',
  #|      argv0: opts.execPath,
  #|      execPath: opts.execPath,
  #|      execArgv: [],
  #|      argv: opts.argv,
  #|      env: envObj,
  #|      exitCode: 0,
  #|      version: 'v26.15.0',
  #|      versions: Object.freeze(opts.versions),
  #|      stdout,
  #|      stderr,
  #|      stdin,
  #|      cwd: () => currentCwd,
  #|      chdir: (dir) => {
  #|        const next = pathMod.resolve(currentCwd, String(dir));
  #|        if (rawFsIsDir(next) !== 'true') {
  #|          const e = new Error(`ENOENT: no such file or directory, chdir '${dir}'`);
  #|          e.code = 'ENOENT';
  #|          throw e;
  #|        }
  #|        currentCwd = next;
  #|      },
  #|      hrtime,
  #|      uptime: () => (nowMs() - bootMs) / 1000,
  #|      memoryUsage: () => ({ rss: 0, heapTotal: 0, heapUsed: 0, external: 0, arrayBuffers: 0 }),
  #|      cpuUsage: () => ({ user: 0, system: 0 }),
  #|      umask: () => 18,
  #|      emitWarning: (w) => console.warn(String(w)),
  #|      nextTick: (fn, ...a) => Promise.resolve().then(() => fn(...a)),
  #|      exit: (code) => {
  #|        const c = code === undefined ? (Number(proc.exitCode) || 0) : (Number(code) || 0);
  #|        if (envObj.EMOON_IPC_DIAGNOSTICS === '1') rawStdout('emoon-child-process-exit code=' + c + ' stack=' + String(new Error().stack || '').split('\n').slice(1, 6).join(' | ') + '\n');
  #|        rawExit(String(c));
  #|      },
  #|    });
  #|    const channelFd = Number(envObj.NODE_CHANNEL_FD || 0);
  #|    if (channelFd >= 3) {
  #|      let ipcConnected = true;
  #|      let ipcBuf = '';
  #|      proc.connected = true;
  #|      proc.send = (message, sendHandle, options, callback) => {
  #|        const done = typeof sendHandle === 'function' ? sendHandle : (typeof options === 'function' ? options : callback);
  #|        if (!ipcConnected) {
  #|          const err = new Error('Channel closed');
  #|          err.code = 'ERR_IPC_CHANNEL_CLOSED';
  #|          if (typeof done === 'function') done(err);
  #|          return false;
  #|        }
  #|        if (envObj.EMOON_IPC_DIAGNOSTICS === '1') rawStdout('emoon-child-ipc: send ' + (message && typeof message === 'object' ? String(message.type || message.channel || 'message') : typeof message) + '\n');
  #|        const ok = rawFdWrite(JSON.stringify([channelFd, JSON.stringify(message) + '\n'])) === 'true';
  #|        if (typeof done === 'function') done(ok ? null : new Error('EPIPE: ipc write failed'));
  #|        return ok;
  #|      };
  #|      proc.disconnect = () => {
  #|        if (!ipcConnected) return;
  #|        if (envObj.EMOON_IPC_DIAGNOSTICS === '1') rawStdout('emoon-child-ipc: disconnect\n');
  #|        ipcConnected = false;
  #|        proc.connected = false;
  #|        globalThis.__emoonMainPollIpc = null;
  #|        globalThis.__emoonMainChannelFd = 0;
  #|        rawFdClose(String(channelFd));
  #|        proc.emit('disconnect');
  #|      };
  #|      const pollIpc = () => {
  #|        if (!ipcConnected) return false;
  #|        let did = false;
  #|        for (let round = 0; round < 16; round++) {
  #|          const res = rawFdRead(String(channelFd));
  #|          if (!res || res[0] === 'A') break;
  #|          if (res[0] === 'D') {
  #|            did = true;
  #|            ipcBuf += res.slice(1);
  #|            let nl = ipcBuf.indexOf('\n');
  #|            while (nl >= 0) {
  #|              const line = ipcBuf.slice(0, nl).trim();
  #|              ipcBuf = ipcBuf.slice(nl + 1);
  #|              if (line) { try { const parsed = JSON.parse(line); if (envObj.EMOON_IPC_DIAGNOSTICS === '1') rawStdout('emoon-child-ipc: recv ' + (parsed && typeof parsed === 'object' ? String(parsed.type || parsed.channel || 'message') : typeof parsed) + '\n'); proc.emit('message', parsed); } catch {} }
  #|              nl = ipcBuf.indexOf('\n');
  #|            }
  #|          } else if (res[0] === 'E') {
  #|            if (envObj.EMOON_IPC_DIAGNOSTICS === '1') rawStdout('emoon-child-ipc: EOF on channel fd=' + String(channelFd) + '\n');
  #|            did = true;
  #|            proc.disconnect();
  #|            break;
  #|          } else {
  #|            break;
  #|          }
  #|        }
  #|        return did;
  #|      };
  #|      globalThis.__emoonMainPollIpc = pollIpc;
  #|      globalThis.__emoonMainChannelFd = channelFd;
  #|      pollIpc();
  #|    }
  #|    if (opts.extra) Object.assign(proc, opts.extra);
  #|    return proc;
  #|  }
  #|
}

///|
fn heme_main_boot_entry_js() -> String {
  #|  globalThis.__emoonMainBoot = (cfgJson) => {
  #|    const cfg = JSON.parse(String(cfgJson));
  #|    const appRoot = pathMod.resolve(cfg.appDir);
  #|    globalThis.process = createProcessObject({
  #|      cwd: appRoot,
  #|      execPath: cfg.execPath,
  #|      argv: [cfg.execPath, ...(cfg.isPackaged ? [] : [appRoot]), ...(cfg.appArgs || [])],
  #|      versions: {
  #|        electron: '40.0.0',
  #|        chrome: '134.0.0.0',
  #|        node: '26.15.0',
  #|        heme: '0.1.0',
  #|      },
  #|      extra: {
  #|        type: 'browser',
  #|        defaultApp: !cfg.isPackaged,
  #|        mas: false,
  #|        windowsStore: false,
  #|        noAsar: false,
  #|        resourcesPath: cfg.resourcesPath,
  #|      },
  #|    });
  #|
  #|    const factoryFn = globalThis.__emoonCreateElectronModule;
  #|    delete globalThis.__emoonCreateElectronModule;
  #|    const createElectronModule = factoryFn(
  #|      lazyHttpMod,
  #|      cryptoMod,
  #|      (...a) => loadExtraBuiltins().child_process.execFile(...a),
  #|      EventEmitter,
  #|      Readable,
  #|      osMod.homedir,
  #|      osMod.tmpdir,
  #|      pathMod.dirname,
  #|      pathMod.isAbsolute,
  #|      pathMod.join,
  #|      pathMod.resolve,
  #|      fileURLToPath,
  #|      pathToFileURL,
  #|    );
  #|
  #|    function appRelative(value) {
  #|      let rel = String(value);
  #|      if (rel === appRoot) rel = '';
  #|      else if (rel.startsWith(appRoot + '/')) rel = rel.slice(appRoot.length + 1);
  #|      else if (rel.startsWith('file://')) rel = pathMod.relative(appRoot, fileURLToPath(rel));
  #|      rel = rel.split('\\').join('/');
  #|      if (rel.split('/').some(part => !part || part === '.' || part === '..')) {
  #|        throw Error('Invalid application path');
  #|      }
  #|      return rel;
  #|    }
  #|    function preloadInput(preload, frames) {
  #|      const script = preload === undefined ? null : appRelative(preload);
  #|      if (!frames || !frames.length) return script;
  #|      const sources = frames.map(file => fsMod.readFileSync(file, 'utf8'));
  #|      return [script, sources];
  #|    }
  #|    function recordActiveDoc(id, doc, enqueue) {
  #|      const nextDoc = String(doc);
  #|      const prevDoc = latestDocByWindow.get(id);
  #|      if (prevDoc !== undefined && prevDoc !== nextDoc) {
  #|        activeDocs.delete(`${id}:${prevDoc}`);
  #|      }
  #|      activeDocs.set(`${id}:${nextDoc}`, enqueue);
  #|      latestDocByWindow.set(id, nextDoc);
  #|    }
  #|    const electronApi = createElectronModule({
  #|      appName: cfg.appName,
  #|      appVersion: cfg.appVersion,
  #|      userDataDir: cfg.userDataDir,
  #|      resourcesPath: cfg.resourcesPath,
  #|      allowRegisteredHandlers: true,
  #|      isPackaged: cfg.isPackaged,
  #|      appPath: appRoot,
  #|      safeStorageStatus: () => (typeof rawSafeStorageStatus === 'function'
  #|        ? JSON.parse(rawSafeStorageStatus(String(cfg.appName || 'emoon')))
  #|        : { available: false, backend: 'unknown' }),
  #|      safeStorageEncrypt: (plainBuf) => (typeof rawSafeStorageEncrypt === 'function'
  #|        ? JSON.parse(rawSafeStorageEncrypt(JSON.stringify([String(cfg.appName || 'emoon'), BufferImpl.from(plainBuf).toString('base64')])))
  #|        : { ok: false, error: 'OS keyring unavailable' }),
  #|      safeStorageDecrypt: (cipherBuf) => (typeof rawSafeStorageDecrypt === 'function'
  #|        ? JSON.parse(rawSafeStorageDecrypt(JSON.stringify([String(cfg.appName || 'emoon'), BufferImpl.from(cipherBuf).toString('base64')])))
  #|        : { ok: false, error: 'OS keyring unavailable' }),
  #|      onHandle() { console.error('emoon: ipcMain.handle registered'); },
  #|      onExit(code) { process.exit(code); },
  #|      onCreateWindow({ title, width, height, show }) {
  #|        const resp = JSON.parse(rawWindowCall(JSON.stringify(['create', title, width, height, show !== false])));
  #|        if (resp.rc > 0) return resp.rc;
  #|        throw Error('BrowserWindow creation failed');
  #|      },
  #|      onWindowRaise(id) {
  #|        const resp = JSON.parse(rawWindowCall(JSON.stringify(['raise', id])));
  #|        if (resp.rc !== 0) throw Error('Cannot raise native window');
  #|      },
  #|      onWindowVisible(id, visible) {
  #|        rawWindowCall(JSON.stringify(['setVisible', id, visible === true]));
  #|      },
  #|      onWindowDestroyed(id) {
  #|        latestDocByWindow.delete(id);
  #|        const prefix = `${id}:`;
  #|        for (const k of [...activeDocs.keys()]) {
  #|          if (k.startsWith(prefix)) activeDocs.delete(k);
  #|        }
  #|        rawWindowCall(JSON.stringify(['destroy', id]));
  #|      },
  #|      onIpcSend(windowId, channel, argsJson, sendId) {
  #|        const docStr = latestDocByWindow.get(windowId);
  #|        if (!docStr) return false;
  #|        const entry = [windowId, docStr, sendId, channel, argsJson];
  #|        if (typeof rawPushNotify === 'function') rawPushNotify(JSON.stringify(entry));
  #|        else notifyOutbox.push(entry);
  #|        return true;
  #|      },
  #|      onFileRevoked(id, enqueue) {
  #|        const latestKey = latestDocByWindow.has(id) ? `${id}:${latestDocByWindow.get(id)}` : null;
  #|        for (const [k, fn] of [...activeDocs.entries()]) {
  #|          if (fn === enqueue) {
  #|            activeDocs.delete(k);
  #|            if (k === latestKey) latestDocByWindow.delete(id);
  #|          }
  #|        }
  #|      },
  #|      onLoadFile(id, file, preload, enqueue, current, extraArguments, location, frames) {
  #|        const page = appRelative(file);
  #|        if (preload !== undefined) {
  #|          if (typeof preload !== 'string') throw Error('Invalid preload path');
  #|          appRelative(preload);
  #|        }
  #|        const script = preloadInput(preload, frames);
  #|        const args = Array.isArray(extraArguments)
  #|          ? extraArguments.filter(v => typeof v === 'string') : [];
  #|        const request = JSON.stringify(['loadFile', id, page, script, args, process.platform, location]);
  #|        if (!current()) throw Error('Document revoked');
  #|        const resp = JSON.parse(rawWindowCall(request));
  #|        if (resp.rc === id && id > 0) {
  #|          recordActiveDoc(id, resp.doc, enqueue);
  #|          return;
  #|        }
  #|        throw Error(`loadFile failed (${resp.rc})`);
  #|      },
  #|      onLoadURL(id, generation, bundle, preload, enqueue, current, extraArguments, frames) {
  #|        if (!bundle || typeof bundle !== 'object') throw Error('Invalid navigation bundle');
  #|        if (preload !== undefined) appRelative(preload);
  #|        const script = preloadInput(preload, frames);
  #|        const args = Array.isArray(extraArguments)
  #|          ? extraArguments.filter(v => typeof v === 'string') : [];
  #|        const request = JSON.stringify(['loadURL', id, generation, bundle, script, args, process.platform]);
  #|        if (!current()) throw Error('Document revoked');
  #|        const resp = JSON.parse(rawWindowCall(request));
  #|        if (resp.rc === id && id > 0) {
  #|          recordActiveDoc(id, resp.doc, enqueue);
  #|          return;
  #|        }
  #|        throw Error(`loadURL failed (${resp.rc})`);
  #|      },
  #|    });
  #|
  #|    globalThis.__emoonMainDeliverSendSync = (winId, channel, argsJson) => {
  #|      if (!electronApi || !electronApi.ipcMain || typeof electronApi.ipcMain._sendSync !== 'function') {
  #|        return 'undefined';
  #|      }
  #|      return electronApi.ipcMain._sendSync(Number(winId), channel, argsJson);
  #|    };
  #|    globalThis.__emoonCloseWindow = (id) => {
  #|      const numId = Number(id);
  #|      const win = electronApi.BrowserWindow.getAllWindows().find(w => w.id === numId);
  #|      if (win && !win.isDestroyed()) win.close();
  #|    };
  #|    globalThis.__emoonMenuQuit = (id) => {
  #|      const numId = Number(id);
  #|      if (!electronApi.BrowserWindow.getAllWindows().some(w => w.id === numId && !w.isDestroyed())) return;
  #|      electronApi.app.quit();
  #|    };
  #|
  #|    const builtins = createBaseBuiltins(globalThis.process);
  #|    builtins.electron = electronApi;
  #|    builtins['electron/main'] = electronApi;
  #|    builtins['electron/common'] = electronApi;
  #|    const { loadModule } = createModuleLoader(builtins, appRoot);
  #|
  #|    if (cfg.testDriver) {
  #|      const evalJson = (windowId, source) => {
  #|        const resp = JSON.parse(rawWindowCall(JSON.stringify(['test-eval', windowId, String(source)])));
  #|        if (resp.rc !== 0) throw Error(`test-eval failed (${resp.rc})`);
  #|        return JSON.parse(resp.reply);
  #|      };
  #|      const hitTest = (windowId, x, y) => {
  #|        const resp = JSON.parse(rawWindowCall(JSON.stringify(['test-hit', windowId, x, y])));
  #|        if (resp.rc !== 0) throw Error(`test-hit failed (${resp.rc})`);
  #|        return JSON.parse(resp.reply);
  #|      };
  #|      const initDriver = loadModule(cfg.testDriver);
  #|      if (typeof initDriver !== 'function') throw Error('Invalid test driver export');
  #|      initDriver(electronApi, evalJson, hitTest);
  #|    }
  #|
  #|    const entryPath = pathMod.resolve(appRoot, cfg.entry);
  #|    loadModule(entryPath);
  #|    return true;
  #|  };
  #|
  #|  globalThis.__emoonNodeCliRun = (cfgJson) => {
  #|    const cfg = JSON.parse(String(cfgJson));
  #|    const cwdPath = cfg.cwd || '/';
  #|    const rawArgs = Array.isArray(cfg.args) ? cfg.args : [];
  #|    globalThis.process = createProcessObject({
  #|      cwd: cwdPath,
  #|      execPath: cfg.execPath,
  #|      argv: [cfg.execPath, ...rawArgs],
  #|      versions: {
  #|        node: '26.15.0',
  #|        heme: '0.1.0',
  #|      },
  #|    });
  #|
  #|    const builtins = createBaseBuiltins(globalThis.process);
  #|    const { loadModule, makeRequire } = createModuleLoader(builtins, cwdPath);
  #|    const rootReq = makeRequire(cwdPath);
  #|
  #|    let evalCode = null;
  #|    let printResult = false;
  #|    let scriptFile = null;
  #|    const scriptArgs = [];
  #|    for (let i = 0; i < rawArgs.length; i++) {
  #|      const a = rawArgs[i];
  #|      if (a === '-v' || a === '--version') {
  #|        rawStdout(globalThis.process.version + '\n');
  #|        return 0;
  #|      } else if (a === '-e' || a === '--eval') {
  #|        if (i + 1 >= rawArgs.length) throw new Error('emoon: -e requires an argument');
  #|        evalCode = rawArgs[++i];
  #|      } else if (a === '-p' || a === '--print') {
  #|        if (i + 1 >= rawArgs.length) throw new Error('emoon: -p requires an argument');
  #|        evalCode = rawArgs[++i];
  #|        printResult = true;
  #|      } else if (a === '--') {
  #|        if (i + 1 < rawArgs.length) {
  #|          scriptFile = rawArgs[++i];
  #|          for (let j = i + 1; j < rawArgs.length; j++) scriptArgs.push(rawArgs[j]);
  #|        }
  #|        break;
  #|      } else if (!a.startsWith('-')) {
  #|        scriptFile = a;
  #|        for (let j = i + 1; j < rawArgs.length; j++) scriptArgs.push(rawArgs[j]);
  #|        break;
  #|      }
  #|    }
  #|
  #|    if (evalCode !== null) {
  #|      globalThis.require = rootReq;
  #|      const evalUrl = pathToFileURL(pathMod.join(cwdPath, '[eval]')).href;
  #|      const importSync = (_parentUrl, spec) => wrapEsmNamespace(rootReq(spec));
  #|      const importAsync = (_parentUrl, spec) => Promise.resolve().then(() => importSync(_parentUrl, spec));
  #|      const evalExports = Object.create(null);
  #|      const code = transformEsm(evalCode, evalUrl);
  #|      if (printResult) {
  #|        const strictPrefix = "'use strict';";
  #|        const exprCode = code.startsWith(strictPrefix) ? code.slice(strictPrefix.length) : code;
  #|        const fn = new Function('__exports', '__emoonImport', '__emoonDynImport', 'require', 'process', 'console', 'Buffer', '__dirname', '__filename', `'use strict';\nreturn (\n${exprCode}\n);`);
  #|        const val = fn(evalExports, importSync, importAsync, rootReq, globalThis.process, globalThis.console, BufferImpl, cwdPath, '[eval]');
  #|        rawStdout((typeof val === 'string' ? val : formatArg(val)) + '\n');
  #|      } else {
  #|        const fn = new Function('__exports', '__emoonImport', '__emoonDynImport', 'require', 'process', 'console', 'Buffer', '__dirname', '__filename', code);
  #|        fn(evalExports, importSync, importAsync, rootReq, globalThis.process, globalThis.console, BufferImpl, cwdPath, '[eval]');
  #|      }
  #|      return Number(globalThis.process.exitCode) || 0;
  #|    }
  #|
  #|    if (scriptFile !== null) {
  #|      const abs = pathMod.resolve(cwdPath, scriptFile);
  #|      globalThis.process.argv = [cfg.execPath, abs, ...scriptArgs];
  #|      loadModule(abs);
  #|      return Number(globalThis.process.exitCode) || 0;
  #|    }
  #|    return 0;
  #|  };
  #|  return true;
  #|})()
}

///|
let heme_main_bootstrap_cache : Ref[String?] = { val: None }

///|
fn heme_main_bootstrap_js() -> String {
  match heme_main_bootstrap_cache.val {
    Some(cached) => cached
    None => {
      let head = heme_main_bootstrap_prologue_js() +
        "\n" +
        heme_main_node_builtins_js() +
        "\n" +
        heme_main_ipc_bridge_js() +
        "\n" +
        heme_main_esm_helpers_js()
      let tail = heme_main_process_object_js() +
        "\n" +
        heme_main_module_loader_js() +
        "\n" +
        heme_main_base_builtins_js() +
        "\n" +
        heme_main_boot_entry_js()
      let compacted = @heme_renderer.compact_js_source(head + "\n" + tail)
      heme_main_bootstrap_cache.val = Some(compacted)
      compacted
    }
  }
}
