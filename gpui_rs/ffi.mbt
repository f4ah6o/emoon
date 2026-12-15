///|
/// Opaque handle to a native window owned by the Rust GPUI OS main thread.
#derive(Eq)
pub struct GpuiWindow {
  raw : UInt64
}

///|
extern "C" fn c_gpui_init() -> Int = "emoon_mbt_gpui_init"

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
  c_gpui_native_theme_is_dark() != 0
}

///|
#borrow(cmds_buf)
extern "C" fn c_gpui_window_submit_display_list(
  win : UInt64,
  cmds_buf : Bytes,
  count : Int,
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
pub fn GpuiWindow::submit_display_list_bytes(
  self : GpuiWindow,
  cmds_buf : Bytes,
  count : Int,
) -> Result[Unit, String] {
  if c_gpui_window_submit_display_list(self.raw, cmds_buf, count) == 0 {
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
