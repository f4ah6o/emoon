///|
/// Electron virtual module factory wrapper for the `f4ah6o/heme` Main realm.
let prepared_electron_factory_cache : Ref[(String, String)?] = { val: None }

///|
let ws_owner_bundle_cache : Ref[String?] = { val: None }

///|
fn heme_ws_owner_bundle_js() -> String {
  match ws_owner_bundle_cache.val {
    Some(cached) => cached
    None => {
      let compacted = @heme_renderer.compact_js_source(
        @electron_v2.ws_wire_js() + "\n" + @electron_v2.ws_owner_js(),
      )
      ws_owner_bundle_cache.val = Some(compacted)
      compacted
    }
  }
}

///|
fn prepare_electron_factory_js(raw : String) -> String {
  match prepared_electron_factory_cache.val {
    Some((cached_raw, cached_out)) if cached_raw == raw => return cached_out
    _ => ()
  }
  let ws_wire = @electron_v2.ws_wire_js()
  let ws_owner = @electron_v2.ws_owner_js()
  let lazy_ws_stub =
    #|  let __emoonWsLazy = null;
    #|  function __emoonLoadWsOwner() {
    #|    if (__emoonWsLazy) return __emoonWsLazy;
    #|    const loader = globalThis.__emoonGetWsOwnerJs;
    #|    if (typeof loader !== 'function') throw Error('WebSocket owner unavailable');
    #|    __emoonWsLazy = new Function(
    #|      'http', 'crypto', 'EventEmitter', 'emoonBeforeSendHeaders',
    #|      loader('') + '\nreturn { command: emoonSocketCommand, drop: emoonDropSockets };'
    #|    )(http, crypto, EventEmitter, emoonBeforeSendHeaders);
    #|    return __emoonWsLazy;
    #|  }
    #|  async function emoonSocketCommand(command, windowId, nativeDocument, webContentsId, origin) {
    #|    return await __emoonLoadWsOwner().command(command, windowId, nativeDocument, webContentsId, origin);
    #|  }
    #|  function emoonDropSockets(windowId) {
    #|    if (__emoonWsLazy) __emoonWsLazy.drop(windowId);
    #|  }
  let without_wire = if raw.has_prefix(ws_wire + "\n") {
    raw[ws_wire.length() + 1:].to_owned()
  } else {
    raw
  }
  let core_raw = without_wire.replace_all(old=ws_owner, new=lazy_ws_stub)
  let buf = StringBuilder::new(size_hint=core_raw.length() + 256)
  buf.write_string(
    "globalThis.__emoonCreateElectronModule = function(http, crypto, execFile, EventEmitter, Readable, homedir, tmpdir, dirname, isAbsolute, join, resolve, fileURLToPath, pathToFileURL) {\n",
  )
  for line_view in core_raw.split("\n") {
    let trimmed = line_view.trim()
    if trimmed.has_prefix("import ") {
      continue
    }
    if line_view.contains("export function createElectronModule") {
      buf.write_string(
        line_view.to_owned().replace_all(
          old="export function createElectronModule",
          new="function createElectronModule",
        ),
      )
    } else {
      buf.write_string(line_view.to_owned())
    }
    buf.write_string("\n")
  }
  buf.write_string("return createElectronModule;\n};\n")
  let out = @heme_renderer.compact_js_source(buf.to_string())
  prepared_electron_factory_cache.val = Some((raw, out))
  out
}
