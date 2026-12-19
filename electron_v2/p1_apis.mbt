///|
let clipboard_store : Ref[String] = { val: "" }

///|
/// P1 Electron API surface (Spec Section 4 & 6 A04: dialog, shell, Menu,
/// clipboard, nativeTheme, powerMonitor, Tray).
pub fn clipboard_write_text(text : String) -> Result[Unit, String] {
  clipboard_store.val = text
  match active_gpui_host.val {
    Some(host) => host.write_clipboard(text)
    None => Ok(())
  }
}

///|
pub fn native_theme_should_use_dark_colors() -> Bool {
  @display_list.native_theme_is_dark()
}

///|
#derive(Eq, Debug)
pub(all) struct MessageBoxRequest {
  title : String
  message : String
  buttons : Array[String]
}

///|
#derive(Eq, Debug)
pub(all) struct MessageBoxResult {
  response : Int
  cancelled : Bool
}

///|
#derive(Eq, Debug)
pub(all) struct MenuItemSpec {
  id : String
  label : String
  accelerator : String
  enabled : Bool
}

///|
#derive(Eq, Debug)
pub(all) enum PowerEvent {
  Suspend
  Resume
  LockScreen
  UnlockScreen
}

///|
/// Pluggable P1 Desktop Services registry (supports both OS backends and
/// deterministic A04 permission-prompt acceptance tests).
pub struct DesktopP1Services {
  mut message_box_handler : ((MessageBoxRequest) -> MessageBoxResult)?
  mut open_external_handler : ((String) -> Result[Unit, String])?
  menu_items : Array[MenuItemSpec]
  power_log : Array[PowerEvent]
}

///|
pub fn DesktopP1Services::new() -> DesktopP1Services {
  {
    message_box_handler: None,
    open_external_handler: None,
    menu_items: [],
    power_log: [],
  }
}

///|
pub fn DesktopP1Services::set_message_box_handler(
  self : DesktopP1Services,
  handler : (MessageBoxRequest) -> MessageBoxResult,
) -> Unit {
  self.message_box_handler = Some(handler)
}

///|
pub fn DesktopP1Services::show_message_box(
  self : DesktopP1Services,
  req : MessageBoxRequest,
) -> Result[MessageBoxResult, String] {
  match self.message_box_handler {
    Some(h) => Ok(h(req))
    None => Err("emoon: unimplemented Electron API 'dialog.showMessageBox' (no OS handler attached)")
  }
}

///|
pub fn DesktopP1Services::set_open_external_handler(
  self : DesktopP1Services,
  handler : (String) -> Result[Unit, String],
) -> Unit {
  self.open_external_handler = Some(handler)
}

///|
/// Validate and open an external URL (strictly http:// or https:// only).
pub fn DesktopP1Services::open_external(
  self : DesktopP1Services,
  url : String,
) -> Result[Unit, String] {
  if !url.has_prefix("https://") && !url.has_prefix("http://") {
    return Err("shell.openExternal rejected non-http(s) URL")
  }
  match self.open_external_handler {
    Some(h) => h(url)
    None => unimplemented_electron_api("shell", "openExternal")
  }
}

///|
pub fn DesktopP1Services::set_application_menu(
  self : DesktopP1Services,
  items : Array[MenuItemSpec],
) -> Unit {
  self.menu_items.clear()
  for it in items {
    self.menu_items.push(it)
  }
}

///|
pub fn DesktopP1Services::menu_count(self : DesktopP1Services) -> Int {
  self.menu_items.length()
}

///|
pub fn DesktopP1Services::emit_power_event(
  self : DesktopP1Services,
  ev : PowerEvent,
) -> Unit {
  self.power_log.push(ev)
}

///|
pub fn DesktopP1Services::power_event_count(self : DesktopP1Services) -> Int {
  self.power_log.length()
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
