///|
// With GPUI_NATIVE_E2E=1 under Xvfb also check actual X11 readback. A
// capture request would itself submit another frame on that backend.
test "queued redraws keep window-local scroll positions across document replacement" {
  let native_window = @env.get_env_var("GPUI_NATIVE_E2E") == Some("1")
  let rt = match
    ElectronV2Runtime::start(
      @assets.Vfs::new(),
      worker_threads=2,
      native_window~,
    ) {
    Ok(r) => r
    Err(e) => fail(e)
  }
  defer ignore(rt.shutdown())
  assert_eq(rt.gpui_host is X11(_), native_window)
  fn open(title : String) -> ManagedWindow raise {
    guard rt.create_window(title, 244, 146) is Ok(id) else { fail("create") }
    guard rt.windows.get(id) is Some(win) else { fail("window") }
    assert_true(win.begin_document() is Ok(_))
    win
  }
  let a = open("first")
  let b = open("second")
  fn drain() -> Unit {
    for _ in 0..<32 {
      ignore(rt.poll_event())
    }
  }
  fn screen(win : ManagedWindow) -> FixedArray[Byte] raise {
    if rt.gpui_host is X11(host) {
      let rgba = FixedArray::make(244 * 146 * 4, b'\x00')
      assert_true(host.copy_frame(win.gpui_window, rgba) is Ok(_))
      return rgba
    }
    guard rt.window_capture_rgba(win.id, 244, 146) is Ok(rgba) else {
      fail("capture")
    }
    rgba
  }
  fn show_row(win : ManagedWindow, offset : Double) -> Unit raise {
    let html = "<aside></aside><div id='card'>Row \{offset}</div>"
    let css = "body{margin:0;height:286px}aside{height:118px}#card{background:#6ac392;height:25px}"
    assert_true(rt.window_set_html(win.id, html, css=[css]) is Ok(_))
    assert_true(rt.window_set_scroll(win.id, 0, offset) is Ok(_))
    assert_true(rt.window_render_to_gpui(win.id) is Ok(_))
    guard rt.window_get_bounding_client_rect(win.id, "card") is Ok(Some(r)) else {
      fail("position")
    }
    assert_eq(r.y, 118.0 - offset)
  }
  drain()
  show_row(a, 0)
  show_row(b, 0)
  assert_eq(a.x11_frame_pending, native_window)
  assert_eq(b.x11_frame_pending, native_window)
  assert_true(!a.redraw_pending && !b.redraw_pending)
  let first = screen(a)
  show_row(a, 24)
  assert_eq(a.redraw_pending, native_window)
  assert_true(!b.redraw_pending)
  assert_true(a.begin_document() is Ok(_))
  assert_eq(a.x11_frame_pending, native_window)
  show_row(a, 84)
  show_row(b, 48)
  assert_eq(a.redraw_pending, native_window)
  assert_eq(b.redraw_pending, native_window)
  drain()
  assert_true(!a.redraw_pending && !b.redraw_pending)
  assert_true(!a.x11_frame_pending && !b.x11_frame_pending)
  let end_a = screen(a)
  let end_b = screen(b)
  assert_true(end_a != end_b && end_a != first && end_b != first)
  show_row(a, 84)
  drain()
  show_row(b, 48)
  drain()
  assert_true(screen(a) == end_a)
  assert_true(screen(b) == end_b)

  // On X11 an explicit capture can be the owner of the next completion.
  guard rt.window_capture_rgba(a.id, 244, 146) is Ok(captured) else {
    fail("explicit capture")
  }
  assert_true(captured == end_a)
  assert_eq(a.x11_frame_pending, native_window)
  show_row(a, 48)
  assert_eq(a.redraw_pending, native_window)
  drain()
  assert_true(!a.x11_frame_pending && !a.redraw_pending)
  assert_true(screen(a) == end_b)
}
