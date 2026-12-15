///|
test "LiveDomLayout sync getBoundingClientRect caches layout and renders real RGBA pixels via Rust GPUI" {
  let layout = LiveDomLayout::new(200.0, 100.0)
  let html = "<div id=\"root\" style=\"width:200px;height:100px;background:#0d1117\"><button id=\"send\" style=\"width:80px;height:30px;background:#238636;color:#ffffff\">Send</button></div>"
  layout.set_document(html)

  // First sync rect triggers layout pass #1
  let send_box = match layout.get_bounding_client_rect("send") {
    Some(b) => b
    None => fail("missing #send bounding box")
  }
  assert_eq(layout.layout_pass_count(), 1)
  // Second sync rect without mutation reuses cached layout (still pass #1)
  assert_eq(layout.get_bounding_client_rect("root") is Some(_), true)
  assert_eq(layout.layout_pass_count(), 1)

  let dl = layout.ensure_layout()
  assert_eq(
    dl.hit_test_id(send_box.x + 10.0, send_box.y + 10.0),
    Some("send"),
  )

  assert_true(@gpui_rs.gpui_init() is Ok(_))
  let win = match @gpui_rs.window_create("Test", 200.0, 100.0) {
    Ok(w) => w
    Err(e) => fail(e)
  }
  assert_true(dl.submit_to_gpui(win) is Ok(_))
  assert_true(win.set_ime_state(true, 20.0, 40.0, 18.0) is Ok(_))

  // Verify Rust GPUI offscreen RGBA capture actually rasterized the #0d1117 background pixel
  let rgba = match win.capture_rgba(200, 100) {
    Ok(buf) => buf
    Err(e) => fail(e)
  }
  // Pixel (150, 80) is inside #root (#0d1117) and outside #send
  let idx = (80 * 200 + 150) * 4
  assert_eq(rgba[idx], b'\x0d')
  assert_eq(rgba[idx + 1], b'\x11')
  assert_eq(rgba[idx + 2], b'\x17')
  assert_eq(rgba[idx + 3], b'\xff')

  assert_true(win.destroy() is Ok(_))
  assert_true(@gpui_rs.shutdown() is Ok(_))
}
