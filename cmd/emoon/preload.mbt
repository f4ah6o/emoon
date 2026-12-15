///|
/// One synchronous preload per fresh window. Only names cross as JSON.
/// The native bridge resolves the actual closures in the preload realm.
fn run_preload(
  rt : @electron_v2.ElectronV2Runtime,
  id : UInt64,
  path : String,
) -> Int32 {
  guard rt.windows.get(id) is Some(win) else { return -1 }
  guard rt.vfs.get_utf8(path) is Some(source) else { return -5 }
  let setup =
    #|const __emoonPreload = (() => {
    #|  'use strict';
    #|  if (typeof process !== 'undefined' || typeof require !== 'undefined' ||
    #|      typeof Buffer !== 'undefined' || typeof __emoonWindowCall !== 'undefined')
    #|    throw Error('Unexpected host globals');
    #|  const apis = Object.create(null);
    #|  const keys = Object.keys;
    #|  const contextBridge = Object.freeze({
    #|    exposeInMainWorld(key, api) {
    #|      if (typeof key !== 'string' || !key || key in apis)
    #|        throw TypeError('Invalid or duplicate bridge key');
    #|      apis[key] = api;
    #|    }
    #|  });
    #|  const electron = Object.freeze({contextBridge, ipcRenderer: Object.freeze({
    #|    invoke() { return Promise.reject(Error('IPC unavailable')); }
    #|  })});
    #|  function sandboxRequire(id) {
    #|    if (id !== 'electron') throw Error('Unsupported preload module');
    #|    return electron;
    #|  }
    #|  return Object.freeze({require: sandboxRequire, names: () => keys(apis), get: key => apis[key]});
    #|})()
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
