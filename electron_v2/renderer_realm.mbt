///|
/// Pluggable JS realm abstraction (`electron_v2`) backed by `f4ah6o/heme`.
///
/// Both Preload and Renderer realms default to Pure MoonBit `heme`
/// (`@heme_renderer.create_heme_renderer_realm`), keeping 0 V8 contexts created
/// and crossing the Preload <-> Renderer `contextBridge` boundary exclusively
/// via explicit JSON serialization and settlement draining.

///|
pub(all) struct RendererRealm {
  backend_name : String
  eval_script : (String, String) -> Result[Unit, String]
  eval_module : (String, String) -> Result[Unit, String]
  register_module : (String, String, String, String) -> Result[Unit, String]
  set_module_resolver : (((String, String) -> (String, String)?)?) -> Unit
  eval_json : (String, String) -> String?
  call_global_str : (String, Array[String]) -> Result[String?, String]
  install_measure : ((String) -> String) -> Bool
  install_host_function : (String, (String) -> String) -> Bool
  drain_microtasks : () -> Result[Unit, String]
  dispose : () -> Unit
}

///|
pub(all) struct RendererBackend {
  name : String
  create_realm : () -> Result[RendererRealm, String]
}

///|
fn create_default_heme_realm() -> Result[RendererRealm, String] {
  match @heme_renderer.create_heme_renderer_realm() {
    Ok(r) =>
      Ok({
        backend_name: r.backend_name,
        eval_script: r.eval_script,
        eval_module: r.eval_module,
        register_module: r.register_module,
        set_module_resolver: r.set_module_resolver,
        eval_json: r.eval_json,
        call_global_str: r.call_global_str,
        install_measure: r.install_measure,
        install_host_function: r.install_host_function,
        drain_microtasks: r.drain_microtasks,
        dispose: r.dispose,
      })
    Err(e) => Err(e)
  }
}

///|
let registered_preload_backend : Ref[RendererBackend?] = { val: None }

///|
let registered_renderer_backend : Ref[RendererBackend?] = { val: None }

///|
let bridge_dirty_windows : Map[UInt64, Bool] = {}

///|
pub fn clear_bridge_dirty(id : UInt64) -> Unit {
  bridge_dirty_windows.remove(id)
}

///|
fn alloc_bridge_token() -> Result[String, String] {
  match @host_ffi.random_hex_16() {
    Some(hex) => Ok("emoon_bt_" + hex)
    None => Err("failed to obtain CSPRNG bridge token")
  }
}

///|
pub fn register_preload_backend(backend : RendererBackend?) -> Unit {
  registered_preload_backend.val = backend
}

///|
pub fn active_preload_backend_name() -> String {
  match registered_preload_backend.val {
    Some(b) => b.name
    None => "heme"
  }
}

///|
pub fn v8_preload_contexts_created_total() -> Int {
  0
}

///|
pub fn register_renderer_backend(backend : RendererBackend?) -> Unit {
  registered_renderer_backend.val = backend
}

///|
pub fn active_renderer_backend_name() -> String {
  match registered_renderer_backend.val {
    Some(b) => b.name
    None => "heme"
  }
}

///|
pub fn v8_renderer_contexts_created_total() -> Int {
  0
}

///|
pub fn ManagedWindow::preload_backend_name(self : ManagedWindow) -> String {
  match self.preload_realm {
    Some(r) => r.backend_name
    None => "heme"
  }
}

///|
pub fn ManagedWindow::has_custom_preload_realm(self : ManagedWindow) -> Bool {
  self.preload_realm is Some(_)
}

///|
pub fn ManagedWindow::preload_eval_script(
  self : ManagedWindow,
  source : String,
  filename : String,
) -> Result[Unit, String] {
  match self.preload_realm {
    Some(r) => (r.eval_script)(source, filename)
    None => Err("preload realm disposed")
  }
}

///|
pub fn ManagedWindow::preload_eval_json(
  self : ManagedWindow,
  source : String,
  filename : String,
) -> String? {
  match self.preload_realm {
    Some(r) => (r.eval_json)(source, filename)
    None => None
  }
}

