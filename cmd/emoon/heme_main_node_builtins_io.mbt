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
  #|    constructor(opts = {}) { super(); this._encoding = null; this.readable = true; this.readableEnded = false; if (opts && typeof opts.read === 'function') this._read = opts.read; }
  #|    setEncoding(enc) { this._encoding = enc; return this; }
  #|    push(chunk) {
  #|      if (chunk === null) {
  #|        if (!this.readableEnded) {
  #|          this.readableEnded = true;
  #|          this.emit('end');
  #|          this.emit('close');
  #|        }
  #|        return false;
  #|      }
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
  #|      if (!webStream || typeof webStream.getReader !== 'function') {
  #|        setTimeout(() => r.push(null), 0);
  #|        return r;
  #|      }
  #|      const reader = webStream.getReader();
  #|      const pump = () => {
  #|        reader.read().then(
  #|          (step) => {
  #|            if (step.done) { r.push(null); return; }
  #|            const val = step.value;
  #|            r.push(BufferImpl.isBuffer(val) ? val : BufferImpl.from(val));
  #|            pump();
  #|          },
  #|          (err) => r.destroy(err),
  #|        );
  #|      };
  #|      queueMicrotask(pump);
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
  #|  for (const name of ['Headers', 'Request', 'Response']) {
  #|    if (typeof globalThis[name] !== 'function') {
  #|      Object.defineProperty(globalThis, name, {
  #|        configurable: true,
  #|        enumerable: false,
  #|        get() {
  #|          const Ctor = loadExtraBuiltins()['_' + name];
  #|          Object.defineProperty(globalThis, name, { value: Ctor, configurable: true, writable: true, enumerable: false });
  #|          return Ctor;
  #|        },
  #|        set(v) {
  #|          Object.defineProperty(globalThis, name, { value: v, configurable: true, writable: true, enumerable: false });
  #|        },
  #|      });
  #|    }
  #|  }
  #|  globalThis.fetch = (input, init) => loadExtraBuiltins()._execFetch(input, init);
  #|
  #|  globalThis.__emoonMainPollFds = () => false;
  #|  globalThis.__emoonMainPollAsync = () => false;
  #|  globalThis.__emoonMainHasAsyncWork = () => false;
  #|  let _extraBuiltinsCache = null;
  #|  function loadExtraBuiltins() {
  #|    if (_extraBuiltinsCache) return _extraBuiltinsCache;
  #|    if (typeof rawGetNodeExtraBuiltinsJs !== 'function') throw Error('Node extra builtins unavailable');
  #|    const factory = new Function(
  #|      'EventEmitter', 'Stream', 'Readable', 'BufferImpl',
  #|      'fsMod', 'osMod', 'envObj', 'formatArg', 'nowMs',
  #|      'rawSpawnSync', 'rawFdRead', 'rawFdWrite', 'rawFdClose',
  #|      'rawSpawnAsync', 'rawWaitpidNonblock', 'rawKillPid', 'rawFdReadB64',
  #|      'rawHttpStart', 'rawHttpPoll', 'rawHttpAbort',
  #|      'rawRandomHex', 'rawSha256Hex', 'rawHashHex', 'rawHmacHex', 'rawPbkdf2Hex', 'rawAesGcm', 'rawAesCbc',
  #|      rawGetNodeExtraBuiltinsJs('')
  #|    );
  #|    _extraBuiltinsCache = factory(
  #|      EventEmitter, Stream, Readable, BufferImpl,
  #|      fsMod, osMod, envObj, formatArg, nowMs,
  #|      rawSpawnSync, rawFdRead, rawFdWrite, rawFdClose,
  #|      rawSpawnAsync, rawWaitpidNonblock, rawKillPid, rawFdReadB64,
  #|      rawHttpStart, rawHttpPoll, rawHttpAbort,
  #|      rawRandomHex, rawSha256Hex, rawHashHex, rawHmacHex, rawPbkdf2Hex, rawAesGcm, rawAesCbc
  #|    );
  #|    return _extraBuiltinsCache;
  #|  }
  #|  const lazyHttpMod = new Proxy({}, {
  #|    get(_target, prop) { return loadExtraBuiltins().http[prop]; },
  #|  });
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
        #|  function toCryptoBuf(data, enc) {
        #|    if (BufferImpl.isBuffer(data)) return data;
        #|    if (data instanceof Uint8Array) return new BufferImpl(data);
        #|    if (ArrayBuffer.isView(data)) return new BufferImpl(data.buffer, data.byteOffset, data.byteLength);
        #|    if (data instanceof ArrayBuffer) return new BufferImpl(data);
        #|    if (typeof data === 'string') return BufferImpl.from(data, enc || 'utf8');
        #|    return BufferImpl.from(String(data), enc || 'utf8');
        #|  }
        #|  function normHashAlg(alg) {
        #|    const a = String(alg || '').toLowerCase().replace(/[^a-z0-9]/g, '');
        #|    if (a === 'md5' || a === 'sha1' || a === 'sha256' || a === 'sha512') return a;
        #|    const err = new Error(`emoon: unsupported hash algorithm '${alg}'`);
        #|    err.code = 'EMOON_UNSUPPORTED_HASH';
        #|    throw err;
        #|  }
        #|  function formatDigestHex(hex, enc) {
        #|    if (!enc || enc === 'buffer') return BufferImpl.from(hex, 'hex');
        #|    const e = String(enc).toLowerCase();
        #|    if (e === 'hex') return hex;
        #|    if (e === 'base64') return BufferImpl.from(hex, 'hex').toString('base64');
        #|    if (e === 'base64url') return BufferImpl.from(hex, 'hex').toString('base64url');
        #|    return BufferImpl.from(hex, 'hex').toString(e);
        #|  }
        #|  function parseAesAlg(alg) {
        #|    const a = String(alg || '').toLowerCase();
        #|    const m = /^aes-(128|192|256)-(gcm|cbc)$/.exec(a);
        #|    if (!m) {
        #|      const err = new Error(`emoon: unsupported cipher algorithm '${alg}'`);
        #|      err.code = 'EMOON_UNSUPPORTED_CIPHER';
        #|      throw err;
        #|    }
        #|    return { keyBytes: Number(m[1]) / 8, mode: m[2] };
        #|  }
        #|  function makeCipher(encrypt, alg, key, iv) {
        #|    const spec = parseAesAlg(alg);
        #|    const keyBuf = toCryptoBuf(key);
        #|    const ivBuf = toCryptoBuf(iv);
        #|    if (keyBuf.length !== spec.keyBytes) throw new RangeError(`Invalid key length: expected ${spec.keyBytes}, got ${keyBuf.length}`);
        #|    if (spec.mode === 'cbc' && ivBuf.length !== 16) throw new RangeError('Invalid IV length for AES-CBC');
        #|    if (spec.mode === 'gcm' && ivBuf.length < 1) throw new RangeError('Invalid IV length for AES-GCM');
        #|    const chunks = [];
        #|    let aadBuf = BufferImpl.alloc(0);
        #|    let authTagBuf = BufferImpl.alloc(0);
        #|    let finalized = false;
        #|    return {
        #|      setAAD(buf) {
        #|        if (spec.mode !== 'gcm') throw new Error('setAAD only supported for GCM');
        #|        aadBuf = toCryptoBuf(buf);
        #|        return this;
        #|      },
        #|      setAuthTag(buf) {
        #|        if (spec.mode !== 'gcm' || encrypt) throw new Error('setAuthTag only supported for GCM decipher');
        #|        authTagBuf = toCryptoBuf(buf);
        #|        return this;
        #|      },
        #|      getAuthTag() {
        #|        if (spec.mode !== 'gcm' || !encrypt || !finalized) throw new Error('Invalid state for getAuthTag');
        #|        return authTagBuf;
        #|      },
        #|      update(data, inEnc, outEnc) {
        #|        if (finalized) throw new Error('Cipher already finalized');
        #|        chunks.push(toCryptoBuf(data, inEnc));
        #|        return outEnc ? '' : BufferImpl.alloc(0);
        #|      },
        #|      final(outEnc) {
        #|        if (finalized) throw new Error('Cipher already finalized');
        #|        finalized = true;
        #|        const input = BufferImpl.concat(chunks);
        #|        let res;
        #|        if (spec.mode === 'gcm') {
        #|          res = JSON.parse(rawAesGcm(JSON.stringify([
        #|            Boolean(encrypt),
        #|            keyBuf.toString('base64'),
        #|            ivBuf.toString('base64'),
        #|            aadBuf.toString('base64'),
        #|            input.toString('base64'),
        #|            authTagBuf.toString('base64'),
        #|          ])));
        #|          if (!res.ok) throw new Error(res.error || 'AES-GCM operation failed');
        #|          if (encrypt && res.tagB64) authTagBuf = BufferImpl.from(res.tagB64, 'base64');
        #|        } else {
        #|          res = JSON.parse(rawAesCbc(JSON.stringify([
        #|            Boolean(encrypt),
        #|            keyBuf.toString('base64'),
        #|            ivBuf.toString('base64'),
        #|            input.toString('base64'),
        #|          ])));
        #|          if (!res.ok) throw new Error(res.error || 'AES-CBC operation failed');
        #|        }
        #|        const out = BufferImpl.from(res.dataB64 || '', 'base64');
        #|        return outEnc ? out.toString(outEnc) : out;
        #|      },
        #|    };
        #|  }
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
        #|    getHashes: () => ['md5', 'sha1', 'sha256', 'sha512'],
        #|    createHash(alg) {
        #|      const a = normHashAlg(alg);
        #|      const chunks = [];
        #|      return {
        #|        update(data, enc) {
        #|          chunks.push(toCryptoBuf(data, enc));
        #|          return this;
        #|        },
        #|        digest(enc) {
        #|          const input = BufferImpl.concat(chunks);
        #|          const hex = typeof rawHashHex === 'function'
        #|            ? rawHashHex(JSON.stringify([a, input.toString('base64')]))
        #|            : rawSha256Hex(input.toString('utf8'));
        #|          if (!hex) throw new Error(`emoon: hash '${a}' failed`);
        #|          return formatDigestHex(hex, enc);
        #|        },
        #|      };
        #|    },
        #|    createHmac(alg, key) {
        #|      const a = normHashAlg(alg);
        #|      const keyBuf = toCryptoBuf(key);
        #|      const chunks = [];
        #|      return {
        #|        update(data, enc) {
        #|          chunks.push(toCryptoBuf(data, enc));
        #|          return this;
        #|        },
        #|        digest(enc) {
        #|          const input = BufferImpl.concat(chunks);
        #|          const hex = rawHmacHex(JSON.stringify([a, keyBuf.toString('base64'), input.toString('base64')]));
        #|          if (!hex) throw new Error(`emoon: hmac '${a}' failed`);
        #|          return formatDigestHex(hex, enc);
        #|        },
        #|      };
        #|    },
        #|    pbkdf2Sync(password, salt, iterations, keylen, digest = 'sha1') {
        #|      const a = normHashAlg(digest);
        #|      const passBuf = toCryptoBuf(password);
        #|      const saltBuf = toCryptoBuf(salt);
        #|      const iters = Math.floor(Number(iterations) || 0);
        #|      const klen = Math.floor(Number(keylen) || 0);
        #|      if (iters <= 0 || klen <= 0) throw new RangeError('Invalid pbkdf2 parameters');
        #|      const hex = rawPbkdf2Hex(JSON.stringify([a, passBuf.toString('base64'), saltBuf.toString('base64'), iters, klen]));
        #|      if (!hex || hex.length !== klen * 2) throw new Error('emoon: pbkdf2 failed');
        #|      return BufferImpl.from(hex, 'hex');
        #|    },
        #|    pbkdf2(password, salt, iterations, keylen, digest, cb) {
        #|      if (typeof digest === 'function') { cb = digest; digest = 'sha1'; }
        #|      setTimeout(() => {
        #|        try {
        #|          const dk = cryptoMod.pbkdf2Sync(password, salt, iterations, keylen, digest);
        #|          if (typeof cb === 'function') cb(null, dk);
        #|        } catch (err) {
        #|          if (typeof cb === 'function') cb(err);
        #|        }
        #|      }, 0);
        #|    },
        #|    createCipheriv(alg, key, iv) { return makeCipher(true, alg, key, iv); },
        #|    createDecipheriv(alg, key, iv) { return makeCipher(false, alg, key, iv); },
        #|    timingSafeEqual(a, b) {
        #|      const ba = toCryptoBuf(a);
        #|      const bb = toCryptoBuf(b);
        #|      if (ba.length !== bb.length) throw new RangeError('Input buffers must have the same byte length');
        #|      let diff = 0;
        #|      for (let i = 0; i < ba.length; i++) diff |= (ba[i] ^ bb[i]);
        #|      return diff === 0;
        #|    },
        #|  };
        #|  class HeadersImpl {
        #|    constructor(init) {
        #|      this._map = new Map();
        #|      this._setCookies = [];
        #|      if (init instanceof HeadersImpl) {
        #|        for (const [k, v] of init._map.entries()) this._map.set(k, v);
        #|        this._setCookies = [...init._setCookies];
        #|      } else if (Array.isArray(init)) {
        #|        for (const pair of init) {
        #|          if (Array.isArray(pair) && pair.length >= 2) this.append(pair[0], pair[1]);
        #|        }
        #|      } else if (init && typeof init === 'object') {
        #|        for (const [k, v] of Object.entries(init)) this.append(k, v);
        #|      }
        #|    }
        #|    append(name, value) {
        #|      const k = String(name).toLowerCase();
        #|      const v = String(value);
        #|      if (k === 'set-cookie') this._setCookies.push(v);
        #|      const prev = this._map.get(k);
        #|      this._map.set(k, prev === undefined ? v : `${prev}, ${v}`);
        #|    }
        #|    set(name, value) {
        #|      const k = String(name).toLowerCase();
        #|      const v = String(value);
        #|      if (k === 'set-cookie') this._setCookies = [v];
        #|      this._map.set(k, v);
        #|    }
        #|    get(name) { const v = this._map.get(String(name).toLowerCase()); return v === undefined ? null : v; }
        #|    has(name) { return this._map.has(String(name).toLowerCase()); }
        #|    delete(name) {
        #|      const k = String(name).toLowerCase();
        #|      if (k === 'set-cookie') this._setCookies = [];
        #|      this._map.delete(k);
        #|    }
        #|    getSetCookie() { return [...this._setCookies]; }
        #|    forEach(cb, thisArg) { for (const [k, v] of this._map.entries()) cb.call(thisArg, v, k, this); }
        #|    entries() { return this._map.entries(); }
        #|    keys() { return this._map.keys(); }
        #|    values() { return this._map.values(); }
        #|    [Symbol.iterator]() { return this._map.entries(); }
        #|  }
        #|  class RequestImpl {
        #|    constructor(input, init = {}) {
        #|      if (input instanceof RequestImpl) {
        #|        this.url = input.url;
        #|        this.method = String(init.method || input.method || 'GET').toUpperCase();
        #|        this.headers = new HeadersImpl(init.headers !== undefined ? init.headers : input.headers);
        #|        this.body = init.body !== undefined ? init.body : input.body;
        #|        this.signal = init.signal || input.signal || null;
        #|      } else {
        #|        this.url = String(input);
        #|        this.method = String(init.method || 'GET').toUpperCase();
        #|        this.headers = new HeadersImpl(init.headers);
        #|        this.body = init.body !== undefined ? init.body : null;
        #|        this.signal = init.signal || null;
        #|      }
        #|    }
        #|    async arrayBuffer() {
        #|      if (this.body == null) return new ArrayBuffer(0);
        #|      const b = BufferImpl.isBuffer(this.body) ? this.body : BufferImpl.from(this.body);
        #|      return b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength);
        #|    }
        #|    async text() {
        #|      if (this.body == null) return '';
        #|      return typeof this.body === 'string' ? this.body : BufferImpl.from(this.body).toString('utf8');
        #|    }
        #|  }
        #|  class ResponseImpl {
        #|    constructor(body, init = {}) {
        #|      this.status = init.status !== undefined ? Number(init.status) : 200;
        #|      this.statusText = init.statusText !== undefined ? String(init.statusText) : '';
        #|      this.ok = this.status >= 200 && this.status < 300;
        #|      this.url = init.url !== undefined ? String(init.url) : '';
        #|      this.redirected = Boolean(init.redirected);
        #|      this.headers = new HeadersImpl(init.headers);
        #|      this._bytes = body == null
        #|        ? BufferImpl.alloc(0)
        #|        : (BufferImpl.isBuffer(body) ? body : BufferImpl.from(body));
        #|      this.bodyUsed = false;
        #|      const self = this;
        #|      this.body = {
        #|        getReader() {
        #|          let sent = false;
        #|          return {
        #|            async read() {
        #|              if (sent || self._bytes.length === 0) { sent = true; return { done: true, value: undefined }; }
        #|              sent = true;
        #|              self.bodyUsed = true;
        #|              return { done: false, value: self._bytes };
        #|            },
        #|            async cancel() { sent = true; },
        #|            releaseLock() {},
        #|          };
        #|        },
        #|        async cancel() {},
        #|      };
        #|    }
        #|    async arrayBuffer() {
        #|      this.bodyUsed = true;
        #|      return this._bytes.buffer.slice(this._bytes.byteOffset, this._bytes.byteOffset + this._bytes.byteLength);
        #|    }
        #|    async text() {
        #|      this.bodyUsed = true;
        #|      return this._bytes.toString('utf8');
        #|    }
        #|    async json() { return JSON.parse(await this.text()); }
        #|    clone() {
        #|      return new ResponseImpl(new BufferImpl(this._bytes), {
        #|        status: this.status,
        #|        statusText: this.statusText,
        #|        url: this.url,
        #|        redirected: this.redirected,
        #|        headers: this.headers,
        #|      });
        #|    }
        #|  }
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
        #|  const activeChildren = new Set();
        #|  const activeHttpReqs = new Map();
        #|  const SIG_MAP = { SIGHUP: 1, SIGINT: 2, SIGQUIT: 3, SIGKILL: 9, SIGTERM: 15 };
        #|  function signalToNum(sig) {
        #|    if (typeof sig === 'number' && Number.isFinite(sig)) return sig;
        #|    const s = String(sig || 'SIGTERM').toUpperCase();
        #|    return SIG_MAP[s] || 15;
        #|  }
        #|  function spawnAsyncChild(exe, args = [], opts = {}) {
        #|    const child = new EventEmitter();
        #|    child.stdout = new Readable();
        #|    child.stderr = new Readable();
        #|    child.pid = undefined;
        #|    child.exitCode = null;
        #|    child.signalCode = null;
        #|    child.killed = false;
        #|    const argv = Array.isArray(args) ? args.map((v) => String(v)) : [];
        #|    const cwd = opts && opts.cwd ? String(opts.cwd) : '';
        #|    const envSource = (opts && opts.env && typeof opts.env === 'object') ? opts.env : envObj;
        #|    const envPairs = [];
        #|    for (const [k, v] of Object.entries(envSource)) {
        #|      if (v !== undefined && v !== null) envPairs.push(`${k}=${String(v)}`);
        #|    }
        #|    let stdinFd = -1;
        #|    child.stdin = new Writable({
        #|      write(chunk, enc, cb) {
        #|        if (stdinFd < 0 || typeof rawFdWrite !== 'function') { cb(new Error('EPIPE')); return; }
        #|        const text = BufferImpl.isBuffer(chunk) ? chunk.toString('utf8') : String(chunk);
        #|        const ok = rawFdWrite(JSON.stringify([stdinFd, text])) === 'true';
        #|        cb(ok ? undefined : new Error('EPIPE'));
        #|      },
        #|      final(cb) {
        #|        if (stdinFd >= 0 && typeof rawFdClose === 'function') {
        #|          rawFdClose(String(stdinFd));
        #|          stdinFd = -1;
        #|        }
        #|        cb();
        #|      },
        #|    });
        #|    child.kill = (sig = 'SIGTERM') => {
        #|      if (!child.pid || child.exitCode !== null || child.signalCode !== null) return false;
        #|      child.killed = true;
        #|      return typeof rawKillPid === 'function' && rawKillPid(JSON.stringify([child.pid, signalToNum(sig)])) === 'true';
        #|    };
        #|    if (typeof rawSpawnAsync !== 'function') {
        #|      setTimeout(() => {
        #|        const err = new Error('emoon: async spawn unavailable');
        #|        child.emit('error', err);
        #|        child.emit('close', null, null);
        #|      }, 0);
        #|      return child;
        #|    }
        #|    const raw = JSON.parse(rawSpawnAsync(JSON.stringify({
        #|      cmd: String(exe),
        #|      argsJson: JSON.stringify(argv),
        #|      cwd,
        #|      envJson: JSON.stringify(envPairs),
        #|    })));
        #|    if (!raw.ok) {
        #|      setTimeout(() => {
        #|        const err = new Error(`spawn ${exe} ${raw.error || 'failed'}`);
        #|        if (raw.errno === 2) err.code = 'ENOENT';
        #|        else if (raw.errno === 13) err.code = 'EACCES';
        #|        child.stdout.push(null);
        #|        child.stderr.push(null);
        #|        child.emit('error', err);
        #|        child.emit('close', null, null);
        #|      }, 0);
        #|      return child;
        #|    }
        #|    child.pid = Number(raw.pid);
        #|    stdinFd = Number(raw.stdinFd);
        #|    const entry = {
        #|      child,
        #|      pid: child.pid,
        #|      stdinFdRef: () => stdinFd,
        #|      closeStdin: () => { if (stdinFd >= 0 && typeof rawFdClose === 'function') { rawFdClose(String(stdinFd)); stdinFd = -1; } },
        #|      stdoutFd: Number(raw.stdoutFd),
        #|      stderrFd: Number(raw.stderrFd),
        #|      stdoutDone: false,
        #|      stderrDone: false,
        #|      exited: false,
        #|      exitCode: null,
        #|      signal: null,
        #|    };
        #|    activeChildren.add(entry);
        #|    queueMicrotask(() => child.emit('spawn'));
        #|    return child;
        #|  }
        #|  function pollAsyncChildren() {
        #|    if (activeChildren.size === 0) return false;
        #|    let did = false;
        #|    for (const entry of [...activeChildren]) {
        #|      const drainPipe = (fd, stream, doneKey) => {
        #|        if (entry[doneKey] || fd < 0) return;
        #|        for (let r = 0; r < 16; r++) {
        #|          const res = JSON.parse(rawFdReadB64(String(fd)));
        #|          if (res.status === 'data') {
        #|            did = true;
        #|            const buf = BufferImpl.from(res.b64 || '', 'base64');
        #|            if (buf.length > 0) stream.push(buf);
        #|          } else if (res.status === 'eof' || res.status === 'err') {
        #|            did = true;
        #|            entry[doneKey] = true;
        #|            if (typeof rawFdClose === 'function') rawFdClose(String(fd));
        #|            if (doneKey === 'stdoutDone') entry.stdoutFd = -1;
        #|            else entry.stderrFd = -1;
        #|            stream.push(null);
        #|            break;
        #|          } else {
        #|            break;
        #|          }
        #|        }
        #|      };
        #|      drainPipe(entry.stdoutFd, entry.child.stdout, 'stdoutDone');
        #|      drainPipe(entry.stderrFd, entry.child.stderr, 'stderrDone');
        #|      if (!entry.exited) {
        #|        const wp = JSON.parse(rawWaitpidNonblock(String(entry.pid)));
        #|        if (wp.status === 'exited') {
        #|          did = true;
        #|          entry.exited = true;
        #|          entry.exitCode = wp.signal ? null : Number(wp.exitCode);
        #|          entry.signal = wp.signal ? `SIG${wp.signal}` : null;
        #|          if (wp.signal === 15) entry.signal = 'SIGTERM';
        #|          else if (wp.signal === 9) entry.signal = 'SIGKILL';
        #|          else if (wp.signal === 2) entry.signal = 'SIGINT';
        #|          entry.child.exitCode = entry.exitCode;
        #|          entry.child.signalCode = entry.signal;
        #|          entry.closeStdin();
        #|          entry.child.emit('exit', entry.exitCode, entry.signal);
        #|        } else if (wp.status === 'err') {
        #|          did = true;
        #|          entry.exited = true;
        #|          entry.closeStdin();
        #|        }
        #|      }
        #|      if (entry.exited && entry.stdoutDone && entry.stderrDone) {
        #|        activeChildren.delete(entry);
        #|        entry.child.emit('close', entry.exitCode, entry.signal);
        #|      }
        #|    }
        #|    return did;
        #|  }
        #|  function pollAsyncHttp() {
        #|    if (activeHttpReqs.size === 0) return false;
        #|    let did = false;
        #|    for (const [id, entry] of [...activeHttpReqs.entries()]) {
        #|      const res = JSON.parse(rawHttpPoll(String(id)));
        #|      if (res.status === 'pending') continue;
        #|      did = true;
        #|      activeHttpReqs.delete(id);
        #|      if (entry.cleanupAbort) entry.cleanupAbort();
        #|      if (res.status === 'done') {
        #|        entry.onDone(res);
        #|      } else {
        #|        const err = new Error(res.error || 'HTTP request failed');
        #|        if (entry.aborted) err.name = 'AbortError';
        #|        entry.onError(err);
        #|      }
        #|    }
        #|    return did;
        #|  }
        #|  globalThis.__emoonMainPollAsync = () => {
        #|    const a = pollAsyncChildren();
        #|    const b = pollAsyncHttp();
        #|    return a || b;
        #|  };
        #|  globalThis.__emoonMainHasAsyncWork = () => activeChildren.size > 0 || activeHttpReqs.size > 0;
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
        #|      const child = spawnAsyncChild(exe, a, o);
        #|      const outChunks = [];
        #|      const errChunks = [];
        #|      let settled = false;
        #|      const enc = o && o.encoding && o.encoding !== 'buffer' ? String(o.encoding) : 'utf8';
        #|      child.stdout.on('data', (c) => outChunks.push(BufferImpl.isBuffer(c) ? c : BufferImpl.from(c)));
        #|      child.stderr.on('data', (c) => errChunks.push(BufferImpl.isBuffer(c) ? c : BufferImpl.from(c)));
        #|      child.on('error', (err) => {
        #|        if (settled) return;
        #|        settled = true;
        #|        if (typeof callback === 'function') callback(err, '', '');
        #|      });
        #|      child.on('close', (code, signal) => {
        #|        if (settled) return;
        #|        settled = true;
        #|        const outBuf = BufferImpl.concat(outChunks);
        #|        const errBuf = BufferImpl.concat(errChunks);
        #|        const outVal = enc === 'buffer' ? outBuf : outBuf.toString(enc);
        #|        const errVal = enc === 'buffer' ? errBuf : errBuf.toString(enc);
        #|        let err = null;
        #|        if (code !== 0) {
        #|          err = new Error(`Command failed: ${exe} (status=${code}, signal=${signal})`);
        #|          err.code = code;
        #|          err.signal = signal;
        #|        }
        #|        if (typeof callback === 'function') callback(err, outVal, errVal);
        #|      });
        #|      return child;
        #|    },
        #|    spawn(exe, args, opts) {
        #|      if (args && !Array.isArray(args)) { opts = args; args = []; }
        #|      return spawnAsyncChild(exe, args || [], opts || {});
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
        #|    performance: { now: () => nowMs(), timeOrigin: Date.now() },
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
        #|  globalThis.__emoonMainPollFds = () => {
        #|    if (activeFdSockets.size === 0 || typeof rawFdRead !== 'function') return false;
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
        #|  function startNativeHttp({ method, url, headers, body, timeoutMs = 30000, followRedirects = true, signal }, onDone, onError) {
        #|    if (signal && signal.aborted) {
        #|      const err = signal.reason || Object.assign(new Error('The operation was aborted'), { name: 'AbortError' });
        #|      queueMicrotask(() => onError(err));
        #|      return -1;
        #|    }
        #|    const headerLines = [];
        #|    if (headers instanceof HeadersImpl) {
        #|      for (const [k, v] of headers.entries()) headerLines.push(`${k}: ${v}`);
        #|    } else if (headers && typeof headers === 'object') {
        #|      for (const [k, v] of Object.entries(headers)) {
        #|        if (v !== undefined && v !== null) headerLines.push(`${k}: ${Array.isArray(v) ? v.join(', ') : String(v)}`);
        #|      }
        #|    }
        #|    const bodyBuf = body == null
        #|      ? BufferImpl.alloc(0)
        #|      : (BufferImpl.isBuffer(body) ? body : BufferImpl.from(body));
        #|    const reqId = Number(rawHttpStart(JSON.stringify({
        #|      method: String(method || 'GET').toUpperCase(),
        #|      url: String(url),
        #|      headersJson: JSON.stringify(headerLines),
        #|      bodyB64: bodyBuf.length > 0 ? bodyBuf.toString('base64') : '',
        #|      timeoutMs: Math.floor(Number(timeoutMs) || 30000),
        #|      followRedirects: followRedirects !== false,
        #|    })));
        #|    if (!(reqId > 0)) {
        #|      queueMicrotask(() => onError(new Error('emoon: failed to start HTTP request')));
        #|      return -1;
        #|    }
        #|    const entry = { onDone, onError, aborted: false, cleanupAbort: null };
        #|    if (signal && typeof signal.addEventListener === 'function') {
        #|      const onAbort = () => {
        #|        entry.aborted = true;
        #|        if (typeof rawHttpAbort === 'function') rawHttpAbort(String(reqId));
        #|      };
        #|      signal.addEventListener('abort', onAbort, { once: true });
        #|      entry.cleanupAbort = () => {
        #|        if (typeof signal.removeEventListener === 'function') signal.removeEventListener('abort', onAbort);
        #|      };
        #|    }
        #|    activeHttpReqs.set(reqId, entry);
        #|    return reqId;
        #|  }
        #|  function execFetch(input, init = {}) {
        #|    const req = input instanceof RequestImpl ? new RequestImpl(input, init) : new RequestImpl(input, init);
        #|    const followRedirects = init.redirect !== 'manual';
        #|    return new Promise((resolve, reject) => {
        #|      startNativeHttp(
        #|        {
        #|          method: req.method,
        #|          url: req.url,
        #|          headers: req.headers,
        #|          body: req.body,
        #|          followRedirects,
        #|          signal: req.signal,
        #|        },
        #|        (res) => {
        #|          const hdrs = new HeadersImpl();
        #|          if (Array.isArray(res.headers)) {
        #|            for (const pair of res.headers) {
        #|              if (Array.isArray(pair) && pair.length >= 2) hdrs.append(pair[0], pair[1]);
        #|            }
        #|          }
        #|          const bodyBytes = BufferImpl.from(res.bodyB64 || '', 'base64');
        #|          resolve(new ResponseImpl(bodyBytes, {
        #|            status: Number(res.statusCode) || 200,
        #|            statusText: String(res.statusText || ''),
        #|            url: String(res.url || req.url),
        #|            redirected: Boolean(res.url && res.url !== req.url),
        #|            headers: hdrs,
        #|          }));
        #|        },
        #|        reject,
        #|      );
        #|    });
        #|  }
        #|  function makeNodeHttpRequest(defaultProtocol, urlOrOpts, optsOrCb, maybeCb) {
        #|    let opts = {};
        #|    let cb = null;
        #|    if (typeof urlOrOpts === 'string' || urlOrOpts instanceof globalThis.URL) {
        #|      const u = urlOrOpts instanceof globalThis.URL ? urlOrOpts : new globalThis.URL(urlOrOpts);
        #|      opts = {
        #|        protocol: u.protocol,
        #|        hostname: u.hostname,
        #|        port: u.port,
        #|        path: (u.pathname || '/') + (u.search || ''),
        #|      };
        #|      if (typeof optsOrCb === 'function') cb = optsOrCb;
        #|      else if (optsOrCb && typeof optsOrCb === 'object') {
        #|        opts = { ...opts, ...optsOrCb };
        #|        if (typeof maybeCb === 'function') cb = maybeCb;
        #|      }
        #|    } else if (urlOrOpts && typeof urlOrOpts === 'object') {
        #|      opts = { ...urlOrOpts };
        #|      if (typeof optsOrCb === 'function') cb = optsOrCb;
        #|    }
        #|    const proto = opts.protocol || defaultProtocol;
        #|    const host = opts.hostname || opts.host || 'localhost';
        #|    const portPart = opts.port && !String(host).includes(':') ? `:${opts.port}` : '';
        #|    const reqPath = opts.path || '/';
        #|    const fullUrl = `${proto}//${host}${portPart}${reqPath.startsWith('/') ? reqPath : '/' + reqPath}`;
        #|    const method = String(opts.method || 'GET').toUpperCase();
        #|    const reqHeaders = new HeadersImpl(opts.headers || {});
        #|    const chunks = [];
        #|    let reqId = -1;
        #|    const clientReq = new Writable({
        #|      write(chunk, enc, done) {
        #|        chunks.push(BufferImpl.isBuffer(chunk) ? chunk : BufferImpl.from(String(chunk), enc || 'utf8'));
        #|        done();
        #|      },
        #|      final(done) {
        #|        const body = chunks.length > 0 && method !== 'GET' && method !== 'HEAD' ? BufferImpl.concat(chunks) : null;
        #|        reqId = startNativeHttp(
        #|          {
        #|            method,
        #|            url: fullUrl,
        #|            headers: reqHeaders,
        #|            body,
        #|            timeoutMs: opts.timeout || 30000,
        #|            followRedirects: false,
        #|            signal: opts.signal,
        #|          },
        #|          (res) => {
        #|            const incoming = new Readable();
        #|            incoming.statusCode = Number(res.statusCode) || 200;
        #|            incoming.statusMessage = String(res.statusText || '');
        #|            incoming.headers = {};
        #|            incoming.rawHeaders = [];
        #|            if (Array.isArray(res.headers)) {
        #|              for (const pair of res.headers) {
        #|                if (Array.isArray(pair) && pair.length >= 2) {
        #|                  const k = String(pair[0]).toLowerCase();
        #|                  const v = String(pair[1]);
        #|                  incoming.rawHeaders.push(String(pair[0]), v);
        #|                  if (k === 'set-cookie') {
        #|                    if (!Array.isArray(incoming.headers[k])) incoming.headers[k] = [];
        #|                    incoming.headers[k].push(v);
        #|                  } else {
        #|                    incoming.headers[k] = incoming.headers[k] ? `${incoming.headers[k]}, ${v}` : v;
        #|                  }
        #|                }
        #|              }
        #|            }
        #|            const bodyBytes = BufferImpl.from(res.bodyB64 || '', 'base64');
        #|            clientReq.emit('response', incoming);
        #|            queueMicrotask(() => {
        #|              if (bodyBytes.length > 0) incoming.push(bodyBytes);
        #|              incoming.push(null);
        #|            });
        #|          },
        #|          (err) => {
        #|            clientReq.emit('error', err);
        #|          },
        #|        );
        #|        done();
        #|      },
        #|    });
        #|    clientReq.setHeader = (k, v) => { reqHeaders.set(k, v); return clientReq; };
        #|    clientReq.getHeader = (k) => reqHeaders.get(k);
        #|    clientReq.removeHeader = (k) => { reqHeaders.delete(k); };
        #|    clientReq.setTimeout = () => clientReq;
        #|    clientReq.abort = () => {
        #|      if (reqId > 0 && typeof rawHttpAbort === 'function') rawHttpAbort(String(reqId));
        #|      clientReq.destroy();
        #|    };
        #|    if (typeof cb === 'function') clientReq.once('response', cb);
        #|    return clientReq;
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
        #|    get: (u, o, cb) => { const req = makeNodeHttpRequest('http:', u, o, cb); req.end(); return req; },
        #|    createServer: () => { throw unimplementedErr('node:http.createServer'); },
        #|  };
        #|  const httpsMod = {
        #|    Agent: HttpAgent,
        #|    globalAgent: new HttpAgent(),
        #|    Server: EventEmitter,
        #|    request: (u, o, cb) => makeNodeHttpRequest('https:', u, o, cb),
        #|    get: (u, o, cb) => { const req = makeNodeHttpRequest('https:', u, o, cb); req.end(); return req; },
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
        #|  return {
        #|    crypto: cryptoMod,
        #|    stream: streamMod,
        #|    _Headers: HeadersImpl,
        #|    _Request: RequestImpl,
        #|    _Response: ResponseImpl,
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
        #|    _execFetch: execFetch,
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
  #|      buffer: bufferMod, 'node:buffer': bufferMod,
  #|      process: proc, 'node:process': proc,
  #|    };
  #|    const lazyKeys = [
  #|      'crypto', 'stream', 'querystring', 'string_decoder', 'assert', 'assert/strict',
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
