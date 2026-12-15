///|
test "gpui_rs window lifecycle, backend_name, image_register, wakeup, and clipboard" {
  assert_true(gpui_init() is Ok(_))
  assert_eq(backend_name(), Ok("headless-rgba8"))
  let img = Bytes::from_array([
    b'\xFF', b'\x00', b'\x00', b'\xFF',
  ])
  let img_id = match image_register(img, 1, 1) {
    Ok(id) => id
    Err(e) => fail(e)
  }
  assert_true(img_id > 0U)
  let win = match window_create("emoon window", 1280.0, 800.0) {
    Ok(w) => w
    Err(e) => fail(e)
  }
  assert_true(win.set_title("emoon updated") is Ok(_))
  let before = wakeup_count()
  assert_true(wakeup() is Ok(_))
  assert_eq(wakeup_count(), before + 1UL)
  assert_true(clipboard_write("hello emoon") is Ok(_))
  assert_true(native_theme_is_dark())
  assert_true(win.destroy() is Ok(_))
  assert_true(shutdown() is Ok(_))
}