///|
pub fn ManagedWindow::preload_call_global_str(
  self : ManagedWindow,
  name : String,
  args : Array[String],
) -> Result[String?, String] {
  match self.preload_realm {
    Some(r) => (r.call_global_str)(name, args)
    None => Err("preload realm disposed")
  }
}

///|
pub fn ManagedWindow::preload_install_send_sync(
  self : ManagedWindow,
  handler : (String) -> String,
) -> Bool {
  self.preload_install_host_function("__emoonSendSync", handler)
}

///|
pub fn ManagedWindow::preload_install_host_function(
  self : ManagedWindow,
  name : String,
  handler : (String) -> String,
) -> Bool {
  match self.preload_realm {
    Some(r) => (r.install_host_function)(name, handler)
    None => false
  }
}

///|
pub fn ManagedWindow::renderer_install_host_function(
  self : ManagedWindow,
  name : String,
  handler : (String) -> String,
) -> Bool {
  match self.renderer_realm {
    Some(r) => (r.install_host_function)(name, handler)
    None => false
  }
}

///|
pub fn ManagedWindow::preload_drain_microtasks(
  self : ManagedWindow,
) -> Result[Unit, String] {
  match self.preload_realm {
    Some(r) => (r.drain_microtasks)()
    None => Ok(())
  }
}

///|
pub fn ManagedWindow::renderer_backend_name(self : ManagedWindow) -> String {
  match self.renderer_realm {
    Some(r) => r.backend_name
    None => "heme"
  }
}

///|
pub fn ManagedWindow::has_custom_renderer_realm(self : ManagedWindow) -> Bool {
  self.renderer_realm is Some(_)
}

///|
pub fn ManagedWindow::renderer_eval_script(
  self : ManagedWindow,
  source : String,
  filename : String,
) -> Result[Unit, String] {
  match self.renderer_realm {
    Some(r) => (r.eval_script)(source, filename)
    None => Err("renderer realm disposed")
  }
}

///|
pub fn ManagedWindow::renderer_eval_module(
  self : ManagedWindow,
  source : String,
  specifier : String,
) -> Result[Unit, String] {
  match self.renderer_realm {
    Some(r) => (r.eval_module)(source, specifier)
    None => Err("renderer realm disposed")
  }
}

///|
pub fn ManagedWindow::renderer_register_module(
  self : ManagedWindow,
  parent : String,
  specifier : String,
  url : String,
  source : String,
) -> Result[Unit, String] {
  match self.renderer_realm {
    Some(r) => (r.register_module)(parent, specifier, url, source)
    None => Err("renderer realm disposed")
  }
}

///|
pub fn ManagedWindow::renderer_set_module_resolver(
  self : ManagedWindow,
  resolver : (((String, String) -> (String, String)?)?),
) -> Unit {
  match self.renderer_realm {
    Some(r) => (r.set_module_resolver)(resolver)
    None => ()
  }
}

///|
pub fn ManagedWindow::renderer_eval_json(
  self : ManagedWindow,
  source : String,
  filename : String,
) -> String? {
  match self.renderer_realm {
    Some(r) => (r.eval_json)(source, filename)
    None => None
  }
}

///|
pub fn ManagedWindow::renderer_call_global_str(
  self : ManagedWindow,
  name : String,
  args : Array[String],
) -> Result[String?, String] {
  match self.renderer_realm {
    Some(r) => (r.call_global_str)(name, args)
    None => Err("renderer realm disposed")
  }
}

///|
pub fn ManagedWindow::renderer_install_measure(
  self : ManagedWindow,
  handler : (String) -> String,
) -> Bool {
  match self.renderer_realm {
    Some(r) => (r.install_measure)(handler)
    None => false
  }
}

///|
/// Drain microtasks in the preload realm and, when a RendererRealm is active,
/// flush explicit serialized contextBridge settlements/callbacks and drain
/// Renderer microtasks in lockstep.
pub fn ManagedWindow::perform_microtask_checkpoint(
  self : ManagedWindow,
) -> Result[Unit, String] {
  let preload_res = self.preload_drain_microtasks()
  match self.renderer_realm {
    Some(realm) => {
      ignore(self.flush_bridge_settlements())
      match (realm.drain_microtasks)() {
        Ok(_) => preload_res
        Err(e) => Err(e)
      }
    }
    None => preload_res
  }
}

