///|
test "DesktopSessionAuth enforces single-accept ready, window/origin scoping, redirect strip, and disconnect wipe" {
  let auth = DesktopSessionAuth::new(1UL, "secret-token-xyz")
  assert_true(!auth.is_active())

  // Reject non-loopback origin
  assert_true(auth.accept_ready_once("https://evil.example.com/") is Err(_))
  // Accept valid loopback Host URL once
  assert_eq(
    auth.accept_ready_once("http://127.0.0.1:43210/"),
    Ok("http://127.0.0.1:43210"),
  )
  // Reject duplicate ready
  assert_true(auth.accept_ready_once("http://127.0.0.1:43211/") is Err(_))

  // Owning window + owning origin + non-redirect -> authorized
  assert_eq(
    auth.cookie_for_request(1UL, "http://127.0.0.1:43210", false),
    Some("dsh-desktop-session=secret-token-xyz"),
  )
  // Different window -> denied (A06)
  assert_eq(auth.cookie_for_request(2UL, "http://127.0.0.1:43210", false), None)
  // Different origin -> denied (A06)
  assert_eq(auth.cookie_for_request(1UL, "http://127.0.0.1:9999", false), None)
  // Redirect -> stripped (Section 3.5)
  assert_eq(auth.cookie_for_request(1UL, "http://127.0.0.1:43210", true), None)

  // Host disconnect wipes credential immediately (A02)
  auth.invalidate_on_host_disconnect()
  assert_true(!auth.is_active())
  assert_eq(auth.cookie_for_request(1UL, "http://127.0.0.1:43210", false), None)
}

///|
test "ElectronV2Runtime multi-window lifecycle, contextBridge, and ordered shutdown" {
  let vfs = @assets.Vfs::new().add_utf8("lib/main.js", "export {}\n")
  let rt = match ElectronV2Runtime::start(vfs, worker_threads=2) {
    Ok(r) => r
    Err(e) => fail(e)
  }
  let w1 = match rt.create_window("Main", 1280.0, 800.0) {
    Ok(id) => id
    Err(e) => fail(e)
  }
  let _w2 = match rt.create_window("Welcome", 800.0, 600.0) {
    Ok(id) => id
    Err(e) => fail(e)
  }
  assert_eq(rt.window_count(), 2)
  assert_true(rt.load_url(w1, "dsh-app://app/") is Ok(_))
  assert_true(
    rt.expose_in_main_world(w1, "dshDesktop", "{\"api\":1}") is Ok(_),
  )
  let auth = rt.bind_host_session(w1, "launch-cookie")
  assert_true(auth.accept_ready_once("http://127.0.0.1:50000/") is Ok(_))
  assert_true(unimplemented_electron_api("electron", "sharedTexture") is Err(_))
  assert_true(rt.shutdown() is Ok(_))
  assert_eq(rt.window_count(), 0)
  assert_true(!auth.is_active())
  // Creating a window after shutdown must be rejected
  assert_true(rt.create_window("Late", 400.0, 300.0) is Err(_))
}
