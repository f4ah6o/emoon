///|
/// I/O, networking, stream, and utility Node.js built-in modules for the
/// `f4ah6o/heme` Main & CLI runtime, plus `createBaseBuiltins`.

///|
fn heme_main_node_builtins_io_js() -> String {
  #|  class Stream extends EventEmitter {
  #|    pipe(dest, opts) {
  #|      this.on('data', (chunk) => { if (dest && typeof dest.write === 'function') dest.write(chunk); });
  #|      if (!opts || opts.end !== false) {
  #|        this.on('end', () => { if (dest && typeof dest.end === 'function') dest.end(); });
  #|      }
  #|      return dest;
  #|    }
  #|  }
  #|  class Readable extends Stream {
  #|    constructor(opts = {}) { super(); this._encoding = null; this.readable = true; if (opts && typeof opts.read === 'function') this._read = opts.read; }
  #|    setEncoding(enc) { this._encoding = enc; return this; }
  #|    push(chunk) {
  #|      if (chunk === null) { this.emit('end'); return false; }
  #|      const out = this._encoding && BufferImpl.isBuffer(chunk) ? chunk.toString(this._encoding) : chunk;
  #|      this.emit('data', out);
  #|      return true;
  #|    }
  #|    pause() { return this; }
  #|    resume() { return this; }
  #|    destroy(err) { if (err) this.emit('error', err); this.emit('close'); return this; }
  #|    static from(iterable) {
  #|      const r = new Readable();
  #|      setTimeout(() => {
  #|        try {
  #|          for (const item of iterable) r.push(item);
  #|          r.push(null);
  #|        } catch (e) { r.destroy(e); }
  #|      }, 0);
  #|      return r;
  #|    }
  #|    static fromWeb(webStream) {
  #|      const r = new Readable();
  #|      r.readableEnded = false;
  #|      if (!webStream || typeof webStream.getReader !== 'function') {
  #|        setTimeout(() => { r.readableEnded = true; r.push(null); r.emit('close'); }, 0);
  #|        return r;
  #|      }
  #|      const reader = webStream.getReader();
  #|      let closed = false;
  #|      const origDestroy = r.destroy.bind(r);
  #|      r.destroy = (err) => {
  #|        closed = true;
  #|        if (typeof reader.cancel === 'function') {
  #|          try { Promise.resolve(reader.cancel()).catch(() => {}); } catch {}
  #|        }
  #|        return origDestroy(err);
  #|      };
  #|      const pump = () => {
  #|        if (closed) return;
  #|        Promise.resolve(reader.read()).then(
  #|          (step) => {
  #|            if (closed) return;
  #|            if (!step || step.done) {
  #|              r.readableEnded = true;
  #|              r.push(null);
  #|              r.emit('close');
  #|              return;
  #|            }
  #|            const val = step.value;
  #|            const buf = BufferImpl.isBuffer(val)
  #|              ? val
  #|              : (val instanceof Uint8Array ? BufferImpl.from(val) : BufferImpl.from(String(val)));
  #|            r.push(buf);
  #|            pump();
  #|          },
  #|          (err) => {
  #|            if (!closed) r.destroy(err);
  #|          },
  #|        );
  #|      };
  #|      setTimeout(pump, 0);
  #|      return r;
  #|    }
  #|  }
  #|  fsMod.ReadStream = Readable;
  #|  Object.defineProperty(fsMod, 'WriteStream', {
  #|    configurable: true,
  #|    enumerable: true,
  #|    get() { return loadExtraBuiltins().stream.Writable; },
  #|  });
  #|  fsMod.mkdtempSync = (prefix) => {
  #|    const dir = String(prefix || '/tmp/emoon-') + cryptoMod.randomBytes(6).toString('hex');
  #|    fsMod.mkdirSync(dir);
  #|    return dir;
  #|  };
  #|  fsMod.mkdtemp = fsAsyncWrap(fsMod.mkdtempSync);
  #|  fsPromisesMod.mkdtemp = async (prefix) => fsMod.mkdtempSync(prefix);
  #|  fsMod.createReadStream = (p, opts = {}) => {
  #|    const r = new Readable();
  #|    const enc = typeof opts === 'string' ? opts : (opts && opts.encoding) || null;
  #|    setTimeout(() => {
  #|      try {
  #|        const data = fsMod.readFileSync(p, enc || undefined);
  #|        r.push(data);
  #|        r.push(null);
  #|      } catch (e) { r.destroy(e); }
  #|    }, 0);
  #|    return r;
  #|  };
  #|  fsMod.createWriteStream = (p) => {
  #|    const WritableCtor = loadExtraBuiltins().stream.Writable;
  #|    const chunks = [];
  #|    const w = new WritableCtor({
  #|      write(chunk, enc, cb) {
  #|        chunks.push(BufferImpl.isBuffer(chunk) ? chunk : BufferImpl.from(String(chunk), enc || 'utf8'));
  #|        cb();
  #|      },
  #|      final(cb) {
  #|        let err = null;
  #|        try {
  #|          fsMod.writeFileSync(p, BufferImpl.concat(chunks));
  #|        } catch (e) {
  #|          err = e;
  #|        }
  #|        cb(err);
  #|        w.emit('close');
  #|      },
  #|    });
  #|    return w;
  #|  };
  #|
  #|  globalThis.__emoonMainPollFds = () => false;
  #|  globalThis.__emoonMainHasActiveFds = () => false;
  #|  globalThis.__emoonMainPollAsync = () => false;
  #|  globalThis.__emoonMainHasAsyncWork = () => false;
  #|  let _extraBuiltinsCache = null;
  #|  function loadExtraBuiltins() {
  #|    if (_extraBuiltinsCache) return _extraBuiltinsCache;
  #|    if (typeof rawGetNodeExtraBuiltinsJs !== 'function') throw Error('Node extra builtins unavailable');
  #|    const factory = new Function(
  #|      'EventEmitter', 'Stream', 'Readable', 'BufferImpl',
  #|      'fsMod', 'osMod', 'envObj', 'formatArg', 'nowMs',
  #|      'rawSpawnSync', 'rawSpawnAsync', 'rawWaitpid', 'rawKill',
  #|      'rawFdRead', 'rawFdWrite', 'rawFdClose',
  #|      'rawRandomHex', 'rawSha256Hex', 'rawHashHex', 'rawHmacHex', 'rawPbkdf2Hex',
  #|      'rawAesGcm', 'rawAesCbc',
  #|      'rawHttpStart', 'rawHttpPoll', 'rawHttpAbort',
  #|      rawGetNodeExtraBuiltinsJs('')
  #|    );
  #|    _extraBuiltinsCache = factory(
  #|      EventEmitter, Stream, Readable, BufferImpl,
  #|      fsMod, osMod, envObj, formatArg, nowMs,
  #|      rawSpawnSync, rawSpawnAsync, rawWaitpid, rawKill,
  #|      rawFdRead, rawFdWrite, rawFdClose,
  #|      rawRandomHex, rawSha256Hex, rawHashHex, rawHmacHex, rawPbkdf2Hex,
  #|      rawAesGcm, rawAesCbc,
  #|      rawHttpStart, rawHttpPoll, rawHttpAbort
  #|    );
  #|    return _extraBuiltinsCache;
  #|  }
  #|  const lazyHttpMod = new Proxy({}, {
  #|    get(_target, prop) { return loadExtraBuiltins().http[prop]; },
  #|  });
  #|  if (typeof globalThis.fetch !== 'function') {
  #|    globalThis.fetch = (...a) => loadExtraBuiltins()._fetch.fetch(...a);
  #|  }
  #|  for (const fk of ['Headers', 'Request', 'Response']) {
  #|    if (typeof globalThis[fk] !== 'function') {
  #|      Object.defineProperty(globalThis, fk, {
  #|        configurable: true,
  #|        enumerable: true,
  #|        get() {
  #|          const ctor = loadExtraBuiltins()._fetch[fk];
  #|          Object.defineProperty(globalThis, fk, { value: ctor, writable: true, enumerable: true, configurable: true });
  #|          return ctor;
  #|        },
  #|        set(v) {
  #|          Object.defineProperty(globalThis, fk, { value: v, writable: true, enumerable: true, configurable: true });
  #|        },
  #|      });
  #|    }
  #|  }
  #|
}

///|
let heme_main_node_builtins_extra_cache : Ref[String?] = { val: None }