///|
fn preload_serialized_bridge_js() -> String {
  let s =
    #|(() => {
  #|  if (globalThis.__emoonHemeBridge) return true;
  #|  const fns = new Map();
  #|  const cbWrappers = new Map();
  #|  const MAX_BRIDGE_CALLBACKS = 4096;
  #|  let nextFnId = 1;
  #|  let nextCallId = 1;
  #|  const settlements = [];
  #|  const cbOutbox = [];
  #|  const notifyDirty = typeof globalThis.__emoonBridgeNotifyDirty === 'function'
  #|    ? globalThis.__emoonBridgeNotifyDirty : null;
  #|  delete globalThis.__emoonBridgeNotifyDirty;
  #|  function serializeValue(val, seen, depth) {
  #|    if (val === undefined) return { t: 'undef' };
  #|    if (val === null) return { t: 'null' };
  #|    const ty = typeof val;
  #|    if (ty === 'boolean' || ty === 'string') return { t: 'prim', v: val };
  #|    if (ty === 'number') {
  #|      if (Number.isNaN(val)) return { t: 'num', s: 'NaN' };
  #|      if (val === Infinity) return { t: 'num', s: 'Infinity' };
  #|      if (val === -Infinity) return { t: 'num', s: '-Infinity' };
  #|      return { t: 'prim', v: val };
  #|    }
  #|    if (ty === 'function') {
  #|      const id = nextFnId++;
  #|      fns.set(id, val);
  #|      return { t: 'fn', id };
  #|    }
  #|    if (ty === 'object') {
  #|      if (depth > 16 || seen.has(val)) return { t: 'null' };
  #|      seen.add(val);
  #|      try {
  #|        if (Array.isArray(val)) {
  #|          const items = [];
  #|          for (let i = 0; i < val.length; i++) {
  #|            items.push(serializeValue(val[i], seen, depth + 1));
  #|          }
  #|          return { t: 'arr', items };
  #|        }
  #|        const entries = [];
  #|        for (const k of Object.keys(val)) {
  #|          entries.push([k, serializeValue(val[k], seen, depth + 1)]);
  #|        }
  #|        return { t: 'obj', entries };
  #|      } finally {
  #|        seen.delete(val);
  #|      }
  #|    }
  #|    return { t: 'undef' };
  #|  }
  #|  function hydrateArg(desc) {
  #|    if (!desc || typeof desc !== 'object') return desc;
  #|    if (desc.t === 'undef') return undefined;
  #|    if (desc.t === 'null') return null;
  #|    if (desc.t === 'prim') return desc.v;
  #|    if (desc.t === 'num') {
  #|      if (desc.s === 'NaN') return NaN;
  #|      if (desc.s === 'Infinity') return Infinity;
  #|      if (desc.s === '-Infinity') return -Infinity;
  #|      return 0;
  #|    }
  #|    if (desc.t === 'cb') {
  #|      const cbId = Number(desc.id);
  #|      let wrapper = cbWrappers.get(cbId);
  #|      if (!wrapper) {
  #|        if (cbWrappers.size >= MAX_BRIDGE_CALLBACKS) {
  #|          const oldest = cbWrappers.keys().next().value;
  #|          cbWrappers.delete(oldest);
  #|        }
  #|        wrapper = function (...cbArgs) {
  #|          const packed = cbArgs.map(a => serializeValue(a, new Set(), 0));
  #|          cbOutbox.push([cbId, packed]);
  #|          if (notifyDirty) notifyDirty('');
  #|        };
  #|        cbWrappers.set(cbId, wrapper);
  #|      }
  #|      return wrapper;
  #|    }
  #|    if (desc.t === 'arr') return (desc.items || []).map(hydrateArg);
  #|    if (desc.t === 'obj') {
  #|      const out = {};
  #|      for (const pair of (desc.entries || [])) {
  #|        out[pair[0]] = hydrateArg(pair[1]);
  #|      }
  #|      return out;
  #|    }
  #|    return undefined;
  #|  }
  #|  globalThis.__emoonHemeBridge = Object.freeze({
  #|    register(apiKey, value) {
  #|      return serializeValue(value, new Set(), 0);
  #|    },
  #|    invoke(fnId, argsJson) {
  #|      const fn = fns.get(Number(fnId));
  #|      if (typeof fn !== 'function') {
  #|        return { t: 'err', name: 'Error', message: 'contextBridge handle revoked' };
  #|      }
  #|      let rawArgs = [];
  #|      try {
  #|        const parsed = JSON.parse(String(argsJson));
  #|        if (Array.isArray(parsed)) rawArgs = parsed.map(hydrateArg);
  #|      } catch (e) {
  #|        return { t: 'err', name: 'TypeError', message: String(e && e.message || e) };
  #|      }
  #|      try {
  #|        const res = fn(...rawArgs);
  #|        if (res !== null && (typeof res === 'object' || typeof res === 'function') && typeof res.then === 'function') {
  #|          const callId = nextCallId++;
  #|          res.then(
  #|            v => {
  #|              settlements.push([callId, true, serializeValue(v, new Set(), 0)]);
  #|              if (notifyDirty) notifyDirty('');
  #|            },
  #|            e => {
  #|              const name = e && typeof e.name === 'string' ? e.name : 'Error';
  #|              const message = e && e.message !== undefined ? String(e.message) : String(e);
  #|              settlements.push([callId, false, { name, message }]);
  #|              if (notifyDirty) notifyDirty('');
  #|            }
  #|          );
  #|          return { t: 'promise', id: callId };
  #|        }
  #|        return { t: 'ok', v: serializeValue(res, new Set(), 0) };
  #|      } catch (e) {
  #|        const name = e && typeof e.name === 'string' ? e.name : 'Error';
  #|        const message = e && e.message !== undefined ? String(e.message) : String(e);
  #|        return { t: 'err', name, message };
  #|      }
  #|    },
  #|    takeSettlements() {
  #|      if (settlements.length === 0) return [];
  #|      return settlements.splice(0, settlements.length);
  #|    },
  #|    takeCallbacks() {
  #|      if (cbOutbox.length === 0) return [];
  #|      return cbOutbox.splice(0, cbOutbox.length);
  #|    },
  #|  });
  #|  globalThis.__emoonBridgeInvokeStr = (fnId, argsJson) =>
  #|    JSON.stringify(globalThis.__emoonHemeBridge.invoke(fnId, argsJson));
  #|  globalThis.__emoonBridgeTakeSettlementsStr = () => {
  #|    if (settlements.length === 0) return '[]';
  #|    return JSON.stringify(settlements.splice(0, settlements.length));
  #|  };
  #|  globalThis.__emoonBridgeTakeCallbacksStr = () => {
  #|    if (cbOutbox.length === 0) return '[]';
  #|    return JSON.stringify(cbOutbox.splice(0, cbOutbox.length));
  #|  };
  #|  return true;
  #|})()
  s
}

