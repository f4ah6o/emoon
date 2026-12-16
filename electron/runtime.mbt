///|
/// Response returned by a host-provided `fetch()` transport callback.
pub struct FetchResponse {
  status : Int
  body : String
  content_type : String
}

///|
pub fn FetchResponse::new(
  status : Int,
  body : String,
  content_type? : String = "application/json",
) -> FetchResponse {
  { status, body, content_type }
}

///|
pub fn FetchResponse::ok(
  body : String,
  content_type? : String = "application/json",
) -> FetchResponse {
  { status: 200, body, content_type }
}

///|
/// Host-side HTTP/HTTPS transport callback for renderer `window.fetch()`.
/// Arguments are `(url, method, request_body)`.
pub type FetchHandler = (String, String, String) -> FetchResponse

///|
/// Electron BrowserWindow state tracked by the MoonBit runtime.
pub struct WindowState {
  mut title : String
  mut width : Double
  mut height : Double
  mut entry_html : String
  mut preload_path : String
  mut node_integration : Bool
  css_files : Array[String]
}

///|
/// Multi-realm in-process Electron runtime powered by dowdiness/js_engine.
/// Runs main.js, preload.js, and page renderer in three isolated JS Realms
/// inside a single process, enabling genuine synchronous contextBridge proxies.
pub struct ElectronRuntime {
  main_agent : @js_engine.Agent
  preload_agent : @js_engine.Agent
  page_agent : @js_engine.Agent
  main_realm : @js_engine.Realm
  preload_realm : @js_engine.Realm
  page_realm : @js_engine.Realm
  page_freeze : @js_engine.Value
  page_wrap_fn : @js_engine.Value
  bundle : @assets.Bundle
  window : WindowState
  ipc_handlers : Map[String, @js_engine.Value]
  ipc_main_listeners : Map[String, Array[@js_engine.Value]]
  ipc_renderer_listeners : Map[String, Array[@js_engine.Value]]
  pending_renderer_events : Array[(String, Array[@json.Json])]
  timers : TimerScheduler
  data_dir : String
  mut fetch_handler : FetchHandler?
  mut quit_requested : Bool
}

///|
pub fn ElectronRuntime::window_title(self : ElectronRuntime) -> String {
  self.window.title
}

///|
pub fn ElectronRuntime::window_size(self : ElectronRuntime) -> (Double, Double) {
  (self.window.width, self.window.height)
}

///|
pub fn ElectronRuntime::css_files(self : ElectronRuntime) -> Array[String] {
  self.window.css_files
}

///|
pub fn ElectronRuntime::is_quit_requested(self : ElectronRuntime) -> Bool {
  self.quit_requested
}

///|
pub fn ElectronRuntime::data_dir(self : ElectronRuntime) -> String {
  self.data_dir
}

///|
/// Register or replace the host-side `fetch()` transport callback for `page_realm`.
pub fn ElectronRuntime::set_fetch_handler(
  self : ElectronRuntime,
  handler : FetchHandler,
) -> Unit {
  self.fetch_handler = Some(handler)
}

///|
fn drain_quiet(agent : @js_engine.Agent) -> Unit {
  try {
    let _ = agent.drain_jobs()
  } catch {
    _ => ()
  }
}

///|
fn ElectronRuntime::drain_all(self : ElectronRuntime) -> Unit {
  let mut rounds = 0
  while rounds < 16 {
    rounds = rounds + 1
    drain_quiet(self.main_agent)
    drain_quiet(self.preload_agent)
    drain_quiet(self.page_agent)
    if self.pending_renderer_events.is_empty() {
      break
    }
    let batch = self.pending_renderer_events.copy()
    self.pending_renderer_events.clear()
    for ev in batch {
      let (ch, payload_json) = ev
      match self.ipc_renderer_listeners.get(ch) {
        Some(listeners) =>
          for listener in listeners {
            try {
              let call_args : Array[&@js_engine.IntoValue] = [
                self.preload_realm.create_object(),
              ]
              for j in payload_json {
                call_args.push(j)
              }
              let _ = listener.call(call_args)
            } catch {
              _ => ()
            }
          }
        None => ()
      }
    }
  }
}