///|
fn heme_main_node_builtins_extra_js() -> String {
  match heme_main_node_builtins_extra_cache.val {
    Some(cached) => cached
    None => {
      let s =
        #|  class Writable extends Stream {
        #|    constructor(opts = {}) {
        #|      super();
        #|      this.writable = true;
        #|      this._pendingWrites = 0;
        #|      this._ending = false;
        #|      this._finished = false;
        #|      this._endCbs = [];
        #|      if (opts && typeof opts.write === 'function') this._write = opts.write;
        #|      if (opts && typeof opts.final === 'function') this._final = opts.final;
        #|    }
        #|    _maybeFinish() {
        #|      if (!this._ending || this._finished || this._pendingWrites > 0) return;
        #|      this._finished = true;
        #|      const done = (err) => {
        #|        const cbs = this._endCbs.splice(0, this._endCbs.length);
        #|        if (err) {
        #|          this.emit('error', err);
        #|          for (const f of cbs) f(err);
        #|          return;
        #|        }
        #|        this.emit('finish');
        #|        for (const f of cbs) f();
        #|      };
        #|      if (typeof this._final === 'function') {
        #|        try { this._final(done); } catch (e) { done(e); }
        #|      } else {
        #|        done();
        #|      }
        #|    }
        #|    write(chunk, enc, cb) {
        #|      if (typeof enc === 'function') { cb = enc; enc = 'utf8'; }
        #|      if (typeof this._write === 'function') {
        #|        this._pendingWrites++;
        #|        let settled = false;
        #|        const onDone = (err) => {
        #|          if (settled) return;
        #|          settled = true;
        #|          this._pendingWrites--;
        #|          if (err) this.emit('error', err);
        #|          if (typeof cb === 'function') cb(err);
        #|          this._maybeFinish();
        #|        };
        #|        try { this._write(chunk, enc || 'utf8', onDone); } catch (e) { onDone(e); }
        #|      } else if (typeof cb === 'function') {
        #|        cb();
        #|      }
        #|      return true;
        #|    }
        #|    end(chunk, enc, cb) {
        #|      if (typeof chunk === 'function') { cb = chunk; chunk = undefined; }
        #|      else if (typeof enc === 'function') { cb = enc; enc = 'utf8'; }
        #|      if (this._finished) {
        #|        if (typeof cb === 'function') cb();
        #|        return this;
        #|      }
        #|      if (typeof cb === 'function') this._endCbs.push(cb);
        #|      this._ending = true;
        #|      if (chunk !== undefined) this.write(chunk, enc);
        #|      this._maybeFinish();
        #|      return this;
        #|    }
        #|    destroy(err) { if (err) this.emit('error', err); this.emit('close'); return this; }
        #|  }
        #|  class Duplex extends Readable {
        #|    constructor(opts = {}) {
        #|      super(opts);
        #|      this.writable = true;
        #|      this._pendingWrites = 0;
        #|      this._ending = false;
        #|      this._finished = false;
        #|      this._endCbs = [];
        #|      if (opts && typeof opts.write === 'function') this._write = opts.write;
        #|      if (opts && typeof opts.final === 'function') this._final = opts.final;
        #|    }
        #|    _maybeFinish() {
        #|      if (!this._ending || this._finished || this._pendingWrites > 0) return;
        #|      this._finished = true;
        #|      const done = (err) => {
        #|        const cbs = this._endCbs.splice(0, this._endCbs.length);
        #|        if (err) {
        #|          this.emit('error', err);
        #|          for (const f of cbs) f(err);
        #|          return;
        #|        }
        #|        this.emit('finish');
        #|        for (const f of cbs) f();
        #|      };
        #|      if (typeof this._final === 'function') {
        #|        try { this._final(done); } catch (e) { done(e); }
        #|      } else {
        #|        done();
        #|      }
        #|    }
        #|    write(chunk, enc, cb) {
        #|      if (typeof enc === 'function') { cb = enc; enc = 'utf8'; }
        #|      if (typeof this._write === 'function') {
        #|        this._pendingWrites++;
        #|        let settled = false;
        #|        const onDone = (err) => {
        #|          if (settled) return;
        #|          settled = true;
        #|          this._pendingWrites--;
        #|          if (err) this.emit('error', err);
        #|          if (typeof cb === 'function') cb(err);
        #|          this._maybeFinish();
        #|        };
        #|        try { this._write(chunk, enc || 'utf8', onDone); } catch (e) { onDone(e); }
        #|      } else if (typeof cb === 'function') {
        #|        cb();
        #|      }
        #|      return true;
        #|    }
        #|    end(chunk, enc, cb) {
        #|      if (typeof chunk === 'function') { cb = chunk; chunk = undefined; }
        #|      else if (typeof enc === 'function') { cb = enc; enc = 'utf8'; }
        #|      if (this._finished) {
        #|        if (typeof cb === 'function') cb();
        #|        return this;
        #|      }
        #|      if (typeof cb === 'function') this._endCbs.push(cb);
        #|      this._ending = true;
        #|      if (chunk !== undefined) this.write(chunk, enc);
        #|      this._maybeFinish();
        #|      return this;
        #|    }
        #|  }
        #|  class Transform extends Duplex {
        #|    constructor(opts = {}) {
        #|      super(opts);
        #|      if (opts && typeof opts.transform === 'function') this._transform = opts.transform;
        #|      if (opts && typeof opts.flush === 'function') this._flush = opts.flush;
        #|    }
        #|    _write(chunk, enc, cb) {
        #|      if (typeof this._transform === 'function') {
        #|        this._transform(chunk, enc, (err, data) => {
        #|          if (!err && data !== undefined && data !== null) this.push(data);
        #|          cb(err);
        #|        });
        #|      } else {
        #|        this.push(chunk);
        #|        cb();
        #|      }
        #|    }
        #|    _final(cb) {
        #|      const finish = (err, data) => {
        #|        if (!err && data !== undefined && data !== null) this.push(data);
        #|        if (!err) this.push(null);
        #|        cb(err);
        #|      };
        #|      if (typeof this._flush === 'function') {
        #|        try { this._flush(finish); } catch (e) { finish(e); }
        #|      } else {
        #|        finish();
        #|      }
        #|    }
        #|  }
        #|  class PassThrough extends Transform {}
        #|  Stream.Stream = Stream;
        #|  Stream.Readable = Readable;
        #|  Stream.Writable = Writable;
        #|  Stream.Duplex = Duplex;
        #|  Stream.Transform = Transform;
        #|  Stream.PassThrough = PassThrough;
        #|  Stream.finished = (s, cb) => {
        #|    if (typeof cb !== 'function') return () => {};
        #|    let settled = false;
        #|    const needRead = Boolean(s.readable);
        #|    const needWrite = Boolean(s.writable);
        #|    let readDone = !needRead;
        #|    let writeDone = !needWrite;
        #|    const done = (err) => {
        #|      if (settled) return;
        #|      settled = true;
        #|      cleanup();
        #|      cb(err);
        #|    };
        #|    const onEnd = () => { readDone = true; if (readDone && writeDone) done(); };
        #|    const onFinish = () => { writeDone = true; if (readDone && writeDone) done(); };
        #|    const onClose = () => done();
        #|    const onErr = (e) => done(e);
        #|    const cleanup = () => {
        #|      s.off('end', onEnd);
        #|      s.off('finish', onFinish);
        #|      s.off('close', onClose);
        #|      s.off('error', onErr);
        #|    };
        #|    s.once('end', onEnd);
        #|    s.once('finish', onFinish);
        #|    s.once('close', onClose);
        #|    s.once('error', onErr);
        #|    return cleanup;
        #|  };
        #|  Stream.pipeline = (...args) => {
        #|    const cb = typeof args[args.length - 1] === 'function' ? args.pop() : null;
        #|    const streams = args.length === 1 && Array.isArray(args[0]) ? args[0] : args;
        #|    if (streams.length === 0) {
        #|      if (cb) cb();
        #|      return undefined;
        #|    }
        #|    let settled = false;
        #|    const finish = (err) => {
        #|      if (settled) return;
        #|      settled = true;
        #|      for (const s of streams) {
        #|        if (s && typeof s.off === 'function') s.off('error', finish);
        #|      }
        #|      if (err) {
        #|        for (const s of streams) {
        #|          if (s && typeof s.destroy === 'function') {
        #|            try { s.destroy(); } catch {}
        #|          }
        #|        }
        #|      }
        #|      if (cb) cb(err);
        #|    };
        #|    for (const s of streams) {
        #|      if (s && typeof s.on === 'function') s.on('error', finish);
        #|    }
        #|    for (let i = 0; i + 1 < streams.length; i++) streams[i].pipe(streams[i + 1]);
        #|    const dest = streams[streams.length - 1];
        #|    Stream.finished(dest, finish);
        #|    return dest;
        #|  };
        #|  const streamMod = Stream;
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
        #|  const activeChildProcs = new Set();
        #|  const SIG_NUM_BY_NAME = { SIGHUP: 1, SIGINT: 2, SIGQUIT: 3, SIGKILL: 9, SIGTERM: 15, SIGUSR1: 10, SIGUSR2: 12 };
        #|  const SIG_NAME_BY_NUM = { 1: 'SIGHUP', 2: 'SIGINT', 3: 'SIGQUIT', 9: 'SIGKILL', 10: 'SIGUSR1', 12: 'SIGUSR2', 15: 'SIGTERM' };
        #|  function resolveSignalNum(sig) {
        #|    if (typeof sig === 'number' && Number.isFinite(sig)) return sig;
        #|    if (typeof sig === 'string' && SIG_NUM_BY_NAME[sig]) return SIG_NUM_BY_NAME[sig];
        #|    return 15;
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
        #|      const child = childProcessMod.spawn(exe, a, o);
        #|      const outChunks = [];
        #|      const errChunks = [];
        #|      let spawnErr = null;
        #|      let settled = false;
        #|      const enc = o && o.encoding && o.encoding !== 'buffer' ? String(o.encoding) : 'utf8';
        #|      child.stdout.on('data', (c) => outChunks.push(BufferImpl.isBuffer(c) ? c : BufferImpl.from(c)));
        #|      child.stderr.on('data', (c) => errChunks.push(BufferImpl.isBuffer(c) ? c : BufferImpl.from(c)));
        #|      child.on('error', (err) => { spawnErr = err; });
        #|      child.on('close', (code, signal) => {
        #|        if (settled) return;
        #|        settled = true;
        #|        const outBuf = BufferImpl.concat(outChunks);
        #|        const errBuf = BufferImpl.concat(errChunks);
        #|        const stdout = enc === 'buffer' ? outBuf : outBuf.toString(enc);
        #|        const stderr = enc === 'buffer' ? errBuf : errBuf.toString(enc);
        #|        let err = spawnErr;
        #|        if (!err && (code !== 0 || signal)) {
        #|          err = new Error(`Command failed: ${exe} (status=${code}, signal=${signal})`);
        #|          err.code = code;
        #|          err.signal = signal;
        #|        }
        #|        if (typeof callback === 'function') callback(err, stdout, stderr);
        #|      });
        #|      return child;
        #|    },
        #|    spawn(exe, args, opts) {
        #|      if (args && !Array.isArray(args)) { opts = args; args = []; }
        #|      const o = opts && typeof opts === 'object' ? opts : {};
        #|      const argv = Array.isArray(args) ? args.map((v) => String(v)) : [];
        #|      const child = new EventEmitter();
        #|      child.stdout = new Readable();
        #|      child.stderr = new Readable();
        #|      child.stdin = null;
        #|      child.stdio = [null, child.stdout, child.stderr];
        #|      child.pid = undefined;
        #|      child.exitCode = null;
        #|      child.signalCode = null;
        #|      child.killed = false;
        #|      child.connected = false;
        #|      child.ref = () => { if (entry) entry.refd = true; return child; };
        #|      child.unref = () => { if (entry) entry.refd = false; return child; };
        #|      let entry = null;
        #|      if (typeof rawSpawnAsync !== 'function' || typeof rawFdRead !== 'function') {
        #|        child.stdin = new Writable();
        #|        child.stdio[0] = child.stdin;
        #|        child.kill = () => false;
        #|        setTimeout(() => {
        #|          const r = runSpawnSync(exe, argv, o);
        #|          if (r.stdout && r.stdout.length) child.stdout.push(r.stdout);
        #|          if (r.stderr && r.stderr.length) child.stderr.push(r.stderr);
        #|          child.stdout.push(null);
        #|          child.stderr.push(null);
        #|          if (r.error) child.emit('error', r.error);
        #|          child.exitCode = r.status;
        #|          child.signalCode = r.signal;
        #|          child.emit('exit', r.status, r.signal);
        #|          child.emit('close', r.status, r.signal);
        #|        }, 0);
        #|        return child;
        #|      }
        #|      const stdio = o.stdio;
        #|      const useStdinPipe = !(stdio === 'ignore' || (Array.isArray(stdio) && stdio[0] === 'ignore'));
        #|      const useIpc = Array.isArray(stdio) && stdio.includes('ipc');
        #|      const cwd = o.cwd ? String(o.cwd) : '';
        #|      const envSource = (o.env && typeof o.env === 'object') ? o.env : envObj;
        #|      const envPairs = [];
        #|      for (const [k, v] of Object.entries(envSource)) {
        #|        if (v !== undefined && v !== null) envPairs.push(`${k}=${String(v)}`);
        #|      }
        #|      const raw = JSON.parse(rawSpawnAsync(JSON.stringify({
        #|        exe: String(exe),
        #|        args: argv,
        #|        cwd,
        #|        env: envPairs,
        #|        useStdinPipe,
        #|        useIpc,
        #|      })));
        #|      if (!raw || !raw.ok) {
        #|        child.stdin = new Writable({ write(_c, _e, cb) { cb(); } });
        #|        child.stdio[0] = child.stdin;
        #|        child.kill = () => false;
        #|        setTimeout(() => {
        #|          const err = new Error(String((raw && raw.error) || `spawn ${exe} failed`));
        #|          if (raw && raw.code) err.code = String(raw.code);
        #|          child.emit('error', err);
        #|          child.emit('close', null, null);
        #|        }, 0);
        #|        return child;
        #|      }
        #|      child.pid = Number(raw.pid);
        #|      let stdinFd = Number(raw.stdinFd);
        #|      let stdoutFd = Number(raw.stdoutFd);
        #|      let stderrFd = Number(raw.stderrFd);
        #|      let ipcFd = Number(raw.ipcFd);
        #|      if (stdinFd >= 3) {
        #|        child.stdin = new Writable({
        #|          write(chunk, enc, cb) {
        #|            if (stdinFd < 3) { cb(new Error('EPIPE: stdin closed')); return; }
        #|            const text = BufferImpl.isBuffer(chunk) ? chunk.toString('utf8') : String(chunk);
        #|            const ok = rawFdWrite(JSON.stringify([stdinFd, text])) === 'true';
        #|            cb(ok ? undefined : new Error('EPIPE: stdin write failed'));
        #|          },
        #|          final(cb) {
        #|            if (stdinFd >= 3) {
        #|              rawFdClose(String(stdinFd));
        #|              stdinFd = -1;
        #|            }
        #|            cb();
        #|          },
        #|        });
        #|        child.stdio[0] = child.stdin;
        #|      }
        #|      if (useIpc && ipcFd >= 3) {
        #|        child.connected = true;
        #|        child.stdio.push(null);
        #|        child.send = (msg, _sendHandle, _opts, cb) => {
        #|          const done = typeof _sendHandle === 'function' ? _sendHandle : (typeof _opts === 'function' ? _opts : cb);
        #|          if (!child.connected || ipcFd < 3) {
        #|            const err = new Error('Channel closed');
        #|            err.code = 'ERR_IPC_CHANNEL_CLOSED';
        #|            if (typeof done === 'function') done(err);
        #|            return false;
        #|          }
        #|          const line = JSON.stringify(msg) + '\n';
        #|          const ok = rawFdWrite(JSON.stringify([ipcFd, line])) === 'true';
        #|          if (typeof done === 'function') done(ok ? null : new Error('EPIPE: ipc write failed'));
        #|          return ok;
        #|        };
        #|        child.disconnect = () => {
        #|          if (ipcFd >= 3) {
        #|            rawFdClose(String(ipcFd));
        #|            ipcFd = -1;
        #|          }
        #|          if (child.connected) {
        #|            child.connected = false;
        #|            child.emit('disconnect');
        #|          }
        #|        };
        #|      }
        #|      child.kill = (sig = 'SIGTERM') => {
        #|        if (entry && entry.exited) return false;
        #|        const num = resolveSignalNum(sig);
        #|        const ok = typeof rawKill === 'function' && rawKill(JSON.stringify([child.pid, num])) === 'true';
        #|        if (ok) child.killed = true;
        #|        return ok;
        #|      };
        #|      entry = {
        #|        child,
        #|        pid: child.pid,
        #|        get stdinFd() { return stdinFd; },
        #|        closeStdin() { if (stdinFd >= 3) { rawFdClose(String(stdinFd)); stdinFd = -1; } },
        #|        get stdoutFd() { return stdoutFd; },
        #|        closeStdout() { if (stdoutFd >= 3) { rawFdClose(String(stdoutFd)); stdoutFd = -1; } },
        #|        get stderrFd() { return stderrFd; },
        #|        closeStderr() { if (stderrFd >= 3) { rawFdClose(String(stderrFd)); stderrFd = -1; } },
        #|        get ipcFd() { return ipcFd; },
        #|        closeIpc() {
        #|          if (ipcFd >= 3) { rawFdClose(String(ipcFd)); ipcFd = -1; }
        #|          if (child.connected) { child.connected = false; child.emit('disconnect'); }
        #|        },
        #|        ipcBuf: '',
        #|        stdoutClosed: stdoutFd < 3,
        #|        stderrClosed: stderrFd < 3,
        #|        exited: false,
        #|        exitCode: null,
        #|        signalCode: null,
        #|        refd: true,
        #|      };
        #|      activeChildProcs.add(entry);
        #|      setTimeout(() => { child.emit('spawn'); }, 0);
        #|      return child;
        #|    },
        #|  };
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
        #|  const ttyMod = {
        #|    isatty: () => false,
        #|    ReadStream: Readable,
        #|    WriteStream: Writable,
        #|  };
        #|  const perfHooksMod = {
        #|    performance: globalThis.performance || { now: () => nowMs(), timeOrigin: Date.now() },
        #|  };
        #|  function isIPv4(s) {
        #|    const parts = String(s || '').split('.');
        #|    if (parts.length !== 4) return false;
        #|    return parts.every((p) => /^\d+$/.test(p) && Number(p) >= 0 && Number(p) <= 255 && (p.length === 1 || !p.startsWith('0')));
        #|  }
        #|  function isIPv6(s) {
        #|    const str = String(s || '');
        #|    if (!str.includes(':')) return false;
        #|    return /^[0-9a-fA-F:]+$/.test(str) && str.split('::').length <= 2;
        #|  }
        #|  function unimplementedErr(name) {
        #|    const err = new Error(`emoon: ${name} is unavailable in heme standalone mode`);
        #|    err.code = 'EMOON_UNIMPLEMENTED_API';
        #|    return err;
        #|  }
        #|  const activeFdSockets = new Set();
        #|  class NetSocket extends Duplex {
        #|    constructor(opts = {}) {
        #|      super(opts);
        #|      this._handle = null;
        #|      this._fd = null;
        #|      this.destroyed = false;
        #|      this.remoteAddress = undefined;
        #|      this.remotePort = undefined;
        #|      this.localAddress = undefined;
        #|      this.localPort = undefined;
        #|      if (opts && Number.isSafeInteger(opts.fd) && opts.fd >= 3 && typeof rawFdRead === 'function') {
        #|        this._fd = opts.fd;
        #|        activeFdSockets.add(this);
        #|      }
        #|    }
        #|    _write(chunk, enc, cb) {
        #|      if (this._fd === null || this.destroyed || typeof rawFdWrite !== 'function') {
        #|        cb(new Error('Socket is not writable'));
        #|        return;
        #|      }
        #|      const text = BufferImpl.isBuffer(chunk) ? chunk.toString('utf8') : String(chunk);
        #|      const ok = rawFdWrite(JSON.stringify([this._fd, text])) === 'true';
        #|      cb(ok ? undefined : new Error('EPIPE: socket write failed'));
        #|    }
        #|    destroy(err) {
        #|      if (this.destroyed) return this;
        #|      this.destroyed = true;
        #|      activeFdSockets.delete(this);
        #|      if (this._fd !== null && typeof rawFdClose === 'function') {
        #|        rawFdClose(String(this._fd));
        #|        this._fd = null;
        #|      }
        #|      if (err) this.emit('error', err);
        #|      this.emit('close');
        #|      return this;
        #|    }
        #|    setTimeout() { return this; }
        #|    setNoDelay() { return this; }
        #|    setKeepAlive() { return this; }
        #|    ref() { return this; }
        #|    unref() { return this; }
        #|    address() { return {}; }
        #|  }
        #|  globalThis.__emoonMainHasActiveFds = () => {
        #|    if (activeFdSockets.size > 0) return true;
        #|    for (const p of activeChildProcs) {
        #|      if (p.refd) return true;
        #|    }
        #|    return false;
        #|  };
        #|  globalThis.__emoonMainPollFds = () => {
        #|    if ((activeFdSockets.size === 0 && activeChildProcs.size === 0) || typeof rawFdRead !== 'function') return false;
        #|    let did = false;
        #|    for (const sock of [...activeFdSockets]) {
        #|      if (sock.destroyed || sock._fd === null) {
        #|        activeFdSockets.delete(sock);
        #|        continue;
        #|      }
        #|      for (let round = 0; round < 16; round++) {
        #|        const res = rawFdRead(String(sock._fd));
        #|        if (!res || res[0] === 'A') break;
        #|        did = true;
        #|        if (res[0] === 'D') {
        #|          const chunk = res.slice(1);
        #|          const payload = sock._encoding ? chunk : BufferImpl.from(chunk, 'utf8');
        #|          sock.emit('data', payload);
        #|        } else if (res[0] === 'E') {
        #|          sock.emit('end');
        #|          sock.destroy();
        #|          break;
        #|        } else {
        #|          sock.destroy(new Error('EIO: socket read failed'));
        #|          break;
        #|        }
        #|      }
        #|    }
        #|    for (const p of [...activeChildProcs]) {
        #|      if (!p.stdoutClosed && p.stdoutFd >= 3) {
        #|        for (let round = 0; round < 16; round++) {
        #|          const res = rawFdRead(String(p.stdoutFd));
        #|          if (!res || res[0] === 'A') break;
        #|          did = true;
        #|          if (res[0] === 'D') {
        #|            p.child.stdout.push(BufferImpl.from(res.slice(1), 'utf8'));
        #|          } else {
        #|            p.closeStdout();
        #|            p.stdoutClosed = true;
        #|            p.child.stdout.push(null);
        #|            break;
        #|          }
        #|        }
        #|      }
        #|      if (!p.stderrClosed && p.stderrFd >= 3) {
        #|        for (let round = 0; round < 16; round++) {
        #|          const res = rawFdRead(String(p.stderrFd));
        #|          if (!res || res[0] === 'A') break;
        #|          did = true;
        #|          if (res[0] === 'D') {
        #|            p.child.stderr.push(BufferImpl.from(res.slice(1), 'utf8'));
        #|          } else {
        #|            p.closeStderr();
        #|            p.stderrClosed = true;
        #|            p.child.stderr.push(null);
        #|            break;
        #|          }
        #|        }
        #|      }
        #|      if (p.ipcFd >= 3) {
        #|        for (let round = 0; round < 16; round++) {
        #|          const res = rawFdRead(String(p.ipcFd));
        #|          if (!res || res[0] === 'A') break;
        #|          did = true;
        #|          if (res[0] === 'D') {
        #|            p.ipcBuf += res.slice(1);
        #|            let nl = p.ipcBuf.indexOf('\n');
        #|            while (nl >= 0) {
        #|              const line = p.ipcBuf.slice(0, nl).trim();
        #|              p.ipcBuf = p.ipcBuf.slice(nl + 1);
        #|              if (line) {
        #|                try { p.child.emit('message', JSON.parse(line)); } catch {}
        #|              }
        #|              nl = p.ipcBuf.indexOf('\n');
        #|            }
        #|          } else {
        #|            p.closeIpc();
        #|            break;
        #|          }
        #|        }
        #|      }
        #|      if (!p.exited && typeof rawWaitpid === 'function') {
        #|        const w = JSON.parse(rawWaitpid(String(p.pid)));
        #|        if (w && !w.running) {
        #|          did = true;
        #|          p.exited = true;
        #|          p.exitCode = (typeof w.status === 'number' && w.status >= 0) ? w.status : null;
        #|          p.signalCode = (typeof w.signal === 'number' && w.signal > 0) ? (SIG_NAME_BY_NUM[w.signal] || `SIG${w.signal}`) : null;
        #|          p.child.exitCode = p.exitCode;
        #|          p.child.signalCode = p.signalCode;
        #|          p.child.emit('exit', p.exitCode, p.signalCode);
        #|        }
        #|      }
        #|      if (p.exited && p.stdoutClosed && p.stderrClosed) {
        #|        p.closeStdin();
        #|        p.closeIpc();
        #|        activeChildProcs.delete(p);
        #|        p.child.emit('close', p.exitCode, p.signalCode);
        #|      }
        #|    }
        #|    return did;
        #|  };
        #|  class JSStreamSocket extends NetSocket {
        #|    constructor(stream) {
        #|      super();
        #|      this.stream = stream || null;
        #|    }
        #|  }
        #|  class TLSSocket extends NetSocket {
        #|    constructor(socket, opts = {}) {
        #|      super(opts);
        #|      const parentWrap = socket instanceof JSStreamSocket ? socket : new JSStreamSocket(socket);
        #|      this._handle = { _parentWrap: parentWrap };
        #|      this._parent = socket || null;
        #|      this.encrypted = true;
        #|      this.authorized = false;
        #|    }
        #|  }
        #|  class HttpAgent extends EventEmitter {
        #|    constructor(opts = {}) {
        #|      super();
        #|      this.options = opts || {};
        #|      this.maxSockets = opts && opts.maxSockets != null ? opts.maxSockets : Infinity;
        #|      this.maxFreeSockets = opts && opts.maxFreeSockets != null ? opts.maxFreeSockets : 256;
        #|      this.requests = {};
        #|      this.sockets = {};
        #|      this.freeSockets = {};
        #|    }
        #|    createConnection() { throw unimplementedErr('node:http.Agent.createConnection'); }
        #|    destroy() {}
        #|  }
        #|  const netMod = {
        #|    isIPv4,
        #|    isIPv6,
        #|    isIP: (s) => (isIPv4(s) ? 4 : isIPv6(s) ? 6 : 0),
        #|    Socket: NetSocket,
        #|    Server: EventEmitter,
        #|    connect: () => { throw unimplementedErr('node:net.connect'); },
        #|    createConnection: () => { throw unimplementedErr('node:net.createConnection'); },
        #|    createServer: () => { throw unimplementedErr('node:net.createServer'); },
        #|  };
        #|  function toCryptoBuf(data, enc) {
        #|    if (BufferImpl.isBuffer(data)) return data;
        #|    if (data instanceof Uint8Array) return BufferImpl.from(data);
        #|    if (ArrayBuffer.isView(data)) return BufferImpl.from(new Uint8Array(data.buffer, data.byteOffset, data.byteLength));
        #|    if (data instanceof ArrayBuffer) return BufferImpl.from(new Uint8Array(data));
        #|    return BufferImpl.from(String(data == null ? '' : data), enc || 'utf8');
        #|  }
        #|  function formatDigest(hex, enc) {
        #|    if (enc === 'hex') return hex;
        #|    if (enc === 'base64') return BufferImpl.from(hex, 'hex').toString('base64');
        #|    if (enc === 'base64url') return BufferImpl.from(hex, 'hex').toString('base64url');
        #|    return BufferImpl.from(hex, 'hex');
        #|  }
        #|  const cryptoMod = {
        #|    randomBytes(size) {
        #|      const n = Number(size) || 0;
        #|      if (n <= 0) return BufferImpl.alloc(0);
        #|      const hex = rawRandomHex(String(n));
        #|      if (!hex || hex.length !== n * 2) throw new Error('emoon: OS CSPRNG failed');
        #|      return BufferImpl.from(hex, 'hex');
        #|    },
        #|    getRandomValues(typedArray) {
        #|      if (!typedArray || !ArrayBuffer.isView(typedArray)) {
        #|        throw new TypeError('The "typedArray" argument must be an instance of TypedArray');
        #|      }
        #|      if (typedArray instanceof DataView || typedArray instanceof Float32Array || typedArray instanceof Float64Array) {
        #|        throw new TypeError('The "typedArray" argument must be an integer TypedArray');
        #|      }
        #|      const byteLen = typedArray.byteLength;
        #|      if (byteLen > 65536) throw new RangeError('The ArrayBufferView byte length exceeds 65536');
        #|      if (byteLen > 0) {
        #|        const bytes = cryptoMod.randomBytes(byteLen);
        #|        new Uint8Array(typedArray.buffer, typedArray.byteOffset, byteLen).set(bytes);
        #|      }
        #|      return typedArray;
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
        #|      const chunks = [];
        #|      return {
        #|        update(data, enc) {
        #|          chunks.push(toCryptoBuf(data, enc));
        #|          return this;
        #|        },
        #|        digest(enc) {
        #|          const all = BufferImpl.concat(chunks);
        #|          let hex = '';
        #|          if (typeof rawHashHex === 'function') {
        #|            hex = rawHashHex(JSON.stringify([a, all.toString('base64')]));
        #|          } else if (a === 'sha256' || a === 'sha-256') {
        #|            hex = rawSha256Hex(all.toString('utf8'));
        #|          }
        #|          if (!hex) {
        #|            const err = new Error(`emoon: unsupported hash algorithm '${alg}'`);
        #|            err.code = 'EMOON_UNSUPPORTED_HASH';
        #|            throw err;
        #|          }
        #|          return formatDigest(hex, enc);
        #|        },
        #|      };
        #|    },
        #|    createHmac(alg, key) {
        #|      const a = String(alg || '').toLowerCase();
        #|      const keyBuf = toCryptoBuf(key);
        #|      const chunks = [];
        #|      return {
        #|        update(data, enc) {
        #|          chunks.push(toCryptoBuf(data, enc));
        #|          return this;
        #|        },
        #|        digest(enc) {
        #|          const all = BufferImpl.concat(chunks);
        #|          const hex = typeof rawHmacHex === 'function'
        #|            ? rawHmacHex(JSON.stringify([a, keyBuf.toString('base64'), all.toString('base64')]))
        #|            : '';
        #|          if (!hex) {
        #|            const err = new Error(`emoon: unsupported hmac algorithm '${alg}'`);
        #|            err.code = 'EMOON_UNSUPPORTED_HMAC';
        #|            throw err;
        #|          }
        #|          return formatDigest(hex, enc);
        #|        },
        #|      };
        #|    },
        #|    pbkdf2Sync(password, salt, iterations, keylen, digest = 'sha1') {
        #|      const pBuf = toCryptoBuf(password);
        #|      const sBuf = toCryptoBuf(salt);
        #|      const hex = typeof rawPbkdf2Hex === 'function'
        #|        ? rawPbkdf2Hex(JSON.stringify([String(digest || 'sha1').toLowerCase(), pBuf.toString('base64'), sBuf.toString('base64'), Number(iterations) || 1, Number(keylen) || 32]))
        #|        : '';
        #|      if (!hex) throw new Error(`emoon: pbkdf2 failed for digest '${digest}'`);
        #|      return BufferImpl.from(hex, 'hex');
        #|    },
        #|    pbkdf2(password, salt, iterations, keylen, digest, cb) {
        #|      if (typeof digest === 'function') { cb = digest; digest = 'sha1'; }
        #|      setTimeout(() => {
        #|        try {
        #|          const out = cryptoMod.pbkdf2Sync(password, salt, iterations, keylen, digest);
        #|          if (typeof cb === 'function') cb(null, out);
        #|        } catch (err) {
        #|          if (typeof cb === 'function') cb(err);
        #|        }
        #|      }, 0);
        #|    },
        #|    createCipheriv(alg, key, iv) {
        #|      const a = String(alg || '').toLowerCase();
        #|      const isGcm = a === 'aes-128-gcm' || a === 'aes-192-gcm' || a === 'aes-256-gcm';
        #|      const isCbc = a === 'aes-128-cbc' || a === 'aes-192-cbc' || a === 'aes-256-cbc';
        #|      if (!isGcm && !isCbc) throw new Error(`emoon: unsupported cipher '${alg}'`);
        #|      const keyBuf = toCryptoBuf(key);
        #|      const ivBuf = toCryptoBuf(iv);
        #|      let aadBuf = BufferImpl.alloc(0);
        #|      const chunks = [];
        #|      let authTag = null;
        #|      return {
        #|        setAAD(buf) { aadBuf = toCryptoBuf(buf); return this; },
        #|        update(data, inEnc, outEnc) {
        #|          chunks.push(toCryptoBuf(data, inEnc));
        #|          return outEnc ? '' : BufferImpl.alloc(0);
        #|        },
        #|        final(outEnc) {
        #|          const plain = BufferImpl.concat(chunks);
        #|          let res;
        #|          if (isGcm) {
        #|            res = JSON.parse(rawAesGcm(JSON.stringify({
        #|              encrypt: true,
        #|              keyB64: keyBuf.toString('base64'),
        #|              ivB64: ivBuf.toString('base64'),
        #|              aadB64: aadBuf.toString('base64'),
        #|              dataB64: plain.toString('base64'),
        #|              tagB64: '',
        #|            })));
        #|          } else {
        #|            res = JSON.parse(rawAesCbc(JSON.stringify({
        #|              encrypt: true,
        #|              keyB64: keyBuf.toString('base64'),
        #|              ivB64: ivBuf.toString('base64'),
        #|              dataB64: plain.toString('base64'),
        #|            })));
        #|          }
        #|          if (!res || !res.ok) throw new Error((res && res.error) || `emoon: cipher '${alg}' failed`);
        #|          if (isGcm) authTag = BufferImpl.from(res.tagB64 || '', 'base64');
        #|          const out = BufferImpl.from(res.dataB64 || '', 'base64');
        #|          return outEnc ? out.toString(outEnc) : out;
        #|        },
        #|        getAuthTag() {
        #|          if (!authTag) throw new Error('Attempting to get auth tag in unsupported state');
        #|          return authTag;
        #|        },
        #|      };
        #|    },
        #|    createDecipheriv(alg, key, iv) {
        #|      const a = String(alg || '').toLowerCase();
        #|      const isGcm = a === 'aes-128-gcm' || a === 'aes-192-gcm' || a === 'aes-256-gcm';
        #|      const isCbc = a === 'aes-128-cbc' || a === 'aes-192-cbc' || a === 'aes-256-cbc';
        #|      if (!isGcm && !isCbc) throw new Error(`emoon: unsupported decipher '${alg}'`);
        #|      const keyBuf = toCryptoBuf(key);
        #|      const ivBuf = toCryptoBuf(iv);
        #|      let aadBuf = BufferImpl.alloc(0);
        #|      let tagBuf = BufferImpl.alloc(0);
        #|      const chunks = [];
        #|      return {
        #|        setAAD(buf) { aadBuf = toCryptoBuf(buf); return this; },
        #|        setAuthTag(buf) { tagBuf = toCryptoBuf(buf); return this; },
        #|        update(data, inEnc, outEnc) {
        #|          chunks.push(toCryptoBuf(data, inEnc));
        #|          return outEnc ? '' : BufferImpl.alloc(0);
        #|        },
        #|        final(outEnc) {
        #|          const cipher = BufferImpl.concat(chunks);
        #|          let res;
        #|          if (isGcm) {
        #|            res = JSON.parse(rawAesGcm(JSON.stringify({
        #|              encrypt: false,
        #|              keyB64: keyBuf.toString('base64'),
        #|              ivB64: ivBuf.toString('base64'),
        #|              aadB64: aadBuf.toString('base64'),
        #|              dataB64: cipher.toString('base64'),
        #|              tagB64: tagBuf.toString('base64'),
        #|            })));
        #|          } else {
        #|            res = JSON.parse(rawAesCbc(JSON.stringify({
        #|              encrypt: false,
        #|              keyB64: keyBuf.toString('base64'),
        #|              ivB64: ivBuf.toString('base64'),
        #|              dataB64: cipher.toString('base64'),
        #|            })));
        #|          }
        #|          if (!res || !res.ok) throw new Error((res && res.error) || `emoon: decipher '${alg}' failed`);
        #|          const out = BufferImpl.from(res.dataB64 || '', 'base64');
        #|          return outEnc ? out.toString(outEnc) : out;
        #|        },
        #|      };
        #|    },
        #|    timingSafeEqual(a, b) {
        #|      const ba = toCryptoBuf(a);
        #|      const bb = toCryptoBuf(b);
        #|      if (ba.length !== bb.length) throw new RangeError('Input buffers must have the same byte length');
        #|      let diff = 0;
        #|      for (let i = 0; i < ba.length; i++) diff |= ba[i] ^ bb[i];
        #|      return diff === 0;
        #|    },
        #|  };
        #|  cryptoMod.webcrypto = {
        #|    getRandomValues: (arr) => cryptoMod.getRandomValues(arr),
        #|    randomUUID: () => cryptoMod.randomUUID(),
        #|  };
        #|  const activeHttpReqs = new Map();
        #|  globalThis.__emoonMainHasAsyncWork = () => activeHttpReqs.size > 0;
        #|  globalThis.__emoonMainPollAsync = () => {
        #|    if (activeHttpReqs.size === 0 || typeof rawHttpPoll !== 'function') return false;
        #|    let did = false;
        #|    for (const [id, entry] of [...activeHttpReqs.entries()]) {
        #|      const raw = JSON.parse(rawHttpPoll(String(id)));
        #|      if (!raw || !raw.done) continue;
        #|      did = true;
        #|      activeHttpReqs.delete(id);
        #|      if (entry.signal && entry.onAbort) {
        #|        entry.signal.removeEventListener('abort', entry.onAbort);
        #|      }
        #|      if (entry.aborted) continue;
        #|      if (raw.ok) {
        #|        entry.resolve(raw);
        #|      } else {
        #|        entry.reject(new Error(String(raw.error || 'emoon: HTTP request failed')));
        #|      }
        #|    }
        #|    return did;
        #|  };
        #|  function startNativeHttp({ method = 'GET', url, headers = {}, body = null, timeoutMs = 30000, followRedirects = true, signal = null }) {
        #|    return new Promise((resolve, reject) => {
        #|      if (typeof rawHttpStart !== 'function') {
        #|        reject(unimplementedErr('native HTTP client'));
        #|        return;
        #|      }
        #|      if (signal && signal.aborted) {
        #|        reject(signal.reason || Object.assign(new Error('This operation was aborted'), { name: 'AbortError' }));
        #|        return;
        #|      }
        #|      const hdrObj = {};
        #|      if (headers && typeof headers.forEach === 'function') {
        #|        headers.forEach((v, k) => { hdrObj[String(k)] = String(v); });
        #|      } else if (Array.isArray(headers)) {
        #|        for (const pair of headers) {
        #|          if (Array.isArray(pair) && pair.length >= 2) hdrObj[String(pair[0])] = String(pair[1]);
        #|        }
        #|      } else if (headers && typeof headers === 'object') {
        #|        for (const [k, v] of Object.entries(headers)) {
        #|          if (v !== undefined && v !== null) hdrObj[String(k)] = Array.isArray(v) ? v.join(', ') : String(v);
        #|        }
        #|      }
        #|      let bodyB64 = '';
        #|      if (body !== null && body !== undefined) {
        #|        const b = toCryptoBuf(body);
        #|        bodyB64 = b.toString('base64');
        #|      }
        #|      const id = Number(rawHttpStart(JSON.stringify({
        #|        method: String(method || 'GET').toUpperCase(),
        #|        url: String(url),
        #|        headersJson: JSON.stringify(hdrObj),
        #|        bodyB64,
        #|        timeoutMs: Number(timeoutMs) || 30000,
        #|        followRedirects: followRedirects !== false,
        #|      })));
        #|      if (!Number.isFinite(id) || id <= 0) {
        #|        reject(new Error(`emoon: failed to start HTTP request to ${url}`));
        #|        return;
        #|      }
        #|      const entry = { resolve, reject, signal, aborted: false, onAbort: null };
        #|      if (signal && typeof signal.addEventListener === 'function') {
        #|        entry.onAbort = () => {
        #|          entry.aborted = true;
        #|          activeHttpReqs.delete(id);
        #|          if (typeof rawHttpAbort === 'function') rawHttpAbort(String(id));
        #|          reject(signal.reason || Object.assign(new Error('This operation was aborted'), { name: 'AbortError' }));
        #|        };
        #|        signal.addEventListener('abort', entry.onAbort, { once: true });
        #|      }
        #|      activeHttpReqs.set(id, entry);
        #|    });
        #|  }
        #|  function makeNodeHttpRequest(defaultProtocol, urlOrOpts, maybeOpts, maybeCb) {
        #|    let urlStr = '';
        #|    let opts = {};
        #|    let cb = null;
        #|    if (typeof urlOrOpts === 'string' || urlOrOpts instanceof globalThis.URL) {
        #|      urlStr = String(urlOrOpts);
        #|      if (typeof maybeOpts === 'function') cb = maybeOpts;
        #|      else { opts = maybeOpts || {}; cb = typeof maybeCb === 'function' ? maybeCb : null; }
        #|    } else {
        #|      opts = urlOrOpts || {};
        #|      cb = typeof maybeOpts === 'function' ? maybeOpts : null;
        #|      const proto = opts.protocol || defaultProtocol;
        #|      const host = opts.hostname || opts.host || '127.0.0.1';
        #|      const port = opts.port ? `:${opts.port}` : '';
        #|      const path = opts.path || '/';
        #|      urlStr = `${proto}//${host}${port}${path}`;
        #|    }
        #|    const method = String(opts.method || 'GET').toUpperCase();
        #|    const headers = Object.assign({}, opts.headers || {});
        #|    const chunks = [];
        #|    const req = new Writable({
        #|      write(chunk, enc, done) {
        #|        chunks.push(toCryptoBuf(chunk, enc));
        #|        done();
        #|      },
        #|      final(done) {
        #|        done();
        #|        const body = chunks.length > 0 && method !== 'GET' && method !== 'HEAD' ? BufferImpl.concat(chunks) : null;
        #|        startNativeHttp({
        #|          method,
        #|          url: urlStr,
        #|          headers,
        #|          body,
        #|          timeoutMs: Number(opts.timeout) || 30000,
        #|          followRedirects: false,
        #|          signal: opts.signal || null,
        #|        }).then(
        #|          (raw) => {
        #|            const res = new Readable();
        #|            res.statusCode = Number(raw.status) || 0;
        #|            res.statusMessage = String(raw.statusText || '');
        #|            res.headers = {};
        #|            res.rawHeaders = [];
        #|            if (Array.isArray(raw.headers)) {
        #|              for (const [k, v] of raw.headers) {
        #|                res.rawHeaders.push(k, v);
        #|                const lk = String(k).toLowerCase();
        #|                if (lk === 'set-cookie') {
        #|                  if (!Array.isArray(res.headers[lk])) res.headers[lk] = [];
        #|                  res.headers[lk].push(v);
        #|                } else {
        #|                  res.headers[lk] = v;
        #|                }
        #|              }
        #|            }
        #|            const bodyBuf = BufferImpl.from(raw.bodyB64 || '', 'base64');
        #|            req.emit('response', res);
        #|            setTimeout(() => {
        #|              if (bodyBuf.length > 0) res.push(bodyBuf);
        #|              res.push(null);
        #|              res.emit('close');
        #|            }, 0);
        #|          },
        #|          (err) => { req.emit('error', err); },
        #|        );
        #|      },
        #|    });
        #|    req.setHeader = (k, v) => { headers[String(k)] = v; };
        #|    req.getHeader = (k) => headers[String(k)];
        #|    req.removeHeader = (k) => { delete headers[String(k)]; };
        #|    req.setTimeout = (_ms, fn) => { if (typeof fn === 'function') req.once('timeout', fn); return req; };
        #|    req.abort = () => { req.destroy(); };
        #|    if (typeof cb === 'function') req.once('response', cb);
        #|    return req;
        #|  }
        #|  const httpMod = {
        #|    METHODS: ['GET', 'HEAD', 'POST', 'PUT', 'DELETE', 'CONNECT', 'OPTIONS', 'TRACE', 'PATCH'],
        #|    STATUS_CODES: { 200: 'OK', 201: 'Created', 204: 'No Content', 301: 'Moved Permanently', 302: 'Found', 304: 'Not Modified', 400: 'Bad Request', 401: 'Unauthorized', 403: 'Forbidden', 404: 'Not Found', 500: 'Internal Server Error' },
        #|    Agent: HttpAgent,
        #|    globalAgent: new HttpAgent(),
        #|    Server: EventEmitter,
        #|    IncomingMessage: Readable,
        #|    ClientRequest: Writable,
        #|    request: (u, o, cb) => makeNodeHttpRequest('http:', u, o, cb),
        #|    get: (u, o, cb) => { const r = makeNodeHttpRequest('http:', u, o, cb); r.end(); return r; },
        #|    createServer: () => { throw unimplementedErr('node:http.createServer'); },
        #|  };
        #|  const httpsMod = {
        #|    Agent: HttpAgent,
        #|    globalAgent: new HttpAgent(),
        #|    Server: EventEmitter,
        #|    request: (u, o, cb) => makeNodeHttpRequest('https:', u, o, cb),
        #|    get: (u, o, cb) => { const r = makeNodeHttpRequest('https:', u, o, cb); r.end(); return r; },
        #|    createServer: () => { throw unimplementedErr('node:https.createServer'); },
        #|  };
        #|  const tlsMod = {
        #|    TLSSocket,
        #|    Server: EventEmitter,
        #|    DEFAULT_ECDH_CURVE: 'auto',
        #|    DEFAULT_MIN_VERSION: 'TLSv1.2',
        #|    DEFAULT_MAX_VERSION: 'TLSv1.3',
        #|    rootCertificates: [],
        #|    connect: () => { throw unimplementedErr('node:tls.connect'); },
        #|    createSecureContext: () => ({}),
        #|  };
        #|  const dnsMod = {
        #|    lookup: (_h, _o, cb) => { const f = typeof _o === 'function' ? _o : cb; if (f) f(unimplementedErr('node:dns.lookup')); },
        #|    promises: { lookup: async () => { throw unimplementedErr('node:dns.promises.lookup'); } },
        #|  };
        #|  const zlibMod = {
        #|    constants: { Z_NO_FLUSH: 0, Z_FINISH: 4, Z_DEFAULT_COMPRESSION: -1 },
        #|    gzipSync: () => { throw unimplementedErr('node:zlib.gzipSync'); },
        #|    gunzipSync: () => { throw unimplementedErr('node:zlib.gunzipSync'); },
        #|    inflateSync: () => { throw unimplementedErr('node:zlib.inflateSync'); },
        #|    deflateSync: () => { throw unimplementedErr('node:zlib.deflateSync'); },
        #|    createGunzip: () => { throw unimplementedErr('node:zlib.createGunzip'); },
        #|    createGzip: () => { throw unimplementedErr('node:zlib.createGzip'); },
        #|  };
        #|  const vmMod = {
        #|    runInThisContext: (code) => (0, eval)(String(code)),
        #|    runInNewContext: (code, sandbox = {}) => {
        #|      const keys = Object.keys(sandbox || {});
        #|      const vals = keys.map((k) => sandbox[k]);
        #|      return (new Function(...keys, String(code)))(...vals);
        #|    },
        #|  };
        #|  const readlineMod = {
        #|    createInterface: () => { const rl = new EventEmitter(); rl.close = () => {}; rl.question = () => {}; return rl; },
        #|  };
        #|  const constantsMod = { ...fsMod.constants, ...osMod.constants.signals };
        #|  const streamPromisesMod = {
        #|    finished: (s) => new Promise((res, rej) => Stream.finished(s, (e) => (e ? rej(e) : res()))),
        #|    pipeline: (...args) => new Promise((res, rej) => Stream.pipeline(...args, (e) => (e ? rej(e) : res()))),
        #|  };
        #|  const workerEnvData = new Map();
        #|  class MessagePort extends EventEmitter {
        #|    constructor() { super(); this._peer = null; this._closed = false; }
        #|    postMessage(value) {
        #|      if (this._closed || !this._peer || this._peer._closed) return;
        #|      const peer = this._peer;
        #|      Promise.resolve().then(() => { if (!peer._closed) peer.emit('message', value); });
        #|    }
        #|    start() {}
        #|    close() {
        #|      if (this._closed) return;
        #|      this._closed = true;
        #|      this.emit('close');
        #|    }
        #|    ref() { return this; }
        #|    unref() { return this; }
        #|  }
        #|  class MessageChannel {
        #|    constructor() {
        #|      this.port1 = new MessagePort();
        #|      this.port2 = new MessagePort();
        #|      this.port1._peer = this.port2;
        #|      this.port2._peer = this.port1;
        #|    }
        #|  }
        #|  class WorkerStub extends EventEmitter {
        #|    constructor() { super(); throw unimplementedErr('node:worker_threads.Worker'); }
        #|  }
        #|  const workerThreadsMod = {
        #|    isMainThread: true,
        #|    threadId: 0,
        #|    parentPort: null,
        #|    workerData: null,
        #|    resourceLimits: {},
        #|    SHARE_ENV: Symbol.for('nodejs.worker_threads.SHARE_ENV'),
        #|    MessagePort,
        #|    MessageChannel,
        #|    Worker: WorkerStub,
        #|    getEnvironmentData: (k) => workerEnvData.get(k),
        #|    setEnvironmentData: (k, v) => { if (v === undefined) workerEnvData.delete(k); else workerEnvData.set(k, v); },
        #|  };
        #|  class AsyncLocalStorage {
        #|    constructor() { this._store = undefined; }
        #|    getStore() { return this._store; }
        #|    disable() { this._store = undefined; }
        #|    enterWith(store) { this._store = store; }
        #|    run(store, cb, ...args) {
        #|      const prev = this._store;
        #|      this._store = store;
        #|      try { return cb(...args); }
        #|      finally { this._store = prev; }
        #|    }
        #|    exit(cb, ...args) { return this.run(undefined, cb, ...args); }
        #|  }
        #|  class AsyncResource {
        #|    constructor(type) { this.type = String(type || ''); }
        #|    runInAsyncScope(fn, thisArg, ...args) { return fn.apply(thisArg, args); }
        #|    emitDestroy() { return this; }
        #|    asyncId() { return 1; }
        #|    triggerAsyncId() { return 0; }
        #|    static bind(fn, _type, thisArg) { return thisArg !== undefined ? fn.bind(thisArg) : fn; }
        #|  }
        #|  const asyncHooksMod = {
        #|    AsyncLocalStorage,
        #|    AsyncResource,
        #|    executionAsyncId: () => 1,
        #|    triggerAsyncId: () => 0,
        #|    createHook: () => ({ enable() { return this; }, disable() { return this; } }),
        #|  };
        #|  const diagChannels = new Map();
        #|  class DiagChannel {
        #|    constructor(name) { this.name = name; this._subs = []; }
        #|    get hasSubscribers() { return this._subs.length > 0; }
        #|    subscribe(fn) { if (typeof fn === 'function') this._subs.push(fn); }
        #|    unsubscribe(fn) {
        #|      const i = this._subs.indexOf(fn);
        #|      if (i >= 0) { this._subs.splice(i, 1); return true; }
        #|      return false;
        #|    }
        #|    publish(msg) { for (const fn of [...this._subs]) fn(msg, this.name); }
        #|  }
        #|  function getDiagChannel(name) {
        #|    let ch = diagChannels.get(name);
        #|    if (!ch) { ch = new DiagChannel(name); diagChannels.set(name, ch); }
        #|    return ch;
        #|  }
        #|  const diagnosticsChannelMod = {
        #|    Channel: DiagChannel,
        #|    channel: getDiagChannel,
        #|    hasSubscribers: (name) => Boolean(diagChannels.get(name) && diagChannels.get(name).hasSubscribers),
        #|    subscribe: (name, fn) => getDiagChannel(name).subscribe(fn),
        #|    unsubscribe: (name, fn) => Boolean(diagChannels.get(name) && diagChannels.get(name).unsubscribe(fn)),
        #|  };
        #|  const clusterMod = Object.assign(new EventEmitter(), {
        #|    isPrimary: true,
        #|    isMaster: true,
        #|    isWorker: false,
        #|    workers: {},
        #|    fork: () => { throw unimplementedErr('node:cluster.fork'); },
        #|  });
        #|  const v8Mod = {
        #|    getHeapStatistics: () => ({ total_heap_size: 0, used_heap_size: 0, heap_size_limit: 0 }),
        #|    getHeapSpaceStatistics: () => [],
        #|    serialize: () => { throw unimplementedErr('node:v8.serialize'); },
        #|    deserialize: () => { throw unimplementedErr('node:v8.deserialize'); },
        #|  };
        #|  const dgramMod = {
        #|    createSocket: () => { throw unimplementedErr('node:dgram.createSocket'); },
        #|  };
        #|  const http2Mod = {
        #|    constants: { HTTP2_HEADER_STATUS: ':status', HTTP2_HEADER_METHOD: ':method', HTTP2_HEADER_PATH: ':path' },
        #|    Http2Session: EventEmitter,
        #|    ClientHttp2Session: EventEmitter,
        #|    ServerHttp2Session: EventEmitter,
        #|    Http2Stream: Duplex,
        #|    ClientHttp2Stream: Duplex,
        #|    ServerHttp2Stream: Duplex,
        #|    getDefaultSettings: () => ({}),
        #|    getPackedSettings: () => BufferImpl.alloc(0),
        #|    getUnpackedSettings: () => ({}),
        #|    connect: () => { throw unimplementedErr('node:http2.connect'); },
        #|    createServer: () => { throw unimplementedErr('node:http2.createServer'); },
        #|  };
        #|  const punycodeMod = {
        #|    toASCII: (s) => String(s || ''),
        #|    toUnicode: (s) => String(s || ''),
        #|  };
        #|  const _fetchTe = new globalThis.TextEncoder();
        #|  const _fetchTd = new globalThis.TextDecoder();
        #|  async function fetchBodyToBytes(body) {
        #|    if (body === undefined || body === null) return new Uint8Array(0);
        #|    if (body instanceof Uint8Array) return new Uint8Array(body.buffer.slice(body.byteOffset, body.byteOffset + body.byteLength));
        #|    if (body instanceof ArrayBuffer) return new Uint8Array(body.slice(0));
        #|    if (ArrayBuffer.isView(body)) return new Uint8Array(body.buffer.slice(body.byteOffset, body.byteOffset + body.byteLength));
        #|    if (typeof body === 'string') return _fetchTe.encode(body);
        #|    if (typeof body.arrayBuffer === 'function') return new Uint8Array(await body.arrayBuffer());
        #|    const chunks = [];
        #|    let total = 0;
        #|    const pushChunk = (c) => {
        #|      let u8;
        #|      if (c instanceof Uint8Array) u8 = new Uint8Array(c.buffer.slice(c.byteOffset, c.byteOffset + c.byteLength));
        #|      else if (c instanceof ArrayBuffer) u8 = new Uint8Array(c.slice(0));
        #|      else if (ArrayBuffer.isView(c)) u8 = new Uint8Array(c.buffer.slice(c.byteOffset, c.byteOffset + c.byteLength));
        #|      else u8 = _fetchTe.encode(String(c));
        #|      chunks.push(u8);
        #|      total += u8.length;
        #|    };
        #|    if (typeof body.getReader === 'function') {
        #|      const reader = body.getReader();
        #|      try {
        #|        while (true) {
        #|          const part = await reader.read();
        #|          if (part && part.done) break;
        #|          if (part && part.value !== undefined) pushChunk(part.value);
        #|        }
        #|      } finally {
        #|        if (typeof reader.releaseLock === 'function') reader.releaseLock();
        #|      }
        #|    } else if (typeof body[Symbol.asyncIterator] === 'function') {
        #|      for await (const chunk of body) pushChunk(chunk);
        #|    } else if (typeof body.on === 'function') {
        #|      await new Promise((res, rej) => {
        #|        let settled = false;
        #|        const cleanup = () => {
        #|          const rm = typeof body.off === 'function' ? 'off' : (typeof body.removeListener === 'function' ? 'removeListener' : null);
        #|          if (rm) {
        #|            body[rm]('data', onData);
        #|            body[rm]('end', onEnd);
        #|            body[rm]('close', onClose);
        #|            body[rm]('error', onErr);
        #|          }
        #|        };
        #|        const onData = (chunk) => {
        #|          try { pushChunk(chunk); } catch (e) { onErr(e); }
        #|        };
        #|        const onEnd = () => { if (!settled) { settled = true; cleanup(); res(); } };
        #|        const onClose = () => { if (!settled) { settled = true; cleanup(); res(); } };
        #|        const onErr = (err) => { if (!settled) { settled = true; cleanup(); rej(err); } };
        #|        body.on('data', onData);
        #|        body.on('end', onEnd);
        #|        body.on('close', onClose);
        #|        body.on('error', onErr);
        #|      });
        #|    } else {
        #|      return _fetchTe.encode(String(body));
        #|    }
        #|    const out = new Uint8Array(total);
        #|    let off = 0;
        #|    for (const c of chunks) { out.set(c, off); off += c.length; }
        #|    return out;
        #|  }
        #|  function makeWebReadableBody(rawBody) {
        #|    if (rawBody === undefined || rawBody === null) return null;
        #|    return {
        #|      getReader() {
        #|        let done = false;
        #|        return {
        #|          async read() {
        #|            if (done) return { done: true, value: undefined };
        #|            done = true;
        #|            const value = await fetchBodyToBytes(rawBody);
        #|            return value.length > 0 ? { done: false, value } : { done: true, value: undefined };
        #|          },
        #|          releaseLock() {},
        #|          async cancel() { done = true; },
        #|        };
        #|      },
        #|      async cancel() {},
        #|      [Symbol.asyncIterator]() {
        #|        let done = false;
        #|        return {
        #|          async next() {
        #|            if (done) return { done: true, value: undefined };
        #|            done = true;
        #|            const value = await fetchBodyToBytes(rawBody);
        #|            return value.length > 0 ? { done: false, value } : { done: true, value: undefined };
        #|          },
        #|          async return() { done = true; return { done: true, value: undefined }; },
        #|        };
        #|      },
        #|    };
        #|  }
        #|  class HeadersImpl {
        #|    constructor(init) {
        #|      this._map = new Map();
        #|      this._setCookies = [];
        #|      if (!init) return;
        #|      if (init instanceof HeadersImpl) {
        #|        for (const [k, v] of init._map.entries()) this._map.set(k, v);
        #|        this._setCookies = [...init._setCookies];
        #|      } else if (Array.isArray(init)) {
        #|        for (const pair of init) {
        #|          if (!Array.isArray(pair) || pair.length !== 2) throw new TypeError('Invalid header pair');
        #|          this.append(pair[0], pair[1]);
        #|        }
        #|      } else if (typeof init === 'object' && typeof init[Symbol.iterator] === 'function') {
        #|        for (const pair of init) {
        #|          if (!Array.isArray(pair) || pair.length !== 2) throw new TypeError('Invalid header pair');
        #|          this.append(pair[0], pair[1]);
        #|        }
        #|      } else if (typeof init === 'object') {
        #|        for (const [k, v] of Object.entries(init)) this.append(k, v);
        #|      } else {
        #|        throw new TypeError('Invalid Headers init');
        #|      }
        #|    }
        #|    append(name, value) {
        #|      const k = String(name).toLowerCase();
        #|      const v = String(value);
        #|      if (k === 'set-cookie') this._setCookies.push(v);
        #|      if (this._map.has(k)) this._map.set(k, this._map.get(k) + ', ' + v);
        #|      else this._map.set(k, v);
        #|    }
        #|    set(name, value) {
        #|      const k = String(name).toLowerCase();
        #|      const v = String(value);
        #|      if (k === 'set-cookie') this._setCookies = [v];
        #|      this._map.set(k, v);
        #|    }
        #|    get(name) {
        #|      const k = String(name).toLowerCase();
        #|      return this._map.has(k) ? this._map.get(k) : null;
        #|    }
        #|    has(name) { return this._map.has(String(name).toLowerCase()); }
        #|    delete(name) {
        #|      const k = String(name).toLowerCase();
        #|      if (k === 'set-cookie') this._setCookies = [];
        #|      this._map.delete(k);
        #|    }
        #|    getSetCookie() { return [...this._setCookies]; }
        #|    entries() { return this._map.entries(); }
        #|    keys() { return this._map.keys(); }
        #|    values() { return this._map.values(); }
        #|    forEach(cb, thisArg) {
        #|      for (const [k, v] of this._map.entries()) cb.call(thisArg, v, k, this);
        #|    }
        #|    [Symbol.iterator]() { return this._map.entries(); }
        #|  }
        #|  class RequestImpl {
        #|    constructor(input, init = {}) {
        #|      const isReq = input instanceof RequestImpl;
        #|      const opts = init && typeof init === 'object' ? init : {};
        #|      this.url = isReq ? input.url : (input instanceof globalThis.URL ? input.href : String(input));
        #|      this.method = String(opts.method !== undefined ? opts.method : (isReq ? input.method : 'GET')).toUpperCase();
        #|      this.headers = new HeadersImpl(opts.headers !== undefined ? opts.headers : (isReq ? input.headers : undefined));
        #|      this.signal = opts.signal !== undefined ? opts.signal : (isReq ? input.signal : null);
        #|      this._body = opts.body !== undefined ? opts.body : (isReq ? input._body : null);
        #|      this.bodyUsed = false;
        #|    }
        #|    get body() { return makeWebReadableBody(this._body); }
        #|    async bytes() {
        #|      if (this.bodyUsed) throw new TypeError('Body has already been consumed');
        #|      this.bodyUsed = true;
        #|      return await fetchBodyToBytes(this._body);
        #|    }
        #|    async arrayBuffer() { const u8 = await this.bytes(); return u8.buffer; }
        #|    async text() { return _fetchTd.decode(await this.bytes()); }
        #|    async json() { return JSON.parse(await this.text()); }
        #|    clone() {
        #|      if (this.bodyUsed) throw new TypeError('Body has already been consumed');
        #|      return new RequestImpl(this.url, { method: this.method, headers: new HeadersImpl(this.headers), body: this._body, signal: this.signal });
        #|    }
        #|  }
        #|  class ResponseImpl {
        #|    constructor(body = null, init = {}) {
        #|      const opts = init && typeof init === 'object' ? init : {};
        #|      this.status = opts.status !== undefined ? Number(opts.status) : 200;
        #|      this.statusText = opts.statusText !== undefined ? String(opts.statusText) : '';
        #|      this.headers = new HeadersImpl(opts.headers);
        #|      this.url = opts.url ? String(opts.url) : '';
        #|      this.type = 'default';
        #|      this.redirected = Boolean(opts.redirected);
        #|      this.bodyUsed = false;
        #|      this._body = body === undefined ? null : body;
        #|    }
        #|    get ok() { return this.status >= 200 && this.status < 300; }
        #|    get body() { return makeWebReadableBody(this._body); }
        #|    async bytes() {
        #|      if (this.bodyUsed) throw new TypeError('Body has already been consumed');
        #|      this.bodyUsed = true;
        #|      return await fetchBodyToBytes(this._body);
        #|    }
        #|    async arrayBuffer() { const u8 = await this.bytes(); return u8.buffer; }
        #|    async text() { return _fetchTd.decode(await this.bytes()); }
        #|    async json() { return JSON.parse(await this.text()); }
        #|    clone() {
        #|      if (this.bodyUsed) throw new TypeError('Body has already been consumed');
        #|      return new ResponseImpl(this._body, { status: this.status, statusText: this.statusText, url: this.url, redirected: this.redirected, headers: new HeadersImpl(this.headers) });
        #|    }
        #|    static json(data, init = {}) {
        #|      const opts = init && typeof init === 'object' ? { ...init } : {};
        #|      const headers = new HeadersImpl(opts.headers);
        #|      if (!headers.has('content-type')) headers.set('content-type', 'application/json');
        #|      opts.headers = headers;
        #|      return new ResponseImpl(JSON.stringify(data), opts);
        #|    }
        #|    static redirect(url, status = 302) {
        #|      const code = Number(status);
        #|      if (code !== 301 && code !== 302 && code !== 303 && code !== 307 && code !== 308) {
        #|        throw new RangeError(`Invalid redirect status: ${status}`);
        #|      }
        #|      return new ResponseImpl(null, { status: code, headers: { location: String(url) } });
        #|    }
        #|    static error() {
        #|      const r = new ResponseImpl(null, { status: 0, statusText: '' });
        #|      r.type = 'error';
        #|      return r;
        #|    }
        #|  }
        #|  async function fetchImpl(input, init = {}) {
        #|    const req = new RequestImpl(input, init);
        #|    const follow = !(init && init.redirect === 'manual');
        #|    const bodyBytes = req._body !== null && req._body !== undefined ? await fetchBodyToBytes(req._body) : null;
        #|    const raw = await startNativeHttp({
        #|      method: req.method,
        #|      url: req.url,
        #|      headers: req.headers,
        #|      body: bodyBytes,
        #|      followRedirects: follow,
        #|      signal: req.signal,
        #|    });
        #|    const respBytes = BufferImpl.from(raw.bodyB64 || '', 'base64');
        #|    const finalUrl = raw.url ? String(raw.url) : req.url;
        #|    return new ResponseImpl(respBytes.length > 0 ? respBytes : null, {
        #|      status: Number(raw.status) || 0,
        #|      statusText: String(raw.statusText || ''),
        #|      url: finalUrl,
        #|      redirected: Boolean(finalUrl && finalUrl !== req.url),
        #|      headers: Array.isArray(raw.headers) ? raw.headers : [],
        #|    });
        #|  }
        #|  return {
        #|    crypto: cryptoMod,
        #|    _fetch: { fetch: fetchImpl, Headers: HeadersImpl, Request: RequestImpl, Response: ResponseImpl },
        #|    stream: streamMod,
        #|    querystring: querystringMod,
        #|    string_decoder: stringDecoderMod,
        #|    assert: assertMod,
        #|    'assert/strict': assertMod,
        #|    util: utilMod,
        #|    timers: timersMod,
        #|    'timers/promises': timersPromisesMod,
        #|    child_process: childProcessMod,
        #|    'stream/promises': streamPromisesMod,
        #|    worker_threads: workerThreadsMod,
        #|    async_hooks: asyncHooksMod,
        #|    diagnostics_channel: diagnosticsChannelMod,
        #|    cluster: clusterMod,
        #|    v8: v8Mod,
        #|    dgram: dgramMod,
        #|    http2: http2Mod,
        #|    punycode: punycodeMod,
        #|    tty: ttyMod,
        #|    perf_hooks: perfHooksMod,
        #|    constants: constantsMod,
        #|    net: netMod,
        #|    http: httpMod,
        #|    https: httpsMod,
        #|    tls: tlsMod,
        #|    dns: dnsMod,
        #|    zlib: zlibMod,
        #|    vm: vmMod,
        #|    readline: readlineMod,
        #|  };
      let compacted = @heme_renderer.compact_js_source(s)
      heme_main_node_builtins_extra_cache.val = Some(compacted)
      compacted
    }
  }
}