///|
fn renderer_serialized_bridge_factory_js() -> String {
  let body =
    #|globalThis.__emoonInstallRendererBridge = (expectedToken) => {
    #|  if (globalThis.__emoonHemeRendererBridge) return true;
    #|  const rawCall = globalThis.__emoonBridgeCall;
    #|  delete globalThis.__emoonBridgeCall;
    #|  if (typeof rawCall !== 'function') throw Error('Missing __emoonBridgeCall host hook');
    #|  const pending = new Map();
    #|  const callbacks = new Map();
    #|  const cbToId = typeof WeakMap === 'function' ? new WeakMap() : new Map();
    #|  const MAX_BRIDGE_CALLBACKS = 4096;
    #|  let nextCbId = 1;
    #|  function makeError(info) {
    #|    const name = info && typeof info.name === 'string' ? info.name : 'Error';
    #|    const msg = info && info.message !== undefined ? String(info.message) : '';
    #|    const ctor = name === 'TypeError' ? TypeError
    #|      : name === 'RangeError' ? RangeError
    #|      : name === 'ReferenceError' ? ReferenceError
    #|      : name === 'SyntaxError' ? SyntaxError
    #|      : name === 'URIError' ? URIError
    #|      : Error;
    #|    const err = new ctor(msg);
    #|    if (ctor === Error && name && name !== 'Error') err.name = name;
    #|    return err;
    #|  }
    #|  function serializeArg(val, seen, depth) {
    #|    if (val === undefined) return { t: 'undef' };
    #|    if (val === null) return { t: 'null' };
    #|    const ty = typeof val;
    #|    if (ty === 'boolean' || ty === 'string') return { t: 'prim', v: val };
    #|    if (ty === 'number') {
    #|      if (Number.isNaN(val)) return { t: 'num', s: 'NaN' };
    #|      if (val === Infinity) return { t: 'num', s: 'Infinity' };
    #|      if (val === -Infinity) return { t: 'num', s: '-Infinity' };
    #|      return { t: 'prim', v: val };
    #|    }
    #|    if (ty === 'function') {
    #|      let id = cbToId.get(val);
    #|      if (id === undefined || !callbacks.has(id)) {
    #|        if (callbacks.size >= MAX_BRIDGE_CALLBACKS) {
    #|          const oldestId = callbacks.keys().next().value;
    #|          const oldestFn = callbacks.get(oldestId);
    #|          callbacks.delete(oldestId);
    #|          if (oldestFn !== undefined) cbToId.delete(oldestFn);
    #|        }
    #|        id = nextCbId++;
    #|        cbToId.set(val, id);
    #|        callbacks.set(id, val);
    #|      }
    #|      return { t: 'cb', id };
    #|    }
    #|    if (ty === 'object') {
    #|      if (depth > 16 || seen.has(val)) return { t: 'null' };
    #|      seen.add(val);
    #|      try {
    #|        if (Array.isArray(val)) {
    #|          const items = [];
    #|          for (let i = 0; i < val.length; i++) {
    #|            items.push(serializeArg(val[i], seen, depth + 1));
    #|          }
    #|          return { t: 'arr', items };
    #|        }
    #|        const entries = [];
    #|        for (const k of Object.keys(val)) {
    #|          entries.push([k, serializeArg(val[k], seen, depth + 1)]);
    #|        }
    #|        return { t: 'obj', entries };
    #|      } finally {
    #|        seen.delete(val);
    #|      }
    #|    }
    #|    return { t: 'undef' };
    #|  }
    #|  function hydrate(desc) {
    #|    if (!desc || typeof desc !== 'object') return undefined;
    #|    if (desc.t === 'undef') return undefined;
    #|    if (desc.t === 'null') return null;
    #|    if (desc.t === 'prim') return desc.v;
    #|    if (desc.t === 'num') {
    #|      if (desc.s === 'NaN') return NaN;
    #|      if (desc.s === 'Infinity') return Infinity;
    #|      if (desc.s === '-Infinity') return -Infinity;
    #|      return 0;
    #|    }
    #|    if (desc.t === 'fn') {
    #|      const fnId = Number(desc.id);
    #|      const fn = function (...args) {
    #|        const packed = args.map(a => serializeArg(a, new Set(), 0));
    #|        const respText = rawCall(JSON.stringify([fnId, JSON.stringify(packed)]));
    #|        const resp = JSON.parse(String(respText || '{"t":"err","name":"Error","message":"Bridge call failed"}'));
    #|        if (resp.t === 'ok') return hydrate(resp.v);
    #|        if (resp.t === 'err') throw makeError(resp);
    #|        if (resp.t === 'promise') {
    #|          return new Promise((resolve, reject) => {
    #|            pending.set(Number(resp.id), { resolve, reject });
    #|          });
    #|        }
    #|        return undefined;
    #|      };
    #|      return Object.freeze(fn);
    #|    }
    #|    if (desc.t === 'arr') {
    #|      const arr = (desc.items || []).map(hydrate);
    #|      return Object.freeze(arr);
    #|    }
    #|    if (desc.t === 'obj') {
    #|      const obj = {};
    #|      for (const pair of (desc.entries || [])) {
    #|        obj[pair[0]] = hydrate(pair[1]);
    #|      }
    #|      return Object.freeze(obj);
    #|    }
    #|    return undefined;
    #|  }
    #|  Object.defineProperty(globalThis, '__emoonHemeRendererBridge', {
    #|    value: Object.freeze({
    #|      install(tok, apiKey, desc) {
    #|        if (tok !== expectedToken) throw new TypeError('Forbidden');
    #|        const value = hydrate(desc);
    #|        Object.defineProperty(globalThis, String(apiKey), {
    #|          value,
    #|          writable: false,
    #|          enumerable: true,
    #|          configurable: false,
    #|        });
    #|        return true;
    #|      },
    #|      settle(tok, callId, ok, payload) {
    #|        if (tok !== expectedToken) throw new TypeError('Forbidden');
    #|        const entry = pending.get(Number(callId));
    #|        if (!entry) return false;
    #|        pending.delete(Number(callId));
    #|        if (ok) entry.resolve(hydrate(payload));
    #|        else entry.reject(makeError(payload));
    #|        return true;
    #|      },
    #|      invokeCallback(tok, cbId, argsDescs) {
    #|        if (tok !== expectedToken) throw new TypeError('Forbidden');
    #|        const cb = callbacks.get(Number(cbId));
    #|        if (typeof cb !== 'function') return false;
    #|        const args = Array.isArray(argsDescs) ? argsDescs.map(hydrate) : [];
    #|        cb(...args);
    #|        return true;
    #|      },
    #|    }),
    #|    writable: false,
    #|    enumerable: false,
    #|    configurable: false,
    #|  });
    #|  Object.defineProperty(globalThis, '__emoonRendererBridgeSettleBatch', {
    #|    value(tok, batchJson) {
    #|      if (tok !== expectedToken) throw new TypeError('Forbidden');
    #|      const items = JSON.parse(String(batchJson));
    #|      for (const item of items) {
    #|        const entry = pending.get(Number(item[0]));
    #|        if (!entry) continue;
    #|        pending.delete(Number(item[0]));
    #|        if (item[1]) entry.resolve(hydrate(item[2]));
    #|        else entry.reject(makeError(item[2]));
    #|      }
    #|      return '1';
    #|    },
    #|    writable: false,
    #|    enumerable: false,
    #|    configurable: false,
    #|  });
    #|  Object.defineProperty(globalThis, '__emoonRendererBridgeInvokeCbBatch', {
    #|    value(tok, batchJson) {
    #|      if (tok !== expectedToken) throw new TypeError('Forbidden');
    #|      const items = JSON.parse(String(batchJson));
    #|      for (const item of items) {
    #|        const cb = callbacks.get(Number(item[0]));
    #|        if (typeof cb !== 'function') continue;
    #|        const args = Array.isArray(item[1]) ? item[1].map(hydrate) : [];
    #|        cb(...args);
    #|      }
    #|      return '1';
    #|    },
    #|    writable: false,
    #|    enumerable: false,
    #|    configurable: false,
    #|  });
    #|  return true;
    #|};
  body
}

