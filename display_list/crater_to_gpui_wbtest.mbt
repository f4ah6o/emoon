///|
test "Crater HTML/CSS renders into DisplayList, hit-tests, and submits to Rust GPUI" {
  let html = "<div id=\"root\" style=\"width:400px;height:200px;background:#0d1117\"><button id=\"send\" style=\"width:120px;height:40px;background:#238636;color:#ffffff\">Send</button></div>"
  let dl = render_html_to_display_list(html, [], 800.0, 600.0)
  assert_true(dl.cmds.length() >= 2)
  assert_true(dl.bounding_rect_by_id("send") is Some(_))
  let send_box = dl.bounding_rect_by_id("send").unwrap()
  assert_eq(
    dl.hit_test_id(send_box.x + 10.0, send_box.y + 10.0),
    Some("send"),
  )

  assert_true(@gpui_rs.gpui_init() is Ok(_))
  let win = match @gpui_rs.window_create("Test", 800.0, 600.0) {
    Ok(w) => w
    Err(e) => fail(e)
  }
  assert_true(dl.submit_to_gpui(win) is Ok(_))
  assert_true(win.set_ime_state(true, 20.0, 40.0, 18.0) is Ok(_))
  assert_true(win.destroy() is Ok(_))
  assert_true(@gpui_rs.shutdown() is Ok(_))
}