///|
fn heme_main_base_builtins_js() -> String {
  #|  function createBaseBuiltins(proc) {
  #|    const builtins = {
  #|      path: pathMod, 'node:path': pathMod,
  #|      os: osMod, 'node:os': osMod,
  #|      fs: fsMod, 'node:fs': fsMod,
  #|      'fs/promises': fsPromisesMod, 'node:fs/promises': fsPromisesMod,
  #|      'original-fs': fsMod, 'original-fs/promises': fsPromisesMod,
  #|      url: urlMod, 'node:url': urlMod,
  #|      events: eventsMod, 'node:events': eventsMod,
  #|      crypto: cryptoMod, 'node:crypto': cryptoMod,
  #|      buffer: bufferMod, 'node:buffer': bufferMod,
  #|      process: proc, 'node:process': proc,
  #|    };
  #|    const lazyKeys = [
  #|      'stream', 'querystring', 'string_decoder', 'assert', 'assert/strict',
  #|      'util', 'timers', 'timers/promises', 'child_process',
  #|      'stream/promises', 'worker_threads', 'async_hooks', 'diagnostics_channel',
  #|      'cluster', 'v8', 'dgram', 'http2', 'punycode', 'tty', 'perf_hooks',
  #|      'constants', 'net', 'http', 'https', 'tls', 'dns', 'zlib', 'vm', 'readline',
  #|    ];
  #|    for (const k of lazyKeys) {
  #|      const getter = () => {
  #|        const mod = loadExtraBuiltins()[k];
  #|        Object.defineProperty(builtins, k, { value: mod, enumerable: true, configurable: true, writable: true });
  #|        Object.defineProperty(builtins, 'node:' + k, { value: mod, enumerable: true, configurable: true, writable: true });
  #|        return mod;
  #|      };
  #|      Object.defineProperty(builtins, k, { enumerable: true, configurable: true, get: getter });
  #|      Object.defineProperty(builtins, 'node:' + k, { enumerable: true, configurable: true, get: getter });
  #|    }
  #|    return builtins;
  #|  }
  #|
}
