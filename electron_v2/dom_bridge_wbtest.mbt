///|
test "DomImeState prevents premature submit during Japanese IME conversion (A03)" {
  let dom = DomImeState::new()
  dom.composition_start()
  dom.composition_update("にほんご")
  assert_true(dom.is_composing())
  // Pressing Enter to confirm IME candidate must NOT submit!
  assert_true(!dom.should_submit_on_enter(false))

  dom.composition_end("日本語")
  assert_true(!dom.is_composing())
  // Shift+Enter inserts newline and does NOT submit
  assert_true(!dom.should_submit_on_enter(true))
  dom.insert_newline()
  dom.composition_start()
  dom.composition_update("てすと")
  dom.composition_end("テスト")
  // Plain Enter outside composition submits
  assert_true(dom.should_submit_on_enter(false))
  assert_eq(dom.text(), "日本語\nテスト")
}

///|
test "DomImeState isolates localStorage per origin (A06)" {
  let dom = DomImeState::new()
  dom.storage_set("dsh-app://app", "theme", "dark")
  assert_eq(dom.storage_get("dsh-app://app", "theme"), Some("dark"))
  assert_eq(dom.storage_get("https://evil.example", "theme"), None)
}

///|
test "P1 APIs delegate clipboard/nativeTheme and fail explicitly on unimplemented hooks" {
  assert_true(@gpui_rs.gpui_init() is Ok(_))
  assert_true(clipboard_write_text("copied") is Ok(_))
  assert_true(native_theme_should_use_dark_colors())
  assert_true(dialog_show_open_dialog() is Err(_))
  assert_true(shell_open_external("file:///etc/passwd") is Err(_))
  assert_true(shell_open_external("https://example.com") is Err(_))
  assert_true(tray_create() is Err(_))
  assert_true(@gpui_rs.shutdown() is Ok(_))
}
