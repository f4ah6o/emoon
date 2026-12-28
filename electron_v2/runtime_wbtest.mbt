///|
test "ScopedSessionAuth enforces single-accept ready, window/origin scoping, redirect strip, and disconnect wipe" {
  let auth = ScopedSessionAuth::new(1UL, "app-session", "secret-token-xyz")
  assert_true(!auth.is_active())

  // Reject non-loopback origin
  assert_true(auth.accept_ready_once("https://evil.example.com/") is Err(_))
  // Accept valid loopback URL once
  assert_eq(
    auth.accept_ready_once("http://127.0.0.1:43210/"),
    Ok("http://127.0.0.1:43210"),
  )
  // Reject duplicate ready
  assert_true(auth.accept_ready_once("http://127.0.0.1:43211/") is Err(_))

  // Owning window + owning origin + non-redirect -> authorized
  assert_eq(
    auth.cookie_for_request(1UL, "http://127.0.0.1:43210", false),
    Some("app-session=secret-token-xyz"),
  )
  // Different window -> denied
  assert_eq(auth.cookie_for_request(2UL, "http://127.0.0.1:43210", false), None)
  // Different origin -> denied
  assert_eq(auth.cookie_for_request(1UL, "http://127.0.0.1:9999", false), None)
  // Redirect -> stripped
  assert_eq(auth.cookie_for_request(1UL, "http://127.0.0.1:43210", true), None)

  // Disconnect wipes credential immediately
  auth.invalidate_on_disconnect()
  assert_true(!auth.is_active())
  assert_eq(auth.cookie_for_request(1UL, "http://127.0.0.1:43210", false), None)
}

///|
test "ElectronV2Runtime multi-window lifecycle, dynamic schemes, contextBridge, and ordered shutdown" {
  let vfs = @assets.Vfs::new().add_utf8("lib/main.js", "export {}\n")
  let rt = match ElectronV2Runtime::start(vfs, worker_threads=2) {
    Ok(r) => r
    Err(e) => fail(e)
  }
  rt.register_scheme("app")
  assert_true(rt.has_scheme("app"))
  assert_true(!rt.has_scheme("other"))

  let w1 = match rt.create_window("Main", 1280.0, 800.0) {
    Ok(id) => id
    Err(e) => fail(e)
  }
  let _w2 = match rt.create_window("Secondary", 800.0, 600.0) {
    Ok(id) => id
    Err(e) => fail(e)
  }
  assert_eq(rt.window_count(), 2)
  assert_true(rt.load_url(w1, "app://index.html") is Ok(_))
  assert_true(
    rt.window_set_html(
      w1,
      "<div id=\"bg\" style=\"width:1280px;height:800px;background:#161b22\"><button id=\"ok\" style=\"width:100px;height:36px;background:#238636\">OK</button></div>",
    )
    is Ok(_),
  )
  let ok_rect = match rt.window_get_bounding_client_rect(w1, "ok") {
    Ok(Some(b)) => b
    _ => fail("expected #ok bounding rect")
  }
  assert_eq(ok_rect.width, 100.0)
  assert_true(rt.window_render_to_gpui(w1) is Ok(_))
  let rgba = match rt.window_capture_rgba(w1, 1280, 800) {
    Ok(buf) => buf
    Err(e) => fail(e)
  }
  // Pixel (600, 400) is inside #bg (#161b22)
  let idx = (400 * 1280 + 600) * 4
  assert_eq(rgba[idx], b'\x16')
  assert_eq(rgba[idx + 1], b'\x1b')
  assert_eq(rgba[idx + 2], b'\x22')
  assert_eq(rgba[idx + 3], b'\xff')

  // Scroll & Japanese IME sync through ElectronV2Runtime -> LiveDomLayout + gpui.mbt
  assert_true(rt.window_set_scroll(w1, 0.0, 20.0) is Ok(_))
  let scrolled_rect = match rt.window_get_bounding_client_rect(w1, "ok") {
    Ok(Some(b)) => b
    _ => fail("expected scrolled #ok bounding rect")
  }
  assert_eq(scrolled_rect.y, ok_rect.y - 20.0)
  assert_true(rt.window_ime_update(w1, "にほんご", 10.0, 20.0, 18.0) is Ok(_))
  assert_eq(rt.window_ime_commit(w1, "日本語"), Ok("日本語"))

  assert_eq(rt.gpui_backend_name(), Ok("gpui-headless-egl"))
  let px = Bytes::from_array([b'\x00', b'\xFF', b'\x00', b'\xFF'])
  assert_true(rt.register_image(px, 1, 1) is Ok(_))
  match rt.expose_in_main_world(w1, "electronApi", "{\"api\":1}") {
    Ok(_) => ()
    Err(e) => fail("expose_in_main_world failed: " + e)
  }
  let auth = rt.bind_scoped_session(w1, "app-session", "launch-cookie")
  assert_true(auth.accept_ready_once("http://127.0.0.1:50000/") is Ok(_))
  assert_true(unimplemented_electron_api("electron", "sharedTexture") is Err(_))
  assert_true(rt.shutdown() is Ok(_))
  assert_eq(rt.window_count(), 0)
  assert_true(!auth.is_active())
  // Creating a window after shutdown must be rejected
  assert_true(rt.create_window("Late", 400.0, 300.0) is Err(_))
}

