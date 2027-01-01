///|
let renderer_timers_active : Map[UInt64, Bool] = {}

///|
let renderer_web_primitives_cache : Ref[String?] = { val: None }

///|
let renderer_post_dom_hooks_cache : Ref[String?] = { val: None }

///|
fn renderer_post_dom_hooks_js() -> String {
  match renderer_post_dom_hooks_cache.val {
    Some(cached) => cached
    None => {
      let combined = renderer_lazy_web_primitives_hook_js() +
        ";\n" +
        renderer_lazy_dom_parser_hook_js() +
        ";\ndocument.readyState = 'loading';\n" +
        renderer_abort_signal_hook_js() +
        ";\n" +
        renderer_timer_wake_hook_js()
      let compacted = @heme_renderer.compact_js_source(combined)
      renderer_post_dom_hooks_cache.val = Some(compacted)
      compacted
    }
  }
}

///|
fn renderer_web_primitives_js() -> String {
  match renderer_web_primitives_cache.val {
    Some(cached) => cached
    None => {
      let compacted = @heme_renderer.compact_js_source(@electron_v2.web_primitives_js())
      renderer_web_primitives_cache.val = Some(compacted)
      compacted
    }
  }
}

///|
fn renderer_abort_signal_hook_js() -> String {
  let s =
    #|(() => {
    #|  const g = globalThis;
    #|  let AS, AC;
    #|  try { AS = g.AbortSignal; AC = g.AbortController; } catch (e) { try { g.console.error('AbortSignal load failed: ' + String(e && e.message || e)); } catch (_) {} return; }
    #|  if (typeof g.console.error === 'function') g.console.debug('AbortSignal load: signal=' + typeof AS + ' any=' + (typeof AS === 'function' ? typeof AS.any : 'n/a') + ' controller=' + typeof AC);
    #|  if (typeof AS !== 'function' || typeof AC !== 'function') return;
    #|  if (typeof AS.any !== 'function') {
    #|    AS.any = function(signals) {
    #|      if (arguments.length === 0) throw new TypeError('AbortSignal.any requires 1 argument');
    #|      if (signals === null || signals === undefined || typeof signals[Symbol.iterator] !== 'function') throw new TypeError('AbortSignal.any requires an iterable of AbortSignal objects');
    #|      const sources = [];
    #|      for (const s of signals) {
    #|        if (!s || typeof s.aborted !== 'boolean' || typeof s.addEventListener !== 'function') throw new TypeError('AbortSignal.any item is not an AbortSignal');
    #|        sources.push(s);
    #|      }
    #|      const ctrl = new AC();
    #|      const abortWith = (reason) => { if (!ctrl.signal.aborted) { try { ctrl.abort(reason); } catch (_) { try { ctrl.abort(); } catch (_) {} } } };
    #|      for (const s of sources) {
    #|        if (ctrl.signal.aborted) break;
    #|        if (s.aborted) { abortWith(s.reason); break; }
    #|        s.addEventListener('abort', () => abortWith(s.reason), { once: true });
    #|      }
    #|      return ctrl.signal;
    #|    };
    #|  }
    #|  if (typeof AS.timeout !== 'function') {
    #|    AS.timeout = function(ms) {
    #|      if (arguments.length === 0) throw new TypeError('AbortSignal.timeout requires 1 argument');
    #|      const ctrl = new AC();
    #|      setTimeout(() => { if (!ctrl.signal.aborted) { try { ctrl.abort(new Error('The operation timed out.')); } catch (_) { try { ctrl.abort(); } catch (_) {} } } }, Math.max(0, Number(ms) || 0));
    #|      return ctrl.signal;
    #|    };
    #|  }
    #|})();
  s
}

///|
fn renderer_lazy_web_primitives_hook_js() -> String {
  let s =
    #|(() => {
    #|  const g = globalThis;
    #|  const loadWp = g.__emoonGetWebPrimitivesJs;
    #|  delete g.__emoonGetWebPrimitivesJs;
    #|  if (typeof loadWp !== 'function') return;
    #|  let loaded = false;
    #|  const keys = ['DOMException', 'AbortController', 'AbortSignal', 'TextEncoder', 'TextDecoder', '__emoonRunAbortTimeouts'];
    #|  function ensureWp() {
    #|    if (loaded) return;
    #|    loaded = true;
    #|    for (const k of keys) {
    #|      const d = Object.getOwnPropertyDescriptor(g, k);
    #|      if (d && d.get && d.get.__emoonWpLazy) delete g[k];
    #|    }
    #|    if (g.crypto) {
    #|      const cd = Object.getOwnPropertyDescriptor(g.crypto, 'subtle');
    #|      if (cd && cd.get && cd.get.__emoonWpLazy) delete g.crypto.subtle;
    #|    }
    #|    (0, eval)(loadWp(''));
    #|  }
    #|  for (const k of keys) {
    #|    if (typeof g[k] === 'function') continue;
    #|    const getter = function() { ensureWp(); return g[k]; };
    #|    getter.__emoonWpLazy = true;
    #|    Object.defineProperty(g, k, {
    #|      configurable: true,
    #|      enumerable: false,
    #|      get: getter,
    #|      set(v) {
    #|        Object.defineProperty(g, k, { value: v, writable: true, enumerable: true, configurable: true });
    #|      },
    #|    });
    #|  }
    #|  if (g.crypto && typeof g.crypto.__emoonDigest === 'function' && !('subtle' in g.crypto)) {
    #|    const subtleGetter = function() { ensureWp(); return g.crypto.subtle; };
    #|    subtleGetter.__emoonWpLazy = true;
    #|    Object.defineProperty(g.crypto, 'subtle', {
    #|      configurable: true,
    #|      enumerable: true,
    #|      get: subtleGetter,
    #|    });
    #|  }
    #|})();
  s
}

///|
fn renderer_lazy_dom_parser_hook_js() -> String {
  let s =
    #|(() => {
    #|  const loadSvg = globalThis.__emoonGetSvgParserJs;
    #|  delete globalThis.__emoonGetSvgParserJs;
    #|  if (typeof loadSvg !== 'function' || typeof globalThis.DOMParser === 'function') return;
    #|  Object.defineProperty(globalThis, 'DOMParser', {
    #|    configurable: true,
    #|    enumerable: false,
    #|    get() {
    #|      delete globalThis.DOMParser;
    #|      (0, eval)(loadSvg(''));
    #|      return globalThis.DOMParser;
    #|    },
    #|    set(v) {
    #|      Object.defineProperty(globalThis, 'DOMParser', {
    #|        value: v, writable: true, enumerable: true, configurable: true,
    #|      });
    #|    },
    #|  });
    #|})();
  s
}

///|
fn hex_nibble(code : Int) -> Int {
  if code >= 48 && code <= 57 {
    code - 48
  } else if code >= 97 && code <= 102 {
    code - 87
  } else if code >= 65 && code <= 70 {
    code - 55
  } else {
    -1
  }
}

///|
fn decode_hex_bytes(hex : String) -> Bytes? {
  if hex.length() % 2 != 0 {
    return None
  }
  let out : Array[Byte] = []
  let mut i = 0
  while i < hex.length() {
    guard hex.get_char(i) is Some(c0) && hex.get_char(i + 1) is Some(c1) else {
      return None
    }
    let hi = hex_nibble(c0.to_int())
    let lo = hex_nibble(c1.to_int())
    if hi < 0 || lo < 0 {
      return None
    }
    out.push(((hi << 4) | lo).to_byte())
    i = i + 2
  }
  Some(Bytes::from_array(out))
}

///|
fn renderer_crypto_digest_hook_js() -> String {
  let s =
    #|(() => {
    #|  const hostSha256 = globalThis.__emoonRendererSha256Hex;
    #|  delete globalThis.__emoonRendererSha256Hex;
    #|  const hostRandomHex = globalThis.__emoonRendererRandomHex;
    #|  delete globalThis.__emoonRendererRandomHex;
    #|  if (!globalThis.crypto || typeof globalThis.crypto !== 'object') globalThis.crypto = {};
    #|  if (typeof hostRandomHex === 'function') {
    #|    if (typeof globalThis.crypto.getRandomValues !== 'function') {
    #|      globalThis.crypto.getRandomValues = (arr) => {
    #|        if (!arr || !ArrayBuffer.isView(arr)) throw new TypeError('The "typedArray" argument must be an instance of TypedArray');
    #|        if (arr instanceof DataView || arr instanceof Float32Array || arr instanceof Float64Array) throw new TypeError('The "typedArray" argument must be an integer TypedArray');
    #|        const bytes = new Uint8Array(arr.buffer, arr.byteOffset, arr.byteLength);
    #|        if (bytes.length === 0) return arr;
    #|        const hex = String(hostRandomHex(String(bytes.length)) || '');
    #|        if (hex.length !== bytes.length * 2) throw new Error('emoon: OS CSPRNG failed');
    #|        for (let i = 0; i < bytes.length; i++) bytes[i] = parseInt(hex.slice(i * 2, i * 2 + 2), 16) & 0xff;
    #|        return arr;
    #|      };
    #|    }
    #|    if (typeof globalThis.crypto.randomUUID !== 'function') {
    #|      globalThis.crypto.randomUUID = () => {
    #|        const h = String(hostRandomHex('16') || '').toLowerCase();
    #|        if (h.length !== 32) throw new Error('emoon: OS CSPRNG failed');
    #|        const variant = ((parseInt(h.slice(16, 17), 16) & 3) | 8).toString(16);
    #|        return h.slice(0, 8) + '-' + h.slice(8, 12) + '-4' + h.slice(13, 16) + '-' + variant + h.slice(17, 20) + '-' + h.slice(20, 32);
    #|      };
    #|    }
    #|  }
    #|  if (typeof hostSha256 !== 'function') return;
    #|  globalThis.crypto.__emoonDigest = (name, data) => {
    #|    if (name !== 'SHA-256') throw new Error('Unsupported digest algorithm: ' + name);
    #|    let view;
    #|    if (ArrayBuffer.isView(data)) {
    #|      view = new Uint8Array(data.buffer, data.byteOffset, data.byteLength);
    #|    } else if (data instanceof ArrayBuffer) {
    #|      view = new Uint8Array(data);
    #|    } else {
    #|      throw new TypeError('The provided value is not a BufferSource');
    #|    }
    #|    let hex = '';
    #|    for (let i = 0; i < view.length; i++) {
    #|      const h = view[i].toString(16);
    #|      hex += h.length === 1 ? '0' + h : h;
    #|    }
    #|    const digestHex = String(hostSha256(hex) || '');
    #|    const out = new Uint8Array(digestHex.length / 2);
    #|    for (let i = 0; i < out.length; i++) {
    #|      out[i] = parseInt(digestHex.slice(i * 2, i * 2 + 2), 16) & 0xff;
    #|    }
    #|    return out.buffer;
    #|  };
    #|})();
  s
}