///|
/// Boot an Electron app from an embedded asset bundle.
/// 1. Sets up `main_realm`, `preload_realm`, and `page_realm` in one Agent.
/// 2. Executes `main_entry` (e.g. `main.js`) with `require('electron')`.
/// 3. Executes `preload.js` (if configured via BrowserWindow webPreferences.preload)
///    with synchronous `contextBridge.exposeInMainWorld` into `page_realm`.
/// 4. Loads the HTML/CSS/JS renderer into `page_realm`'s live DOM.
pub fn ElectronRuntime::boot(
  bundle : @assets.Bundle,
  main_entry : String,
  data_dir? : String = "",
  fetch_handler? : FetchHandler? = None,
) -> Result[ElectronRuntime, String] {
  let hooks = BundleModuleHooks::{ bundle, }
  let main_agent = @js_engine.Agent::Agent(hooks~)
  let preload_agent = @js_engine.Agent::Agent(hooks~)
  let page_agent = @js_engine.Agent::Agent(hooks~)
  let main_realm = try {
    main_agent.create_realm()
  } catch {
    e => return Err("failed to create main realm: " + e.to_string())
  }
  let preload_realm = try {
    preload_agent.create_realm()
  } catch {
    e => return Err("failed to create preload realm: " + e.to_string())
  }
  let page_realm = try {
    page_agent.create_realm()
  } catch {
    e => return Err("failed to create page realm: " + e.to_string())
  }
  let page_freeze = try {
    page_realm.eval("o => Object.freeze(o)", name="<page-freeze>")
  } catch {
    e => return Err("failed to init page freeze: " + e.to_string())
  }
  let page_wrap_fn = try {
    page_realm.eval(
      "function deepFreeze(v) { if (v && typeof v === 'object') { Object.freeze(v); for (const k of Object.keys(v)) deepFreeze(v[k]); } return v; } " +
      "(rawFn) => function(...args) { " +
      "  const r = rawFn(...args); " +
      "  if (r && typeof r === 'object') { " +
      "    if ('__emoon_err' in r) throw new Error(r.__emoon_err); " +
      "    if ('__emoon_promise_ok' in r) return Promise.resolve(deepFreeze(r.__emoon_promise_ok)); " +
      "    if ('__emoon_promise_err' in r) return Promise.reject(new Error(r.__emoon_promise_err)); " +
      "    if ('__emoon_ok' in r) return deepFreeze(r.__emoon_ok); " +
      "  } " +
      "  return r; " +
      "}",
      name="<page-wrap-fn>",
    )
  } catch {
    e => return Err("failed to init page wrap helper: " + e.to_string())
  }
  let rt : ElectronRuntime = {
    main_agent,
    preload_agent,
    page_agent,
    main_realm,
    preload_realm,
    page_realm,
    page_freeze,
    page_wrap_fn,
    bundle,
    window: {
      title: "emoon",
      width: 640.0,
      height: 480.0,
      entry_html: "",
      preload_path: "",
      node_integration: false,
      css_files: [],
    },
    ipc_handlers: {},
    ipc_main_listeners: {},
    ipc_renderer_listeners: {},
    pending_renderer_events: [],
    timers: TimerScheduler::new(),
    data_dir,
    fetch_handler,
    quit_requested: false,
  }
  match rt.install_timers() {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  match rt.install_main_bindings() {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  match rt.install_preload_bindings() {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  match rt.install_page_dom() {
    Ok(_) => ()
    Err(e) => return Err(e)
  }

  // Run main entry in main_realm (supports both CommonJS and ESM)
  let main_src = match bundle.get(main_entry) {
    Some(s) => s
    None => return Err("missing main entry in bundle: " + main_entry)
  }
  try {
    if is_esm_script(main_entry, main_src) {
      let mod = rt.main_realm.parse_module(main_src, specifier=main_entry)
      let _ = rt.main_realm.evaluate_module(mod)
    } else {
      let _ = rt.main_realm.eval(main_src, name=main_entry)
    }
  } catch {
    e => return Err("main.js eval failed: " + e.to_string())
  }
  rt.drain_all()

  // Run preload entry in preload_realm (supports both CommonJS and ESM)
  if rt.window.preload_path != "" {
    let preload_src = match bundle.get(rt.window.preload_path) {
      Some(s) => s
      None =>
        return Err("missing preload entry in bundle: " + rt.window.preload_path)
    }
    try {
      if is_esm_script(rt.window.preload_path, preload_src) {
        let mod = rt.preload_realm.parse_module(
          preload_src,
          specifier=rt.window.preload_path,
        )
        let _ = rt.preload_realm.evaluate_module(mod)
      } else {
        let _ = rt.preload_realm.eval(preload_src, name=rt.window.preload_path)
      }
    } catch {
      e => return Err("preload.js eval failed: " + e.to_string())
    }
    rt.drain_all()
  }

  // Install optional Electron nodeIntegration require() bridge when explicitly requested
  if rt.window.node_integration {
    match install_page_node_integration(rt) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
  }
  // Load renderer HTML + CSS + JS into page_realm
  if rt.window.entry_html != "" {
    match rt.load_renderer_html(rt.window.entry_html) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
  }
  Ok(rt)
}

///|
/// Serialize the current live DOM in `page_realm` into HTML for Crater rendering.
pub fn ElectronRuntime::current_html(
  self : ElectronRuntime,
) -> Result[String, String] {
  try {
    let html : String = self.page_realm.eval_as(
      "globalThis.__emoon_serialize_html()",
      name="<serialize>",
    )
    Ok(html)
  } catch {
    e => Err("failed to serialize DOM: " + e.to_string())
  }
}

///|
/// Check whether page DOM mutated since the last paint.
pub fn ElectronRuntime::is_dom_dirty(self : ElectronRuntime) -> Bool {
  try {
    let v : Bool = self.page_realm.eval_as(
      "Boolean(globalThis.__emoon_dirty)",
      name="<dirty>",
    )
    v
  } catch {
    _ => false
  }
}

///|
/// Clear the dirty flag after painting a frame.
pub fn ElectronRuntime::clear_dom_dirty(self : ElectronRuntime) -> Unit {
  try {
    let _ = self.page_realm.eval(
      "globalThis.__emoon_dirty = false;",
      name="<clear-dirty>",
    )
  } catch {
    _ => ()
  }
}

///|
/// Dispatch a click event on the element with the given `id` in `page_realm`,
/// draining any resulting Promise microtasks / IPC jobs.
pub fn ElectronRuntime::dispatch_click(
  self : ElectronRuntime,
  element_id : String,
) -> Result[Bool, String] {
  let escaped = js_escape_string(element_id)
  let script = "globalThis.__emoon_dispatch_click(\"" + escaped + "\")"
  let handled : Bool = try {
    self.page_realm.eval_as(script, name="<click>")
  } catch {
    e => return Err("click dispatch failed: " + e.to_string())
  }
  self.drain_all()
  Ok(handled)
}

///|
/// Set an input element's value and dispatch bubbling `input` + `change` events.
pub fn ElectronRuntime::dispatch_input(
  self : ElectronRuntime,
  element_id : String,
  value : String,
) -> Result[Bool, String] {
  let esc_id = js_escape_string(element_id)
  let esc_val = js_escape_string(value)
  let script = "globalThis.__emoon_dispatch_input(\"" + esc_id + "\", \"" + esc_val + "\")"
  let handled : Bool = try {
    self.page_realm.eval_as(script, name="<input>")
  } catch {
    e => return Err("input dispatch failed: " + e.to_string())
  }
  self.drain_all()
  Ok(handled)
}

///|
/// Dispatch a bubbling cancelable `submit` event on the form element with `id`.
pub fn ElectronRuntime::dispatch_submit(
  self : ElectronRuntime,
  element_id : String,
) -> Result[Bool, String] {
  let esc_id = js_escape_string(element_id)
  let script = "globalThis.__emoon_dispatch_submit(\"" + esc_id + "\")"
  let handled : Bool = try {
    self.page_realm.eval_as(script, name="<submit>")
  } catch {
    e => return Err("submit dispatch failed: " + e.to_string())
  }
  self.drain_all()
  Ok(handled)
}

///|
/// Evaluate an expression in `page_realm` and return its string representation.
pub fn ElectronRuntime::eval_page(
  self : ElectronRuntime,
  code : String,
) -> Result[String, String] {
  try {
    let v = self.page_realm.eval(code, name="<page-eval>")
    self.drain_all()
    Ok(v.to_string())
  } catch {
    e => Err(e.to_string())
  }
}

///|
fn ElectronRuntime::install_main_bindings(
  self : ElectronRuntime,
) -> Result[Unit, String] {
  let rt = self
  try {
    rt.main_realm.define_function("__emoon_ipc_handle", fn(_ctx, args) raise {
      if args.length() >= 2 {
        let ch = args[0].as_string()
        rt.ipc_handlers.set(ch, args[1])
      }
      rt.main_realm.undefined()
    })
    rt.main_realm.define_function("__emoon_ipc_on", fn(_ctx, args) raise {
      if args.length() >= 2 {
        let ch = args[0].as_string()
        let list = match rt.ipc_main_listeners.get(ch) {
          Some(arr) => arr
          None => {
            let arr : Array[@js_engine.Value] = []
            rt.ipc_main_listeners.set(ch, arr)
            arr
          }
        }
        list.push(args[1])
      }
      rt.main_realm.undefined()
    })
    rt.main_realm.define_function("__emoon_win_config", fn(_ctx, args) raise {
      if args.length() >= 4 {
        rt.window.width = args[0].as_number()
        rt.window.height = args[1].as_number()
        rt.window.title = args[2].as_string()
        rt.window.preload_path = args[3].as_string()
      }
      if args.length() >= 5 {
        rt.window.node_integration = args[4].as_bool()
      }
      rt.main_realm.undefined()
    })
    rt.main_realm.define_function("__emoon_win_load_file", fn(
      _ctx,
      args,
    ) raise {
      if args.length() >= 1 {
        rt.window.entry_html = args[0].as_string()
      }
      rt.main_realm.undefined()
    })
    rt.main_realm.define_function("__emoon_win_set_title", fn(
      _ctx,
      args,
    ) raise {
      if args.length() >= 1 {
        rt.window.title = args[0].as_string()
      }
      rt.main_realm.undefined()
    })
    rt.main_realm.define_function("__emoon_webcontents_send", fn(
      _ctx,
      args,
    ) raise {
      if args.length() >= 1 {
        let ch = args[0].as_string()
        let payload_json : Array[@json.Json] = []
        for i = 1; i < args.length(); i = i + 1 {
          payload_json.push(value_to_json(rt.main_realm, args[i]))
        }
        rt.pending_renderer_events.push((ch, payload_json))
      }
      rt.main_realm.undefined()
    })
    rt.main_realm.define_function("__emoon_app_quit", fn(_ctx, _args) {
      rt.quit_requested = true
      rt.main_realm.undefined()
    })
    rt.main_realm.define_function("__emoon_get_data_dir", fn(_ctx, _args) raise {
      @js_engine.IntoValue::into_value(rt.data_dir, rt.main_realm)
    })
    rt.main_realm.define_function("__emoon_host_fs_exists", fn(_ctx, args) raise {
      if rt.data_dir == "" || args.length() < 1 {
        return @js_engine.IntoValue::into_value(false, rt.main_realm)
      }
      let p = args[0].as_string()
      if !p.has_prefix(rt.data_dir) {
        return @js_engine.IntoValue::into_value(false, rt.main_realm)
      }
      @js_engine.IntoValue::into_value(@fs.path_exists(p), rt.main_realm)
    })
    rt.main_realm.define_function("__emoon_host_fs_mkdir", fn(_ctx, args) raise {
      if rt.data_dir == "" || args.length() < 1 {
        return @js_engine.IntoValue::into_value(false, rt.main_realm)
      }
      let p = args[0].as_string()
      if !p.has_prefix(rt.data_dir) {
        return @js_engine.IntoValue::into_value(false, rt.main_realm)
      }
      ensure_dir_recursive(p)
      @js_engine.IntoValue::into_value(true, rt.main_realm)
    })
    rt.main_realm.define_function("__emoon_host_fs_read", fn(_ctx, args) raise {
      if rt.data_dir == "" || args.length() < 1 {
        return rt.main_realm.null()
      }
      let p = args[0].as_string()
      if !p.has_prefix(rt.data_dir) || !@fs.path_exists(p) {
        return rt.main_realm.null()
      }
      let content = try {
        @fs.read_file_to_string(p)
      } catch {
        _ => return rt.main_realm.null()
      }
      @js_engine.IntoValue::into_value(content, rt.main_realm)
    })
    rt.main_realm.define_function("__emoon_host_fs_write", fn(_ctx, args) raise {
      if rt.data_dir == "" || args.length() < 2 {
        return @js_engine.IntoValue::into_value(false, rt.main_realm)
      }
      let p = args[0].as_string()
      if !p.has_prefix(rt.data_dir) {
        return @js_engine.IntoValue::into_value(false, rt.main_realm)
      }
      let content = args[1].as_string()
      ensure_parent_dir(p)
      try {
        @fs.write_string_to_file(p, content)
        @js_engine.IntoValue::into_value(true, rt.main_realm)
      } catch {
        _ => @js_engine.IntoValue::into_value(false, rt.main_realm)
      }
    })
    rt.main_realm.define_function("__emoon_host_fs_unlink", fn(_ctx, args) raise {
      if rt.data_dir == "" || args.length() < 1 {
        return @js_engine.IntoValue::into_value(false, rt.main_realm)
      }
      let p = args[0].as_string()
      if !p.has_prefix(rt.data_dir) || !@fs.path_exists(p) {
        return @js_engine.IntoValue::into_value(false, rt.main_realm)
      }
      try {
        @fs.remove_file(p)
        @js_engine.IntoValue::into_value(true, rt.main_realm)
      } catch {
        _ => @js_engine.IntoValue::into_value(false, rt.main_realm)
      }
    })
    rt.main_realm.define_function("__emoon_bundle_read", fn(_ctx, args) raise {
      if args.length() < 1 {
        return @js_engine.IntoValue::into_value("", rt.main_realm)
      }
      let raw = args[0].as_string()
      let mut p = raw.trim().to_owned()
      if p.has_prefix("./") {
        p = p[2:].to_owned()
      }
      if p.has_prefix("/") {
        p = p[1:].to_owned()
      }
      match rt.bundle.get(p) {
        Some(content) => @js_engine.IntoValue::into_value(content, rt.main_realm)
        None =>
          match rt.bundle.get(p + ".js") {
            Some(content) => @js_engine.IntoValue::into_value(content, rt.main_realm)
            None =>
              match rt.bundle.get(p + ".json") {
                Some(content) => @js_engine.IntoValue::into_value(content, rt.main_realm)
                None => @js_engine.IntoValue::into_value("", rt.main_realm)
              }
          }
      }
    })
    let bootstrap =
      #|if (typeof globalThis.console === 'undefined') {
      #|  globalThis.console = { log() {}, warn() {}, error() {}, info() {}, debug() {} };
      #|}
      #|if (typeof globalThis.process === 'undefined') {
      #|  globalThis.process = {
      #|    platform: 'linux',
      #|    env: { NODE_ENV: 'production' },
      #|    once(ev, fn) { if (ev === 'loaded' && typeof fn === 'function') fn(); },
      #|    on(ev, fn) { if (ev === 'loaded' && typeof fn === 'function') fn(); },
      #|  };
      #|}
      #|if (typeof globalThis.BigInt === 'undefined') {
      #|  globalThis.BigInt = (v) => Number(v);
      #|}
      #|if (typeof globalThis.Buffer === 'undefined') {
      #|  const _B64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
      #|  function _b64Encode(str) {
      #|    let out = '';
      #|    for (let i = 0; i < str.length; i += 3) {
      #|      const a = str.charCodeAt(i) & 255;
      #|      const b = i + 1 < str.length ? (str.charCodeAt(i + 1) & 255) : 0;
      #|      const c = i + 2 < str.length ? (str.charCodeAt(i + 2) & 255) : 0;
      #|      const n = (a << 16) | (b << 8) | c;
      #|      out += _B64[(n >> 18) & 63] + _B64[(n >> 12) & 63] +
      #|        (i + 1 < str.length ? _B64[(n >> 6) & 63] : '=') +
      #|        (i + 2 < str.length ? _B64[n & 63] : '=');
      #|    }
      #|    return out;
      #|  }
      #|  function _b64Decode(b64) {
      #|    const clean = String(b64).replace(/[^A-Za-z0-9+/]/g, '');
      #|    let out = '';
      #|    for (let i = 0; i < clean.length; i += 4) {
      #|      const a = _B64.indexOf(clean[i]);
      #|      const b = _B64.indexOf(clean[i + 1]);
      #|      const c = i + 2 < clean.length ? _B64.indexOf(clean[i + 2]) : -1;
      #|      const d = i + 3 < clean.length ? _B64.indexOf(clean[i + 3]) : -1;
      #|      const n = (a << 18) | (b << 12) | ((c < 0 ? 0 : c) << 6) | (d < 0 ? 0 : d);
      #|      out += String.fromCharCode((n >> 16) & 255);
      #|      if (c >= 0) out += String.fromCharCode((n >> 8) & 255);
      #|      if (d >= 0) out += String.fromCharCode(n & 255);
      #|    }
      #|    return out;
      #|  }
      #|  globalThis.Buffer = {
      #|    from(input, enc) {
      #|      const raw = enc === 'base64' ? _b64Decode(String(input)) : String(input);
      #|      return {
      #|        _raw: raw,
      #|        toString(outEnc) {
      #|          return outEnc === 'base64' ? _b64Encode(this._raw) : this._raw;
      #|        },
      #|      };
      #|    },
      #|  };
      #|}
      #|globalThis.__emoon_opened_urls = [];
      #|globalThis.__emoon_app_version = '0.1.0';
      #|globalThis.__emoon_data_dir = globalThis.__emoon_get_data_dir();
      #|if (typeof globalThis.__dirname === 'undefined') globalThis.__dirname = '.';
      #|if (typeof globalThis.__filename === 'undefined') globalThis.__filename = 'main.js';
      #|const _nativeThemeListeners = [];
      #|const _nativeTheme = {
      #|  themeSource: 'system',
      #|  shouldUseDarkColors: true,
      #|  on(ev, fn) { if (ev === 'updated') _nativeThemeListeners.push(fn); },
      #|  removeListener(ev, fn) {
      #|    if (ev === 'updated') {
      #|      const idx = _nativeThemeListeners.indexOf(fn);
      #|      if (idx >= 0) _nativeThemeListeners.splice(idx, 1);
      #|    }
      #|  },
      #|};
      #|if (typeof globalThis.module === 'undefined') {
      #|  globalThis.module = { exports: {} };
      #|  globalThis.exports = globalThis.module.exports;
      #|}
      #|let _focusedWindow = null;
      #|class _BrowserWindow {
      #|  constructor(opts) {
      #|    const o = opts || {};
      #|    const wp = o.webPreferences || {};
      #|    globalThis.__emoon_win_config(
      #|      typeof o.width === 'number' ? o.width : 640,
      #|      typeof o.height === 'number' ? o.height : 480,
      #|      typeof o.title === 'string' ? o.title : 'emoon',
      #|      typeof wp.preload === 'string' ? wp.preload : '',
      #|      wp.nodeIntegration === true
      #|    );
      #|    this._width = typeof o.width === 'number' ? o.width : 640;
      #|    this._height = typeof o.height === 'number' ? o.height : 480;
      #|    this._visible = true;
      #|    this.webContents = {
      #|      send: (ch, ...rest) => globalThis.__emoon_webcontents_send(ch, ...rest),
      #|      on: () => {},
      #|      once: () => {},
      #|      openDevTools: () => {},
      #|      isDevToolsOpened: () => false,
      #|    };
      #|    _focusedWindow = this;
      #|  }
      #|  loadFile(p) {
      #|    globalThis.__emoon_win_load_file(String(p));
      #|    return Promise.resolve();
      #|  }
      #|  loadURL(u) {
      #|    let p = String(u || '');
      #|    if (p.startsWith('file://')) p = p.slice(7);
      #|    if (p.startsWith('./')) p = p.slice(2);
      #|    if (p.startsWith('/')) p = p.slice(1);
      #|    globalThis.__emoon_win_load_file(p);
      #|    return Promise.resolve();
      #|  }
      #|  setTitle(t) { globalThis.__emoon_win_set_title(String(t)); }
      #|  on() {}
      #|  once() {}
      #|  hide() { this._visible = false; }
      #|  show() { this._visible = true; }
      #|  isVisible() { return this._visible; }
      #|  focus() {}
      #|  isMinimized() { return false; }
      #|  restore() {}
      #|  getBounds() { return { x: 0, y: 0, width: this._width, height: this._height }; }
      #|  setPosition() {}
      #|  emit() {}
      #|  destroy() {}
      #|  openDevTools() {}
      #|  static getFocusedWindow() { return _focusedWindow; }
      #|  static getAllWindows() { return _focusedWindow ? [_focusedWindow] : []; }
      #|}
      #|const _ipcMainObj = {
      #|  handle: (ch, fn) => globalThis.__emoon_ipc_handle(String(ch), fn),
      #|  on: (ch, fn) => globalThis.__emoon_ipc_on(String(ch), fn),
      #|};
      #|const _electronMain = {
      #|  app: {
      #|    whenReady: () => Promise.resolve(),
      #|    getName: () => 'emoon-app',
      #|    getPath: (_name) => (globalThis.__emoon_data_dir || '/emoon-data'),
      #|    getVersion: () => globalThis.__emoon_app_version,
      #|    setVersion: (v) => { globalThis.__emoon_app_version = String(v); },
      #|    setLoginItemSettings: () => {},
      #|    quit: () => globalThis.__emoon_app_quit(),
      #|    hide: () => {},
      #|    dock: { hide: () => {}, show: () => {} },
      #|    ipcMain: _ipcMainObj,
      #|    on: (ev, fn) => { if (ev === 'ready' && typeof fn === 'function') fn(); },
      #|    once: (ev, fn) => { if (ev === 'ready' && typeof fn === 'function') fn(); },
      #|  },
      #|  BrowserWindow: _BrowserWindow,
      #|  ipcMain: _ipcMainObj,
      #|  Menu: {
      #|    buildFromTemplate: (tpl) => tpl || [],
      #|    setApplicationMenu: () => {},
      #|  },
      #|  dialog: {
      #|    showOpenDialog: () => Promise.resolve({ canceled: true, filePaths: [] }),
      #|    showSaveDialog: () => Promise.resolve({ canceled: true }),
      #|    showMessageBox: () => Promise.resolve({ response: 0 }),
      #|  },
      #|  Tray: class Tray {
      #|    constructor() {}
      #|    setToolTip() {}
      #|    setContextMenu() {}
      #|    setIgnoreDoubleClickEvents() {}
      #|    setTitle() {}
      #|    getBounds() { return { x: 0, y: 0, width: 24, height: 24 }; }
      #|    on() {}
      #|  },
      #|  screen: {
      #|    getPrimaryDisplay: () => ({
      #|      bounds: { x: 0, y: 0, width: 1440, height: 900 },
      #|      workArea: { x: 0, y: 0, width: 1440, height: 900 },
      #|    }),
      #|  },
      #|  powerSaveBlocker: {
      #|    start: () => 1,
      #|    stop: () => {},
      #|    isStarted: () => false,
      #|  },
      #|  safeStorage: {
      #|    isEncryptionAvailable: () => true,
      #|    encryptString: (plain) => globalThis.Buffer.from('emoon-enc:' + String(plain), 'utf8'),
      #|    decryptString: (buf) => {
      #|      const s = buf && typeof buf.toString === 'function' ? buf.toString('utf8') : String(buf);
      #|      return s.startsWith('emoon-enc:') ? s.slice(10) : s;
      #|    },
      #|    encryptStringAsync: (plain) => Promise.resolve(globalThis.Buffer.from('emoon-enc:' + String(plain), 'utf8')),
      #|    decryptStringAsync: (buf) => {
      #|      const s = buf && typeof buf.toString === 'function' ? buf.toString('utf8') : String(buf);
      #|      const dec = s.startsWith('emoon-enc:') ? s.slice(10) : s;
      #|      return Promise.resolve({ result: dec, shouldReEncrypt: false });
      #|    },
      #|  },
      #|  nativeTheme: _nativeTheme,
      #|  shell: {
      #|    openExternal: (url) => {
      #|      globalThis.__emoon_opened_urls.push(String(url));
      #|      return Promise.resolve();
      #|    },
      #|  },
      #|  powerMonitor: {
      #|    on: () => {},
      #|  },
      #|};
      #|const _cjsPath = {
      #|  join(...parts) {
      #|    return parts.filter(Boolean).join('/').replace(/\/+/g, '/');
      #|  },
      #|  resolve(...parts) { return _cjsPath.join(...parts); },
      #|  dirname(p) {
      #|    const s = String(p || '');
      #|    const i = s.lastIndexOf('/');
      #|    return i <= 0 ? '.' : s.slice(0, i);
      #|  },
      #|  basename(p) {
      #|    const s = String(p || '');
      #|    const i = s.lastIndexOf('/');
      #|    return i < 0 ? s : s.slice(i + 1);
      #|  },
      #|  extname(p) {
      #|    const b = _cjsPath.basename(p);
      #|    const i = b.lastIndexOf('.');
      #|    return i <= 0 ? '' : b.slice(i);
      #|  },
      #|};
      #|const _cjsOs = {
      #|  platform: () => 'linux',
      #|  arch: () => 'x64',
      #|  homedir: () => (globalThis.__emoon_data_dir || '/tmp'),
      #|  tmpdir: () => '/tmp',
      #|  EOL: '\n',
      #|};
      #|const _cjsFs = {
      #|  existsSync: (p) => globalThis.__emoon_host_fs_exists(String(p)),
      #|  readFileSync: (p) => globalThis.__emoon_host_fs_read(String(p)),
      #|  writeFileSync: (p, d) => globalThis.__emoon_host_fs_write(String(p), String(d)),
      #|  mkdirSync: (p) => globalThis.__emoon_host_fs_mkdir(String(p)),
      #|  unlinkSync: (p) => globalThis.__emoon_host_fs_unlink(String(p)),
      #|};
      #|const _cjsCache = {};
      #|globalThis.require = function(id) {
      #|  if (id === 'electron') return _electronMain;
      #|  if (id === 'electron-log') return { info() {}, warn() {}, error() {}, debug() {} };
      #|  if (id === 'electron-localshortcut') return { register() {}, unregister() {}, unregisterAll() {} };
      #|  if (id === 'electron-json-storage') {
      #|    const _ms = {};
      #|    return {
      #|      setDataPath: () => {},
      #|      get: (k, cb) => { if (cb) cb(null, _ms[k] || {}); },
      #|      set: (k, v, cb) => { _ms[k] = v; if (cb) cb(null); },
      #|      remove: (k, cb) => { delete _ms[k]; if (cb) cb(null); },
      #|    };
      #|  }
      #|  if (id === 'fs' || id === 'node:fs') return _cjsFs;
      #|  if (id === 'path' || id === 'node:path') return _cjsPath;
      #|  if (id === 'os' || id === 'node:os') return _cjsOs;
      #|  if (id === 'crypto' || id === 'node:crypto') return { randomUUID: () => 'emoon-uuid-1' };
      #|  if (id.startsWith('./') || id.startsWith('../')) {
      #|    if (_cjsCache[id]) return _cjsCache[id];
      #|    const raw = globalThis.__emoon_bundle_read(id);
      #|    if (raw) {
      #|      if (id.endsWith('.json')) {
      #|        const parsed = JSON.parse(raw);
      #|        _cjsCache[id] = parsed;
      #|        return parsed;
      #|      }
      #|      const mod = { exports: {} };
      #|      _cjsCache[id] = mod.exports;
      #|      const fn = new Function('exports', 'require', 'module', '__filename', '__dirname', raw);
      #|      fn(mod.exports, globalThis.require, mod, id, globalThis.__dirname);
      #|      _cjsCache[id] = mod.exports;
      #|      return mod.exports;
      #|    }
      #|  }
      #|  throw new Error('Unsupported module in main: ' + id);
      #|};
    let _ = rt.main_realm.eval(bootstrap, name="<main-bootstrap>")
    Ok(())
  } catch {
    e => Err("install_main_bindings failed: " + e.to_string())
  }
}

///|
///|
/// Convert a `js_engine.Value` to `@json.Json`, falling back to `JSON.stringify`
/// when `dowdiness/js_engine`'s strict `to_json()` rejects arrays produced by
/// `JSON.parse`, `Array.prototype.sort`, or `Object.freeze`.
fn value_to_json(
  realm : @js_engine.Realm,
  val : @js_engine.Value,
) -> @json.Json raise @js_engine.EngineError {
  match val.kind() {
    @js_engine.ValueKind::Undefined => return @json.Json::null()
    @js_engine.ValueKind::Null => return @json.Json::null()
    _ => ()
  }
  try {
    val.to_json()
  } catch {
    _ => {
      let json_obj = realm.get("JSON")
      let str_val = json_obj.call_method("stringify", [val])
      match str_val.kind() {
        @js_engine.ValueKind::String =>
          try {
            @json.parse(str_val.as_string())
          } catch {
            _ => @json.Json::null()
          }
        _ => @json.Json::null()
      }
    }
  }
}

fn ElectronRuntime::install_preload_bindings(
  self : ElectronRuntime,
) -> Result[Unit, String] {
  let rt = self
  try {
    // Synchronous cross-realm contextBridge.exposeInMainWorld(key, api)
    rt.preload_realm.define_function("__emoon_expose_in_main_world", fn(
      _ctx,
      args,
    ) raise {
      if args.length() < 2 {
        return rt.preload_realm.undefined()
      }
      let key = args[0].as_string()
      let bridged = rt.clone_or_proxy_to_page(args[1], 0)
      rt.page_realm.set(key, bridged)
      rt.preload_realm.undefined()
    })
    // ipcRenderer.invoke(channel, ...args) -> calls main_realm handler & returns Promise
    rt.preload_realm.define_function("__emoon_ipc_invoke", fn(
      _ctx,
      args,
    ) raise {
      let box = rt.preload_realm.create_object()
      if args.length() < 1 {
        box.set("err", "missing ipc channel")
        return box
      }
      let ch = args[0].as_string()
      match rt.ipc_handlers.get(ch) {
        Some(handler) => {
          let call_args : Array[&@js_engine.IntoValue] = [
            rt.main_realm.create_object(),
          ]
          for i = 1; i < args.length(); i = i + 1 {
            match args[i].kind() {
              @js_engine.ValueKind::Undefined =>
                call_args.push(rt.main_realm.undefined())
              _ => call_args.push(value_to_json(rt.preload_realm, args[i]))
            }
          }
          try {
            let res = handler.call(call_args)
            let is_thenable = try {
              let t = res.get("then")
              match t.kind() {
                @js_engine.ValueKind::Function => true
                _ => false
              }
            } catch {
              _ => false
            }
            if is_thenable {
              let resolved_json : Ref[@json.Json?] = Ref(None)
              let rejected_msg : Ref[String?] = Ref(None)
              let on_ok = rt.main_realm.create_function(fn(_rctx, r_args) {
                try {
                  if r_args.length() > 0 {
                    match r_args[0].kind() {
                      @js_engine.ValueKind::Undefined =>
                        resolved_json.val = Some(@json.Json::null())
                      _ => resolved_json.val = Some(value_to_json(rt.main_realm, r_args[0]))
                    }
                  } else {
                    resolved_json.val = Some(@json.Json::null())
                  }
                } catch {
                  e => rejected_msg.val = Some(e.to_string())
                }
                rt.main_realm.undefined()
              })
              let on_err = rt.main_realm.create_function(fn(_rctx, e_args) {
                let emsg = if e_args.length() > 0 {
                  try {
                    let m = e_args[0].get("message")
                    match m.kind() {
                      @js_engine.ValueKind::String => m.as_string()
                      _ => e_args[0].to_string()
                    }
                  } catch {
                    _ => e_args[0].to_string()
                  }
                } else {
                  "IPC handler rejected"
                }
                rejected_msg.val = Some(emsg)
                rt.main_realm.undefined()
              })
              let _ = res.call_method("then", [on_ok, on_err])
              drain_quiet(rt.main_agent)
              match rejected_msg.val {
                Some(m) => box.set("err", m)
                None =>
                  match resolved_json.val {
                    Some(j) => box.set("ok", j)
                    None => box.set("ok", @json.Json::null())
                  }
              }
              box
            } else {
              match res.kind() {
                @js_engine.ValueKind::Undefined =>
                  box.set("ok", rt.preload_realm.undefined())
                _ => box.set("ok", value_to_json(rt.main_realm, res))
              }
              box
            }
          } catch {
            err => {
              box.set("err", err.to_string())
              box
            }
          }
        }
        None => {
          box.set("err", "No handler registered for '" + ch + "'")
          box
        }
      }
    })
    // ipcRenderer.send(channel, ...args)
    rt.preload_realm.define_function("__emoon_ipc_send", fn(_ctx, args) raise {
      if args.length() >= 1 {
        let ch = args[0].as_string()
        match rt.ipc_main_listeners.get(ch) {
          Some(listeners) => {
            let payload : Array[@json.Json] = []
            for i = 1; i < args.length(); i = i + 1 {
              payload.push(value_to_json(rt.preload_realm, args[i]))
            }
            for listener in listeners {
              let call_args : Array[&@js_engine.IntoValue] = [
                rt.main_realm.create_object(),
              ]
              for p in payload {
                call_args.push(p)
              }
              let _ = listener.call(call_args)
            }
          }
          None => ()
        }
      }
      rt.preload_realm.undefined()
    })
    // ipcRenderer.on(channel, listener)
    rt.preload_realm.define_function("__emoon_ipc_renderer_on", fn(
      _ctx,
      args,
    ) raise {
      if args.length() >= 2 {
        let ch = args[0].as_string()
        let list = match rt.ipc_renderer_listeners.get(ch) {
          Some(arr) => arr
          None => {
            let arr : Array[@js_engine.Value] = []
            rt.ipc_renderer_listeners.set(ch, arr)
            arr
          }
        }
        list.push(args[1])
      }
      rt.preload_realm.undefined()
    })
    // ipcRenderer.removeListener(channel, listener)
    rt.preload_realm.define_function("__emoon_ipc_renderer_off", fn(
      _ctx,
      args,
    ) raise {
      if args.length() >= 1 {
        let ch = args[0].as_string()
        match rt.ipc_renderer_listeners.get(ch) {
          Some(arr) =>
            if arr.length() > 0 {
              let _ = arr.pop()
            }
          None => ()
        }
      }
      rt.preload_realm.undefined()
    })
    let bootstrap =
      #|if (typeof globalThis.console === 'undefined') {
      #|  globalThis.console = { log() {}, warn() {}, error() {}, info() {}, debug() {} };
      #|}
      #|if (typeof globalThis.process === 'undefined') {
      #|  globalThis.process = {
      #|    platform: 'linux',
      #|    env: { NODE_ENV: 'production' },
      #|    once(ev, fn) { if (ev === 'loaded' && typeof fn === 'function') fn(); },
      #|    on(ev, fn) { if (ev === 'loaded' && typeof fn === 'function') fn(); },
      #|  };
      #|}
      #|let _zoomLevel = 0;
      #|const _electronPreload = {
      #|  contextBridge: {
      #|    exposeInMainWorld: (key, api) =>
      #|      globalThis.__emoon_expose_in_main_world(String(key), api),
      #|  },
      #|  ipcRenderer: {
      #|    invoke: (ch, ...args) => { const r = globalThis.__emoon_ipc_invoke(String(ch), ...args); return (r && 'err' in r) ? Promise.reject(new Error(r.err)) : Promise.resolve(r ? r.ok : undefined); },
      #|    send: (ch, ...args) => globalThis.__emoon_ipc_send(String(ch), ...args),
      #|    on: (ch, fn) => globalThis.__emoon_ipc_renderer_on(String(ch), fn),
      #|    removeListener: (ch, fn) => globalThis.__emoon_ipc_renderer_off(String(ch), fn),
      #|  },
      #|  webFrame: {
      #|    getZoomLevel: () => _zoomLevel,
      #|    setZoomLevel: (lvl) => { _zoomLevel = Number(lvl); },
      #|  },
      #|};
      #|globalThis.require = function(id) {
      #|  if (id === 'electron') return _electronPreload;
      #|  throw new Error('Unsupported module in preload: ' + id);
      #|};
    let _ = rt.preload_realm.eval(bootstrap, name="<preload-bootstrap>")
    Ok(())
  } catch {
    e => Err("install_preload_bindings failed: " + e.to_string())
  }
}

///|
/// Deep-clone plain values from `preload_realm` into `page_realm`, and wrap
/// every preload function into a synchronous `page_realm` proxy function.
/// Errors thrown inside preload are re-thrown as genuine `page_realm` Errors.
fn ElectronRuntime::clone_or_proxy_to_page(
  self : ElectronRuntime,
  val : @js_engine.Value,
  depth : Int,
  freeze? : Bool = true,
) -> @js_engine.Value raise @js_engine.EngineError {
  if depth > 12 {
    return self.page_realm.undefined()
  }
  let rt = self
  match val.kind() {
    @js_engine.ValueKind::Undefined => rt.page_realm.undefined()
    @js_engine.ValueKind::Null => rt.page_realm.null()
    @js_engine.ValueKind::Boolean =>
      @js_engine.IntoValue::into_value(val.as_bool(), rt.page_realm)
    @js_engine.ValueKind::Number =>
      @js_engine.IntoValue::into_value(val.as_number(), rt.page_realm)
    @js_engine.ValueKind::String =>
      @js_engine.IntoValue::into_value(val.as_string(), rt.page_realm)
    @js_engine.ValueKind::Symbol => rt.page_realm.undefined()
    @js_engine.ValueKind::Function => {
      let target_fn = val
      let raw_fn = rt.page_realm.create_function(fn(_call_ctx, page_args) raise {
        // Marshal arguments from page_realm -> preload_realm
        let preload_args : Array[&@js_engine.IntoValue] = []
        for a in page_args {
          match a.kind() {
            @js_engine.ValueKind::Function => {
              let page_cb = a
              let wrapped_cb = rt.preload_realm.create_function(fn(
                _pctx,
                cb_args,
              ) raise {
                let fwd : Array[&@js_engine.IntoValue] = []
                for ca in cb_args {
                  fwd.push(
                    rt.clone_or_proxy_to_page(ca, depth + 1, freeze=false),
                  )
                }
                let _ = page_cb.call(fwd)
                rt.preload_realm.undefined()
              })
              preload_args.push(wrapped_cb)
            }
            @js_engine.ValueKind::Undefined =>
              preload_args.push(rt.preload_realm.undefined())
            @js_engine.ValueKind::Null =>
              preload_args.push(rt.preload_realm.null())
            _ => preload_args.push(value_to_json(rt.page_realm, a))
          }
        }
        try {
          let res = target_fn.call(preload_args)
          let is_thenable = try {
            let t = res.get("then")
            match t.kind() {
              @js_engine.ValueKind::Function => true
              _ => false
            }
          } catch {
            _ => false
          }
          if is_thenable {
            let ok_val : Ref[@js_engine.Value?] = Ref(None)
            let err_msg : Ref[String?] = Ref(None)
            let on_ok = rt.preload_realm.create_function(fn(
              _rctx,
              r_args,
            ) {
              try {
                let v = if r_args.length() > 0 {
                  rt.clone_or_proxy_to_page(r_args[0], depth + 1, freeze=false)
                } else {
                  rt.page_realm.undefined()
                }
                ok_val.val = Some(v)
              } catch {
                e => err_msg.val = Some("clone_or_proxy_to_page failed: " + e.to_string())
              }
              rt.preload_realm.undefined()
            })
            let on_err = rt.preload_realm.create_function(fn(
              _rctx,
              e_args,
            ) {
              let emsg = if e_args.length() > 0 {
                try {
                  let m = e_args[0].get("message")
                  match m.kind() {
                    @js_engine.ValueKind::String => m.as_string()
                    _ => e_args[0].to_string()
                  }
                } catch {
                  _ => e_args[0].to_string()
                }
              } else {
                "Promise rejected"
              }
              err_msg.val = Some(emsg)
              rt.preload_realm.undefined()
            })
            let _ = res.call_method("then", [on_ok, on_err])
            drain_quiet(rt.main_agent)
            drain_quiet(rt.preload_agent)
            let box = rt.page_realm.create_object()
            match err_msg.val {
              Some(m) => box.set("__emoon_promise_err", m)
              None =>
                match ok_val.val {
                  Some(v) => box.set("__emoon_promise_ok", v)
                  None =>
                    box.set("__emoon_promise_ok", rt.page_realm.undefined())
                }
            }
            box
          } else {
            let box = rt.page_realm.create_object()
            let cloned = rt.clone_or_proxy_to_page(
              res,
              depth + 1,
              freeze=false,
            )
            box.set("__emoon_ok", cloned)
            box
          }
        } catch {
          err => {
            let msg = match err {
              @js_engine.EngineError::Thrown(v, _) =>
                try {
                  let m = v.get("message")
                  match m.kind() {
                    @js_engine.ValueKind::String => m.as_string()
                    _ => v.to_string()
                  }
                } catch {
                  _ => v.to_string()
                }
              _ => err.to_string()
            }
            let box = rt.page_realm.create_object()
            box.set("__emoon_err", msg)
            box
          }
        }
      })
      if freeze {
        rt.page_wrap_fn.call([raw_fn])
      } else {
        raw_fn
      }
    }
    @js_engine.ValueKind::Object => {
      let maybe_arr_json : @json.Json? = try {
        match value_to_json(rt.preload_realm, val) {
          Array(_) as j => Some(j)
          _ => None
        }
      } catch {
        _ => None
      }
      match maybe_arr_json {
        Some(j) => {
          let arr_val = @js_engine.IntoValue::into_value(j, rt.page_realm)
          if freeze {
            rt.page_freeze.call([arr_val])
          } else {
            arr_val
          }
        }
        None => {
        let obj = rt.page_realm.create_object()
        let keys = val.own_keys()
        for k in keys {
          let prop = val.get(k)
          let cloned = rt.clone_or_proxy_to_page(prop, depth + 1, freeze~)
          obj.set(k, cloned)
        }
          if freeze {
            rt.page_freeze.call([obj])
          } else {
            obj
          }
        }
      }
    }
  }
}

///|
fn ElectronRuntime::install_page_dom(
  self : ElectronRuntime,
) -> Result[Unit, String] {
  let rt = self
  try {
    rt.page_realm.define_function("__emoon_host_fetch", fn(_ctx, args) raise {
      match rt.fetch_handler {
        Some(handler) => {
          let url = if args.length() >= 1 { args[0].as_string() } else { "" }
          let meth = if args.length() >= 2 { args[1].as_string() } else { "GET" }
          let req_body = if args.length() >= 3 { args[2].as_string() } else { "" }
          let res = handler(url, meth, req_body)
          let obj = rt.page_realm.create_object()
          obj.set("status", res.status)
          obj.set("body", res.body)
          obj.set("contentType", res.content_type)
          obj
        }
        None => rt.page_realm.null()
      }
    })
    let _ = rt.page_realm.eval(page_dom_bootstrap_js(), name="<page-dom>")
    Ok(())
  } catch {
    e => Err("install_page_dom failed: " + e.to_string())
  }
}

///|
/// Load renderer HTML, linked external CSS, body DOM markup, and scripts from
/// the bundle, then invoke `window.onload` if registered.
fn ElectronRuntime::load_renderer_html(
  self : ElectronRuntime,
  html_path : String,
) -> Result[Unit, String] {
  let html = match self.bundle.get(html_path) {
    Some(s) => s
    None => return Err("missing html asset: " + html_path)
  }
  let parsed = parse_html_assets(html, html_path)

  // Load stylesheets declared via <link rel="stylesheet" href="..."> (expanding @import)
  let css_seen : Map[String, Bool] = Map([])
  if parsed.stylesheets.length() > 0 {
    for css_path in parsed.stylesheets {
      load_css_with_imports(
        self.bundle,
        css_path,
        css_seen,
        0,
        self.window.css_files,
      )
    }
  } else {
    load_css_with_imports(
      self.bundle,
      "style.css",
      css_seen,
      0,
      self.window.css_files,
    )
  }

  // Populate document.body from the HTML file's <body>...</body> markup
  if parsed.body_html.trim().length() > 0 {
    let escaped_body = js_escape_string(parsed.body_html)
    try {
      let _ = self.page_realm.eval(
        "globalThis.__emoon_load_body_html(\"" + escaped_body + "\");",
        name="<load-body-html>",
      )
    } catch {
      e => return Err("failed to parse HTML body: " + e.to_string())
    }
  }

  // Execute <script [type="module"] [src="..."]> entries (or fallback renderer.js)
  let script_refs : Array[ScriptRef] = if parsed.scripts.length() > 0 {
    parsed.scripts
  } else if self.bundle.has("renderer.js") {
    [{ path: "renderer.js", is_module: false, inline_code: "" }]
  } else {
    []
  }
  for sref in script_refs {
    let js_opt : String? = if sref.inline_code != "" {
      Some(sref.inline_code)
    } else {
      self.bundle.get(sref.path)
    }
    match js_opt {
      Some(js_src) =>
        try {
          if sref.is_module {
            let mod = self.page_realm.parse_module(js_src, specifier=sref.path)
            let _ = self.page_realm.evaluate_module(mod)
          } else {
            let _ = self.page_realm.eval(js_src, name=sref.path)
          }
          self.drain_all()
        } catch {
          e => return Err(sref.path + " eval failed: " + e.to_string())
        }
      None => ()
    }
  }

  // Fire window.onload if registered by a renderer script
  try {
    let _ = self.page_realm.eval(
      "globalThis.__emoon_onload_err = ''; if (typeof window.onload === 'function') { Promise.resolve(window.onload({ type: 'load' })).catch(e => { globalThis.__emoon_onload_err = e && e.stack ? String(e.stack) : String(e); }); }",
      name="<window-onload>",
    )
    self.drain_all()
    let onload_err : String = self.page_realm.eval_as(
      "String(globalThis.__emoon_onload_err || '')",
      name="<window-onload-err>",
    )
    if onload_err != "" {
      return Err("window.onload rejected: " + onload_err)
    }
  } catch {
    e => return Err("window.onload failed: " + e.to_string())
  }
  Ok(())
}

///|
fn js_escape_string(s : String) -> String {
  let buf = StringBuilder()
  for ch in s {
    match ch {
      '\\' => buf.write_string("\\\\")
      '"' => buf.write_string("\\\"")
      '\n' => buf.write_string("\\n")
      '\r' => buf.write_string("\\r")
      '\t' => buf.write_string("\\t")
      _ => buf.write_char(ch)
    }
  }
  buf.to_string()
}

///|
fn is_esm_script(path : String, src : String) -> Bool {
  if path.has_suffix(".mjs") {
    return true
  }
  for line_view in src.split("\n") {
    let trimmed = line_view.trim().to_owned()
    if trimmed.has_prefix("import ") || trimmed.has_prefix("export ") {
      return true
    }
  }
  false
}

///|
fn ensure_dir_recursive(path : String) -> Unit {
  if path == "" || @fs.path_exists(path) {
    return
  }
  match path.rev_find("/") {
    Some(idx) =>
      if idx > 0 {
        ensure_dir_recursive(path[:idx].to_owned())
      }
    None => ()
  }
  try {
    @fs.create_dir(path)
  } catch {
    _ => ()
  }
}

///|
fn ensure_parent_dir(file_path : String) -> Unit {
  match file_path.rev_find("/") {
    Some(idx) =>
      if idx > 0 {
        ensure_dir_recursive(file_path[:idx].to_owned())
      }
    None => ()
  }
}

///|
/// Install a minimal Electron `nodeIntegration: true` CommonJS `require()` bridge
/// into `page_realm` for legacy Electron apps (e.g. Markdownify v1.4.1).
fn install_page_node_integration(rt : ElectronRuntime) -> Result[Unit, String] {
  try {
    rt.page_realm.define_function("__emoon_page_bundle_read", fn(_ctx, args) raise {
      if args.length() < 1 {
        return @js_engine.IntoValue::into_value("", rt.page_realm)
      }
      let raw = args[0].as_string()
      let base_dir = dir_of_path(rt.window.entry_html)
      let rel_resolved = resolve_relative_asset(base_dir, raw)
      let mut p = raw.trim().to_owned()
      if p.has_prefix("./") {
        p = p[2:].to_owned()
      }
      if p.has_prefix("/") {
        p = p[1:].to_owned()
      }
      let candidates = [
        rel_resolved,
        rel_resolved + ".js",
        rel_resolved + ".json",
        p,
        p + ".js",
        p + ".json",
      ]
      for cand in candidates {
        match rt.bundle.get(cand) {
          Some(content) =>
            return @js_engine.IntoValue::into_value(content, rt.page_realm)
          None => ()
        }
      }
      @js_engine.IntoValue::into_value("", rt.page_realm)
    })
    let shim =
      #|if (typeof globalThis.process === 'undefined') {
      #|  globalThis.process = { platform: 'linux', env: { NODE_ENV: 'production' }, versions: { electron: '28.0.0', node: '20.0.0' } };
      #|}
      #|const _pageCjsCache = {};
      #|const _pageFs = {
      #|  readFileSync: () => '',
      #|  writeFileSync: () => {},
      #|  existsSync: () => false,
      #|  readFile: (_p, _e, cb) => { const f = typeof _e === 'function' ? _e : cb; if (f) f(null, ''); },
      #|  writeFile: (_p, _d, cb) => { if (cb) cb(null); },
      #|};
      #|const _pageIpcRenderer = {
      #|  on: () => {},
      #|  once: () => {},
      #|  send: () => {},
      #|  invoke: () => Promise.resolve(null),
      #|  removeListener: () => {},
      #|};
      #|const _pageRemote = {
      #|  dialog: {
      #|    showOpenDialog: () => undefined,
      #|    showSaveDialog: () => undefined,
      #|    showMessageBox: () => 0,
      #|  },
      #|  getCurrentWindow: () => ({
      #|    setTitle: () => {},
      #|    toggleDevTools: () => {},
      #|    on: (ev, fn) => { if (ev === 'show' && typeof fn === 'function') setTimeout(fn, 0); },
      #|    once: (ev, fn) => { if (ev === 'show' && typeof fn === 'function') setTimeout(fn, 0); },
      #|    hide: () => {},
      #|    show: () => {},
      #|    close: () => {},
      #|    isVisible: () => true,
      #|    webContents: { send: () => {}, openDevTools: () => {} },
      #|  }),
      #|  require: (id) => globalThis.require(id),
      #|};
      #|const _pageElectron = {
      #|  ipcRenderer: _pageIpcRenderer,
      #|  remote: _pageRemote,
      #|  shell: { openExternal: () => {} },
      #|};
      #|const _pageStorage = {};
      #|globalThis.require = function(id) {
      #|  if (id === 'electron') return _pageElectron;
      #|  if (id === 'remote') return _pageRemote;
      #|  if (id === 'fs' || id === 'node:fs') return _pageFs;
      #|  if (id === 'console') return globalThis.console;
      #|  if (id === 'electron-json-storage') {
      #|    return {
      #|      get: (k, cb) => { if (cb) cb(null, _pageStorage[k] || {}); },
      #|      set: (k, v, cb) => { _pageStorage[k] = v; if (cb) cb(null); },
      #|    };
      #|  }
      #|  if (id === 'electron-config') {
      #|    return class ElectronConfig {
      #|      constructor() { this._m = {}; }
      #|      get(k) { return this._m[k]; }
      #|      set(k, v) { this._m[k] = v; }
      #|    };
      #|  }
      #|  if (id === 'showdown') {
      #|    return {
      #|      Converter: class Converter {
      #|        makeHtml(md) {
      #|          if (typeof globalThis.marked === 'function') return globalThis.marked(String(md || ''));
      #|          return '<p>' + String(md || '') + '</p>';
      #|        }
      #|      },
      #|    };
      #|  }
      #|  if (id === 'parse-filepath') {
      #|    return (p) => {
      #|      const s = String(p || '');
      #|      const idx = s.lastIndexOf('/');
      #|      return { base: idx >= 0 ? s.slice(idx + 1) : s, path: s };
      #|    };
      #|  }
      #|  if (id === 'parse-katex') {
      #|    return { renderLaTeX: (s) => String(s || '') };
      #|  }
      #|  if (id === 'electron-editor-context-menu') {
      #|    return () => ({ popup() {} });
      #|  }
      #|  if (id === 'highlightjs') {
      #|    return { highlightAuto: (code) => ({ value: String(code || '') }) };
      #|  }
      #|  if (id.startsWith('./') || id.startsWith('../')) {
      #|    if (_pageCjsCache[id]) return _pageCjsCache[id];
      #|    const raw = globalThis.__emoon_page_bundle_read(id);
      #|    if (raw) {
      #|      if (id.endsWith('.json')) {
      #|        const parsed = JSON.parse(raw);
      #|        _pageCjsCache[id] = parsed;
      #|        return parsed;
      #|      }
      #|      const mod = { exports: {} };
      #|      _pageCjsCache[id] = mod.exports;
      #|      const fn = new Function('exports', 'require', 'module', raw);
      #|      fn(mod.exports, globalThis.require, mod);
      #|      _pageCjsCache[id] = mod.exports;
      #|      return mod.exports;
      #|    }
      #|  }
      #|  return {};
      #|};
    let _ = rt.page_realm.eval(shim, name="<page-node-integration>")
    Ok(())
  } catch {
    e => Err("install_page_node_integration failed: " + e.to_string())
  }
}
