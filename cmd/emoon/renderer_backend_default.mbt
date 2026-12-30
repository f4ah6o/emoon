///|
/// Default build-time backend registration & Main process transport hooks.
/// Keeps the existing libnode/V8 Main, Preload, and Renderer backends active
/// by default. Overridden in isolated `heme` builds by `scripts/build_emoon_heme.mjs`.

///|
priv struct HostMainTransport {
  current_document : () -> UInt64
  stage_invoke : (UInt64, String, String) -> UInt64
  stage_live_invoke : (Int, UInt64, String, String) -> UInt64
  post_window_close : (UInt64) -> Bool
  post_menu_quit : (UInt64) -> Int
}

///|
let active_host_main_transport : Ref[HostMainTransport?] = { val: None }

///|
fn host_current_document() -> UInt64 {
  match active_host_main_transport.val {
    Some(t) => (t.current_document)()
    None => @libnode_ffi.current_document()
  }
}

///|
fn host_stage_invoke(
  document : UInt64,
  channel : String,
  args : String,
) -> UInt64 {
  match active_host_main_transport.val {
    Some(t) => (t.stage_invoke)(document, channel, args)
    None => @libnode_ffi.stage_invoke(document, channel, args)
  }
}

///|
fn host_stage_live_invoke(
  window : Int,
  document : UInt64,
  channel : String,
  args : String,
) -> UInt64 {
  match active_host_main_transport.val {
    Some(t) => (t.stage_live_invoke)(window, document, channel, args)
    None => @libnode_ffi.stage_live_invoke(window, document, channel, args)
  }
}

///|
fn host_post_window_close(id : UInt64) -> Bool {
  match active_host_main_transport.val {
    Some(t) => (t.post_window_close)(id)
    None => @libnode_ffi.post_window_close(id)
  }
}

///|
fn host_post_menu_quit(id : UInt64) -> Int {
  match active_host_main_transport.val {
    Some(t) => (t.post_menu_quit)(id)
    None => @libnode_ffi.post_menu_quit(id)
  }
}

///|
fn register_build_renderer_backend() -> Unit {
  ()
}

///|
fn run_build_node_cli(_args : Array[String]) -> Int? {
  None
}

///|
fn run_build_main_backend(
  _rt : @electron_v2.ElectronV2Runtime,
  _app_dir : String,
  _manifest : @electron_v2.AppManifest,
  _user_data_dir : String,
  _exec_path : String,
  _packaged : Bool,
  _app_args : Array[String],
  _test_driver : String,
) -> Int? {
  None
}
