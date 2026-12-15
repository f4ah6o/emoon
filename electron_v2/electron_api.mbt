///|
/// A BrowserWindow managed by ElectronV2Runtime.
/// Owns a native Rust GPUI window handle plus a dedicated V8-only Isolate with
/// separate Preload (sandboxed CJS) and Renderer contexts (NO Node environment).
pub struct ManagedWindow {
  id : UInt64
  gpui_window : @gpui_rs.GpuiWindow
  mut isolate : @libnode_ffi.V8Isolate
  mut preload_ctx : @libnode_ffi.V8Context
  mut renderer_ctx : @libnode_ffi.V8Context
  layout : @display_list.LiveDomLayout
  dom_ime : DomImeState
  mut document_started : Bool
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
fn new_document() -> Result[(@libnode_ffi.V8Isolate, @libnode_ffi.V8Context, @libnode_ffi.V8Context), String] {
  let isolate = match @libnode_ffi.isolate_create() {
    Ok(i) => i
    Err(e) => {
      return Err(e)
    }
  }
  let preload_ctx = match
    isolate.create_context(@libnode_ffi.ContextKind::Preload) {
    Ok(c) => c
    Err(e) => {
      let _ = isolate.destroy()
      return Err(e)
    }
  }
  let renderer_ctx = match
    isolate.create_context(@libnode_ffi.ContextKind::Renderer) {
    Ok(c) => c
    Err(e) => {
      let _ = preload_ctx.destroy()
      let _ = isolate.destroy()
      return Err(e)
    }
  }
  Ok((isolate, preload_ctx, renderer_ctx))
}

///|
/// The isolate owns both realms, including queued microtasks and bridge proxies.
pub fn ManagedWindow::discard_document(self : ManagedWindow) -> Result[Unit, String] {
  self.document_started = true
  let _ = self.preload_ctx.destroy()
  let _ = self.renderer_ctx.destroy()
  self.isolate.destroy()
}

///|
pub fn ManagedWindow::begin_document(self : ManagedWindow) -> Result[Unit, String] {
  if self.closed { return Err("window closed") }
  if !self.document_started {
    self.document_started = true
    return Ok(())
  }
  guard self.discard_document() is Ok(_) else { return Err("document teardown failed") }
  match new_document() {
    Err(e) => Err(e)
    Ok((isolate, preload, renderer)) => {
      self.isolate = isolate
      self.preload_ctx = preload
      self.renderer_ctx = renderer
      Ok(())
    }
  }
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
  let (isolate, preload_ctx, renderer_ctx) = match new_document() {
    Ok(doc) => doc
    Err(e) => {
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
    layout: @display_list.LiveDomLayout::new(width, height),
    dom_ime: DomImeState::new(),
    document_started: false,
    current_url: "",
    closed: false,
  })
  Ok(id)
}

///|
/// Update a window's rendered HTML/CSS document and mark its Crater layout dirty.
pub fn ElectronV2Runtime::window_set_html(
  self : ElectronV2Runtime,
  window_id : UInt64,
  html : String,
  css? : Array[String] = [],
) -> Result[Unit, String] {
  match self.windows.get(window_id) {
    None => Err("unknown BrowserWindow id")
    Some(win) => {
      win.layout.set_document(html, css~)
      Ok(())
    }
  }
}

///|
/// Synchronous `element.getBoundingClientRect()` backed by Crater dirty-flag layout.
pub fn ElectronV2Runtime::window_get_bounding_client_rect(
  self : ElectronV2Runtime,
  window_id : UInt64,
  element_id : String,
) -> Result[@display_list.LayoutBox?, String] {
  match self.windows.get(window_id) {
    None => Err("unknown BrowserWindow id")
    Some(win) => Ok(win.layout.get_bounding_client_rect(element_id))
  }
}

///|
/// Submit the window's Crater DisplayList to its native Rust GPUI window.
pub fn ElectronV2Runtime::window_render_to_gpui(
  self : ElectronV2Runtime,
  window_id : UInt64,
) -> Result[Int, String] {
  match self.windows.get(window_id) {
    None => Err("unknown BrowserWindow id")
    Some(win) => win.layout.ensure_layout().submit_to_gpui(win.gpui_window)
  }
}

///|
/// Capture the window's rendered RGBA8 framebuffer from Rust GPUI (for headless vlmkit diffing).
pub fn ElectronV2Runtime::window_capture_rgba(
  self : ElectronV2Runtime,
  window_id : UInt64,
  width : Int,
  height : Int,
) -> Result[FixedArray[Byte], String] {
  match self.windows.get(window_id) {
    None => Err("unknown BrowserWindow id")
    Some(win) => win.gpui_window.capture_rgba(width, height)
  }
}

///|
/// Update scroll position on both DomImeState and Crater LiveDomLayout.
pub fn ElectronV2Runtime::window_set_scroll(
  self : ElectronV2Runtime,
  window_id : UInt64,
  scroll_x : Double,
  scroll_y : Double,
) -> Result[Unit, String] {
  match self.windows.get(window_id) {
    None => Err("unknown BrowserWindow id")
    Some(win) => {
      win.dom_ime.scroll_to(scroll_x, scroll_y)
      win.layout.set_scroll(scroll_x, scroll_y)
      Ok(())
    }
  }
}

///|
/// Update active IME preedit text and sync cursor rect with Rust GPUI.
pub fn ElectronV2Runtime::window_ime_update(
  self : ElectronV2Runtime,
  window_id : UInt64,
  preedit : String,
  cursor_x : Double,
  cursor_y : Double,
  cursor_h : Double,
) -> Result[Unit, String] {
  match self.windows.get(window_id) {
    None => Err("unknown BrowserWindow id")
    Some(win) => {
      win.dom_ime.composition_update(preedit)
      win.gpui_window.set_ime_state(true, cursor_x, cursor_y, cursor_h)
    }
  }
}

///|
/// Commit IME text and clear GPUI composing state.
pub fn ElectronV2Runtime::window_ime_commit(
  self : ElectronV2Runtime,
  window_id : UInt64,
  committed : String,
) -> Result[String, String] {
  match self.windows.get(window_id) {
    None => Err("unknown BrowserWindow id")
    Some(win) => {
      win.dom_ime.composition_end(committed)
      let _ = win.gpui_window.set_ime_state(false, 0.0, 0.0, 0.0)
      Ok(win.dom_ime.text())
    }
  }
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
/// Return the active native Rust GPUI backend name (`"headless-rgba8"` or `"zed-gpui"`).
pub fn ElectronV2Runtime::gpui_backend_name(
  self : ElectronV2Runtime,
) -> Result[String, String] {
  ignore(self)
  @gpui_rs.backend_name()
}

///|
/// Register an RGBA8 image buffer in the native Rust GPUI texture registry.
pub fn ElectronV2Runtime::register_image(
  self : ElectronV2Runtime,
  rgba : Bytes,
  width : Int,
  height : Int,
) -> Result[UInt, String] {
  if self.shutting_down {
    return Err("runtime is shutting down")
  }
  @gpui_rs.image_register(rgba, width, height)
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
      let _ = win.discard_document()
      let _ = win.gpui_window.destroy()
      win.closed = true
    }
  }
  self.windows.clear()
  let _ = @gpui_rs.shutdown()
  @libnode_ffi.platform_shutdown()
}
