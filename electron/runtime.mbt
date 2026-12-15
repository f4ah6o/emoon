///|
/// Electron BrowserWindow state tracked by the MoonBit runtime.
pub struct WindowState {
  mut title : String
  mut width : Double
  mut height : Double
  mut entry_html : String
  mut preload_path : String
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
      css_files: [],
    },
    ipc_handlers: {},
    ipc_main_listeners: {},
    ipc_renderer_listeners: {},
    pending_renderer_events: [],
    timers: TimerScheduler::new(),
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
          payload_json.push(args[i].to_json())
        }
        rt.pending_renderer_events.push((ch, payload_json))
      }
      rt.main_realm.undefined()
    })
    rt.main_realm.define_function("__emoon_app_quit", fn(_ctx, _args) {
      rt.quit_requested = true
      rt.main_realm.undefined()
    })
    let bootstrap =
      #|if (typeof globalThis.console === 'undefined') {
      #|  globalThis.console = { log() {}, warn() {}, error() {}, info() {}, debug() {} };
      #|}
      #|if (typeof globalThis.process === 'undefined') {
      #|  globalThis.process = { platform: 'linux', env: { NODE_ENV: 'production' } };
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
      #|const _electronMain = {
      #|  app: {
      #|    whenReady: () => Promise.resolve(),
      #|    getName: () => 'emoon-app',
      #|    getVersion: () => globalThis.__emoon_app_version,
      #|    setVersion: (v) => { globalThis.__emoon_app_version = String(v); },
      #|    setLoginItemSettings: () => {},
      #|    quit: () => globalThis.__emoon_app_quit(),
      #|    on: () => {},
      #|    once: () => {},
      #|  },
      #|  BrowserWindow: class BrowserWindow {
      #|    constructor(opts) {
      #|      const o = opts || {};
      #|      const wp = o.webPreferences || {};
      #|      globalThis.__emoon_win_config(
      #|        typeof o.width === 'number' ? o.width : 640,
      #|        typeof o.height === 'number' ? o.height : 480,
      #|        typeof o.title === 'string' ? o.title : 'emoon',
      #|        typeof wp.preload === 'string' ? wp.preload : ''
      #|      );
      #|      this.webContents = {
      #|        send: (ch, ...rest) => globalThis.__emoon_webcontents_send(ch, ...rest),
      #|      };
      #|    }
      #|    loadFile(p) {
      #|      globalThis.__emoon_win_load_file(String(p));
      #|      return Promise.resolve();
      #|    }
      #|    setTitle(t) {
      #|      globalThis.__emoon_win_set_title(String(t));
      #|    }
      #|  },
      #|  ipcMain: {
      #|    handle: (ch, fn) => globalThis.__emoon_ipc_handle(String(ch), fn),
      #|    on: (ch, fn) => globalThis.__emoon_ipc_on(String(ch), fn),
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
      #|globalThis.require = function(id) {
      #|  if (id === 'electron') return _electronMain;
      #|  if (id === 'electron-log') return { info() {}, warn() {}, error() {}, debug() {} };
      #|  throw new Error('Unsupported module in main: ' + id);
      #|};
    let _ = rt.main_realm.eval(bootstrap, name="<main-bootstrap>")
    Ok(())
  } catch {
    e => Err("install_main_bindings failed: " + e.to_string())
  }
}