///|
test "ElectronV2Runtime hidden window creation, visibility toggle, title update, and secondary window teardown" {
  let vfs = @assets.Vfs::new().add_utf8("lib/main.js", "export {}\n")
  let rt = match ElectronV2Runtime::start(vfs, worker_threads=2) {
    Ok(r) => r
    Err(e) => fail(e)
  }
  let w_main = match rt.create_window("Main", 640.0, 400.0, visible=false) {
    Ok(id) => id
    Err(e) => fail(e)
  }
  let w_welcome = match rt.create_window("Welcome", 400.0, 300.0, visible=true) {
    Ok(id) => id
    Err(e) => fail(e)
  }
  assert_eq(rt.window_count(), 2)
  assert_true(rt.window_set_visible(w_main, true) is Ok(_))
  assert_true(rt.window_set_title(w_main, "Main - Ready") is Ok(_))
  assert_true(rt.destroy_window(w_welcome) is Ok(_))
  assert_eq(rt.window_count(), 1)
  assert_true(
    rt.window_set_html(
      w_main,
      "<div style=\"width:640px;height:400px;background:#203040\"></div>",
    )
    is Ok(_),
  )
  assert_true(rt.window_render_to_gpui(w_main) is Ok(_))
  let rgba = match rt.window_capture_rgba(w_main, 640, 400) {
    Ok(buf) => buf
    Err(e) => fail(e)
  }
  let idx = (200 * 640 + 320) * 4
  assert_eq(rgba[idx], b'\x20')
  assert_eq(rgba[idx + 1], b'\x30')
  assert_eq(rgba[idx + 2], b'\x40')
  assert_eq(rgba[idx + 3], b'\xff')
  assert_true(rt.shutdown() is Ok(_))
}

///|
test "frame-local raster text survives repeated multi-window capture and registered image fallback" {
  let rt = match ElectronV2Runtime::start(@assets.Vfs::new(), worker_threads=2) {
    Ok(r) => r
    Err(e) => fail(e)
  }
  defer { ignore(rt.shutdown()) }
  let first = match rt.create_window("First", 320.0, 240.0) {
    Ok(id) => id
    Err(e) => fail(e)
  }
  let second = match rt.create_window("Second", 320.0, 240.0) {
    Ok(id) => id
    Err(e) => fail(e)
  }
  let mut previous : FixedArray[Byte]? = None
  for i in 0..<18 {
    let id = if i % 2 == 0 { first } else { second }
    let mut html = "<main style='background:white;font-family:DejaVu Sans;font-size:13px'>"
    for j in 0..<18 { html += "<div style='height:13px'>Frame " + i.to_string() + " row " + j.to_string() + "</div>" }
    html += "</main>"
    assert_true(rt.window_set_html(id, html) is Ok(_))
    guard rt.windows.get(id) is Some(win) else { fail("window") }
    guard @display_list_gpui.display_list_to_scene(win.layout.ensure_layout(), 320.0, 240.0, web_paint=true) is Ok(converted) else {
      fail("scene")
    }
    assert_true(converted.images.length() > 0)
    guard rt.window_capture_rgba(id, 320, 240) is Ok(pixels) else { fail("capture") }
    assert_eq(pixels.length(), 320 * 240 * 4)
    if previous is Some(old) { assert_true(old != pixels) }
    previous = Some(pixels)
  }
  let px = Bytes::from_array([b'\x00', b'\xFF', b'\x00', b'\xFF'])
  assert_true(rt.register_image(px, 1, 1) is Ok(_))
  assert_true(rt.window_set_html(first, "<div style='font-family:DejaVu Sans;color:red'>After registration</div>") is Ok(_))
  assert_true(rt.window_capture_rgba(first, 320, 240) is Ok(_))
}
