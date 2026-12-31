///|
/// PR 2 Layer 2 (ManagedWindow document replacement) convergence tests.
/// Verifies that `discard_document()` and repeated `begin_document()` cycles
/// clear previous-generation CSS, capture buffers, IPC pending maps, and realms.

///|
test "ManagedWindow::discard_document clears css, capture buffers, and realms" {
  let rt = match ElectronV2Runtime::start(@assets.Vfs::new(), worker_threads=1) {
    Ok(r) => r
    Err(e) => fail(e)
  }
  let mut shut_down = false
  errdefer (
    if !shut_down {
      let _ = rt.shutdown()
    }
  )
  let id = match rt.create_window("PR2 Discard Test", 160.0, 90.0, visible=false) {
    Ok(w) => w
    Err(e) => fail(e)
  }
  guard rt.windows.get(id) is Some(win) else { fail("window missing") }
  assert_true(
    rt.window_set_html(
      id,
      "<html><body><div id='a'>hello</div></body></html>",
      css=["body { background: #112233; }", "#a { color: #ffffff; }"],
    ) is Ok(_),
  )
  win.last_capture_w = 160
  win.last_capture_h = 90
  win.last_capture_rgba = Some(FixedArray::make(16, b'\x7f'))
  win.add_ipc_pending(1UL, { js_id: 1UL, document: 1UL, channel: "e4:ping" })

  assert_true(win.discard_document() is Ok(_))
  assert_eq(win.css.length(), 0)
  assert_eq(win.last_capture_w, 0)
  assert_eq(win.last_capture_h, 0)
  assert_true(win.last_capture_rgba is None)
  assert_eq(win.ipc_pending_count(), 0)
  assert_true(win.preload_realm is None)
  assert_true(win.renderer_realm is None)

  // Verify 20 consecutive document replacements leave zero stale state.
  for i = 0; i < 20; i = i + 1 {
    assert_true(win.begin_document() is Ok(_))
    assert_eq(win.css.length(), 0)
    assert_true(win.last_capture_rgba is None)
    assert_eq(win.ipc_pending_count(), 0)
    assert_true(win.preload_realm is Some(_))
    assert_true(win.renderer_realm is Some(_))
    assert_true(
      rt.window_set_html(
        id,
        "<div>reload " + i.to_string() + "</div>",
        css=["div { margin: 4px; }"],
      ) is Ok(_),
    )
    win.last_capture_w = 160
    win.last_capture_h = 90
    win.last_capture_rgba = Some(FixedArray::make(8, b'\x01'))
  }
  shut_down = true
  assert_true(rt.shutdown() is Ok(_))
}
