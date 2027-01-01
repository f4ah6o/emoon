///|
/// Native window/input event polled by `cmd/emoon`'s UI pump.
pub(all) struct NativeEvent {
  window_id : UInt64
  kind : Int
  x : Double
  y : Double
  button : Int
  // Keyboard only. Shift, Control, Alt, Meta and auto-repeat occupy bits 0..4.
  key_flags : Int
}

///|
enum GpuiBackendHost {
  Headless(@headless_egl.Host)
  X11(@x11.Host)
  Wayland(@ubuntu.Host)
  Macos(@macos.Host, Bool)
}

///|
let active_gpui_host : Ref[GpuiBackendHost?] = { val: None, }

///|
fn GpuiBackendHost::backend_name(self : GpuiBackendHost) -> String {
  match self {
    Headless(_) => "gpui-headless-egl"
    X11(_) => "gpui-x11"
    Wayland(_) => "gpui-wayland"
    Macos(_, _) => "gpui-macos"
  }
}

///|
fn GpuiBackendHost::window_scale(
  self : GpuiBackendHost,
  wid : @platform.WindowId,
) -> Double {
  match self {
    Wayland(h) =>
      match h.window_metrics(wid) {
        Ok((_, _, scale)) if !scale.is_nan() && !scale.is_inf() && scale > 0.0 =>
          scale
        _ => 1.0
      }
    Macos(h, _) =>
      match h.window_metrics(wid) {
        Ok((_, _, scale)) if !scale.is_nan() && !scale.is_inf() && scale > 0.0 =>
          scale
        _ => 1.0
      }
    _ => 1.0
  }
}

///|
/// Native content size and scale after window creation. AppKit can clamp a
/// requested window to the visible screen, so the initial layout must use the
/// real content bounds rather than the requested Electron dimensions.
fn GpuiBackendHost::window_metrics(
  self : GpuiBackendHost,
  wid : @platform.WindowId,
) -> (Double, Double, Double) {
  match self {
    Wayland(h) =>
      match h.window_metrics(wid) {
        Ok((width, height, scale)) => (width, height, scale)
        Err(_) => (0.0, 0.0, 1.0)
      }
    Macos(h, _) =>
      match h.window_metrics(wid) {
        Ok((width, height, scale)) => (width, height, scale)
        Err(_) => (0.0, 0.0, 1.0)
      }
    _ => (0.0, 0.0, 1.0)
  }
}

///|
fn GpuiBackendHost::create_window(
  self : GpuiBackendHost,
  width : Int32,
  height : Int32,
  title : String,
  visible~ : Bool = true,
) -> Result[@platform.WindowId, String] {
  match self {
    Headless(h) =>
      match h.create_window(width, height, title, visible~) {
        Ok(id) => Ok(id)
        Err(_) => Err("gpui headless_egl create_window failed")
      }
    X11(h) =>
      match h.create_window(width, height, title, visible~) {
        Ok(id) => Ok(id)
        Err(_) => Err("gpui x11 create_window failed")
      }
    Wayland(h) =>
      match h.create_window(width, height, title, visible~) {
        Ok(id) => Ok(id)
        Err(_) => Err("gpui wayland create_window failed")
      }
    Macos(h, is_bg) =>
      match h.create_window(title, width.to_double(), height.to_double()) {
        Ok(id) => {
          if is_bg && visible {
            let _ = h.show_window_unfocused(id)
          }
          Ok(id)
        }
        Err(_) => Err("gpui macos create_window failed")
      }
  }
}

///|
fn GpuiBackendHost::set_visible(
  self : GpuiBackendHost,
  wid : @platform.WindowId,
  visible : Bool,
) -> Result[Unit, String] {
  match self {
    Headless(h) =>
      match h.set_visible(wid, visible) {
        Ok(_) => Ok(())
        Err(_) => Err("gpui headless_egl set_visible failed")
      }
    X11(h) =>
      match h.set_visible(wid, visible) {
        Ok(_) => Ok(())
        Err(_) => Err("gpui x11 set_visible failed")
      }
    Wayland(h) =>
      match h.set_visible(wid, visible) {
        Ok(_) => Ok(())
        Err(_) => Err("gpui wayland set_visible failed")
      }
    Macos(h, is_bg) => {
      if is_bg && visible {
        let _ = h.show_window_unfocused(wid)
      }
      Ok(())
    }
  }
}

///|
fn GpuiBackendHost::set_title(
  self : GpuiBackendHost,
  wid : @platform.WindowId,
  title : String,
) -> Result[Unit, String] {
  match self {
    Headless(h) =>
      match h.set_title(wid, title) {
        Ok(_) => Ok(())
        Err(_) => Err("gpui headless_egl set_title failed")
      }
    X11(h) =>
      match h.set_title(wid, title) {
        Ok(_) => Ok(())
        Err(_) => Err("gpui x11 set_title failed")
      }
    Wayland(h) =>
      match h.set_title(wid, title) {
        Ok(_) => Ok(())
        Err(_) => Err("gpui wayland set_title failed")
      }
    Macos(h, _) =>
      match h.set_title(wid, title) {
        Ok(_) => Ok(())
        Err(_) => Err("gpui macos set_title failed")
      }
  }
}

///|
fn GpuiBackendHost::destroy_window(
  self : GpuiBackendHost,
  wid : @platform.WindowId,
) -> Result[Unit, String] {
  match self {
    Headless(h) =>
      match h.destroy_window(wid) {
        Ok(_) => Ok(())
        Err(_) => Err("gpui headless_egl destroy_window failed")
      }
    X11(h) =>
      match h.destroy_window(wid) {
        Ok(_) => Ok(())
        Err(_) => Err("gpui x11 destroy_window failed")
      }
    Wayland(h) =>
      match h.destroy_window(wid) {
        Ok(_) => Ok(())
        Err(_) => Err("gpui wayland destroy_window failed")
      }
    Macos(h, _) =>
      match h.destroy_window(wid) {
        Ok(_) => Ok(())
        Err(_) => Err("gpui macos destroy_window failed")
      }
  }
}

