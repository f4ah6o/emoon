///|
/// Pure MoonBit `f4ah6o/heme` Main process runtime host (E3).
///
/// Staged into `cmd/emoon/heme_main_host.mbt` by `scripts/build_emoon_heme.mjs
/// --standalone` so Main executes in a dedicated `heme` `@engine.Context`
/// completely separate from Preload and Renderer, with ZERO `libnode`, ZERO V8,
/// ZERO QuickJS, and ZERO external JS processes.

///|
fn parse_u64_decimal(s : String) -> UInt64 {
  let mut acc = 0UL
  for ch in s {
    if ch >= '0' && ch <= '9' {
      acc = acc * 10UL + (ch.to_int() - '0'.to_int()).to_uint64()
    }
  }
  acc
}

///|
fn parse_int_decimal(s : String) -> Int {
  let mut neg = false
  let mut acc = 0
  let mut idx = 0
  for ch in s {
    if idx == 0 && ch == '-' {
      neg = true
    } else if ch >= '0' && ch <= '9' {
      acc = acc * 10 + (ch.to_int() - '0'.to_int())
    }
    idx = idx + 1
  }
  if neg { -acc } else { acc }
}

///|
fn heme_main_bootstrap_js() -> String {
  let s =
    #|(() => {
    #|  const rawWindowCall = globalThis.__emoonMainWindowCall;
    #|  const rawFsRead = globalThis.__emoonMainFsRead;
    #|  const rawFsExists = globalThis.__emoonMainFsExists;
    #|  const rawFsIsDir = globalThis.__emoonMainFsIsDir;
    #|  const rawFsWrite = globalThis.__emoonMainFsWrite;
    #|  const rawFsReaddir = globalThis.__emoonMainFsReaddir;
    #|  const rawEnv = globalThis.__emoonMainEnv;
    #|  const rawNowMs = globalThis.__emoonMainNowMs;
    #|  const rawLog = globalThis.__emoonMainLog;
    #|  const rawExit = globalThis.__emoonMainExit;
    #|  delete globalThis.__emoonMainWindowCall;
    #|  delete globalThis.__emoonMainFsRead;
    #|  delete globalThis.__emoonMainFsExists;
    #|  delete globalThis.__emoonMainFsIsDir;
    #|  delete globalThis.__emoonMainFsWrite;
    #|  delete globalThis.__emoonMainFsReaddir;
    #|  delete globalThis.__emoonMainEnv;
    #|  delete globalThis.__emoonMainNowMs;
    #|  delete globalThis.__emoonMainLog;
    #|  delete globalThis.__emoonMainExit;
    #|
    #|  const nowMs = () => Number(rawNowMs(''));
    #|
    #|  function formatArg(v) {
    #|    if (typeof v === 'string') return v;
    #|    if (v instanceof Error) return v.stack || `${v.name}: ${v.message}`;
    #|    try { return JSON.stringify(v); } catch { return String(v); }
    #|  }
    #|  globalThis.console = {
    #|    log: (...a) => rawLog(JSON.stringify(['log', a.map(formatArg).join(' ')])),
    #|    info: (...a) => rawLog(JSON.stringify(['log', a.map(formatArg).join(' ')])),
    #|    warn: (...a) => rawLog(JSON.stringify(['err', a.map(formatArg).join(' ')])),
    #|    error: (...a) => rawLog(JSON.stringify(['err', a.map(formatArg).join(' ')])),
    #|    debug: (...a) => rawLog(JSON.stringify(['log', a.map(formatArg).join(' ')])),
    #|  };
    #|
    #|  // Timers backed by host monotonic clock.
    #|  let nextTimerId = 1;
    #|  const timers = new Map();
    #|  const immediates = [];
    #|  const cancelledImmediates = new Set();
    #|  let nextImmediateId = 1;
    #|  globalThis.setTimeout = (fn, delay = 0, ...args) => {
    #|    const id = nextTimerId++;
    #|    const ms = Math.max(0, Number(delay) || 0);
    #|    timers.set(id, { fn, args, due: nowMs() + ms, interval: 0, keepAlive: ms < 2147483000 });
    #|    return id;
    #|  };
    #|  globalThis.clearTimeout = (id) => { timers.delete(Number(id)); };
    #|  globalThis.setInterval = (fn, delay = 0, ...args) => {
    #|    const id = nextTimerId++;
    #|    const ms = Math.max(1, Number(delay) || 1);
    #|    timers.set(id, { fn, args, due: nowMs() + ms, interval: ms, keepAlive: ms < 2147483000 });
    #|    return id;
    #|  };
    #|  globalThis.clearInterval = (id) => { timers.delete(Number(id)); };
    #|  globalThis.setImmediate = (fn, ...args) => {
    #|    const id = nextImmediateId++;
    #|    immediates.push({ id, fn, args });
    #|    return id;
    #|  };
    #|  globalThis.clearImmediate = (id) => { cancelledImmediates.add(Number(id)); };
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
    #|    return ran;
    #|  };
    #|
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
    #|  };
    #|  pathMod.posix = pathMod;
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
    #|        return this._entries.map(([k, v]) => `${encodeURIComponent(k)}=${encodeURIComponent(v)}`).join('&');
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
    #|
    #|  function pathToFileURL(p) {
    #|    const abs = pathMod.resolve(p);
    #|    return new URL('file://' + encodeURI(abs).replace(/#/g, '%23').replace(/\?/g, '%3F'));
    #|  }
    #|  function fileURLToPath(u) {
    #|    const url = u instanceof URL ? u : new URL(String(u));
    #|    if (url.protocol !== 'file:') throw new TypeError('The URL must be of scheme file');
    #|    return decodeURIComponent(url.pathname);
    #|  }
    #|  const urlMod = { URL: globalThis.URL, URLSearchParams: globalThis.URLSearchParams, pathToFileURL, fileURLToPath };
    #|
    #|  class EventEmitter {
    #|    constructor() { this._events = new Map(); }
    #|    on(ev, fn) {
    #|      if (typeof fn !== 'function') return this;
    #|      let list = this._events.get(ev);
    #|      if (!list) { list = []; this._events.set(ev, list); }
    #|      list.push(fn);
    #|      return this;
    #|    }
    #|    addListener(ev, fn) { return this.on(ev, fn); }
    #|    once(ev, fn) {
    #|      if (typeof fn !== 'function') return this;
    #|      const wrapped = (...a) => { this.off(ev, wrapped); fn(...a); };
    #|      wrapped._orig = fn;
    #|      return this.on(ev, wrapped);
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
    #|  const eventsMod = { EventEmitter, default: EventEmitter };
    #|
    #|  const envProxy = new Proxy({}, {
    #|    get(_t, prop) {
    #|      if (typeof prop !== 'string') return undefined;
    #|      const raw = rawEnv(prop);
    #|      if (raw === 'null' || raw === '') return undefined;
    #|      try { return JSON.parse(raw); } catch { return undefined; }
    #|    },
    #|  });
    #|  const osMod = {
    #|    homedir: () => envProxy.HOME || '/tmp',
    #|    tmpdir: () => envProxy.TMPDIR || '/tmp',
    #|    platform: () => 'linux',
    #|    arch: () => 'x64',
    #|    EOL: '\n',
    #|  };
    #|  const fsMod = {
    #|    existsSync: (p) => rawFsExists(String(p)) === 'true',
    #|    readFileSync: (p, _enc) => {
    #|      const r = JSON.parse(rawFsRead(String(p)));
    #|      if (!r.ok) throw Error(`ENOENT: no such file: ${p}`);
    #|      return r.data;
    #|    },
    #|    writeFileSync: (p, data) => {
    #|      const r = JSON.parse(rawFsWrite(JSON.stringify([String(p), String(data)])));
    #|      if (!r.ok) throw Error(`EIO: write failed: ${p}`);
    #|    },
    #|    readdirSync: (p) => {
    #|      const r = JSON.parse(rawFsReaddir(String(p)));
    #|      if (!r.ok) throw Error(`ENOENT: readdir failed: ${p}`);
    #|      return r.items;
    #|    },
    #|    statSync: (p) => {
    #|      if (rawFsExists(String(p)) !== 'true') throw Error(`ENOENT: ${p}`);
    #|      const isDir = rawFsIsDir(String(p)) === 'true';
    #|      return { isDirectory: () => isDir, isFile: () => !isDir };
    #|    },
    #|  };
    #|  const childProcessMod = {
    #|    execFile() {
    #|      const err = new Error('emoon: child_process.execFile is unavailable in heme standalone mode');
    #|      err.code = 'EMOON_UNIMPLEMENTED_API';
    #|      throw err;
    #|    },
    #|  };
    #|  class Readable extends EventEmitter {}
    #|  const streamMod = { Readable };
    #|
    #|  const activeDocs = new Map();
    #|  const latestDocByWindow = new Map();
    #|  const replyOutbox = [];
    #|  const notifyOutbox = [];
    #|
    #|  globalThis.__emoonMainDeliverInvoke = (winId, docStr, reqIdStr, channel, argsJson) => {
    #|    const key = `${winId}:${docStr}`;
    #|    const enqueue = activeDocs.get(key);
    #|    if (typeof enqueue !== 'function') {
    #|      replyOutbox.push([winId, docStr, reqIdStr, false, '']);
    #|      return false;
    #|    }
    #|    let p;
    #|    try {
    #|      p = enqueue(channel, argsJson, BigInt(docStr), BigInt(reqIdStr));
    #|    } catch {
    #|      replyOutbox.push([winId, docStr, reqIdStr, false, '']);
    #|      return false;
    #|    }
    #|    Promise.resolve(p).then(
    #|      (replyJson) => {
    #|        replyOutbox.push([winId, docStr, reqIdStr, true, String(replyJson)]);
    #|      },
    #|      () => {
    #|        replyOutbox.push([winId, docStr, reqIdStr, false, '']);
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
    #|    if (immediates.length > 0 || replyOutbox.length > 0 || notifyOutbox.length > 0) return true;
    #|    for (const entry of timers.values()) {
    #|      if (entry.keepAlive) return true;
    #|    }
    #|    return false;
    #|  };
    #|
    #|  function transformEsmToCjs(src) {
    #|    if (!/^[ \t]*(import|export)\s/m.test(src)) return src;
    #|    let out = src;
    #|    out = out.replace(/^[ \t]*import\s*\{([^}]+)\}\s*from\s*['"]([^'"]+)['"][ \t]*;?[ \t]*$/gm, (_m, names, spec) => {
    #|      const mapped = names.replace(/\s+as\s+/g, ': ');
    #|      return `const {${mapped}} = require(${JSON.stringify(spec)});`;
    #|    });
    #|    out = out.replace(/^[ \t]*import\s+\*\s+as\s+([A-Za-z_$][\w$]*)\s+from\s*['"]([^'"]+)['"][ \t]*;?[ \t]*$/gm, (_m, id, spec) => {
    #|      return `const ${id} = require(${JSON.stringify(spec)});`;
    #|    });
    #|    out = out.replace(/^[ \t]*import\s+([A-Za-z_$][\w$]*)\s+from\s*['"]([^'"]+)['"][ \t]*;?[ \t]*$/gm, (_m, id, spec) => {
    #|      return `const ${id} = (() => { const m = require(${JSON.stringify(spec)}); return m && m.__esModule && 'default' in m ? m.default : m; })();`;
    #|    });
    #|    out = out.replace(/^[ \t]*import\s+['"]([^'"]+)['"][ \t]*;?[ \t]*$/gm, (_m, spec) => {
    #|      return `require(${JSON.stringify(spec)});`;
    #|    });
    #|    out = out.replace(/^[ \t]*export\s+default\s+/gm, 'module.exports = ');
    #|    out = out.replace(/^[ \t]*export\s+(const|let|var|function|async\s+function|class)\s+([A-Za-z_$][\w$]*)/gm, '$1 $2');
    #|    return out;
    #|  }
    #|
    #|  globalThis.__emoonMainBoot = (cfgJson) => {
    #|    const cfg = JSON.parse(String(cfgJson));
    #|    const appRoot = pathMod.resolve(cfg.appDir);
    #|    globalThis.process = {
    #|      platform: 'linux',
    #|      arch: 'x64',
    #|      type: 'browser',
    #|      defaultApp: !cfg.isPackaged,
    #|      mas: false,
    #|      windowsStore: false,
    #|      execPath: cfg.execPath,
    #|      resourcesPath: cfg.resourcesPath,
    #|      argv: [cfg.execPath, ...(cfg.isPackaged ? [] : [appRoot]), ...(cfg.appArgs || [])],
    #|      env: envProxy,
    #|      exitCode: 0,
    #|      versions: Object.freeze({
    #|        electron: '40.0.0',
    #|        chrome: '134.0.0.0',
    #|        node: '26.15.0',
    #|        heme: '0.1.0',
    #|      }),
    #|      cwd: () => appRoot,
    #|      nextTick: (fn, ...a) => Promise.resolve().then(() => fn(...a)),
    #|      exit: (code) => {
    #|        const c = code === undefined ? (Number(globalThis.process.exitCode) || 0) : (Number(code) || 0);
    #|        rawExit(String(c));
    #|      },
    #|    };
    #|
    #|    const httpStub = {
    #|      request() {
    #|        const err = new Error('emoon: node:http.request is unavailable in heme standalone mode');
    #|        err.code = 'EMOON_UNIMPLEMENTED_API';
    #|        throw err;
    #|      },
    #|    };
    #|    const cryptoStub = {
    #|      randomBytes() {
    #|        const err = new Error('emoon: node:crypto.randomBytes is unavailable in heme standalone mode');
    #|        err.code = 'EMOON_UNIMPLEMENTED_API';
    #|        throw err;
    #|      },
    #|      createHash() {
    #|        const err = new Error('emoon: node:crypto.createHash is unavailable in heme standalone mode');
    #|        err.code = 'EMOON_UNIMPLEMENTED_API';
    #|        throw err;
    #|      },
    #|    };
    #|    const factoryFn = globalThis.__emoonCreateElectronModule;
    #|    delete globalThis.__emoonCreateElectronModule;
    #|    const createElectronModule = factoryFn(
    #|      httpStub,
    #|      cryptoStub,
    #|      childProcessMod.execFile,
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
    #|    const electronApi = createElectronModule({
    #|      appName: cfg.appName,
    #|      appVersion: cfg.appVersion,
    #|      userDataDir: cfg.userDataDir,
    #|      resourcesPath: cfg.resourcesPath,
    #|      allowRegisteredHandlers: true,
    #|      isPackaged: cfg.isPackaged,
    #|      appPath: appRoot,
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
    #|        notifyOutbox.push([windowId, docStr, sendId, channel, argsJson]);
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
    #|          activeDocs.set(`${id}:${resp.doc}`, enqueue);
    #|          latestDocByWindow.set(id, String(resp.doc));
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
    #|          activeDocs.set(`${id}:${resp.doc}`, enqueue);
    #|          latestDocByWindow.set(id, String(resp.doc));
    #|          return;
    #|        }
    #|        throw Error(`loadURL failed (${resp.rc})`);
    #|      },
    #|    });
    #|
    #|    globalThis.__emoonCloseWindow = (id) => {
    #|      const win = electronApi.BrowserWindow.getAllWindows().find(w => w.id === id);
    #|      if (win && !win.isDestroyed()) win.close();
    #|    };
    #|    globalThis.__emoonMenuQuit = (id) => {
    #|      if (!electronApi.BrowserWindow.getAllWindows().some(w => w.id === id && !w.isDestroyed())) return;
    #|      electronApi.app.quit();
    #|    };
    #|
    #|    const builtins = {
    #|      electron: electronApi,
    #|      path: pathMod, 'node:path': pathMod,
    #|      os: osMod, 'node:os': osMod,
    #|      fs: fsMod, 'node:fs': fsMod,
    #|      url: urlMod, 'node:url': urlMod,
    #|      events: eventsMod, 'node:events': eventsMod,
    #|      stream: streamMod, 'node:stream': streamMod,
    #|      child_process: childProcessMod, 'node:child_process': childProcessMod,
    #|      process: globalThis.process, 'node:process': globalThis.process,
    #|    };
    #|    const moduleCache = new Map();
    #|    function resolveFile(baseDir, spec) {
    #|      const candBase = spec.startsWith('/') ? spec : pathMod.resolve(baseDir, spec);
    #|      const tries = [candBase, candBase + '.js', candBase + '.cjs', candBase + '.mjs', candBase + '.json', pathMod.join(candBase, 'index.js')];
    #|      for (const p of tries) {
    #|        if (fsMod.existsSync(p) && rawFsIsDir(p) !== 'true') return p;
    #|      }
    #|      throw Error(`Cannot find module '${spec}' from '${baseDir}'`);
    #|    }
    #|    function loadModule(absPath) {
    #|      if (moduleCache.has(absPath)) return moduleCache.get(absPath).exports;
    #|      const mod = { exports: {}, filename: absPath, id: absPath, loaded: false };
    #|      moduleCache.set(absPath, mod);
    #|      const src = fsMod.readFileSync(absPath, 'utf8');
    #|      if (absPath.endsWith('.json')) {
    #|        mod.exports = JSON.parse(src);
    #|        mod.loaded = true;
    #|        return mod.exports;
    #|      }
    #|      const dir = pathMod.dirname(absPath);
    #|      const localReq = (spec) => {
    #|        if (Object.prototype.hasOwnProperty.call(builtins, spec)) return builtins[spec];
    #|        return loadModule(resolveFile(dir, spec));
    #|      };
    #|      const code = transformEsmToCjs(src);
    #|      const fn = new Function('exports', 'require', 'module', '__filename', '__dirname', code);
    #|      fn(mod.exports, localReq, mod, absPath, dir);
    #|      mod.loaded = true;
    #|      return mod.exports;
    #|    }
    #|
    #|    const entryPath = pathMod.resolve(appRoot, cfg.entry);
    #|    loadModule(entryPath);
    #|    return true;
    #|  };
    #|  return true;
    #|})()
  s
}

