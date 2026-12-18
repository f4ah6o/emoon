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
  mut css : Array[String]
  dom_ime : DomImeState
  mut document_started : Bool
  mut ipc_document : UInt64
  ipc_pending : Map[UInt64, IpcPending]
  mut current_url : String
  mut closed : Bool
  mut visible : Bool
}

///|
/// One preload IPC request tracked on the owner until its Main reply arrives.
pub(all) struct IpcPending {
  js_id : UInt64
  document : UInt64
  channel : String
}

///|
pub fn ManagedWindow::set_ipc_document(self : ManagedWindow, document : UInt64) -> Unit {
  self.ipc_document = document
  self.ipc_pending.clear()
}

///|
pub fn ManagedWindow::ipc_document_token(self : ManagedWindow) -> UInt64 {
  self.ipc_document
}

///|
pub fn ManagedWindow::add_ipc_pending(
  self : ManagedWindow,
  request : UInt64,
  pending : IpcPending,
) -> Unit {
  self.ipc_pending.set(request, pending)
}

///|
pub fn ManagedWindow::get_ipc_pending(self : ManagedWindow, request : UInt64) -> IpcPending? {
  self.ipc_pending.get(request)
}

///|
pub fn ManagedWindow::remove_ipc_pending(self : ManagedWindow, request : UInt64) -> Unit {
  self.ipc_pending.remove(request)
}

///|
pub fn ManagedWindow::ipc_pending_count(self : ManagedWindow) -> Int {
  self.ipc_pending.length()
}

///|
/// Native owner-loop event shared by the default and optional presenters.
pub(all) struct NativeUiEvent {
  window_id : UInt64
  kind : Int
  x : Double
  y : Double
  button : Int
}

///|
/// Optional native presenter. The caller owns it on the emoon UI thread.
/// Rust retains the headless framebuffer and existing host services.
pub(all) struct WindowPresenter {
  name : String
  open : (UInt64, String, Double, Double, Bool) -> Result[Unit, String]
  visibility : (UInt64, Bool) -> Result[Unit, String]
  render : (UInt64, @display_list.DisplayList) -> Result[Unit, String]
  close : (UInt64) -> Result[Unit, String]
  poll : () -> Result[NativeUiEvent?, String]
  stop : () -> Result[Unit, String]
}

///|
/// Generic Electron-compatible runtime built on libnode + Crater.
/// Rust GPUI is the default presenter. An injected presenter does not change
/// V8 realms, IPC, or the headless Rust capture and host services.
pub struct ElectronV2Runtime {
  vfs : @assets.Vfs
  app_dir : String?
  priv presenter : WindowPresenter?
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
  app_dir? : String? = None,
  native_window? : Bool = false,
  presenter? : WindowPresenter? = None,
) -> Result[ElectronV2Runtime, String] {
  match @libnode_ffi.platform_init(threads=worker_threads) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  match @gpui_rs.gpui_init_native(native_window && presenter is None) {
    Ok(_) => ()
    Err(e) => {
      let _ = @libnode_ffi.platform_shutdown()
      return Err(e)
    }
  }
  Ok({
    vfs,
    app_dir,
    presenter,
    windows: Map([]),
    registered_schemes: [],
    next_window_id: 1UL,
    shutting_down: false,
    session_auth: None,
  })
}

///|
/// Read an application resource by its `/`-relative path. Embedded applications
/// read from the immutable VFS; disk applications read from the provided
/// read-only application directory and never accept paths outside it.
pub fn ElectronV2Runtime::read_resource_utf8(
  self : ElectronV2Runtime,
  path : String,
) -> String? {
  match self.app_dir {
    Some(root) => {
      if path == "" ||
        path.has_prefix("/") ||
        path.contains("\\") ||
        path.split("/").contains("..") {
        return None
      }
      let full = if root.has_suffix("/") {
        root + path
      } else {
        root + "/" + path
      }
      try {
        Some(@fs.read_file_to_string(full))
      } catch {
        _ => None
      }
    }
    None => self.vfs.get_utf8(path)
  }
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
  self.ipc_document = 0UL
  self.ipc_pending.clear()
  let _ = self.preload_ctx.destroy()
  let _ = self.renderer_ctx.destroy()
  self.isolate.destroy()
}