///|
fn renderer_timer_wake_hook_js() -> String {
  let s =
    #|(() => {
    #|  const hostNowMs = globalThis.__emoonRendererNowMs;
    #|  delete globalThis.__emoonRendererNowMs;
    #|  if (typeof hostNowMs === 'function') {
    #|    const wallNow = () => Number(hostNowMs('')) || 0;
    #|    Date.now = wallNow;
    #|    if (globalThis.performance && typeof globalThis.performance === 'object') {
    #|      const origin = wallNow();
    #|      globalThis.performance.now = () => Math.max(0, wallNow() - origin);
    #|    }
    #|  }
    #|  const wake = globalThis.__emoonRendererTimerWake;
    #|  delete globalThis.__emoonRendererTimerWake;
    #|  if (typeof wake !== 'function') return true;
    #|  const origST = globalThis.setTimeout;
    #|  const origCT = globalThis.clearTimeout;
    #|  const origSI = globalThis.setInterval;
    #|  const origCI = globalThis.clearInterval;
    #|  const origRAF = globalThis.requestAnimationFrame;
    #|  const origCAF = globalThis.cancelAnimationFrame;
    #|  const activeTimerIds = new Set();
    #|  const activeRafIds = new Set();
    #|  let stickyActive = false;
    #|  let reported = false;
    #|  function sync() {
    #|    const need = stickyActive || activeTimerIds.size > 0 || activeRafIds.size > 0;
    #|    if (need !== reported) {
    #|      reported = need;
    #|      wake(need ? '1' : '0');
    #|    }
    #|  }
    #|  if (typeof origST === 'function') {
    #|    globalThis.setTimeout = function(fn, delay, ...args) {
    #|      if (typeof fn !== 'function') {
    #|        stickyActive = true;
    #|        sync();
    #|        return origST.call(this, fn, delay, ...args);
    #|      }
    #|      let id = 0;
    #|      const wrapped = function(...cbArgs) {
    #|        activeTimerIds.delete(id);
    #|        try { return fn.apply(this, cbArgs); }
    #|        finally { sync(); }
    #|      };
    #|      id = origST.call(this, wrapped, delay, ...args);
    #|      if (id !== undefined && id !== null) activeTimerIds.add(id);
    #|      sync();
    #|      return id;
    #|    };
    #|  }
    #|  if (typeof origCT === 'function') {
    #|    globalThis.clearTimeout = function(id) {
    #|      activeTimerIds.delete(id);
    #|      sync();
    #|      return origCT.call(this, id);
    #|    };
    #|  }
    #|  if (typeof origSI === 'function') {
    #|    globalThis.setInterval = function(fn, delay, ...args) {
    #|      const id = origSI.call(this, fn, delay, ...args);
    #|      if (id !== undefined && id !== null) activeTimerIds.add(id);
    #|      else stickyActive = true;
    #|      sync();
    #|      return id;
    #|    };
    #|  }
    #|  if (typeof origCI === 'function') {
    #|    globalThis.clearInterval = function(id) {
    #|      activeTimerIds.delete(id);
    #|      sync();
    #|      return origCI.call(this, id);
    #|    };
    #|  }
    #|  if (typeof origRAF === 'function') {
    #|    globalThis.requestAnimationFrame = function(fn) {
    #|      if (typeof fn !== 'function') {
    #|        stickyActive = true;
    #|        sync();
    #|        return origRAF.call(this, fn);
    #|      }
    #|      let id = 0;
    #|      const wrapped = function(ts) {
    #|        activeRafIds.delete(id);
    #|        try { return fn.call(this, ts); }
    #|        finally { sync(); }
    #|      };
    #|      id = origRAF.call(this, wrapped);
    #|      if (id !== undefined && id !== null) activeRafIds.add(id);
    #|      sync();
    #|      return id;
    #|    };
    #|  }
    #|  if (typeof origCAF === 'function') {
    #|    globalThis.cancelAnimationFrame = function(id) {
    #|      activeRafIds.delete(id);
    #|      sync();
    #|      return origCAF.call(this, id);
    #|    };
    #|  }
    #|  return true;
    #|})()
  s
}

///|
extern "C" fn x11_window_action(id : Int, lift : Int) -> Int = "emoon_x11_window_action"

///|
/// Positive replies are managed window IDs. Zero means no dispatcher.
fn dispatch_window(rt : @electron_v2.ElectronV2Runtime, request : String, testing? : Bool = false) -> Int {
  let message = try {
    @json.parse(request)
  } catch {
    _ => return -1
  }
  match message {
    Array(items) =>
      match items {
        [String("test-eval"), Number(n, ..), String(source)] if testing =>
          dispatch_test_eval(rt, n, source)
        [String("test-hit"), Number(n, ..), Number(x, ..), Number(y, ..)] if testing =>
          dispatch_test_hit(rt, n, x, y)
        [String("create"), String(title), Number(w, ..), Number(h, ..)] =>
          dispatch_create_window(rt, title, w, h, true)
        [
          String("create"),
          String(title),
          Number(w, ..),
          Number(h, ..),
          True,
        ] => dispatch_create_window(rt, title, w, h, true)
        [
          String("create"),
          String(title),
          Number(w, ..),
          Number(h, ..),
          False,
        ] => dispatch_create_window(rt, title, w, h, false)
        [String("raise"), Number(n, ..)] => {
          if n < 1.0 || n > 2147483647.0 || n != n.to_int().to_double() {
            return -1
          }
          guard rt.windows.get(n.to_int().to_uint64()) is Some(_) &&
            rt.gpui_backend_name() is Ok("gpui-x11") else { return -1 }
          x11_window_action(n.to_int(), 1)
        }
        [String("setVisible"), Number(n, ..), True] => {
          if n < 1.0 || n > 2147483647.0 || n != n.to_int().to_double() {
            return -1
          }
          let id = n.to_int().to_uint64()
          match rt.window_set_visible(id, true) {
            Ok(_) => {
              // Mapping an X11 window loses the old back buffer.
              if rt.windows.get(id) is Some(win) && win.document_started {
                ignore(rt.window_render_to_gpui(id))
              }
              0
            }
            Err(_) => -1
          }
        }
        [String("setVisible"), Number(n, ..), False] => {
          if n < 1.0 || n > 2147483647.0 || n != n.to_int().to_double() {
            return -1
          }
          match rt.window_set_visible(n.to_int().to_uint64(), false) {
            Ok(_) => 0
            Err(_) => -1
          }
        }
        [String("destroy"), Number(n, ..)] => {
          if n < 1.0 || n > 2147483647.0 || n != n.to_int().to_double() {
            return -1
          }
          let id = n.to_int().to_uint64()
          let before = ipc_pending_count(rt, id)
          match rt.destroy_window(id) {
            Ok(_) => {
              renderer_timers_active.remove(id)
              preload_ipc_dirty.remove(id)
              renderer_res_dirty.remove(id)
              @electron_v2.clear_bridge_dirty(id)
              let windows = rt.window_count()
              println(
                "emoon: destroyed window id=\{id} windows=\{windows}",
              )
              ipc_pending_release(rt, id, "destroy", before)
              0
            }
            Err(_) => -1
          }
        }
        [String("loadFile"), Number(n, ..), String(path), preload] =>
          dispatch_load_file(rt, n, path, preload, [], "linux")
        [
          String("loadFile"),
          Number(n, ..),
          String(path),
          preload,
          Array(argument_values),
          String(platform),
        ] => {
          let arguments : Array[String] = []
          for value in argument_values {
            guard value is String(text) else { return -1 }
            arguments.push(text)
          }
          dispatch_load_file(rt, n, path, preload, arguments, platform)
        }
        [
          String("loadFile"), Number(n, ..), String(path), preload,
          Array(values), String(platform),
          Array([String(href), String(pathname), String(search), String(hash)]),
        ] => {
          let arguments : Array[String] = []
          for value in values {
            guard value is String(text) else { return -1 }
            arguments.push(text)
          }
          if !href.has_prefix("file:///") || href != "file://" + pathname + search + hash {
            return -1
          }
          dispatch_load_file(rt, n, path, preload, arguments, platform,
            location=(href, pathname, search, hash))
        }
        [String("loadURL"), Number(n, ..), Number(generation, ..), bundle, preload] =>
          dispatch_load_url(rt, n, generation, bundle, preload, [], "linux")
        [
          String("loadURL"),
          Number(n, ..),
          Number(generation, ..),
          bundle,
          preload,
          Array(argument_values),
          String(platform),
        ] => {
          let arguments : Array[String] = []
          for value in argument_values {
            guard value is String(text) else { return -1 }
            arguments.push(text)
          }
          dispatch_load_url(rt, n, generation, bundle, preload, arguments, platform)
        }
        _ => -1
      }
    _ => -1
  }
}

