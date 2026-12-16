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
  // The first load uses the initial realm; failure destroys rather than replaces it.
  assert_eq(win.ipc_document, 0UL)
  assert_true(first.eval_script("1", "stale") is Err(_))
  assert_true(@libnode_ffi.context_bridge_expose(
    win.preload_ctx, win.renderer_ctx, "stale", "{}",
  ) is Err(_))
  assert_eq(dispatch_window(rt, "[\"loadFile\",2,\"page.html\",null]"), 2)
  assert_true(win.renderer_ctx.eval_script("1", "live") is Ok(_))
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
      "<!-- <script src='x.js'></script> -->", "<script>foo()</script>",
      "<base href='/'><script src='a.js'></script>", "<script src='x.js'></script><script src='y.js'></script>",
    ] {
    assert_eq(renderer_path(page, html), None)
  }
  assert_eq(
    renderer_path(page, "<script type='module' src='a.js'></script>"),
    Some("pages/a.js"),
  )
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
test "collect_scripts preserves order, references, kinds, and inline code" {
  let html =
    #|<head><script src="../lib/a.js" defer></script></head><body><script>inlineCall()</script><script type="module" src="./b.js"></script></body>
  let scripts = match collect_scripts("renderer/page.html", html) {
    Ok(items) => items
    Err(e) => fail(e)
  }
  assert_eq(scripts.length(), 3)
  assert_eq(scripts[0].reference, Some("../lib/a.js"))
  assert_true(scripts[0].kind is Classic)
  assert_eq(scripts[1].reference, None)
  assert_eq(scripts[1].code, "inlineCall()")
  assert_true(scripts[1].kind is Classic)
  assert_eq(scripts[2].reference, Some("./b.js"))
  assert_true(scripts[2].kind is Module)
  assert_true(
    collect_scripts("page.html", "<script type='text/plain' src='a.js'></script>")
      is Err(_),
  )
}

///|
test "navigation bundles preserve binary bodies, status, headers, and module edges" {
  assert_eq(decode_base64("AP8="), Some(Bytes::from_array([b'\x00', b'\xff'])))
  assert_eq(decode_base64("aGVsbG8="), Some(Bytes::from_array([b'h', b'e', b'l', b'l', b'o'])))
  assert_eq(decode_base64("not base64"), None)
  let text =
    #|{"url":"app://fixture/index.html","origin":"app://fixture","protocol":"app:","host":"fixture","hostname":"fixture","port":"","pathname":"/index.html","search":"","hash":"","status":203,"headers":{"content-type":"text/html","connection":"close"},"bodyBase64":"aGVsbG8=","byteLength":5,"resources":[{"parent":"app://fixture/index.html","reference":"./main.js","url":"app://fixture/main.js","status":200,"headers":{"content-type":"text/javascript"},"bodyBase64":"","byteLength":0,"imports":["./dep.js"]}]}
  let parsed = try {
    @json.parse(text)
  } catch {
    _ => fail("invalid fixture JSON")
  }
  guard parse_navigation_bundle(parsed) is Some(bundle) else {
    fail("navigation bundle rejected")
  }
  assert_eq(bundle.status, 203)
  assert_eq(bundle.origin, "app://fixture")
  assert_eq(bundle.host, "fixture")
  assert_eq(bundle.hostname, "fixture")
  assert_eq(bundle.port, "")
  assert_eq(bundle.headers.get("content-type"), Some("text/html"))
  assert_eq(bundle.headers.get("connection"), None)
  assert_eq(@utf8.decode_lossy(bundle.body[:]), "hello")
  guard bundle.resources.get(navigation_resource_key(
    "app://fixture/index.html", "./main.js",
  )) is Some(resource) else { fail("missing module edge") }
  assert_eq(resource.url, "app://fixture/main.js")
  assert_eq(resource.imports, ["./dep.js"])
}
