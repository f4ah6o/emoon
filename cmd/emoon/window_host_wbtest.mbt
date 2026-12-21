///|
fn is_stub_shim() -> Bool {
  @libnode_ffi.shim_version().has_prefix("shim-stub:")
}

///|
fn with_runtime(
  vfs : @assets.Vfs,
  body : (@electron_v2.ElectronV2Runtime) -> Unit raise,
) -> Unit raise {
  let rt = match @electron_v2.ElectronV2Runtime::start(vfs, worker_threads=2) {
    Ok(r) => r
    Err(e) => fail(e)
  }
  let mut shut_down = false
  errdefer (
    if !shut_down {
      let _ = rt.shutdown()
    }
  )
  body(rt)
  shut_down = true
  assert_true(rt.shutdown() is Ok(_))
}

///|
fn renderer_path(page : String, source : String) -> String? {
  match collect_scripts(page, source) {
    Ok(scripts) =>
      match scripts {
        [{ reference: Some(reference), .. }] => resolve_relative(page, reference)
        _ => None
      }
    Err(_) => None
  }
}

///|
test "embedded SVG resolution uses the document directory and rejects escapes" {
  let vfs = @assets.Vfs::new().add_utf8("assets/test.svg", "<svg></svg>")
  let reader = icon_reader("pages/test.html", AppResources, None, vfs)
  assert_eq(reader("../assets/test.svg?1"), Some("<svg></svg>"))
  assert_eq(reader("../../assets/test.svg"), None)
  assert_eq(reader("https://example.invalid/assets/test.svg"), None)
  assert_eq(reader("/assets/test.svg"), None)
}

///|
test "dispatch returns runtime IDs, propagates create failure and never invents a window" {
  let page =
    #|<html lang="ja"><head><style>#probe{height:10px}</style><link rel="stylesheet" href="local.css">
    #|<style media="(min-width:400px)">#probe{height:25px}</style><style type="text/plain">#probe{height:99px}</style>
    #|</head><body><div id="probe">hello</div></body></html>
  let vfs = @assets.Vfs::new().add_utf8("page.html", page).add_utf8("local.css", "#probe{height:20px}")
  let request =
    #|["create","new",320,240]
  let mut captured_rt : @electron_v2.ElectronV2Runtime? = None
  with_runtime(vfs, rt => {
    captured_rt = Some(rt)
    assert_true(rt.create_window("existing", 100.0, 100.0) is Ok(1UL))
    assert_eq(dispatch_window(rt, request), 2)
    guard rt.windows.get(2UL) is Some(win) else { fail("missing window") }
    let first = win.renderer_ctx
    assert_false(win.preload_ctx.install_measure(s => s))
    if is_stub_shim() {
      // shim-stub explicitly returns -1 for install_measure and Err for V8 eval.
      assert_false(first.install_measure(s => "計測:" + s))
      assert_eq(first.eval_json("__emoonMeasureSnapshot('幅')", "measure"), None)
      assert_eq(dispatch_window(rt, "[\"loadFile\",2,\"missing.html\",null]"), -2)
      assert_eq(dispatch_window(rt, "[\"loadFile\",3,\"page.html\",null]"), -1)
      let missing_preload =
        #|["loadFile",2,"page.html","missing.js"]
      assert_eq(dispatch_window(rt, missing_preload), -5)
      assert_eq(win.ipc_document, 0UL)
      assert_true(first.eval_script("1", "stale") is Err(_))
      assert_true(@libnode_ffi.context_bridge_expose(
        win.preload_ctx, win.renderer_ctx, "stale", "{}",
      ) is Err(_))
      assert_eq(rt.window_count(), 2)
    } else {
      assert_true(first.install_measure(s => "計測:" + s))
      assert_false(first.install_measure(s => s))
      assert_eq(first.eval_json("__emoonMeasureSnapshot('幅')", "measure"), Some("\"計測:幅\""))
      assert_eq(first.eval_json("__emoonMeasureSnapshot('高さ')", "measure"), Some("\"計測:高さ\""))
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
      let measure =
        #|(() => {
        #|  const el = document.createElement('div');
        #|  el.style.height = '31px';
        #|  el.style.visibility = 'hidden';
        #|  const clone = el.cloneNode(true);
        #|  document.body.append(clone);
        #|  const h = clone.getBoundingClientRect().height;
        #|  clone.style.height = '53px';
        #|  const h2 = clone.offsetHeight;
        #|  clone.remove();
        #|  return [h,h2,clone.offsetHeight];
        #|})()
      let passes = win.layout.layout_pass_count()
      assert_eq(win.renderer_ctx.eval_json(measure, "temporary"), Some("[31,53,0]"))
      assert_eq(win.layout.layout_pass_count(), passes)
      assert_eq(win.css.length(), 4) // Three author sheets plus the UA hidden rule.
      assert_eq(win.renderer_ctx.eval_json("[innerWidth,innerHeight]", "size"), Some("[320,240]"))
      fn probe() -> Double {
        match win.layout.get_bounding_client_rect("probe") {
          Some(box) => box.height
          None => -1.0
        }
      }
      assert_eq(probe(), 20.0)
      let add =
        #|const liveSheet=document.createElement('style');liveSheet.media='(min-width:400px)';
        #|liveSheet.innerHTML='#probe{height:41px}';document.head.appendChild(liveSheet);
      assert_true(win.renderer_ctx.eval_script(add, "add") is Ok(_))
      assert_true(sync_renderer_dom(rt, 2UL))
      assert_eq(probe(), 20.0)
      win.layout.set_viewport(420, 240)
      assert_true(sync_renderer_dom(rt, 2UL))
      assert_eq(probe(), 41.0)
      assert_true(win.renderer_ctx.eval_script("liveSheet.textContent='#probe{height:55px}'", "edit") is Ok(_))
      assert_true(sync_renderer_dom(rt, 2UL))
      assert_eq(probe(), 55.0)
      assert_true(win.renderer_ctx.eval_script("liveSheet.remove()", "remove") is Ok(_))
      assert_true(sync_renderer_dom(rt, 2UL))
      assert_eq(probe(), 25.0)
      assert_eq(win.css.length(), 4) // Three author sheets plus the UA hidden rule.
      assert_eq(rt.window_count(), 2)
    }
  })
  guard captured_rt is Some(rt) else { fail("runtime not captured") }
  assert_eq(dispatch_window(rt, request), -1)
  assert_eq(rt.window_count(), 0)
}