///|
fn dispatch_create_window(
  rt : @electron_v2.ElectronV2Runtime,
  title : String,
  w : Double,
  h : Double,
  visible : Bool,
) -> Int {
  if w <= 0.0 || h <= 0.0 || w > 2147483647.0 || h > 2147483647.0 ||
    w != w.to_int().to_double() || h != h.to_int().to_double() {
    return -1
  }
  let profile = @env.get_env_var("EMOON_STARTUP_PROFILE") == Some("1")
  perf_trace("window.create.start", "")
  let t_win0 = if profile { @host_ffi.now_ms() } else { 0UL }
  match rt.create_window(title, w, h, visible~) {
    Err(_) => -1
    Ok(id) => {
      if rt.gpui_backend_name() is Ok("gpui-x11") {
        ignore(x11_window_action(id.to_int(), 0))
      }
      perf_trace("window.create.done", "id=" + id.to_string())
      if profile {
        println("EMOON_PROFILE window.create id=" + id.to_string() + " ms=" + (@host_ffi.now_ms() - t_win0).to_string())
      }
      println(
        "emoon: managed window id=\{id} size=\{w.to_int()}x\{h.to_int()} count=\{rt.window_count()}",
      )
      id.to_int()
    }
  }
}

///|
struct NavigationResource {
  parent : String
  reference : String
  url : String
  status : Int
  headers : Map[String, String]
  body : Bytes
  imports : Array[String]
}

///|
struct NavigationBundle {
  url : String
  origin : String
  protocol : String
  host : String
  hostname : String
  port : String
  pathname : String
  search : String
  hash : String
  status : Int
  headers : Map[String, String]
  body : Bytes
  resources : Map[String, NavigationResource]
}

///|
enum DocumentResources {
  AppResources
  UrlResources(NavigationBundle)
}

///|
struct DocumentInput {
  page : String
  html : String
  resources : DocumentResources
  location_url : String
  location_origin : String
  location_protocol : String
  location_host : String
  location_hostname : String
  location_port : String
  location_pathname : String
  location_search : String
  location_hash : String
}

///|
fn base64_value(code : Int) -> Int {
  if code >= 65 && code <= 90 {
    code - 65
  } else if code >= 97 && code <= 122 {
    code - 97 + 26
  } else if code >= 48 && code <= 57 {
    code - 48 + 52
  } else if code == 43 {
    62
  } else if code == 47 {
    63
  } else {
    -1
  }
}

///|
fn decode_base64(text : String) -> Bytes? {
  if text.length() % 4 != 0 {
    return None
  }
  let out : Array[Byte] = []
  let mut index = 0
  while index < text.length() {
    guard text.get_char(index) is Some(c0) else { return None }
    guard text.get_char(index + 1) is Some(c1) else { return None }
    guard text.get_char(index + 2) is Some(c2) else { return None }
    guard text.get_char(index + 3) is Some(c3) else { return None }
    if c0 == '=' || c1 == '=' {
      return None
    }
    let pad2 = c2 == '='
    let pad3 = c3 == '='
    if (pad2 && !pad3) || ((pad2 || pad3) && index + 4 != text.length()) {
      return None
    }
    let v0 = base64_value(c0.to_int())
    let v1 = base64_value(c1.to_int())
    let v2 = if pad2 { 0 } else { base64_value(c2.to_int()) }
    let v3 = if pad3 { 0 } else { base64_value(c3.to_int()) }
    if v0 < 0 || v1 < 0 || (!pad2 && v2 < 0) || (!pad3 && v3 < 0) {
      return None
    }
    out.push(((v0 << 2) | (v1 >> 4)).to_byte())
    if !pad2 {
      out.push((((v1 & 15) << 4) | (v2 >> 2)).to_byte())
    }
    if !pad3 {
      out.push((((v2 & 3) << 6) | v3).to_byte())
    }
    index = index + 4
  }
  Some(Bytes::from_array(out))
}

///|
fn json_string_field(obj : Map[String, Json], key : String) -> String? {
  match obj.get(key) {
    Some(String(text)) => Some(text)
    _ => None
  }
}

///|
fn json_integer(value : Json) -> Int? {
  match value {
    Number(n, ..) =>
      if n >= -2147483648.0 && n <= 2147483647.0 && n == n.to_int().to_double() {
        Some(n.to_int())
      } else {
        None
      }
    _ => None
  }
}

///|
fn parse_header_map(value : Json) -> Map[String, String]? {
  guard value is Object(obj) else { return None }
  let headers : Map[String, String] = Map([])
  for key, item in obj {
    match item {
      String(text) => headers.set(key.to_lower(), text)
      Array(values) => {
        let parts : Array[String] = []
        for part in values {
          guard part is String(text) else { return None }
          parts.push(text)
        }
        headers.set(key.to_lower(), parts.join(", "))
      }
      _ => return None
    }
  }
  Some(headers)
}

///|
fn parse_response_body(obj : Map[String, Json]) -> Bytes? {
  guard json_string_field(obj, "bodyBase64") is Some(encoded) else { return None }
  guard decode_base64(encoded) is Some(body) else { return None }
  if body.length() > 8 * 1024 * 1024 {
    return None
  }
  match obj.get("byteLength") {
    Some(value) =>
      match json_integer(value) {
        Some(expected) => if expected != body.length() { return None }
        None => return None
      }
    None => ()
  }
  Some(body)
}

///|
fn parse_navigation_resource(value : Json) -> NavigationResource? {
  guard value is Object(obj) else { return None }
  guard json_string_field(obj, "parent") is Some(parent) else { return None }
  guard json_string_field(obj, "reference") is Some(reference) else { return None }
  guard json_string_field(obj, "url") is Some(url) else { return None }
  if parent.length() > 4096 || reference.length() > 4096 || url.length() == 0 ||
    url.length() > 4096 {
    return None
  }
  guard obj.get("status") is Some(status_json) else { return None }
  guard json_integer(status_json) is Some(status) else { return None }
  if status < 100 || status > 599 {
    return None
  }
  guard obj.get("headers") is Some(headers_json) else { return None }
  guard parse_header_map(headers_json) is Some(raw_headers) else { return None }
  guard parse_response_body(obj) is Some(body) else { return None }
  let imports : Array[String] = []
  match obj.get("imports") {
    Some(Array(items)) =>
      for item in items {
        guard item is String(specifier) else { return None }
        if specifier.length() > 4096 {
          return None
        }
        imports.push(specifier)
      }
    Some(_) => return None
    None => ()
  }
  Some({
    parent,
    reference,
    url,
    status,
    headers: @electron_v2.sanitize_response_headers(raw_headers, false),
    body,
    imports,
  })
}

///|
fn navigation_resource_key(parent : String, reference : String) -> String {
  parent + "\n" + reference
}

///|
fn parse_navigation_bundle(value : Json) -> NavigationBundle? {
  guard value is Object(obj) else { return None }
  guard json_string_field(obj, "url") is Some(url) else { return None }
  guard json_string_field(obj, "origin") is Some(origin) else { return None }
  guard json_string_field(obj, "protocol") is Some(protocol) else { return None }
  guard json_string_field(obj, "host") is Some(host) else { return None }
  guard json_string_field(obj, "hostname") is Some(hostname) else { return None }
  guard json_string_field(obj, "port") is Some(port) else { return None }
  guard json_string_field(obj, "pathname") is Some(pathname) else { return None }
  guard json_string_field(obj, "search") is Some(search) else { return None }
  guard json_string_field(obj, "hash") is Some(hash) else { return None }
  if url.length() == 0 || url.length() > 4096 || origin.length() > 512 ||
    protocol.length() == 0 || protocol.length() > 64 || host.length() > 512 ||
    hostname.length() > 512 || port.length() > 16 || pathname.length() > 4096 ||
    search.length() > 4096 || hash.length() > 4096 {
    return None
  }
  guard obj.get("status") is Some(status_json) else { return None }
  guard json_integer(status_json) is Some(status) else { return None }
  if status < 100 || status > 599 {
    return None
  }
  guard obj.get("headers") is Some(headers_json) else { return None }
  guard parse_header_map(headers_json) is Some(raw_headers) else { return None }
  guard parse_response_body(obj) is Some(body) else { return None }
  let resources : Map[String, NavigationResource] = Map([])
  let mut total = body.length()
  match obj.get("resources") {
    Some(Array(items)) => {
      if items.length() > 64 {
        return None
      }
      for item in items {
        guard parse_navigation_resource(item) is Some(resource) else { return None }
        total = total + resource.body.length()
        if total > 24 * 1024 * 1024 {
          return None
        }
        resources.set(
          navigation_resource_key(resource.parent, resource.reference),
          resource,
        )
      }
    }
    Some(_) => return None
    None => ()
  }
  Some({
    url,
    origin,
    protocol,
    host,
    hostname,
    port,
    pathname,
    search,
    hash,
    status,
    headers: @electron_v2.sanitize_response_headers(raw_headers, false),
    body,
    resources,
  })
}

///|
fn begin_document_load(rt : @electron_v2.ElectronV2Runtime, id : UInt64) -> Bool {
  let pending_before = ipc_pending_count(rt, id)
  guard rt.windows.get(id) is Some(win) else { return false }
  guard win.begin_document() is Ok(_) else { return false }
  renderer_timers_active.remove(id)
  preload_ipc_dirty.remove(id)
  renderer_res_dirty.remove(id)
  @electron_v2.clear_bridge_dirty(id)
  ipc_begin_load(rt, id)
  ipc_pending_release(rt, id, "document-replacement", pending_before)
  true
}

///|
fn finish_document_load(
  rt : @electron_v2.ElectronV2Runtime,
  id : UInt64,
  result : Int,
) -> Int {
  if result != id.to_int() {
    renderer_timers_active.remove(id)
    preload_ipc_dirty.remove(id)
    renderer_res_dirty.remove(id)
    @electron_v2.clear_bridge_dirty(id)
    guard rt.windows.get(id) is Some(win) else { return -1 }
    guard win.discard_document() is Ok(_) else { return -1 }
  }
  result
}