///|
fn GpuiBackendHost::set_size(
  self : GpuiBackendHost,
  wid : @platform.WindowId,
  width : Int32,
  height : Int32,
) -> Result[Unit, String] {
  match self {
    Headless(h) =>
      match h.set_size(wid, width, height) {
        Ok(_) => Ok(())
        Err(_) => Err("gpui headless_egl set_size failed")
      }
    X11(h) =>
      match h.set_size(wid, width, height) {
        Ok(_) => Ok(())
        Err(_) => Err("gpui x11 set_size failed")
      }
    Wayland(h) =>
      match h.set_size(wid, width, height) {
        Ok(_) => Ok(())
        Err(_) => Err("gpui wayland set_size failed")
      }
    Macos(h, _) =>
      match h.set_size(wid, width.to_double(), height.to_double()) {
        Ok(_) => Ok(())
        Err(_) => Err("gpui macos set_size failed")
      }
  }
}

///|
fn GpuiBackendHost::upload_image(
  self : GpuiBackendHost,
  resource_id : UInt64,
  frame_index : Int32,
  width : Int32,
  height : Int32,
  rgba : Bytes,
) -> Result[Unit, String] {
  match self {
    Headless(h) =>
      match h.upload_image(resource_id, frame_index, width, height, rgba) {
        Ok(_) => Ok(())
        Err(_) => Err("gpui headless_egl upload_image failed")
      }
    X11(h) =>
      match h.upload_image(resource_id, frame_index, width, height, rgba) {
        Ok(_) => Ok(())
        Err(_) => Err("gpui x11 upload_image failed")
      }
    Wayland(h) =>
      match h.upload_image(resource_id, frame_index, width, height, rgba) {
        Ok(_) => Ok(())
        Err(_) => Err("gpui wayland upload_image failed")
      }
    Macos(h, _) =>
      match h.upload_image(resource_id, frame_index, width, height, rgba) {
        Ok(_) => Ok(())
        Err(_) => Err("gpui macos upload_image failed")
      }
  }
}

///|
enum PresentStatus {
  Presented
  Deferred
}

///|
fn GpuiBackendHost::present(
  self : GpuiBackendHost,
  wid : @platform.WindowId,
  snapshot : @scene.SceneSnapshot,
) -> Result[PresentStatus, String] {
  match self {
    Headless(h) =>
      match h.present(wid, snapshot) {
        Ok(_) => Ok(Presented)
        Err(err) => {
          let code = err.code().label()
          match err.message() {
            Some(msg) =>
              Err("gpui headless_egl present failed: \{code} (\{msg})")
            None => Err("gpui headless_egl present failed: \{code}")
          }
        }
      }
    X11(h) =>
      match h.present(wid, snapshot) {
        Err(err) if err.code() is @diagnostics.Busy => Ok(Deferred)
        Ok(_) => Ok(Presented)
        Err(err) => {
          let code = err.code().label()
          match err.message() {
            Some(msg) => Err("gpui x11 present failed: \{code} (\{msg})")
            None => Err("gpui x11 present failed: \{code}")
          }
        }
      }
    Wayland(h) =>
      match h.present(wid, snapshot) {
        Err(err) if err.code() is @diagnostics.Busy => Ok(Deferred)
        Ok(_) => Ok(Presented)
        Err(err) => {
          let code = err.code().label()
          match err.message() {
            Some(msg) => Err("gpui wayland present failed: \{code} (\{msg})")
            None => Err("gpui wayland present failed: \{code}")
          }
        }
      }
    Macos(h, _) =>
      match h.present(wid, snapshot) {
        Err(err) if err.code() is @diagnostics.Busy => Ok(Deferred)
        Ok(_) => Ok(Presented)
        Err(err) => {
          let code = err.code().label()
          match err.message() {
            Some(msg) => Err("gpui macos present failed: \{code} (\{msg})")
            None => Err("gpui macos present failed: \{code}")
          }
        }
      }
  }
}

///|
fn GpuiBackendHost::present_and_capture(
  self : GpuiBackendHost,
  wid : @platform.WindowId,
  snapshot : @scene.SceneSnapshot,
) -> Result[(Int32, Int32, FixedArray[Byte]), String] {
  match self {
    Headless(h) =>
      match h.present_and_capture(wid, snapshot) {
        Ok(frame) => Ok(frame)
        Err(err) =>
          Err(
            "gpui headless_egl present_and_capture failed: \{err.code().label()}",
          )
      }
    X11(h) =>
      match h.present_and_capture(wid, snapshot) {
        Ok(frame) => Ok(frame)
        Err(err) =>
          Err("gpui x11 present_and_capture failed: \{err.code().label()}")
      }
    Wayland(h) =>
      match h.present_and_capture(wid, snapshot) {
        Ok(frame) => Ok(frame)
        Err(err) =>
          Err("gpui wayland present_and_capture failed: \{err.code().label()}")
      }
    Macos(h, _) =>
      match h.present_and_capture(wid, snapshot) {
        Ok(frame) => Ok(frame)
        Err(err) =>
          Err("gpui macos present_and_capture failed: \{err.code().label()}")
      }
  }
}

///|
fn GpuiBackendHost::set_candidate_rect(
  self : GpuiBackendHost,
  wid : @platform.WindowId,
  rect : @primitives.Rect,
) -> Result[Unit, String] {
  match self {
    Headless(_) => Ok(())
    X11(h) =>
      match h.set_candidate_rect(wid, rect) {
        Ok(_) => Ok(())
        Err(_) => Err("gpui x11 set_candidate_rect failed")
      }
    Wayland(h) =>
      match h.set_candidate_rect(wid, rect) {
        Ok(_) => Ok(())
        Err(_) => Err("gpui wayland set_candidate_rect failed")
      }
    Macos(h, _) =>
      match h.set_text_composition_caret(wid, rect) {
        Ok(_) => Ok(())
        Err(_) => Err("gpui macos set_text_composition_caret failed")
      }
  }
}

///|
fn GpuiBackendHost::write_clipboard(
  self : GpuiBackendHost,
  text : String,
) -> Result[Unit, String] {
  match self {
    Headless(_) => Ok(())
    X11(h) =>
      match h.write_clipboard(text) {
        Ok(_) => Ok(())
        Err(_) => Err("gpui x11 write_clipboard failed")
      }
    Wayland(h) =>
      match h.write_clipboard(text) {
        Ok(_) => Ok(())
        Err(_) => Err("gpui wayland write_clipboard failed")
      }
    Macos(h, _) =>
      match h.write_clipboard(text) {
        Ok(_) => Ok(())
        Err(_) => Err("gpui macos write_clipboard failed")
      }
  }
}

