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
  guard rt.windows.get(2UL) is Some(win) else { fail("missing window") }
  let first = win.renderer_ctx
  assert_eq(dispatch_window(rt, "[\"loadFile\",2,\"missing.html\",null]"), -2)
  assert_eq(dispatch_window(rt, "[\"loadFile\",3,\"page.html\",null]"), -1)
  let missing_preload =
    #|["loadFile",2,"page.html","missing.js"]
  assert_eq(dispatch_window(rt, missing_preload), -5)
  assert_true(first != win.renderer_ctx)
  assert_true(@libnode_ffi.context_bridge_expose(
    win.preload_ctx, win.renderer_ctx, "stale", "{}",
  ) is Err(_))
  assert_eq(rt.window_count(), 2)
  assert_true(rt.shutdown() is Ok(_))
  assert_eq(dispatch_window(rt, request), -1)
  assert_eq(rt.window_count(), 0)
}

///|
test "local resource paths resolve relative to document within the app root" {
  let page = "pages/index.html"
  assert_eq(
    renderer_path(page, "<body><script src='./js/app.js'></script></body>"),
    Some("pages/js/app.js"),
  )
  assert_eq(
    renderer_path(page, "<script src='../app.js'></script>"),
    Some("app.js"),
  )
  for
    src in [
      "/app.js", "https://example.org/app.js", "file:///app.js", "a%2fb.js",
      "../../outside.js", "../../../outside.js",
    ] {
    assert_eq(renderer_path(page, "<script src='\{src}'></script>"), None)
  }
  for
    html in [
      "<!-- <script src='x.js'></script> -->", "<script>foo()</script>", "<script type='module' src='a.js'></script>",
      "<base href='/'><script src='a.js'></script>", "<script src='x.js'></script><script src='y.js'></script>",
    ] {
    assert_eq(renderer_path(page, html), None)
  }
  assert_eq(
    resolve_relative("pages/index.html", "../scripts/app.js?cache=1"),
    Some("scripts/app.js"),
  )
  assert_eq(
    resolve_relative("pages/index.html", "../../outside.js"),
    None,
  )
}

///|
test "collect_scripts preserves order, resolves relative sources, and includes inline code" {
  let html =
    #|<head><script src="../lib/a.js" defer></script></head><body><script>inlineCall()</script><script src="./b.js"></script></body>
  let scripts = match collect_scripts("renderer/page.html", html) {
    Ok(items) => items
    Err(e) => fail(e)
  }
  assert_eq(scripts.length(), 3)
  assert_true(scripts[0] is (Some(path), _) && path == "lib/a.js")
  assert_true(scripts[1] is (None, code) && code == "inlineCall()")
  assert_true(scripts[2] is (Some(path), _) && path == "renderer/b.js")
  assert_true(collect_scripts("page.html", "<script type='module' src='a.js'></script>") is Err(_))
}