///|
fn dispatch_load_file(
  rt : @electron_v2.ElectronV2Runtime,
  window_number : Double,
  path : String,
  preload : Json,
  arguments : Array[String],
  platform : String,
  location? : (String, String, String, String) = ("about:blank", "blank", "", ""),
) -> Int {
  if window_number != window_number.to_int().to_double() ||
    window_number < 1.0 || window_number > 2147483647.0 {
    return -1
  }
  let n = window_number.to_int()
  let id = n.to_uint64()
  guard rt.read_resource_utf8(path) is Some(html) else { return -2 }
  let input : DocumentInput = {
    page: path,
    html,
    resources: AppResources,
    location_url: location.0,
    location_origin: "null",
    location_protocol: if location.0.has_prefix("file:") { "file:" } else { "about:" },
    location_host: "",
    location_hostname: "",
    location_port: "",
    location_pathname: location.1,
    location_search: location.2,
    location_hash: location.3,
  }
  guard begin_document_load(rt, id) else { return -1 }
  let result = load_document(
    rt,
    id,
    input,
    preload,
    additional_arguments=arguments,
    platform~,
  )
  finish_document_load(rt, id, result)
}

///|
fn dispatch_load_url(
  rt : @electron_v2.ElectronV2Runtime,
  window_number : Double,
  generation : Double,
  bundle_json : Json,
  preload : Json,
  arguments : Array[String],
  platform : String,
) -> Int {
  if window_number != window_number.to_int().to_double() ||
    window_number < 1.0 || window_number > 2147483647.0 ||
    generation < 0.0 || generation > 2147483647.0 ||
    generation != generation.to_int().to_double() {
    return -1
  }
  guard parse_navigation_bundle(bundle_json) is Some(bundle) else { return -9 }
  ignore((bundle.status, bundle.headers))
  let n = window_number.to_int()
  let id = n.to_uint64()
  let input : DocumentInput = {
    page: bundle.url,
    html: @utf8.decode_lossy(bundle.body[:]),
    resources: UrlResources(bundle),
    location_url: bundle.url,
    location_origin: bundle.origin,
    location_protocol: bundle.protocol,
    location_host: bundle.host,
    location_hostname: bundle.hostname,
    location_port: bundle.port,
    location_pathname: bundle.pathname,
    location_search: bundle.search,
    location_hash: bundle.hash,
  }
  guard begin_document_load(rt, id) else { return -1 }
  let result = load_document(
    rt,
    id,
    input,
    preload,
    additional_arguments=arguments,
    platform~,
  )
  if result == n {
    match rt.windows.get(id) {
      Some(win) => win.commit_url(bundle.url)
      None => ()
    }
  }
  finish_document_load(rt, id, result)
}

///|
fn load_document(
  rt : @electron_v2.ElectronV2Runtime,
  id : UInt64,
  input : DocumentInput,
  preload : Json,
  additional_arguments? : Array[String] = [],
  platform? : String = "linux",
) -> Int {
  let frames : Array[String] = []
  let path = match preload {
    Null => None
    String(script) => Some(script)
    Array([window_script, Array(sources)]) => {
      for item in sources {
        guard item is String(source) else { return -1 }
        frames.push(source)
      }
      match window_script {
        Null => Some("")
        String(script) => Some(script)
        _ => return -1
      }
    }
    _ => return -1
  }
  if path is Some(script) {
    let result = run_preload(rt, id, script, additional_arguments, platform,
      frames~, location_json=document_location_json(input))
    if result != 0 { return result }
    ipc_stage_outbox(rt, id, true)
  }
  let profile = @env.get_env_var("EMOON_STARTUP_PROFILE") == Some("1")
  perf_trace("document.html_css_init.start", input.page)
  let t_html0 = if profile { @host_ffi.now_ms() } else { 0UL }
  let parsed_root = @html.parse_document_v2(input.html)
  let sheet_slots = []
  let css = collect_stylesheets_from_root(
    rt, input.page, parsed_root, input.resources, slots=Some(sheet_slots),
  )
  guard rt.windows.get(id) is Some(window) else { return -1 }
  window.layout.set_icon_reader(icon_reader(input.page, input.resources, rt.app_dir, rt.vfs))
  // Browser UA default: the HTML hidden attribute removes an element from layout.
  css.push("[hidden]{display:none !important}")
  guard rt.window_set_html(id, input.html, css~) is Ok(_) else { return -1 }
  perf_trace("document.html_css_init.done", input.page)
  if profile {
    println("EMOON_PROFILE document.html_css_init ms=" + (@host_ffi.now_ms() - t_html0).to_string())
  }
  // Defer initial Crater layout until first_frame_sync (or on-demand if a
  // renderer script queries live geometry before first frame).
  perf_trace("document.pre_script_layout.start", "")
  perf_trace("document.pre_script_layout.done", "deferred=true")
  let rendered = run_renderer(
    rt, id, input, path is Some(_), sheet_slots, parsed_root=Some(parsed_root),
  )
  if rendered == 0 {
    id.to_int()
  } else {
    rendered
  }
}

///|
fn strip_query_and_fragment(reference : String) -> String {
  let mut end = reference.length()
  match reference.find("?") {
    Some(index) => if index < end { end = index }
    None => ()
  }
  match reference.find("#") {
    Some(index) => if index < end { end = index }
    None => ()
  }
  reference.exact_view(start=0, end=end).to_owned()
}

///|
/// Resolve a local relative resource reference against the current document
/// path. Remote schemes, absolute paths, queries/fragments on unsafe names and
/// escapes above the application root are rejected.
fn resolve_relative(page : String, reference : String) -> String? {
  let raw = strip_query_and_fragment(reference)
  if raw == "" || raw.has_prefix("/") || raw.contains("://") ||
    raw.has_prefix("data:") || raw.has_prefix("javascript:") ||
    raw.has_prefix("mailto:") || raw.has_prefix("blob:") {
    return None
  }
  let parts = page.split("/").map(p => p.to_owned()).collect()
  if parts.is_empty() {
    return None
  }
  ignore(parts.pop())
  for part in raw.split("/") {
    let text = part.to_owned()
    if text == "" || text == "." {
      continue
    }
    if text == ".." {
      if parts.is_empty() {
        return None
      }
      ignore(parts.pop())
      continue
    }
    for c in text {
      match c {
        'a'..='z' | 'A'..='Z' | '0'..='9' | '_' | '-' | '.' | '@' | '+' | '~' => ()
        _ => return None
      }
    }
    parts.push(text)
  }
  if parts.is_empty() {
    None
  } else {
    Some(parts.join("/"))
  }
}

///|
/// Resolve one document subresource. Application documents use the existing
/// path confinement rules; custom-protocol documents use only resources that
/// were fetched by the trusted Main navigation collector for this exact edge.
fn resolve_document_resource(
  rt : @electron_v2.ElectronV2Runtime,
  resources : DocumentResources,
  base : String,
  reference : String,
) -> (String, String)? {
  match resources {
    AppResources =>
      match resolve_relative(base, reference) {
        Some(path) =>
          match rt.read_resource_utf8(path) {
            Some(text) => Some((path, text))
            None => None
          }
        None => None
      }
    UrlResources(bundle) =>
      match bundle.resources.get(navigation_resource_key(base, reference)) {
        Some(resource) =>
          Some((resource.url, @utf8.decode_lossy(resource.body[:])))
        None => None
      }
  }
}

///|
fn collect_stylesheets(
  rt : @electron_v2.ElectronV2Runtime,
  page : String,
  source : String,
  resources : DocumentResources,
) -> Array[String] {
  collect_stylesheets_from_root(rt, page, @html.parse_document_v2(source), resources)
}

///|
fn collect_stylesheets_from_root(
  rt : @electron_v2.ElectronV2Runtime,
  page : String,
  root : @html.Element,
  resources : DocumentResources,
  slots? : Array[Json]? = None,
) -> Array[String] {
  let css : Array[String] = []
  fn add_sheet(el : @html.Element, text : String) -> Unit {
    let kind = el.attributes.get("type").unwrap_or("").trim().to_owned().to_lower()
    if text.is_empty() || (kind != "" && kind != "text/css") { return }
    let media = el.attributes.get("media").unwrap_or("").trim().to_owned()
    if media.is_empty() || media.to_lower() == "all" {
      css.push(text)
    } else if !media.contains("{") && !media.contains("}") && !media.contains(";") {
      css.push("@media " + media + " {\n" + text + "\n}")
    }
  }
  fn visit(el : @html.Element) -> Unit {
    let start = css.length()
    match el.tag {
      "style" => {
        let mut text = ""
        for child in el.children {
          if child is Text(part) {
            text += part
          }
        }
        add_sheet(el, text)
      }
      "link" => {
        let rel = match el.attributes.get("rel") {
          Some(value) => value.to_lower()
          None => ""
        }
        if rel.split(" ").any(fn(token) { token == "stylesheet" }) && !el.attributes.contains("disabled") {
          match el.attributes.get("href") {
            Some(href) =>
              match load_css_with_imports(rt, resources, page, href, 0) {
                Some(text) => add_sheet(el, text)
                None => ()
              }
            None => ()
          }
        }
      }
      "template" | "noscript" => ()
      _ =>
        for child in el.children {
          if child is Element(item) {
            visit(item)
          }
        }
    }
    // An empty or inactive sheet still occupies a position in the DOM.
    // Only loaded author sheets have a slot in the navigation baseline.
    if slots is Some(entries) && el.tag is ("style" | "link") {
      let slot = if css.length() > start { start } else { -1 }
      entries.push(Json::array([Json::string(el.tag), Json::number(slot.to_double())]))
    }
  }
  visit(root)
  css
}

