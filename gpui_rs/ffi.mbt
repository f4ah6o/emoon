///|
/// Opaque handle to a native window owned by the Rust GPUI OS main thread.
#derive(Eq)
pub struct GpuiWindow {
  raw : UInt64
}

///|
extern "C" fn c_gpui_init() -> Int = "emoon_mbt_gpui_init"

///|
extern "C" fn c_gpui_init_native(native : Int) -> Int = "emoon_mbt_gpui_init_native"

///|
extern "C" fn c_gpui_shutdown() -> Int = "emoon_mbt_gpui_shutdown"

///|
#borrow(title)
extern "C" fn c_gpui_window_create(
  title : Bytes,
  title_len : Int,
  width : Double,
  height : Double,
) -> UInt64 = "emoon_mbt_gpui_window_create"

///|
extern "C" fn c_gpui_window_destroy(win : UInt64) -> Int = "emoon_mbt_gpui_window_destroy"

///|
#borrow(title)
extern "C" fn c_gpui_window_set_title(
  win : UInt64,
  title : Bytes,
  title_len : Int,
) -> Int = "emoon_mbt_gpui_window_set_title"

///|
extern "C" fn c_gpui_wakeup() -> Int = "emoon_mbt_gpui_wakeup"

///|
extern "C" fn c_gpui_wakeup_count() -> UInt64 = "emoon_mbt_gpui_wakeup_count"

///|
#borrow(data)
extern "C" fn c_gpui_clipboard_write(data : Bytes, len : Int) -> Int = "emoon_mbt_gpui_clipboard_write"

///|
extern "C" fn c_gpui_native_theme_is_dark() -> Int = "emoon_mbt_gpui_native_theme_is_dark"

///|
pub fn gpui_init() -> Result[Unit, String] {
  if c_gpui_init() == 0 {
    Ok(())
  } else {
    Err("emoon_gpui_init failed")
  }
}

///|
pub fn gpui_init_native(native : Bool) -> Result[Unit, String] {
  if c_gpui_init_native(if native { 1 } else { 0 }) == 0 {
    Ok(())
  } else {
    Err("emoon_gpui_init_native failed")
  }
}

///|
pub fn shutdown() -> Result[Unit, String] {
  if c_gpui_shutdown() == 0 {
    Ok(())
  } else {
    Err("emoon_gpui_shutdown failed")
  }
}

///|
pub fn window_create(
  title : String,
  width : Double,
  height : Double,
) -> Result[GpuiWindow, String] {
  let bytes = @utf8.encode(title)
  let raw = c_gpui_window_create(bytes, bytes.length(), width, height)
  if raw == 0UL {
    Err("emoon_gpui_window_create failed")
  } else {
    Ok({ raw, })
  }
}

///|
pub fn GpuiWindow::set_title(
  self : GpuiWindow,
  title : String,
) -> Result[Unit, String] {
  let bytes = @utf8.encode(title)
  if c_gpui_window_set_title(self.raw, bytes, bytes.length()) == 0 {
    Ok(())
  } else {
    Err("emoon_gpui_window_set_title failed")
  }
}

///|
pub fn GpuiWindow::destroy(self : GpuiWindow) -> Result[Unit, String] {
  if c_gpui_window_destroy(self.raw) == 0 {
    Ok(())
  } else {
    Err("emoon_gpui_window_destroy failed")
  }
}

///|
extern "C" fn c_gpui_window_set_visible(win : UInt64, visible : Int) -> Int = "emoon_mbt_gpui_window_set_visible"

///|
pub fn GpuiWindow::set_visible(self : GpuiWindow, visible : Bool) -> Result[Unit, String] {
  if c_gpui_window_set_visible(self.raw, if visible { 1 } else { 0 }) == 0 {
    Ok(())
  } else {
    Err("emoon_gpui_window_set_visible failed")
  }
}

///|
extern "C" fn c_gpui_poll_event() -> Int = "emoon_mbt_gpui_poll_event"

///|
extern "C" fn c_gpui_event_window() -> UInt64 = "emoon_mbt_gpui_event_window"

///|
extern "C" fn c_gpui_event_kind() -> Int = "emoon_mbt_gpui_event_kind"

///|
extern "C" fn c_gpui_event_x() -> Double = "emoon_mbt_gpui_event_x"

///|
extern "C" fn c_gpui_event_y() -> Double = "emoon_mbt_gpui_event_y"

///|
extern "C" fn c_gpui_event_button() -> Int = "emoon_mbt_gpui_event_button"

///|
pub struct NativeEvent {
  window_id : UInt64
  kind : Int
  x : Double
  y : Double
  button : Int
}

///|
/// Poll one native window event. Kinds: 1 press, 2 release, 3 key press,
/// 4 close request, 5 expose, 6 configure.
pub fn poll_event() -> NativeEvent? {
  if c_gpui_poll_event() == 1 {
    Some({
      window_id: c_gpui_event_window(),
      kind: c_gpui_event_kind(),
      x: c_gpui_event_x(),
      y: c_gpui_event_y(),
      button: c_gpui_event_button(),
    })
  } else {
    None
  }
}

