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
/// 1. Sets up `main_realm`, `preload_realm`, and `page_realm` in isolated Agents.
/// 2. Executes `main_entry` (e.g. `main.js`) with `require('electron')`.
/// 3. Executes `preload.js` (if configured via BrowserWindow webPreferences.preload)
///    with synchronous `contextBridge.exposeInMainWorld` into `page_realm`.
/// 4. Loads the HTML/CSS/JS renderer into `page_realm`'s live DOM.
pub fn ElectronRuntime::boot(
  bundle : @assets.Bundle,
  main_entry : String,
) -> Result[ElectronRuntime, String] {
  let main_agent = @js_engine.Agent::Agent()
  let preload_agent = @js_engine.Agent::Agent()
  let page_agent = @js_engine.Agent::Agent()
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
    quit_requested: false,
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

  // Run main.js in main_realm
  let main_src = match bundle.get(main_entry) {
    Some(s) => s
    None => return Err("missing main entry in bundle: " + main_entry)
  }
  try {
    let _ = rt.main_realm.eval(main_src, name=main_entry)
  } catch {
    e => return Err("main.js eval failed: " + e.to_string())
  }
  rt.drain_all()

  // Run preload.js in preload_realm (if configured by BrowserWindow)
  if rt.window.preload_path != "" {
    let preload_src = match bundle.get(rt.window.preload_path) {
      Some(s) => s
      None =>
        return Err("missing preload entry in bundle: " + rt.window.preload_path)
    }
    try {
      let _ = rt.preload_realm.eval(preload_src, name=rt.window.preload_path)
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
      #|globalThis.require = function(id) {
      #|  if (id === 'electron') {
      #|    return {
      #|      app: {
      #|        whenReady: () => Promise.resolve(),
      #|        getName: () => 'emoon-app',
      #|        getVersion: () => '0.1.0',
      #|        quit: () => globalThis.__emoon_app_quit(),
      #|        on: () => {},
      #|      },
      #|      BrowserWindow: class BrowserWindow {
      #|        constructor(opts) {
      #|          const o = opts || {};
      #|          const wp = o.webPreferences || {};
      #|          globalThis.__emoon_win_config(
      #|            typeof o.width === 'number' ? o.width : 640,
      #|            typeof o.height === 'number' ? o.height : 480,
      #|            typeof o.title === 'string' ? o.title : 'emoon',
      #|            typeof wp.preload === 'string' ? wp.preload : ''
      #|          );
      #|          this.webContents = {
      #|            send: (ch, ...rest) => globalThis.__emoon_webcontents_send(ch, ...rest),
      #|          };
      #|        }
      #|        loadFile(p) {
      #|          globalThis.__emoon_win_load_file(String(p));
      #|          return Promise.resolve();
      #|        }
      #|        setTitle(t) {
      #|          globalThis.__emoon_win_set_title(String(t));
      #|        }
      #|      },
      #|      ipcMain: {
      #|        handle: (ch, fn) => globalThis.__emoon_ipc_handle(String(ch), fn),
      #|        on: (ch, fn) => globalThis.__emoon_ipc_on(String(ch), fn),
      #|      },
      #|    };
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
            call_args.push(args[i].to_json())
          }
          try {
            let res = handler.call(call_args)
            let res_json = res.to_json()
            box.set("ok", res_json)
            box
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
    let bootstrap =
      #|globalThis.require = function(id) {
      #|  if (id === 'electron') {
      #|    return {
      #|      contextBridge: {
      #|        exposeInMainWorld: (key, api) =>
      #|          globalThis.__emoon_expose_in_main_world(String(key), api),
      #|      },
      #|      ipcRenderer: {
      #|        invoke: (ch, ...args) => { const r = globalThis.__emoon_ipc_invoke(String(ch), ...args); return (r && 'err' in r) ? Promise.reject(new Error(r.err)) : Promise.resolve(r ? r.ok : undefined); },
      #|        send: (ch, ...args) => globalThis.__emoon_ipc_send(String(ch), ...args),
      #|        on: (ch, fn) => globalThis.__emoon_ipc_renderer_on(String(ch), fn),
      #|      },
      #|    };
      #|  }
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
            ) raise {
              let v = if r_args.length() > 0 {
                rt.clone_or_proxy_to_page(r_args[0], depth + 1, freeze=false)
              } else {
                rt.page_realm.undefined()
              }
              ok_val.val = Some(v)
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
    #|  class EmoonElement {
    #|    constructor(tag, attrs, text) {
    #|      this.tagName = String(tag).toLowerCase();
    #|      this.attrs = Object.assign(Object.create(null), attrs || {});
    #|      this.children = [];
    #|      this._text = text || '';
    #|      this._listeners = Object.create(null);
    #|      this.parentNode = null;
    #|      this.style = Object.create(null);
    #|      if (this.attrs.id) {
    #|        byId[this.attrs.id] = this;
    #|      }
    #|    }
    #|    get id() { return this.attrs.id || ''; }
    #|    set id(v) {
    #|      this.attrs.id = String(v);
    #|      byId[this.attrs.id] = this;
    #|      globalThis.__emoon_dirty = true;
    #|    }
    #|    get textContent() { return this._text; }
    #|    set textContent(v) {
    #|      this._text = String(v);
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
    #|  globalThis.document = {
    #|    body,
    #|    createElement(tag) { return new EmoonElement(tag, {}, ''); },
    #|    getElementById(id) { return byId[String(id)] || null; },
    #|    querySelector(sel) {
    #|      if (sel && sel.startsWith('#')) return byId[sel.slice(1)] || null;
    #|      return null;
    #|    },
    #|  };
    #|  globalThis.window = globalThis;
    #|  globalThis.__emoon_serialize_html = function() {
    #|    return '<!doctype html><html>' + body._serialize() + '</html>';
    #|  };
    #|  globalThis.__emoon_dispatch_click = function(id) {
    #|    let cur = byId[String(id)] || null;
    #|    let handled = false;
    #|    while (cur) {
    #|      const list = cur._listeners['click'];
    #|      if (list && list.length > 0) {
    #|        for (const fn of list) {
    #|          fn({ type: 'click', target: cur });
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
/// Load renderer HTML, external CSS, and renderer.js from the embedded bundle.
fn ElectronRuntime::load_renderer_html(
  self : ElectronRuntime,
  html_path : String,
) -> Result[Unit, String] {
  let _html = match self.bundle.get(html_path) {
    Some(s) => s
    None => return Err("missing html asset: " + html_path)
  }
  match self.bundle.get("style.css") {
    Some(css) => self.window.css_files.push(css)
    None => ()
  }
  match self.bundle.get("renderer.js") {
    Some(js_src) =>
      try {
        let _ = self.page_realm.eval(js_src, name="renderer.js")
        self.drain_all()
        Ok(())
      } catch {
        e => Err("renderer.js eval failed: " + e.to_string())
      }
    None => Ok(())
  }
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
