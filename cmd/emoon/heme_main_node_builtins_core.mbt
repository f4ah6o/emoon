///|
/// Core Node.js built-in modules for the `f4ah6o/heme` Main & CLI runtime
/// (path, URL/URLSearchParams, TextEncoder/TextDecoder, AbortController,
/// querystring, EventEmitter, Buffer, os, fs/fs.promises, crypto,
/// child_process, assert, util, timers, string_decoder).

///|
fn heme_main_node_builtins_core_js() -> String {
  #|  // Minimal POSIX path module.
  #|  function normalizePath(p) {
  #|    const s = String(p || '');
  #|    const isAbs = s.startsWith('/');
  #|    const parts = s.split('/');
  #|    const out = [];
  #|    for (const part of parts) {
  #|      if (!part || part === '.') continue;
  #|      if (part === '..') {
  #|        if (out.length > 0 && out[out.length - 1] !== '..') out.pop();
  #|        else if (!isAbs) out.push('..');
  #|      } else {
  #|        out.push(part);
  #|      }
  #|    }
  #|    const joined = (isAbs ? '/' : '') + out.join('/');
  #|    return joined || (isAbs ? '/' : '.');
  #|  }
  #|  const pathMod = {
  #|    sep: '/',
  #|    delimiter: ':',
  #|    isAbsolute: (p) => String(p || '').startsWith('/'),
  #|    normalize: normalizePath,
  #|    join: (...segs) => normalizePath(segs.filter(x => x !== undefined && x !== null && String(x) !== '').join('/')),
  #|    resolve: (...segs) => {
  #|      let cur = '';
  #|      for (let i = segs.length - 1; i >= 0; i--) {
  #|        const s = String(segs[i] || '');
  #|        if (!s) continue;
  #|        cur = cur ? `${s}/${cur}` : s;
  #|        if (cur.startsWith('/')) break;
  #|      }
  #|      if (!cur.startsWith('/')) cur = `${globalThis.process ? globalThis.process.cwd() : '/'}/${cur}`;
  #|      return normalizePath(cur);
  #|    },
  #|    dirname: (p) => {
  #|      const n = normalizePath(p);
  #|      if (n === '/') return '/';
  #|      const i = n.lastIndexOf('/');
  #|      if (i < 0) return '.';
  #|      return i === 0 ? '/' : n.slice(0, i);
  #|    },
  #|    basename: (p, ext) => {
  #|      const n = normalizePath(p);
  #|      const i = n.lastIndexOf('/');
  #|      let b = i >= 0 ? n.slice(i + 1) : n;
  #|      if (ext && b.endsWith(ext)) b = b.slice(0, b.length - ext.length);
  #|      return b;
  #|    },
  #|    extname: (p) => {
  #|      const b = pathMod.basename(p);
  #|      const i = b.lastIndexOf('.');
  #|      return i > 0 ? b.slice(i) : '';
  #|    },
  #|    relative: (from, to) => {
  #|      const f = pathMod.resolve(from).split('/').filter(Boolean);
  #|      const t = pathMod.resolve(to).split('/').filter(Boolean);
  #|      let k = 0;
  #|      while (k < f.length && k < t.length && f[k] === t[k]) k++;
  #|      const up = [];
  #|      for (let i = k; i < f.length; i++) up.push('..');
  #|      return [...up, ...t.slice(k)].join('/');
  #|    },
  #|    parse: (p) => {
  #|      const s = String(p || '');
  #|      const root = s.startsWith('/') ? '/' : '';
  #|      const trimmed = s.length > 1 && s.endsWith('/') ? s.replace(/\/+$/, '') : s;
  #|      const i = trimmed.lastIndexOf('/');
  #|      const dir = i < 0 ? '' : (i === 0 ? '/' : trimmed.slice(0, i));
  #|      const base = i < 0 ? trimmed : trimmed.slice(i + 1);
  #|      const dot = base.lastIndexOf('.');
  #|      const ext = dot > 0 ? base.slice(dot) : '';
  #|      const name = dot > 0 ? base.slice(0, dot) : base;
  #|      return { root, dir, base, ext, name };
  #|    },
  #|    format: (obj) => {
  #|      if (!obj || typeof obj !== 'object') return '';
  #|      const dir = obj.dir || obj.root || '';
  #|      const base = obj.base || ((obj.name || '') + (obj.ext || ''));
  #|      if (!dir) return base;
  #|      return dir.endsWith('/') ? dir + base : dir + '/' + base;
  #|    },
  #|    toNamespacedPath: (p) => String(p || ''),
  #|  };
  #|  pathMod.posix = pathMod;
  #|  pathMod.win32 = pathMod;
  #|
  #|  // Minimal URL / URLSearchParams polyfill if absent.
  #|  if (typeof globalThis.URLSearchParams !== 'function') {
  #|    globalThis.URLSearchParams = class URLSearchParams {
  #|      constructor(init) {
  #|        this._entries = [];
  #|        if (typeof init === 'string') {
  #|          const s = init.startsWith('?') ? init.slice(1) : init;
  #|          for (const part of s.split('&')) {
  #|            if (!part) continue;
  #|            const eq = part.indexOf('=');
  #|            const k = eq >= 0 ? part.slice(0, eq) : part;
  #|            const v = eq >= 0 ? part.slice(eq + 1) : '';
  #|            this._entries.push([decodeURIComponent(k), decodeURIComponent(v)]);
  #|          }
  #|        } else if (init && typeof init === 'object') {
  #|          for (const [k, v] of Object.entries(init)) this._entries.push([String(k), String(v)]);
  #|        }
  #|      }
  #|      toString() {
  #|        const enc = (s) => encodeURIComponent(s).replace(/%20/g, '+');
  #|        return this._entries.map(([k, v]) => `${enc(k)}=${enc(v)}`).join('&');
  #|      }
  #|    };
  #|  }
  #|  if (typeof globalThis.URL !== 'function') {
  #|    globalThis.URL = class URL {
  #|      constructor(input, base) {
  #|        let raw = String(input);
  #|        const m = /^([a-zA-Z][a-zA-Z0-9+.-]*):(\/\/)?([^/?#]*)([^?#]*)(\?[^#]*)?(#.*)?$/.exec(raw);
  #|        if (!m && base !== undefined) {
  #|          const b = base instanceof URL ? base : new URL(String(base));
  #|          const resolved = raw.startsWith('/') ? raw : pathMod.normalize(pathMod.dirname(b.pathname) + '/' + raw);
  #|          raw = `${b.protocol}//${b.host}${resolved}`;
  #|        }
  #|        const m2 = /^([a-zA-Z][a-zA-Z0-9+.-]*):(\/\/)?([^/?#]*)([^?#]*)(\?[^#]*)?(#.*)?$/.exec(raw);
  #|        if (!m2) throw new TypeError(`Invalid URL: ${input}`);
  #|        this.protocol = m2[1].toLowerCase() + ':';
  #|        this.host = m2[3] || '';
  #|        this.username = '';
  #|        this.password = '';
  #|        const colon = this.host.lastIndexOf(':');
  #|        this.hostname = colon >= 0 ? this.host.slice(0, colon) : this.host;
  #|        this.port = colon >= 0 ? this.host.slice(colon + 1) : '';
  #|        this.pathname = m2[4] || '/';
  #|        this._search = m2[5] || '';
  #|        this._hash = m2[6] || '';
  #|      }
  #|      get search() { return this._search; }
  #|      set search(v) {
  #|        const s = String(v || '');
  #|        this._search = s ? (s.startsWith('?') ? s : '?' + s) : '';
  #|      }
  #|      get hash() { return this._hash; }
  #|      set hash(v) {
  #|        const s = String(v || '');
  #|        this._hash = s ? (s.startsWith('#') ? s : '#' + s) : '';
  #|      }
  #|      get origin() { return this.host ? `${this.protocol}//${this.host}` : 'null'; }
  #|      get href() { return `${this.protocol}//${this.host}${this.pathname}${this._search}${this._hash}`; }
  #|      toString() { return this.href; }
  #|    };
  #|  }
  #|  if (typeof globalThis.TextEncoder !== 'function') {
  #|    globalThis.TextEncoder = class TextEncoder {
  #|      encode(str) {
  #|        const s = String(str || '');
  #|        const out = [];
  #|        for (let i = 0; i < s.length; i++) {
  #|          let cp = s.charCodeAt(i);
  #|          if (cp < 0x80) out.push(cp);
  #|          else if (cp < 0x800) { out.push(0xc0 | (cp >> 6), 0x80 | (cp & 0x3f)); }
  #|          else { out.push(0xe0 | (cp >> 12), 0x80 | ((cp >> 6) & 0x3f), 0x80 | (cp & 0x3f)); }
  #|        }
  #|        return new Uint8Array(out);
  #|      }
  #|    };
  #|  }
  #|  if (typeof globalThis.TextDecoder !== 'function') {
  #|    globalThis.TextDecoder = class TextDecoder {
  #|      decode(bytes) {
  #|        const arr = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes || 0);
  #|        const parts = [];
  #|        let chunk = '';
  #|        for (let i = 0; i < arr.length; ) {
  #|          const b0 = arr[i++];
  #|          if (b0 < 0x80) {
  #|            chunk += String.fromCharCode(b0);
  #|          } else if (b0 >= 0xc2 && b0 <= 0xdf && i < arr.length && (arr[i] & 0xc0) === 0x80) {
  #|            const b1 = arr[i++];
  #|            chunk += String.fromCharCode(((b0 & 0x1f) << 6) | (b1 & 0x3f));
  #|          } else if (b0 >= 0xe0 && b0 <= 0xef && i + 1 < arr.length && (arr[i] & 0xc0) === 0x80 && (arr[i + 1] & 0xc0) === 0x80) {
  #|            const b1 = arr[i];
  #|            const b2 = arr[i + 1];
  #|            const cp = ((b0 & 0x0f) << 12) | ((b1 & 0x3f) << 6) | (b2 & 0x3f);
  #|            if (cp >= 0x800 && (cp < 0xd800 || cp > 0xdfff)) {
  #|              i += 2;
  #|              chunk += String.fromCharCode(cp);
  #|            } else {
  #|              chunk += '\ufffd';
  #|            }
  #|          } else if (b0 >= 0xf0 && b0 <= 0xf4 && i + 2 < arr.length && (arr[i] & 0xc0) === 0x80 && (arr[i + 1] & 0xc0) === 0x80 && (arr[i + 2] & 0xc0) === 0x80) {
  #|            const b1 = arr[i];
  #|            const b2 = arr[i + 1];
  #|            const b3 = arr[i + 2];
  #|            const cp = ((b0 & 0x07) << 18) | ((b1 & 0x3f) << 12) | ((b2 & 0x3f) << 6) | (b3 & 0x3f);
  #|            if (cp >= 0x10000 && cp <= 0x10ffff) {
  #|              i += 3;
  #|              const u = cp - 0x10000;
  #|              chunk += String.fromCharCode(0xd800 + (u >> 10), 0xdc00 + (u & 0x3ff));
  #|            } else {
  #|              chunk += '\ufffd';
  #|            }
  #|          } else {
  #|            chunk += '\ufffd';
  #|          }
  #|          if (chunk.length >= 4096) { parts.push(chunk); chunk = ''; }
  #|        }
  #|        if (chunk.length > 0) parts.push(chunk);
  #|        return parts.join('');
  #|      }
  #|    };
  #|  }
  #|  function emoonBytesOfChunk(chunk) {
  #|    if (chunk instanceof Uint8Array) return chunk;
  #|    if (chunk instanceof ArrayBuffer) return new Uint8Array(chunk);
  #|    if (ArrayBuffer.isView(chunk)) return new Uint8Array(chunk.buffer, chunk.byteOffset, chunk.byteLength);
  #|    if (typeof chunk === 'string') return new globalThis.TextEncoder().encode(chunk);
  #|    return new Uint8Array(chunk || 0);
  #|  }
  #|  class EmoonReadableStream {
  #|    constructor(source) {
  #|      this._queue = [];
  #|      this._waiters = [];
  #|      this._closed = false;
  #|      this._errored = null;
  #|      this._locked = false;
  #|      this._source = source || null;
  #|      if (source && typeof source.start === 'function') {
  #|        const controller = { enqueue: (chunk) => this._enqueue(chunk), close: () => this._close(), error: (e) => this._error(e), get desiredSize() { return 1; } };
  #|        try { const p = source.start(controller); if (p && typeof p.then === 'function') p.catch((e) => this._error(e)); } catch (e) { this._error(e); }
  #|      }
  #|    }
  #|    _enqueue(chunk) { if (this._closed || this._errored) return; this._queue.push(chunk); this._wake(); }
  #|    _close() { if (this._closed || this._errored) return; this._closed = true; this._wake(); }
  #|    _error(e) { if (this._errored) return; this._errored = e || new Error('ReadableStream error'); this._wake(); }
  #|    _wake() { const list = this._waiters.splice(0); for (const w of list) w(); }
  #|    get locked() { return this._locked; }
  #|    getReader() {
  #|      if (this._locked) throw new TypeError('ReadableStream is locked');
  #|      this._locked = true;
  #|      const self = this;
  #|      let released = false;
  #|      return {
  #|        async read() {
  #|          if (released) throw new TypeError('Reader has been released');
  #|          while (true) {
  #|            if (self._errored) throw self._errored;
  #|            if (self._queue.length > 0) return { done: false, value: self._queue.shift() };
  #|            if (self._closed) return { done: true, value: undefined };
  #|            await new Promise((resolve) => self._waiters.push(resolve));
  #|          }
  #|        },
  #|        releaseLock() { if (self._locked) self._locked = false; released = true; },
  #|        async cancel(reason) { self._closed = true; self._queue = []; self._wake(); if (self._source && typeof self._source.cancel === 'function') await self._source.cancel(reason); },
  #|      };
  #|    }
  #|    pipeThrough(transform) {
  #|      const reader = this.getReader();
  #|      const writer = transform.writable.getWriter();
  #|      (async () => {
  #|        try {
  #|          while (true) { const r = await reader.read(); if (r.done) break; await writer.write(r.value); }
  #|          await writer.close();
  #|        } catch (e) { try { await writer.abort(e); } catch (_e) {} }
  #|      })();
  #|      return transform.readable;
  #|    }
  #|    pipeTo(destination) {
  #|      const reader = this.getReader();
  #|      const writer = destination.getWriter();
  #|      return (async () => {
  #|        try {
  #|          while (true) { const r = await reader.read(); if (r.done) break; await writer.write(r.value); }
  #|          await writer.close();
  #|        } catch (e) { try { await writer.abort(e); } catch (_e) {} throw e; }
  #|      })();
  #|    }
  #|    async cancel(reason) { this._closed = true; this._queue = []; this._wake(); if (this._source && typeof this._source.cancel === 'function') await this._source.cancel(reason); }
  #|    [Symbol.asyncIterator]() {
  #|      const reader = this.getReader();
  #|      return { async next() { const r = await reader.read(); if (r.done) reader.releaseLock(); return r; }, async return() { reader.releaseLock(); return { done: true, value: undefined }; }, async throw(e) { reader.releaseLock(); throw e; } };
  #|    }
  #|  }
  #|  class EmoonWritableStream {
  #|    constructor(sink) {
  #|      this._sink = sink || {};
  #|      this._locked = false;
  #|      this._closed = false;
  #|      this._errored = null;
  #|      if (typeof this._sink.start === 'function') { try { const p = this._sink.start({}); if (p && typeof p.then === 'function') p.catch((e) => { this._errored = e; }); } catch (e) { this._errored = e; } }
  #|    }
  #|    get locked() { return this._locked; }
  #|    getWriter() {
  #|      if (this._locked) throw new TypeError('WritableStream is locked');
  #|      this._locked = true;
  #|      const self = this;
  #|      let released = false;
  #|      return {
  #|        async write(chunk) { if (released) throw new TypeError('Writer has been released'); if (self._errored) throw self._errored; if (self._closed) throw new TypeError('WritableStream is closed'); if (typeof self._sink.write === 'function') await self._sink.write(chunk, {}); },
  #|        async close() { if (released) throw new TypeError('Writer has been released'); if (self._closed) return; self._closed = true; if (typeof self._sink.close === 'function') await self._sink.close(); },
  #|        async abort(reason) { if (released) throw new TypeError('Writer has been released'); self._closed = true; if (typeof self._sink.abort === 'function') await self._sink.abort(reason); },
  #|        releaseLock() { if (self._locked) self._locked = false; released = true; },
  #|        get closed() { return Promise.resolve(); },
  #|        get ready() { return Promise.resolve(); },
  #|      };
  #|    }
  #|    async abort(reason) { const w = this.getWriter(); await w.abort(reason); w.releaseLock(); }
  #|    async close() { const w = this.getWriter(); await w.close(); w.releaseLock(); }
  #|  }
  #|  class EmoonTransformStream {
  #|    constructor(transformer) {
  #|      const t = transformer || {};
  #|      const readable = new EmoonReadableStream(null);
  #|      readable._closed = false;
  #|      const controller = {
  #|        enqueue: (chunk) => readable._enqueue(chunk),
  #|        close: () => readable._close(),
  #|        error: (e) => readable._error(e),
  #|        get desiredSize() { return 1; },
  #|      };
  #|      const sink = {
  #|        start: () => (typeof t.start === 'function' ? t.start(controller) : undefined),
  #|        write: async (chunk) => { if (typeof t.transform === 'function') await t.transform(chunk, controller); },
  #|        close: async () => { if (typeof t.flush === 'function') await t.flush(controller); readable._close(); },
  #|        abort: async (reason) => { readable._error(reason instanceof Error ? reason : new Error(String(reason))); if (typeof t.cancel === 'function') await t.cancel(reason); },
  #|      };
  #|      this.readable = readable;
  #|      this.writable = new EmoonWritableStream(sink);
  #|    }
  #|  }
  #|  class EmoonTextDecoderStream extends EmoonTransformStream {
  #|    constructor(label, options) {
  #|      const decoder = new globalThis.TextDecoder(label, options);
  #|      super({
  #|        transform(chunk, controller) {
  #|          const bytes = emoonBytesOfChunk(chunk);
  #|          if (bytes.length > 0) controller.enqueue(decoder.decode(bytes));
  #|        },
  #|        flush(controller) {
  #|          try { const rest = decoder.decode(); if (rest) controller.enqueue(rest); } catch (_e) {}
  #|        },
  #|      });
  #|      this.encoding = decoder.encoding || (label || 'utf-8');
  #|    }
  #|  }
  #|  class EmoonTextEncoderStream extends EmoonTransformStream {
  #|    constructor() {
  #|      const encoder = new globalThis.TextEncoder();
  #|      super({ transform(chunk, controller) { controller.enqueue(encoder.encode(String(chunk))); } });
  #|      this.encoding = 'utf-8';
  #|    }
  #|  }
  #|  if (typeof globalThis.ReadableStream !== 'function') globalThis.ReadableStream = EmoonReadableStream;
  #|  if (typeof globalThis.WritableStream !== 'function') globalThis.WritableStream = EmoonWritableStream;
  #|  if (typeof globalThis.TransformStream !== 'function') globalThis.TransformStream = EmoonTransformStream;
  #|  if (typeof globalThis.TextDecoderStream !== 'function') globalThis.TextDecoderStream = EmoonTextDecoderStream;
  #|  if (typeof globalThis.TextEncoderStream !== 'function') globalThis.TextEncoderStream = EmoonTextEncoderStream;
  #|  if (typeof globalThis.AbortSignal !== 'function') {
  #|    class AbortSignalImpl {
  #|      constructor() {
  #|        this.aborted = false;
  #|        this.reason = undefined;
  #|        this.onabort = null;
  #|        this._listeners = [];
  #|      }
  #|      addEventListener(type, fn, opts) {
  #|        if (type !== 'abort' || typeof fn !== 'function') return;
  #|        const once = Boolean(opts && typeof opts === 'object' && opts.once);
  #|        this._listeners.push({ fn, once });
  #|      }
  #|      removeEventListener(type, fn) {
  #|        if (type !== 'abort') return;
  #|        this._listeners = this._listeners.filter((l) => l.fn !== fn);
  #|      }
  #|      throwIfAborted() {
  #|        if (this.aborted) throw this.reason;
  #|      }
  #|      _abort(reason) {
  #|        if (this.aborted) return;
  #|        this.aborted = true;
  #|        const err = reason !== undefined ? reason : Object.assign(new Error('This operation was aborted'), { name: 'AbortError' });
  #|        this.reason = err;
  #|        const ev = { type: 'abort', target: this };
  #|        if (typeof this.onabort === 'function') this.onabort(ev);
  #|        const list = this._listeners.splice(0, this._listeners.length);
  #|        for (const item of list) {
  #|          if (!item.once) this._listeners.push(item);
  #|          item.fn(ev);
  #|        }
  #|      }
  #|      static abort(reason) {
  #|        const s = new AbortSignalImpl();
  #|        s._abort(reason);
  #|        return s;
  #|      }
  #|      static timeout(ms) {
  #|        const s = new AbortSignalImpl();
  #|        const t = setTimeout(() => s._abort(Object.assign(new Error('The operation timed out'), { name: 'TimeoutError' })), Math.max(0, Number(ms) || 0));
  #|        if (t && typeof t.unref === 'function') t.unref();
  #|        return s;
  #|      }
  #|      static any(signals) {
  #|        if (arguments.length === 0) throw new TypeError('AbortSignal.any requires 1 argument');
  #|        if (signals === null || signals === undefined || typeof signals[Symbol.iterator] !== 'function') throw new TypeError('AbortSignal.any requires an iterable of AbortSignal objects');
  #|        const out = new AbortSignalImpl();
  #|        for (const s of signals) {
  #|          if (!s || typeof s.aborted !== 'boolean' || typeof s.addEventListener !== 'function') throw new TypeError('AbortSignal.any item is not an AbortSignal');
  #|          if (out.aborted) continue;
  #|          if (s.aborted) { out._abort(s.reason); continue; }
  #|          s.addEventListener('abort', () => out._abort(s.reason), { once: true });
  #|        }
  #|        return out;
  #|      }
  #|    }
  #|    globalThis.AbortSignal = AbortSignalImpl;
  #|  }
  #|  if (typeof globalThis.AbortController !== 'function') {
  #|    globalThis.AbortController = class AbortController {
  #|      constructor() { this.signal = new globalThis.AbortSignal(); }
  #|      abort(reason) { this.signal._abort(reason); }
  #|    };
  #|  }
  #|  function parseLegacyUrl(input, parseQueryString = false) {
  #|    const raw = String(input || '');
  #|    const m = /^(?:([a-zA-Z][a-zA-Z0-9+.-]*):)?(\/\/([^/?#]*))?([^?#]*)(\?([^#]*))?(#.*)?$/.exec(raw);
  #|    const protocol = m && m[1] ? m[1].toLowerCase() + ':' : null;
  #|    const slashes = Boolean(m && m[2]);
  #|    let host = m && m[3] !== undefined ? m[3] : null;
  #|    let auth = null;
  #|    if (host && host.includes('@')) {
  #|      const at = host.lastIndexOf('@');
  #|      auth = host.slice(0, at);
  #|      host = host.slice(at + 1);
  #|    }
  #|    let hostname = host;
  #|    let port = null;
  #|    if (host) {
  #|      const colon = host.lastIndexOf(':');
  #|      if (colon >= 0 && !host.endsWith(']')) {
  #|        hostname = host.slice(0, colon);
  #|        port = host.slice(colon + 1) || null;
  #|      }
  #|    }
  #|    const pathname = m && m[4] ? m[4] : (slashes ? '/' : null);
  #|    const search = m && m[5] ? m[5] : null;
  #|    const rawQuery = m && m[6] !== undefined ? m[6] : null;
  #|    const query = parseQueryString ? loadExtraBuiltins().querystring.parse(rawQuery || '') : rawQuery;
  #|    const hash = m && m[7] ? m[7] : null;
  #|    const path = (pathname || '') + (search || '') || null;
  #|    return { protocol, slashes, auth, host, port, hostname, hash, search, query, pathname, path, href: raw };
  #|  }
  #|  function formatLegacyUrl(obj) {
  #|    if (typeof obj === 'string') return obj;
  #|    if (obj instanceof globalThis.URL) return obj.href;
  #|    if (!obj || typeof obj !== 'object') return '';
  #|    const proto = obj.protocol ? (obj.protocol.endsWith(':') ? obj.protocol : obj.protocol + ':') : '';
  #|    const slashes = obj.slashes || proto === 'http:' || proto === 'https:' || proto === 'file:' ? '//' : '';
  #|    const auth = obj.auth ? `${obj.auth}@` : '';
  #|    const host = obj.host || (obj.hostname ? (obj.port ? `${obj.hostname}:${obj.port}` : obj.hostname) : '');
  #|    const pathname = obj.pathname || '';
  #|    let search = obj.search || '';
  #|    if (!search && obj.query) {
  #|      search = typeof obj.query === 'string' ? (obj.query.startsWith('?') ? obj.query : '?' + obj.query) : ('?' + loadExtraBuiltins().querystring.stringify(obj.query));
  #|    }
  #|    const hash = obj.hash ? (obj.hash.startsWith('#') ? obj.hash : '#' + obj.hash) : '';
  #|    return `${proto}${slashes}${auth}${host}${pathname}${search}${hash}`;
  #|  }
  #|  function resolveLegacyUrl(from, to) {
  #|    try { return new globalThis.URL(String(to), String(from)).href; }
  #|    catch { return String(to); }
  #|  }
  #|  if (typeof globalThis.URL.canParse !== 'function') {
  #|    globalThis.URL.canParse = function (input, base) { try { new globalThis.URL(String(input), base); return true; } catch (_e) { return false; } };
  #|  }
  #|  if (typeof globalThis.URL.parse !== 'function') {
  #|    globalThis.URL.parse = function (input, base) { try { return new globalThis.URL(String(input), base); } catch (_e) { return null; } };
  #|  }
  #|  function pathToFileURL(p) {
  #|    const abs = pathMod.resolve(p);
  #|    return new URL('file://' + encodeURI(abs).replace(/#/g, '%23').replace(/\?/g, '%3F'));
  #|  }
  #|  function fileURLToPath(u) {
  #|    const url = u instanceof URL ? u : new URL(String(u));
  #|    if (url.protocol !== 'file:') throw new TypeError('The URL must be of scheme file');
  #|    return decodeURIComponent(url.pathname);
  #|  }
  #|  const urlMod = {
  #|    URL: globalThis.URL,
  #|    URLSearchParams: globalThis.URLSearchParams,
  #|    pathToFileURL,
  #|    fileURLToPath,
  #|    parse: parseLegacyUrl,
  #|    format: formatLegacyUrl,
  #|    resolve: resolveLegacyUrl,
  #|  };
  #|
  #|  class EventEmitter {
  #|    constructor() { this._events = new Map(); this._maxListeners = 10; }
  #|    setMaxListeners(n) { this._maxListeners = Number(n) || 0; return this; }
  #|    getMaxListeners() { return this._maxListeners; }
  #|    on(ev, fn) {
  #|      if (typeof fn !== 'function') return this;
  #|      let list = this._events.get(ev);
  #|      if (!list) { list = []; this._events.set(ev, list); }
  #|      list.push(fn);
  #|      return this;
  #|    }
  #|    addListener(ev, fn) { return this.on(ev, fn); }
  #|    prependListener(ev, fn) {
  #|      if (typeof fn !== 'function') return this;
  #|      let list = this._events.get(ev);
  #|      if (!list) { list = []; this._events.set(ev, list); }
  #|      list.unshift(fn);
  #|      return this;
  #|    }
  #|    once(ev, fn) {
  #|      if (typeof fn !== 'function') return this;
  #|      const wrapped = (...a) => { this.off(ev, wrapped); fn(...a); };
  #|      wrapped._orig = fn;
  #|      return this.on(ev, wrapped);
  #|    }
  #|    prependOnceListener(ev, fn) {
  #|      if (typeof fn !== 'function') return this;
  #|      const wrapped = (...a) => { this.off(ev, wrapped); fn(...a); };
  #|      wrapped._orig = fn;
  #|      return this.prependListener(ev, wrapped);
  #|    }
  #|    off(ev, fn) {
  #|      const list = this._events.get(ev);
  #|      if (!list) return this;
  #|      for (let i = list.length - 1; i >= 0; i--) {
  #|        if (list[i] === fn || list[i]._orig === fn) { list.splice(i, 1); break; }
  #|      }
  #|      if (list.length === 0) this._events.delete(ev);
  #|      return this;
  #|    }
  #|    removeListener(ev, fn) { return this.off(ev, fn); }
  #|    removeAllListeners(ev) {
  #|      if (ev === undefined) this._events.clear();
  #|      else this._events.delete(ev);
  #|      return this;
  #|    }
  #|    listeners(ev) {
  #|      const list = this._events.get(ev);
  #|      return list ? list.map(f => f._orig || f) : [];
  #|    }
  #|    rawListeners(ev) {
  #|      const list = this._events.get(ev);
  #|      return list ? [...list] : [];
  #|    }
  #|    eventNames() { return [...this._events.keys()]; }
  #|    listenerCount(ev) {
  #|      const list = this._events.get(ev);
  #|      return list ? list.length : 0;
  #|    }
  #|    emit(ev, ...args) {
  #|      const list = this._events.get(ev);
  #|      if (!list || list.length === 0) return false;
  #|      for (const fn of [...list]) fn.apply(this, args);
  #|      return true;
  #|    }
  #|  }
  #|  EventEmitter.defaultMaxListeners = 10;
  #|  EventEmitter.EventEmitter = EventEmitter;
  #|  EventEmitter.default = EventEmitter;
  #|  EventEmitter.once = (emitter, name) => new Promise((res, rej) => {
  #|    const onEv = (...args) => { emitter.off('error', onErr); res(args); };
  #|    const onErr = (err) => { emitter.off(name, onEv); rej(err); };
  #|    emitter.once(name, onEv);
  #|    if (name !== 'error') emitter.once('error', onErr);
  #|  });
  #|  EventEmitter.on = async function* (emitter, event) {
  #|    const queue = [];
  #|    let wake = null;
  #|    const listener = (...args) => { if (wake) { const w = wake; wake = null; w([args]); } else queue.push([args]); };
  #|    emitter.on(event, listener);
  #|    try {
  #|      while (true) {
  #|        if (queue.length > 0) { yield queue.shift(); continue; }
  #|        const next = await new Promise((resolve) => { wake = resolve; });
  #|        for (const item of next) yield item;
  #|      }
  #|    } finally {
  #|      if (typeof emitter.off === 'function') emitter.off(event, listener);
  #|      else if (typeof emitter.removeListener === 'function') emitter.removeListener(event, listener);
  #|    }
  #|  };
  #|  EventEmitter.setMaxListeners = (n, ...emitters) => { for (const e of emitters) { if (e && typeof e.setMaxListeners === 'function') e.setMaxListeners(n); } };
  #|  EventEmitter.addAbortListener = (signal, listener) => {
  #|    if (!signal || typeof signal.addEventListener !== 'function') return () => {};
  #|    const fn = () => listener();
  #|    signal.addEventListener('abort', fn, { once: true });
  #|    return () => { if (typeof signal.removeEventListener === 'function') signal.removeEventListener('abort', fn); };
  #|  };
  #|  const eventsMod = EventEmitter;
  #|
  #|  const B64_CHARS = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  #|  const B64_LUT = new Int16Array(128).fill(-1);
  #|  for (let i = 0; i < B64_CHARS.length; i++) B64_LUT[B64_CHARS.charCodeAt(i)] = i;
  #|  function decodeBase64Bytes(str) {
  #|    const s = String(str || '').replace(/[^A-Za-z0-9+/=]/g, '');
  #|    const out = new Uint8Array(Math.ceil((s.length * 3) / 4));
  #|    let off = 0;
  #|    for (let i = 0; i < s.length; i += 4) {
  #|      const v0 = B64_LUT[s.charCodeAt(i)];
  #|      const a = v0 >= 0 ? v0 : 0;
  #|      const v1 = i + 1 < s.length ? B64_LUT[s.charCodeAt(i + 1)] : -1;
  #|      const b = v1 >= 0 ? v1 : 0;
  #|      const cCh = s[i + 2];
  #|      const dCh = s[i + 3];
  #|      const vc = cCh && cCh !== '=' ? B64_LUT[s.charCodeAt(i + 2)] : -1;
  #|      const c = vc >= 0 ? vc : -1;
  #|      const vd = dCh && dCh !== '=' ? B64_LUT[s.charCodeAt(i + 3)] : -1;
  #|      const d = vd >= 0 ? vd : -1;
  #|      out[off++] = ((a << 2) | (b >> 4)) & 0xff;
  #|      if (c >= 0) out[off++] = (((b & 15) << 4) | (c >> 2)) & 0xff;
  #|      if (d >= 0) out[off++] = (((c & 3) << 6) | d) & 0xff;
  #|    }
  #|    return off === out.length ? out : out.subarray(0, off);
  #|  }
  #|  function encodeBase64Bytes(u8) {
  #|    const parts = [];
  #|    let chunk = '';
  #|    for (let i = 0; i < u8.length; i += 3) {
  #|      const a = u8[i];
  #|      const hasB = i + 1 < u8.length;
  #|      const b = hasB ? u8[i + 1] : 0;
  #|      const hasC = i + 2 < u8.length;
  #|      const c = hasC ? u8[i + 2] : 0;
  #|      const v = (a << 16) | (b << 8) | c;
  #|      chunk += B64_CHARS[(v >> 18) & 63] + B64_CHARS[(v >> 12) & 63]
  #|        + (hasB ? B64_CHARS[(v >> 6) & 63] : '=')
  #|        + (hasC ? B64_CHARS[v & 63] : '=');
  #|      if (chunk.length >= 4096) { parts.push(chunk); chunk = ''; }
  #|    }
  #|    if (chunk.length > 0) parts.push(chunk);
  #|    return parts.join('');
  #|  }
  #|  function decodeHexBytes(str) {
  #|    const s = String(str || '').trim();
  #|    const len = Math.floor(s.length / 2);
  #|    const out = new Uint8Array(len);
  #|    for (let i = 0; i < len; i++) {
  #|      out[i] = parseInt(s.slice(i * 2, i * 2 + 2), 16) & 0xff;
  #|    }
  #|    return out;
  #|  }
  #|  function encodeHexBytes(u8) {
  #|    const parts = [];
  #|    let chunk = '';
  #|    for (let i = 0; i < u8.length; i++) {
  #|      const h = u8[i].toString(16);
  #|      chunk += h.length === 1 ? '0' + h : h;
  #|      if (chunk.length >= 4096) { parts.push(chunk); chunk = ''; }
  #|    }
  #|    if (chunk.length > 0) parts.push(chunk);
  #|    return parts.join('');
  #|  }
  #|  const _te = new globalThis.TextEncoder();
  #|  const _td = new globalThis.TextDecoder();
  #|  class BufferImpl extends Uint8Array {
  #|    static isBuffer(v) { return v instanceof BufferImpl; }
  #|    static alloc(size, fill = 0) {
  #|      const b = new BufferImpl(Math.max(0, Number(size) || 0));
  #|      if (typeof fill === 'number' && fill !== 0) b.fill(fill & 0xff);
  #|      return b;
  #|    }
  #|    static allocUnsafe(size) { return new BufferImpl(Math.max(0, Number(size) || 0)); }
  #|    static from(input, enc = 'utf8') {
  #|      if (typeof input === 'string') {
  #|        const e = String(enc || 'utf8').toLowerCase();
  #|        if (e === 'hex') return new BufferImpl(decodeHexBytes(input));
  #|        if (e === 'base64' || e === 'base64url') {
  #|          const norm = e === 'base64url' ? input.replace(/-/g, '+').replace(/_/g, '/') : input;
  #|          return new BufferImpl(decodeBase64Bytes(norm));
  #|        }
  #|        if (e === 'latin1' || e === 'binary') {
  #|          const out = new BufferImpl(input.length);
  #|          for (let i = 0; i < input.length; i++) out[i] = input.charCodeAt(i) & 0xff;
  #|          return out;
  #|        }
  #|        return new BufferImpl(_te.encode(input));
  #|      }
  #|      if (input instanceof Uint8Array) return new BufferImpl(input);
  #|      if (Array.isArray(input)) return new BufferImpl(input);
  #|      if (input && typeof input === 'object' && input.buffer instanceof ArrayBuffer) {
  #|        return new BufferImpl(input.buffer, input.byteOffset || 0, input.byteLength || 0);
  #|      }
  #|      return new BufferImpl(0);
  #|    }
  #|    static concat(list, totalLength) {
  #|      const arr = Array.isArray(list) ? list : [];
  #|      let len = totalLength !== undefined ? Number(totalLength) : 0;
  #|      if (totalLength === undefined) {
  #|        for (const item of arr) len += item.length;
  #|      }
  #|      const out = new BufferImpl(len);
  #|      let off = 0;
  #|      for (const item of arr) {
  #|        const slice = item.length > len - off ? item.subarray(0, len - off) : item;
  #|        out.set(slice, off);
  #|        off += slice.length;
  #|        if (off >= len) break;
  #|      }
  #|      return out;
  #|    }
  #|    static byteLength(input, enc = 'utf8') {
  #|      if (typeof input === 'string') {
  #|        const e = String(enc || 'utf8').toLowerCase();
  #|        if ((e === 'utf8' || e === 'utf-8') && typeof rawUtf8ByteLength === 'function') {
  #|          return Number(rawUtf8ByteLength(input)) || 0;
  #|        }
  #|        return BufferImpl.from(input, enc).length;
  #|      }
  #|      return input ? (input.byteLength || input.length || 0) : 0;
  #|    }
  #|    toString(enc = 'utf8', start = 0, end = this.length) {
  #|      const sub = (start === 0 && end === this.length) ? this : this.subarray(start, end);
  #|      const e = String(enc || 'utf8').toLowerCase();
  #|      if (e === 'hex') return encodeHexBytes(sub);
  #|      if (e === 'base64') return encodeBase64Bytes(sub);
  #|      if (e === 'base64url') return encodeBase64Bytes(sub).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  #|      if (e === 'latin1' || e === 'binary') {
  #|        const parts = [];
  #|        let chunk = '';
  #|        for (let i = 0; i < sub.length; i++) {
  #|          chunk += String.fromCharCode(sub[i]);
  #|          if (chunk.length >= 4096) { parts.push(chunk); chunk = ''; }
  #|        }
  #|        if (chunk.length > 0) parts.push(chunk);
  #|        return parts.join('');
  #|      }
  #|      return _td.decode(sub);
  #|    }
  #|    equals(other) {
  #|      if (!(other instanceof Uint8Array) || other.length !== this.length) return false;
  #|      for (let i = 0; i < this.length; i++) {
  #|        if (this[i] !== other[i]) return false;
  #|      }
  #|      return true;
  #|    }
  #|    static isEncoding(enc) {
  #|      const e = String(enc || '').toLowerCase();
  #|      return e === 'utf8' || e === 'utf-8' || e === 'hex' || e === 'base64' || e === 'base64url' || e === 'latin1' || e === 'binary' || e === 'ascii';
  #|    }
  #|    write(str, offset = 0, length = this.length - offset, enc = 'utf8') {
  #|      if (typeof offset === 'string') { enc = offset; offset = 0; length = this.length; }
  #|      else if (typeof length === 'string') { enc = length; length = this.length - offset; }
  #|      const bytes = BufferImpl.from(String(str), enc);
  #|      const n = Math.min(bytes.length, Math.max(0, length), Math.max(0, this.length - offset));
  #|      this.set(bytes.subarray(0, n), offset);
  #|      return n;
  #|    }
  #|    copy(target, targetStart = 0, sourceStart = 0, sourceEnd = this.length) {
  #|      const slice = this.subarray(sourceStart, sourceEnd);
  #|      const n = Math.min(slice.length, Math.max(0, target.length - targetStart));
  #|      target.set(slice.subarray(0, n), targetStart);
  #|      return n;
  #|    }
  #|    readUInt8(off = 0) { return this[off] & 0xff; }
  #|    readUInt16BE(off = 0) { return ((this[off] << 8) | this[off + 1]) >>> 0; }
  #|    readUInt16LE(off = 0) { return (this[off] | (this[off + 1] << 8)) >>> 0; }
  #|    readUInt32BE(off = 0) { return (((this[off] << 24) >>> 0) + ((this[off + 1] << 16) | (this[off + 2] << 8) | this[off + 3])) >>> 0; }
  #|    readUInt32LE(off = 0) { return ((this[off] | (this[off + 1] << 8) | (this[off + 2] << 16)) + ((this[off + 3] << 24) >>> 0)) >>> 0; }
  #|    writeUInt8(v, off = 0) { this[off] = Number(v) & 0xff; return off + 1; }
  #|    writeUInt16LE(v, off = 0) { const n = Number(v) >>> 0; this[off] = n & 0xff; this[off + 1] = (n >>> 8) & 0xff; return off + 2; }
  #|    writeUInt16BE(v, off = 0) { const n = Number(v) >>> 0; this[off] = (n >>> 8) & 0xff; this[off + 1] = n & 0xff; return off + 2; }
  #|    writeUInt32LE(v, off = 0) { const n = Number(v) >>> 0; this[off] = n & 0xff; this[off + 1] = (n >>> 8) & 0xff; this[off + 2] = (n >>> 16) & 0xff; this[off + 3] = (n >>> 24) & 0xff; return off + 4; }
  #|    writeUInt32BE(v, off = 0) { const n = Number(v) >>> 0; this[off] = (n >>> 24) & 0xff; this[off + 1] = (n >>> 16) & 0xff; this[off + 2] = (n >>> 8) & 0xff; this[off + 3] = n & 0xff; return off + 4; }
  #|    writeInt8(v, off = 0) { this[off] = Number(v) & 0xff; return off + 1; }
  #|    writeInt16LE(v, off = 0) { return this.writeUInt16LE(Number(v) & 0xffff, off); }
  #|    writeInt16BE(v, off = 0) { return this.writeUInt16BE(Number(v) & 0xffff, off); }
  #|    writeInt32LE(v, off = 0) { return this.writeUInt32LE(Number(v) >>> 0, off); }
  #|    writeInt32BE(v, off = 0) { return this.writeUInt32BE(Number(v) >>> 0, off); }
  #|    readInt8(off = 0) { const v = this[off] & 0xff; return v >= 128 ? v - 256 : v; }
  #|    readUInt16LE(off = 0) { return (this[off] | (this[off + 1] << 8)) >>> 0; }
  #|    readUInt16BE(off = 0) { return ((this[off] << 8) | this[off + 1]) >>> 0; }
  #|    readInt16LE(off = 0) { const v = this[off] | (this[off + 1] << 8); return v >= 32768 ? v - 65536 : v; }
  #|    readInt16BE(off = 0) { const v = (this[off] << 8) | this[off + 1]; return v >= 32768 ? v - 65536 : v; }
  #|    readInt32LE(off = 0) { return this.readUInt32LE(off) | 0; }
  #|    readInt32BE(off = 0) { return this.readUInt32BE(off) | 0; }
  #|    toJSON() { return { type: 'Buffer', data: Array.from(this) }; }
  #|  }
  #|  globalThis.Buffer = BufferImpl;
  #|  const bufferConstants = {
  #|    MAX_LENGTH: 0x7fffffff,
  #|    MAX_STRING_LENGTH: 0x1fffffe8,
  #|  };
  #|  const bufferMod = {
  #|    Buffer: BufferImpl,
  #|    SlowBuffer: BufferImpl,
  #|    constants: bufferConstants,
  #|    INSPECT_MAX_BYTES: 50,
  #|    kMaxLength: bufferConstants.MAX_LENGTH,
  #|    kStringMaxLength: bufferConstants.MAX_STRING_LENGTH,
  #|  };
  #|
  #|  const envObj = (() => {
  #|    try {
  #|      const raw = typeof rawEnvAll === 'function' ? rawEnvAll('') : '{}';
  #|      const parsed = JSON.parse(raw || '{}');
  #|      return parsed && typeof parsed === 'object' ? parsed : {};
  #|    } catch {
  #|      return {};
  #|    }
  #|  })();
  #|  const osMod = {
  #|    homedir: () => envObj.HOME || '/tmp',
  #|    tmpdir: () => envObj.TMPDIR || '/tmp',
  #|    platform: () => hostPlatform,
  #|    arch: () => hostArch,
  #|    type: () => (hostPlatform === 'darwin' ? 'Darwin' : 'Linux'),
  #|    release: () => (hostPlatform === 'darwin' ? '24.0.0' : '6.8.0'),
  #|    hostname: () => envObj.HOSTNAME || 'localhost',
  #|    endianness: () => 'LE',
  #|    cpus: () => [{ model: 'heme-host', speed: 2400, times: { user: 0, nice: 0, sys: 0, idle: 0, irq: 0 } }],
  #|    totalmem: () => 8 * 1024 * 1024 * 1024,
  #|    freemem: () => 4 * 1024 * 1024 * 1024,
  #|    uptime: () => Math.floor(nowMs() / 1000),
  #|    userInfo: () => ({ username: envObj.USER || 'user', uid: 1000, gid: 1000, shell: envObj.SHELL || '/bin/sh', homedir: envObj.HOME || '/tmp' }),
  #|    networkInterfaces: () => ({}),
  #|    constants: { signals: { SIGINT: 2, SIGTERM: 15, SIGKILL: 9 }, errno: {} },
  #|    devNull: '/dev/null',
  #|    EOL: '\n',
  #|  };
  #|  function makeStatObj(raw) {
  #|    return {
  #|      size: Number(raw.size) || 0,
  #|      mtimeMs: Number(raw.mtimeMs) || 0,
  #|      mtime: new Date(Number(raw.mtimeMs) || 0),
  #|      mode: Number(raw.mode) || 0,
  #|      dev: Number(raw.dev) || 0,
  #|      ino: Number(raw.ino) || 0,
  #|      isFile: () => Boolean(raw.isFile),
  #|      isDirectory: () => Boolean(raw.isDirectory),
  #|      isSymbolicLink: () => Boolean(raw.isSymbolicLink),
  #|    };
  #|  }
  #|  function asByteView(data) {
  #|    if (data instanceof Uint8Array) return data;
  #|    if (data && typeof ArrayBuffer !== 'undefined' && ArrayBuffer.isView(data)) {
  #|      return new Uint8Array(data.buffer, data.byteOffset, data.byteLength);
  #|    }
  #|    return null;
  #|  }
  #|  function writeErrorFromResult(fd, r) {
  #|    const codeNum = typeof r === 'string' && r.startsWith('err:') ? Number(r.slice(4)) : 0;
  #|    const code = codeNum === 13 ? 'EACCES' : codeNum === 9 ? 'EBADF' : codeNum === 28 ? 'ENOSPC' : codeNum === 22 ? 'EINVAL' : 'EIO';
  #|    const e = new Error(`${code}: write failed: fd ${fd}`);
  #|    e.code = code;
  #|    return e;
  #|  }
  #|  function pwriteAll(fd, position, bytes) {
  #|    if (typeof rawFdPwriteB64 !== 'function') {
  #|      const e = new Error('EIO: positional write is unavailable'); e.code = 'EIO'; throw e;
  #|    }
  #|    const r = rawFdPwriteB64(JSON.stringify([Number(fd), Number(position), encodeBase64Bytes(bytes)]));
  #|    if (typeof r !== 'string' || !r.startsWith('ok:')) throw writeErrorFromResult(fd, r);
  #|    return Number(r.slice(3));
  #|  }
  #|  function writeAllSequential(fd, bytes) {
  #|    const r = rawFdWriteB64(JSON.stringify([Number(fd), encodeBase64Bytes(bytes)]));
  #|    if (r !== 'true') { const e = new Error(`EIO: write failed: fd ${fd}`); e.code = 'EIO'; throw e; }
  #|    return bytes.length;
  #|  }
  #|  function rmRecursive(target, force) {
  #|    if (rawFsExists(target) !== 'true') {
  #|      if (force) return;
  #|      const e = new Error(`ENOENT: no such file or directory, rm '${target}'`);
  #|      e.code = 'ENOENT';
  #|      throw e;
  #|    }
  #|    if (rawFsIsDir(target) === 'true') {
  #|      const rd = JSON.parse(rawFsReaddir(target));
  #|      if (rd.ok && Array.isArray(rd.items)) {
  #|        for (const item of rd.items) {
  #|          rmRecursive(pathMod.join(target, item), force);
  #|        }
  #|      }
  #|    }
  #|    noteFsMutation(target);
  #|    if (rawFsUnlink(target) !== 'true' && !force) {
  #|      throw new Error(`EIO: failed to remove '${target}'`);
  #|    }
  #|  }
  #|  function noteFsMutation(p) {
  #|    const fn = globalThis.__emoonMainNoteFsMutation;
  #|    if (typeof fn === 'function') {
  #|      try { fn(String(p)); } catch (_e) {}
  #|    }
  #|  }
  #|  const fsMod = {
  #|    existsSync: (p) => rawFsExists(String(p)) === 'true',
  #|    readFileSync: (p, opts) => {
  #|      const r = rawFsRead(String(p));
  #|      if (!r || r[0] !== '1') {
  #|        const e = new Error(`ENOENT: no such file: ${p}`);
  #|        e.code = 'ENOENT';
  #|        throw e;
  #|      }
  #|      const data = r.slice(1);
  #|      const enc = typeof opts === 'string' ? opts : (opts && typeof opts === 'object' ? opts.encoding : null);
  #|      if (enc) return data;
  #|      return BufferImpl.from(data, 'utf8');
  #|    },
  #|    writeFileSync: (p, data, opts) => {
  #|      const str = data instanceof Uint8Array ? BufferImpl.from(data).toString('utf8') : (typeof data === 'string' ? data : String(data));
  #|      const flag = opts && typeof opts === 'object' && opts.flag ? String(opts.flag) : 'w';
  #|      const exists = rawFsExists(String(p)) === 'true';
  #|      if ((flag === 'wx' || flag === 'wx+') && exists) {
  #|        const e = new Error(`EEXIST: file already exists, open '${p}'`); e.code = 'EEXIST'; throw e;
  #|      }
  #|      let body = str;
  #|      if (flag === 'a' || flag === 'a+') {
  #|        if (exists) {
  #|          const rd = rawFsRead(String(p));
  #|          if (rd && rd[0] === '1') body = rd.slice(1) + str;
  #|        }
  #|      }
  #|      const mode = opts && typeof opts === 'object' && opts.mode !== undefined ? opts.mode : null;
  #|      let writeOk = true;
  #|      let usedMode = false;
  #|      if (!exists && mode !== null && typeof rawFsWriteMode === 'function') {
  #|        const m = typeof mode === 'string' ? parseInt(mode, 8) : Number(mode);
  #|        if (Number.isFinite(m)) {
  #|          usedMode = true;
  #|          writeOk = rawFsWriteMode(JSON.stringify([String(p), body, m & 0o7777])) === 'true';
  #|        }
  #|      }
  #|      if (!usedMode) {
  #|        const r = JSON.parse(rawFsWrite(JSON.stringify([String(p), body])));
  #|        writeOk = Boolean(r.ok);
  #|      }
  #|      if (!writeOk) throw Error(`EIO: write failed: ${p}`);
  #|      noteFsMutation(p);
  #|    },
  #|    appendFileSync: (p, data) => {
  #|      let prev = '';
  #|      if (rawFsExists(String(p)) === 'true') {
  #|        const rd = rawFsRead(String(p));
  #|        if (rd && rd[0] === '1') prev = rd.slice(1);
  #|      }
  #|      const add = data instanceof Uint8Array ? BufferImpl.from(data).toString('utf8') : String(data);
  #|      const r = JSON.parse(rawFsWrite(JSON.stringify([String(p), prev + add])));
  #|      if (!r.ok) throw Error(`EIO: append failed: ${p}`);
  #|      noteFsMutation(p);
  #|    },
  #|    readdirSync: (p, opts) => {
  #|      const dir = String(p);
  #|      const r = JSON.parse(rawFsReaddir(dir));
  #|      if (!r.ok) {
  #|        const e = new Error(`ENOENT: readdir failed: ${p}`);
  #|        e.code = 'ENOENT';
  #|        throw e;
  #|      }
  #|      if (opts && typeof opts === 'object' && opts.withFileTypes) {
  #|        return r.items.map((name) => {
  #|          const full = pathMod.join(dir, name);
  #|          const isDir = rawFsIsDir(full) === 'true';
  #|          return { name, isDirectory: () => isDir, isFile: () => !isDir, isSymbolicLink: () => false };
  #|        });
  #|      }
  #|      return r.items;
  #|    },
  #|    mkdirSync: (p, opts) => {
  #|      const mode = opts && typeof opts === 'object' && opts.mode !== undefined ? opts.mode : null;
  #|      let ok = false;
  #|      if (mode !== null && typeof rawFsMkdirMode === 'function') {
  #|        const m = typeof mode === 'string' ? parseInt(mode, 8) : Number(mode);
  #|        if (Number.isFinite(m)) ok = rawFsMkdirMode(JSON.stringify([String(p), m & 0o7777])) === 'true';
  #|        else ok = rawFsMkdir(String(p)) === 'true';
  #|      } else {
  #|        ok = rawFsMkdir(String(p)) === 'true';
  #|      }
  #|      if (!ok) throw Error(`EIO: mkdir failed: ${p}`);
  #|      noteFsMutation(p);
  #|    },
  #|    unlinkSync: (p) => {
  #|      noteFsMutation(p);
  #|      if (rawFsUnlink(String(p)) !== 'true') {
  #|        const e = new Error(`ENOENT: unlink failed: ${p}`);
  #|        e.code = 'ENOENT';
  #|        throw e;
  #|      }
  #|    },
  #|    rmdirSync: (p) => {
  #|      noteFsMutation(p);
  #|      if (rawFsUnlink(String(p)) !== 'true') throw Error(`EIO: rmdir failed: ${p}`);
  #|    },
  #|    rmSync: (p, opts = {}) => {
  #|      rmRecursive(String(p), Boolean(opts && opts.force));
  #|    },
  #|    renameSync: (oldP, newP) => {
  #|      if (rawFsRename(JSON.stringify([String(oldP), String(newP)])) !== 'true') {
  #|        throw Error(`EIO: rename failed: ${oldP} -> ${newP}`);
  #|      }
  #|      noteFsMutation(oldP);
  #|      noteFsMutation(newP);
  #|    },
  #|    copyFileSync: (src, dst) => {
  #|      const content = fsMod.readFileSync(src, 'utf8');
  #|      fsMod.writeFileSync(dst, content);
  #|    },
  #|    statSync: (p, opts) => {
  #|      const r = JSON.parse(rawFsStat(JSON.stringify([String(p), true])));
  #|      if (!r.ok) {
  #|        if (opts && typeof opts === 'object' && opts.throwIfNoEntry === false) return undefined;
  #|        const e = new Error(`ENOENT: no such file or directory, stat '${p}'`);
  #|        e.code = 'ENOENT';
  #|        throw e;
  #|      }
  #|      return makeStatObj(r);
  #|    },
  #|    lstatSync: (p, opts) => {
  #|      const r = JSON.parse(rawFsStat(JSON.stringify([String(p), false])));
  #|      if (!r.ok) {
  #|        if (opts && typeof opts === 'object' && opts.throwIfNoEntry === false) return undefined;
  #|        const e = new Error(`ENOENT: no such file or directory, lstat '${p}'`);
  #|        e.code = 'ENOENT';
  #|        throw e;
  #|      }
  #|      return makeStatObj(r);
  #|    },
  #|    realpathSync: (p) => {
  #|      const r = JSON.parse(rawFsRealpath(String(p)));
  #|      if (!r.ok) {
  #|        const e = new Error(`ENOENT: realpath failed: ${p}`);
  #|        e.code = 'ENOENT';
  #|        throw e;
  #|      }
  #|      return r.path;
  #|    },
  #|    readlinkSync: (p) => {
  #|      const r = typeof rawFsReadlink === 'function' ? rawFsReadlink(String(p)) : '0';
  #|      if (typeof r !== 'string' || r[0] !== '1') { const e = new Error(`ENOENT: readlink failed: ${p}`); e.code = 'ENOENT'; throw e; }
  #|      return r.slice(1);
  #|    },
  #|    openSync: (p, flags = 'r', mode = 0o666) => {
  #|      const f = String(flags || 'r');
  #|      let bits = 0;
  #|      const base = f[0];
  #|      const plus = f.includes('+');
  #|      if (base === 'r') bits = plus ? 2 : 0;
  #|      else if (base === 'w') bits = 4 | 16 | (plus ? 2 : 1);
  #|      else if (base === 'a') bits = 4 | 32 | (plus ? 2 : 1);
  #|      else { const e = new Error(`Invalid flags: ${f}`); e.code = 'EINVAL'; throw e; }
  #|      if (f.includes('x')) bits |= 8;
  #|      const r = typeof rawFsOpen === 'function' ? rawFsOpen(JSON.stringify([String(p), bits, Number(mode) || 0o666])) : 'err:EIO';
  #|      if (typeof r !== 'string' || r.slice(0, 3) !== 'ok:') {
  #|        const code = typeof r === 'string' && r.startsWith('err:') ? r.slice(4) : 'EIO';
  #|        const prefix = code === 'EEXIST' ? `EEXIST: file already exists, open '${p}'` : code === 'ENOENT' ? `ENOENT: no such file or directory, open '${p}'` : code === 'EACCES' ? `EACCES: permission denied, open '${p}'` : code === 'EISDIR' ? `EISDIR: illegal operation on a directory, open '${p}'` : `EIO: open failed: ${p}`;
  #|        const e = new Error(prefix); e.code = code; throw e;
  #|      }
  #|      if (base === 'w' || base === 'a' || plus) noteFsMutation(p);
  #|      return Number(r.slice(3));
  #|    },
  #|    writeSync: (fd, data, offsetOrPosition, lengthOrEncoding, maybePosition) => {
  #|      const numFd = Number(fd);
  #|      if (typeof data === 'string') {
  #|        const position = offsetOrPosition === undefined ? null : offsetOrPosition;
  #|        const encoding = typeof lengthOrEncoding === 'string' ? lengthOrEncoding : 'utf8';
  #|        const bytes = BufferImpl.from(data, encoding);
  #|        if (bytes.length === 0) return 0;
  #|        if (position !== null && position !== undefined) {
  #|          const pos = Number(position);
  #|          if (!Number.isSafeInteger(pos) || pos < 0) throw new RangeError('position must be a non-negative safe integer');
  #|          return pwriteAll(numFd, pos, bytes);
  #|        }
  #|        return writeAllSequential(numFd, bytes);
  #|      }
  #|      const view = asByteView(data);
  #|      if (!view) throw new TypeError('writeSync: data must be a string, Buffer, TypedArray, or DataView');
  #|      let offset = 0;
  #|      let length = view.length;
  #|      let position = null;
  #|      if (offsetOrPosition && typeof offsetOrPosition === 'object' && typeof offsetOrPosition.byteLength !== 'number') {
  #|        const opts = offsetOrPosition;
  #|        offset = opts.offset === undefined ? 0 : Number(opts.offset);
  #|        length = opts.length === undefined ? view.length - offset : Number(opts.length);
  #|        position = opts.position === undefined ? null : opts.position;
  #|      } else {
  #|        offset = offsetOrPosition === undefined ? 0 : Number(offsetOrPosition);
  #|        length = lengthOrEncoding === undefined ? view.length - offset : Number(lengthOrEncoding);
  #|        position = maybePosition === undefined ? null : maybePosition;
  #|      }
  #|      if (!Number.isSafeInteger(offset) || offset < 0 || offset > view.length) throw new RangeError('offset out of range');
  #|      if (!Number.isSafeInteger(length) || length < 0 || offset + length > view.length) throw new RangeError('length out of range');
  #|      const slice = view.subarray(offset, offset + length);
  #|      if (slice.length === 0) return 0;
  #|      if (position !== null && position !== undefined) {
  #|        const pos = Number(position);
  #|        if (!Number.isSafeInteger(pos) || pos < 0) throw new RangeError('position must be a non-negative safe integer');
  #|        return pwriteAll(numFd, pos, slice);
  #|      }
  #|      return writeAllSequential(numFd, slice);
  #|    },
  #|    fsyncSync: (fd) => {
  #|      if (rawFdSync(String(Number(fd))) !== 'true') { const e = new Error(`EINVAL: fsync failed: fd ${fd}`); e.code = 'EINVAL'; throw e; }
  #|    },
  #|    fdatasyncSync: (fd) => {
  #|      if (rawFdSync(String(Number(fd))) !== 'true') { const e = new Error(`EINVAL: fdatasync failed: fd ${fd}`); e.code = 'EINVAL'; throw e; }
  #|    },
  #|    closeSync: (fd) => {
  #|      if (rawFdClose(String(Number(fd))) !== 'true') { const e = new Error(`EBADF: close failed: fd ${fd}`); e.code = 'EBADF'; throw e; }
  #|    },
  #|    accessSync: (p) => {
  #|      if (rawFsExists(String(p)) !== 'true') {
  #|        const e = new Error(`ENOENT: no such file or directory, access '${p}'`);
  #|        e.code = 'ENOENT';
  #|        throw e;
  #|      }
  #|    },
  #|    chmodSync: (p, mode) => {
  #|      if (typeof rawFsChmod !== 'function') return;
  #|      const m = typeof mode === 'string' ? parseInt(mode, 8) : Number(mode);
  #|      if (!Number.isFinite(m)) throw new TypeError('mode must be a number or octal string');
  #|      if (rawFsChmod(JSON.stringify([String(p), m & 0o7777])) !== 'true') {
  #|        const e = new Error(`ENOENT: chmod failed: ${p}`); e.code = 'ENOENT'; throw e;
  #|      }
  #|    },
  #|    utimesSync: () => {},
  #|    constants: { F_OK: 0, R_OK: 4, W_OK: 2, X_OK: 1, COPYFILE_EXCL: 1, COPYFILE_FICLONE: 2, COPYFILE_FICLONE_FORCE: 4 },
  #|    F_OK: 0, R_OK: 4, W_OK: 2, X_OK: 1,
  #|    watch: () => { const w = new EventEmitter(); w.close = () => {}; return w; },
  #|    watchFile: () => {},
  #|    unwatchFile: () => {},
  #|  };
  #|  function fsAsyncWrap(syncFn) {
  #|    return (...args) => {
  #|      const cb = typeof args[args.length - 1] === 'function' ? args.pop() : null;
  #|      setTimeout(() => {
  #|        try {
  #|          const res = syncFn(...args);
  #|          if (cb) cb(null, res);
  #|        } catch (err) {
  #|          if (cb) cb(err);
  #|        }
  #|      }, 0);
  #|    };
  #|  }
  #|  fsMod.readFile = fsAsyncWrap(fsMod.readFileSync);
  #|  fsMod.writeFile = fsAsyncWrap(fsMod.writeFileSync);
  #|  fsMod.appendFile = fsAsyncWrap(fsMod.appendFileSync);
  #|  fsMod.readdir = fsAsyncWrap(fsMod.readdirSync);
  #|  fsMod.mkdir = fsAsyncWrap(fsMod.mkdirSync);
  #|  fsMod.unlink = fsAsyncWrap(fsMod.unlinkSync);
  #|  fsMod.rmdir = fsAsyncWrap(fsMod.rmdirSync);
  #|  fsMod.rm = fsAsyncWrap(fsMod.rmSync);
  #|  fsMod.rename = fsAsyncWrap(fsMod.renameSync);
  #|  fsMod.copyFile = fsAsyncWrap(fsMod.copyFileSync);
  #|  fsMod.stat = fsAsyncWrap(fsMod.statSync);
  #|  fsMod.lstat = fsAsyncWrap(fsMod.lstatSync);
  #|  fsMod.realpath = fsAsyncWrap(fsMod.realpathSync);
  #|  fsMod.open = fsAsyncWrap(fsMod.openSync);
  #|  fsMod.write = fsAsyncWrap(fsMod.writeSync);
  #|  fsMod.fsync = fsAsyncWrap(fsMod.fsyncSync);
  #|  fsMod.close = fsAsyncWrap(fsMod.closeSync);
  #|  fsMod.access = fsAsyncWrap(fsMod.accessSync);
  #|  fsMod.exists = (p, cb) => { setTimeout(() => { if (typeof cb === 'function') cb(fsMod.existsSync(p)); }, 0); };
  #|  class FileHandleImpl {
  #|    constructor(fd, path, flags = 'r') { this.fd = fd; this._path = path; this._closed = false; this._position = 0; this._append = typeof flags === 'string' && flags[0] === 'a'; }
  #|    _ensure() { if (this._closed) { const e = new Error('EBADF: file handle is closed'); e.code = 'EBADF'; throw e; } }
  #|    async stat() {
  #|      this._ensure();
  #|      const raw = JSON.parse(rawFdStat(String(this.fd)));
  #|      if (!raw.ok) { const e = new Error(`EBADF: fstat failed: ${this._path}`); e.code = 'EBADF'; throw e; }
  #|      return makeStatObj(raw);
  #|    }
  #|    async read(buffer, offset = 0, length = undefined, position = null) {
  #|      this._ensure();
  #|      const view = asByteView(buffer);
  #|      if (!view) throw new TypeError('buffer must be a Uint8Array, TypedArray, or DataView');
  #|      const off = offset === undefined ? 0 : Number(offset);
  #|      const len = length === undefined || length === null ? view.length - off : Number(length);
  #|      if (!Number.isSafeInteger(off) || off < 0 || off > view.length) throw new RangeError('offset out of range');
  #|      if (!Number.isSafeInteger(len) || len < 0 || off + len > view.length) throw new RangeError('length out of range');
  #|      if (len === 0) return { bytesRead: 0, buffer };
  #|      let pos;
  #|      if (position === null || position === undefined) {
  #|        pos = this._position;
  #|      } else {
  #|        pos = Number(position);
  #|        if (!Number.isSafeInteger(pos) || pos < 0) throw new RangeError('position must be a non-negative safe integer');
  #|      }
  #|      const res = typeof rawFdPreadB64 === 'function' ? rawFdPreadB64(JSON.stringify([Number(this.fd), pos, len])) : 'X';
  #|      if (typeof res !== 'string' || res.length === 0 || res[0] === 'X') { const e = new Error(`EIO: read failed: ${this._path}`); e.code = 'EIO'; throw e; }
  #|      if (res[0] === 'E') return { bytesRead: 0, buffer };
  #|      if (res[0] !== 'D') { const e = new Error(`EIO: read failed: ${this._path}`); e.code = 'EIO'; throw e; }
  #|      const bytes = BufferImpl.from(res.slice(1), 'base64');
  #|      const n = Math.min(bytes.length, len);
  #|      view.set(bytes.subarray(0, n), off);
  #|      if (position === null || position === undefined) this._position = pos + n;
  #|      return { bytesRead: n, buffer };
  #|    }
  #|    async write(data, offsetOrPosition, lengthOrEncoding, maybePosition) {
  #|      this._ensure();
  #|      let bytes;
  #|      let position = null;
  #|      if (typeof data === 'string') {
  #|        position = offsetOrPosition === undefined ? null : offsetOrPosition;
  #|        const encoding = typeof lengthOrEncoding === 'string' ? lengthOrEncoding : 'utf8';
  #|        bytes = BufferImpl.from(data, encoding);
  #|      } else {
  #|        const view = asByteView(data);
  #|        if (!view) throw new TypeError('write: data must be a string, Buffer, TypedArray, or DataView');
  #|        let offset = 0;
  #|        let length = view.length;
  #|        if (offsetOrPosition && typeof offsetOrPosition === 'object' && typeof offsetOrPosition.byteLength !== 'number') {
  #|          offset = offsetOrPosition.offset === undefined ? 0 : Number(offsetOrPosition.offset);
  #|          length = offsetOrPosition.length === undefined ? view.length - offset : Number(offsetOrPosition.length);
  #|          position = offsetOrPosition.position === undefined ? null : offsetOrPosition.position;
  #|        } else {
  #|          offset = offsetOrPosition === undefined ? 0 : Number(offsetOrPosition);
  #|          length = lengthOrEncoding === undefined ? view.length - offset : Number(lengthOrEncoding);
  #|          position = maybePosition === undefined ? null : maybePosition;
  #|        }
  #|        if (!Number.isSafeInteger(offset) || offset < 0 || offset > view.length) throw new RangeError('offset out of range');
  #|        if (!Number.isSafeInteger(length) || length < 0 || offset + length > view.length) throw new RangeError('length out of range');
  #|        bytes = view.subarray(offset, offset + length);
  #|      }
  #|      if (bytes.length === 0) return { bytesWritten: 0, buffer: data };
  #|      let written;
  #|      if (position !== null && position !== undefined) {
  #|        const pos = Number(position);
  #|        if (!Number.isSafeInteger(pos) || pos < 0) throw new RangeError('position must be a non-negative safe integer');
  #|        written = pwriteAll(this.fd, pos, bytes);
  #|      } else if (this._append) {
  #|        written = writeAllSequential(this.fd, bytes);
  #|        try {
  #|          const st = JSON.parse(rawFdStat(String(this.fd)));
  #|          this._position = st && st.ok ? Number(st.size) || 0 : this._position + written;
  #|        } catch {
  #|          this._position += written;
  #|        }
  #|      } else {
  #|        written = pwriteAll(this.fd, this._position, bytes);
  #|        this._position += written;
  #|      }
  #|      return { bytesWritten: written, buffer: data };
  #|    }
  #|    async truncate(len = 0) {
  #|      this._ensure();
  #|      if (rawFdTruncate(JSON.stringify([Number(this.fd), Number(len) || 0])) !== 'true') { const e = new Error(`EIO: truncate failed: ${this._path}`); e.code = 'EIO'; throw e; }
  #|    }
  #|    async writeFile(data, opts) {
  #|      this._ensure();
  #|      const enc = typeof opts === 'string' ? opts : (opts && typeof opts === 'object' && opts.encoding ? opts.encoding : 'utf8');
  #|      if (typeof data === 'string') return this.write(data, null, enc);
  #|      const view = asByteView(data);
  #|      if (view) return this.write(view, 0, view.length, null);
  #|      return this.write(String(data == null ? '' : data), null, enc);
  #|    }
  #|    async appendFile(data, opts) { return this.writeFile(data, opts); }
  #|    async readFile(opts) {
  #|      this._ensure();
  #|      const st = await this.stat();
  #|      const buf = BufferImpl.alloc(st.size);
  #|      let off = 0;
  #|      while (off < st.size) {
  #|        const r = await this.read(buf, off, st.size - off, off);
  #|        if (!r || r.bytesRead <= 0) break;
  #|        off += r.bytesRead;
  #|      }
  #|      const enc = typeof opts === 'string' ? opts : (opts && typeof opts === 'object' ? opts.encoding : null);
  #|      return enc ? buf.toString(enc) : buf;
  #|    }
  #|    async sync() { this._ensure(); if (rawFdSync(String(this.fd)) !== 'true') { const e = new Error(`EIO: sync failed: ${this._path}`); e.code = 'EIO'; throw e; } }
  #|    async datasync() { return this.sync(); }
  #|    async close() { if (this._closed) return; this._closed = true; rawFdClose(String(this.fd)); }
  #|    [Symbol.asyncDispose]() { return this.close(); }
  #|    [Symbol.dispose]() { this.close(); }
  #|  }
  #|  const fsPromisesMod = {
  #|    readFile: async (p, opts) => fsMod.readFileSync(p, opts),
  #|    writeFile: async (p, data, opts) => fsMod.writeFileSync(p, data, opts),
  #|    appendFile: async (p, data) => fsMod.appendFileSync(p, data),
  #|    readdir: async (p, opts) => fsMod.readdirSync(p, opts),
  #|    mkdir: async (p, opts) => fsMod.mkdirSync(p, opts),
  #|    unlink: async (p) => fsMod.unlinkSync(p),
  #|    rm: async (p, opts) => fsMod.rmSync(p, opts),
  #|    rename: async (a, b) => fsMod.renameSync(a, b),
  #|    copyFile: async (a, b) => fsMod.copyFileSync(a, b),
  #|    stat: async (p) => fsMod.statSync(p),
  #|    lstat: async (p) => fsMod.lstatSync(p),
  #|    realpath: async (p) => fsMod.realpathSync(p),
  #|    open: async (p, flags = 'r', mode = 0o666) => new FileHandleImpl(fsMod.openSync(p, flags, mode), String(p), flags),
  #|    access: async (p) => { if (!fsMod.existsSync(p)) { const e = new Error(`ENOENT: ${p}`); e.code = 'ENOENT'; throw e; } },
  #|    opendir: async (p) => {
  #|      const items = fsMod.readdirSync(p);
  #|      let idx = 0;
  #|      return {
  #|        async close() {},
  #|        async read() { return idx < items.length ? { name: items[idx++] } : null; },
  #|        [Symbol.asyncIterator]() { return { async next() { return idx < items.length ? { value: { name: items[idx++] }, done: false } : { value: undefined, done: true }; } }; },
  #|      };
  #|    },
  #|  };
  #|  fsMod.promises = fsPromisesMod;
  #|
  #|  const cryptoMod = new Proxy({}, {
  #|    get(_target, prop) { return loadExtraBuiltins().crypto[prop]; },
  #|    has(_target, prop) { return prop in loadExtraBuiltins().crypto; },
  #|    ownKeys() { return Object.keys(loadExtraBuiltins().crypto); },
  #|    getOwnPropertyDescriptor(_target, prop) {
  #|      const real = loadExtraBuiltins().crypto;
  #|      if (!Object.prototype.hasOwnProperty.call(real, prop)) return undefined;
  #|      return { value: real[prop], writable: true, enumerable: true, configurable: true };
  #|    },
  #|  });
  #|  if (typeof globalThis.crypto !== 'object' || globalThis.crypto === null) {
  #|    globalThis.crypto = {
  #|      getRandomValues: (arr) => loadExtraBuiltins().crypto.getRandomValues(arr),
  #|      randomUUID: () => loadExtraBuiltins().crypto.randomUUID(),
  #|    };
  #|  }
}

///|
fn heme_main_node_builtins_js() -> String {
  heme_main_node_builtins_core_js() + "\n" + heme_main_node_builtins_io_js()
}
