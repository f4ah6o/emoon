///|
/// P1 Electron API surface (Spec Section 4: dialog, shell, Menu, clipboard,
/// nativeTheme, nativeImage, powerMonitor, Tray).
/// Implemented bindings delegate to Rust GPUI; unimplemented OS hooks return
/// explicit diagnostic errors naming the Electron module and method.
pub fn clipboard_write_text(text : String) -> Result[Unit, String] {
  @gpui_rs.clipboard_write(text)
}

///|
pub fn native_theme_should_use_dark_colors() -> Bool {
  @gpui_rs.native_theme_is_dark()
}

///|
pub fn dialog_show_open_dialog() -> Result[Unit, String] {
  unimplemented_electron_api("dialog", "showOpenDialog")
}

///|
pub fn shell_open_external(url : String) -> Result[Unit, String] {
  if !url.has_prefix("https://") && !url.has_prefix("http://") {
    return Err("shell.openExternal rejected non-http(s) URL")
  }
  unimplemented_electron_api("shell", "openExternal")
}

///|
pub fn tray_create() -> Result[Unit, String] {
  unimplemented_electron_api("Tray", "constructor")
}