///|
fn ManagedWindow::ensure_serialized_bridge(
  self : ManagedWindow,
) -> Result[Unit, String] {
  guard self.renderer_realm is Some(realm) else {
    return Err("no custom renderer realm active")
  }
  if self.bridge_installed {
    return Ok(())
  }
  if self.preload_realm is Some(_) {
    let win_id = self.id
    bridge_dirty_windows.set(win_id, false)
    ignore(self.preload_install_host_function("__emoonBridgeNotifyDirty", fn(_unused) {
      bridge_dirty_windows.set(win_id, true)
      ""
    }))
  }
  match self.preload_eval_script(preload_serialized_bridge_js(), "<bridge-preload>") {
    Ok(_) => ()
    Err(e) => return Err("bridge preload install failed: " + e)
  }
  let installed = (realm.install_host_function)(
    "__emoonBridgeCall",
    fn(req_json) {
      let parsed = try {
        @json.parse(req_json)
      } catch {
        _ => return "{\"t\":\"err\",\"name\":\"TypeError\",\"message\":\"Invalid bridge request\"}"
      }
      match parsed {
        Array([Number(fn_id, ..), String(args_json)]) => {
          let resp = match self.preload_call_global_str(
            "__emoonBridgeInvokeStr",
            [fn_id.to_int().to_string(), args_json],
          ) {
            Ok(Some(s)) => s
            _ => "{\"t\":\"err\",\"name\":\"Error\",\"message\":\"Preload bridge invoke failed\"}"
          }
          ignore(self.preload_drain_microtasks())
          resp
        }
        _ => "{\"t\":\"err\",\"name\":\"TypeError\",\"message\":\"Malformed bridge call\"}"
      }
    },
  )
  if !installed {
    return Err("failed to install __emoonBridgeCall host hook")
  }
  let token = match alloc_bridge_token() {
    Ok(t) => t
    Err(e) => return Err(e)
  }
  match (realm.eval_script)(renderer_serialized_bridge_factory_js(), "<bridge-renderer-factory>") {
    Ok(_) => ()
    Err(e) => return Err("bridge renderer factory failed: " + e)
  }
  let init_script = "(() => { const f = globalThis.__emoonInstallRendererBridge; delete globalThis.__emoonInstallRendererBridge; return f(" +
    Json::string(token).stringify() +
    "); })()"
  match (realm.eval_script)(init_script, "<bridge-renderer-init>") {
    Ok(_) => {
      self.bridge_token = token
      self.bridge_installed = true
      Ok(())
    }
    Err(e) => Err("bridge renderer install failed: " + e)
  }
}