///|
pub fn ManagedWindow::begin_document(self : ManagedWindow) -> Result[Unit, String] {
  if self.closed { return Err("window closed") }
  self.ipc_document = 0UL
  self.ipc_pending.clear()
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
  visible? : Bool = true,
) -> Result[UInt64, String] {
  if self.shutting_down {
    return Err("cannot create BrowserWindow during shutdown")
  }
  let gpui_window = match @gpui_rs.window_create(title, width, height) {
    Ok(w) => w
    Err(e) => return Err(e)
  }
  match gpui_window.set_visible(visible) {
    Ok(_) => ()
    Err(e) => {
      let _ = gpui_window.destroy()
      return Err(e)
    }
  }
  let (isolate, preload_ctx, renderer_ctx) = match new_document() {
    Ok(doc) => doc
    Err(e) => {
      let _ = gpui_window.destroy()
      return Err(e)
    }
  }
  let id = self.next_window_id
  if self.presenter is Some(presenter) {
    match (presenter.open)(id, title, width, height, visible) {
      Ok(_) => ()
      Err(e) => {
        let _ = renderer_ctx.destroy()
        let _ = preload_ctx.destroy()
        let _ = isolate.destroy()
        let _ = gpui_window.destroy()
        return Err(e)
      }
    }
  }
  self.next_window_id = id + 1UL
  self.windows.set(id, {
    id,
    gpui_window,
    isolate,
    preload_ctx,
    renderer_ctx,
    layout: @display_list.LiveDomLayout::new(width, height),
    css: [],
    dom_ime: DomImeState::new(),
    document_started: false,
    ipc_document: 0UL,
    ipc_pending: Map([]),
    current_url: "",
    closed: false,
    visible,
  })
  Ok(id)
}

///|
/// Show or hide a BrowserWindow's native window.
pub fn ElectronV2Runtime::window_set_visible(
  self : ElectronV2Runtime,
  window_id : UInt64,
  visible : Bool,
) -> Result[Unit, String] {
  match self.windows.get(window_id) {
    None => Err("unknown BrowserWindow id")
    Some(win) => {
      let changed = match self.presenter {
        Some(presenter) => (presenter.visibility)(window_id, visible)
        None => win.gpui_window.set_visible(visible)
      }
      match changed {
        Ok(_) => {
          win.visible = visible
          Ok(())
        }
        Err(e) => Err(e)
      }
    }
  }
}

///|
/// Topmost element id at a logical window point from the current Crater layout.
pub fn ElectronV2Runtime::window_hit_test_id(
  self : ElectronV2Runtime,
  window_id : UInt64,
  x : Double,
  y : Double,
) -> Result[String?, String] {
  match self.windows.get(window_id) {
    None => Err("unknown BrowserWindow id")
    Some(win) => Ok(win.layout.ensure_layout().hit_test_id(x, y))
  }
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
      win.css = css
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
    Some(win) => {
      let display_list = win.layout.ensure_layout()
      match display_list.submit_to_gpui(win.gpui_window) {
        Ok(count) => match self.presenter {
          Some(presenter) => match (presenter.render)(window_id, display_list) {
            Ok(_) => Ok(count)
            Err(e) => Err(e)
          }
          None => Ok(count)
        }
        Err(e) => Err(e)
      }
    }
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
      guard win.begin_document() is Ok(_) else { return Err("document teardown failed") }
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
/// Release one BrowserWindow's document, IPC bookkeeping and native GPUI
/// window. The owner remains usable for every other window.
pub fn ElectronV2Runtime::destroy_window(
  self : ElectronV2Runtime,
  id : UInt64,
) -> Result[Unit, String] {
  match self.windows.get(id) {
    Some(win) => {
      let _ = win.discard_document()
      let _ = win.gpui_window.destroy()
      self.windows.remove(id)
      match self.presenter {
        Some(presenter) => (presenter.close)(id)
        None => Ok(())
      }
    }
    None => Ok(())
  }
}

///|
/// Return the active native Rust GPUI backend name (`"headless-rgba8"` or `"zed-gpui"`).
pub fn ElectronV2Runtime::gpui_backend_name(
  self : ElectronV2Runtime,
) -> Result[String, String] {
  match self.presenter {
    Some(presenter) => Ok(presenter.name)
    None => @gpui_rs.backend_name()
  }
}

///|
pub fn ElectronV2Runtime::poll_native_ui(self : ElectronV2Runtime) -> Result[NativeUiEvent?, String] {
  match self.presenter {
    Some(presenter) => (presenter.poll)()
    None => Ok(match @gpui_rs.poll_event() {
      Some(event) => Some({
        window_id: event.window_id,
        kind: event.kind,
        x: event.x,
        y: event.y,
        button: event.button,
      })
      None => None
    })
  }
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
  let presented = match self.presenter {
    Some(presenter) => (presenter.stop)()
    None => Ok(())
  }
  let _ = @gpui_rs.shutdown()
  let runtime = @libnode_ffi.platform_shutdown()
  match presented {
    Err(e) => Err(e)
    Ok(_) => runtime
  }
}
