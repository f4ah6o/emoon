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
  #|    constructor(opts = {}) {
  #|      super();
  #|      this._encoding = null;
  #|      this.readable = true;
  #|      this.readableEnded = false;
  #|      if (opts && typeof opts.read === 'function') this._read = opts.read;
  #|      this._objectMode = Boolean(opts && opts.objectMode);
  #|      this._highWaterMark = opts && opts.highWaterMark ? Number(opts.highWaterMark) : (this._objectMode ? 16 : 16384);
  #|      this._buffer = [];
  #|      this._ended = false;
  #|      this._endEmitted = false;
  #|      this._flowing = false;
  #|      this._paused = false;
  #|      this._reading = false;
  #|      this._destroyed = false;
  #|      this._autoDestroy = Boolean(opts && opts.autoDestroy);
  #|      this._wantRead = false;
  #|      this._flowScheduled = false;
  #|    }
  #|    setEncoding(enc) { this._encoding = enc; return this; }
  #|    push(chunk) {
  #|      if (this._destroyed) return false;
  #|      if (this._ended) return false;
  #|      if (chunk === null) {
  #|        this._ended = true;
  #|        if (this._buffer.length === 0 && (this.listenerCount('end') > 0 || this.listenerCount('data') > 0)) this._maybeEnd();
  #|        return false;
  #|      }
  #|      let out = chunk;
  #|      if (this._encoding && BufferImpl.isBuffer(chunk)) out = chunk.toString(this._encoding);
  #|      this._buffer.push(out);
  #|      if (this._flowing && !this._paused) this._drain();
  #|      if (this._buffer.length < this._highWaterMark) this._maybeRead();
  #|      return this._buffer.length < this._highWaterMark;
  #|    }
  #|    _maybeRead() {
  #|      if (typeof this._read !== 'function' || this._reading || this._ended || this._destroyed) return;
  #|      if (!this._flowing && !this._wantRead) return;
  #|      this._reading = true;
  #|      let result;
  #|      try { result = this._read(this._highWaterMark); }
  #|      catch (e) { this._reading = false; this.destroy(e); return; }
  #|      if (result && typeof result.then === 'function') {
  #|        result.then(() => { this._reading = false; this._maybeRead(); }, (e) => { this._reading = false; this.destroy(e); });
  #|      } else {
  #|        this._reading = false;
  #|      }
  #|    }
  #|    _drain() {
  #|      while (this._flowing && !this._paused && this._buffer.length > 0) {
  #|        const chunk = this._buffer.shift();
  #|        this.emit('data', chunk);
  #|      }
  #|      if (this._flowing && !this._paused && this._buffer.length === 0) this._maybeRead();
  #|      if (this._buffer.length === 0) this._maybeEnd();
  #|    }
  #|    _maybeEnd() {
  #|      if (this._ended && this._buffer.length === 0 && !this._endEmitted && !this._destroyed) {
  #|        this._endEmitted = true;
  #|        this.readableEnded = true;
  #|        this.emit('end');
  #|        if (this._autoDestroy) this.destroy();
  #|      }
  #|    }
  #|    _scheduleFlow() {
  #|      if (this._flowScheduled) return;
  #|      this._flowScheduled = true;
  #|      const self = this;
  #|      Promise.resolve().then(() => {
  #|        self._flowScheduled = false;
  #|        if (self._destroyed) return;
  #|        if (self._flowing && !self._paused && self._buffer.length > 0) self._drain();
  #|        else {
  #|          self._maybeRead();
  #|          if (self._buffer.length === 0) self._maybeEnd();
  #|        }
  #|      });
  #|    }
  #|    on(ev, fn) {
  #|      const r = super.on(ev, fn);
  #|      if (ev === 'data' && !this._flowing) {
  #|        this._flowing = true;
  #|        this._paused = false;
  #|        this._scheduleFlow();
  #|      } else if (ev === 'end' && this._ended && this._buffer.length === 0 && !this._endEmitted) {
  #|        this._scheduleFlow();
  #|      }
  #|      return r;
  #|    }
  #|    once(ev, fn) {
  #|      const r = super.once(ev, fn);
  #|      if (ev === 'data' && !this._flowing) {
  #|        this._flowing = true;
  #|        this._paused = false;
  #|        this._scheduleFlow();
  #|      } else if (ev === 'end' && this._ended && this._buffer.length === 0 && !this._endEmitted) {
  #|        this._scheduleFlow();
  #|      }
  #|      return r;
  #|    }
  #|    addListener(ev, fn) { return this.on(ev, fn); }
  #|    pause() { this._paused = true; return this; }
  #|    resume() {
  #|      this._paused = false;
  #|      this._flowing = true;
  #|      this._scheduleFlow();
  #|      return this;
  #|    }
  #|    isPaused() { return this._paused; }
  #|    read() {
  #|      this._wantRead = true;
  #|      const v = this._buffer.length > 0 ? this._buffer.shift() : null;
  #|      if (this._buffer.length === 0) this._maybeRead();
  #|      if (this._buffer.length === 0) this._maybeEnd();
  #|      return v;
  #|    }
  #|    destroy(err) {
  #|      if (this._destroyed) return this;
  #|      this._destroyed = true;
  #|      this.readable = false;
  #|      this._buffer = [];
  #|      if (err) this.emit('error', err);
  #|      this.emit('close');
  #|      return this;
  #|    }
  #|    [Symbol.asyncIterator]() {
  #|      const queue = [];
  #|      let done = false;
  #|      let error = null;
  #|      let wake = null;
  #|      const notify = () => { if (wake) { const w = wake; wake = null; w(); } };
  #|      this.on('data', (chunk) => { queue.push({ value: chunk, done: false }); notify(); });
  #|      this.on('end', () => { done = true; notify(); });
  #|      this.on('error', (e) => { error = e || new Error('stream error'); notify(); });
  #|      this.on('close', () => { done = true; notify(); });
  #|      return {
  #|        async next() {
  #|          while (true) {
  #|            if (error) throw error;
  #|            if (queue.length > 0) return queue.shift();
  #|            if (done) return { value: undefined, done: true };
  #|            await new Promise((resolve) => { wake = resolve; });
  #|          }
  #|        },
  #|        async return() { done = true; return { value: undefined, done: true }; },
  #|        async throw(e) { throw e; },
  #|      };
  #|    }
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
  #|      'fsMod', 'osMod', 'envObj', 'formatArg', 'nowMs', 'fileURLToPath',
  #|      'rawSpawnSync', 'rawSpawnAsync', 'rawWaitpid', 'rawKill',
  #|      'rawFdRead', 'rawFdWrite', 'rawFdClose',
  #|      'rawFdReadB64', 'rawFdWriteB64', 'rawFsReadB64', 'rawTcpConnect',
  #|      'rawRandomHex', 'rawSha256Hex', 'rawHashHex', 'rawHmacHex', 'rawPbkdf2Hex',
  #|      'rawAesGcm', 'rawAesCbc',
  #|      'rawHttpStart', 'rawHttpPoll', 'rawHttpAbort',
  #|      'rawTcpListen', 'rawTcpAccept', 'rawTcpListenerClose',
  #|      rawGetNodeExtraBuiltinsJs('')
  #|    );
  #|    _extraBuiltinsCache = factory(
  #|      EventEmitter, Stream, Readable, BufferImpl,
  #|      fsMod, osMod, envObj, formatArg, nowMs, fileURLToPath,
  #|      rawSpawnSync, rawSpawnAsync, rawWaitpid, rawKill,
  #|      rawFdRead, rawFdWrite, rawFdClose,
  #|      rawFdReadB64, rawFdWriteB64, rawFsReadB64, rawTcpConnect,
  #|      rawRandomHex, rawSha256Hex, rawHashHex, rawHmacHex, rawPbkdf2Hex,
  #|      rawAesGcm, rawAesCbc,
  #|      rawHttpStart, rawHttpPoll, rawHttpAbort,
  #|      rawTcpListen, rawTcpAccept, rawTcpListenerClose
  #|    );
  #|    return _extraBuiltinsCache;
  #|  }
  #|  const lazyHttpMod = new Proxy({}, {
  #|    get(_target, prop) { return loadExtraBuiltins().http[prop]; },
  #|  });
  #|  for (const fk of ['Headers', 'Request', 'Response', 'fetch']) {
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
        #|      this.corked = 0;
        #|      this._writableState = { length: 0, needDrain: false, corked: 0, errored: null, destroyed: false, writable: true, finished: false };
        #|      this._readableState = { length: 0, flowing: true, paused: false, objectMode: false };
        #|    }
        #|    cork() { this.corked++; this._writableState.corked++; }
        #|    uncork() { if (this.corked > 0) this.corked--; if (this._writableState.corked > 0) this._writableState.corked--; }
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
        #|      this.corked = 0;
        #|      this._writableState = { length: 0, needDrain: false, corked: 0, errored: null, destroyed: false, writable: true, finished: false };
        #|      this._readableState = { length: 0, flowing: true, paused: false, objectMode: false };
        #|    }
        #|    cork() { this.corked++; this._writableState.corked++; }
        #|    uncork() { if (this.corked > 0) this.corked--; if (this._writableState.corked > 0) this._writableState.corked--; }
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
        #|  Readable.fromWeb = function fromWeb(webStream) {
        #|    const r = new Readable();
        #|    r.readableEnded = false;
        #|    if (!webStream || typeof webStream.getReader !== 'function') {
        #|      setTimeout(() => { r.readableEnded = true; r.push(null); r.emit('close'); }, 0);
        #|      return r;
        #|    }
        #|    const reader = webStream.getReader();
        #|    let closed = false;
        #|    const origDestroy = r.destroy.bind(r);
        #|    r.destroy = (err) => {
        #|      closed = true;
        #|      if (typeof reader.cancel === 'function') {
        #|        try { Promise.resolve(reader.cancel()).catch(() => {}); } catch {}
        #|      }
        #|      return origDestroy(err);
        #|    };
        #|    const pump = () => {
        #|      if (closed) return;
        #|      Promise.resolve(reader.read()).then(
        #|        (step) => {
        #|          if (closed) return;
        #|          if (!step || step.done) {
        #|            r.readableEnded = true;
        #|            r.push(null);
        #|            r.emit('close');
        #|            return;
        #|          }
        #|          const val = step.value;
        #|          const buf = BufferImpl.isBuffer(val)
        #|            ? val
        #|            : (val instanceof Uint8Array ? BufferImpl.from(val) : BufferImpl.from(String(val)));
        #|          r.push(buf);
        #|          pump();
        #|        },
        #|        (err) => {
        #|          if (!closed) r.destroy(err);
        #|        },
        #|      );
        #|    };
        #|    setTimeout(pump, 0);
        #|    return r;
        #|  };
        #|  Readable.toWeb = function toWeb(nodeReadable) {
        #|    return makeWebReadableBody(nodeReadable, { used: false });
        #|  };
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
        #|  if (typeof Stream.getDefaultHighWaterMark !== 'function') Stream.getDefaultHighWaterMark = () => 16384;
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
        #|    ChildProcess: EventEmitter,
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
        #|          if (envObj.EMOON_IPC_DIAGNOSTICS === '1') console.log('emoon: child-ipc send pid=' + String(child.pid) + ' kind=' + (msg && typeof msg === 'object' ? String(msg.type || msg.channel || 'message') : typeof msg));
        #|          const ok = rawFdWrite(JSON.stringify([ipcFd, line])) === 'true';
        #|          if (typeof done === 'function') done(ok ? null : new Error('EPIPE: ipc write failed'));
        #|          return ok;
        #|        };
        #|        child.disconnect = () => {
        #|          if (envObj.EMOON_IPC_DIAGNOSTICS === '1') console.log('emoon: parent-ipc disconnect pid=' + String(child.pid));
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
        #|  function utilParseArgs(config = {}) {
        #|    const argv = Array.isArray(config.args) ? config.args.map(String) : (globalThis.process ? globalThis.process.argv.slice(2) : []);
        #|    const options = config.options || {};
        #|    const strict = config.strict !== false;
        #|    const allowPositionals = Boolean(config.allowPositionals);
        #|    const values = Object.create(null);
        #|    const positionals = [];
        #|    for (let i = 0; i < argv.length; i++) {
        #|      const arg = argv[i];
        #|      if (arg === '--') { positionals.push(...argv.slice(i + 1)); break; }
        #|      if (arg.startsWith('--') && arg.length > 2) {
        #|        const eq = arg.indexOf('=');
        #|        const name = eq >= 0 ? arg.slice(2, eq) : arg.slice(2);
        #|        const inline = eq >= 0 ? arg.slice(eq + 1) : undefined;
        #|        const opt = options[name];
        #|        if (!opt) {
        #|          if (strict) { const e = new Error(`Unknown option '--${name}'`); e.code = 'ERR_PARSE_ARGS_UNKNOWN_OPTION'; throw e; }
        #|          continue;
        #|        }
        #|        let value = inline;
        #|        if (opt.type === 'boolean') value = inline === undefined ? true : inline !== 'false';
        #|        else if (value === undefined) {
        #|          if (i + 1 >= argv.length) { const e = new Error(`Option '--${name}' argument missing`); e.code = 'ERR_PARSE_ARGS_INVALID_OPTION_VALUE'; throw e; }
        #|          value = argv[++i];
        #|        }
        #|        if (opt.multiple) { if (!Array.isArray(values[name])) values[name] = []; values[name].push(value); }
        #|        else values[name] = value;
        #|      } else if (arg.startsWith('-') && arg.length > 1 && arg !== '-') {
        #|        const name = arg.slice(1);
        #|        const opt = options[name];
        #|        if (!opt) {
        #|          if (strict) { const e = new Error(`Unknown option '${arg}'`); e.code = 'ERR_PARSE_ARGS_UNKNOWN_OPTION'; throw e; }
        #|          continue;
        #|        }
        #|        let value = true;
        #|        if (opt.type !== 'boolean') {
        #|          if (i + 1 >= argv.length) { const e = new Error(`Option '${arg}' argument missing`); e.code = 'ERR_PARSE_ARGS_INVALID_OPTION_VALUE'; throw e; }
        #|          value = argv[++i];
        #|        }
        #|        if (opt.multiple) { if (!Array.isArray(values[name])) values[name] = []; values[name].push(value); }
        #|        else values[name] = value;
        #|      } else {
        #|        if (!allowPositionals && strict) { const e = new Error(`Unexpected argument '${arg}'`); e.code = 'ERR_PARSE_ARGS_UNEXPECTED_POSITIONAL'; throw e; }
        #|        positionals.push(arg);
        #|      }
        #|    }
        #|    return { values, positionals };
        #|  }
        #|  function emoonDeepEqual(a, b) {
        #|    if (Object.is(a, b)) return true;
        #|    if (typeof a !== typeof b || a === null || b === null || typeof a !== 'object') return false;
        #|    if (a instanceof Date && b instanceof Date) return a.getTime() === b.getTime();
        #|    if (a instanceof RegExp && b instanceof RegExp) return String(a) === String(b);
        #|    if (ArrayBuffer.isView(a) && ArrayBuffer.isView(b)) { if (a.byteLength !== b.byteLength) return false; for (let i = 0; i < a.byteLength; i++) if (a[i] !== b[i]) return false; return true; }
        #|    if (Array.isArray(a) !== Array.isArray(b)) return false;
        #|    if (Array.isArray(a)) { if (a.length !== b.length) return false; for (let i = 0; i < a.length; i++) if (!emoonDeepEqual(a[i], b[i])) return false; return true; }
        #|    if (a instanceof Map && b instanceof Map) { if (a.size !== b.size) return false; for (const [k, v] of a.entries()) { if (!b.has(k) || !emoonDeepEqual(v, b.get(k))) return false; } return true; }
        #|    if (a instanceof Set && b instanceof Set) { if (a.size !== b.size) return false; for (const v of a.values()) if (!b.has(v)) return false; return true; }
        #|    const ka = Object.keys(a); const kb = Object.keys(b);
        #|    if (ka.length !== kb.length) return false;
        #|    for (const k of ka) { if (!Object.prototype.hasOwnProperty.call(b, k)) return false; if (!emoonDeepEqual(a[k], b[k])) return false; }
        #|    return true;
        #|  }
        #|  const utilMod = {
        #|    format: (...a) => a.map(formatArg).join(' '),
        #|    inspect: utilInspect,
        #|    aborted: (signal, resource) => new Promise((resolve, reject) => { const fail = () => { const e = signal && signal.reason ? signal.reason : new Error('The operation was aborted'); if (resource && typeof resource.close === 'function') { try { resource.close(); } catch (_e) {} } reject(e); }; if (!signal) { resolve(); return; } if (signal.aborted) { fail(); return; } signal.addEventListener('abort', fail, { once: true }); }),
        #|    promisify: utilPromisify,
        #|    parseArgs: utilParseArgs,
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
        #|    isDeepStrictEqual: (a, b) => emoonDeepEqual(a, b),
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
        #|  const _b64Alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
        #|  function bytesToBase64(u8) {
        #|    const len = u8.length;
        #|    if (len === 0) return '';
        #|    const parts = [];
        #|    let chunk = '';
        #|    for (let i = 0; i < len; i += 3) {
        #|      const a = u8[i];
        #|      const hasB = i + 1 < len;
        #|      const b = hasB ? u8[i + 1] : 0;
        #|      const hasC = i + 2 < len;
        #|      const c = hasC ? u8[i + 2] : 0;
        #|      const v = (a << 16) | (b << 8) | c;
        #|      chunk += _b64Alphabet[(v >> 18) & 63] + _b64Alphabet[(v >> 12) & 63]
        #|        + (hasB ? _b64Alphabet[(v >> 6) & 63] : '=')
        #|        + (hasC ? _b64Alphabet[v & 63] : '=');
        #|      if (chunk.length >= 4096) { parts.push(chunk); chunk = ''; }
        #|    }
        #|    if (chunk.length > 0) parts.push(chunk);
        #|    return parts.join('');
        #|  }
        #|  function toByteBuf(chunk, enc) {
        #|    if (BufferImpl.isBuffer(chunk)) return chunk;
        #|    if (chunk instanceof Uint8Array) return BufferImpl.from(chunk);
        #|    return BufferImpl.from(String(chunk), enc || 'utf8');
        #|  }
        #|  const activeFdSockets = new Set();
        #|  class NetSocket extends Duplex {
        #|    constructor(opts = {}) {
        #|      super(opts);
        #|      this._handle = null;
        #|      this._fd = null;
        #|      this.destroyed = false;
        #|      this.connecting = false;
        #|      this.remoteAddress = undefined;
        #|      this.remotePort = undefined;
        #|      this.localAddress = undefined;
        #|      this.localPort = undefined;
        #|      if (opts && Number.isSafeInteger(opts.fd) && opts.fd >= 3 && (typeof rawFdReadB64 === 'function' || typeof rawFdRead === 'function')) {
        #|        this._fd = opts.fd;
        #|        activeFdSockets.add(this);
        #|      }
        #|    }
        #|    connect(portOrOpts, hostOrCb, cb) {
        #|      let host = '127.0.0.1';
        #|      let port = 0;
        #|      let timeoutMs = 5000;
        #|      let onConnect = null;
        #|      if (portOrOpts && typeof portOrOpts === 'object') {
        #|        host = String(portOrOpts.host || portOrOpts.hostname || '127.0.0.1');
        #|        port = Number(portOrOpts.port || 0);
        #|        if (Number(portOrOpts.timeout) > 0) timeoutMs = Number(portOrOpts.timeout);
        #|        if (typeof hostOrCb === 'function') onConnect = hostOrCb;
        #|      } else {
        #|        port = Number(portOrOpts || 0);
        #|        if (typeof hostOrCb === 'function') {
        #|          onConnect = hostOrCb;
        #|        } else {
        #|          if (hostOrCb) host = String(hostOrCb);
        #|          if (typeof cb === 'function') onConnect = cb;
        #|        }
        #|      }
        #|      if (onConnect) this.once('connect', onConnect);
        #|      if (typeof rawTcpConnect !== 'function') {
        #|        setTimeout(() => this.destroy(unimplementedErr('node:net.connect')), 0);
        #|        return this;
        #|      }
        #|      this.connecting = true;
        #|      const res = JSON.parse(rawTcpConnect(JSON.stringify([host, port, timeoutMs])));
        #|      this.connecting = false;
        #|      if (!res || !res.ok || !Number.isSafeInteger(res.fd) || res.fd < 3) {
        #|        const err = new Error(`connect ECONNREFUSED ${host}:${port}${res && res.error ? ' (' + res.error + ')' : ''}`);
        #|        err.code = 'ECONNREFUSED';
        #|        setTimeout(() => { this.destroy(err); }, 0);
        #|        return this;
        #|      }
        #|      this._fd = res.fd;
        #|      this.remoteAddress = host;
        #|      this.remotePort = port;
        #|      activeFdSockets.add(this);
        #|      setTimeout(() => {
        #|        if (!this.destroyed) {
        #|          this.emit('connect');
        #|          this.emit('ready');
        #|        }
        #|      }, 0);
        #|      return this;
        #|    }
        #|    _write(chunk, enc, cb) {
        #|      if (this._fd === null || this.destroyed) {
        #|        cb(new Error('Socket is not writable'));
        #|        return;
        #|      }
        #|      let ok = false;
        #|      if (typeof rawFdWriteB64 === 'function') {
        #|        const buf = toByteBuf(chunk, enc);
        #|        ok = rawFdWriteB64(JSON.stringify([this._fd, bytesToBase64(buf)])) === 'true';
        #|      } else if (typeof rawFdWrite === 'function') {
        #|        const text = BufferImpl.isBuffer(chunk) ? chunk.toString('utf8') : String(chunk);
        #|        ok = rawFdWrite(JSON.stringify([this._fd, text])) === 'true';
        #|      }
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
        #|      this.emit('close', Boolean(err));
        #|      return this;
        #|    }
        #|    setTimeout() { return this; }
        #|    setNoDelay() { return this; }
        #|    setKeepAlive() { return this; }
        #|    ref() { return this; }
        #|    unref() { return this; }
        #|    address() { return { address: this.localAddress || '127.0.0.1', family: 'IPv4', port: this.localPort || 0 }; }
        #|  }
        #|  globalThis.__emoonMainHasActiveFds = () => {
        #|    if (activeFdSockets.size > 0) return true;
        #|    for (const p of activeChildProcs) {
        #|      if (p.refd) return true;
        #|    }
        #|    return false;
        #|  };
        #|  globalThis.__emoonMainPollFds = () => {
        #|    if ((activeFdSockets.size === 0 && activeChildProcs.size === 0) || (typeof rawFdRead !== 'function' && typeof rawFdReadB64 !== 'function')) return false;
        #|    let did = false;
        #|    const useB64Sock = typeof rawFdReadB64 === 'function';
        #|    for (const sock of [...activeFdSockets]) {
        #|      if (sock.destroyed || sock._fd === null) {
        #|        activeFdSockets.delete(sock);
        #|        continue;
        #|      }
        #|      for (let round = 0; round < 16; round++) {
        #|        if (sock.destroyed || sock._fd === null) break;
        #|        const res = useB64Sock ? rawFdReadB64(String(sock._fd)) : rawFdRead(String(sock._fd));
        #|        if (!res || res[0] === 'A') break;
        #|        did = true;
        #|        if (res[0] === 'D') {
        #|          const payload = useB64Sock
        #|            ? (() => {
        #|                const buf = BufferImpl.from(res.slice(1), 'base64');
        #|                return sock._encoding ? buf.toString(sock._encoding) : buf;
        #|              })()
        #|            : (() => {
        #|                const chunk = res.slice(1);
        #|                return sock._encoding ? chunk : BufferImpl.from(chunk, 'utf8');
        #|              })();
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
        #|                try {
        #|                  const parsedMsg = JSON.parse(line);
        #|                  if (envObj.EMOON_IPC_DIAGNOSTICS === '1') console.log('emoon: child-ipc recv pid=' + p.pid + ' kind=' + (parsedMsg && typeof parsedMsg === 'object' ? String(parsedMsg.type || parsedMsg.channel || 'message') : typeof parsedMsg));
        #|                  p.child.emit('message', parsedMsg);
        #|                } catch {}
        #|              }
        #|              nl = p.ipcBuf.indexOf('\n');
        #|            }
        #|          } else if (res[0] === 'E') {
        #|            p.closeIpc();
        #|            break;
        #|          } else {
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
        #|          if (envObj.EMOON_IPC_DIAGNOSTICS === '1') console.log('emoon: child-exit pid=' + p.pid + ' code=' + String(p.exitCode) + ' signal=' + String(p.signalCode));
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
        #|  function netConnect(portOrOpts, hostOrCb, cb) {
        #|    const sock = new NetSocket();
        #|    return sock.connect(portOrOpts, hostOrCb, cb);
        #|  }
        #|  const netMod = {
        #|    isIPv4,
        #|    isIPv6,
        #|    isIP: (s) => (isIPv4(s) ? 4 : isIPv6(s) ? 6 : 0),
        #|    Socket: NetSocket,
        #|    Server: EventEmitter,
        #|    connect: netConnect,
        #|    createConnection: netConnect,
        #|    createServer: () => { throw unimplementedErr('node:net.createServer'); },
        #|  };
        #|  function findHeaderEnd(buf) {
        #|    for (let i = 0; i + 3 < buf.length; i++) {
        #|      if (buf[i] === 13 && buf[i + 1] === 10 && buf[i + 2] === 13 && buf[i + 3] === 10) {
        #|        return i;
        #|      }
        #|    }
        #|    return -1;
        #|  }
        #|  function findCrlf(buf, start) {
        #|    for (let i = start; i + 1 < buf.length; i++) {
        #|      if (buf[i] === 13 && buf[i + 1] === 10) return i;
        #|    }
        #|    return -1;
        #|  }
        #|  function parseHttpRequestArgs(urlOrOpts, optsOrCb, cb) {
        #|    let opts = {};
        #|    let callback = null;
        #|    if (typeof urlOrOpts === 'string' || urlOrOpts instanceof globalThis.URL) {
        #|      const u = urlOrOpts instanceof globalThis.URL ? urlOrOpts : new globalThis.URL(urlOrOpts);
        #|      opts = {
        #|        protocol: u.protocol,
        #|        hostname: u.hostname,
        #|        port: u.port ? Number(u.port) : (u.protocol === 'https:' ? 443 : 80),
        #|        path: (u.pathname || '/') + (u.search || ''),
        #|      };
        #|      if (typeof optsOrCb === 'function') callback = optsOrCb;
        #|      else if (optsOrCb && typeof optsOrCb === 'object') {
        #|        opts = { ...opts, ...optsOrCb };
        #|        if (typeof cb === 'function') callback = cb;
        #|      }
        #|    } else if (urlOrOpts && typeof urlOrOpts === 'object') {
        #|      opts = { ...urlOrOpts };
        #|      if (typeof optsOrCb === 'function') callback = optsOrCb;
        #|    }
        #|    return { opts, callback };
        #|  }
        #|  class HttpClientRequest extends Writable {
        #|    constructor(opts, callback) {
        #|      super();
        #|      this.method = String(opts.method || 'GET').toUpperCase();
        #|      this.protocol = String(opts.protocol || 'http:');
        #|      this.host = String(opts.hostname || opts.host || '127.0.0.1');
        #|      this.port = Number(opts.port || (this.protocol === 'https:' ? 443 : 80));
        #|      this.path = String(opts.path || '/');
        #|      this._headers = Object.create(null);
        #|      this._headerNames = Object.create(null);
        #|      if (opts.headers && typeof opts.headers === 'object') {
        #|        for (const [k, v] of Object.entries(opts.headers)) {
        #|          if (v !== undefined) this.setHeader(k, v);
        #|        }
        #|      }
        #|      this._bodyChunks = [];
        #|      this._sent = false;
        #|      this._aborted = false;
        #|      this.destroyed = false;
        #|      this.socket = null;
        #|      this._timeoutTimer = null;
        #|      if (typeof callback === 'function') this.once('response', callback);
        #|      if (Number(opts.timeout) > 0) this.setTimeout(Number(opts.timeout));
        #|    }
        #|    setHeader(name, value) {
        #|      const low = String(name).toLowerCase();
        #|      this._headerNames[low] = String(name);
        #|      this._headers[low] = value;
        #|      return this;
        #|    }
        #|    getHeader(name) { return this._headers[String(name).toLowerCase()]; }
        #|    removeHeader(name) {
        #|      const low = String(name).toLowerCase();
        #|      delete this._headers[low];
        #|      delete this._headerNames[low];
        #|    }
        #|    setTimeout(ms, cb) {
        #|      if (typeof cb === 'function') this.once('timeout', cb);
        #|      if (this._timeoutTimer) { clearTimeout(this._timeoutTimer); this._timeoutTimer = null; }
        #|      if (Number(ms) > 0) {
        #|        this._timeoutTimer = setTimeout(() => {
        #|          this.emit('timeout');
        #|        }, Number(ms));
        #|      }
        #|      return this;
        #|    }
        #|    _clearTimeout() {
        #|      if (this._timeoutTimer) { clearTimeout(this._timeoutTimer); this._timeoutTimer = null; }
        #|    }
        #|    _write(chunk, enc, cb) {
        #|      if (this._aborted || this.destroyed) { cb(); return; }
        #|      this._bodyChunks.push(toByteBuf(chunk, enc));
        #|      cb();
        #|    }
        #|    _final(cb) {
        #|      this._flushRequest();
        #|      cb();
        #|    }
        #|    abort() { this.destroy(); }
        #|    destroy(err) {
        #|      if (this.destroyed) return this;
        #|      this.destroyed = true;
        #|      this._aborted = true;
        #|      this._clearTimeout();
        #|      if (this.socket && !this.socket.destroyed) this.socket.destroy();
        #|      if (err) this.emit('error', err);
        #|      this.emit('close');
        #|      return this;
        #|    }
        #|    _flushRequest() {
        #|      if (this._sent || this._aborted || this.destroyed) return;
        #|      this._sent = true;
        #|      const bodyBuf = this._bodyChunks.length > 0 ? BufferImpl.concat(this._bodyChunks) : BufferImpl.alloc(0);
        #|      const hdrs = Object.create(null);
        #|      const names = Object.create(null);
        #|      for (const k of Object.keys(this._headers)) {
        #|        hdrs[k] = this._headers[k];
        #|        names[k] = this._headerNames[k] || k;
        #|      }
        #|      // emoon's zlib shim has no raw deflate/inflate streams, so never
        #|      // negotiate WebSocket extensions. Without this the DSH Host's ws
        #|      // server enables permessage-deflate for the desktop main client
        #|      // and throws `zlib.createDeflateRaw is not a function`, dropping
        #|      // the compressed message (observed as a Linux boot timeout).
        #|      if (hdrs['upgrade'] && String(hdrs['upgrade']).toLowerCase() === 'websocket') {
        #|        delete hdrs['sec-websocket-extensions'];
        #|        delete names['sec-websocket-extensions'];
        #|      }
        #|      if (!hdrs['host']) {
        #|        const defPort = this.protocol === 'https:' ? 443 : 80;
        #|        const hostFmt = (this.host.includes(':') && !this.host.startsWith('[')) ? `[${this.host}]` : this.host;
        #|        hdrs['host'] = this.port === defPort ? hostFmt : `${hostFmt}:${this.port}`;
        #|        names['host'] = 'Host';
        #|      }
        #|      if (!hdrs['connection']) {
        #|        hdrs['connection'] = hdrs['upgrade'] ? 'Upgrade' : 'close';
        #|        names['connection'] = 'Connection';
        #|      }
        #|      if (bodyBuf.length > 0 && !hdrs['content-length'] && !hdrs['transfer-encoding']) {
        #|        hdrs['content-length'] = String(bodyBuf.length);
        #|        names['content-length'] = 'Content-Length';
        #|      }
        #|      const hasCtl = (s) => /[\r\n\0]/.test(String(s));
        #|      if (hasCtl(this.method) || hasCtl(this.path)) {
        #|        this.destroy(new TypeError('Invalid characters in HTTP request line'));
        #|        return;
        #|      }
        #|      let head = `${this.method} ${this.path} HTTP/1.1\r\n`;
        #|      for (const k of Object.keys(hdrs)) {
        #|        const hName = names[k];
        #|        if (hasCtl(hName)) {
        #|          this.destroy(new TypeError('Invalid characters in HTTP header name'));
        #|          return;
        #|        }
        #|        const v = hdrs[k];
        #|        if (Array.isArray(v)) {
        #|          for (const item of v) {
        #|            if (hasCtl(item)) {
        #|              this.destroy(new TypeError('Invalid characters in HTTP header value'));
        #|              return;
        #|            }
        #|            head += `${hName}: ${String(item)}\r\n`;
        #|          }
        #|        } else {
        #|          if (hasCtl(v)) {
        #|            this.destroy(new TypeError('Invalid characters in HTTP header value'));
        #|            return;
        #|          }
        #|          head += `${hName}: ${String(v)}\r\n`;
        #|        }
        #|      }
        #|      head += '\r\n';
        #|      const headBuf = BufferImpl.from(head, 'utf8');
        #|      const payload = bodyBuf.length > 0 ? BufferImpl.concat([headBuf, bodyBuf]) : headBuf;
        #|      const sock = netConnect({ host: this.host, port: this.port });
        #|      this.socket = sock;
        #|      let rawBuf = BufferImpl.alloc(0);
        #|      let headersParsed = false;
        #|      let res = null;
        #|      let isChunked = false;
        #|      let contentLength = null;
        #|      let bodyReceived = 0;
        #|      let chunkBuf = BufferImpl.alloc(0);
        #|      let responseEnded = false;
        #|      const finishResponse = () => {
        #|        if (responseEnded) return;
        #|        responseEnded = true;
        #|        this._clearTimeout();
        #|        if (res) {
        #|          res.complete = true;
        #|          res.push(null);
        #|        }
        #|        if (!sock.destroyed) sock.destroy();
        #|      };
        #|      const feedChunked = (extra) => {
        #|        if (extra && extra.length > 0) chunkBuf = chunkBuf.length > 0 ? BufferImpl.concat([chunkBuf, extra]) : extra;
        #|        while (chunkBuf.length > 0) {
        #|          const crlf = findCrlf(chunkBuf, 0);
        #|          if (crlf < 0) break;
        #|          const sizeLine = chunkBuf.slice(0, crlf).toString('utf8').split(';')[0].trim();
        #|          if (!/^[0-9a-fA-F]+$/.test(sizeLine)) {
        #|            this.destroy(new Error('Invalid HTTP chunk size'));
        #|            return;
        #|          }
        #|          const chunkSize = parseInt(sizeLine, 16);
        #|          if (!Number.isSafeInteger(chunkSize) || chunkSize < 0) {
        #|            this.destroy(new Error('Invalid HTTP chunk size'));
        #|            return;
        #|          }
        #|          if (chunkSize === 0) {
        #|            finishResponse();
        #|            return;
        #|          }
        #|          const need = crlf + 2 + chunkSize + 2;
        #|          if (chunkBuf.length < need) break;
        #|          if (chunkBuf[crlf + 2 + chunkSize] !== 13 || chunkBuf[crlf + 2 + chunkSize + 1] !== 10) {
        #|            this.destroy(new Error('Invalid HTTP chunk terminator'));
        #|            return;
        #|          }
        #|          const piece = chunkBuf.slice(crlf + 2, crlf + 2 + chunkSize);
        #|          chunkBuf = chunkBuf.slice(need);
        #|          if (piece.length > 0) res.push(piece);
        #|        }
        #|      };
        #|      const feedBody = (piece) => {
        #|        if (responseEnded || !res) return;
        #|        if (isChunked) {
        #|          feedChunked(piece);
        #|          return;
        #|        }
        #|        if (piece && piece.length > 0) {
        #|          if (contentLength !== null) {
        #|            const rem = contentLength - bodyReceived;
        #|            const take = piece.length > rem ? piece.slice(0, rem) : piece;
        #|            if (take.length > 0) {
        #|              bodyReceived += take.length;
        #|              res.push(take);
        #|            }
        #|            if (bodyReceived >= contentLength) finishResponse();
        #|          } else {
        #|            bodyReceived += piece.length;
        #|            res.push(piece);
        #|          }
        #|        }
        #|      };
        #|      const onSockData = (chunk) => {
        #|        const buf = BufferImpl.isBuffer(chunk) ? chunk : BufferImpl.from(chunk);
        #|        if (!headersParsed) {
        #|          rawBuf = rawBuf.length > 0 ? BufferImpl.concat([rawBuf, buf]) : buf;
        #|          while (!headersParsed) {
        #|            const endIdx = findHeaderEnd(rawBuf);
        #|            if (endIdx < 0) return;
        #|            const headStr = rawBuf.slice(0, endIdx).toString('utf8');
        #|            const rest = rawBuf.slice(endIdx + 4);
        #|            const lines = headStr.split('\r\n');
        #|            const statusLine = lines[0] || '';
        #|            const m = /^HTTP\/(\d+\.\d+)\s+(\d+)(?:\s+(.*))?$/.exec(statusLine);
        #|            const httpVersion = m ? m[1] : '1.1';
        #|            const statusCode = m ? Number(m[2]) : 200;
        #|            const statusMessage = m && m[3] ? m[3] : '';
        #|            if (statusCode >= 100 && statusCode < 200 && statusCode !== 101) {
        #|              rawBuf = rest;
        #|              continue;
        #|            }
        #|            headersParsed = true;
        #|            rawBuf = BufferImpl.alloc(0);
        #|            const resHeaders = Object.create(null);
        #|            const rawHeaders = [];
        #|            for (let i = 1; i < lines.length; i++) {
        #|              const line = lines[i];
        #|              const colon = line.indexOf(':');
        #|              if (colon <= 0) continue;
        #|              const kRaw = line.slice(0, colon).trim();
        #|              const vRaw = line.slice(colon + 1).trim();
        #|              rawHeaders.push(kRaw, vRaw);
        #|              const kLow = kRaw.toLowerCase();
        #|              if (kLow === 'set-cookie') {
        #|                if (Array.isArray(resHeaders[kLow])) resHeaders[kLow].push(vRaw);
        #|                else resHeaders[kLow] = [vRaw];
        #|              } else if (resHeaders[kLow] !== undefined) {
        #|                resHeaders[kLow] = resHeaders[kLow] + ', ' + vRaw;
        #|              } else {
        #|                resHeaders[kLow] = vRaw;
        #|              }
        #|            }
        #|            res = new Readable();
        #|            res.httpVersion = httpVersion;
        #|            res.statusCode = statusCode;
        #|            res.statusMessage = statusMessage;
        #|            res.headers = resHeaders;
        #|            res.rawHeaders = rawHeaders;
        #|            res.socket = sock;
        #|            res.complete = false;
        #|            if (statusCode === 101 && this.listenerCount('upgrade') > 0) {
        #|              this._clearTimeout();
        #|              sock.off('data', onSockData);
        #|              sock.off('end', onSockEnd);
        #|              sock.off('error', onSockErr);
        #|              sock.off('close', onSockClose);
        #|              this.emit('upgrade', res, sock, rest);
        #|              return;
        #|            }
        #|            const te = String(resHeaders['transfer-encoding'] || '').toLowerCase();
        #|            isChunked = te.includes('chunked');
        #|            const rawCl = resHeaders['content-length'] !== undefined ? String(resHeaders['content-length']).trim() : '';
        #|            if (!isChunked && rawCl !== '') {
        #|              const cl = Number(rawCl);
        #|              if (Number.isFinite(cl) && cl >= 0) contentLength = cl;
        #|            }
        #|            this.emit('response', res);
        #|            if (this.method === 'HEAD' || statusCode === 204 || statusCode === 304 || contentLength === 0) {
        #|              finishResponse();
        #|              return;
        #|            }
        #|            if (rest.length > 0) feedBody(rest);
        #|          }
        #|        } else {
        #|          feedBody(buf);
        #|        }
        #|      };
        #|      const onSockEnd = () => {
        #|        if (headersParsed) finishResponse();
        #|        else if (!this.destroyed) this.destroy(new Error('socket hang up'));
        #|      };
        #|      const onSockErr = (err) => {
        #|        this._clearTimeout();
        #|        if (!this.destroyed) {
        #|          this.destroyed = true;
        #|          this.emit('error', err);
        #|          this.emit('close');
        #|        }
        #|      };
        #|      const onSockClose = () => {
        #|        if (headersParsed && !responseEnded) finishResponse();
        #|      };
        #|      sock.on('data', onSockData);
        #|      sock.on('end', onSockEnd);
        #|      sock.on('error', onSockErr);
        #|      sock.on('close', onSockClose);
        #|      sock.once('connect', () => {
        #|        if (!this.destroyed && !sock.destroyed) {
        #|          sock.write(payload);
        #|        }
        #|      });
        #|    }
        #|  }
        #|  function httpRequest(urlOrOpts, optsOrCb, cb) {
        #|    const { opts, callback } = parseHttpRequestArgs(urlOrOpts, optsOrCb, cb);
        #|    return new HttpClientRequest(opts, callback);
        #|  }
        #|  function httpGet(urlOrOpts, optsOrCb, cb) {
        #|    const req = httpRequest(urlOrOpts, optsOrCb, cb);
        #|    req.end();
        #|    return req;
        #|  }
        #|  class ServerResponseShim extends Writable {
        #|    constructor(req) {
        #|      super();
        #|      this.req = req;
        #|      this.statusCode = 200;
        #|      this.statusMessage = undefined;
        #|      this.headersSent = false;
        #|      this.finished = false;
        #|      this.writableEnded = false;
        #|      this._headers = {};
        #|      this.sendDate = true;
        #|      this.socket = req ? req.socket : null;
        #|    }
        #|    setHeader(name, value) { this._headers[String(name).toLowerCase()] = value; return this; }
        #|    appendHeader(name, value) {
        #|      const key = String(name).toLowerCase();
        #|      const prev = this._headers[key];
        #|      const add = Array.isArray(value) ? value : [value];
        #|      this._headers[key] = prev === undefined ? add : (Array.isArray(prev) ? prev.concat(add) : [prev].concat(add));
        #|      return this;
        #|    }
        #|    getHeader(name) { return this._headers[String(name).toLowerCase()]; }
        #|    getHeaders() { return { ...this._headers }; }
        #|    hasHeader(name) { return Object.prototype.hasOwnProperty.call(this._headers, String(name).toLowerCase()); }
        #|    removeHeader(name) { delete this._headers[String(name).toLowerCase()]; }
        #|    flushHeaders() { this.headersSent = true; }
        #|    writeHead(statusCode, statusMessage, headers) {
        #|      this.statusCode = statusCode;
        #|      if (typeof statusMessage === 'object' && statusMessage !== null) { headers = statusMessage; statusMessage = undefined; }
        #|      if (typeof statusMessage === 'string') this.statusMessage = statusMessage;
        #|      if (headers && typeof headers === 'object') {
        #|        if (Array.isArray(headers)) {
        #|          for (let i = 0; i + 1 < headers.length; i += 2) this.setHeader(headers[i], headers[i + 1]);
        #|        } else {
        #|          for (const k of Object.keys(headers)) this.setHeader(k, headers[k]);
        #|        }
        #|      }
        #|      this.headersSent = true;
        #|      return this;
        #|    }
        #|  }
        #|  const httpMod = {
        #|    METHODS: ['GET', 'HEAD', 'POST', 'PUT', 'DELETE', 'CONNECT', 'OPTIONS', 'TRACE', 'PATCH'],
        #|    STATUS_CODES: { 101: 'Switching Protocols', 200: 'OK', 201: 'Created', 204: 'No Content', 301: 'Moved Permanently', 302: 'Found', 304: 'Not Modified', 400: 'Bad Request', 401: 'Unauthorized', 403: 'Forbidden', 404: 'Not Found', 500: 'Internal Server Error' },
        #|    Agent: HttpAgent,
        #|    globalAgent: new HttpAgent(),
        #|    Server: EventEmitter,
        #|    ServerResponse: ServerResponseShim,
        #|    IncomingMessage: Readable,
        #|    ClientRequest: HttpClientRequest,
        #|    request: httpRequest,
        #|    get: httpGet,
        #|    createServer: (options, listener) => { if (typeof options === 'function') { listener = options; options = {}; } return new EmoonHttpServer(options, listener); },
        #|    validateHeaderName: (name) => { if (typeof name !== 'string' || !/^[!#$%&'*+.^_`|~0-9A-Za-z-]+$/.test(name)) { const e = new TypeError('Header name must be a valid HTTP token ["' + String(name) + '"]'); e.code = 'ERR_INVALID_HTTP_TOKEN'; throw e; } },
        #|    validateHeaderValue: (name, value) => { if (value === undefined) { const e = new TypeError('Header content for "' + String(name) + '" is undefined'); e.code = 'ERR_HTTP_INVALID_HEADER_VALUE'; throw e; } const s = String(value); if (/[^\t\x20-\x7e\x80-\xff]/.test(s)) { const e = new TypeError('Invalid character in header content ["' + String(name) + '"]'); e.code = 'ERR_INVALID_CHAR'; throw e; } },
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
        #|    randomFillSync(buffer, offset = 0, size) {
        #|      let view;
        #|      if (buffer instanceof ArrayBuffer) view = new Uint8Array(buffer);
        #|      else if (ArrayBuffer.isView(buffer)) view = new Uint8Array(buffer.buffer, buffer.byteOffset, buffer.byteLength);
        #|      else throw new TypeError('The "buf" argument must be an instance of Buffer, TypedArray, or DataView');
        #|      const off = Number(offset) || 0;
        #|      const len = size === undefined ? view.length - off : (Number(size) || 0);
        #|      if (off < 0 || off > view.length) throw new RangeError('The value of "offset" is out of range');
        #|      if (len < 0 || off + len > view.length) throw new RangeError('The value of "size" is out of range');
        #|      if (len > 0) {
        #|        const bytes = cryptoMod.randomBytes(len);
        #|        view.set(new Uint8Array(bytes.buffer, bytes.byteOffset, len), off);
        #|      }
        #|      return buffer;
        #|    },
        #|    randomFill(buffer, offset, size, callback) {
        #|      let cb = callback;
        #|      let off = offset;
        #|      let len = size;
        #|      if (typeof offset === 'function') { cb = offset; off = 0; len = undefined; }
        #|      else if (typeof size === 'function') { cb = size; len = undefined; }
        #|      if (typeof cb !== 'function') throw new TypeError('The "callback" argument must be of type function');
        #|      setTimeout(() => {
        #|        try { cryptoMod.randomFillSync(buffer, off, len); cb(null, buffer); }
        #|        catch (e) { cb(e); }
        #|      }, 0);
        #|      return buffer;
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
        #|  const emoonServers = new Map();
        #|  const emoonServerSockets = new Map();
        #|  const EMOON_STATUS_TEXT = { 101: 'Switching Protocols', 200: 'OK', 201: 'Created', 202: 'Accepted', 204: 'No Content', 206: 'Partial Content', 301: 'Moved Permanently', 302: 'Found', 303: 'See Other', 304: 'Not Modified', 307: 'Temporary Redirect', 308: 'Permanent Redirect', 400: 'Bad Request', 401: 'Unauthorized', 403: 'Forbidden', 404: 'Not Found', 405: 'Method Not Allowed', 408: 'Request Timeout', 409: 'Conflict', 413: 'Payload Too Large', 415: 'Unsupported Media Type', 422: 'Unprocessable Entity', 429: 'Too Many Requests', 500: 'Internal Server Error', 502: 'Bad Gateway', 503: 'Service Unavailable', 504: 'Gateway Timeout' };
        #|  function emoonStatusText(code) { return EMOON_STATUS_TEXT[code] || 'Status'; }
        #|  function emoonBuf(chunk, encoding) {
        #|    if (chunk === undefined || chunk === null) return BufferImpl.alloc(0);
        #|    if (BufferImpl.isBuffer(chunk)) return chunk;
        #|    if (chunk instanceof Uint8Array) return BufferImpl.from(chunk);
        #|    if (typeof chunk === 'string') return BufferImpl.from(chunk, typeof encoding === 'string' ? encoding : 'utf8');
        #|    return BufferImpl.from(String(chunk), 'utf8');
        #|  }
        #|  function emoonFindBytes(buf, needle) {
        #|    const pat = BufferImpl.from(needle, 'latin1');
        #|    const limit = buf.length - pat.length;
        #|    for (let i = 0; i <= limit; i++) {
        #|      let ok = true;
        #|      for (let j = 0; j < pat.length; j++) { if (buf[i + j] !== pat[j]) { ok = false; break; } }
        #|      if (ok) return i;
        #|    }
        #|    return -1;
        #|  }
        #|  const EMOON_HEADER_NAME_RE = /^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$/;
        #|  const EMOON_BAD_HEADER_VALUE_RE = /[\x00-\x08\x0a-\x1f\x7f]/;
        #|  function emoonHeaderNameValid(name) { return typeof name === 'string' && EMOON_HEADER_NAME_RE.test(name); }
        #|  function emoonValidateHeaderName(name) {
        #|    if (!emoonHeaderNameValid(name)) { const e = new TypeError('Header name must be a valid HTTP token ["' + String(name) + '"]'); e.code = 'ERR_INVALID_HTTP_TOKEN'; throw e; }
        #|  }
        #|  function emoonValidateHeaderValue(name, value) {
        #|    if (value === undefined) { const e = new TypeError('Header content for "' + String(name) + '" is undefined'); e.code = 'ERR_HTTP_INVALID_HEADER_VALUE'; throw e; }
        #|    const values = Array.isArray(value) ? value : [value];
        #|    for (const item of values) {
        #|      if (typeof item !== 'string' && typeof item !== 'number') { const e = new TypeError('Header content for "' + String(name) + '" must be a string, number, or array of those'); e.code = 'ERR_INVALID_ARG_TYPE'; throw e; }
        #|      if (EMOON_BAD_HEADER_VALUE_RE.test(String(item))) { const e = new TypeError('Invalid character in header content ["' + String(name) + '"]'); e.code = 'ERR_INVALID_CHAR'; throw e; }
        #|    }
        #|  }
        #|  function emoonValidateStatusMessage(msg) {
        #|    if (msg === undefined) return;
        #|    if (typeof msg !== 'string') { const e = new TypeError('Status message must be a string'); e.code = 'ERR_INVALID_ARG_TYPE'; throw e; }
        #|    if (EMOON_BAD_HEADER_VALUE_RE.test(msg)) { const e = new TypeError('Invalid character in statusMessage'); e.code = 'ERR_INVALID_CHAR'; throw e; }
        #|  }
        #|  function emoonFdWrite(fd, buf) {
        #|    if (!buf || buf.length === 0) return true;
        #|    if (typeof rawFdWriteB64 !== 'function') return false;
        #|    return rawFdWriteB64(JSON.stringify([Number(fd), BufferImpl.from(buf).toString('base64')])) === 'true';
        #|  }
        #|  class EmoonIncomingMessage extends Readable {
        #|    constructor(socket) {
        #|      super();
        #|      this.socket = socket; this.connection = socket;
        #|      this.httpVersion = '1.1'; this.httpVersionMajor = 1; this.httpVersionMinor = 1;
        #|      this.method = null; this.url = ''; this.headers = {}; this.rawHeaders = [];
        #|      this.trailers = {}; this.rawTrailers = [];
        #|      this.complete = false; this.aborted = false;
        #|      this._bodyQueue = []; this._bodyEnded = false; this._bodyError = null; this._bodyWaiters = []; this._paused = false;
        #|    }
        #|    _pushBody(chunk) {
        #|      if (this._bodyEnded) return;
        #|      if (chunk === null) { this.complete = true; this._bodyEnded = true; this._notifyBody(); this.emit('end'); return; }
        #|      const value = this._encoding ? emoonBuf(chunk).toString(this._encoding) : emoonBuf(chunk);
        #|      this._bodyQueue.push(value);
        #|      this._notifyBody();
        #|      this._drain();
        #|    }
        #|    _notifyBody() { const ws = this._bodyWaiters.splice(0); for (const w of ws) w(); }
        #|    _drain() { if (!this._paused) { while (this._bodyQueue.length > 0 && this.listenerCount('data') > 0) this.emit('data', this._bodyQueue.shift()); } }
        #|    on(ev, fn) { const r = super.on(ev, fn); if (ev === 'data') this._drain(); return r; }
        #|    addListener(ev, fn) { return this.on(ev, fn); }
        #|    pause() { this._paused = true; return this; }
        #|    resume() { this._paused = false; this._drain(); return this; }
        #|    setEncoding(enc) { this._encoding = enc; return this; }
        #|    destroy(err) { if (err) this.emit('error', err); this._bodyEnded = true; this._notifyBody(); this.emit('close'); return this; }
        #|    [Symbol.asyncIterator]() {
        #|      const self = this;
        #|      return {
        #|        async next() {
        #|          while (true) {
        #|            if (self._bodyQueue.length > 0) return { value: self._bodyQueue.shift(), done: false };
        #|            if (self._bodyError) throw self._bodyError;
        #|            if (self._bodyEnded) return { value: undefined, done: true };
        #|            await new Promise((resolve) => self._bodyWaiters.push(resolve));
        #|          }
        #|        },
        #|        async return() { self.resume(); return { value: undefined, done: true }; },
        #|        async throw(e) { throw e; },
        #|      };
        #|    }
        #|  }
        #|  class EmoonServerResponse extends Writable {
        #|    constructor(req, socket) {
        #|      super({});
        #|      this.req = req; this.socket = socket; this.connection = socket;
        #|      this.statusCode = 200; this.statusMessage = undefined;
        #|      this.headersSent = false; this.sendDate = true; this.finished = false;
        #|      this.writableEnded = false; this._headers = {}; this._headersWritten = false; this._chunked = false;
        #|      this._endedFrames = false; this._isHead = req && req.method === 'HEAD';
        #|      this._write = (chunk, enc, cb) => { try { this._writeBody(emoonBuf(chunk, enc)); cb(); } catch (e) { cb(e); } };
        #|      this._final = (cb) => { try { this._finishResponse(); cb(); } catch (e) { cb(e); } };
        #|    }
        #|    setHeader(name, value) {
        #|      const rawName = String(name);
        #|      emoonValidateHeaderName(rawName);
        #|      emoonValidateHeaderValue(rawName, value);
        #|      this._headers[rawName.toLowerCase()] = value;
        #|      return this;
        #|    }
        #|    appendHeader(name, value) {
        #|      const rawName = String(name);
        #|      emoonValidateHeaderName(rawName);
        #|      emoonValidateHeaderValue(rawName, value);
        #|      const key = rawName.toLowerCase();
        #|      const prev = this._headers[key];
        #|      const add = Array.isArray(value) ? value : [value];
        #|      this._headers[key] = prev === undefined ? add : (Array.isArray(prev) ? prev.concat(add) : [prev].concat(add));
        #|      return this;
        #|    }
        #|    getHeader(name) { return this._headers[String(name).toLowerCase()]; }
        #|    getHeaders() { return Object.assign({}, this._headers); }
        #|    hasHeader(name) { return Object.prototype.hasOwnProperty.call(this._headers, String(name).toLowerCase()); }
        #|    removeHeader(name) { delete this._headers[String(name).toLowerCase()]; }
        #|    flushHeaders() { this._ensureHeaders(); }
        #|    writeHead(statusCode, statusMessage, headers) {
        #|      if (!Number.isInteger(statusCode) || statusCode < 100 || statusCode > 999) { const e = new RangeError('Invalid status code: ' + String(statusCode)); e.code = 'ERR_HTTP_INVALID_STATUS_CODE'; throw e; }
        #|      this.statusCode = statusCode;
        #|      if (typeof statusMessage === 'object' && statusMessage !== null) { headers = statusMessage; statusMessage = undefined; }
        #|      if (typeof statusMessage === 'string') { emoonValidateStatusMessage(statusMessage); this.statusMessage = statusMessage; }
        #|      if (headers && typeof headers === 'object') {
        #|        if (Array.isArray(headers)) { for (let i = 0; i + 1 < headers.length; i += 2) this.setHeader(headers[i], headers[i + 1]); }
        #|        else { for (const k of Object.keys(headers)) this.setHeader(k, headers[k]); }
        #|      }
        #|      this.headersSent = true;
        #|      return this;
        #|    }
        #|    _ensureHeaders(knownLength) {
        #|      if (this._headersWritten) return;
        #|      this._headersWritten = true; this.headersSent = true;
        #|      emoonValidateStatusMessage(this.statusMessage);
        #|      const headers = {};
        #|      for (const k of Object.keys(this._headers)) {
        #|        emoonValidateHeaderName(k);
        #|        emoonValidateHeaderValue(k, this._headers[k]);
        #|        headers[k] = this._headers[k];
        #|      }
        #|      if (!('date' in headers) && this.sendDate) headers['date'] = new Date().toUTCString();
        #|      if (!('connection' in headers)) headers['connection'] = 'close';
        #|      let chunked = false;
        #|      if (!('content-length' in headers) && !('transfer-encoding' in headers)) {
        #|        if (knownLength !== undefined && knownLength !== null) headers['content-length'] = String(knownLength);
        #|        else { headers['transfer-encoding'] = 'chunked'; chunked = true; }
        #|      }
        #|      this._chunked = chunked;
        #|      const code = Number(this.statusCode) || 200;
        #|      if (envObj.EMOON_IPC_DIAGNOSTICS === '1') console.log('emoon-http-server-response status=' + String(code) + ' fd=' + String(this.socket.fd));
        #|      let head = 'HTTP/1.1 ' + code + ' ' + (this.statusMessage || emoonStatusText(code)) + '\r\n';
        #|      for (const k of Object.keys(headers)) {
        #|        const v = headers[k];
        #|        if (Array.isArray(v)) { for (const item of v) head += k + ': ' + String(item) + '\r\n'; }
        #|        else head += k + ': ' + String(v) + '\r\n';
        #|      }
        #|      head += '\r\n';
        #|      const buf = BufferImpl.from(head, 'utf8');
        #|      if (emoonFdWrite(this.socket.fd, buf)) this.socket.bytesWritten += buf.length; else this.socket.destroy(new Error('response write failed'));
        #|    }
        #|    _writeBody(buf) {
        #|      if (this._endedFrames) return;
        #|      if (!this._headersWritten) this._ensureHeaders();
        #|      if (this._isHead || !buf || buf.length === 0) return;
        #|      if (this._chunked) {
        #|        const piece = BufferImpl.concat([BufferImpl.from(buf.length.toString(16) + '\r\n', 'utf8'), buf, BufferImpl.from('\r\n', 'utf8')]);
        #|        if (emoonFdWrite(this.socket.fd, piece)) this.socket.bytesWritten += piece.length;
        #|      } else if (emoonFdWrite(this.socket.fd, buf)) this.socket.bytesWritten += buf.length;
        #|    }
        #|    _finishResponse() {
        #|      if (this._endedFrames) return;
        #|      if (!this._headersWritten) this._ensureHeaders(0);
        #|      if (this._chunked && !this._isHead) { const tail = BufferImpl.from('0\r\n\r\n', 'utf8'); if (emoonFdWrite(this.socket.fd, tail)) this.socket.bytesWritten += tail.length; }
        #|      this._endedFrames = true; this.finished = true; this.headersSent = true; this.writableEnded = true;
        #|      if (envObj.EMOON_IPC_DIAGNOSTICS === '1') console.log('emoon-http-server-response-end fd=' + String(this.socket.fd) + ' bytes=' + String(this.socket.bytesWritten || 0));
        #|      this.emit('close');
        #|      this.socket.destroy();
        #|    }
        #|    end(chunk, enc, cb) {
        #|      if (typeof chunk === 'function') { cb = chunk; chunk = undefined; enc = undefined; }
        #|      else if (typeof enc === 'function') { cb = enc; enc = undefined; }
        #|      this.writableEnded = true;
        #|      return super.end(chunk, enc, cb);
        #|    }
        #|    addTrailers() {}
        #|    writeContinue() {}
        #|    setTimeout() { return this; }
        #|    destroy(err) { if (err) this.emit('error', err); this.emit('close'); if (this.socket) this.socket.destroy(err); return this; }
        #|  }
        #|  class EmoonHttpSocket extends EventEmitter {
        #|    constructor(server, fd) {
        #|      super();
        #|      this.server = server; this.fd = fd; this.destroyed = false;
        #|      this.readable = true; this.writable = true; this.bytesRead = 0; this.bytesWritten = 0;
        #|      this.readableEnded = false; this.writableEnded = false; this.writableFinished = false; this.corked = 0;
        #|      this._writableState = { length: 0, needDrain: false, corked: 0, errored: null, destroyed: false, writable: true, finished: false };
        #|      this._readableState = { length: 0, flowing: true, paused: false, objectMode: false };
        #|      this.remoteAddress = '127.0.0.1'; this.remotePort = 0; this.remoteFamily = 'IPv4';
        #|      this._rawMode = false; this._rawQueue = []; this._paused = false; this._pending = []; this._parser = null;
        #|      this._key = String(fd);
        #|      server._connections.add(this);
        #|      emoonServerSockets.set(this._key, this);
        #|    }
        #|    setNoDelay() { return this; } setKeepAlive() { return this; } setEncoding(enc) { this._encoding = enc; return this; } ref() { return this; } unref() { return this; }
        #|    cork() { this.corked++; this._writableState.corked++; }
        #|    uncork() { if (this.corked > 0) this.corked--; if (this._writableState.corked > 0) this._writableState.corked--; }
        #|    setTimeout(ms, cb) { if (typeof cb === 'function') this.once('timeout', cb); return this; }
        #|    pause() { this._paused = true; return this; }
        #|    resume() { this._paused = false; const list = this._pending.splice(0); for (const c of list) this._deliver(c); return this; }
        #|    unshift(chunk) {
        #|      const buf = BufferImpl.from(chunk);
        #|      this._unshifted = this._unshifted ? BufferImpl.concat([buf, this._unshifted]) : buf;
        #|      return true;
        #|    }
        #|    on(ev, fn) {
        #|      const r = super.on(ev, fn);
        #|      if (ev === 'data' && this._unshifted) {
        #|        const pending = this._unshifted;
        #|        this._unshifted = null;
        #|        const self = this;
        #|        Promise.resolve().then(() => { if (!self.destroyed) self._deliver(pending); });
        #|      }
        #|      if (ev === 'data' && this._rawMode && this._rawQueue.length > 0) {
        #|        const queued = this._rawQueue.splice(0);
        #|        const self = this;
        #|        Promise.resolve().then(() => { for (const c of queued) { if (self.destroyed) break; self._deliver(c); } });
        #|      }
        #|      return r;
        #|    }
        #|    _deliver(chunk) {
        #|      if (this.destroyed) return;
        #|      if (this._paused) { this._pending.push(chunk); return; }
        #|      if (this._rawMode) {
        #|        if (this.listenerCount('data') === 0) { this._rawQueue.push(chunk); return; }
        #|        if (envObj.EMOON_IPC_DIAGNOSTICS === '1') console.log('emoon-host-ws: recv bytes=' + chunk.length);
        #|        this.emit('data', this._encoding ? chunk.toString(this._encoding) : chunk);
        #|      }
        #|      else if (this._parser) emoonFeedHttp(this, chunk);
        #|    }
        #|    write(chunk, encoding, cb) {
        #|      if (typeof encoding === 'function') { cb = encoding; encoding = undefined; }
        #|      if (this.destroyed) { if (typeof cb === 'function') cb(new Error('This socket has been ended')); return false; }
        #|      const buf = emoonBuf(chunk, encoding);
        #|      if (this._rawMode && envObj.EMOON_IPC_DIAGNOSTICS === '1') console.log('emoon-host-ws: send bytes=' + buf.length);
        #|      if (buf.length > 0) {
        #|        if (!emoonFdWrite(this.fd, buf)) { this.destroy(new Error('write failed')); if (typeof cb === 'function') cb(new Error('write failed')); return false; }
        #|        this.bytesWritten += buf.length;
        #|      }
        #|      if (typeof cb === 'function') setTimeout(cb, 0);
        #|      return true;
        #|    }
        #|    end(chunk, encoding, cb) {
        #|      if (typeof chunk === 'function') { cb = chunk; chunk = undefined; encoding = undefined; }
        #|      else if (typeof encoding === 'function') { cb = encoding; encoding = undefined; }
        #|      if (chunk !== undefined && chunk !== null) this.write(chunk, encoding);
        #|      if (typeof cb === 'function') this.once('finish', cb);
        #|      this.writable = false;
        #|      const self = this;
        #|      setTimeout(() => { if (!self.destroyed) { self.emit('finish'); self.destroy(); } }, 0);
        #|      return this;
        #|    }
        #|    destroy(err) {
        #|      if (this.destroyed) return this;
        #|      if (this._rawMode && envObj.EMOON_IPC_DIAGNOSTICS === '1') { const __st = err && err.stack ? String(err.stack) : String(new Error('destroy-called').stack || ''); console.log('emoon-host-ws: destroy err=' + String(err && err.message || '') + ' stack=' + __st.split('\n').slice(0, 8).join(' | ')); }
        #|      this.destroyed = true; this.readable = false; this.writable = false;
        #|      try { rawFdClose(String(this.fd)); } catch (_e) {}
        #|      emoonServerSockets.delete(this._key);
        #|      if (this.server) this.server._connections.delete(this);
        #|      if (err) { try { this.emit('error', err); } catch (_e) {} }
        #|      this.emit('close');
        #|      return this;
        #|    }
        #|  }
        #|  function emoonFeedChunkedBody(sock, p) {
        #|    while (true) {
        #|      if (p.chunkRemaining === undefined) {
        #|        const idx = emoonFindBytes(p.buf, '\r\n');
        #|        if (idx < 0) return;
        #|        const line = p.buf.slice(0, idx).toString('utf8').split(';')[0].trim();
        #|        p.buf = p.buf.slice(idx + 2);
        #|        const size = parseInt(line, 16);
        #|        if (!Number.isFinite(size) || size < 0) { sock.destroy(); return; }
        #|        if (size === 0) {
        #|          const endIdx = emoonFindBytes(p.buf, '\r\n');
        #|          p.buf = endIdx >= 0 ? p.buf.slice(endIdx + 2) : BufferImpl.alloc(0);
        #|          if (!p.reqComplete) { p.reqComplete = true; p.req._pushBody(null); }
        #|          return;
        #|        }
        #|        p.chunkRemaining = size;
        #|      }
        #|      if (p.buf.length < p.chunkRemaining + 2) return;
        #|      const part = p.buf.slice(0, p.chunkRemaining);
        #|      p.buf = p.buf.slice(p.chunkRemaining + 2);
        #|      p.req._pushBody(part);
        #|      p.chunkRemaining = undefined;
        #|    }
        #|  }
        #|  function emoonFeedHttp(sock, chunk) {
        #|    const p = sock._parser;
        #|    if (!p) return;
        #|    if (p.upgraded) { sock.emit('data', chunk); return; }
        #|    p.buf = BufferImpl.concat([p.buf, chunk]);
        #|    if (!p.headerDone) {
        #|      const idx = emoonFindBytes(p.buf, '\r\n\r\n');
        #|      if (idx < 0) { if (p.buf.length > 131072) sock.destroy(new Error('header too large')); return; }
        #|      const headText = p.buf.slice(0, idx).toString('utf8');
        #|      const rest = p.buf.slice(idx + 4);
        #|      const lines = headText.split('\r\n');
        #|      const requestLine = lines.shift() || '';
        #|      const m = /^([A-Z]+) ([^ ]+) HTTP\/(\d+)\.(\d+)$/.exec(requestLine);
        #|      if (!m) { sock.write('HTTP/1.1 400 Bad Request\r\nConnection: close\r\nContent-Length: 0\r\n\r\n'); sock.destroy(); return; }
        #|      const req = new EmoonIncomingMessage(sock);
        #|      req.method = m[1]; req.url = m[2]; req.httpVersion = m[3] + '.' + m[4]; req.httpVersionMajor = Number(m[3]); req.httpVersionMinor = Number(m[4]);
        #|      const headers = {}; const rawHeaders = [];
        #|      for (const line of lines) {
        #|        const c = line.indexOf(':'); if (c <= 0) { sock.write('HTTP/1.1 400 Bad Request\r\nConnection: close\r\nContent-Length: 0\r\n\r\n'); sock.destroy(); return; }
        #|        const name = line.slice(0, c).trim(); const value = line.slice(c + 1).trim();
        #|        if (!emoonHeaderNameValid(name)) { sock.write('HTTP/1.1 400 Bad Request\r\nConnection: close\r\nContent-Length: 0\r\n\r\n'); sock.destroy(); return; }
        #|        rawHeaders.push(name, value);
        #|        const lk = name.toLowerCase();
        #|        if (headers[lk] === undefined) headers[lk] = value;
        #|        else if (lk === 'cookie') headers[lk] += '; ' + value;
        #|        else headers[lk] += ', ' + value;
        #|      }
        #|      req.headers = headers; req.rawHeaders = rawHeaders;
        #|      const teHeader = headers['transfer-encoding'];
        #|      const clHeader = headers['content-length'];
        #|      if (teHeader !== undefined && clHeader !== undefined) { sock.write('HTTP/1.1 400 Bad Request\r\nConnection: close\r\nContent-Length: 0\r\n\r\n'); sock.destroy(); return; }
        #|      if (clHeader !== undefined) {
        #|        const clText = String(clHeader).trim();
        #|        if (!/^[0-9]+$/.test(clText)) { sock.write('HTTP/1.1 400 Bad Request\r\nConnection: close\r\nContent-Length: 0\r\n\r\n'); sock.destroy(); return; }
        #|      }
        #|      if (teHeader !== undefined) {
        #|        const teParts = String(teHeader).toLowerCase().split(',').map((s) => s.trim()).filter((s) => s.length > 0);
        #|        if (teParts.length === 0 || teParts[teParts.length - 1] !== 'chunked') { sock.write('HTTP/1.1 400 Bad Request\r\nConnection: close\r\nContent-Length: 0\r\n\r\n'); sock.destroy(); return; }
        #|      }
        #|      p.headerDone = true; p.req = req; p.buf = rest; p.reqComplete = false;
        #|      const te = String(headers['transfer-encoding'] || '').toLowerCase();
        #|      p.chunked = te.includes('chunked');
        #|      p.bodyRemaining = p.chunked ? 0 : (Number(headers['content-length']) || 0);
        #|      const upgradeHeader = String(headers.upgrade || '').toLowerCase();
        #|      const connectionHeader = String(headers.connection || '').toLowerCase();
        #|      const isUpgrade = upgradeHeader !== '' && connectionHeader.split(',').map((s) => s.trim()).includes('upgrade');
        #|      const server = sock.server;
        #|      if (isUpgrade) {
        #|        p.upgraded = true; sock._rawMode = true;
        #|        const headChunk = p.buf; p.buf = BufferImpl.alloc(0);
        #|        setTimeout(() => { if (sock.destroyed) return; if (server.listenerCount('upgrade') > 0) server.emit('upgrade', req, sock, headChunk); }, 0);
        #|        return;
        #|      }
        #|      const res = new EmoonServerResponse(req, sock);
        #|      p.res = res; sock._res = res;
        #|      try {
        #|        if (envObj.EMOON_IPC_DIAGNOSTICS === '1') console.log('emoon-http-server-request method=' + String(req.method) + ' url=' + String(req.url) + ' fd=' + String(sock.fd));
        #|        if (server.listenerCount('request') > 0) server.emit('request', req, res);
        #|        else { res.writeHead(404); res.end(); }
        #|      } catch (e) {
        #|        if (envObj.EMOON_IPC_DIAGNOSTICS === '1') console.log('emoon-http-server-handler-error ' + (e && e.stack ? String(e.stack) : String(e)));
        #|        try { if (!res.headersSent) res.writeHead(500); res.end(); } catch (_e) {}
        #|        if (server.listenerCount('clientError') > 0) server.emit('clientError', e, sock);
        #|      }
        #|    }
        #|    if (p.headerDone && p.req && !p.upgraded) {
        #|      if (p.chunked) emoonFeedChunkedBody(sock, p);
        #|      else if (p.bodyRemaining > 0) {
        #|        const take = Math.min(p.bodyRemaining, p.buf.length);
        #|        if (take > 0) { const part = p.buf.slice(0, take); p.buf = p.buf.slice(take); p.bodyRemaining -= take; p.req._pushBody(part); }
        #|        if (p.bodyRemaining === 0 && !p.reqComplete) { p.reqComplete = true; p.req._pushBody(null); }
        #|      } else if (!p.reqComplete) { p.reqComplete = true; p.req._pushBody(null); }
        #|    }
        #|  }
        #|  class EmoonHttpServer extends EventEmitter {
        #|    constructor(options, listener) {
        #|      super();
        #|      if (typeof options === 'function') { listener = options; options = {}; }
        #|      this._options = options || {};
        #|      if (typeof listener === 'function') this.on('request', listener);
        #|      this._listenerId = null; this._listenerFd = 0; this._address = null; this._connections = new Set(); this._closing = false;
        #|    }
        #|    listen(...args) {
        #|      let port = 0, host = '127.0.0.1', backlog = 511, cb = null;
        #|      if (args.length > 0 && typeof args[0] === 'object' && args[0] !== null) {
        #|        const o = args[0]; port = o.port !== undefined ? o.port : 0; host = o.host || '127.0.0.1'; backlog = o.backlog || 511; cb = args[1];
        #|      } else {
        #|        let idx = 0;
        #|        if (typeof args[idx] === 'number') { port = args[idx]; idx++; }
        #|        if (typeof args[idx] === 'string') { host = args[idx]; idx++; }
        #|        if (typeof args[idx] === 'number') { backlog = args[idx]; idx++; }
        #|        if (typeof args[idx] === 'function') cb = args[idx];
        #|      }
        #|      if (host === 'localhost' || host === '::1' || host === '::' || host === '0:0:0:0:0:0:0:1') host = '127.0.0.1';
        #|      if (typeof rawTcpListen !== 'function') { const err = new Error('emoon: TCP listen unavailable'); setTimeout(() => this.emit('error', err), 0); return this; }
        #|      const res = JSON.parse(rawTcpListen(JSON.stringify({ host: String(host), port: Number(port) || 0, backlog: Number(backlog) || 511 })));
        #|      if (!res || !res.ok) {
        #|        const err = new Error('listen EADDRINUSE: address already in use ' + host + ':' + port + ' (' + (res && res.error ? res.error : 'error') + ')');
        #|        err.code = 'EADDRINUSE';
        #|        setTimeout(() => { if (this.listenerCount('error') > 0) this.emit('error', err); if (typeof cb === 'function') cb(err); }, 0);
        #|        return this;
        #|      }
        #|      this._listenerId = res.id;
        #|      this._listenerFd = Number(res.fd) || 0;
        #|      this._address = { address: String(host), family: 'IPv4', port: Number(res.port) };
        #|      emoonServers.set(res.id, this);
        #|      setTimeout(() => { this.emit('listening'); if (typeof cb === 'function') cb(); }, 0);
        #|      return this;
        #|    }
        #|    address() { return this._address ? { address: this._address.address, family: this._address.family, port: this._address.port } : null; }
        #|    close(cb) {
        #|      this._closing = true;
        #|      if (this._listenerId !== null) { try { rawTcpListenerClose(String(this._listenerId)); } catch (_e) {} emoonServers.delete(this._listenerId); this._listenerId = null; this._listenerFd = 0; }
        #|      this.closeAllConnections();
        #|      setTimeout(() => { this.emit('close'); if (typeof cb === 'function') cb(); }, 0);
        #|      return this;
        #|    }
        #|    closeAllConnections() { for (const s of [...this._connections]) { try { s.destroy(); } catch (_e) {} } }
        #|    closeIdleConnections() {}
        #|    ref() { return this; } unref() { return this; }
        #|  }
        #|  function emoonPollTcpServers() {
        #|    let did = false;
        #|    for (const [id, server] of [...emoonServers.entries()]) {
        #|      for (let n = 0; n < 32; n++) {
        #|        const fd = Number(rawTcpAccept(String(id)));
        #|        if (!Number.isFinite(fd) || fd <= 0) break;
        #|        if (envObj.EMOON_IPC_DIAGNOSTICS === '1') console.log('emoon-http-server-accept fd=' + String(fd));
        #|        let sock;
        #|        try { sock = new EmoonHttpSocket(server, fd); } catch (_e) { try { rawFdClose(String(fd)); } catch (_e2) {} continue; }
        #|        sock._parser = { buf: BufferImpl.alloc(0), headerDone: false, req: null, res: null, reqComplete: false, bodyRemaining: 0, chunked: false, chunkRemaining: undefined, upgraded: false };
        #|        try { server.emit('connection', sock); } catch (e) { if (server.listenerCount('clientError') > 0) server.emit('clientError', e, sock); sock.destroy(); }
        #|        did = true;
        #|      }
        #|    }
        #|    for (const [key, sock] of [...emoonServerSockets.entries()]) {
        #|      if (sock.destroyed) continue;
        #|      for (let reads = 0; reads < 16; reads++) {
        #|        const res = typeof rawFdReadB64 === 'function' ? rawFdReadB64(String(sock.fd)) : 'E';
        #|        if (typeof res !== 'string' || res.length === 0) break;
        #|        if (res[0] === 'A') break;
        #|        if (res[0] === 'E') { if (sock._rawMode) { sock.emit('end'); } sock.destroy(); did = true; break; }
        #|        if (res[0] === 'X') { sock.destroy(); did = true; break; }
        #|        if (res[0] === 'D') {
        #|          const chunk = BufferImpl.from(res.slice(1), 'base64');
        #|          if (envObj.EMOON_IPC_DIAGNOSTICS === '1') console.log('emoon-http-server-recv fd=' + String(sock.fd) + ' bytes=' + chunk.length);
        #|          sock.bytesRead += chunk.length;
        #|          try { sock._deliver(chunk); } catch (e) { if (sock.server && sock.server.listenerCount('clientError') > 0) sock.server.emit('clientError', e, sock); sock.destroy(); }
        #|          did = true;
        #|          if (sock.destroyed) break;
        #|        } else break;
        #|      }
        #|    }
        #|    return did;
        #|  }
        #|  httpMod.Server = EmoonHttpServer;
        #|  httpMod.ServerResponse = EmoonServerResponse;
        #|  httpMod.IncomingMessage = EmoonIncomingMessage;
        #|  const activeHttpReqs = new Map();
        #|  globalThis.__emoonDiagAsync = () => 'http=' + activeHttpReqs.size + ' servers=' + emoonServers.size + ' sockets=' + emoonServerSockets.size + ' children=' + activeChildProcs.size + ' fdSockets=' + activeFdSockets.size;
  #|  globalThis.__emoonMainHasAsyncWork = () => activeHttpReqs.size > 0 || emoonServers.size > 0 || emoonServerSockets.size > 0;
  #|  // FDs the host should block on in poll(): registered raw-fd sockets, child
  #|  // process pipes, TCP listeners and accepted server sockets, plus the
  #|  // parent IPC channel when this process is a Node child.
  #|  globalThis.__emoonMainActiveFds = () => {
  #|    const fds = [];
  #|    for (const sock of activeFdSockets) {
  #|      if (!sock.destroyed && sock._fd !== null && sock._fd !== undefined) {
  #|        const n = Number(sock._fd);
  #|        if (n >= 3) fds.push(n);
  #|      }
  #|    }
  #|    for (const p of activeChildProcs) {
  #|      if (!p.stdoutClosed && p.stdoutFd >= 3) fds.push(Number(p.stdoutFd));
  #|      if (!p.stderrClosed && p.stderrFd >= 3) fds.push(Number(p.stderrFd));
  #|      if (p.ipcFd >= 3) fds.push(Number(p.ipcFd));
  #|    }
  #|    for (const server of emoonServers.values()) {
  #|      if (server._listenerFd >= 3) fds.push(Number(server._listenerFd));
  #|    }
  #|    for (const sock of emoonServerSockets.values()) {
  #|      if (!sock.destroyed && sock.fd >= 3) fds.push(Number(sock.fd));
  #|    }
  #|    const ch = globalThis.__emoonMainChannelFd;
  #|    if (globalThis.process && globalThis.process.connected && typeof ch === 'number' && ch >= 3) fds.push(ch);
  #|    return fds;
  #|  };
  #|  globalThis.__emoonMainHasActiveChildren = () => {
  #|    for (const p of activeChildProcs) {
  #|      if (!p.exited) return true;
  #|    }
  #|    return false;
  #|  };
  #|  globalThis.__emoonMainPollAsync = () => {
        #|    let did = false;
        #|    if (activeHttpReqs.size > 0 && typeof rawHttpPoll === 'function') {
        #|      for (const [id, entry] of [...activeHttpReqs.entries()]) {
        #|        const raw = JSON.parse(rawHttpPoll(String(id)));
        #|        if (!raw || !raw.done) continue;
        #|        did = true;
        #|        activeHttpReqs.delete(id);
        #|        if (envObj.EMOON_IPC_DIAGNOSTICS === '1') console.error('emoon-http-done url=' + String(entry.url || '') + ' ok=' + String(raw.ok) + (raw.ok ? '' : ' error=' + String(raw.error || '')));
        #|        if (entry.signal && entry.onAbort) {
        #|          entry.signal.removeEventListener('abort', entry.onAbort);
        #|        }
        #|        if (entry.aborted) continue;
        #|        if (raw.ok) {
        #|          entry.resolve(raw);
        #|        } else {
        #|          entry.reject(new Error(String(raw.error || 'emoon: HTTP request failed')));
        #|        }
        #|      }
        #|    }
        #|    if (emoonPollTcpServers()) did = true;
        #|    return did;
        #|  };
        #|  // Node's global fetch has no 30s default timeout (undici's headers timeout is 300s).
        #|  // Keep the same generous default so slow Host startup RPCs are not aborted.
        #|  function startNativeHttp({ method = 'GET', url, headers = {}, body = null, timeoutMs = 300000, followRedirects = true, signal = null }) {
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
        #|      if (envObj.EMOON_IPC_DIAGNOSTICS === '1') console.error('emoon-http-start url=' + String(url) + ' timeoutMs=' + (Number(timeoutMs) || 300000));
        #|      const id = Number(rawHttpStart(JSON.stringify({
        #|        method: String(method || 'GET').toUpperCase(),
        #|        url: String(url),
        #|        headersJson: JSON.stringify(hdrObj),
        #|        bodyB64,
        #|        timeoutMs: Number(timeoutMs) || 300000,
        #|        followRedirects: followRedirects !== false,
        #|      })));
        #|      if (!Number.isFinite(id) || id <= 0) {
        #|        reject(new Error(`emoon: failed to start HTTP request to ${url}`));
        #|        return;
        #|      }
        #|      const entry = { resolve, reject, signal, aborted: false, onAbort: null, url: String(url) };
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
        #|      setTimeout(() => { if (!peer._closed) peer.emit('message', value); }, 0);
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
        #|    tracingChannel: (name) => ({ name: String(name), hasSubscribers: false, subscribe() {}, unsubscribe() {}, traceSync(fn, ctx, ...args) { return fn(...args); }, tracePromise(fn, ctx, ...args) { return Promise.resolve().then(() => fn(...args)); }, traceCallback(fn, ctx, ...args) { return fn(...args); } }),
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
        #|  function makeWebReadableBody(rawBody, bodyState) {
        #|    if (rawBody === undefined || rawBody === null) return null;
        #|    const resolveRaw = () => (typeof rawBody === 'function' ? rawBody() : rawBody);
        #|    let locked = false;
        #|    return {
        #|      get locked() { return locked; },
        #|      getReader() {
        #|        if (locked) throw new TypeError('ReadableStream is locked');
        #|        locked = true;
        #|        let done = false;
        #|        return {
        #|          async read() {
        #|            if (done) return { done: true, value: undefined };
        #|            if (bodyState && bodyState.used) throw new TypeError('Body has already been consumed');
        #|            done = true;
        #|            if (bodyState) bodyState.used = true;
        #|            const value = await fetchBodyToBytes(resolveRaw());
        #|            return value.length > 0 ? { done: false, value } : { done: true, value: undefined };
        #|          },
        #|          releaseLock() { locked = false; },
        #|          async cancel() { done = true; },
        #|        };
        #|      },
        #|      pipeThrough(transform) {
        #|        const reader = this.getReader();
        #|        const writer = transform.writable.getWriter();
        #|        (async () => {
        #|          try {
        #|            while (true) { const r = await reader.read(); if (r.done) break; await writer.write(r.value); }
        #|            await writer.close();
        #|          } catch (e) { try { await writer.abort(e); } catch (_e) {} }
        #|        })();
        #|        return transform.readable;
        #|      },
        #|      pipeTo(destination) {
        #|        const reader = this.getReader();
        #|        const writer = destination.getWriter();
        #|        return (async () => {
        #|          try {
        #|            while (true) { const r = await reader.read(); if (r.done) break; await writer.write(r.value); }
        #|            await writer.close();
        #|          } catch (e) { try { await writer.abort(e); } catch (_e) {} throw e; }
        #|        })();
        #|      },
        #|      async cancel() {},
        #|      [Symbol.asyncIterator]() {
        #|        let done = false;
        #|        return {
        #|          async next() {
        #|            if (done) return { done: true, value: undefined };
        #|            if (bodyState && bodyState.used) throw new TypeError('Body has already been consumed');
        #|            done = true;
        #|            if (bodyState) bodyState.used = true;
        #|            const value = await fetchBodyToBytes(resolveRaw());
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
        #|      this._bodyState = (body && typeof body === 'object' && body._emoonBodyState && typeof body._emoonBodyState === 'object')
        #|        ? body._emoonBodyState
        #|        : { used: false };
        #|      if (body && typeof body === 'object' && typeof body._emoonBodyB64 === 'string' && typeof body._emoonByteLength === 'number') {
        #|        this._body = null;
        #|        this._bodyB64 = body._emoonBodyB64;
        #|        this._bodyByteLength = body._emoonByteLength;
        #|      } else if (body && typeof body === 'object' && body._emoonRawBody !== undefined) {
        #|        this._body = body._emoonRawBody;
        #|        this._bodyB64 = null;
        #|        this._bodyByteLength = 0;
        #|      } else {
        #|        this._body = body === undefined ? null : body;
        #|        this._bodyB64 = null;
        #|        this._bodyByteLength = 0;
        #|      }
        #|    }
        #|    get bodyUsed() { return this._bodyState.used; }
        #|    set bodyUsed(v) { this._bodyState.used = Boolean(v); }
        #|    _markBodyUsed() { this._bodyState.used = true; }
        #|    get ok() { return this.status >= 200 && this.status < 300; }
        #|    get body() {
        #|      if (this._bodyB64 !== null) {
        #|        const b64 = this._bodyB64;
        #|        const byteLen = this._bodyByteLength;
        #|        const stream = makeWebReadableBody(() => {
        #|          const buf = BufferImpl.from(b64, 'base64');
        #|          return new Uint8Array(buf.buffer.slice(buf.byteOffset, buf.byteOffset + buf.byteLength));
        #|        }, this._bodyState);
        #|        if (stream) {
        #|          stream._emoonBodyB64 = b64;
        #|          stream._emoonByteLength = byteLen;
        #|          stream._emoonBodyState = this._bodyState;
        #|        }
        #|        return stream;
        #|      }
        #|      const stream = makeWebReadableBody(this._body, this._bodyState);
        #|      if (stream) {
        #|        stream._emoonRawBody = this._body;
        #|        stream._emoonBodyState = this._bodyState;
        #|      }
        #|      return stream;
        #|    }
        #|    async bytes() {
        #|      if (this.bodyUsed) throw new TypeError('Body has already been consumed');
        #|      this.bodyUsed = true;
        #|      if (this._bodyB64 !== null) {
        #|        const buf = BufferImpl.from(this._bodyB64, 'base64');
        #|        return new Uint8Array(buf.buffer.slice(buf.byteOffset, buf.byteOffset + buf.byteLength));
        #|      }
        #|      return await fetchBodyToBytes(this._body);
        #|    }
        #|    async arrayBuffer() { const u8 = await this.bytes(); return u8.buffer; }
        #|    async text() {
        #|      if (this._bodyB64 !== null && typeof globalThis.__emoonBase64ToUtf8 === 'function') {
        #|        if (this.bodyUsed) throw new TypeError('Body has already been consumed');
        #|        this.bodyUsed = true;
        #|        return globalThis.__emoonBase64ToUtf8(this._bodyB64);
        #|      }
        #|      return _fetchTd.decode(await this.bytes());
        #|    }
        #|    async json() { return JSON.parse(await this.text()); }
        #|    clone() {
        #|      if (this.bodyUsed) throw new TypeError('Body has already been consumed');
        #|      const copy = new ResponseImpl(this._body, { status: this.status, statusText: this.statusText, url: this.url, redirected: this.redirected, headers: new HeadersImpl(this.headers) });
        #|      copy._bodyState = { used: false };
        #|      copy._bodyB64 = this._bodyB64;
        #|      copy._bodyByteLength = this._bodyByteLength;
        #|      return copy;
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
        #|  const MIME_BY_EXT = {
        #|    '.html': 'text/html; charset=utf-8',
        #|    '.htm': 'text/html; charset=utf-8',
        #|    '.js': 'text/javascript; charset=utf-8',
        #|    '.mjs': 'text/javascript; charset=utf-8',
        #|    '.cjs': 'text/javascript; charset=utf-8',
        #|    '.css': 'text/css; charset=utf-8',
        #|    '.json': 'application/json; charset=utf-8',
        #|    '.svg': 'image/svg+xml',
        #|    '.png': 'image/png',
        #|    '.jpg': 'image/jpeg',
        #|    '.jpeg': 'image/jpeg',
        #|    '.gif': 'image/gif',
        #|    '.webp': 'image/webp',
        #|    '.ico': 'image/x-icon',
        #|    '.woff': 'font/woff',
        #|    '.woff2': 'font/woff2',
        #|    '.ttf': 'font/ttf',
        #|    '.otf': 'font/otf',
        #|    '.wasm': 'application/wasm',
        #|    '.txt': 'text/plain; charset=utf-8',
        #|    '.map': 'application/json; charset=utf-8',
        #|  };
        #|  function mimeForPath(filePath) {
        #|    const s = String(filePath || '');
        #|    const dot = s.lastIndexOf('.');
        #|    if (dot < 0) return 'application/octet-stream';
        #|    const ext = s.slice(dot).toLowerCase();
        #|    return MIME_BY_EXT[ext] || 'application/octet-stream';
        #|  }
        #|  async function fetchImpl(input, init = {}) {
        #|    const req = new RequestImpl(input, init);
        #|    let currentUrl = req.url;
        #|    let currentMethod = req.method;
        #|    const redirectMode = (init && init.redirect) || 'follow';
        #|    let bodyBytes = null;
        #|    if (req._body !== null && req._body !== undefined && currentMethod !== 'GET' && currentMethod !== 'HEAD') {
        #|      bodyBytes = await fetchBodyToBytes(req._body);
        #|    }
        #|    const curHeaders = new HeadersImpl(req.headers);
        #|    for (let hop = 0; hop <= 5; hop++) {
        #|      const u = new globalThis.URL(currentUrl);
        #|      if (u.protocol === 'file:') {
        #|        const filePath = fileURLToPath(u);
        #|        if (typeof rawFsReadB64 === 'function') {
        #|          const res = rawFsReadB64(filePath);
        #|          if (res && res[0] === '1') {
        #|            const b64 = res.slice(1);
        #|            const pad = b64.endsWith('==') ? 2 : (b64.endsWith('=') ? 1 : 0);
        #|            const byteLen = Math.max(0, Math.floor((b64.length * 3) / 4) - pad);
        #|            const resp = new ResponseImpl(null, {
        #|              status: 200,
        #|              statusText: 'OK',
        #|              headers: {
        #|                'content-type': mimeForPath(filePath),
        #|                'content-length': String(byteLen),
        #|              },
        #|            });
        #|            resp._bodyB64 = b64;
        #|            resp._bodyByteLength = byteLen;
        #|            resp.url = currentUrl;
        #|            return resp;
        #|          }
        #|        }
        #|        let bytes = null;
        #|        try {
        #|          const buf = fsMod.readFileSync(filePath);
        #|          bytes = new Uint8Array(buf.buffer.slice(buf.byteOffset, buf.byteOffset + buf.byteLength));
        #|        } catch {
        #|          throw new TypeError(`Failed to fetch file URL: ${currentUrl}`);
        #|        }
        #|        const resp = new ResponseImpl(bytes, {
        #|          status: 200,
        #|          statusText: 'OK',
        #|          headers: {
        #|            'content-type': mimeForPath(filePath),
        #|            'content-length': String(bytes.length),
        #|          },
        #|        });
        #|        resp.url = currentUrl;
        #|        return resp;
        #|      }
        #|      if (u.protocol === 'http:' || u.protocol === 'https:') {
        #|        const hdrObj = Object.create(null);
        #|        for (const [k, v] of curHeaders.entries()) hdrObj[k] = v;
        #|        const raw = await startNativeHttp({
        #|          method: currentMethod,
        #|          url: currentUrl,
        #|          headers: hdrObj,
        #|          body: bodyBytes,
        #|          followRedirects: redirectMode === 'follow',
        #|          signal: req.signal,
        #|        });
        #|        const status = Number(raw.status) || 0;
        #|        const respHeaders = new HeadersImpl(Array.isArray(raw.headers) ? raw.headers : []);
        #|        const loc = respHeaders.get('location');
        #|        const isRedirect = Boolean(loc) && (status === 301 || status === 302 || status === 303 || status === 307 || status === 308);
        #|        if (isRedirect && redirectMode === 'error') {
        #|          throw new TypeError(`Unexpected redirect (${status}) for ${currentUrl}`);
        #|        }
        #|        const b64 = raw.bodyB64 || '';
        #|        const pad = b64.endsWith('==') ? 2 : (b64.endsWith('=') ? 1 : 0);
        #|        const byteLen = Math.max(0, Math.floor((b64.length * 3) / 4) - pad);
        #|        const finalUrl = raw.url ? String(raw.url) : currentUrl;
        #|        const resp = new ResponseImpl(null, {
        #|          status,
        #|          statusText: String(raw.statusText || ''),
        #|          url: finalUrl,
        #|          redirected: Boolean(finalUrl && finalUrl !== currentUrl),
        #|          headers: respHeaders,
        #|        });
        #|        resp._bodyB64 = b64;
        #|        resp._bodyByteLength = byteLen;
        #|        return resp;
        #|      }
        #|      throw unimplementedErr(`fetch(${u.protocol})`);
        #|    }
        #|    throw new TypeError('Too many redirects');
        #|  }
        #|  return {
        #|    crypto: cryptoMod,
        #|    _fetch: { Headers: HeadersImpl, Request: RequestImpl, Response: ResponseImpl, fetch: fetchImpl },
        #|    stream: streamMod,
        #|    querystring: querystringMod,
        #|    string_decoder: stringDecoderMod,
        #|    assert: assertMod,
        #|    'assert/strict': assertMod,
        #|    util: utilMod,
  #|    'util/types': utilMod.types,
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
  #|      'path/win32': pathMod.win32, 'node:path/win32': pathMod.win32,
  #|      'path/posix': pathMod.posix, 'node:path/posix': pathMod.posix,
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
  #|      'util', 'util/types', 'timers', 'timers/promises', 'child_process',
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
  #|    if (proc && typeof proc.getBuiltinModule !== 'function') {
  #|      proc.getBuiltinModule = (id) => {
  #|        const key = String(id);
  #|        if (key === 'node:sea' || key === 'sea') return { isSea: () => false };
  #|        const bare = key.startsWith('node:') ? key.slice(5) : key;
  #|        const mod = builtins['node:' + bare] !== undefined ? builtins['node:' + bare] : builtins[bare];
  #|        return mod;
  #|      };
  #|    }
  #|    return builtins;
  #|  }
  #|
}
