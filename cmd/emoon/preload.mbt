///|
let preload_ipc_dirty : Map[UInt64, Bool] = {}

///|
let preload_setup_js_cache : Ref[String?] = { val: None }

///|
fn default_preload_location_json() -> String {
  Json::object(
    Map([
      ("href", Json::string("file:///index.html")),
      ("origin", Json::string("null")),
      ("protocol", Json::string("file:")),
      ("host", Json::string("")),
      ("hostname", Json::string("")),
      ("port", Json::string("")),
      ("pathname", Json::string("/index.html")),
      ("search", Json::string("")),
      ("hash", Json::string("")),
    ]),
  ).stringify()
}

///|
fn normalize_preload_location_json(location_json : String?) -> String? {
  let text = match location_json {
    Some(value) => value
    None => default_preload_location_json()
  }
  let parsed = try {
    @json.parse(text)
  } catch {
    _ => return None
  }
  guard parsed is Object(obj) else { return None }
  let normalized : Map[String, Json] = Map([])
  for key in ["href", "origin", "protocol", "host", "hostname", "port", "pathname", "search", "hash"] {
    guard obj.get(key) is Some(String(value)) else { return None }
    normalized.set(key, Json::string(value))
  }
  if normalized.length() != obj.length() {
    return None
  }
  Some(Json::object(normalized).stringify())
}

