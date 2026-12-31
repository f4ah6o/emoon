///|
/// Pure MoonBit `f4ah6o/heme` Main & CLI runtime host.
///
/// Main executes in a dedicated `heme` `@engine.Context` completely separate
/// from Preload and Renderer, with ZERO `libnode`, ZERO V8, ZERO QuickJS, and
/// ZERO external JS processes. Supports token-aware ESM via
/// `@heme_renderer.esm_transform_js()`, built-in VFS mounting at `/@emoon-vfs`
/// when `app_dir == ""`, and synchronous `ipcRenderer.sendSync`.

///|
fn heme_main_node_builtins_js() -> String {
  let core =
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
    #|        let out = '';
    #|        for (let i = 0; i < arr.length; ) {
    #|          const b0 = arr[i++];
    #|          if (b0 < 0x80) out += String.fromCharCode(b0);
    #|          else if ((b0 & 0xe0) === 0xc0 && i < arr.length) {
    #|            out += String.fromCharCode(((b0 & 0x1f) << 6) | (arr[i++] & 0x3f));
    #|          } else if ((b0 & 0xf0) === 0xe0 && i + 1 < arr.length) {
    #|            out += String.fromCharCode(((b0 & 0x0f) << 12) | ((arr[i++] & 0x3f) << 6) | (arr[i++] & 0x3f));
    #|          }
    #|        }
    #|        return out;
    #|      }
    #|    };
    #|  }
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
    #|    }
    #|    globalThis.AbortSignal = AbortSignalImpl;
    #|  }
    #|  if (typeof globalThis.AbortController !== 'function') {
    #|    globalThis.AbortController = class AbortController {
    #|      constructor() { this.signal = new globalThis.AbortSignal(); }
    #|      abort(reason) { this.signal._abort(reason); }
    #|    };
    #|  }
    #|
    #|  const querystringMod = {
    #|    escape: (s) => encodeURIComponent(String(s == null ? '' : s)),
    #|    unescape: (s) => {
    #|      try { return decodeURIComponent(String(s == null ? '' : s).replace(/\+/g, ' ')); }
    #|      catch { return String(s == null ? '' : s); }
    #|    },
    #|    parse(str, sep = '&', eq = '=') {
    #|      const out = Object.create(null);
    #|      const s = String(str == null ? '' : str);
    #|      if (!s) return out;
    #|      for (const part of s.split(sep)) {
    #|        if (!part) continue;
    #|        const idx = part.indexOf(eq);
    #|        const k = querystringMod.unescape(idx >= 0 ? part.slice(0, idx) : part);
    #|        const v = querystringMod.unescape(idx >= 0 ? part.slice(idx + eq.length) : '');
    #|        if (Object.prototype.hasOwnProperty.call(out, k)) {
    #|          if (Array.isArray(out[k])) out[k].push(v);
    #|          else out[k] = [out[k], v];
    #|        } else {
    #|          out[k] = v;
    #|        }
    #|      }
    #|      return out;
    #|    },
    #|    stringify(obj, sep = '&', eq = '=') {
    #|      if (!obj || typeof obj !== 'object') return '';
    #|      const parts = [];
    #|      for (const [k, v] of Object.entries(obj)) {
    #|        if (v === undefined) continue;
    #|        const ek = querystringMod.escape(k);
    #|        if (Array.isArray(v)) {
    #|          for (const item of v) parts.push(`${ek}${eq}${querystringMod.escape(item)}`);
    #|        } else {
    #|          parts.push(`${ek}${eq}${querystringMod.escape(v)}`);
    #|        }
    #|      }
    #|      return parts.join(sep);
    #|    },
    #|  };
    #|  querystringMod.encode = querystringMod.stringify;
    #|  querystringMod.decode = querystringMod.parse;
    #|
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
    #|    const query = parseQueryString ? querystringMod.parse(rawQuery || '') : rawQuery;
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
    #|      search = typeof obj.query === 'string' ? (obj.query.startsWith('?') ? obj.query : '?' + obj.query) : ('?' + querystringMod.stringify(obj.query));
    #|    }
    #|    const hash = obj.hash ? (obj.hash.startsWith('#') ? obj.hash : '#' + obj.hash) : '';
    #|    return `${proto}${slashes}${auth}${host}${pathname}${search}${hash}`;
    #|  }
    #|  function resolveLegacyUrl(from, to) {
    #|    try { return new globalThis.URL(String(to), String(from)).href; }
    #|    catch { return String(to); }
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
    #|  const eventsMod = EventEmitter;
    #|
    #|  const B64_CHARS = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    #|  const B64_LUT = new Int16Array(128).fill(-1);
    #|  for (let i = 0; i < B64_CHARS.length; i++) B64_LUT[B64_CHARS.charCodeAt(i)] = i;
    #|  function decodeBase64Bytes(str) {
    #|    const s = String(str || '').replace(/[^A-Za-z0-9+/=]/g, '');
    #|    const out = [];
    #|    for (let i = 0; i < s.length; i += 4) {
    #|      const a = B64_LUT[s.charCodeAt(i)] ?? 0;
    #|      const b = B64_LUT[s.charCodeAt(i + 1)] ?? 0;
    #|      const cCh = s[i + 2];
    #|      const dCh = s[i + 3];
    #|      const c = cCh && cCh !== '=' ? (B64_LUT[s.charCodeAt(i + 2)] ?? 0) : -1;
    #|      const d = dCh && dCh !== '=' ? (B64_LUT[s.charCodeAt(i + 3)] ?? 0) : -1;
    #|      out.push(((a << 2) | (b >> 4)) & 0xff);
    #|      if (c >= 0) out.push((((b & 15) << 4) | (c >> 2)) & 0xff);
    #|      if (d >= 0) out.push((((c & 3) << 6) | d) & 0xff);
    #|    }
    #|    return new Uint8Array(out);
    #|  }
    #|  function encodeBase64Bytes(u8) {
    #|    let out = '';
    #|    for (let i = 0; i < u8.length; i += 3) {
    #|      const a = u8[i];
    #|      const hasB = i + 1 < u8.length;
    #|      const b = hasB ? u8[i + 1] : 0;
    #|      const hasC = i + 2 < u8.length;
    #|      const c = hasC ? u8[i + 2] : 0;
    #|      const v = (a << 16) | (b << 8) | c;
    #|      out += B64_CHARS[(v >> 18) & 63];
    #|      out += B64_CHARS[(v >> 12) & 63];
    #|      out += hasB ? B64_CHARS[(v >> 6) & 63] : '=';
    #|      out += hasC ? B64_CHARS[v & 63] : '=';
    #|    }
    #|    return out;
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
    #|    let out = '';
    #|    for (let i = 0; i < u8.length; i++) {
    #|      const h = u8[i].toString(16);
    #|      out += h.length === 1 ? '0' + h : h;
    #|    }
    #|    return out;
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
    #|        let s = '';
    #|        for (let i = 0; i < sub.length; i++) s += String.fromCharCode(sub[i]);
    #|        return s;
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
    #|    toJSON() { return { type: 'Buffer', data: Array.from(this) }; }
    #|  }
    #|  globalThis.Buffer = BufferImpl;
    #|  const bufferMod = { Buffer: BufferImpl, SlowBuffer: BufferImpl };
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
    #|      isFile: () => Boolean(raw.isFile),
    #|      isDirectory: () => Boolean(raw.isDirectory),
    #|      isSymbolicLink: () => Boolean(raw.isSymbolicLink),
    #|    };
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
    #|    if (rawFsUnlink(target) !== 'true' && !force) {
    #|      throw new Error(`EIO: failed to remove '${target}'`);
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
    #|    writeFileSync: (p, data) => {
    #|      const str = data instanceof Uint8Array ? BufferImpl.from(data).toString('utf8') : String(data);
    #|      const r = JSON.parse(rawFsWrite(JSON.stringify([String(p), str])));
    #|      if (!r.ok) throw Error(`EIO: write failed: ${p}`);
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
    #|    mkdirSync: (p) => {
    #|      if (rawFsMkdir(String(p)) !== 'true') throw Error(`EIO: mkdir failed: ${p}`);
    #|    },
    #|    unlinkSync: (p) => {
    #|      if (rawFsUnlink(String(p)) !== 'true') {
    #|        const e = new Error(`ENOENT: unlink failed: ${p}`);
    #|        e.code = 'ENOENT';
    #|        throw e;
    #|      }
    #|    },
    #|    rmdirSync: (p) => {
    #|      if (rawFsUnlink(String(p)) !== 'true') throw Error(`EIO: rmdir failed: ${p}`);
    #|    },
    #|    rmSync: (p, opts = {}) => {
    #|      rmRecursive(String(p), Boolean(opts && opts.force));
    #|    },
    #|    renameSync: (oldP, newP) => {
    #|      if (rawFsRename(JSON.stringify([String(oldP), String(newP)])) !== 'true') {
    #|        throw Error(`EIO: rename failed: ${oldP} -> ${newP}`);
    #|      }
    #|    },
    #|    copyFileSync: (src, dst) => {
    #|      const content = fsMod.readFileSync(src, 'utf8');
    #|      fsMod.writeFileSync(dst, content);
    #|    },
    #|    statSync: (p) => {
    #|      const r = JSON.parse(rawFsStat(JSON.stringify([String(p), true])));
    #|      if (!r.ok) {
    #|        const e = new Error(`ENOENT: no such file or directory, stat '${p}'`);
    #|        e.code = 'ENOENT';
    #|        throw e;
    #|      }
    #|      return makeStatObj(r);
    #|    },
    #|    lstatSync: (p) => {
    #|      const r = JSON.parse(rawFsStat(JSON.stringify([String(p), false])));
    #|      if (!r.ok) {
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
    #|    accessSync: (p) => {
    #|      if (rawFsExists(String(p)) !== 'true') {
    #|        const e = new Error(`ENOENT: no such file or directory, access '${p}'`);
    #|        e.code = 'ENOENT';
    #|        throw e;
    #|      }
    #|    },
    #|    chmodSync: () => {},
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
    #|  fsMod.access = fsAsyncWrap(fsMod.accessSync);
    #|  fsMod.exists = (p, cb) => { setTimeout(() => { if (typeof cb === 'function') cb(fsMod.existsSync(p)); }, 0); };
    #|  const fsPromisesMod = {
    #|    readFile: async (p, opts) => fsMod.readFileSync(p, opts),
    #|    writeFile: async (p, data) => fsMod.writeFileSync(p, data),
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
    #|    access: async (p) => { if (!fsMod.existsSync(p)) { const e = new Error(`ENOENT: ${p}`); e.code = 'ENOENT'; throw e; } },
    #|  };
    #|  fsMod.promises = fsPromisesMod;
    #|
    #|  const cryptoMod = {
    #|    randomBytes(size) {
    #|      const n = Number(size) || 0;
    #|      if (n <= 0) return BufferImpl.alloc(0);
    #|      const hex = rawRandomHex(String(n));
    #|      if (!hex || hex.length !== n * 2) throw new Error('emoon: OS CSPRNG failed');
    #|      return BufferImpl.from(hex, 'hex');
    #|    },
    #|    randomUUID() {
    #|      const b = cryptoMod.randomBytes(16);
    #|      b[6] = (b[6] & 0x0f) | 0x40;
    #|      b[8] = (b[8] & 0x3f) | 0x80;
    #|      const h = b.toString('hex');
    #|      return `${h.slice(0, 8)}-${h.slice(8, 12)}-${h.slice(12, 16)}-${h.slice(16, 20)}-${h.slice(20, 32)}`;
    #|    },
    #|    createHash(alg) {
    #|      const a = String(alg || '').toLowerCase();
    #|      if (a !== 'sha256' && a !== 'sha-256') {
    #|        const err = new Error(`emoon: unsupported hash algorithm '${alg}'`);
    #|        err.code = 'EMOON_UNSUPPORTED_HASH';
    #|        throw err;
    #|      }
    #|      const chunks = [];
    #|      return {
    #|        update(data, enc) {
    #|          if (typeof data === 'string') chunks.push(BufferImpl.from(data, enc || 'utf8').toString('utf8'));
    #|          else if (data instanceof Uint8Array) chunks.push(BufferImpl.from(data).toString('utf8'));
    #|          else chunks.push(String(data));
    #|          return this;
    #|        },
    #|        digest(enc) {
    #|          const hex = rawSha256Hex(chunks.join(''));
    #|          if (enc === 'hex') return hex;
    #|          if (enc === 'base64') return BufferImpl.from(hex, 'hex').toString('base64');
    #|          return BufferImpl.from(hex, 'hex');
    #|        },
    #|      };
    #|    },
    #|  };
    #|
    #|  function runSpawnSync(exe, args = [], opts = {}) {
    #|    const argv = Array.isArray(args) ? args.map((v) => String(v)) : [];
    #|    const cwd = opts && opts.cwd ? String(opts.cwd) : '';
    #|    const envSource = (opts && opts.env && typeof opts.env === 'object') ? opts.env : envObj;
    #|    const envPairs = [];
    #|    for (const [k, v] of Object.entries(envSource)) {
    #|      if (v !== undefined && v !== null) envPairs.push(`${k}=${String(v)}`);
    #|    }
    #|    const timeoutMs = opts && Number(opts.timeout) > 0 ? Math.floor(Number(opts.timeout)) : 0;
    #|    const raw = JSON.parse(rawSpawnSync(JSON.stringify({
    #|      exe: String(exe),
    #|      args: argv,
    #|      cwd,
    #|      env: envPairs,
    #|      timeoutMs,
    #|    })));
    #|    const outBuf = BufferImpl.from(raw.stdoutB64 || '', 'base64');
    #|    const errBuf = BufferImpl.from(raw.stderrB64 || '', 'base64');
    #|    const enc = opts && opts.encoding && opts.encoding !== 'buffer' ? String(opts.encoding) : null;
    #|    const stdout = enc ? outBuf.toString(enc) : outBuf;
    #|    const stderr = enc ? errBuf.toString(enc) : errBuf;
    #|    let error = undefined;
    #|    if (raw.error) {
    #|      error = new Error(String(raw.error));
    #|    } else if (raw.timedOut) {
    #|      error = new Error(`spawnSync ${exe} ETIMEDOUT`);
    #|      error.code = 'ETIMEDOUT';
    #|    }
    #|    return {
    #|      pid: 0,
    #|      output: [null, stdout, stderr],
    #|      stdout,
    #|      stderr,
    #|      status: raw.status === -1 ? null : Number(raw.status),
    #|      signal: raw.signal ? String(raw.signal) : null,
    #|      error,
    #|    };
    #|  }
    #|  const childProcessMod = {
    #|    spawnSync(exe, args, opts) {
    #|      if (args && !Array.isArray(args)) { opts = args; args = []; }
    #|      return runSpawnSync(exe, args || [], opts || {});
    #|    },
    #|    execFileSync(exe, args, opts) {
    #|      if (args && !Array.isArray(args)) { opts = args; args = []; }
    #|      const r = runSpawnSync(exe, args || [], opts || {});
    #|      if (r.error) throw r.error;
    #|      if (r.status !== 0) {
    #|        const err = new Error(`Command failed: ${exe} (status=${r.status})`);
    #|        err.status = r.status;
    #|        err.stdout = r.stdout;
    #|        err.stderr = r.stderr;
    #|        throw err;
    #|      }
    #|      return r.stdout;
    #|    },
    #|    execFile(exe, args, opts, cb) {
    #|      let a = [];
    #|      let o = {};
    #|      let callback = cb;
    #|      if (typeof args === 'function') { callback = args; }
    #|      else if (Array.isArray(args)) {
    #|        a = args;
    #|        if (typeof opts === 'function') callback = opts;
    #|        else if (opts && typeof opts === 'object') o = opts;
    #|      } else if (args && typeof args === 'object') {
    #|        o = args;
    #|        if (typeof opts === 'function') callback = opts;
    #|      }
    #|      const child = new EventEmitter();
    #|      setTimeout(() => {
    #|        const r = runSpawnSync(exe, a, { encoding: 'utf8', ...o });
    #|        let err = r.error || null;
    #|        if (!err && r.status !== 0) {
    #|          err = new Error(`Command failed: ${exe} (status=${r.status})`);
    #|          err.code = r.status;
    #|        }
    #|        if (typeof callback === 'function') callback(err, r.stdout, r.stderr);
    #|        child.emit('exit', r.status, r.signal);
    #|        child.emit('close', r.status, r.signal);
    #|      }, 0);
    #|      return child;
    #|    },
    #|    spawn(exe, args, opts) {
    #|      if (args && !Array.isArray(args)) { opts = args; args = []; }
    #|      const child = new EventEmitter();
    #|      child.stdout = new EventEmitter();
    #|      child.stderr = new EventEmitter();
    #|      child.stdin = { write() { return false; }, end() {} };
    #|      child.kill = () => {};
    #|      setTimeout(() => {
    #|        const r = runSpawnSync(exe, args || [], opts || {});
    #|        if (r.stdout && r.stdout.length) child.stdout.emit('data', r.stdout);
    #|        if (r.stderr && r.stderr.length) child.stderr.emit('data', r.stderr);
    #|        child.stdout.emit('end');
    #|        child.stderr.emit('end');
    #|        if (r.error) child.emit('error', r.error);
    #|        child.emit('exit', r.status, r.signal);
    #|        child.emit('close', r.status, r.signal);
    #|      }, 0);
    #|      return child;
    #|    },
    #|  };
    #|
    #|  function deepEqualImpl(a, b) {
    #|    if (Object.is(a, b)) return true;
    #|    if (typeof a !== typeof b || a === null || b === null) return false;
    #|    if (Array.isArray(a) || Array.isArray(b)) {
    #|      if (!Array.isArray(a) || !Array.isArray(b) || a.length !== b.length) return false;
    #|      for (let i = 0; i < a.length; i++) if (!deepEqualImpl(a[i], b[i])) return false;
    #|      return true;
    #|    }
    #|    if (typeof a === 'object') {
    #|      const ka = Object.keys(a);
    #|      const kb = Object.keys(b);
    #|      if (ka.length !== kb.length) return false;
    #|      for (const k of ka) {
    #|        if (!Object.prototype.hasOwnProperty.call(b, k) || !deepEqualImpl(a[k], b[k])) return false;
    #|      }
    #|      return true;
    #|    }
    #|    return false;
    #|  }
    #|  function assertFn(val, msg) {
    #|    if (!val) throw new Error(msg || `AssertionError: expected truthy value, got ${val}`);
    #|  }
    #|  assertFn.ok = assertFn;
    #|  assertFn.strictEqual = (a, b, msg) => {
    #|    if (!Object.is(a, b)) throw new Error(msg || `AssertionError: ${JSON.stringify(a)} !== ${JSON.stringify(b)}`);
    #|  };
    #|  assertFn.equal = assertFn.strictEqual;
    #|  assertFn.notStrictEqual = (a, b, msg) => {
    #|    if (Object.is(a, b)) throw new Error(msg || `AssertionError: expected values to differ (${JSON.stringify(a)})`);
    #|  };
    #|  assertFn.notEqual = assertFn.notStrictEqual;
    #|  assertFn.deepStrictEqual = (a, b, msg) => {
    #|    if (!deepEqualImpl(a, b)) throw new Error(msg || `AssertionError: deepStrictEqual failed`);
    #|  };
    #|  assertFn.deepEqual = assertFn.deepStrictEqual;
    #|  assertFn.match = (str, re, msg) => {
    #|    if (!re.test(String(str))) throw new Error(msg || `AssertionError: ${str} did not match ${re}`);
    #|  };
    #|  assertFn.doesNotMatch = (str, re, msg) => {
    #|    if (re.test(String(str))) throw new Error(msg || `AssertionError: ${str} unexpectedly matched ${re}`);
    #|  };
    #|  assertFn.ifError = (err) => { if (err !== null && err !== undefined) throw err; };
    #|  assertFn.fail = (msg) => { throw new Error(msg || 'AssertionError: fail'); };
    #|  assertFn.throws = (fn, msg) => {
    #|    let threw = false;
    #|    try { fn(); } catch { threw = true; }
    #|    if (!threw) throw new Error(msg || 'AssertionError: missing expected exception');
    #|  };
    #|  assertFn.strict = assertFn;
    #|  const assertMod = assertFn;
    #|
    #|  const promisifyCustom = Symbol.for('nodejs.util.promisify.custom');
    #|  const inspectCustom = Symbol.for('nodejs.util.inspect.custom');
    #|  function utilInspect(v) { return formatArg(v); }
    #|  utilInspect.custom = inspectCustom;
    #|  function utilPromisify(fn) {
    #|    if (fn && typeof fn[promisifyCustom] === 'function') return fn[promisifyCustom];
    #|    return (...args) => new Promise((res, rej) => fn(...args, (e, v) => (e ? rej(e) : res(v))));
    #|  }
    #|  utilPromisify.custom = promisifyCustom;
    #|  const utilMod = {
    #|    format: (...a) => a.map(formatArg).join(' '),
    #|    inspect: utilInspect,
    #|    promisify: utilPromisify,
    #|    callbackify: (fn) => (...args) => {
    #|      const cb = args.pop();
    #|      Promise.resolve().then(() => fn(...args)).then((v) => cb(null, v), (e) => cb(e));
    #|    },
    #|    inherits: (ctor, superCtor) => {
    #|      if (ctor && superCtor) {
    #|        ctor.super_ = superCtor;
    #|        Object.setPrototypeOf(ctor.prototype, superCtor.prototype);
    #|      }
    #|    },
    #|    deprecate: (fn) => fn,
    #|    debuglog: () => () => {},
    #|    TextEncoder: globalThis.TextEncoder,
    #|    TextDecoder: globalThis.TextDecoder,
    #|    isArray: Array.isArray,
    #|    isBuffer: BufferImpl.isBuffer,
    #|    isDate: (v) => v instanceof Date,
    #|    isError: (v) => v instanceof Error,
    #|    isFunction: (v) => typeof v === 'function',
    #|    isNull: (v) => v === null,
    #|    isNullOrUndefined: (v) => v === null || v === undefined,
    #|    isObject: (v) => typeof v === 'object' && v !== null,
    #|    isRegExp: (v) => v instanceof RegExp,
    #|    isString: (v) => typeof v === 'string',
    #|    isUndefined: (v) => v === undefined,
    #|    types: {
    #|      isUint8Array: (v) => v instanceof Uint8Array,
    #|      isDate: (v) => v instanceof Date,
    #|      isRegExp: (v) => v instanceof RegExp,
    #|      isPromise: (v) => v instanceof Promise,
    #|      isArrayBuffer: (v) => v instanceof ArrayBuffer,
    #|      isMap: (v) => v instanceof Map,
    #|      isSet: (v) => v instanceof Set,
    #|      isNativeError: (v) => v instanceof Error,
    #|    },
    #|  };
    #|  const timersPromisesMod = {
    #|    setTimeout: (ms = 0, val) => new Promise((res) => setTimeout(() => res(val), ms)),
    #|    setImmediate: (val) => new Promise((res) => setImmediate(() => res(val))),
    #|  };
    #|  const timersMod = {
    #|    setTimeout: globalThis.setTimeout,
    #|    clearTimeout: globalThis.clearTimeout,
    #|    setInterval: globalThis.setInterval,
    #|    clearInterval: globalThis.clearInterval,
    #|    setImmediate: globalThis.setImmediate,
    #|    clearImmediate: globalThis.clearImmediate,
    #|    promises: timersPromisesMod,
    #|  };
    #|  class StringDecoder {
    #|    constructor(enc = 'utf8') { this.encoding = String(enc || 'utf8').toLowerCase(); }
    #|    write(buf) { return BufferImpl.isBuffer(buf) ? buf.toString(this.encoding) : BufferImpl.from(buf).toString(this.encoding); }
    #|    end(buf) { return buf !== undefined ? this.write(buf) : ''; }
    #|  }
    #|  const stringDecoderMod = { StringDecoder };
  core + "\n" + heme_main_node_builtins_io_js()
}