///|
test "renderer DOM shim supports compareDocumentPosition, marginTop, and cancelable requestAnimationFrame" {
  let page = "<html><body><div id=\"a\"></div><div id=\"b\"></div></body></html>"
  let vfs = @assets.Vfs::new().add_utf8("motion.html", page)
  with_runtime(vfs, rt => {
    assert_eq(dispatch_window(rt, "[\"create\",\"motion\",320,240]"), 1)
    let check =
      #|(() => {
      #|  const a = document.getElementById('a');
      #|  const b = document.getElementById('b');
      #|  const sorted = [b, a].sort((l, r) =>
      #|    (l.compareDocumentPosition(r) & Node.DOCUMENT_POSITION_FOLLOWING) ? -1 : 1
      #|  ).map(n => n.id);
      #|  const containsMask = document.body.compareDocumentPosition(a);
      #|  const contained = (containsMask & Node.DOCUMENT_POSITION_CONTAINED_BY) !== 0 &&
      #|    (containsMask & Node.DOCUMENT_POSITION_FOLLOWING) !== 0;
      #|  const detached = document.createElement('div');
      #|  const disconnected = (a.compareDocumentPosition(detached) & Node.DOCUMENT_POSITION_DISCONNECTED) !== 0;
      #|  const marginTop = getComputedStyle(a).marginTop;
      #|  let firedCanceled = false;
      #|  const rafId = requestAnimationFrame(() => { firedCanceled = true; });
      #|  cancelAnimationFrame(rafId);
      #|  return { sorted, contained, disconnected, marginTop, rafIsNum: typeof rafId === 'number', firedCanceled };
      #|})()
    if is_stub_shim() {
      // shim-stub has no linked V8 engine: loadFile returns -7 (renderer script failed)
      // and direct eval_json must report unsupported (None) cleanly.
      assert_eq(dispatch_window(rt, "[\"loadFile\",1,\"motion.html\",null]"), -7)
      guard rt.windows.get(1UL) is Some(win) else { fail("missing window") }
      assert_eq(win.renderer_ctx.eval_json(check, "motion-regression"), None)
    } else {
      assert_eq(dispatch_window(rt, "[\"loadFile\",1,\"motion.html\",null]"), 1)
      guard rt.windows.get(1UL) is Some(win) else { fail("missing window") }
      assert_eq(
        win.renderer_ctx.eval_json(check, "motion-regression"),
        Some("{\"sorted\":[\"a\",\"b\"],\"contained\":true,\"disconnected\":true,\"marginTop\":\"0px\",\"rafIsNum\":true,\"firedCanceled\":false}"),
      )
    }
  })
}

///|
test "with_runtime cleans up platform state on error to prevent ALREADY_INITIALIZED cascades" {
  let vfs = @assets.Vfs::new().add_utf8("index.html", "<html><body></body></html>")
  if is_stub_shim() {
    let mut caught = false
    try {
      with_runtime(vfs, rt => {
        assert_eq(dispatch_window(rt, "[\"create\",\"fail-early\",200,100]"), 1)
        fail("simulated mid-test failure before shutdown")
      })
    } catch {
      _ => caught = true
    }
    assert_true(caught)
    // Subsequent runtime start must succeed (no EMOON_ERR_ALREADY_INITIALIZED / status 3).
    with_runtime(vfs, rt => {
      assert_eq(dispatch_window(rt, "[\"create\",\"after-cleanup\",200,100]"), 1)
    })
  } else {
    // Real V8 cannot be re-initialized in the same process after Dispose();
    // real-libnode CI runs each V8 whitebox test in its own process.
    assert_true(@libnode_ffi.shim_version().has_prefix("libnode:"))
  }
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