///|
fn prepare_electron_factory_js(raw : String) -> String {
  let buf = StringBuilder::new()
  buf.write_string(
    "globalThis.__emoonCreateElectronModule = function(http, crypto, execFile, EventEmitter, Readable, homedir, tmpdir, dirname, isAbsolute, join, resolve, fileURLToPath, pathToFileURL) {\n",
  )
  for line_view in raw.split("\n") {
    let line = line_view.to_owned()
    if line.trim().to_owned().has_prefix("import ") {
      continue
    }
    if line.contains("export function createElectronModule") {
      buf.write_string(
        line.replace_all(
          old="export function createElectronModule",
          new="function createElectronModule",
        ),
      )
    } else {
      buf.write_string(line)
    }
    buf.write_string("\n")
  }
  buf.write_string("return createElectronModule;\n};\n")
  buf.to_string()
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
) -> Int? {
  if app_dir == "" {
    println("emoon: heme standalone mode requires --app-dir")
    return Some(1)
  }
  let profile = @heme_renderer.startup_profile_enabled()
  let t_main0 = if profile { @heme_renderer.startup_profile_now_ms() } else { 0UL }
  let main_realm = match @heme_renderer.create_heme_renderer_realm() {
    Ok(r) => r
    Err(e) => {
      println("emoon: failed to create heme main realm: " + e)
      return Some(1)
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
    if is_load {
      current_doc_token.val = 0UL
      current_load_window.val = 0
    }
    Json::object(
      Map([
        ("rc", Json::number(rc.to_double())),
        ("doc", Json::string(doc.to_string())),
      ]),
    ).stringify()
  }))

  ignore((main_realm.install_host_function)("__emoonMainFsRead", fn(path) {
    try {
      let data = @fs.read_file_to_string(path)
      Json::object(Map([("ok", Json::boolean(true)), ("data", Json::string(data))])).stringify()
    } catch {
      _ => "{\"ok\":false}"
    }
  }))
  ignore((main_realm.install_host_function)("__emoonMainFsExists", fn(path) {
    if @fs.path_exists(path) { "true" } else { "false" }
  }))
  ignore((main_realm.install_host_function)("__emoonMainFsIsDir", fn(path) {
    try {
      if @fs.is_dir(path) { "true" } else { "false" }
    } catch {
      _ => "false"
    }
  }))
  ignore((main_realm.install_host_function)("__emoonMainFsWrite", fn(req_json) {
    match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
      Array([String(path), String(data)]) =>
        try {
          @fs.write_string_to_file(path, data)
          "{\"ok\":true}"
        } catch {
          _ => "{\"ok\":false}"
        }
      _ => "{\"ok\":false}"
    }
  }))
  ignore((main_realm.install_host_function)("__emoonMainFsReaddir", fn(path) {
    try {
      let items = @fs.read_dir(path)
      Json::object(
        Map([
          ("ok", Json::boolean(true)),
          ("items", Json::array(items.map(fn(s) { Json::string(s) }))),
        ]),
      ).stringify()
    } catch {
      _ => "{\"ok\":false}"
    }
  }))
  ignore((main_realm.install_host_function)("__emoonMainEnv", fn(name) {
    match @env.get_env_var(name) {
      Some(v) => Json::string(v).stringify()
      None => "null"
    }
  }))
  ignore((main_realm.install_host_function)("__emoonMainNowMs", fn(_unused) {
    @libnode_ffi.now_ms().to_string()
  }))
  ignore((main_realm.install_host_function)("__emoonMainLog", fn(req_json) {
    match (try { @json.parse(req_json) } catch { _ => Json::null() }) {
      Array([String("err"), String(msg)]) => {
        write_layout_line(@utf8.encode(msg))
      }
      Array([_, String(msg)]) => println(msg)
      _ => ()
    }
    ""
  }))
  ignore((main_realm.install_host_function)("__emoonMainExit", fn(code_str) {
    exit_code.val = Some(parse_int_decimal(code_str))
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
      return Some(1)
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
      return Some(1)
    }
  }
  if profile {
    let dt = @heme_renderer.startup_profile_now_ms() - t_fac0
    @heme_renderer.startup_profile_log("main.electron_factory_eval", "ms=" + dt.to_string())
  }

  let cfg_json = Json::object(
    Map([
      ("appDir", Json::string(app_dir)),
      ("entry", Json::string(manifest.main_entry)),
      ("appName", Json::string(manifest.name)),
      ("appVersion", Json::string(manifest.version)),
      ("userDataDir", Json::string(user_data_dir)),
      ("resourcesPath", Json::string(parent_directory(app_dir))),
      ("execPath", Json::string(exec_path)),
      ("isPackaged", Json::boolean(packaged)),
      ("appArgs", Json::array(app_args.map(fn(a) { Json::string(a) }))),
    ]),
  ).stringify()

  let t_entry0 = if profile { @heme_renderer.startup_profile_now_ms() } else { 0UL }
  let boot_call = "__emoonMainBoot(" + Json::string(cfg_json).stringify() + ")"
  match (main_realm.eval_script)(boot_call, manifest.main_entry) {
    Ok(_) => ()
    Err(e) => {
      println("emoon: heme main entry error: " + e)
      return Some(1)
    }
  }
  ignore((main_realm.drain_microtasks)())
  if profile {
    let dt = @heme_renderer.startup_profile_now_ms() - t_entry0
    @heme_renderer.startup_profile_log("main.entry_eval", "ms=" + dt.to_string())
  }

  while exit_code.val is None {
    let mut did_work = false

    if (main_realm.eval_json)("__emoonMainRunTimers()", "<main-timers>") == Some("true") {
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

    match (main_realm.eval_json)("__emoonMainTakeReplies()", "<main-take-replies>") {
      Some(json) if json != "[]" =>
        match (try { @json.parse(json) } catch { _ => Json::null() }) {
          Array(items) if !items.is_empty() => {
            did_work = true
            for item in items {
              match item {
                Array([Number(win_n, ..), String(doc_s), String(req_s), ok_j, String(payload)]) => {
                  let win_i = win_n.to_int()
                  let doc_u = parse_u64_decimal(doc_s)
                  let req_u = parse_u64_decimal(req_s)
                  let success = ok_j is True
                  let reply : @libnode_ffi.InvokeReply = {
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
          _ => ()
        }
      _ => ()
    }

    match (main_realm.eval_json)("__emoonMainTakeNotifications()", "<main-take-notify>") {
      Some(json) if json != "[]" =>
        match (try { @json.parse(json) } catch { _ => Json::null() }) {
          Array(items) if !items.is_empty() => {
            did_work = true
            for item in items {
              match item {
                Array([Number(win_n, ..), String(doc_s), Number(send_n, ..), String(channel), String(args)]) => {
                  let win_i = win_n.to_int()
                  let doc_u = parse_u64_decimal(doc_s)
                  let notif : @libnode_ffi.IpcNotification = {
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
          _ => ()
        }
      _ => ()
    }

    layouts.pump()

    if exit_code.val is Some(_) {
      break
    }
    let has_work = (main_realm.eval_json)("__emoonMainHasWork()", "<main-has-work>")
    if rt.window_count() == 0 && pending_invokes.is_empty() && has_work != Some("true") {
      break
    }
    if !did_work {
      @libnode_ffi.sleep_ms(4)
    }
  }

  layouts.flush()
  Some(exit_code.val.unwrap_or(0))
}
