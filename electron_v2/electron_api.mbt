///|
/// A BrowserWindow managed by ElectronV2Runtime.
/// Owns a native Rust GPUI window handle plus a dedicated V8-only Isolate with
/// separate Preload (sandboxed CJS) and Renderer contexts (NO Node environment).
pub struct ManagedWindow {
  id : UInt64
  gpui_window : @gpui_rs.GpuiWindow
  isolate : @libnode_ffi.V8Isolate
  preload_ctx : @libnode_ffi.V8Context
  renderer_ctx : @libnode_ffi.V8Context
  mut current_url : String
  mut closed : Bool
}

///|
/// Generic Electron-compatible runtime built on libnode + Crater + Rust GPUI.
/// App-agnostic: boots any Electron app from its VFS `package.json` and registers
/// custom schemes / scoped sessions on demand via standard Electron APIs.
/// Does NOT link dowdiness/js_engine or gpui.mbt.
pub struct ElectronV2Runtime {
  vfs : @assets.Vfs
  windows : Map[UInt64, ManagedWindow]
  registered_schemes : Array[String]
  mut next_window_id : UInt64
  mut shutting_down : Bool
  mut session_auth : ScopedSessionAuth?
}

///|
/// Initialize the shared V8/Node platform and Rust GPUI subsystem.
pub fn ElectronV2Runtime::start(
  vfs : @assets.Vfs,
  worker_threads? : Int = 4,
) -> Result[ElectronV2Runtime, String] {
  match @libnode_ffi.platform_init(threads=worker_threads) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  match @gpui_rs.gpui_init() {
    Ok(_) => ()
    Err(e) => {
      let _ = @libnode_ffi.platform_shutdown()
      return Err(e)
    }
  }
  Ok({
    vfs,
    windows: Map([]),
    registered_schemes: [],
    next_window_id: 1UL,
    shutting_down: false,
    session_auth: None,
  })
}

///|
/// Register a custom protocol scheme (equivalent to `protocol.registerSchemesAsPrivileged`).
pub fn ElectronV2Runtime::register_scheme(
  self : ElectronV2Runtime,
  scheme : String,
) -> Unit {
  if !self.registered_schemes.contains(scheme) {
    self.registered_schemes.push(scheme)
  }
}

///|
pub fn ElectronV2Runtime::has_scheme(
  self : ElectronV2Runtime,
  scheme : String,
) -> Bool {
  self.registered_schemes.contains(scheme)
}

///|
/// Open a BrowserWindow with an isolated V8 Isolate and separate Preload/Renderer Contexts.
pub fn ElectronV2Runtime::create_window(
  self : ElectronV2Runtime,
  title : String,
  width : Double,
  height : Double,
) -> Result[UInt64, String] {
  if self.shutting_down {
    return Err("cannot create BrowserWindow during shutdown")
  }
  let gpui_window = match @gpui_rs.window_create(title, width, height) {
    Ok(w) => w
    Err(e) => return Err(e)
  }
  let isolate = match @libnode_ffi.isolate_create() {
    Ok(i) => i
    Err(e) => {
      let _ = gpui_window.destroy()
      return Err(e)
    }
  }
  let preload_ctx = match
    isolate.create_context(@libnode_ffi.ContextKind::Preload) {
    Ok(c) => c
    Err(e) => {
      let _ = isolate.destroy()
      let _ = gpui_window.destroy()
      return Err(e)
    }
  }
  let renderer_ctx = match
    isolate.create_context(@libnode_ffi.ContextKind::Renderer) {
    Ok(c) => c
    Err(e) => {
      let _ = preload_ctx.destroy()
      let _ = isolate.destroy()
      let _ = gpui_window.destroy()
      return Err(e)
    }
  }
  let id = self.next_window_id
  self.next_window_id = id + 1UL
  self.windows.set(id, {
    id,
    gpui_window,
    isolate,
    preload_ctx,
    renderer_ctx,
    current_url: "",
    closed: false,
  })
  Ok(id)
}

///|
/// Navigate a BrowserWindow, revoking previous contextBridge handles before loading the new URL.
pub fn ElectronV2Runtime::load_url(
  self : ElectronV2Runtime,
  window_id : UInt64,
  url : String,
) -> Result[Unit, String] {
  if self.shutting_down {
    return Err("runtime is shutting down")
  }
  match self.windows.get(window_id) {
    None => Err("unknown BrowserWindow id")
    Some(win) => {
      let _ = win.preload_ctx.revoke_handles()
      win.current_url = url
      let _ = @gpui_rs.wakeup()
      Ok(())
    }
  }
}

///|
/// Expose a frozen Preload API object to the window's Renderer Context via contextBridge.
pub fn ElectronV2Runtime::expose_in_main_world(
  self : ElectronV2Runtime,
  window_id : UInt64,
  api_key : String,
  descriptor_json : String,
) -> Result[Unit, String] {
  match self.windows.get(window_id) {
    None => Err("unknown BrowserWindow id")
    Some(win) =>
      @libnode_ffi.context_bridge_expose(
        win.preload_ctx,
        win.renderer_ctx,
        api_key,
        descriptor_json,
      )
  }
}

///|
/// Bind a scoped loopback session credential to a specific owning window.
pub fn ElectronV2Runtime::bind_scoped_session(
  self : ElectronV2Runtime,
  owner_window_id : UInt64,
  cookie_name : String,
  session_cookie : String,
) -> ScopedSessionAuth {
  let auth = ScopedSessionAuth::new(owner_window_id, cookie_name, session_cookie)
  self.session_auth = Some(auth)
  auth
}

///|
/// Explicit diagnostic failure for unimplemented Electron APIs.
/// Never silently succeeds and never includes secret values.
pub fn unimplemented_electron_api(
  module_name : String,
  api_name : String,
) -> Result[Unit, String] {
  Err("emoon: unimplemented Electron API '" + module_name + "." + api_name + "'")
}

///|
pub fn ElectronV2Runtime::window_count(self : ElectronV2Runtime) -> Int {
  self.windows.length()
}

///|
/// Ordered teardown:
/// 1. Reject new requests (`shutting_down = true`)
/// 2. Invalidate scoped session credentials
/// 3. Revoke Preload/Renderer handles & destroy window contexts/isolates/GPUI windows
/// 4. Shut down Rust GPUI and shared V8/Node platform
pub fn ElectronV2Runtime::shutdown(self : ElectronV2Runtime) -> Result[Unit, String] {
  self.shutting_down = true
  match self.session_auth {
    Some(auth) => auth.invalidate_on_disconnect()
    None => ()
  }
  self.session_auth = None
  for _, win in self.windows {
    if !win.closed {
      let _ = win.preload_ctx.revoke_handles()
      let _ = win.preload_ctx.destroy()
      let _ = win.renderer_ctx.destroy()
      let _ = win.isolate.destroy()
      let _ = win.gpui_window.destroy()
      win.closed = true
    }
  }
  self.windows.clear()
  let _ = @gpui_rs.shutdown()
  @libnode_ffi.platform_shutdown()
}
