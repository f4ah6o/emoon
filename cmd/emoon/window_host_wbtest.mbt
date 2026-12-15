///|
test "dispatch returns runtime IDs, propagates create failure and never invents a window" {
  let vfs = @assets.Vfs::new().add_utf8("page.html", "<p>hello</p>")
  let rt = match @electron_v2.ElectronV2Runtime::start(vfs, worker_threads=2) {
    Ok(r) => r
    Err(e) => fail(e)
  }
  assert_true(rt.create_window("existing", 100.0, 100.0) is Ok(1UL))
  let request =
    #|["create","new",320,240]
  assert_eq(dispatch_window(rt, request), 2)
  assert_true(rt.windows.get(2UL) is Some(_))
  assert_eq(dispatch_window(rt, "[\"loadFile\",2,\"missing.html\"]"), -2)
  assert_eq(dispatch_window(rt, "[\"loadFile\",3,\"page.html\"]"), -1)
  assert_eq(rt.window_count(), 2)
  assert_true(rt.shutdown() is Ok(_))
  assert_eq(dispatch_window(rt, request), -1)
  assert_eq(rt.window_count(), 0)
}