///|
fn GpuiBackendHost::next_event(
  self : GpuiBackendHost,
  timeout_ms : Int32,
) -> Result[@platform.Event?, String] {
  match self {
    Headless(h) =>
      match h.next_event(timeout_ms~) {
        Ok(ev) => Ok(ev)
        Err(_) => Err("gpui headless_egl next_event failed")
      }
    X11(h) =>
      match h.next_event(timeout_ms~) {
        Ok(ev) => Ok(ev)
        Err(_) => Err("gpui x11 next_event failed")
      }
    Wayland(h) =>
      match h.next_event(timeout_ms~) {
        Ok(ev) => Ok(ev)
        Err(_) => Err("gpui wayland next_event failed")
      }
    Macos(h, _) =>
      match h.next_event(timeout_ms~) {
        Ok(ev) => Ok(ev)
        Err(_) => Err("gpui macos next_event failed")
      }
  }
}

///|
fn GpuiBackendHost::wake(self : GpuiBackendHost) -> Result[Unit, String] {
  match self {
    Headless(h) =>
      match h.wake() {
        Ok(_) => Ok(())
        Err(_) => Err("gpui headless_egl wake failed")
      }
    X11(h) =>
      match h.wake() {
        Ok(_) => Ok(())
        Err(_) => Err("gpui x11 wake failed")
      }
    Wayland(h) =>
      match h.wake() {
        Ok(_) => Ok(())
        Err(_) => Err("gpui wayland wake failed")
      }
    Macos(h, _) =>
      match h.wake() {
        Ok(_) => Ok(())
        Err(_) => Err("gpui macos wake failed")
      }
  }
}

///|
fn GpuiBackendHost::stop(self : GpuiBackendHost) -> Result[Unit, String] {
  match self {
    Headless(h) =>
      match h.stop() {
        Ok(_) => Ok(())
        Err(_) => Err("gpui headless_egl stop failed")
      }
    X11(h) =>
      match h.stop() {
        Ok(_) => Ok(())
        Err(_) => Err("gpui x11 stop failed")
      }
    Wayland(h) =>
      match h.stop() {
        Ok(_) => Ok(())
        Err(_) => Err("gpui wayland stop failed")
      }
    Macos(h, _) =>
      match h.stop() {
        Ok(_) => Ok(())
        Err(_) => Err("gpui macos stop failed")
      }
  }
}

///|
fn key_to_x11_keysym(key : @primitives.Key) -> Int {
  match key {
    Enter => 0xFF0D
    Escape => 0xFF1B
    Backspace => 0xFF08
    Delete => 0xFFFF
    Tab => 0xFF09
    Space => 0x0020
    ArrowLeft => 0xFF51
    ArrowUp => 0xFF52
    ArrowRight => 0xFF53
    ArrowDown => 0xFF54
    Home => 0xFF50
    End => 0xFF57
    PageUp => 0xFF55
    PageDown => 0xFF56
    Character(s) =>
      match s.get_char(0) {
        Some(ch) => ch.to_int()
        None => 0
      }
  }
}

///|
fn mouse_button_to_int(button : @primitives.MouseButton) -> Int {
  match button {
    Primary => 0
    Middle => 1
    Secondary => 2
    Back => 3
    Forward => 4
  }
}

///|
fn clamp_surface_dim(v : Double) -> Int {
  let n = v.to_int()
  if n > 0 { n } else { 1 }
}

///|
/// A BrowserWindow managed by ElectronV2Runtime.
/// Owns a `gpui.mbt` window handle plus isolated Preload and Renderer realms
/// powered by `f4ah6o/heme` (zero V8/libnode dependencies).
pub struct ManagedWindow {
  id : UInt64
  gpui_window : @platform.WindowId
  mut surface_w : Int
  mut surface_h : Int
  mut last_capture_w : Int
  mut last_capture_h : Int
  mut last_capture_rgba : FixedArray[Byte]?
  mut preload_realm : RendererRealm?
  mut renderer_realm : RendererRealm?
  mut bridge_installed : Bool
  mut bridge_token : String
  mut flushing_bridge : Bool
  layout : @display_list.LiveDomLayout
  mut css : Array[String]
  dom_ime : DomImeState
  mut document_started : Bool
  mut ipc_document : UInt64
  ipc_pending : Map[UInt64, IpcPending]
  mut current_url : String
  mut closed : Bool
  mut visible : Bool
  mut focused : Bool
  mut scale_factor : Double
  mut surface_generation : UInt64
  mut redraw_pending : Bool
  // A native submission belongs to the window, even across navigation.
  priv mut x11_frame_pending : Bool
  priv mut layout_resync_pending : Bool
  priv frame_trace : FrameTrace?
}

///|
pub fn ManagedWindow::defer_layout_resync(self : ManagedWindow) -> Unit {
  self.layout_resync_pending = true
}