///|
fn strip_css_quotes(text : String) -> String {
  let trimmed = text.trim()
  if trimmed.length() >= 2 {
    let first = trimmed.get_char(0)
    let last = trimmed.get_char(trimmed.length() - 1)
    if (first is Some('"') && last is Some('"')) ||
      (first is Some('\'') && last is Some('\'')) {
      return trimmed.exact_view(start=1, end=trimmed.length() - 1).to_owned()
    }
  }
  trimmed.to_owned()
}

///|
fn css_import_target(statement : String) -> String? {
  match statement.find("url(") {
    Some(index) => {
      let rest = statement.exact_view(start=index + 4).to_owned()
      match rest.find(")") {
        Some(end) => Some(strip_css_quotes(rest.exact_view(start=0, end=end).to_owned()))
        None => None
      }
    }
    None => {
      match statement.find("\"") {
        Some(start) => {
          let rest = statement.exact_view(start=start + 1).to_owned()
          match rest.find("\"") {
            Some(end) => Some(rest.exact_view(start=0, end=end).to_owned())
            None => None
          }
        }
        None =>
          match statement.find("'") {
            Some(start) => {
              let rest = statement.exact_view(start=start + 1).to_owned()
              match rest.find("'") {
                Some(end) => Some(rest.exact_view(start=0, end=end).to_owned())
                None => None
              }
            }
            None => None
          }
      }
    }
  }
}

///|
fn load_css_with_imports(
  rt : @electron_v2.ElectronV2Runtime,
  resources : DocumentResources,
  base : String,
  reference : String,
  depth : Int,
) -> String? {
  guard resolve_document_resource(rt, resources, base, reference)
    is Some((resource_base, source)) else { return None }
  if depth >= 4 {
    return Some(source)
  }
  let out = StringBuilder()
  let mut rest = source
  let mut imports = 0
  while imports < 32 {
    match rest.find("@import") {
      Some(index) => {
        out.write_string(rest.exact_view(start=0, end=index).to_owned())
        let after = rest.exact_view(start=index + 7).to_owned()
        match after.find(";") {
          Some(end) => {
            let statement = after.exact_view(start=0, end=end).to_owned()
            match css_import_target(statement) {
              Some(target) =>
                match load_css_with_imports(rt, resources, resource_base, target, depth + 1) {
                  Some(imported) => out.write_string("\n" + imported + "\n")
                  None => ()
                }
              None => ()
            }
            rest = after.exact_view(start=end + 1).to_owned()
            imports = imports + 1
          }
          None => {
            out.write_string(rest)
            rest = ""
            break
          }
        }
      }
      None => {
        out.write_string(rest)
        rest = ""
        break
      }
    }
  }
  if rest != "" {
    out.write_string(rest)
  }
  Some(out.to_string())
}

///|
#derive(Eq)
enum ScriptKind {
  Classic
  Module
}

///|
struct CollectedScript {
  reference : String?
  code : String
  kind : ScriptKind
}

///|
fn collect_scripts(
  _page : String,
  source : String,
) -> Result[Array[CollectedScript], String] {
  collect_scripts_from_root(@html.parse_document_v2(source))
}

///|
fn collect_scripts_from_root(
  root : @html.Element,
) -> Result[Array[CollectedScript], String] {
  let scripts : Array[CollectedScript] = []
  let mut error : String? = None
  fn visit(el : @html.Element) -> Unit {
    if error is Some(_) {
      return
    }
    match el.tag {
      "base" => error = Some("base element is unsupported")
      "template" | "noscript" => ()
      "script" => {
        let script_type = match el.attributes.get("type") {
          Some(value) => value.trim().to_lower().to_owned()
          None => ""
        }
        let kind = if script_type == "" || script_type == "text/javascript" ||
          script_type == "application/javascript" {
          Classic
        } else if script_type == "module" {
          Module
        } else {
          error = Some("unsupported script type: " + script_type)
          return
        }
        match el.attributes.get("src") {
          Some(src) => scripts.push({ reference: Some(src), code: "", kind })
          None => {
            let mut code = ""
            for child in el.children {
              if child is Text(part) {
                code += part
              }
            }
            if code != "" {
              scripts.push({ reference: None, code, kind })
            }
          }
        }
      }
      _ =>
        for child in el.children {
          if child is Element(item) {
            visit(item)
          }
        }
    }
  }
  visit(root)
  match error {
    Some(message) => Err(message)
    None => Ok(scripts)
  }
}

///|
fn app_module_url(rt : @electron_v2.ElectronV2Runtime, rel_path : String) -> String {
  if rel_path.contains("://") {
    rel_path
  } else {
    match rt.app_dir {
      Some(root) =>
        if root.has_suffix("/") {
          "file://" + root + rel_path
        } else {
          "file://" + root + "/" + rel_path
        }
      None =>
        if rel_path.has_prefix("/") {
          "file://" + rel_path
        } else {
          "file:///" + rel_path
        }
    }
  }
}

///|
fn register_navigation_modules(
  rt : @electron_v2.ElectronV2Runtime,
  win : @electron_v2.ManagedWindow,
  resources : DocumentResources,
) -> Int {
  match resources {
    AppResources => {
      let root_prefix = match rt.app_dir {
        Some(root) =>
          if root.has_suffix("/") {
            "file://" + root
          } else {
            "file://" + root + "/"
          }
        None => ""
      }
      win.renderer_set_module_resolver(Some(fn(parent, spec) {
        let base = if root_prefix != "" && parent.has_prefix(root_prefix) {
          parent[root_prefix.length():].to_owned()
        } else if parent.has_prefix("file:///") {
          parent[8:].to_owned()
        } else if parent.has_prefix("/") {
          parent[1:].to_owned()
        } else {
          parent
        }
        match resolve_document_resource(rt, AppResources, base, spec) {
          Some((rel, src)) => Some((app_module_url(rt, rel), src))
          None => None
        }
      }))
      0
    }
    UrlResources(bundle) => {
      win.renderer_set_module_resolver(None)
      for _, resource in bundle.resources {
        ignore((resource.status, resource.headers, resource.imports))
        let source = @utf8.decode_lossy(resource.body[:])
        guard win.renderer_register_module(
          resource.parent,
          resource.reference,
          resource.url,
          source,
        ) is Ok(_) else { return -7 }
      }
      0
    }
  }
}

///|
fn document_location_json(input : DocumentInput) -> String {
  Json::object(
    Map([
      ("href", Json::string(input.location_url)),
      ("origin", Json::string(input.location_origin)),
      ("protocol", Json::string(input.location_protocol)),
      ("host", Json::string(input.location_host)),
      ("hostname", Json::string(input.location_hostname)),
      ("port", Json::string(input.location_port)),
      ("pathname", Json::string(input.location_pathname)),
      ("search", Json::string(input.location_search)),
      ("hash", Json::string(input.location_hash)),
    ]),
  ).stringify()
}

///|
fn renderer_location_script(input : DocumentInput) -> String {
  "(() => { const data = " +
  document_location_json(input) +
  "; Object.assign(location, data); document.location = location; document.URL = data.href; document.documentURI = data.href; document.baseURI = data.href; return true; })()"
}

///|
fn apply_scroll_requests(view : @display_list.LiveDomLayout, snapshot : Json) -> Unit {
  if snapshot is { "scrolls": Array(scrolls), .. } {
    for request in scrolls {
      if request is [Number(uid,..), Number(x,..), Number(y,..)] {
        // A user scroll can return to its starting point within one frame.
        // Drop any resize anchor before applying the coalesced page request.
        if uid == -1 && snapshot is { "pageMoved": True, .. } {
          view.set_scroll(x, y)
        }
        view.request_scroll(uid.to_int(), x, y)
      }
    }
  }
}

///|
// Both private measurement and live paint start from the same immutable
// navigation sheets. A bound DOM sends loaded slots and new text in document
// order. Keep the host's final hidden rule outside that list.
fn snapshot_styles(
  initial : Array[String],
  snapshot : Json,
  styles : Array[Json],
) -> Array[String]? {
  let ordered = snapshot is { "orderedStyles": True, .. }
  let css = if ordered { [] } else { initial.copy() }
  for entry in styles {
    match entry {
      String(text) => css.push(text)
      Number(index, ..) if ordered && index >= 0 &&
        index < (initial.length() - 1).to_double() && index == index.floor() =>
        css.push(initial[index.to_int()])
      _ => return None
    }
  }
  if ordered {
    guard initial.last() is Some(ua) else { return None }
    css.push(ua)
  }
  Some(css)
}

