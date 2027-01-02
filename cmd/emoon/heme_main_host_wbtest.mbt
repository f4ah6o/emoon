///|
/// Whitebox tests verifying byte-for-byte preservation of generated Main
/// bootstrap and Electron factory JS across the PR 1 host split, plus live
/// execution in a real `f4ah6o/heme` realm.

///|
test "heme_main_bootstrap_js is compacted and deterministically cached" {
  let js = heme_main_bootstrap_js()
  let bytes = @utf8.encode(js)
  // Pre-PR3 uncompacted eager bootstrap was 115955 bytes. The Node-compat
  // shims added for the DSH bring-up (fs modes/chmod, AbortSignal.any,
  // getBuiltinModule, IPC/WS diagnostics) grew the compacted bootstrap to
  // ~126 KB while the large extra builtins remain lazy-loaded. The Node fs
  // writeSync/FileHandle positional write semantics (offset/length/padding,
  // explicit pwrite positions, append handling) add a few KB. Keep a hard
  // ceiling with headroom so accidental eager growth is still caught.
  assert_true(bytes.length() > 15000 && bytes.length() < 150000)
  assert_eq(js, heme_main_bootstrap_js())
}

///|
test "prepare_electron_factory_js strips eager WS bundle and is deterministic" {
  let raw = @electron_v2.electron_virtual_module_js()
  let js = prepare_electron_factory_js(raw)
  let bytes = @utf8.encode(js)
  // Pre-PR3 uncompacted eager factory was 137516 bytes; lazy WS owner/wire
  // and navigation/webRequest loading + compaction must reduce eager payload substantially.
  assert_true(bytes.length() > 10000 && bytes.length() < 65000)
  assert_eq(js, prepare_electron_factory_js(raw))
}