///|
pub fn ManagedWindow::take_layout_resync(self : ManagedWindow) -> Bool {
  let pending = self.layout_resync_pending
  self.layout_resync_pending = false
  pending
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
/// Generic Electron-compatible runtime built on heme + Crater + gpui.mbt.
/// App-agnostic: boots any Electron app from its VFS `package.json` and registers
/// custom schemes / scoped sessions on demand via standard Electron APIs.
pub struct ElectronV2Runtime {
  vfs : @assets.Vfs
  app_dir : String?
  gpui_host : GpuiBackendHost
  windows : Map[UInt64, ManagedWindow]
  gpui_to_window_id : Map[Int64, UInt64]
  destroyed_gpui_windows : Map[Int64, UInt64]
  registered_schemes : Array[String]
  mut next_window_id : UInt64
  mut next_image_id : UInt
  mut focused_window_id : UInt64?
  mut stale_events_dropped : Int
  mut shutting_down : Bool
  mut session_auth : ScopedSessionAuth?
}

///|
/// Number of V8 Preload contexts created by this runtime instance (always 0).
pub fn ElectronV2Runtime::v8_preload_contexts_created(
  _self : ElectronV2Runtime,
) -> Int {
  0
}

///|
/// Number of V8 Renderer contexts created by this runtime instance (always 0).
pub fn ElectronV2Runtime::v8_renderer_contexts_created(
  _self : ElectronV2Runtime,
) -> Int {
  0
}

///|
fn start_linux_gpui_host(
  plan : LinuxDisplayPlan,
) -> Result[GpuiBackendHost, String] {
  let mut last_error = "no Linux GPUI backend candidates available"
  for candidate in plan.attempts {
    match candidate {
      Wayland =>
        match @ubuntu.Host::start() {
          Ok(h) => return Ok(Wayland(h))
          Err(err) => {
            let code = err.code().label()
            last_error = match err.message() {
              Some(msg) => "gpui wayland Host::start failed: \{code} (\{msg})"
              None => "gpui wayland Host::start failed: \{code}"
            }
          }
        }
      X11 =>
        match @x11.Host::start() {
          Ok(h) => {
            if linux_fallback_diagnostic(plan, X11) is Some(msg) {
              println("emoon: " + msg)
            }
            return Ok(X11(h))
          }
          Err(_) => last_error = "gpui x11 Host::start failed"
        }
      Headless =>
        match @headless_egl.Host::start() {
          Ok(h) => {
            if linux_fallback_diagnostic(plan, Headless) is Some(msg) {
              println("emoon: " + msg)
            }
            return Ok(Headless(h))
          }
          Err(_) => last_error = "gpui headless_egl Host::start failed"
        }
    }
  }
  Err(last_error)
}

///|
fn start_gpui_host(native_window : Bool) -> Result[GpuiBackendHost, String] {
  let macos_res = if native_window {
    @macos.Host::start()
  } else {
    @macos.Host::start_background()
  }
  match macos_res {
    Ok(h) => return Ok(Macos(h, !native_window))
    Err(err) =>
      if !(err.code() is @diagnostics.UnsupportedCapability) {
        let code = err.code().label()
        return match err.message() {
          Some(msg) => Err("gpui macos Host::start failed: \{code} (\{msg})")
          None => Err("gpui macos Host::start failed: \{code}")
        }
      }
  }
  let plan = match
    plan_linux_display(native_window, LinuxDisplayEnv::from_process()) {
    Ok(p) => p
    Err(msg) => return Err(msg)
  }
  if plan.diagnostic is Some(msg) {
    println("emoon: " + msg)
  }
  start_linux_gpui_host(plan)
}

///|
/// Initialize the gpui.mbt backend host.
pub fn ElectronV2Runtime::start(
  vfs : @assets.Vfs,
  worker_threads? : Int = 4,
  app_dir? : String? = None,
  native_window? : Bool = false,
) -> Result[ElectronV2Runtime, String] {
  ignore(worker_threads)
  let gpui_host = match start_gpui_host(native_window) {
    Ok(h) => h
    Err(e) => return Err(e)
  }
  active_gpui_host.val = Some(gpui_host)
  Ok({
    vfs,
    app_dir,
    gpui_host,
    windows: Map([]),
    gpui_to_window_id: Map([]),
    destroyed_gpui_windows: Map([]),
    registered_schemes: [],
    next_window_id: 1UL,
    next_image_id: 1U,
    focused_window_id: None,
    stale_events_dropped: 0,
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
fn new_document() -> Result[(RendererRealm, RendererRealm), String] {
  let preload_realm = match registered_preload_backend.val {
    Some(backend) =>
      match (backend.create_realm)() {
        Ok(r) => r
        Err(e) => return Err(e)
      }
    None =>
      match create_default_heme_realm() {
        Ok(r) => r
        Err(e) => return Err(e)
      }
  }
  let renderer_res = match registered_renderer_backend.val {
    Some(backend) => (backend.create_realm)()
    None => create_default_heme_realm()
  }
  match renderer_res {
    Ok(renderer_realm) => Ok((preload_realm, renderer_realm))
    Err(e) => {
      (preload_realm.dispose)()
      Err(e)
    }
  }
}

///|
/// Dispose both Preload and Renderer realms, including queued microtasks and bridge proxies.
pub fn ManagedWindow::discard_document(self : ManagedWindow) -> Result[Unit, String] {
  self.redraw_pending = false
  self.layout_resync_pending = false
  self.document_started = true
  self.ipc_document = 0UL
  self.ipc_pending.clear()
  self.bridge_installed = false
  self.bridge_token = ""
  self.flushing_bridge = false
  self.css = []
  self.last_capture_w = 0
  self.last_capture_h = 0
  self.last_capture_rgba = None
  match self.preload_realm {
    Some(realm) => {
      (realm.dispose)()
      self.preload_realm = None
    }
    None => ()
  }
  match self.renderer_realm {
    Some(realm) => {
      (realm.dispose)()
      self.renderer_realm = None
    }
    None => ()
  }
  Ok(())
}

///|
pub fn ManagedWindow::begin_document(self : ManagedWindow) -> Result[Unit, String] {
  if self.closed { return Err("window closed") }
  self.ipc_document = 0UL
  self.ipc_pending.clear()
  self.layout.reset_scroll()
  self.layout_resync_pending = false
  self.dom_ime.scroll_to(0,0)
  if !self.document_started {
    self.document_started = true
    return Ok(())
  }
  guard self.discard_document() is Ok(_) else { return Err("document teardown failed") }
  match new_document() {
    Err(e) => Err(e)
    Ok((preload_realm, renderer_realm)) => {
      self.preload_realm = Some(preload_realm)
      self.renderer_realm = Some(renderer_realm)
      self.bridge_installed = false
      self.bridge_token = ""
      self.flushing_bridge = false
      Ok(())
    }
  }
}

///|
/// Open a BrowserWindow with isolated Preload and Renderer realms.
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
  let surface_w = clamp_surface_dim(width)
  let surface_h = clamp_surface_dim(height)
  let gpui_window = match
    self.gpui_host.create_window(surface_w, surface_h, title, visible~) {
    Ok(w) => w
    Err(e) => return Err(e)
  }
  let (preload_realm, renderer_realm) = match new_document() {
    Ok(doc) => doc
    Err(e) => {
      let _ = self.gpui_host.destroy_window(gpui_window)
      return Err(e)
    }
  }
  let (native_w, native_h, initial_scale) = self.gpui_host.window_metrics(gpui_window)
  let actual_w = if native_w > 0.0 && !native_w.is_nan() && !native_w.is_inf() {
    native_w
  } else {
    width
  }
  let actual_h = if native_h > 0.0 && !native_h.is_nan() && !native_h.is_inf() {
    native_h
  } else {
    height
  }
  let id = self.next_window_id
  self.next_window_id = id + 1UL
  self.gpui_to_window_id.set(gpui_window.value(), id)
  self.windows.set(id, {
    id,
    gpui_window,
    surface_w: clamp_surface_dim(actual_w),
    surface_h: clamp_surface_dim(actual_h),
    last_capture_w: 0,
    last_capture_h: 0,
    last_capture_rgba: None,
    preload_realm: Some(preload_realm),
    renderer_realm: Some(renderer_realm),
    bridge_installed: false,
    bridge_token: "",
    flushing_bridge: false,
    layout: @display_list.LiveDomLayout::new(actual_w, actual_h),
    css: [],
    dom_ime: DomImeState::new(),
    document_started: false,
    ipc_document: 0UL,
    ipc_pending: Map([]),
    current_url: "",
    closed: false,
    redraw_pending: false,
    x11_frame_pending: false,
    layout_resync_pending: false,
    frame_trace: FrameTrace::from_env(),
    visible,
    focused: false,
    scale_factor: initial_scale,
    surface_generation: 1UL,
  })
  Ok(id)
}

///|
/// Show or hide a BrowserWindow's native visibility state without destroying
/// its surface, realms, or window identity.
pub fn ElectronV2Runtime::window_set_visible(
  self : ElectronV2Runtime,
  window_id : UInt64,
  visible : Bool,
) -> Result[Unit, String] {
  match self.windows.get(window_id) {
    None => Err("unknown BrowserWindow id")
    Some(win) => {
      if win.closed {
        return Err("cannot change visibility of closed BrowserWindow")
      }
      match self.gpui_host.set_visible(win.gpui_window, visible) {
        Ok(_) => {
          win.surface_generation = win.surface_generation + 1UL
          win.visible = visible
          if !visible {
            win.focused = false
            win.x11_frame_pending = false
            if self.focused_window_id == Some(window_id) {
              self.focused_window_id = None
            }
          }
          Ok(())
        }
        Err(e) => Err(e)
      }
    }
  }
}

///|
pub fn ElectronV2Runtime::window_is_visible(
  self : ElectronV2Runtime,
  window_id : UInt64,
) -> Bool {
  match self.windows.get(window_id) {
    Some(win) => !win.closed && win.visible
    None => false
  }
}

///|
pub fn ElectronV2Runtime::window_is_focused(
  self : ElectronV2Runtime,
  window_id : UInt64,
) -> Bool {
  match self.windows.get(window_id) {
    Some(win) => !win.closed && win.visible && win.focused
    None => false
  }
}

///|
pub fn ElectronV2Runtime::window_surface_generation(
  self : ElectronV2Runtime,
  window_id : UInt64,
) -> UInt64 {
  match self.windows.get(window_id) {
    Some(win) => win.surface_generation
    None => 0UL
  }
}

///|
pub fn ElectronV2Runtime::window_scale_factor(
  self : ElectronV2Runtime,
  window_id : UInt64,
) -> Double {
  match self.windows.get(window_id) {
    Some(win) => {
      let s = self.gpui_host.window_scale(win.gpui_window)
      if s > 0.0 && !s.is_nan() && !s.is_inf() {
        win.scale_factor = s
      }
      win.scale_factor
    }
    None => 1.0
  }
}

///|
pub fn ElectronV2Runtime::focused_window_id(
  self : ElectronV2Runtime,
) -> UInt64? {
  self.focused_window_id
}

///|
pub fn ElectronV2Runtime::stale_events_dropped(
  self : ElectronV2Runtime,
) -> Int {
  self.stale_events_dropped
}

///|
/// Update a BrowserWindow's native window title.
pub fn ElectronV2Runtime::window_set_title(
  self : ElectronV2Runtime,
  window_id : UInt64,
  title : String,
) -> Result[Unit, String] {
  match self.windows.get(window_id) {
    None => Err("unknown BrowserWindow id")
    Some(win) => self.gpui_host.set_title(win.gpui_window, title)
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
fn ElectronV2Runtime::render_window_scene(
  self : ElectronV2Runtime,
  win : ManagedWindow,
  target_w : Int,
  target_h : Int,
  capture : Bool,
) -> Result[Int, String] {
  // A new render supersedes any deferred scene, including on navigation.
  if !capture {
    win.redraw_pending = false
    win.last_capture_rgba = None
  }
  if !capture && win.frame_trace is Some(trace) {
    trace.prepare(win.layout)
  }
  let dl = win.layout.ensure_layout()
  if target_w != win.surface_w || target_h != win.surface_h {
    match self.gpui_host.set_size(win.gpui_window, target_w, target_h) {
      Ok(_) => {
        win.surface_w = target_w
        win.surface_h = target_h
      }
      Err(e) => return Err(e)
    }
  }
  // X11 cannot accept another frame for this window until we consume
  // FrameCompleted. Keep layout and surface sizing synchronous, but don't
  // convert the scene and upload its images only to get Busy. The owner
  // will submit the latest layout on completion. Captures are synchronous.
  if !capture && win.x11_frame_pending {
    win.redraw_pending = true
    return Ok(dl.cmds.length())
  }
  // Registered images share the Linux upload budget with transient
  // scene resources. Keep the standard text path if any are registered.
  let linux = self.gpui_host is (Headless(_) | X11(_) | Wayland(_))
  let scale = self.gpui_host.window_scale(win.gpui_window)
  if scale > 0.0 && !scale.is_nan() && !scale.is_inf() {
    win.scale_factor = scale
  }
  let converted = match
    @display_list_gpui.display_list_to_scene(
      dl,
      target_w.to_double(),
      target_h.to_double(),
      scale=win.scale_factor,
      // Electron's default BrowserWindow canvas is opaque white. Composite
      // transparent document and page colors over it, including on resize.
      background=0xffffffffU,
      web_paint=linux,
      web_text=linux && self.next_image_id == 1U,
    ) {
    Ok(c) => c
    Err(e) => return Err(e)
  }
  if !capture && converted.snapshot.items().is_empty() {
    return Ok(dl.cmds.length())
  }
  // Frame-local images are uploaded on every presentation, including
  // deferred redraws. Do not let unused slots from an earlier, larger
  // scene consume the next window's budget. Registered ids use bit 63.
  defer {
    for img in converted.images {
      match self.gpui_host {
        Headless(h) => ignore(h.release_image(img.resource_id))
        X11(h) => ignore(h.release_image(img.resource_id))
        Wayland(h) => ignore(h.release_image(img.resource_id))
        Macos(_, _) => ()
      }
    }
  }
  for img in converted.images {
    match
      self.gpui_host.upload_image(
        img.resource_id,
        img.frame_index,
        img.width,
        img.height,
        img.rgba,
      ) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
  }
  if capture {
    match self.gpui_host.present_and_capture(win.gpui_window, converted.snapshot) {
      Ok((cw, ch, rgba)) => {
        win.x11_frame_pending = self.gpui_host is (X11(_) | Wayland(_))
        win.last_capture_w = cw
        win.last_capture_h = ch
        win.last_capture_rgba = Some(rgba)
        Ok(dl.cmds.length())
      }
      Err(e) => Err(e)
    }
  } else {
    match self.gpui_host.present(win.gpui_window, converted.snapshot) {
      Ok(status) => {
        // X11 and Wayland release their frame fence only when the UI pump
        // consumes FrameCompleted. Retrying synchronously would block it.
        win.redraw_pending = status is Deferred
        win.x11_frame_pending = status is Presented &&
          self.gpui_host is (X11(_) | Wayland(_))
        if status is Presented && win.frame_trace is Some(trace) {
          if trace.submitted(win.id, win.layout) is Some(line) {
            println(line)
          }
        }
        Ok(dl.cmds.length())
      }
      Err(e) =>
        Err(
          "\{e} (cmds=\{dl.cmds.length()} items=\{converted.snapshot.items().length()} images=\{converted.images.length()} clips=\{converted.snapshot.clip_chains().length()} visible=\{win.visible})",
        )
    }
  }
}

///|
/// Submit the window's Crater DisplayList to its `gpui.mbt` window.
pub fn ElectronV2Runtime::window_render_to_gpui(
  self : ElectronV2Runtime,
  window_id : UInt64,
) -> Result[Int, String] {
  match self.windows.get(window_id) {
    None => Err("unknown BrowserWindow id")
    Some(win) => {
      let target_w = clamp_surface_dim(win.layout.viewport_w)
      let target_h = clamp_surface_dim(win.layout.viewport_h)
      let capture = self.gpui_host is Headless(_)
      self.render_window_scene(win, target_w, target_h, capture)
    }
  }
}

///|
/// Capture the window's rendered RGBA8 framebuffer from `gpui.mbt` (for headless diffing).
pub fn ElectronV2Runtime::window_capture_rgba(
  self : ElectronV2Runtime,
  window_id : UInt64,
  width : Int,
  height : Int,
) -> Result[FixedArray[Byte], String] {
  if width <= 0 || height <= 0 {
    return Err("invalid capture dimensions")
  }
  match self.windows.get(window_id) {
    None => Err("unknown BrowserWindow id")
    Some(win) => {
      match win.last_capture_rgba {
        Some(buf) if win.last_capture_w == width && win.last_capture_h == height =>
          return Ok(buf)
        _ => ()
      }
      match self.render_window_scene(win, width, height, true) {
        Err(e) => Err(e)
        Ok(_) =>
          match win.last_capture_rgba {
            Some(buf) if win.last_capture_w == width && win.last_capture_h == height =>
              Ok(buf)
            _ => Err("gpui capture dimensions mismatch")
          }
      }
    }
  }
}

///|
fn ElectronV2Runtime::resume_redraw(
  self : ElectronV2Runtime,
  win : ManagedWindow,
) -> Unit {
  win.x11_frame_pending = false
  if win.redraw_pending && !win.closed {
    match self.window_render_to_gpui(win.id) {
      Ok(_) => ()
      Err(e) => println("emoon: deferred redraw id=\{win.id} failed: \{e}")
    }
  }
}

///|
/// Present the window immediately, recording backpressure so a later
/// FrameCompleted can resume it. Used for resize and scroll-driven redraws.
fn ElectronV2Runtime::redraw_window(
  self : ElectronV2Runtime,
  win : ManagedWindow,
) -> Unit {
  match self.window_render_to_gpui(win.id) {
    Ok(_) => ()
    Err(e) => println("emoon: immediate redraw id=\{win.id} failed: \{e}")
  }
}

///|
/// Commit scroll and size changes before ResizeObserver and paint. The
/// optional trace and renderer consume the same layout, including clipping.
pub fn ManagedWindow::sync_scroll_metrics(self : ManagedWindow) -> Bool {
  if self.frame_trace is Some(trace) { trace.prepare(self.layout) }
  ignore(self.layout.ensure_layout())
  self.dom_ime.scroll_to(self.layout.scroll_x,self.layout.scroll_y)
  let rows = self.layout.scroll_metrics().stringify()
  let script = "typeof __emoonScrollMetrics === 'function' && __emoonScrollMetrics(" + rows + ")"
  self.renderer_eval_json(script, "<scroll>") == Some("true")
}

///|
/// Decode the reserved GPUI X11 motion carrier. Genuine core X11 motion
/// coordinates are signed 16-bit values, so no actual motion can alias it.
fn x11_leave_coordinate(x : Double) -> Double? {
  let coordinate = x + 16777216.0
  if coordinate >= -32768.0 && coordinate <= 32767.0 && coordinate == coordinate.floor() {
    Some(coordinate)
  } else {
    None
  }
}

fn ElectronV2Runtime::wait_frame_ready(
  self : ElectronV2Runtime,
  win : ManagedWindow,
) -> Unit {
  if !(self.gpui_host is Wayland(_)) {
    return
  }
  let mut attempts = 0
  while win.x11_frame_pending && !win.closed && attempts < 40 {
    attempts = attempts + 1
    ignore(self.poll_event_with_timeout(50))
  }
}

///|
/// Capture the window's rendered RGBA8 framebuffer along with its physical
/// pixel dimensions (accounting for HiDPI scale=2 on Wayland).
pub fn ElectronV2Runtime::window_capture_frame(
  self : ElectronV2Runtime,
  window_id : UInt64,
  width : Int,
  height : Int,
) -> Result[(Int, Int, FixedArray[Byte]), String] {
  if width <= 0 || height <= 0 {
    return Err("invalid capture dimensions")
  }
  match self.windows.get(window_id) {
    None => Err("unknown BrowserWindow id")
    Some(win) => {
      self.wait_frame_ready(win)
      match self.render_window_scene(win, width, height, true) {
        Err(e) => Err(e)
        Ok(_) =>
          match win.last_capture_rgba {
            Some(buf) if win.last_capture_w > 0 && win.last_capture_h > 0 =>
              Ok((win.last_capture_w, win.last_capture_h, buf))
            _ => Err("gpui capture produced empty frame")
          }
      }
    }
  }
}

///|
/// Pure stale-event filter: blocks delayed native events for destroyed,
/// unknown, or closed windows, and blocks delayed input/focus-in events for
/// hidden windows while preserving show/resize/scale/frame completion events.
fn is_stale_window_event(
  win : ManagedWindow?,
  gpui_destroyed : Bool,
  kind : @platform.EventKind,
) -> Bool {
  if kind is ExitRequested {
    return false
  }
  if gpui_destroyed {
    return true
  }
  match win {
    None => true
    Some(w) => {
      if w.closed {
        return true
      }
      if !w.visible {
        match kind {
          Input(_) | FocusChanged(true) => return true
          _ => ()
        }
      }
      false
    }
  }
}

///|
/// Non-blocking poll for the next actionable native window/input event.
pub fn ElectronV2Runtime::poll_event(self : ElectronV2Runtime) -> NativeEvent? {
  self.poll_event_with_timeout(0)
}

///|
fn ElectronV2Runtime::poll_event_with_timeout(
  self : ElectronV2Runtime,
  timeout_ms : Int32,
) -> NativeEvent? {
  if self.shutting_down {
    return None
  }
  let mut steps = 0
  while steps < 64 {
    steps = steps + 1
    let wait_ms = if steps == 1 { timeout_ms } else { 0 }
    match self.gpui_host.next_event(wait_ms) {
      Ok(Some(ev)) => {
        let gpui_id = ev.window().value()
        let gpui_destroyed = self.destroyed_gpui_windows.contains(gpui_id)
        let win_id_opt = self.gpui_to_window_id.get(gpui_id)
        let win_opt = match win_id_opt {
          Some(id) => self.windows.get(id)
          None => None
        }
        if is_stale_window_event(win_opt, gpui_destroyed, ev.kind()) {
          self.stale_events_dropped = self.stale_events_dropped + 1
          continue
        }
        let win_id = win_id_opt.unwrap_or(0UL)
        match ev.kind() {
          Input(PointerMoved(position~)) => {
            // The emoon X11 adapter forwards genuine LeaveNotify in an
            // impossible coordinate range through GPUI's existing queue.
            // Decode before it reaches hit testing or DOM listeners.
            if self.gpui_host is X11(_) &&
              x11_leave_coordinate(position.x()) is Some(x) {
              return Some({
                window_id: win_id,
                kind: 9,
                x,
                y: position.y(),
                button: 0,
                key_flags: 0,
              })
            }
            return Some({
              window_id: win_id,
              kind: 2,
              x: position.x(),
              y: position.y(),
              button: 0,
              key_flags: 0,
            })
          }
          Input(PointerButtonPressed(position~, button~, ..)) =>
            return Some({
              window_id: win_id,
              kind: 1,
              x: position.x(),
              y: position.y(),
              button: mouse_button_to_int(button),
              key_flags: 0,
            })
          Input(KeyPressed(key~, modifiers~, repeat~)) => {
            if modifiers.control() &&
              !modifiers.alt() &&
              !modifiers.meta() &&
              (key == @primitives.Character("q") || key == @primitives.Character("Q")) {
              return Some({
                window_id: win_id,
                kind: 7,
                x: 0.0,
                y: 0.0,
                button: 0,
                key_flags: 0,
              })
            }
            let sym = key_to_x11_keysym(key)
            if sym != 0 {
              return Some({
                window_id: win_id,
                kind: 3,
                x: 0.0,
                y: 0.0,
                button: sym,
                key_flags: (if modifiers.shift() { 1 } else { 0 }) +
                  (if modifiers.control() { 2 } else { 0 }) +
                  (if modifiers.alt() { 4 } else { 0 }) +
                  (if modifiers.meta() { 8 } else { 0 }) +
                  (if repeat { 16 } else { 0 }),
              })
            }
          }
          CloseRequested =>
            return Some({
              window_id: win_id,
              kind: 4,
              x: 0.0,
              y: 0.0,
              button: 0,
              key_flags: 0,
            })
          ExitRequested =>
            return Some({
              window_id: win_id,
              kind: 7,
              x: 0.0,
              y: 0.0,
              button: 0,
              key_flags: 0,
            })
          Input(Scroll(position~, delta~, ..)) => {
            match self.windows.get(win_id) {
              Some(win) => {
                // GPUI X11 represents a discrete button tick as 40. Chromium
                // scrolls three such lines. Keep continuous backends in pixels.
                let discrete = self.gpui_host is X11(_)
                let factor = if discrete { 3.0 } else { 1.0 }
                let dx = delta.x() * factor
                let dy = delta.y() * factor
                let x = position.x()
                let y = position.y()
                if win.frame_trace is Some(trace) { trace.wheel(x,y,dx,dy) }
                let target = win.layout.wheel_target(x,y)
                let script = "typeof __emoonWheel === 'function' ? __emoonWheel(\{target},\{x},\{y},\{dx},\{dy}) : null"
                let allow = win.renderer_eval_json(script, "<wheel>")
                if allow != Some("false") {
                  ignore(win.layout.wheel(x, y, dx, dy, discrete~))
                }
                if allow is Some("true"|"false") {
                  ignore(win.perform_microtask_checkpoint())
                  // The DOM host must flush scroll listeners before presenting
                  // the frame. Bare windows without the shim redraw directly.
                  return Some({ window_id:win_id,kind:8,x,y,button:0,key_flags:0 })
                }
                win.dom_ime.scroll_to(win.layout.scroll_x,win.layout.scroll_y)
                self.redraw_window(win)
              }
              None => ()
            }
          }
          Resized(width~, height~) =>
            match self.windows.get(win_id) {
              Some(win) => {
                win.layout.set_viewport(width, height)
                if win.layout.dirty && win.renderer_eval_json("typeof __emoonLayoutSnapshot === 'function'", "<resize>") == Some("true") {
                  return Some({ window_id:win_id,kind:8,x:0,y:0,button:0,key_flags:0 })
                }
                self.redraw_window(win)
              }
              None => ()
            }
          FrameCompleted =>
            match self.windows.get(win_id) {
              Some(win) => self.resume_redraw(win)
              None => ()
            }
          FocusChanged(focused) =>
            match self.windows.get(win_id) {
              Some(win) => {
                if focused {
                  for _, other in self.windows {
                    if other.id != win.id {
                      other.focused = false
                    }
                  }
                  win.focused = true
                  self.focused_window_id = Some(win.id)
                } else {
                  win.focused = false
                  if self.focused_window_id == Some(win.id) {
                    self.focused_window_id = None
                  }
                }
              }
              None => ()
            }
          VisibilityChanged(visible) =>
            match self.windows.get(win_id) {
              Some(win) =>
                // Compositor/X11 occlusion notifications (e.g. X11 VisibilityFullyObscured
                // when another window overlaps) must not override explicit app show/hide
                // state (`win.visible`) or drop keyboard/pointer input on a mapped window.
                if !visible && !win.visible && win.focused {
                  win.focused = false
                  if self.focused_window_id == Some(win.id) {
                    self.focused_window_id = None
                  }
                }
              None => ()
            }
          ScaleChanged =>
            match self.windows.get(win_id) {
              Some(win) => {
                let scale_factor = ev.scale()
                if !scale_factor.is_nan() &&
                  !scale_factor.is_inf() &&
                  scale_factor > 0.0 {
                  win.scale_factor = scale_factor
                  self.redraw_window(win)
                }
              }
              None => ()
            }
          _ => ()
        }
      }
      _ => return None
    }
  }
  None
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
/// Forward accepted preedit state to the renderer DOM shim as composition
/// events. A renderer without the shim (older fixture/stub) is ignored.
fn ManagedWindow::sync_ime_preedit(self : ManagedWindow, preedit : String) -> Unit {
  let script = "typeof __emoonImeUpdate === 'function' && __emoonImeUpdate(" +
    Json::string(preedit).stringify() +
    ")"
  ignore(self.renderer_eval_json(script, "<ime-update>"))
  ignore(self.perform_microtask_checkpoint())
}

///|
/// Forward the committed IME text to the renderer DOM shim so the active
/// editable element receives compositionend plus one text insertion.
fn ManagedWindow::sync_ime_commit(self : ManagedWindow, committed : String) -> Unit {
  let script = "typeof __emoonImeCommit === 'function' && __emoonImeCommit(" +
    Json::string(committed).stringify() +
    ")"
  ignore(self.renderer_eval_json(script, "<ime-commit>"))
  ignore(self.perform_microtask_checkpoint())
}

///|
/// Update active IME preedit text and sync cursor rect with `gpui.mbt`.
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
      win.sync_ime_preedit(preedit)
      let h = if cursor_h > 0.0 { cursor_h } else { 1.0 }
      // Candidate placement is advisory: a backend without a candidate window
      // (e.g. X11) must not discard the accepted preedit composition state.
      match @primitives.Rect::new(cursor_x, cursor_y, 1.0, h) {
        Ok(rect) =>
          match self.gpui_host.set_candidate_rect(win.gpui_window, rect) {
            Ok(_) => Ok(())
            Err(_) => Ok(())
          }
        Err(_) => Ok(())
      }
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
      win.sync_ime_commit(committed)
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
      let _ = self.gpui_host.wake()
      Ok(())
    }
  }
}

///|
/// Expose a frozen Preload API object to the window's Renderer Realm via serialized contextBridge.
pub fn ElectronV2Runtime::expose_in_main_world(
  self : ElectronV2Runtime,
  window_id : UInt64,
  api_key : String,
  descriptor_json : String,
) -> Result[Unit, String] {
  match self.windows.get(window_id) {
    None => Err("unknown BrowserWindow id")
    Some(win) => win.expose_serialized_bridge(api_key, descriptor_json)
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
/// Release one BrowserWindow's document, IPC bookkeeping and `gpui.mbt`
/// window. The owner remains usable for every other window.
pub fn ElectronV2Runtime::destroy_window(
  self : ElectronV2Runtime,
  id : UInt64,
) -> Result[Unit, String] {
  match self.windows.get(id) {
    Some(win) => {
      win.closed = true
      win.visible = false
      win.focused = false
      win.surface_generation = win.surface_generation + 1UL
      if self.focused_window_id == Some(id) {
        self.focused_window_id = None
      }
      self.destroyed_gpui_windows.set(
        win.gpui_window.value(),
        win.surface_generation,
      )
      let _ = win.discard_document()
      let _ = self.gpui_host.destroy_window(win.gpui_window)
      self.gpui_to_window_id.remove(win.gpui_window.value())
      self.windows.remove(id)
      Ok(())
    }
    None => Ok(())
  }
}

///|
/// Return the active `gpui.mbt` backend name (`"gpui-headless-egl"` or `"gpui-x11"`).
pub fn ElectronV2Runtime::gpui_backend_name(
  self : ElectronV2Runtime,
) -> Result[String, String] {
  Ok(self.gpui_host.backend_name())
}

///|
/// Register an RGBA8 image buffer in the `gpui.mbt` GPU texture registry.
pub fn ElectronV2Runtime::register_image(
  self : ElectronV2Runtime,
  rgba : Bytes,
  width : Int,
  height : Int,
) -> Result[UInt, String] {
  if self.shutting_down {
    return Err("runtime is shutting down")
  }
  if width <= 0 || height <= 0 || rgba.length() != width * height * 4 {
    return Err("invalid RGBA8 image dimensions or byte length")
  }
  let img_id = self.next_image_id
  self.next_image_id = img_id + 1U
  let resource_id = 0x8000_0000_0000_0000UL | img_id.to_uint64()
  match self.gpui_host.upload_image(resource_id, 0, width, height, rgba) {
    Ok(_) => Ok(img_id)
    Err(e) => Err(e)
  }
}

///|
/// Ordered teardown:
/// 1. Reject new requests (`shutting_down = true`)
/// 2. Invalidate scoped session credentials
/// 3. Revoke Preload/Renderer handles & destroy window realms/GPUI windows
/// 4. Stop `gpui.mbt` host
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
      let _ = self.gpui_host.destroy_window(win.gpui_window)
      win.closed = true
    }
  }
  self.windows.clear()
  self.gpui_to_window_id.clear()
  self.destroyed_gpui_windows.clear()
  self.focused_window_id = None
  active_gpui_host.val = None
  let _ = self.gpui_host.stop()
  Ok(())
}