///|
pub fn wakeup() -> Result[Unit, String] {
  if c_gpui_wakeup() == 0 {
    Ok(())
  } else {
    Err("emoon_gpui_wakeup failed")
  }
}

///|
pub fn wakeup_count() -> UInt64 {
  c_gpui_wakeup_count()
}

///|
pub fn clipboard_write(text : String) -> Result[Unit, String] {
  let bytes = @utf8.encode(text)
  if c_gpui_clipboard_write(bytes, bytes.length()) == 0 {
    Ok(())
  } else {
    Err("emoon_gpui_clipboard_write failed")
  }
}

///|
pub fn native_theme_is_dark() -> Bool {
  match @env.get_env_var("EMOON_COLOR_SCHEME") {
    Some("light") => false
    Some("dark") => true
    _ => c_gpui_native_theme_is_dark() != 0
  }
}

///|
#borrow(cmds_buf, text_pool)
extern "C" fn c_gpui_window_submit_display_list(
  win : UInt64,
  cmds_buf : Bytes,
  count : Int,
  text_pool : Bytes,
  text_pool_len : Int,
) -> Int = "emoon_mbt_gpui_window_submit_display_list"

///|
extern "C" fn c_gpui_window_set_ime_state(
  win : UInt64,
  composing : Int,
  cursor_x : Double,
  cursor_y : Double,
  cursor_h : Double,
) -> Int = "emoon_mbt_gpui_window_set_ime_state"

///|
#borrow(out_rgba)
extern "C" fn c_gpui_window_capture_rgba(
  win : UInt64,
  out_rgba : FixedArray[Byte],
  out_len : Int,
) -> Int = "emoon_mbt_gpui_window_capture_rgba"

///|
pub fn GpuiWindow::submit_display_list_bytes(
  self : GpuiWindow,
  cmds_buf : Bytes,
  count : Int,
  text_pool : Bytes,
) -> Result[Unit, String] {
  if c_gpui_window_submit_display_list(
      self.raw,
      cmds_buf,
      count,
      text_pool,
      text_pool.length(),
    ) == 0 {
    Ok(())
  } else {
    Err("emoon_gpui_window_submit_display_list failed")
  }
}

///|
pub fn GpuiWindow::set_ime_state(
  self : GpuiWindow,
  composing : Bool,
  cursor_x : Double,
  cursor_y : Double,
  cursor_h : Double,
) -> Result[Unit, String] {
  let flag = if composing { 1 } else { 0 }
  if c_gpui_window_set_ime_state(self.raw, flag, cursor_x, cursor_y, cursor_h) == 0 {
    Ok(())
  } else {
    Err("emoon_gpui_window_set_ime_state failed")
  }
}

///|
/// Capture the latest rendered DisplayList into an RGBA8 buffer (`width * height * 4` bytes)
/// for headless visual regression testing (`vlmkit`).
pub fn GpuiWindow::capture_rgba(
  self : GpuiWindow,
  width : Int,
  height : Int,
) -> Result[FixedArray[Byte], String] {
  let size = width * height * 4
  let buf = FixedArray::make(size, b'\x00')
  let written = c_gpui_window_capture_rgba(self.raw, buf, size)
  if written == size {
    Ok(buf)
  } else {
    Err("emoon_gpui_window_capture_rgba failed with code " + written.to_string())
  }
}

///|
#borrow(rgba)
extern "C" fn c_gpui_image_register(
  rgba : Bytes,
  rgba_len : Int,
  width : UInt,
  height : UInt,
) -> UInt = "emoon_mbt_gpui_image_register"

///|
#borrow(out_buf)
extern "C" fn c_gpui_backend_name(
  out_buf : FixedArray[Byte],
  out_len : Int,
) -> Int = "emoon_mbt_gpui_backend_name"

///|
/// Register an RGBA8 image buffer with the GPUI backend and return its non-zero image_id.
pub fn image_register(
  rgba : Bytes,
  width : Int,
  height : Int,
) -> Result[UInt, String] {
  let id = c_gpui_image_register(
    rgba,
    rgba.length(),
    width.reinterpret_as_uint(),
    height.reinterpret_as_uint(),
  )
  if id == 0U {
    Err("emoon_gpui_image_register failed")
  } else {
    Ok(id)
  }
}

///|
/// Return the active WindowBackend name (`"headless-rgba8"` or `"zed-gpui"`).
pub fn backend_name() -> Result[String, String] {
  let buf = FixedArray::make(64, b'\x00')
  let n = c_gpui_backend_name(buf, 64)
  if n <= 0 {
    return Err("emoon_gpui_backend_name failed with code " + n.to_string())
  }
  let out = Bytes::makei(n, fn(i) { buf[i] })
  Ok(@utf8.decode_lossy(out[:]))
}
