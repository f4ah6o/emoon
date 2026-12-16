///|
/// One synchronous preload per fresh window. Only names cross as JSON.
/// The native bridge resolves the actual closures in the preload realm.
fn run_preload(
  rt : @electron_v2.ElectronV2Runtime,
  id : UInt64,
  path : String,
  additional_arguments : Array[String],
  platform : String,
) -> Int32 {
  guard rt.windows.get(id) is Some(win) else { return -1 }
  guard rt.read_resource_utf8(path) is Some(source) else { return -5 }
  let args_json = Json::array(
    additional_arguments.map(arg => Json::string(arg)),
  ).stringify()
  let platform_json = Json::string(platform).stringify()
  let setup = "const __emoonPreloadArgs = " +
    args_json +
    ";\nconst __emoonPreloadPlatform = " +
    platform_json +
    ";\n" +
    #|const __emoonPreload = ((preloadArgs, preloadPlatform) => {
    #|  'use strict';
    #|  if (typeof require !== 'undefined' ||
    #|      typeof Buffer !== 'undefined' || typeof __emoonWindowCall !== 'undefined')
    #|    throw Error('Unexpected host globals');
    #|  globalThis.process = Object.freeze({
    #|    argv: Object.freeze(['emoon', ...preloadArgs]),
    #|    platform: String(preloadPlatform),
    #|    env: Object.freeze({}),
    #|    versions: Object.freeze({}),
    #|    cwd: () => '/',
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
    #|    ipcNotifyOutcomes.push([Number(sendId), String(channel), delivered, errors]);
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
    #|  const ipcOutbox = [];
    #|  const ipcOutcomes = [];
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
    #|    const entry = pendingInvokes.get(Number(id));
    #|    if (!entry || entry.settled) return false;
    #|    entry.settled = true;
    #|    if (!success) {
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
    #|      if (typeof channel !== 'string' || !channel || channel.length > 256)
    #|        return Promise.reject(Error('IPC denied'));
    #|      let argsJson;
    #|      try { argsJson = JSON.stringify(args); } catch (error) { return Promise.reject(error); }
    #|      if (typeof argsJson !== 'string' || argsJson.length > 65536)
    #|        return Promise.reject(Error('IPC denied'));
    #|      const id = nextInvokeId++;
    #|      const entry = { settled: false, channel };
    #|      const promise = new Promise((resolve, reject) => {
    #|        entry.resolve = resolve;
    #|        entry.reject = reject;
    #|      });
    #|      pendingInvokes.set(id, entry);
    #|      ipcOutbox.push([id, channel, argsJson]);
    #|      promise.then(
    #|        value => {
    #|          ipcOutcomes.push([id, entry.channel, true, value === null ? 'null' : typeof value]);
    #|          pendingInvokes.delete(id);
    #|        },
    #|        () => {
    #|          ipcOutcomes.push([id, entry.channel, false, 'error']);
    #|          pendingInvokes.delete(id);
    #|        },
    #|      );
    #|      return promise;
    #|    },
    #|    send() { throw Error('IPC unavailable'); },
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
    #|})(__emoonPreloadArgs, __emoonPreloadPlatform)
  // Compile CommonJS separately in the bare V8 realm.
  guard win.preload_ctx.eval_script(setup, path) is Ok(_) else { return -5 }
  let code = "Function('require', " +
    Json::Json(source).stringify() +
    ")(__emoonPreload.require); __emoonPreload.names()"
  guard win.preload_ctx.eval_json(code, path) is Some(json) else { return -5 }
  let keys = @json.parse(json) catch { _ => return -5 }
  guard keys is Array(names) else { return -5 }
  for name in names {
    guard name is String(key) else { return -5 }
    let expr = "__emoonPreload.get(" + name.stringify() + ")"
    guard rt.expose_in_main_world(id, key, expr) is Ok(_) else { return -5 }
  }
  println("emoon: executed preload id=\{id} exposed=\{names.length()}")
  0
}
