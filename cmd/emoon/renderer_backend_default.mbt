///|
/// Main process transport hooks backed by Pure MoonBit `f4ah6o/heme`.

///|
priv struct HostMainTransport {
  current_document : () -> UInt64
  stage_invoke : (UInt64, String, String) -> UInt64
  stage_live_invoke : (Int, UInt64, String, String) -> UInt64
  send_sync : (Int, String) -> String
  post_window_close : (UInt64) -> Bool
  post_menu_quit : (UInt64) -> Int
}

///|
let active_host_main_transport : Ref[HostMainTransport?] = { val: None }

///|
fn host_current_document() -> UInt64 {
  match active_host_main_transport.val {
    Some(t) => (t.current_document)()
    None => 0UL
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
    None => 0UL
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
    None => 0UL
  }
}

///|
fn host_send_sync(window : Int, req_json : String) -> String {
  match active_host_main_transport.val {
    Some(t) => (t.send_sync)(window, req_json)
    None => "undefined"
  }
}

///|
fn host_post_window_close(id : UInt64) -> Bool {
  match active_host_main_transport.val {
    Some(t) => (t.post_window_close)(id)
    None => false
  }
}

///|
fn host_post_menu_quit(id : UInt64) -> Int {
  match active_host_main_transport.val {
    Some(t) => (t.post_menu_quit)(id)
    None => 0
  }
}