///|
/// One synchronous preload per fresh window. Only names cross as JSON.
/// The native bridge resolves the actual closures in the preload realm.
fn run_preload(
  rt : @electron_v2.ElectronV2Runtime,
  id : UInt64,
  path : String,
  additional_arguments : Array[String],
  platform : String,
  location_json? : String,
  frames? : Array[String] = [],
) -> Int32 {
  guard rt.windows.get(id) is Some(win) else { return -1 }
  let scripts = frames.copy()
  if path != "" {
    guard rt.read_resource_utf8(path) is Some(source) else { return -5 }
    scripts.push(source)
  }
  if scripts.is_empty() { return -5 }
  guard normalize_preload_location_json(location_json) is Some(location_data_json) else {
    return -5
  }
  let args_json = Json::array(
    additional_arguments.map(arg => Json::string(arg)),
  ).stringify()
  let platform_json = Json::string(platform).stringify()
  let preload_location_json = Json::string(location_data_json).stringify()
  let setup =
    #|const __emoonPreload = ((preloadArgs, preloadPlatform, preloadLocationJson) => {
    #|  'use strict';
    #|  const ipcDiag = typeof __emoonPreloadIpcDiag !== 'undefined' && __emoonPreloadIpcDiag === true;
    #|  if (typeof require !== 'undefined' || typeof module !== 'undefined' ||
    #|      typeof exports !== 'undefined' || typeof global !== 'undefined' ||
    #|      typeof Buffer !== 'undefined' || typeof __emoonWindowCall !== 'undefined')
    #|    throw Error('Unexpected host globals');
    #|  if (typeof document === 'undefined' || typeof EventTarget === 'undefined')
    #|    throw Error('Preload document environment unavailable');
    #|  const locationData = JSON.parse(preloadLocationJson);
    #|  const locationKeys = ['href', 'origin', 'protocol', 'host', 'hostname', 'port', 'pathname', 'search', 'hash'];
    #|  const currentLocation = globalThis.location && typeof globalThis.location === 'object' ? globalThis.location : {};
    #|  for (const key of locationKeys) currentLocation[key] = String(locationData[key]);
    #|  globalThis.location = currentLocation;
    #|  document.location = currentLocation;
    #|  document.URL = currentLocation.href;
    #|  document.documentURI = currentLocation.href;
    #|  document.baseURI = currentLocation.href;
    #|  document.readyState = 'loading';
    #|  globalThis.navigation = new EventTarget();
    #|  const sendSyncNative = typeof globalThis.__emoonSendSync === 'function'
    #|    ? globalThis.__emoonSendSync : null;
    #|  delete globalThis.__emoonSendSync;
    #|  globalThis.process = Object.freeze({
    #|    argv: Object.freeze(['emoon', ...preloadArgs]),
    #|    platform: String(preloadPlatform),
    #|    arch: 'x64',
    #|    env: Object.freeze({}),
    #|    versions: Object.freeze({}),
    #|    cwd: () => '/',
    #|    isMainFrame: true,
    #|    contextIsolated: true,
    #|    sandboxed: true,
    #|    type: 'renderer',
    #|  });
    #|  const apis = Object.create(null);
    #|  const keys = Object.keys;
    #|  const contextBridge = Object.freeze({
    #|    exposeInMainWorld(key, api) {
    #|      if (typeof key !== 'string' || !key || key in apis)
    #|        throw TypeError('Invalid or duplicate bridge key');
    #|      apis[key] = api;
    #|    }
    #|  });
    #|  const listeners = new Map();
    #|  function bucket(channel) {
    #|    const key = String(channel);
    #|    let list = listeners.get(key);
    #|    if (!list) { list = []; listeners.set(key, list); }
    #|    return list;
    #|  }
    #|  function removeListener(channel, listener) {
    #|    const key = String(channel);
    #|    const list = listeners.get(key);
    #|    if (list) {
    #|      for (let index = list.length - 1; index >= 0; index--) {
    #|        if (list[index].listener === listener) {
    #|          list.splice(index, 1);
    #|          break;
    #|        }
    #|      }
    #|      if (list.length === 0) listeners.delete(key);
    #|    }
    #|  }
    #|  const ipcNotifyOutcomes = [];
    #|  function recordNotifyOutcome(sendId, channel, delivered, errors) {
    #|    if (ipcDiag) ipcNotifyOutcomes.push([Number(sendId), String(channel), delivered, errors]);
    #|  }
    #|  globalThis.__emoonTakeIpcNotifyOutcomes = () => {
    #|    if (ipcNotifyOutcomes.length === 0) return '[]';
    #|    const json = JSON.stringify(ipcNotifyOutcomes);
    #|    ipcNotifyOutcomes.length = 0;
    #|    return json;
    #|  };
    #|  globalThis.__emoonDeliverIpc = (channel, argsJson, windowId, sendId) => {
    #|    const key = String(channel);
    #|    let args;
    #|    try {
    #|      args = JSON.parse(String(argsJson));
    #|      if (!Array.isArray(args)) throw Error('Invalid IPC arguments');
    #|    } catch {
    #|      recordNotifyOutcome(sendId, key, 0, 1);
    #|      return false;
    #|    }
    #|    const live = listeners.get(key);
    #|    // EventEmitter semantics: the current emit walks the listener snapshot.
    #|    // Removal during the event affects later events; a once entry is removed
    #|    // from the live list before its callback runs.
    #|    const snapshot = live ? live.slice() : [];
    #|    const event = Object.freeze({
    #|      senderId: Number(windowId) || 0,
    #|      ports: Object.freeze([]),
    #|    });
    #|    let delivered = 0;
    #|    let errors = 0;
    #|    for (const entry of snapshot) {
    #|      if (entry.once) {
    #|        const current = listeners.get(key);
    #|        if (current) {
    #|          const index = current.indexOf(entry);
    #|          if (index >= 0) current.splice(index, 1);
    #|          if (current.length === 0) listeners.delete(key);
    #|        }
    #|      }
    #|      delivered++;
    #|      try {
    #|        entry.listener(event, ...args);
    #|      } catch {
    #|        errors++;
    #|      }
    #|    }
    #|    recordNotifyOutcome(sendId, key, delivered, errors);
    #|    return true;
    #|  };
    #|  const pendingInvokes = new Map();
    #|  let nextInvokeId = 1;
    #|  const INTERNAL_IPC_PREFIX = 'emoon:internal:';
    #|  const RENDERER_SEND_CHANNEL = 'emoon:internal:renderer-send';
    #|  function isPublicIpcChannel(channel) {
    #|    return typeof channel === 'string' && !!channel && channel.length <= 256 &&
    #|      !channel.startsWith(INTERNAL_IPC_PREFIX);
    #|  }
    #|  function serializeIpcArguments(args) {
    #|    const json = JSON.stringify(args);
    #|    if (typeof json !== 'string' || json.length > 65536) throw Error('IPC denied');
    #|    return json;
    #|  }
    #|  const ipcOutbox = [];
    #|  const ipcOutcomes = [];
    #|  const notifyIpcOutbox = typeof globalThis.__emoonIpcOutboxDirty === 'function'
    #|    ? globalThis.__emoonIpcOutboxDirty : null;
    #|  delete globalThis.__emoonIpcOutboxDirty;
    #|  globalThis.__emoonTakeIpcOutbox = () => {
    #|    if (ipcOutbox.length === 0) return '[]';
    #|    const json = JSON.stringify(ipcOutbox);
    #|    ipcOutbox.length = 0;
    #|    return json;
    #|  };
    #|  globalThis.__emoonTakeIpcOutcomes = () => {
    #|    if (ipcOutcomes.length === 0) return '[]';
    #|    const json = JSON.stringify(ipcOutcomes);
    #|    ipcOutcomes.length = 0;
    #|    return json;
    #|  };
    #|  globalThis.__emoonSettleIpc = (id, success, payloadJson) => {
    #|    const numId = Number(id);
    #|    const entry = pendingInvokes.get(numId);
    #|    if (!entry || entry.settled) return false;
    #|    entry.settled = true;
    #|    pendingInvokes.delete(numId);
    #|    const ok = success === true || success === 'true' || success === '1';
    #|    if (!ok) {
    #|      entry.reject(Error('emoon: invoke failed'));
    #|      return true;
    #|    }
    #|    let value;
    #|    try {
    #|      value = String(payloadJson) === 'undefined' ? undefined : JSON.parse(String(payloadJson));
    #|    } catch (error) {
    #|      entry.reject(error);
    #|      return true;
    #|    }
    #|    entry.resolve(value);
    #|    return true;
    #|  };
    #|  const ipcRenderer = Object.freeze({
    #|    invoke(channel, ...args) {
    #|      if (!isPublicIpcChannel(channel)) return Promise.reject(Error('IPC denied'));
    #|      let argsJson;
    #|      try { argsJson = serializeIpcArguments(args); } catch (error) { return Promise.reject(error); }
    #|      const id = nextInvokeId++;
    #|      const entry = { settled: false, channel };
    #|      const promise = new Promise((resolve, reject) => {
    #|        entry.resolve = resolve;
    #|        entry.reject = reject;
    #|      });
    #|      pendingInvokes.set(id, entry);
    #|      ipcOutbox.push([id, channel, argsJson]);
    #|      if (notifyIpcOutbox) notifyIpcOutbox('');
    #|      if (ipcDiag) {
    #|        promise.then(
    #|          value => {
    #|            ipcOutcomes.push([id, entry.channel, true, value === null ? 'null' : typeof value]);
    #|          },
    #|          () => {
    #|            ipcOutcomes.push([id, entry.channel, false, 'error']);
    #|          },
    #|        );
    #|      }
    #|      return promise;
    #|    },
    #|    send(channel, ...args) {
    #|      if (typeof channel !== 'string' || !channel || channel.length > 256)
    #|        throw TypeError('Invalid IPC channel');
    #|      if (channel.startsWith(INTERNAL_IPC_PREFIX)) throw Error('IPC denied');
    #|      let argsJson;
    #|      try {
    #|        argsJson = JSON.stringify([{ channel, args }]);
    #|      } catch {
    #|        throw TypeError('Invalid IPC arguments');
    #|      }
    #|      if (typeof argsJson !== 'string' || argsJson.length > 65536)
    #|        throw TypeError('Invalid IPC arguments');
    #|      const id = nextInvokeId++;
    #|      ipcOutbox.push([id, RENDERER_SEND_CHANNEL, argsJson]);
    #|      if (notifyIpcOutbox) notifyIpcOutbox('');
    #|    },
    #|    sendSync(channel, ...args) {
    #|      if (!isPublicIpcChannel(channel)) throw Error('IPC denied');
    #|      const argsJson = serializeIpcArguments(args);
    #|      if (!sendSyncNative) return undefined;
    #|      const raw = sendSyncNative(JSON.stringify([channel, argsJson]));
    #|      if (raw === undefined || raw === 'undefined') return undefined;
    #|      return JSON.parse(String(raw));
    #|    },
    #|    on(channel, listener) {
    #|      if (typeof listener !== 'function') throw TypeError('Expected listener');
    #|      bucket(channel).push({ listener, once: false });
    #|    },
    #|    once(channel, listener) {
    #|      if (typeof listener !== 'function') throw TypeError('Expected listener');
    #|      bucket(channel).push({ listener, once: true });
    #|    },
    #|    removeListener,
    #|    off: removeListener,
    #|    removeAllListeners(channel) {
    #|      if (channel === undefined) { listeners.clear(); return; }
    #|      listeners.delete(String(channel));
    #|    },
    #|  });
    #|  const electron = Object.freeze({
    #|    contextBridge,
    #|    ipcRenderer,
    #|    webFrame: Object.freeze({}),
    #|    webUtils: Object.freeze({
    #|      getPathForFile(file) { return file && typeof file.path === 'string' ? file.path : ''; },
    #|    }),
    #|  });
    #|  function sandboxRequire(id) {
    #|    if (id !== 'electron') throw Error('Unsupported preload module');
    #|    return electron;
    #|  }
    #|  return Object.freeze({require: sandboxRequire, names: () => keys(apis), get: key => apis[key]});
    #|})(__emoonPreloadArgs, __emoonPreloadPlatform, __emoonPreloadLocationJson)
  let profile = @env.get_env_var("EMOON_STARTUP_PROFILE") == Some("1")
  let preload_vars = "const __emoonPreloadArgs = " +
    args_json +
    ";\nconst __emoonPreloadPlatform = " +
    platform_json +
    ";\nconst __emoonPreloadLocationJson = " +
    preload_location_json +
    ";\nconst __emoonPreloadIpcDiag = " +
    (if ipc_diagnostics_enabled() { "true" } else { "false" }) +
    ";\n"
  // Evaluate a lightweight EventTarget/document/location/navigator bootstrap
  // in Preload rather than the 188KB Crater/React DOM shim.
  perf_trace("preload.dom_bootstrap.start", "")
  let t_dom0 = if profile { @host_ffi.now_ms() } else { 0UL }
  guard win.preload_eval_script(
    preload_dom_bootstrap(),
    "<preload-dom-bootstrap>",
  ) is Ok(_) else { return -5 }
  perf_trace("preload.dom_bootstrap.done", "")
  if profile {
    println("EMOON_PROFILE preload.dom_bootstrap ms=" + (@host_ffi.now_ms() - t_dom0).to_string())
  }
  ignore(win.preload_install_send_sync(fn(req_json) {
    host_send_sync(id.to_int(), req_json)
  }))
  preload_ipc_dirty.set(id, false)
  ignore(win.preload_install_host_function("__emoonIpcOutboxDirty", fn(_unused) {
    preload_ipc_dirty.set(id, true)
    ""
  }))
  perf_trace("preload.setup_eval.start", "")
  let t_setup0 = if profile { @host_ffi.now_ms() } else { 0UL }
  guard win.preload_eval_script(preload_vars, "<preload-vars>") is Ok(_) else { return -5 }
  let setup_src = match preload_setup_js_cache.val {
    Some(cached) => cached
    None => {
      let compacted = @heme_renderer.compact_js_source(setup)
      preload_setup_js_cache.val = Some(compacted)
      compacted
    }
  }
  guard win.preload_eval_script(setup_src, path) is Ok(_) else { return -5 }
  perf_trace("preload.setup_eval.done", "")
  if profile {
    println("EMOON_PROFILE preload.setup_eval ms=" + (@host_ffi.now_ms() - t_setup0).to_string())
  }
  perf_trace("preload.user_eval.start", path)
  let t_user0 = if profile { @host_ffi.now_ms() } else { 0UL }
  for source in scripts {
    let run_code = "Function('require', " +
      Json::Json(source).stringify() +
      ")(__emoonPreload.require)"
    match win.preload_eval_script(run_code, path) {
      Ok(_) => ()
      Err(e) => {
        if @env.get_env_var("EMOON_RENDERER_DIAGNOSTICS") == Some("1") {
          println("emoon: preload script error: " + e)
        }
        return -5
      }
    }
  }
  ignore(win.perform_microtask_checkpoint())
  perf_trace("preload.user_eval.done", path)
  if profile {
    println("EMOON_PROFILE preload.user_eval ms=" + (@host_ffi.now_ms() - t_user0).to_string())
  }
  perf_trace("preload.bridge_expose.start", "")
  let t_bridge0 = if profile { @host_ffi.now_ms() } else { 0UL }
  guard win.preload_eval_json("__emoonPreload.names()", path) is Some(json) else { return -5 }
  let keys = @json.parse(json) catch { _ => return -5 }
  guard keys is Array(names) else { return -5 }
  for name in names {
    guard name is String(key) else { return -5 }
    let expr = "__emoonPreload.get(" + name.stringify() + ")"
    guard rt.expose_in_main_world(id, key, expr) is Ok(_) else { return -5 }
  }
  perf_trace("preload.bridge_expose.done", "exposed=" + names.length().to_string())
  if profile {
    println("EMOON_PROFILE preload.bridge_expose ms=" + (@host_ffi.now_ms() - t_bridge0).to_string())
  }
  if win.has_custom_preload_realm() ||
    @env.get_env_var("EMOON_RENDERER_DIAGNOSTICS") == Some("1") {
    println(
      "emoon: preload_backend id=\{id} backend=\{win.preload_backend_name()} v8_preload_contexts=\{rt.v8_preload_contexts_created()}",
    )
  }
  println("emoon: executed preload id=\{id} exposed=\{names.length()}")
  0
}