///|
fn run_renderer(
  rt : @electron_v2.ElectronV2Runtime,
  id : UInt64,
  input : DocumentInput,
  has_preload : Bool,
  sheet_slots : Array[Json],
  parsed_root? : @html.Element? = None,
) -> Int {
  let page = input.page
  let scripts = match
    (match parsed_root {
      Some(root) => collect_scripts_from_root(root)
      None => collect_scripts(page, input.html)
    }) {
    Ok(items) => items
    Err(_) => return -4
  }
  guard rt.windows.get(id) is Some(win) else { return -1 }
  // Temporary clones can be measured and removed within a single JS task.
  // Never publish these snapshots to the live paint or hit-test tree.
  let live = win.layout
  let initial = win.css.copy()
  let scratch = @display_list.LiveDomLayout::new(live.viewport_w, live.viewport_h)
  scratch.set_icon_reader(live.icon_reader)
  fn geometry(
    m : @display_list.BoxGeometry,
    scroll : (Double, Double, Double, Double)?,
  ) -> String {
    let b = m.border
    // Preserve the original visual rectangle for getBoundingClientRect.
    // Clients use the local padding box and offsets use the layout border.
    let values = [
      Json::number(b.x), Json::number(b.y), Json::number(b.width), Json::number(b.height),
      Json::number(m.client_left), Json::number(m.client_top),
      Json::number(m.client_width), Json::number(m.client_height),
      Json::number(m.layout_width), Json::number(m.layout_height),
    ]
    if scroll is Some((width, height, x, y)) {
      values.append([Json::number(width), Json::number(height), Json::number(x), Json::number(y)])
    }
    Json::array(values).stringify()
  }
  fn measured(uid : Int) -> String {
    // A viewport has scroll metrics but no element box. Never substitute
    // the body's border bounds or an author-supplied document ID.
    if uid == -1 {
      guard scratch.committed_scroll(uid) is Some((w, h, x, y)) else { return "" }
      let (cw, ch) = scratch.committed_viewport_client()
      return Json::array([w, h, x, y, cw, ch].map(fn(n) { Json::number(n) })).stringify()
    }
    guard scratch.committed_geometry(uid) is Some(m) else {
      // A hidden clone must never borrow a duplicate author's box or port.
      return "[0,0,0,0,0,0,0,0,0,0,0,0,0,0]"
    }
    geometry(m, scratch.committed_scroll(uid))
  }
  fn point_targets(layout : @display_list.LiveDomLayout, request : Json) -> String {
    guard request is { "hitPoint": [Number(x, ..), Number(y, ..)], .. } else { return "" }
    let all = request is { "all": True, .. }
    let targets = layout.committed_point_targets(x, y, all)
    Json::array(targets.map(uid => Json::number(uid.to_double()))).stringify()
  }
  let profile = @env.get_env_var("EMOON_STARTUP_PROFILE") == Some("1")
  let t_rhost0 = if profile { @host_ffi.now_ms() } else { 0UL }
  let mut scratch_revision = -1.0
  guard win.renderer_install_measure(fn(request) {
    let snapshot = try { @json.parse(request) } catch { _ => return "" }
    if snapshot is { "uid": Number(uid,..), .. } {
      if live.dirty {
        ignore(live.ensure_layout())
      }
      guard live.committed_geometry(uid.to_int()) is Some(m) else {
        // A known live UID without a committed box is not a legacy host.
        return "[0,0,0,0,0,0,0,0,0,0]"
      }
      return geometry(m, None)
    }
    if snapshot is { "cachedUid": Number(uid,..), "scratchRevision": Number(epoch,..), .. } {
      guard epoch >= 0.0 && epoch == scratch_revision else { return "" }
      return measured(uid.to_int())
    }
    if snapshot is { "hitPoint": Array(_), .. } && !(snapshot is { "html": String(_), .. }) {
      if snapshot is { "scratchRevision": Number(epoch, ..), .. } {
        guard epoch >= 0.0 && epoch == scratch_revision else { return "" }
        return point_targets(scratch, snapshot)
      }
      if live.dirty {
        ignore(live.ensure_layout())
      }
      return point_targets(live, snapshot)
    }
    guard snapshot is { "html": String(html), "styles": Array(styles), .. } else { return "" }
    scratch_revision = -1.0
    guard snapshot_styles(initial, snapshot, styles) is Some(css) else { return "" }
    scratch.set_viewport(live.viewport_w, live.viewport_h)
    scratch.set_document(html, css~)
    scratch.copy_scroll_from(live)
    apply_scroll_requests(scratch, snapshot)
    if snapshot is { "queryUid": Number(uid,..), .. } {
      if snapshot is {
        "reveal": {
          "block": String(block), "inline": String(horizontal),
          "container": String(scope), ..
        }, ..
      } {
        return scratch.scroll_into_view_offsets(
          uid.to_int(), block, horizontal, scope == "nearest",
        ).stringify()
      }
      scratch.ensure_geometry()
      if snapshot is { "scratchRevision": Number(epoch,..), .. } && epoch >= 0.0 {
        scratch_revision = epoch
      }
      if snapshot is { "hitPoint": Array(_), .. } { return point_targets(scratch, snapshot) }
      return measured(uid.to_int())
    }
    guard snapshot is { "key": String(key), .. } else { return "" }
    guard scratch.get_bounding_client_rect(key) is Some(b) else { return "" }
    Json::array([Json::number(b.x), Json::number(b.y), Json::number(b.width), Json::number(b.height)]).stringify()
  }) else { return -7 }
  if profile {
    println("EMOON_PROFILE renderer.host_register ms=" + (@host_ffi.now_ms() - t_rhost0).to_string())
  }
  let input_diag_flag = if @env.get_env_var("EMOON_INPUT_DIAGNOSTICS") == Some("1") {
    "globalThis.__emoonInputDiagEnabled=true;"
  } else {
    "globalThis.__emoonInputDiagEnabled=false;"
  }
  let diag = @env.get_env_var("EMOON_RENDERER_DIAGNOSTICS") == Some("1")
  let renderer_console_enabled = @env.get_env_var("EMOON_RENDERER_CONSOLE") == Some("1")
  let layout_diag_flag = if diag || renderer_console_enabled {
    "globalThis.__emoonLayoutDiag=true;"
  } else {
    "globalThis.__emoonLayoutDiag=false;"
  }
  let ws_diag_flag = if @env.get_env_var("EMOON_IPC_DIAGNOSTICS") == Some("1") {
    "globalThis.__emoonWsDiagEnabled=true;"
  } else {
    "globalThis.__emoonWsDiagEnabled=false;"
  }
  // Advertise the extended page tuple only on a bridge that supplies it.
  // Keep the static DOM+WebPrimitives+SVG bootstrap identical to Preload so
  // CompiledScript AST caching eliminates repeated parsing across realms.
  perf_trace("renderer.dom_bootstrap.start", "")
  let t_rdom0 = if profile { @host_ffi.now_ms() } else { 0UL }
  if win.has_custom_renderer_realm() {
    ignore(win.renderer_install_host_function("__emoonRendererSha256Hex", fn(hex) {
      match decode_hex_bytes(hex) {
        Some(bytes) => @host_ffi.sha256_hex(bytes)
        None => ""
      }
    }))
    ignore(win.renderer_install_host_function("__emoonRendererRandomHex", fn(count_str) {
      match @host_ffi.random_bytes_hex(parse_int_decimal(count_str)) {
        Some(h) => h
        None => ""
      }
    }))
    if renderer_console_enabled {
      ignore(win.renderer_install_host_function("__emoonRendererLog", fn(msg) {
        println("emoon-renderer: " + msg)
        ""
      }))
    }
    ignore(win.renderer_install_host_function("__emoonGetSvgParserJs", fn(_unused) {
      @electron_v2.svg_parser_js()
    }))
    ignore(win.renderer_install_host_function("__emoonGetWebPrimitivesJs", fn(_unused) {
      renderer_web_primitives_js()
    }))
  }
  match win.renderer_eval_script(
    input_diag_flag + layout_diag_flag + ws_diag_flag +
    "globalThis.__emoonMeasureSnapshot.viewport=true;" +
    renderer_crypto_digest_hook_js(),
    "<renderer-flags>",
  ) {
    Ok(_) => ()
    Err(e) => {
      if diag { println("emoon: renderer flags error: " + e) }
      return -7
    }
  }
  match win.renderer_eval_script(
    renderer_dom_bootstrap(),
    "<dom-bootstrap>",
  ) {
    Ok(_) => ()
    Err(e) => {
      if diag { println("emoon: renderer setup error: " + e) }
      return -7
    }
  }
  if win.has_custom_renderer_realm() {
    renderer_timers_active.set(id, false)
    ignore(win.renderer_install_host_function("__emoonRendererNowMs", fn(_unused) {
      @host_ffi.now_ms().to_string()
    }))
    ignore(win.renderer_install_host_function("__emoonRendererTimerWake", fn(flag) {
      renderer_timers_active.set(id, flag == "1")
      ""
    }))
    match win.renderer_eval_script(
      renderer_post_dom_hooks_js(),
      "<renderer-post-dom-hooks>",
    ) {
      Ok(_) => ()
      Err(e) => {
        if diag { println("emoon: renderer post-dom hooks error: " + e) }
        return -7
      }
    }
  } else {
    match win.renderer_eval_script(
      renderer_web_primitives_js(),
      "<web-primitives>",
    ) {
      Ok(_) => ()
      Err(e) => {
        if diag { println("emoon: renderer web_primitives error: " + e) }
        return -7
      }
    }
    ignore(win.renderer_eval_script(@electron_v2.svg_parser_js(), "<svg-parser>"))
    match win.renderer_eval_script("document.readyState = 'loading';", "<renderer-ready-state>") {
      Ok(_) => ()
      Err(e) => {
        if diag { println("emoon: renderer readyState error: " + e) }
        return -7
      }
    }
  }
  perf_trace("renderer.dom_bootstrap.done", "")
  if profile {
    println("EMOON_PROFILE renderer.dom_bootstrap ms=" + (@host_ffi.now_ms() - t_rdom0).to_string())
  }
  perf_trace("renderer.dom_init.start", "")
  let t_rinit0 = if profile { @host_ffi.now_ms() } else { 0UL }
  match win.renderer_eval_script(renderer_location_script(input), page) {
    Ok(_) => ()
    Err(e) => {
      if diag { println("emoon: renderer location error: " + e) }
      return -7
    }
  }
  guard register_navigation_modules(rt, win, input.resources) == 0 else { return -7 }
  let body_call = "globalThis.innerWidth=\{live.viewport_w};globalThis.innerHeight=\{live.viewport_h};__emoonSetBodyHtml(" +
    Json::string(input.html).stringify() + "," + Json::array(sheet_slots).stringify() +
    ");"
  match win.renderer_eval_script(body_call, page) {
    Ok(_) => ()
    Err(e) => {
      if diag { println("emoon: renderer body error: " + e) }
      return -7
    }
  }
  install_renderer_resources(win)
  guard win.perform_microtask_checkpoint() is Ok(_) else { return -7 }
  perf_trace("renderer.dom_init.done", "")
  if profile {
    println("EMOON_PROFILE renderer.dom_init ms=" + (@host_ffi.now_ms() - t_rinit0).to_string())
  }
  if win.has_custom_renderer_realm() || diag {
    println(
      "emoon: renderer_backend id=\{id} backend=\{win.renderer_backend_name()} v8_renderer_contexts=\{rt.v8_renderer_contexts_created()}",
    )
  }
  perf_trace("renderer.user_scripts.start", "")
  let t_rscripts0 = if profile { @host_ffi.now_ms() } else { 0UL }
  let mut renderer_log_path = page
  let mut found_renderer_path = false
  for script in scripts {
    let (code, filename) = match script.reference {
      Some(reference) =>
        match resolve_document_resource(rt, input.resources, page, reference) {
          Some((resource_base, text)) => {
            if !found_renderer_path {
              renderer_log_path = resource_base
              found_renderer_path = true
            }
            (text, resource_base)
          }
          None => return -6
        }
      None => (script.code, page)
    }
    let result = match script.kind {
      Classic => {
        let script_url = match script.reference {
          Some(_) =>
            if filename.contains("://") {
              filename
            } else if filename.has_prefix("/") {
              "file://" + filename
            } else {
              "file:///" + filename
            }
          None => ""
        }
        let enter_script = "(() => { const s = document.createElement('script'); s._emoonEvaluated = true; const u = " +
          Json::string(script_url).stringify() +
          "; if (u) s.src = u; document.head.appendChild(s); document.currentScript = s; })()"
        ignore(win.renderer_eval_script(enter_script, "<script-enter>"))
        let res = win.renderer_eval_script(code, filename)
        ignore(win.renderer_eval_script("document.currentScript = null;", "<script-exit>"))
        res
      }
      Module => {
        let mod_url = match input.resources {
          AppResources => app_module_url(rt, filename)
          UrlResources(_) => filename
        }
        win.renderer_eval_module(code, mod_url)
      }
    }
    match result {
      Ok(_) => ()
      Err(e) => {
        if diag { println("emoon: renderer script error (" + filename + "): " + e) }
        return -7
      }
    }
    guard win.perform_microtask_checkpoint() is Ok(_) else { return -7 }
  }
  // wait_dispatch owns this document until we return. Main is still
  // waiting for the navigation call, so never wait for IPC or retain a continuation.
  let interactive =
    #|document.readyState = 'interactive';
    #|document.dispatchEvent(new Event('readystatechange'));
    #|document.dispatchEvent(new Event('DOMContentLoaded', { bubbles: true }));
  let complete =
    #|document.readyState = 'complete';
    #|document.dispatchEvent(new Event('readystatechange'));
    #|window.dispatchEvent(new Event('load'));
  for task in [interactive, complete] {
    if has_preload {
      guard win.preload_eval_script(task, page) is Ok(_) else { return -5 }
    }
    match win.renderer_eval_script(task, page) {
      Ok(_) => ()
      Err(e) => {
        if diag { println("emoon: renderer lifecycle error: " + e) }
        return -7
      }
    }
    guard win.perform_microtask_checkpoint() is Ok(_) else { return -7 }
  }
  perf_trace("renderer.user_scripts.done", "")
  if profile {
    println("EMOON_PROFILE renderer.user_scripts ms=" + (@host_ffi.now_ms() - t_rscripts0).to_string())
  }
  ipc_stage_outbox(rt, id, true)
  perf_trace("renderer.first_frame_sync.start", "")
  let t_sync0 = if profile { @host_ffi.now_ms() } else { 0UL }
  guard sync_renderer_dom(rt, id) else { return -3 }
  let submitted_cmds = win.layout.ensure_layout().cmds.length()
  println("emoon: submitted document id=\{id} commands=\{submitted_cmds}")
  perf_trace("renderer.first_frame_sync.done", "")
  if profile {
    println("EMOON_PROFILE renderer.first_frame_sync ms=" + (@host_ffi.now_ms() - t_sync0).to_string())
  }
  println("emoon: executed renderer id=\{id} path=\{renderer_log_path}")
  0
}

