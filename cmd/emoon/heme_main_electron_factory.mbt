///|
/// Electron virtual module factory wrapper for the `f4ah6o/heme` Main realm.
let prepared_electron_factory_cache : Ref[(String, String)?] = { val: None }

///|
let ws_owner_bundle_cache : Ref[String?] = { val: None }

///|
let electron_net_nav_cache : Ref[String?] = { val: None }

///|
let nav_webrequest_start_marker : String = "/* emoon-nav-webrequest-start */"

///|
let nav_webrequest_end_marker : String = "/* emoon-nav-webrequest-end */"

///|
fn heme_electron_net_nav_js() -> String {
  match electron_net_nav_cache.val {
    Some(cached) => cached
    None => {
      let raw = @electron_v2.electron_virtual_module_js()
      let extracted = match
        (raw.find(nav_webrequest_start_marker), raw.find(nav_webrequest_end_marker)) {
        (Some(start_idx), Some(end_idx)) if end_idx >
          start_idx + nav_webrequest_start_marker.length() =>
          raw[start_idx + nav_webrequest_start_marker.length():end_idx].to_owned()
        _ => ""
      }
      let compacted = @heme_renderer.compact_js_source(extracted)
      electron_net_nav_cache.val = Some(compacted)
      compacted
    }
  }
}

///|
fn heme_ws_owner_bundle_js() -> String {
  match ws_owner_bundle_cache.val {
    Some(cached) => cached
    None => {
      let wire = @electron_v2.ws_wire_js()
      let import_prefix = "import http from 'node:http';\nimport crypto from 'node:crypto';\n"
      let wire_body = if wire.has_prefix(import_prefix) {
        wire[import_prefix.length():].to_owned()
      } else {
        wire
      }
      let compacted = @heme_renderer.compact_js_source(
        wire_body + "\n" + @electron_v2.ws_owner_js(),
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
  let core_without_ws = without_wire.replace_all(old=ws_owner, new=lazy_ws_stub)
  let lazy_nav_stub =
    #|  let __emoonNavWebReq = null;
    #|  function __emoonLoadNavWebReq() {
    #|    if (__emoonNavWebReq) return __emoonNavWebReq;
    #|    const loader = globalThis.__emoonGetElectronNetNavJs;
    #|    if (typeof loader !== 'function') throw Error('Electron navigation/webRequest helper unavailable');
    #|    __emoonNavWebReq = new Function(
    #|      'protocolHandlers', 'ipcDiagnostics', 'navigationError', 'emoonSocketCommand',
    #|      loader('') + '\nreturn { handleRendererResourceRequest, collectNavigationBundle, registerBeforeSendHeaders, emoonBeforeSendHeaders };'
    #|    )(protocolHandlers, ipcDiagnostics, navigationError, emoonSocketCommand);
    #|    return __emoonNavWebReq;
    #|  }
    #|  function handleRendererResourceRequest(input, job, windowId, wcId) {
    #|    return __emoonLoadNavWebReq().handleRendererResourceRequest(input, job, windowId, wcId);
    #|  }
    #|  function collectNavigationBundle(target) {
    #|    return __emoonLoadNavWebReq().collectNavigationBundle(target);
    #|  }
    #|  function registerBeforeSendHeaders(filter, listener) {
    #|    return __emoonLoadNavWebReq().registerBeforeSendHeaders(filter, listener);
    #|  }
    #|  function emoonBeforeSendHeaders(details) {
    #|    return __emoonLoadNavWebReq().emoonBeforeSendHeaders(details);
    #|  }
  let core_raw = match
    (
      core_without_ws.find(nav_webrequest_start_marker),
      core_without_ws.find(nav_webrequest_end_marker),
    ) {
    (Some(start_idx), Some(end_idx)) if end_idx > start_idx =>
      core_without_ws[:start_idx].to_owned() +
      lazy_nav_stub +
      core_without_ws[end_idx + nav_webrequest_end_marker.length():].to_owned()
    _ => core_without_ws
  }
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