///|
test "split heme_main bootstrap and electron factory execute cleanly in heme realm" {
  let realm = match @heme_renderer.create_heme_renderer_realm() {
    Ok(r) => r
    Err(e) => fail("create_heme_renderer_realm failed: " + e)
  }
  defer (realm.dispose)()

  let exit_code : Ref[Int?] = { val: None }
  ignore((realm.install_host_function)("__emoonMainWindowCall", fn(_req) {
    "{\"rc\":-1,\"doc\":\"0\"}"
  }))
  ignore((realm.install_host_function)("__emoonMainTimerWake", fn(_due) { "" }))
  ignore((realm.install_host_function)("__emoonGetEsmTransformJs", fn(_unused) {
    @heme_renderer.esm_transform_js()
  }))
  ignore((realm.install_host_function)("__emoonGetNodeExtraBuiltinsJs", fn(_unused) {
    heme_main_node_builtins_extra_js()
  }))
  ignore((realm.install_host_function)("__emoonGetWsOwnerJs", fn(_unused) {
    heme_ws_owner_bundle_js()
  }))
  ignore((realm.install_host_function)("__emoonGetElectronNetNavJs", fn(_unused) {
    heme_electron_net_nav_js()
  }))
  install_heme_os_host_functions(realm, exit_code, true)

  match (realm.eval_script)(heme_main_bootstrap_js(), "<wbtest-bootstrap>") {
    Ok(_) => ()
    Err(e) => fail("bootstrap eval failed: " + e)
  }
  assert_eq(
    (realm.eval_json)(
      "typeof globalThis.__emoonMainBoot === 'function' && typeof globalThis.__emoonNodeCliRun === 'function' && typeof globalThis.__emoonMainDeliverInvoke === 'function' && typeof globalThis.__emoonMainHasWork === 'function'",
      "<wbtest-bootstrap-check>",
    ),
    Some("true"),
  )

  let factory_js = prepare_electron_factory_js(
    @electron_v2.electron_virtual_module_js(),
  )
  match (realm.eval_script)(factory_js, "<wbtest-electron-factory>") {
    Ok(_) => ()
    Err(e) => fail("electron factory eval failed: " + e)
  }
  assert_eq(
    (realm.eval_json)(
      "typeof globalThis.__emoonCreateElectronModule === 'function'",
      "<wbtest-factory-check>",
    ),
    Some("true"),
  )
  assert_eq(
    (realm.eval_json)(
      "globalThis.__emoonNodeCliRun(JSON.stringify({ cwd: '/tmp', execPath: 'emoon', args: ['-e', 'const p = require(\"path\"); const n = require(\"net\"); const h = require(\"node:http\"); const u = require(\"util\"); const q = require(\"querystring\"); const s = require(\"stream\"); if (p.join(\"/a\", \"b\") !== \"/a/b\" || !n.isIPv4(\"127.0.0.1\") || !Array.isArray(h.METHODS) || u.format(\"a\", 1) !== \"a 1\" || q.parse(\"x=1\").x !== \"1\" || typeof s.Writable !== \"function\") throw new Error(\"bad builtins\");'] })) === 0",
      "<wbtest-cli-run>",
    ),
    Some("true"),
  )
  let interop_test_js =
    #|(() => {
    #|  const code = `
    #|    const fs = require('fs');
    #|    const os = require('os');
    #|    const path = require('path');
    #|    const dir = path.join(os.tmpdir(), 'emoon-cjs-esm-interop-' + Date.now() + '-' + Math.random().toString(16).slice(2));
    #|    fs.mkdirSync(dir, { recursive: true });
    #|    const cjsPath = path.join(dir, 'cjs.cjs');
    #|    const esmPath = path.join(dir, 'esm.mjs');
    #|    const entryPath = path.join(dir, 'entry.mjs');
    #|    fs.writeFileSync(cjsPath, [
    #|      "Object.defineProperty(exports, '__esModule', { value: true });",
    #|      "let lazyHits = 0;",
    #|      "Object.defineProperty(exports, 'autoUpdater', { enumerable: true, get() { return { ok: true }; } });",
    #|      "Object.defineProperty(exports, 'neverTouch', { enumerable: true, get() { lazyHits++; throw new Error('eager getter invoked'); } });",
    #|      "exports.getHits = () => lazyHits;",
    #|    ].join('\\n'));
    #|    fs.writeFileSync(esmPath, "export default 42; export const named = 'ok';");
    #|    fs.writeFileSync(entryPath, [
    #|      "import cjsPkg, { autoUpdater } from './cjs.cjs';",
    #|      "import esmDef, { named } from './esm.mjs';",
    #|      "const { autoUpdater: fromDef } = cjsPkg;",
    #|      "if (!fromDef || !fromDef.ok) throw new Error('missing default destructure');",
    #|      "if (!autoUpdater || !autoUpdater.ok) throw new Error('missing named getter');",
    #|      "if (cjsPkg.getHits() !== 0) throw new Error('eager getter hit');",
    #|      "if (esmDef !== 42 || named !== 'ok') throw new Error('esm interop mismatch');",
    #|    ].join('\\n'));
    #|    try {
    #|      require(entryPath);
    #|    } finally {
    #|      try { fs.unlinkSync(cjsPath); } catch {}
    #|      try { fs.unlinkSync(esmPath); } catch {}
    #|      try { fs.unlinkSync(entryPath); } catch {}
    #|    }
    #|  `;
    #|  return globalThis.__emoonNodeCliRun(JSON.stringify({ cwd: '/tmp', execPath: 'emoon', args: ['-e', code] }));
    #|})()
  match
    (realm.eval_script)(
      "if (" + interop_test_js + " !== 0) throw new Error('nonzero');",
      "<wbtest-cjs-esm-interop>",
    ) {
    Ok(_) => ()
    Err(e) => fail("cjs-esm interop test failed: " + e)
  }
  let fs_fd_test_js =
    #|(() => {
    #|  const code = `
    #|    const fs = require('node:fs');
    #|    const os = require('node:os');
    #|    const path = require('node:path');
    #|    const dir = path.join(os.tmpdir(), 'emoon-fs-fd-' + Date.now() + '-' + Math.random().toString(16).slice(2));
    #|    fs.mkdirSync(dir);
    #|    const lockPath = path.join(dir, 'lock');
    #|    const fd = fs.openSync(lockPath, 'wx', 0o600);
    #|    fs.writeSync(fd, 'pid=1\\n');
    #|    fs.fsyncSync(fd);
    #|    fs.closeSync(fd);
    #|    if (fs.readFileSync(lockPath, 'utf8') !== 'pid=1\\n') throw new Error('readback mismatch');
    #|    let code = '';
    #|    try { fs.openSync(lockPath, 'wx', 0o600); } catch (e) { code = e.code; }
    #|    if (code !== 'EEXIST') throw new Error('expected EEXIST, got ' + code);
    #|    fs.unlinkSync(lockPath);
    #|    fs.rmSync(dir, { recursive: true, force: true });
    #|  `;
    #|  return globalThis.__emoonNodeCliRun(JSON.stringify({ cwd: '/tmp', execPath: 'emoon', args: ['-e', code] }));
    #|})()
  match
    (realm.eval_script)(
      "if (" + fs_fd_test_js + " !== 0) throw new Error('nonzero');",
      "<wbtest-fs-fd>",
    ) {
    Ok(_) => ()
    Err(e) => fail("fs fd sync test failed: " + e)
  }
  let crypto_spawn_test_js =
    #|(() => {
    #|  const arr = new Uint8Array(16);
    #|  const ret = globalThis.crypto.getRandomValues(arr);
    #|  if (ret !== arr) throw new Error('getRandomValues did not return target array');
    #|  const uuid = globalThis.crypto.randomUUID();
    #|  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/.test(uuid)) {
    #|    throw new Error('invalid uuid: ' + uuid);
    #|  }
    #|  const code = `
    #|    const cp = require('node:child_process');
    #|    const child = cp.spawn('/bin/sh', ['-c', 'printf hello; printf err >&2']);
    #|    if (typeof child.stdout.resume !== 'function') throw new Error('stdout.resume missing');
    #|    if (typeof child.stderr.resume !== 'function') throw new Error('stderr.resume missing');
    #|    let out = '';
    #|    let err = '';
    #|    let closed = null;
    #|    child.stdout.on('data', (c) => { out += c.toString('utf8'); });
    #|    child.stderr.on('data', (c) => { err += c.toString('utf8'); });
    #|    child.on('close', (code) => { closed = code; });
    #|    globalThis.__wbSpawnState = () => ({ out, err, closed });
    #|  `;
    #|  const rc = globalThis.__emoonNodeCliRun(JSON.stringify({ cwd: '/tmp', execPath: 'emoon', args: ['-e', code] }));
    #|  if (rc !== 0) throw new Error('cli run rc=' + rc);
    #|  const deadline = Date.now() + 5000;
    #|  while (Date.now() < deadline) {
    #|    globalThis.__emoonMainPollFds();
    #|    const st = globalThis.__wbSpawnState();
    #|    if (st.closed !== null) {
    #|      if (st.closed !== 0 || st.out !== 'hello' || st.err !== 'err') {
    #|        throw new Error('unexpected spawn state: ' + JSON.stringify(st));
    #|      }
    #|      return 0;
    #|    }
    #|  }
    #|  throw new Error('spawn did not close in poll loop');
    #|})()
  match
    (realm.eval_script)(
      "if (" + crypto_spawn_test_js + " !== 0) throw new Error('nonzero');",
      "<wbtest-crypto-and-spawn>",
    ) {
    Ok(_) => ()
    Err(e) => fail("crypto & spawn test failed: " + e)
  }
  let perf_fetch_test_js =
    #|(() => {
    #|  const t0 = globalThis.performance.now();
    #|  if (typeof t0 !== 'number' || t0 < 0 || typeof globalThis.performance.timeOrigin !== 'number') {
    #|    throw new Error('invalid performance global');
    #|  }
    #|  const h = new globalThis.Headers([['Content-Type', 'text/html'], ['X-Test', 'a']]);
    #|  h.append('x-test', 'b');
    #|  if (h.get('content-type') !== 'text/html' || h.get('x-test') !== 'a, b' || !h.has('X-Test')) {
    #|    throw new Error('Headers mismatch');
    #|  }
    #|  const req = new globalThis.Request('app://dsh/index.html', { method: 'post', headers: h, body: 'hi' });
    #|  if (req.url !== 'app://dsh/index.html' || req.method !== 'POST' || req.headers.get('content-type') !== 'text/html') {
    #|    throw new Error('Request mismatch');
    #|  }
    #|  const res = globalThis.Response.json({ ok: true }, { status: 201 });
    #|  if (!res.ok || res.status !== 201 || res.headers.get('content-type') !== 'application/json') {
    #|    throw new Error('Response.json mismatch');
    #|  }
    #|  const cloned = res.clone();
    #|  let done = false;
    #|  let err = null;
    #|  Promise.all([req.text(), res.json(), cloned.arrayBuffer()]).then(([rt, rj, rab]) => {
    #|    if (rt !== 'hi' || !rj || rj.ok !== true || rab.byteLength !== JSON.stringify({ ok: true }).length) {
    #|      err = new Error('Fetch body decode mismatch');
    #|    }
    #|    done = true;
    #|  }, (e) => { err = e; done = true; });
    #|  globalThis.__wbPerfFetchState = () => ({ done, err: err ? String(err) : null });
    #|  return 0;
    #|})()
  match
    (realm.eval_script)(
      "if (" + perf_fetch_test_js + " !== 0) throw new Error('nonzero');",
      "<wbtest-perf-and-fetch>",
    ) {
    Ok(_) => ()
    Err(e) => fail("perf & fetch test failed: " + e)
  }
  ignore((realm.drain_microtasks)())
  assert_eq(
    (realm.eval_json)(
      "globalThis.__wbPerfFetchState().done === true && globalThis.__wbPerfFetchState().err === null",
      "<wbtest-perf-and-fetch-check>",
    ),
    Some("true"),
  )
  let bin_path = "/tmp/emoon-fetch-bin-" + @host_ffi.now_ms().to_string() + ".png"
  @fs.write_bytes_to_file(
    bin_path,
    Bytes::from_array([b'\x89', b'\x50', b'\x4e', b'\x47', b'\x00', b'\xff']),
  )
  defer (try { @fs.remove_file(bin_path) } catch { _ => () })
  let file_fetch_test_js =
    #|(() => {
    #|  if (typeof globalThis.fetch !== 'function') throw new Error('globalThis.fetch missing');
    #|  const code = `
    #|    const fs = require('fs');
    #|    const os = require('os');
    #|    const path = require('path');
    #|    const net = require('net');
    #|    const http = require('http');
    #|    if (typeof net.connect !== 'function' || typeof http.request !== 'function') {
    #|      throw new Error('net.connect or http.request missing');
    #|    }
    #|    const htmlPath = path.join(os.tmpdir(), 'emoon-fetch-test-' + Date.now() + '.html');
    #|    const binPath = __BIN_PATH__;
    #|    fs.writeFileSync(htmlPath, '<h1>ok</h1>');
    #|    let done = false;
    #|    let err = null;
    #|    Promise.all([
    #|      globalThis.fetch('file://' + htmlPath).then(async (r) => {
    #|        if (!r.ok || r.status !== 200 || !String(r.headers.get('content-type')).includes('text/html')) {
    #|          throw new Error('html fetch meta mismatch');
    #|        }
    #|        if (typeof r._bodyB64 !== 'string' || r._bodyByteLength !== 11) {
    #|          throw new Error('expected lazy _bodyB64 fast path');
    #|        }
    #|        const cloned = r.clone();
    #|        const wrapped = new globalThis.Response(r.body, { status: r.status, headers: r.headers });
    #|        if (wrapped._bodyB64 !== r._bodyB64 || wrapped._bodyByteLength !== 11) {
    #|          throw new Error('Response(res.body) did not preserve _bodyB64 fast path');
    #|        }
    #|        const txt = await wrapped.text();
    #|        if (txt !== '<h1>ok</h1>') throw new Error('html body mismatch: ' + txt);
    #|        if (!wrapped.bodyUsed || !r.bodyUsed) throw new Error('expected shared bodyUsed after wrapped.text()');
    #|        if (cloned.bodyUsed) throw new Error('cloned response should remain unconsumed');
    #|        if ((await cloned.text()) !== '<h1>ok</h1>') throw new Error('cloned html body mismatch');
    #|        const big = '🚀a日本語'.repeat(700);
    #|        const bigB64 = Buffer.from(big, 'utf8').toString('base64');
    #|        if (Buffer.from(bigB64, 'base64').toString('utf8') !== big) {
    #|          throw new Error('chunked base64/UTF-8 round-trip mismatch');
    #|        }
    #|        const invalidUtf8 = new globalThis.TextDecoder().decode(new Uint8Array([0xc0, 0xaf, 0xed, 0xa0, 0x80, 0xf4, 0x90, 0x80, 0x80, 0x41]));
    #|        if (!invalidUtf8.includes('\ufffd') || !invalidUtf8.endsWith('A')) {
    #|          throw new Error('expected replacement char for invalid UTF-8');
    #|        }
    #|        const rPlain = new globalThis.Response('hello');
    #|        const rWrap = new globalThis.Response(rPlain.body);
    #|        const rClone = rWrap.clone();
    #|        if ((await rClone.text()) !== 'hello') throw new Error('stream clone text mismatch');
    #|        if (!rClone.bodyUsed || rWrap.bodyUsed || rPlain.bodyUsed) throw new Error('stream clone must not consume parent');
    #|        if ((await rWrap.text()) !== 'hello') throw new Error('stream wrap text mismatch');
    #|        if (!rWrap.bodyUsed || !rPlain.bodyUsed) throw new Error('stream wrap must mark parent consumed');
    #|        const rStream = new globalThis.Response('stream-ok');
    #|        const rd = rStream.body.getReader();
    #|        const rdChunk = await rd.read();
    #|        if (rdChunk.done || !rStream.bodyUsed) throw new Error('getReader().read() must mark bodyUsed');
    #|        const streamMod = require('stream');
    #|        const earlyStream = new streamMod.Readable();
    #|        earlyStream.push(Buffer.from('early-data', 'utf8'));
    #|        earlyStream.push(null);
    #|        const earlyResp = new globalThis.Response(earlyStream);
    #|        if ((await earlyResp.text()) !== 'early-data') throw new Error('early-pushed Readable stream data lost');
    #|      }),
    #|      globalThis.fetch('file://' + binPath).then(async (r) => {
    #|        if (!r.ok || r.headers.get('content-type') !== 'image/png') {
    #|          throw new Error('bin fetch meta mismatch');
    #|        }
    #|        const u8 = await r.bytes();
    #|        if (u8.length !== 6 || u8[0] !== 0x89 || u8[4] !== 0x00 || u8[5] !== 0xff) {
    #|          throw new Error('bin body corrupted: ' + Array.from(u8).join(','));
    #|        }
    #|      }),
    #|    ]).then(() => { done = true; }, (e) => { err = String(e); done = true; }).finally(() => {
    #|      try { fs.unlinkSync(htmlPath); } catch {}
    #|    });
    #|    globalThis.__wbFileFetchState = () => ({ done, err });
    #|  `;
    #|  return globalThis.__emoonNodeCliRun(JSON.stringify({ cwd: '/tmp', execPath: 'emoon', args: ['-e', code] }));
    #|})()
  let file_fetch_script = file_fetch_test_js.replace(
    old="__BIN_PATH__",
    new=Json::string(bin_path).stringify(),
  )
  match
    (realm.eval_script)(
      "if (" + file_fetch_script + " !== 0) throw new Error('nonzero');",
      "<wbtest-file-fetch>",
    ) {
    Ok(_) => ()
    Err(e) => fail("file fetch test failed: " + e)
  }
  ignore((realm.drain_microtasks)())
  assert_eq(
    (realm.eval_json)(
      "globalThis.__wbFileFetchState()",
      "<wbtest-file-fetch-check>",
    ),
    Some("{\"done\":true,\"err\":null}"),
  )
}

///|
test "native base64 validation and js import scanner" {
  assert_eq(validate_base64_strict(""), 0)
  assert_eq(validate_base64_strict("YQ=="), 1)
  assert_eq(validate_base64_strict("YWI="), 2)
  assert_eq(validate_base64_strict("YWJj"), 3)
  assert_eq(validate_base64_strict("YWJ"), -1)
  assert_eq(validate_base64_strict("YR=="), -1)
  assert_eq(validate_base64_strict("YWN="), -1)
  assert_eq(validate_base64_strict("YQ==YWJj"), -1)
  assert_eq(validate_base64_strict("Y-_j"), -1)
  let js_sample = "import { a } from './a.js'; export * from \"./b.js\"; import './c.css'; const x = import('./d.js'); import('./a.js'); const notImp = fooimport('./no.js');"
  assert_eq(
    scan_js_imports_json(js_sample),
    "[\"./a.js\",\"./b.js\",\"./c.css\",\"./d.js\"]",
  )
}