///|
#borrow(line)
extern "C" fn write_layout_line(line : Bytes) -> Unit = "emoon_write_layout_line"

///|
/// Keep observer delivery bound to the live identity, including when a
/// cloned control shares an author ID. A connected target that lost its
/// layout box (display:none) must clear the previous measurement.
fn resize_row(layout : @display_list.LiveDomLayout, key : Json, uid : Double) -> Json {
  guard layout.committed_geometry(uid.to_int()) is Some(m) else {
    return Json::array([key, 0, 0, 0, 0, 0, Json::object({ "uid": Json::number(uid) })])
  }
  let b = m.border
  Json::array([
    key,
    Json::number(b.x),
    Json::number(b.y),
    Json::number(b.width),
    Json::number(b.height),
    Json::number(m.client_width),
    Json::object({
      "uid": Json::number(uid),
      "clientHeight": Json::number(m.client_height),
      "vertical": Json::boolean(m.vertical),
      "layout": Json::array([Json::number(m.layout_width), Json::number(m.layout_height)]),
      "content": Json::array([
        Json::number(m.content_x), Json::number(m.content_y),
        Json::number(m.content_width), Json::number(m.content_height),
      ]),
    }),
  ])
}

///|
fn run_frame_timers(
  win : @electron_v2.ManagedWindow,
  frame : (Double, Double)?,
) -> Bool {
  guard frame is Some((start, last)) else { return false }
  let timers = "typeof __emoonRunTimers === 'function' && __emoonRunTimers([\{start},\{last}])"
  guard win.renderer_eval_json(timers, "<frame-timers>") == Some("true") else {
    return false
  }
  ignore(win.perform_microtask_checkpoint())
  true
}

///|
/// Serialize the live renderer DOM and submit it to Crater/GPUI as the new
/// layout input. Returns true when the update was submitted.
fn sync_renderer_dom(
  rt : @electron_v2.ElectronV2Runtime,
  id : UInt64,
  pass? : Int = 0,
  pointer_pending? : Bool = true,
  check_timers? : Bool = true,
  timer_frame? : (Double, Double)? = None,
) -> Bool {
  guard rt.windows.get(id) is Some(win) else {
    println("emoon: sync_renderer_dom id=\{id} failed: unknown window")
    return false
  }
  guard win.renderer_eval_json("__emoonLayoutSnapshot(\{win.layout.viewport_w},\{win.layout.viewport_h})", "<serialize>") is Some(json) else {
    println("emoon: sync_renderer_dom id=\{id} failed: layout snapshot eval returned none")
    return false
  }
  let snapshot = try { @json.parse(json) } catch {
    _ => {
      println("emoon: sync_renderer_dom id=\{id} failed: snapshot json parse error")
      return false
    }
  }
  guard snapshot is { "html": String(html), "styles": Array(styles), .. } else {
    println("emoon: sync_renderer_dom id=\{id} failed: invalid snapshot shape")
    return false
  }
  guard snapshot_styles(win.css, snapshot, styles) is Some(css) else {
    println("emoon: sync_renderer_dom id=\{id} failed: invalid style entry")
    return false
  }
  // Size and scroll callbacks can require several layout passes for one
  // presentation. Keep the original time and last eligible timer together.
  // A deadline crossed on an earlier pass still belongs to this frame;
  // timers registered by observers or by hover belong to a later turn.
  let timer_frame = if pass == 0 && pointer_pending && check_timers &&
    snapshot is { "timerFrame": [Number(start,..), Number(last,..)], .. } {
    Some((start, last))
  } else {
    timer_frame
  }
  win.layout.set_document(html, css~)
  apply_scroll_requests(win.layout, snapshot)
  let layout_dirty = win.layout.dirty
  if layout_dirty && @env.get_env_var("EMOON_TEST_LAYOUT") == Some("1") {
    println("emoon: sheets initial=\{win.css.length()} live=\{styles.length()}")
    let suffixes = @env.get_env_var("EMOON_TEST_CLASS_SUFFIXES").unwrap_or("").split(",").filter(fn(s) { !s.is_empty() }).map(fn(s) { s.to_owned() }).to_array()
    write_layout_line(@utf8.encode("emoon: layout \{win.layout.prepare_diagnostic_layout(live=true, suffixes~, class_text=@env.get_env_var("EMOON_TEST_CLASS_TEXT") == Some("1"))}"))
  }
  // Scroll listeners and observers must see the same committed sizes and
  // offsets. A pointer transition can insert a new observed element. Let
  // it receive a size on the next pass and commit its placement before
  // paint. Bound the work even for handlers that resize their own target.
  let mut changed = win.sync_scroll_metrics()
  if pass < 2 && snapshot is { "measures": Array(keys), .. } && !keys.is_empty() {
    let rows : Array[Json] = []
    for i, key in keys {
      guard key is String(name) else { continue }
      if snapshot is { "measureUids": Array(uids), .. } &&
        i < uids.length() && uids[i] is Number(uid,..) {
        rows.push(resize_row(win.layout, key, uid))
      } else if win.layout.get_bounding_client_rect(name) is Some(b) {
        // Legacy snapshots and the document roots have no placement UID.
        rows.push([key, Json::number(b.x), Json::number(b.y), Json::number(b.width), Json::number(b.height), Json::number(win.layout.client_width(b))])
      }
    }
    let script = "__emoonDeliverSizes(" + Json::array(rows).stringify() + ")"
    if win.renderer_eval_json(script, "<resize>") == Some("true") {
      changed = true
    }
  }
  // If the bounded pass skipped observers or a final scroll callback
  // mutated the DOM, resume on the next owner pump instead of dropping it.
  if pass >= 2 && (changed || (snapshot is { "measures": Array(keys), .. } && !keys.is_empty())) {
    win.defer_layout_resync()
  }
  if changed {
    ignore(win.perform_microtask_checkpoint())
    if pass < 2 {
      return sync_renderer_dom(
        rt, id, pass=pass + 1, pointer_pending~, check_timers~, timer_frame~,
      )
    }
  }
  // A size callback can move a control underneath a stationary pointer.
  // Hit-test after committing that move. Hover may mount another observed
  // box, so give it its own bounded size delivery without re-entering hover.
  let moved = pointer_pending &&
    snapshot is { "pointer": [Number(x,..), Number(y,..)], .. } &&
    update_pointer(win, x, y, false)
  if moved {
    ignore(win.perform_microtask_checkpoint())
  }
  // Layout can take longer than a pending renderer timeout. After size
  // delivery and pointer transitions, reconcile a newly due batch before
  // presenting a stale frame. Never wait, or let intervals starve paint.
  let eligible = if check_timers && !changed && win.document_started {
    timer_frame
  } else {
    None
  }
  if run_frame_timers(win, eligible) {
    return sync_renderer_dom(rt, id, check_timers=false)
  }
  if moved {
    return sync_renderer_dom(
      rt, id, pointer_pending=false, check_timers~, timer_frame~,
    )
  }
  match rt.window_render_to_gpui(id) {
    // Scene conversion and submission can also cross a deadline. Queue
    // the updated layout before a pending expose can redraw the old one.
    // Both checks use the same cutoff and at most one batch can run.
    Ok(_) =>
      if run_frame_timers(win, eligible) {
        sync_renderer_dom(rt, id, check_timers=false)
      } else {
        true
      }
    Err(e) => {
      println("emoon: sync_renderer_dom id=\{id} failed: render_to_gpui: \{e}")
      false
    }
  }
}