///|
fn run_heme_main_backend(
  rt : @electron_v2.ElectronV2Runtime,
  app_dir : String,
  manifest : @electron_v2.AppManifest,
  user_data_dir : String,
  exec_path : String,
  packaged : Bool,
  app_args : Array[String],
  test_driver : String,
) -> Int {
  let effective_app_dir = if app_dir == "" { "/@emoon-vfs" } else { app_dir }
  let resources_path = if app_dir == "" { "/@emoon-vfs" } else { parent_directory(app_dir) }
  let vfs_mount = if app_dir == "" { Some(rt.vfs) } else { None }
  let profile = @heme_renderer.startup_profile_enabled()
  let t_main0 = if profile { @heme_renderer.startup_profile_now_ms() } else { 0UL }
  let main_realm = match @heme_renderer.create_heme_renderer_realm() {
    Ok(r) => r
    Err(e) => {
      println("emoon: failed to create heme main realm: " + e)
      return 1
    }
  }
  if profile {
    let dt = @heme_renderer.startup_profile_now_ms() - t_main0
    @heme_renderer.startup_profile_log("main.realm_create", "ms=" + dt.to_string())
  }
  println("emoon: main_backend backend=heme libnode=false v8_main_contexts=0")

  let next_doc_token : Ref[UInt64] = { val: 1UL }
  let current_doc_token : Ref[UInt64] = { val: 0UL }
  let current_load_window : Ref[Int] = { val: 0 }
  let next_req_id : Ref[UInt64] = { val: 1UL }
  let pending_invokes : Array[(Int, UInt64, UInt64, String, String)] = []
  let pending_replies : Array[String] = []
  let pending_notifications : Array[String] = []
  let main_next_timer_due : Ref[UInt64?] = { val: None }
  let pending_closes : Array[UInt64] = []
  let pending_menu_quits : Array[UInt64] = []
  let exit_code : Ref[Int?] = { val: None }

  let layouts = IpcLayouts::new(
    fn(id, document) {
      if rt.windows.get(id) is Some(win) && win.ipc_document_token() == document {
        ignore(sync_renderer_dom(rt, id))
      }
    },
    stage=fn(id, document) { ipc_stage_document(rt, id, document) },
    service=fn() {
      pump_ui(rt)
      ipc_pump(rt)
    },
  )

  active_host_main_transport.val = Some({
    current_document: fn() { current_doc_token.val },
    stage_invoke: fn(doc, channel, args) {
      if doc == 0UL || current_load_window.val <= 0 {
        return 0UL
      }
      let req = next_req_id.val
      next_req_id.val = req + 1UL
      pending_invokes.push((current_load_window.val, doc, req, channel, args))
      req
    },
    stage_live_invoke: fn(window, doc, channel, args) {
      if doc == 0UL || window <= 0 {
        return 0UL
      }
      let req = next_req_id.val
      next_req_id.val = req + 1UL
      pending_invokes.push((window, doc, req, channel, args))
      req
    },
    send_sync: fn(window, req_json) {
      match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
        Array([String(channel), String(args_json)]) => {
          let call = "__emoonMainDeliverSendSync(" +
            window.to_string() + "," +
            Json::string(channel).stringify() + "," +
            Json::string(args_json).stringify() + ")"
          match (main_realm.eval_json)(call, "<main-ipc-sync>") {
            Some(json_str) =>
              match (try { @json.parse(json_str) } catch { _ => Json::null() }) {
                String(s) => s
                _ => "undefined"
              }
            None => "undefined"
          }
        }
        _ => "undefined"
      }
    },
    post_window_close: fn(id) {
      pending_closes.push(id)
      true
    },
    post_menu_quit: fn(id) {
      pending_menu_quits.push(id)
      1
    },
  })
  defer {
    active_host_main_transport.val = None
    (main_realm.dispose)()
  }

  let t_host0 = if profile { @heme_renderer.startup_profile_now_ms() } else { 0UL }
  ignore((main_realm.install_host_function)("__emoonMainWindowCall", fn(req_json) {
    layouts.flush()
    let parsed = try { @json.parse(req_json) } catch { _ => Json::null() }
    let (is_load, load_win_id) = match parsed {
      Array([String("loadFile" | "loadURL"), Number(n, ..), ..]) =>
        (true, n.to_int())
      _ => (false, 0)
    }
    let doc = if is_load {
      let d = next_doc_token.val
      next_doc_token.val = d + 1UL
      current_doc_token.val = d
      current_load_window.val = load_win_id
      d
    } else {
      0UL
    }
    let rc = dispatch_window(rt, req_json, testing=test_driver != "")
    let reply = if test_driver != "" {
      let r = last_test_reply.val
      last_test_reply.val = ""
      r
    } else {
      ""
    }
    if is_load {
      current_doc_token.val = 0UL
      current_load_window.val = 0
    }
    Json::object(
      Map([
        ("rc", Json::number(rc.to_double())),
        ("doc", Json::string(doc.to_string())),
        ("reply", Json::string(reply)),
      ]),
    ).stringify()
  }))

  install_heme_os_host_functions(main_realm, exit_code, false, vfs=vfs_mount)
  if test_driver != "" {
    ignore(@host_ffi.fd_set_nonblock(3))
    ignore((main_realm.install_host_function)("__emoonMainFdRead", fn(fd_str) {
      @host_ffi.fd_read_nonblock(parse_int_decimal(fd_str))
    }))
    ignore((main_realm.install_host_function)("__emoonMainFdWrite", fn(req_json) {
      match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
        Array([Number(fd_n, ..), String(text)]) =>
          if @host_ffi.fd_write_all(fd_n.to_int(), text) { "true" } else { "false" }
        _ => "false"
      }
    }))
    ignore((main_realm.install_host_function)("__emoonMainFdClose", fn(fd_str) {
      if @host_ffi.fd_close(parse_int_decimal(fd_str)) { "true" } else { "false" }
    }))
  }
  ignore((main_realm.install_host_function)("__emoonMainPushReply", fn(entry_json) {
    pending_replies.push(entry_json)
    ""
  }))
  ignore((main_realm.install_host_function)("__emoonMainPushNotify", fn(entry_json) {
    pending_notifications.push(entry_json)
    ""
  }))
  ignore((main_realm.install_host_function)("__emoonMainTimerWake", fn(due_str) {
    if due_str == "" {
      main_next_timer_due.val = None
    } else {
      main_next_timer_due.val = Some(parse_u64_decimal(due_str))
    }
    ""
  }))
  if profile {
    let dt = @heme_renderer.startup_profile_now_ms() - t_host0
    @heme_renderer.startup_profile_log("main.host_register", "ms=" + dt.to_string())
  }

  let t_boot0 = if profile { @heme_renderer.startup_profile_now_ms() } else { 0UL }
  match (main_realm.eval_script)(heme_main_bootstrap_js(), "<heme-main-bootstrap>") {
    Ok(_) => ()
    Err(e) => {
      println("emoon: heme main bootstrap error: " + e)
      return 1
    }
  }
  if profile {
    let dt = @heme_renderer.startup_profile_now_ms() - t_boot0
    @heme_renderer.startup_profile_log("main.bootstrap_eval", "ms=" + dt.to_string())
  }

  let t_fac0 = if profile { @heme_renderer.startup_profile_now_ms() } else { 0UL }
  let electron_factory_src = prepare_electron_factory_js(
    @electron_v2.electron_virtual_module_js(),
  )
  match (main_realm.eval_script)(electron_factory_src, "<electron-virtual-module>") {
    Ok(_) => ()
    Err(e) => {
      println("emoon: heme electron module error: " + e)
      return 1
    }
  }
  if profile {
    let dt = @heme_renderer.startup_profile_now_ms() - t_fac0
    @heme_renderer.startup_profile_log("main.electron_factory_eval", "ms=" + dt.to_string())
  }

  let cfg_json = Json::object(
    Map([
      ("appDir", Json::string(effective_app_dir)),
      ("entry", Json::string(manifest.main_entry)),
      ("appName", Json::string(manifest.name)),
      ("appVersion", Json::string(manifest.version)),
      ("userDataDir", Json::string(user_data_dir)),
      ("resourcesPath", Json::string(resources_path)),
      ("execPath", Json::string(exec_path)),
      ("isPackaged", Json::boolean(packaged)),
      ("appArgs", Json::array(app_args.map(fn(a) { Json::string(a) }))),
      ("testDriver", Json::string(test_driver)),
    ]),
  ).stringify()

  let t_entry0 = if profile { @heme_renderer.startup_profile_now_ms() } else { 0UL }
  let boot_call = "__emoonMainBoot(" + Json::string(cfg_json).stringify() + ")"
  match (main_realm.eval_script)(boot_call, manifest.main_entry) {
    Ok(_) => ()
    Err(e) => {
      @host_ffi.stderr_write("emoon: heme main entry error: " + e + "\n")
      return 1
    }
  }
  ignore((main_realm.drain_microtasks)())
  if profile {
    let dt = @heme_renderer.startup_profile_now_ms() - t_entry0
    @heme_renderer.startup_profile_log("main.entry_eval", "ms=" + dt.to_string())
  }

  while exit_code.val is None {
    let mut did_work = false

    if test_driver != "" &&
      (main_realm.eval_json)("__emoonMainPollFds()", "<main-fds>") == Some("true") {
      did_work = true
      ignore((main_realm.drain_microtasks)())
    }

    let main_timer_due = match main_next_timer_due.val {
      Some(due) => due == 0UL || @host_ffi.now_ms() >= due
      None => false
    }
    if main_timer_due &&
      (main_realm.eval_json)("__emoonMainRunTimers()", "<main-timers>") == Some("true") {
      did_work = true
      ignore((main_realm.drain_microtasks)())
    }

    if !pending_invokes.is_empty() {
      did_work = true
      let batch = pending_invokes.copy()
      pending_invokes.clear()
      for item in batch {
        let (win_id, doc, req_id, channel, args) = item
        let call = "__emoonMainDeliverInvoke(" +
          win_id.to_string() + "," +
          Json::string(doc.to_string()).stringify() + "," +
          Json::string(req_id.to_string()).stringify() + "," +
          Json::string(channel).stringify() + "," +
          Json::string(args).stringify() + ")"
        ignore((main_realm.eval_script)(call, "<main-ipc-in>"))
      }
      ignore((main_realm.drain_microtasks)())
    }

    if !pending_closes.is_empty() {
      did_work = true
      let closes = pending_closes.copy()
      pending_closes.clear()
      for wid in closes {
        ignore((main_realm.eval_script)(
          "if (typeof __emoonCloseWindow === 'function') __emoonCloseWindow(" + wid.to_string() + ")",
          "<main-close>",
        ))
      }
      ignore((main_realm.drain_microtasks)())
    }

    if !pending_menu_quits.is_empty() {
      did_work = true
      let quits = pending_menu_quits.copy()
      pending_menu_quits.clear()
      for wid in quits {
        ignore((main_realm.eval_script)(
          "if (typeof __emoonMenuQuit === 'function') __emoonMenuQuit(" + wid.to_string() + ")",
          "<main-quit>",
        ))
      }
      ignore((main_realm.drain_microtasks)())
    }

    if !pending_replies.is_empty() {
      did_work = true
      let replies_batch = pending_replies.copy()
      pending_replies.clear()
      for raw_item in replies_batch {
        match (try { @json.parse(raw_item) } catch { _ => Json::null() }) {
          Array([Number(win_n, ..), String(doc_s), String(req_s), ok_j, String(payload)]) => {
            let win_i = win_n.to_int()
            let doc_u = parse_u64_decimal(doc_s)
            let req_u = parse_u64_decimal(req_s)
            let success = ok_j is True
            let reply : @host_ffi.InvokeReply = {
              window: win_i,
              document: doc_u,
              request: req_u,
              success,
              bytes: @utf8.encode(payload),
            }
            layouts.deliver(win_i, doc_u, fn() { ipc_handle_reply(rt, reply) })
          }
          _ => ()
        }
      }
    }

    if !pending_notifications.is_empty() {
      did_work = true
      let notify_batch = pending_notifications.copy()
      pending_notifications.clear()
      for raw_item in notify_batch {
        match (try { @json.parse(raw_item) } catch { _ => Json::null() }) {
          Array([Number(win_n, ..), String(doc_s), Number(send_n, ..), String(channel), String(args)]) => {
            let win_i = win_n.to_int()
            let doc_u = parse_u64_decimal(doc_s)
            let notif : @host_ffi.IpcNotification = {
              window: win_i,
              document: doc_u,
              send_id: send_n.to_int().to_uint64(),
              channel,
              args,
            }
            layouts.deliver(win_i, doc_u, fn() { ipc_handle_notification(rt, notif) })
          }
          _ => ()
        }
      }
    }

    layouts.pump()

    if exit_code.val is Some(_) {
      break
    }
    if rt.window_count() == 0 &&
      pending_invokes.is_empty() &&
      pending_replies.is_empty() &&
      pending_notifications.is_empty() {
      let has_work = (main_realm.eval_json)("__emoonMainHasWork()", "<main-has-work>")
      if has_work != Some("true") {
        break
      }
    }
    if !did_work &&
      pending_invokes.is_empty() &&
      pending_replies.is_empty() &&
      pending_notifications.is_empty() {
      let sleep_dur = match main_next_timer_due.val {
        Some(due) => {
          let now = @host_ffi.now_ms()
          if due <= now {
            0
          } else if due - now < 16UL {
            (due - now).to_int()
          } else {
            16
          }
        }
        None => 16
      }
      if sleep_dur > 0 {
        @host_ffi.sleep_ms(sleep_dur)
      }
    }
  }

  layouts.flush()
  exit_code.val.unwrap_or(0)
}