///|
pub fn ManagedWindow::expose_serialized_bridge(
  self : ManagedWindow,
  api_key : String,
  preload_expr : String,
) -> Result[Unit, String] {
  guard self.renderer_realm is Some(realm) else {
    return Err("no custom renderer realm active")
  }
  match self.ensure_serialized_bridge() {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  let reg_script = "__emoonHemeBridge.register(" +
    Json::string(api_key).stringify() +
    "," +
    preload_expr +
    ")"
  let desc_json = match self.preload_eval_json(reg_script, "<bridge-register>") {
    Some(s) => s
    None => return Err("failed to serialize contextBridge descriptor for " + api_key)
  }
  let install_script = "__emoonHemeRendererBridge.install(" +
    Json::string(self.bridge_token).stringify() +
    "," +
    Json::string(api_key).stringify() +
    "," +
    desc_json +
    ")"
  (realm.eval_script)(install_script, "<bridge-expose>")
}

///|
/// Drain pending Promise settlements and callback invocations queued on the
/// Preload side of the explicit serialized contextBridge into the Renderer
/// realm, looping until quiescent (bounded to 16 rounds).
pub fn ManagedWindow::flush_bridge_settlements(self : ManagedWindow) -> Bool {
  guard self.renderer_realm is Some(realm) && self.bridge_installed && !self.flushing_bridge else {
    return false
  }
  if self.preload_realm is Some(_) {
    if bridge_dirty_windows.get(self.id) != Some(true) {
      return false
    }
    bridge_dirty_windows.set(self.id, false)
  }
  self.flushing_bridge = true
  let mut any_work = false
  let mut round = 0
  while round < 16 {
    round = round + 1
    let mut round_work = false
    match self.preload_call_global_str("__emoonBridgeTakeSettlementsStr", []) {
      Ok(Some(json)) if json != "[]" => {
        round_work = true
        any_work = true
        ignore(self.renderer_call_global_str(
          "__emoonRendererBridgeSettleBatch",
          [self.bridge_token, json],
        ))
      }
      _ => ()
    }
    match self.preload_call_global_str("__emoonBridgeTakeCallbacksStr", []) {
      Ok(Some(json)) if json != "[]" => {
        round_work = true
        any_work = true
        ignore(self.renderer_call_global_str(
          "__emoonRendererBridgeInvokeCbBatch",
          [self.bridge_token, json],
        ))
      }
      _ => ()
    }
    if !round_work {
      break
    }
    ignore((realm.drain_microtasks)())
    ignore(self.preload_drain_microtasks())
  }
  self.flushing_bridge = false
  any_work
}