///|
fn update_pointer(
  win : @electron_v2.ManagedWindow,
  x : Double,
  y : Double,
  moved : Bool,
) -> Bool {
  if !win.document_started {
    return false
  }
  let target = if x < 0 || y < 0 || x >= win.layout.viewport_w ||
    y >= win.layout.viewport_h {
    "null"
  } else {
    win.layout.wheel_target(x, y).to_string()
  }
  let script = "typeof __emoonPointerAt === 'function' && __emoonPointerAt(\{target},\{x},\{y},\{moved})"
  win.renderer_eval_json(script, "<pointer>") == Some("true")
}

///|
/// Unlike ordinary out-of-bounds motion, a native crossing can leave while
/// its coordinates are still inside the old window (e.g. occlusion).
fn leave_pointer(win : @electron_v2.ManagedWindow, x : Double, y : Double) -> Bool {
  if !win.document_started { return false }
  let script = "typeof __emoonPointerLeave === 'function' && __emoonPointerLeave(\{x},\{y})"
  win.renderer_eval_json(script, "<pointer-leave>") == Some("true")
}

///|
fn dispatch_pointer_click(
  rt : @electron_v2.ElectronV2Runtime,
  window_id : UInt64,
  x : Double,
  y : Double,
) -> Unit {
  let input_diag = @env.get_env_var("EMOON_INPUT_DIAGNOSTICS") == Some("1")
  let target = match rt.window_hit_test_id(window_id, x, y) {
    Ok(Some(target_id)) => target_id
    Ok(None) => ""
    Err(e) => {
      if input_diag { println("emoon: click-hit-error window=\{window_id} x=\{x} y=\{y} err=\{e}") }
      return
    }
  }
  guard rt.windows.get(window_id) is Some(win) else {
    if input_diag { println("emoon: click-no-window window=\{window_id}") }
    return
  }
  let uid = if target.is_empty() { win.layout.wheel_target(x, y) } else { -1 }
  let script = "__emoonPointerClick(" +
    Json::string(target).stringify() +
    ",\{x},\{y},\{uid})"
  let click_result = win.renderer_eval_json(script, "<input>")
  if input_diag {
    println("emoon: click-dispatch window=\{window_id} x=\{x} y=\{y} target=\{target} uid=\{uid} result=\{click_result.unwrap_or("none")}")
  }
  guard click_result == Some("true") else {
    return
  }
  // Drain the heme microtask queue recursively in one checkpoint.
  ignore(win.perform_microtask_checkpoint())
  win.record_click(x, y)
  if sync_renderer_dom(rt, window_id) {
    println("emoon: dispatched click id=\{window_id} target=\{target}")
  }
}

///|
fn pump_renderer_timers(rt : @electron_v2.ElectronV2Runtime) -> Unit {
  let ids : Array[UInt64] = []
  for id, _ in rt.windows {
    ids.push(id)
  }
  for id in ids {
    match rt.windows.get(id) {
      Some(win) =>
        if win.document_started {
          let bridge_changed = win.flush_bridge_settlements()
          let timer_changed = if !win.has_custom_renderer_realm() ||
            renderer_timers_active.get(id) == Some(true) {
            let probe = "typeof __emoonRunTimers === 'function' && __emoonRunTimers()"
            win.renderer_eval_json(probe, "<timers>") == Some("true")
          } else {
            false
          }
          let layout_pending = win.take_layout_resync()
          if bridge_changed || timer_changed || layout_pending {
            // Drain the heme microtask queue recursively in one checkpoint.
            ignore(win.perform_microtask_checkpoint())
            ignore(sync_renderer_dom(rt, id))
          }
        }
      None => ()
    }
  }
}

///|
/// Non-blocking UI pump invoked by the owner wait loop while Main runs.
/// Handles real pointer/keyboard events from the `gpui.mbt` backend.
fn pump_ui(rt : @electron_v2.ElectronV2Runtime) -> Unit {
  let input_diag = @env.get_env_var("EMOON_INPUT_DIAGNOSTICS") == Some("1")
  pump_renderer_timers(rt)
  // Dispatch every key and its microtasks in order, but paint a queued burst
  // together. Flush before hit testing, switching windows, or returning to Main.
  let mut pending : UInt64? = None
  let mut batch_size = 0
  let mut running = true
  while running {
    let next = rt.poll_event()
    if input_diag {
      match next {
        Some(e) => println("emoon: native-event kind=\{e.kind} window=\{e.window_id} x=\{e.x} y=\{e.y} button=\{e.button}")
        None => ()
      }
    }
    if pending is Some(id) {
      let continues = match next {
        Some(e) => e.kind == 3 && e.window_id == id && batch_size < 32
        None => false
      }
      if !continues {
        flush_native_keys(rt, id)
        pending = None
        batch_size = 0
      }
    }
    match next {
      Some(event) =>
        match event.kind {
          8 => ignore(sync_renderer_dom(rt, event.window_id))
          9 =>
            if rt.windows.get(event.window_id) is Some(win) {
              let changed = leave_pointer(win, event.x, event.y)
              ignore(win.perform_microtask_checkpoint())
              if changed {
                ignore(sync_renderer_dom(rt, event.window_id))
              } else {
                let probe = "typeof __emoonRunTimers === 'function' && __emoonRunTimers()"
                if win.renderer_eval_json(probe, "<timers>") == Some("true") {
                  ignore(win.perform_microtask_checkpoint())
                  ignore(sync_renderer_dom(rt, event.window_id))
                }
              }
            }
          2 =>
            if rt.windows.get(event.window_id) is Some(win) {
              let changed = update_pointer(win, event.x, event.y, true)
              ignore(win.perform_microtask_checkpoint())
              if changed {
                ignore(sync_renderer_dom(rt, event.window_id))
              } else {
                let probe = "typeof __emoonRunTimers === 'function' && __emoonRunTimers()"
                if win.renderer_eval_json(probe, "<timers>") == Some("true") {
                  ignore(win.perform_microtask_checkpoint())
                  ignore(sync_renderer_dom(rt, event.window_id))
                }
              }
            }
          1 =>
            if event.button == 0 || event.button == 1 {
              dispatch_pointer_click(rt, event.window_id, event.x, event.y)
            }
          3 => {
            // Opt-in deterministic IME ingress for real-window tests: a
            // PageUp key injects the configured preedit/conversion through the
            // same public window_ime_update path a future OS IME would use.
            let test_preedit = @env.get_env_var("EMOON_TEST_IME_PREEDIT")
            if event.button == 0xff55 && test_preedit is Some(preedit) && preedit != "" {
              let _ = rt.window_ime_update(event.window_id, preedit, 12.0, 16.0, 18.0)
              let conversion = @env.get_env_var("EMOON_TEST_IME_CONVERSION")
              if conversion is Some(candidate) && candidate != "" {
                let _ = rt.window_ime_update(event.window_id, candidate, 12.0, 16.0, 18.0)
              }
              if @env.get_env_var("EMOON_TEST_IME_DIAGNOSTICS") == Some("1") {
                let conversion_bytes = match conversion {
                  Some(candidate) => @utf8.encode(candidate).length()
                  None => 0
                }
                println(
                  "emoon: test-ime event=inject id=\{event.window_id} preedit_utf8=\{@utf8.encode(preedit).length()} conversion_utf8=\{conversion_bytes}",
                )
              }
              ignore(sync_renderer_dom(rt, event.window_id))
            } else {
              let sync_after_ime = match rt.windows.get(event.window_id) {
                Some(win) =>
                  match
                    plan_native_key(
                      win.dom_ime.is_composing(),
                      event.button,
                    ) {
                    CommitPreedit | CancelPreedit => true
                    _ => false
                  }
                None => false
              }
              if dispatch_native_key(rt, event.window_id, event.button, flags=event.key_flags) {
                pending = Some(event.window_id)
                batch_size = batch_size + 1
              } else if sync_after_ime {
                ignore(sync_renderer_dom(rt, event.window_id))
              }
            }
          }
          4 => {
            ignore(host_post_window_close(event.window_id))
          }
          7 => ignore(host_post_menu_quit(event.window_id))
          _ => ()
        }
      None => running = false
    }
  }
}