///|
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
              _ => call_args.push(args[i].to_json())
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
                      _ => resolved_json.val = Some(r_args[0].to_json())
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
                _ => box.set("ok", res.to_json())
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
              payload.push(args[i].to_json())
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
      #|  globalThis.process = { platform: 'linux', env: { NODE_ENV: 'production' } };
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
            _ => preload_args.push(a.to_json())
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
        match val.to_json() {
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
  let dom_js =
    #|(() => {
    #|  globalThis.__emoon_dirty = true;
    #|  const byId = Object.create(null);
    #|  function escapeHtml(s) {
    #|    return String(s)
    #|      .replace(/&/g, '&amp;')
    #|      .replace(/</g, '&lt;')
    #|      .replace(/>/g, '&gt;')
    #|      .replace(/"/g, '&quot;');
    #|  }
    #|  function stripTags(s) {
    #|    return String(s).replace(/<[^>]*>/g, '');
    #|  }
    #|  class EmoonClassList {
    #|    constructor(el) { this._el = el; }
    #|    _tokens() {
    #|      const raw = this._el.attrs['class'] || '';
    #|      return raw.split(/\s+/).filter(Boolean);
    #|    }
    #|    _save(list) {
    #|      if (list.length === 0) {
    #|        delete this._el.attrs['class'];
    #|      } else {
    #|        this._el.attrs['class'] = list.join(' ');
    #|      }
    #|      globalThis.__emoon_dirty = true;
    #|    }
    #|    contains(cls) { return this._tokens().indexOf(String(cls)) !== -1; }
    #|    add(...classes) {
    #|      const list = this._tokens();
    #|      for (const c of classes) {
    #|        const s = String(c);
    #|        if (s && list.indexOf(s) === -1) list.push(s);
    #|      }
    #|      this._save(list);
    #|    }
    #|    remove(...classes) {
    #|      const rm = new Set(classes.map(String));
    #|      this._save(this._tokens().filter(t => !rm.has(t)));
    #|    }
    #|    toggle(cls) {
    #|      const s = String(cls);
    #|      if (this.contains(s)) { this.remove(s); return false; }
    #|      this.add(s); return true;
    #|    }
    #|  }
    #|  class EmoonElement {
    #|    constructor(tag, attrs, text) {
    #|      this.tagName = String(tag).toLowerCase();
    #|      this.attrs = Object.assign(Object.create(null), attrs || {});
    #|      this.children = [];
    #|      this._text = text || '';
    #|      this._listeners = Object.create(null);
    #|      this._onclick = null;
    #|      this.parentNode = null;
    #|      this.style = Object.create(null);
    #|      Object.defineProperty(this.style, 'setProperty', {
    #|        enumerable: false,
    #|        value: (k, v) => {
    #|          this.style[String(k)] = String(v);
    #|          globalThis.__emoon_dirty = true;
    #|        },
    #|      });
    #|      this.classList = new EmoonClassList(this);
    #|      if (this.attrs.id) {
    #|        byId[this.attrs.id] = this;
    #|      }
    #|    }
    #|    get id() { return this.attrs.id || ''; }
    #|    get dir() { return this.attrs.dir || ''; }
    #|    set dir(v) {
    #|      this.attrs.dir = String(v);
    #|      globalThis.__emoon_dirty = true;
    #|    }
    #|    get dataset() {
    #|      const ds = Object.create(null);
    #|      for (const k of Object.keys(this.attrs)) {
    #|        if (k.startsWith('data-')) {
    #|          const camel = k.slice(5).replace(/-([a-z])/g, (_, c) => c.toUpperCase());
    #|          ds[camel] = this.attrs[k];
    #|        }
    #|      }
    #|      return ds;
    #|    }
    #|    set id(v) {
    #|      this.attrs.id = String(v);
    #|      byId[this.attrs.id] = this;
    #|      globalThis.__emoon_dirty = true;
    #|    }
    #|    get value() {
    #|      return 'value' in this.attrs ? Number(this.attrs.value) : 0;
    #|    }
    #|    set value(v) {
    #|      this.attrs.value = String(v);
    #|      globalThis.__emoon_dirty = true;
    #|    }
    #|    get max() {
    #|      return 'max' in this.attrs ? Number(this.attrs.max) : 100;
    #|    }
    #|    set max(v) {
    #|      this.attrs.max = String(v);
    #|      globalThis.__emoon_dirty = true;
    #|    }
    #|    get onclick() { return this._onclick; }
    #|    set onclick(fn) {
    #|      this._onclick = typeof fn === 'function' ? fn : null;
    #|    }
    #|    get textContent() { return this._text; }
    #|    set textContent(v) {
    #|      this._text = String(v);
    #|      this.children = [];
    #|      globalThis.__emoon_dirty = true;
    #|    }
    #|    get innerHTML() { return this._text; }
    #|    set innerHTML(v) {
    #|      this._text = stripTags(v);
    #|      this.children = [];
    #|      globalThis.__emoon_dirty = true;
    #|    }
    #|    setAttribute(k, v) {
    #|      this.attrs[k] = String(v);
    #|      if (k === 'id') byId[String(v)] = this;
    #|      globalThis.__emoon_dirty = true;
    #|    }
    #|    getAttribute(k) {
    #|      return k in this.attrs ? this.attrs[k] : null;
    #|    }
    #|    remove() {
    #|      if (this.parentNode) {
    #|        const idx = this.parentNode.children.indexOf(this);
    #|        if (idx !== -1) this.parentNode.children.splice(idx, 1);
    #|        this.parentNode = null;
    #|        globalThis.__emoon_dirty = true;
    #|      }
    #|    }
    #|    appendChild(child) {
    #|      child.parentNode = this;
    #|      this.children.push(child);
    #|      globalThis.__emoon_dirty = true;
    #|      return child;
    #|    }
    #|    addEventListener(type, fn) {
    #|      if (!this._listeners[type]) this._listeners[type] = [];
    #|      this._listeners[type].push(fn);
    #|    }
    #|    _matchesSimple(sel) {
    #|      const s = sel.trim();
    #|      if (!s) return false;
    #|      if (s.startsWith('#')) return this.id === s.slice(1);
    #|      if (s.startsWith('.')) return this.classList.contains(s.slice(1));
    #|      if (s.startsWith('[') && s.endsWith(']')) {
    #|        const inner = s.slice(1, -1);
    #|        const eq = inner.indexOf('=');
    #|        if (eq === -1) return inner in this.attrs;
    #|        const k = inner.slice(0, eq).trim();
    #|        const v = inner.slice(eq + 1).trim().replace(/^['"]|['"]$/g, '');
    #|        return this.attrs[k] === v;
    #|      }
    #|      return this.tagName === s.toLowerCase();
    #|    }
    #|    _collectAll(out) {
    #|      for (const ch of this.children) {
    #|        out.push(ch);
    #|        ch._collectAll(out);
    #|      }
    #|    }
    #|    _serialize() {
    #|      let styleStr = this.attrs.style || '';
    #|      const dynKeys = Object.keys(this.style);
    #|      if (dynKeys.length > 0) {
    #|        let extra = '';
    #|        for (let i = 0; i < dynKeys.length; i++) {
    #|          const k = dynKeys[i];
    #|          const cssKey = k.replace(/[A-Z]/g, m => '-' + m.toLowerCase());
    #|          if (i > 0) extra += ';';
    #|          extra += cssKey + ':' + this.style[k];
    #|        }
    #|        styleStr = styleStr ? (styleStr + ';' + extra) : extra;
    #|      }
    #|      let attrStr = '';
    #|      const attrKeys = Object.keys(this.attrs);
    #|      for (let i = 0; i < attrKeys.length; i++) {
    #|        const k = attrKeys[i];
    #|        if (k === 'style') continue;
    #|        attrStr += ' ' + k + '="' + escapeHtml(this.attrs[k]) + '"';
    #|      }
    #|      if (styleStr) {
    #|        attrStr += ' style="' + escapeHtml(styleStr) + '"';
    #|      }
    #|      let inner = '';
    #|      if (this.children.length > 0) {
    #|        for (let i = 0; i < this.children.length; i++) {
    #|          inner += this.children[i]._serialize();
    #|        }
    #|      } else {
    #|        inner = escapeHtml(this._text);
    #|      }
    #|      return '<' + this.tagName + attrStr + '>' + inner + '</' + this.tagName + '>';
    #|    }
    #|  }
    #|  const body = new EmoonElement('body', { style: 'margin:0;' }, '');
    #|  const VOID_TAGS = new Set(['img', 'br', 'hr', 'input', 'meta', 'link', 'source']);
    #|  function isWs(ch) {
    #|    return ch === ' ' || ch === '\t' || ch === '\n' || ch === '\r';
    #|  }
    #|  function parseAttrs(raw) {
    #|    const attrs = Object.create(null);
    #|    let i = 0;
    #|    const n = raw.length;
    #|    while (i < n) {
    #|      while (i < n && (isWs(raw[i]) || raw[i] === '/')) i++;
    #|      if (i >= n) break;
    #|      let kStart = i;
    #|      while (i < n && !isWs(raw[i]) && raw[i] !== '=' && raw[i] !== '/') i++;
    #|      const key = raw.slice(kStart, i);
    #|      if (!key) { i++; continue; }
    #|      while (i < n && isWs(raw[i])) i++;
    #|      let val = '';
    #|      if (i < n && raw[i] === '=') {
    #|        i++;
    #|        while (i < n && isWs(raw[i])) i++;
    #|        if (i < n && (raw[i] === '"' || raw[i] === "'")) {
    #|          const q = raw[i++];
    #|          let vStart = i;
    #|          while (i < n && raw[i] !== q) i++;
    #|          val = raw.slice(vStart, i);
    #|          if (i < n) i++;
    #|        } else {
    #|          let vStart = i;
    #|          while (i < n && !isWs(raw[i]) && raw[i] !== '>') i++;
    #|          val = raw.slice(vStart, i);
    #|        }
    #|      }
    #|      attrs[key] = val;
    #|    }
    #|    return attrs;
    #|  }
    #|  function loadBodyHtml(html) {
    #|    body.children = [];
    #|    body._text = '';
    #|    const stack = [body];
    #|    let i = 0;
    #|    const n = html.length;
    #|    while (i < n) {
    #|      if (html[i] === '<') {
    #|        if (html.slice(i, i + 4) === '<!--') {
    #|          const endC = html.indexOf('-->', i + 4);
    #|          i = endC === -1 ? n : endC + 3;
    #|          continue;
    #|        }
    #|        const gt = html.indexOf('>', i + 1);
    #|        if (gt === -1) break;
    #|        const inside = html.slice(i + 1, gt).trim();
    #|        i = gt + 1;
    #|        if (!inside) continue;
    #|        if (inside[0] === '/') {
    #|          const closeTag = inside.slice(1).trim().toLowerCase();
    #|          for (let k = stack.length - 1; k >= 1; k--) {
    #|            if (stack[k].tagName === closeTag) {
    #|              stack.length = k;
    #|              break;
    #|            }
    #|          }
    #|        } else {
    #|          let selfClose = false;
    #|          let bodyPart = inside;
    #|          if (bodyPart.endsWith('/')) {
    #|            selfClose = true;
    #|            bodyPart = bodyPart.slice(0, -1).trim();
    #|          }
    #|          let sp = 0;
    #|          while (sp < bodyPart.length && !isWs(bodyPart[sp])) sp++;
    #|          const tag = bodyPart.slice(0, sp).toLowerCase();
    #|          const attrRaw = bodyPart.slice(sp);
    #|          const attrs = parseAttrs(attrRaw);
    #|          if (VOID_TAGS.has(tag)) selfClose = true;
    #|          const el = new EmoonElement(tag, attrs, '');
    #|          stack[stack.length - 1].appendChild(el);
    #|          if (!selfClose) stack.push(el);
    #|        }
    #|      } else {
    #|        const nextLt = html.indexOf('<', i);
    #|        const rawText = nextLt === -1 ? html.slice(i) : html.slice(i, nextLt);
    #|        i = nextLt === -1 ? n : nextLt;
    #|        const txt = rawText.replace(/\s+/g, ' ').trim();
    #|        if (txt) {
    #|          const top = stack[stack.length - 1];
    #|          top._text = top._text ? (top._text + ' ' + txt) : txt;
    #|        }
    #|      }
    #|    }
    #|    globalThis.__emoon_dirty = true;
    #|  }
    #|  function querySelectorAll(sel) {
    #|    const s = String(sel || '').trim();
    #|    if (!s) return [];
    #|    if (s.startsWith('#') && !/\s/.test(s)) {
    #|      const hit = byId[s.slice(1)];
    #|      return hit ? [hit] : [];
    #|    }
    #|    const all = [];
    #|    body._collectAll(all);
    #|    if (s.includes('>')) {
    #|      const parts = s.split('>').map(p => p.trim());
    #|      if (parts.length === 2 && parts[1] === ':last-child') {
    #|        const out = [];
    #|        for (const el of all) {
    #|          if (el._matchesSimple(parts[0]) && el.children.length > 0) {
    #|            out.push(el.children[el.children.length - 1]);
    #|          }
    #|        }
    #|        return out;
    #|      }
    #|    }
    #|    const parts = s.split(/\s+/).filter(Boolean);
    #|    if (parts.length === 1) {
    #|      return all.filter(el => el._matchesSimple(parts[0]));
    #|    }
    #|    if (parts.length === 2) {
    #|      const out = [];
    #|      for (const el of all) {
    #|        if (!el._matchesSimple(parts[1])) continue;
    #|        let p = el.parentNode;
    #|        while (p) {
    #|          if (p._matchesSimple(parts[0])) { out.push(el); break; }
    #|          p = p.parentNode;
    #|        }
    #|      }
    #|      return out;
    #|    }
    #|    return [];
    #|  }
    #|  globalThis.document = {
    #|    body,
    #|    createElement(tag) { return new EmoonElement(tag, {}, ''); },
    #|    getElementById(id) { return byId[String(id)] || null; },
    #|    querySelector(sel) {
    #|      const list = querySelectorAll(sel);
    #|      return list.length > 0 ? list[0] : null;
    #|    },
    #|    querySelectorAll,
    #|  };
    #|  globalThis.window = globalThis;
    #|  globalThis.location = { search: '', href: 'emoon://app/' };
    #|  globalThis.URLSearchParams = class URLSearchParams {
    #|    constructor(init) {
    #|      this._map = Object.create(null);
    #|      const raw = String(init || '').replace(/^\?/, '');
    #|      if (raw) {
    #|        for (const pair of raw.split('&')) {
    #|          const eq = pair.indexOf('=');
    #|          if (eq === -1) this._map[decodeURIComponent(pair)] = '';
    #|          else this._map[decodeURIComponent(pair.slice(0, eq))] = decodeURIComponent(pair.slice(eq + 1));
    #|        }
    #|      }
    #|    }
    #|    get(k) { return k in this._map ? this._map[k] : null; }
    #|  };
    #|  globalThis.__electronLog = { info() {}, warn() {}, error() {}, debug() {} };
    #|  globalThis.__emoon_load_body_html = loadBodyHtml;
    #|  globalThis.__emoon_serialize_html = function() {
    #|    return '<!doctype html><html>' + body._serialize() + '</html>';
    #|  };
    #|  globalThis.__emoon_dispatch_click = function(id) {
    #|    let cur = byId[String(id)] || null;
    #|    let handled = false;
    #|    while (cur) {
    #|      if (typeof cur._onclick === 'function') {
    #|        cur._onclick({ type: 'click', target: cur, preventDefault() {} });
    #|        handled = true;
    #|      }
    #|      const list = cur._listeners['click'];
    #|      if (list && list.length > 0) {
    #|        for (const fn of list) {
    #|          fn({ type: 'click', target: cur, preventDefault() {} });
    #|          handled = true;
    #|        }
    #|      }
    #|      cur = cur.parentNode;
    #|    }
    #|    return handled;
    #|  };
    #|})();
  try {
    let _ = self.page_realm.eval(dom_js, name="<page-dom>")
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

  // Load stylesheets declared via <link rel="stylesheet" href="..."> (or fallback style.css)
  if parsed.stylesheets.length() > 0 {
    for css_path in parsed.stylesheets {
      match self.bundle.get(css_path) {
        Some(css) => self.window.css_files.push(css)
        None => ()
      }
    }
  } else {
    match self.bundle.get("style.css") {
      Some(css) => self.window.css_files.push(css)
      None => ()
    }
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

  // Execute <script [type="module"] src="..."> entries (or fallback renderer.js)
  let script_refs : Array[ScriptRef] = if parsed.scripts.length() > 0 {
    parsed.scripts
  } else if self.bundle.has("renderer.js") {
    [{ path: "renderer.js", is_module: false }]
  } else {
    []
  }
  for sref in script_refs {
    match self.bundle.get(sref.path) {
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
