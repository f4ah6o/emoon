///|
test "gpui_rs window lifecycle, wakeup, and clipboard" {
  assert_true(gpui_init() is Ok(_))
  let win = match window_create("DeepSeek Harness Desktop", 1280.0, 800.0) {
    Ok(w) => w
    Err(e) => fail(e)
  }
  assert_true(win.set_title("DeepSeek Harness") is Ok(_))
  let before = wakeup_count()
  assert_true(wakeup() is Ok(_))
  assert_eq(wakeup_count(), before + 1UL)
  assert_true(clipboard_write("hello emoon") is Ok(_))
  assert_true(native_theme_is_dark())
  assert_true(win.destroy() is Ok(_))
  assert_true(shutdown() is Ok(_))
}
