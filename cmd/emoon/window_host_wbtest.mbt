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

///|
test "dispatch_native_key commits Enter once without submit, cancels composing Esc only, and isolates windows" {
  let vfs = @assets.Vfs::new().add_utf8("index.html", "<html><body></body></html>")
  with_runtime(vfs, rt => {
    let w1 = match rt.create_window("IME W1", 400.0, 260.0) {
      Ok(id) => id
      Err(e) => fail(e)
    }
    let w2 = match rt.create_window("IME W2", 320.0, 200.0) {
      Ok(id) => id
      Err(e) => fail(e)
    }
    guard rt.windows.get(w1) is Some(win1) else { fail("missing w1") }
    guard rt.windows.get(w2) is Some(win2) else { fail("missing w2") }
    assert_true(win1.begin_document() is Ok(_))
    assert_true(win2.begin_document() is Ok(_))

    // Composing Japanese + emoji in w1 does not contaminate w2.
    win1.dom_ime.composition_start()
    win1.dom_ime.composition_update("日本語😀")
    assert_true(win1.dom_ime.is_composing())
    assert_false(win2.dom_ime.is_composing())
    assert_false(win1.dom_ime.should_submit_on_enter(false))

    // Enter while composing confirms once and suppresses plain submit Enter.
    assert_false(dispatch_native_key(rt, w1, 0xff0d))
    assert_false(win1.dom_ime.is_composing())
    assert_eq(win1.dom_ime.text(), "日本語😀")
    assert_eq(win2.dom_ime.text(), "")
    // Next plain Enter is eligible to submit exactly once.
    assert_true(win1.dom_ime.should_submit_on_enter(false))

    // Escape while composing cancels preedit only without changing committed text.
    win1.dom_ime.composition_start()
    win1.dom_ime.composition_update("とりけし")
    assert_false(dispatch_native_key(rt, w1, 0xff1b))
    assert_false(win1.dom_ime.is_composing())
    assert_eq(win1.dom_ime.text(), "日本語😀")
    assert_eq(win1.dom_ime.preedit, "")

    // Destroy and recreate resets window IME state cleanly.
    assert_true(rt.destroy_window(w1) is Ok(_))
    let w3 = match rt.create_window("IME W3", 400.0, 260.0) {
      Ok(id) => id
      Err(e) => fail(e)
    }
    guard rt.windows.get(w3) is Some(win3) else { fail("missing w3") }
    assert_false(win3.dom_ime.is_composing())
    assert_eq(win3.dom_ime.text(), "")
    assert_eq(win2.dom_ime.text(), "")
  })
}

///|
test "native_key plan separates IME confirm/cancel from plain Enter and DSH Esc x 2" {
  // Composing Enter confirms the preedit without dispatching a plain Enter.
  assert_eq(native_key_action_label(plan_native_key(true, 0xff0d)), "commit_preedit")
  assert_eq(native_key_action_label(plan_native_key(true, 0xff8d)), "commit_preedit")
  // Composing Escape only cancels composition, never a plain Escape shortcut.
  assert_eq(native_key_action_label(plan_native_key(true, 0xff1b)), "cancel_preedit")
  // After composition ends, the next Enter is a plain submit key.
  assert_eq(native_key_action_label(plan_native_key(false, 0xff0d)), "dispatch:Enter")
  assert_eq(native_key_action_label(plan_native_key(false, 0xff8d)), "dispatch:Enter")
  // DSH's Esc x 2 shortcut stays two independent plain Escape dispatches.
  let first_escape = plan_native_key(false, 0xff1b)
  let second_escape = plan_native_key(false, 0xff1b)
  assert_true(first_escape is DispatchKey("Escape"))
  assert_true(second_escape is DispatchKey("Escape"))
  assert_eq(native_key_action_label(first_escape), "dispatch:Escape")
  assert_eq(native_key_action_label(second_escape), "dispatch:Escape")
  assert_eq(native_key_action_label(plan_native_key(false, 0x61)), "dispatch:a")
  assert_true(plan_native_key(false, 0x1000) is IgnoreKey)
}

///|
test "window_host asymmetric button hit-test, overlap, scroll, resize, and 2-window pixel isolation" {
  let vfs = @assets.Vfs::new().add_utf8("index.html", "<html><body></body></html>")
  with_runtime(vfs, rt => {
    let w1 = match rt.create_window("Hit W1", 320.0, 200.0) {
      Ok(id) => id
      Err(e) => fail(e)
    }
    let w2 = match rt.create_window("Hit W2", 240.0, 160.0) {
      Ok(id) => id
      Err(e) => fail(e)
    }
    let html1 =
      #|<div id="bg" style="position:relative;width:320px;height:200px;background:#102030">
      #|  <button id="send" style="position:absolute;left:48px;top:32px;width:96px;height:36px;background:#20a040;color:#ffffff">Send</button>
      #|  <input id="editor" style="position:absolute;left:48px;top:90px;width:180px;height:28px;background:#ffffff;color:#111111" />
      #|  <div id="overlay" style="position:absolute;left:110px;top:40px;width:60px;height:40px;background:#c04020"></div>
      #|</div>
    let html2 =
      #|<div id="bg2" style="width:240px;height:160px;background:#502060"></div>
    assert_true(rt.window_set_html(w1, html1) is Ok(_))
    assert_true(rt.window_set_html(w2, html2) is Ok(_))
    assert_true(rt.window_render_to_gpui(w1) is Ok(_))
    assert_true(rt.window_render_to_gpui(w2) is Ok(_))

    // Check actual laid-out bounding rects (body default margin / absolute positioning).
    let send_box = match rt.window_get_bounding_client_rect(w1, "send") {
      Ok(Some(b)) => b
      _ => fail("missing send rect")
    }
    let ov_box = match rt.window_get_bounding_client_rect(w1, "overlay") {
      Ok(Some(b)) => b
      _ => fail("missing overlay rect")
    }
    let ed_box = match rt.window_get_bounding_client_rect(w1, "editor") {
      Ok(Some(b)) => b
      _ => fail("missing editor rect")
    }
    let sx = send_box.x + 12.0
    let sy = send_box.y + send_box.height / 2.0
    // Outside, inside button, overlapping box, and editable input.
    assert_eq(rt.window_hit_test_id(w1, 10.0, 10.0), Ok(Some("bg")))
    assert_eq(rt.window_hit_test_id(w1, sx, sy), Ok(Some("send")))
    assert_eq(
      rt.window_hit_test_id(w1, ov_box.x + ov_box.width / 2.0, ov_box.y + ov_box.height / 2.0),
      Ok(Some("overlay")),
    )
    assert_eq(
      rt.window_hit_test_id(w1, ed_box.x + 20.0, ed_box.y + ed_box.height / 2.0),
      Ok(Some("editor")),
    )
    // Near button left edge vs just outside.
    assert_eq(rt.window_hit_test_id(w1, send_box.x - 1.0, sy), Ok(Some("bg")))
    assert_eq(rt.window_hit_test_id(w1, send_box.x + 2.0, sy), Ok(Some("send")))

    // After scroll y=20, both send and editor move up by 20px; send's vacated band hits bg.
    let ed_cy = ed_box.y + ed_box.height / 2.0
    assert_true(rt.window_set_scroll(w1, 0.0, 20.0) is Ok(_))
    assert_eq(rt.window_hit_test_id(w1, sx, sy - 20.0), Ok(Some("send")))
    assert_eq(rt.window_hit_test_id(w1, sx, send_box.y + send_box.height - 4.0), Ok(Some("bg")))
    assert_eq(rt.window_hit_test_id(w1, ed_box.x + 20.0, ed_cy - 20.0), Ok(Some("editor")))

    // Verify 2-window pixel isolation.
    let px1 = match rt.window_capture_rgba(w1, 320, 200) {
      Ok(b) => b
      Err(e) => fail(e)
    }
    let px2 = match rt.window_capture_rgba(w2, 240, 160) {
      Ok(b) => b
      Err(e) => fail(e)
    }
    let i1 = (10 * 320 + 10) * 4
    let i2 = (10 * 240 + 10) * 4
    assert_eq(px1[i1], b'\x10')
    assert_eq(px1[i1 + 1], b'\x20')
    assert_eq(px1[i1 + 2], b'\x30')
    assert_eq(px2[i2], b'\x50')
    assert_eq(px2[i2 + 1], b'\x20')
    assert_eq(px2[i2 + 2], b'\x60')

    // After resize on w1, viewport & capture dimensions update while w2 stays 240x160.
    guard rt.windows.get(w1) is Some(win1) else { fail("missing w1") }
    win1.layout.set_viewport(420, 260)
    assert_true(rt.window_set_scroll(w1, 0.0, 0.0) is Ok(_))
    assert_true(rt.window_render_to_gpui(w1) is Ok(_))
    let px1r = match rt.window_capture_rgba(w1, 420, 260) {
      Ok(b) => b
      Err(e) => fail(e)
    }
    assert_eq(px1r.length(), 420 * 260 * 4)
    assert_eq(rt.window_hit_test_id(w1, sx, sy), Ok(Some("send")))
    assert_eq(rt.window_hit_test_id(w2, 10.0, 10.0), Ok(Some("bg2")))
  })
}

///|
test "a continuous IPC burst keeps each callback and publishes bounded snapshots" {
  let deliveries = []
  let frames = []
  let batch = IpcLayouts::new(fn(window, document) {
    frames.push((window, document, deliveries.length()))
  })
  for i in 0..<17 {
    batch.deliver(2, 30UL, fn() {
      deliveries.push(i)
      true
    })
  }
  assert_eq(deliveries, Array::makei(17, i => i))
  assert_eq(frames, [(2UL, 30UL, 8), (2UL, 30UL, 16)])
  batch.flush()
  batch.flush()
  assert_eq(frames, [(2UL, 30UL, 8), (2UL, 30UL, 16), (2UL, 30UL, 17)])
}

///|
test "IPC publication precedes a different target and a dropped delivery creates no work" {
  let sequence = []
  let batch = IpcLayouts::new(fn(window, document) {
    sequence.push("frame \{window}/\{document}")
  })
  fn receive(window : Int, doc : UInt64, valid : Bool) -> Unit {
    batch.deliver(window, doc, fn() {
      sequence.push("event \{window}/\{doc}")
      valid
    })
  }
  receive(1, 3UL, true)
  receive(2, 5UL, true)
  receive(2, 6UL, true)
  receive(2, 6UL, false)
  receive(1, 3UL, false)
  batch.flush()
  assert_eq(sequence, [
    "event 1/3", "frame 1/3", "event 2/5", "frame 2/5", "event 2/6",
    "event 2/6", "frame 2/6", "event 1/3",
  ])
}

///|
test "IPC forwards follow-up invokes before layout, without staging a dropped callback" {
  let events = []
  let batch = IpcLayouts::new(
    fn(id, doc) { events.push("paint \{id}/\{doc}") },
    stage=fn(id, doc) { events.push("send \{id}/\{doc}") },
    service=fn() { events.push("input") },
  )
  batch.deliver(4, 19UL, fn() {
    events.push("settled")
    true
  })
  assert_eq(events, ["settled", "send 4/19"])
  batch.deliver(4, 19UL, fn() { false })
  batch.deliver(0, 19UL, fn() {
    events.push("unexpected")
    true
  })
  batch.deliver(4, 20UL, fn() { true })
  // A synchronous request may flush a frame inside the native load batch.
  // It must not stage another invoke or dispatch input there.
  batch.flush()
  batch.flush()
  assert_eq(events, [
    "settled", "send 4/19", "paint 4/19", "send 4/20", "paint 4/20",
  ])
  batch.pump()
  assert_eq(events.last(), Some("input"))
}

///|
test "follow-up IPC on alternating windows cannot starve input and timers" {
  let mut sent = 0
  let mut painted = 0
  let turns = []
  let batch = IpcLayouts::new(
    fn(_, _) { painted += 1 },
    stage=fn(_, _) { sent += 1 },
    service=fn() { turns.push((sent, painted)) },
  )
  for i in 0..<5 {
    batch.deliver(1 + i % 2, 9UL, fn() { true })
  }
  batch.pump()
  for i in 0..<17 {
    batch.deliver(1 + i % 2, 9UL, fn() { true })
  }
  assert_eq(turns, [(5, 5), (13, 13), (21, 21)])
  assert_eq(sent, 22)
  batch.pump()
  assert_eq(turns.last(), Some((22, 22)))
}

///|
test "a live stylesheet plan reuses source slots without changing the next measurement" {
  let original = ["a{}", "b{}", "[hidden]{display:none !important}"]
  let ordered = Json::object({ "orderedStyles": Json::boolean(true) })
  let live = snapshot_styles(original, ordered, [1, "c{}", 0])
  assert_eq(live, Some(["b{}", "c{}", "a{}", "[hidden]{display:none !important}"]))
  assert_eq(snapshot_styles(original, ordered, []), Some(["[hidden]{display:none !important}"]))
  assert_eq(snapshot_styles(original, ordered, [0, 1]), Some(original))
  assert_eq(snapshot_styles(original, ordered, [-1]), None)
  assert_eq(snapshot_styles(original, ordered, [0.5]), None)
  assert_eq(snapshot_styles(original, ordered, [2]), None)
  let unbound = Json::object({})
  assert_eq(snapshot_styles(original, unbound, [0]), None)
  assert_eq(
    snapshot_styles(original, unbound, ["d{}"]),
    Some(["a{}", "b{}", "[hidden]{display:none !important}", "d{}"]),
  )
  assert_eq(original, ["a{}", "b{}", "[hidden]{display:none !important}"])
}

///|
test "a deadline crossed in layout updates the submitted frame once without starving paint" {
  // The stub cannot evaluate renderer scripts or schedule real callbacks.
  if is_stub_shim() { return }
  let html = "<html><body><div id='panel' style='width:25px;height:16px'></div></body></html>"
  let vfs = @assets.Vfs::new().add_utf8("frame.html", html)
  with_runtime(vfs, rt => {
    assert_eq(dispatch_window(rt, "[\"create\",\"view\",320,240]"), 1)
    assert_eq(dispatch_window(rt, "[\"loadFile\",1,\"frame.html\",null]"), 1)
    guard rt.windows.get(1UL) is Some(win) else { fail("missing window") }
    // Advance a fake clock at the end of each layout. No real-time sleeps
    // and no dependence on machine or compositor speed.
    let script =
      #|const clock = { now: 1000, calls: [] };
      #|Date.now = () => clock.now;
      #|const metrics = globalThis.__emoonScrollMetrics;
      #|globalThis.__emoonScrollMetrics = rows => {
      #|  clock.now += 30;
      #|  return metrics(rows);
      #|};
      #|const pulse = setInterval(() => clock.calls.push('tick'), 5);
      #|setTimeout(() => {
      #|  clock.calls.push('due');
      #|  queueMicrotask(() => document.getElementById('panel').style.width = '76px');
      #|  setTimeout(() => clock.calls.push('next'), 0);
      #|}, 20);
    assert_true(win.renderer_ctx.eval_script(script, "clock") is Ok(_))
    assert_true(sync_renderer_dom(rt, 1UL))
    guard win.layout.get_bounding_client_rect("panel") is Some(box) else { fail("panel") }
    assert_eq(box.width, 76.0)
    assert_eq(
      win.renderer_ctx.eval_json("clock.calls", "frame"),
      Some("[\"tick\",\"due\"]"),
    )
    assert_eq(
      win.renderer_ctx.eval_json("clearInterval(pulse);__emoonRunTimers();clock.calls", "next"),
      Some("[\"tick\",\"due\",\"next\"]"),
    )
  })
}

///|
test "a deadline crossed before resize delivery is not lost on the next layout pass" {
  if is_stub_shim() { return }
  let html = "<html><body><div id='panel' style='width:25px;height:16px'></div></body></html>"
  let vfs = @assets.Vfs::new().add_utf8("reflow.html", html)
  with_runtime(vfs, rt => {
    assert_eq(dispatch_window(rt, "[\"create\",\"view\",320,240]"), 1)
    assert_eq(dispatch_window(rt, "[\"loadFile\",1,\"reflow.html\",null]"), 1)
    guard rt.windows.get(1UL) is Some(win) else { fail("missing window") }
    let script =
      #|const clock = { now: 1000, calls: [] };
      #|Date.now = () => clock.now;
      #|const metrics = globalThis.__emoonScrollMetrics;
      #|globalThis.__emoonScrollMetrics = rows => {
      #|  clock.now += 30;
      #|  return metrics(rows);
      #|};
      #|const panel = document.getElementById('panel');
      #|new ResizeObserver(([entry], observer) => {
      #|  clock.calls.push('size-' + entry.contentRect.width);
      #|  observer.disconnect();
      #|  panel.style.width = '36px';
      #|  setTimeout(() => clock.calls.push('new'), 0);
      #|}).observe(panel);
      #|setTimeout(() => {
      #|  clock.calls.push('due');
      #|  panel.style.width = '76px';
      #|}, 20);
    assert_true(win.renderer_ctx.eval_script(script, "clock") is Ok(_))
    assert_true(sync_renderer_dom(rt, 1UL))
    guard win.layout.get_bounding_client_rect("panel") is Some(box) else { fail("panel") }
    assert_eq(box.width, 76.0)
    assert_eq(
      win.renderer_ctx.eval_json("clock.calls", "frame"),
      Some("[\"size-25\",\"due\"]"),
    )
    assert_eq(
      win.renderer_ctx.eval_json("__emoonRunTimers();clock.calls", "next"),
      Some("[\"size-25\",\"due\",\"new\"]"),
    )
  })
}

///|
test "a renderer deadline during submission is handled once before the next redraw" {
  if is_stub_shim() { return }
  let html = "<html><body><div id='panel' style='width:25px;height:16px'></div></body></html>"
  let vfs = @assets.Vfs::new().add_utf8("submit.html", html)
  with_runtime(vfs, rt => {
    assert_eq(dispatch_window(rt, "[\"create\",\"view\",320,240]"), 1)
    assert_eq(dispatch_window(rt, "[\"loadFile\",1,\"submit.html\",null]"), 1)
    guard rt.windows.get(1UL) is Some(win) else { fail("missing window") }
    // Advance time immediately after the last pre-paint check. A frame
    // can cross several deadlines even with no further input or layout.
    let script =
      #|const clock = { now: 1000, calls: [] };
      #|Date.now = () => clock.now;
      #|const run = globalThis.__emoonRunTimers;
      #|globalThis.__emoonRunTimers = frame => {
      #|  const fired = run(frame);
      #|  if (frame) clock.now += 30;
      #|  return fired;
      #|};
      #|const panel = document.getElementById('panel');
      #|const pulse = setInterval(() => clock.calls.push('tick'), 10);
      #|setTimeout(() => {
      #|  clock.calls.push('due');
      #|  clearTimeout(cancelled);
      #|  queueMicrotask(() => panel.style.width = '76px');
      #|  setTimeout(() => clock.calls.push('next'), 0);
      #|}, 20);
      #|const cancelled = setTimeout(() => clock.calls.push('cancelled'), 25);
    assert_true(win.renderer_eval_script(script, "clock") is Ok(_))
    assert_true(sync_renderer_dom(rt, 1UL))
    assert_eq(
      win.renderer_eval_json("clock.calls", "frame"),
      Some("[\"tick\",\"due\"]"),
    )
    guard win.layout.get_bounding_client_rect("panel") is Some(box) else { fail("panel") }
    assert_eq(box.width, 76.0)
    assert_eq(
      win.renderer_eval_json("clearInterval(pulse);__emoonRunTimers();clock.calls", "next"),
      Some("[\"tick\",\"due\",\"next\"]"),
    )
  })
}

///|
test "a hover reflow keeps the original timer boundary for the whole frame" {
  if is_stub_shim() { return }
  let html = "<html><body><div id='panel' style='width:48px;height:40px'></div></body></html>"
  let vfs = @assets.Vfs::new().add_utf8("pointer.html", html)
  with_runtime(vfs, rt => {
    assert_eq(dispatch_window(rt, "[\"create\",\"view\",320,240]"), 1)
    assert_eq(dispatch_window(rt, "[\"loadFile\",1,\"pointer.html\",null]"), 1)
    guard rt.windows.get(1UL) is Some(win) else { fail("missing window") }
    let script =
      #|const clock = { now: 1000, calls: [] };
      #|Date.now = () => clock.now;
      #|const metrics = globalThis.__emoonScrollMetrics;
      #|globalThis.__emoonScrollMetrics = rows => {
      #|  clock.now += 10;
      #|  return metrics(rows);
      #|};
      #|const panel = document.getElementById('panel');
      #|panel.addEventListener('pointerenter', () => {
      #|  clock.calls.push('enter');
      #|  panel.style.width = '56px';
      #|  setTimeout(() => clock.calls.push('new'), 5);
      #|});
      #|__emoonPointerAt(null, 12, 12, false);
      #|setTimeout(() => clock.calls.push('due'), 15);
    assert_true(win.renderer_eval_script(script, "clock") is Ok(_))
    assert_true(sync_renderer_dom(rt, 1UL))
    assert_eq(
      win.renderer_eval_json("clock.calls", "frame"),
      Some("[\"enter\",\"due\"]"),
    )
    guard win.layout.get_bounding_client_rect("panel") is Some(box) else { fail("panel") }
    assert_eq(box.width, 56.0)
    assert_eq(
      win.renderer_eval_json("__emoonRunTimers();clock.calls", "next"),
      Some("[\"enter\",\"due\",\"new\"]"),
    )
  })
}

///|
test "synchronous point queries respect stacking, clipping, mutations and pending scroll" {
  if is_stub_shim() { return }
  let html =
    #|<!doctype html><html><head><style>html,body{margin:0}body{height:200px}#wrap{position:relative;overflow:hidden;width:90px;height:80px}#floor{position:absolute;left:0;top:0;width:260px;height:120px;z-index:-1}#long{height:200px}#chip{position:absolute;left:10px;top:10px;width:190px;height:45px;opacity:0}</style></head><body><div id="floor"></div><div id="wrap"><div id="long"></div><div id="chip"></div></div></body></html>
  let vfs = @assets.Vfs::new().add_utf8("points.html", html)
  with_runtime(vfs, rt => {
    assert_eq(dispatch_window(rt, "[\"create\",\"view\",320,240]"), 1)
    assert_eq(dispatch_window(rt, "[\"loadFile\",1,\"points.html\",null]"), 1)
    guard rt.windows.get(1UL) is Some(win) else { fail("missing window") }
    assert_true(sync_renderer_dom(rt, 1UL))
    let script =
      #|(()=> {
      #|  const wrap = document.querySelector('#wrap');
      #|  const top = document.querySelector('#chip');
      #|  const label = n => n && (n.id || n.localName);
      #|  const first = () => label(document.elementFromPoint(25,25));
      #|  const stack = () => document.elementsFromPoint(25,25).map(label).join(' ');
      #|  const result = [first(), stack(), label(document.elementFromPoint(150,25))];
      #|  top.style.pointerEvents = 'none';
      #|  result.push(first(), stack());
      #|  top.style.pointerEvents = 'auto';
      #|  const copy = top.cloneNode(true);
      #|  copy.setAttribute('data-crater-domid', String(top._uid || 2));
      #|  wrap.appendChild(copy);
      #|  result.push(document.elementFromPoint(25,25) === copy);
      #|  copy.remove();
      #|  wrap.scrollTop = 900;
      #|  result.push(first(), stack(), wrap.scrollTop);
      #|  wrap.scrollTop = 0;
      #|  result.push(first(), stack());
      #|  return result;
      #|})()
    // The duplicate must not alias the committed target, and scratch
    // reads must not move the displayed scroll port or consume layout.
    let layouts = win.layout.layout_pass_count()
    let expected =
      #|["chip","chip long wrap body floor html","body","long","long wrap body floor html",true,"long","long wrap body floor html",120,"chip","chip long wrap body floor html"]
    assert_eq(
      win.renderer_eval_json(script, "points"),
      Some(expected),
    )
    assert_eq(win.layout.layout_pass_count(), layouts)
    assert_true(sync_renderer_dom(rt, 1UL))
    assert_eq(win.renderer_eval_json("document.elementFromPoint(25,25).id", "live"), Some("\"chip\""))
  })
}

///|
test "synchronous page clients include a newly required bar before a frame is published" {
  if is_stub_shim() { return }
  let html =
    #|<!doctype html><html><head><style>html,body{margin:0}#doc{width:60px;height:80px}#pin{position:fixed;right:0;top:40px;width:8px;height:20px}</style></head><body><div id="doc"></div><aside id="pin"></aside></body></html>
  let vfs = @assets.Vfs::new().add_utf8("client.html", html)
  with_runtime(vfs, rt => {
    assert_eq(dispatch_window(rt, "[\"create\",\"view\",660,400]"), 1)
    assert_eq(dispatch_window(rt, "[\"loadFile\",1,\"client.html\",null]"), 1)
    guard rt.windows.get(1UL) is Some(win) else { fail("missing window") }
    assert_true(sync_renderer_dom(rt, 1UL))
    let script =
      #|(() => {
      #|  const e = document.documentElement, d = document.querySelector('#doc');
      #|  const read = () => [e.clientWidth,e.clientHeight,e.scrollWidth,e.scrollHeight,window.scrollX,window.scrollY];
      #|  const samples = [read()];
      #|  window.moved = 0;
      #|  window.addEventListener('scroll', () => window.moved++);
      #|  d.style.height = '401px';
      #|  samples.push(read());
      #|  d.style.width = '650px';
      #|  d.style.height = '420px';
      #|  window.scrollTo(1000,1000);
      #|  samples.push(read(),document.elementFromPoint(640,45)?.id);
      #|  d.style.height = '80px';
      #|  samples.push(read(),window.moved);
      #|  return samples;
      #|})()
    let layouts = win.layout.layout_pass_count()
    let expected =
      #|[[660,400,660,400,0,0],[645,400,645,401,0,0],[645,385,650,420,5,35],"pin",[660,400,660,400,0,0],0]
    assert_eq(
      win.renderer_eval_json(script, "clients"),
      Some(expected),
    )
    assert_eq(win.layout.layout_pass_count(), layouts)
    assert_true(sync_renderer_dom(rt, 1UL))
    assert_eq(
      win.renderer_eval_json("[document.scrollingElement.clientWidth,window.scrollY,window.moved]", "frame"),
      Some("[660,0,0]"),
    )
  })
}

///|
test "horizontal RTL requests use signed private geometry and notify only after publication" {
  if is_stub_shim() { return }
  let html =
    #|<!doctype html><html><head><style>html,body{margin:0}main{width:220px;height:90px;overflow:auto}div{width:430px;height:30px}footer{width:830px;height:30px}</style></head><body><main id="port"><div id="lane"></div></main><footer></footer></body></html>
  let vfs = @assets.Vfs::new().add_utf8("inline.html", html)
  with_runtime(vfs, rt => {
    assert_eq(dispatch_window(rt, "[\"create\",\"view\",660,400]"), 1)
    assert_eq(dispatch_window(rt, "[\"loadFile\",1,\"inline.html\",null]"), 1)
    guard rt.windows.get(1UL) is Some(win) else { fail("missing window") }
    assert_true(sync_renderer_dom(rt, 1UL))
    let script =
      #|(() => {
      #|  const e = document.documentElement, p = document.querySelector('#port');
      #|  const lane = document.querySelector('#lane'), wide = document.querySelector('footer');
      #|  const read = () => [window.scrollX,p.scrollLeft,p.scrollWidth,lane.getBoundingClientRect().x];
      #|  window.calls = [0,0];
      #|  window.addEventListener('scroll', () => window.calls[0]++);
      #|  p.addEventListener('scroll', () => window.calls[1]++);
      #|  e.dir = 'RTL';
      #|  p.scrollLeft = -50;
      #|  window.scrollTo(-70,0);
      #|  const samples = [read()];
      #|  p.scrollBy({left:-900});
      #|  window.scrollBy({left:-900});
      #|  samples.push(read());
      #|  lane.style.width = '110px';
      #|  wide.style.width = '380px';
      #|  samples.push(read());
      #|  lane.style.width = '430px';
      #|  wide.style.width = '830px';
      #|  samples.push(read());
      #|  p.style.direction = 'ltr';
      #|  p.scrollLeft = -80;
      #|  samples.push(read());
      #|  p.scrollLeft = 36;
      #|  window.scrollTo(-45,0);
      #|  samples.push(read(),window.calls);
      #|  return samples;
      #|})()
    let layouts = win.layout.layout_pass_count()
    let expected =
      #|[[-70,-50,430,350],[-170,-210,430,610],[0,0,220,550],[0,0,430,230],[0,0,430,440],[-45,36,430,449],[0,0]]
    assert_eq(
      win.renderer_eval_json(script, "signed"),
      Some(expected),
    )
    assert_eq(win.layout.layout_pass_count(), layouts)
    assert_true(sync_renderer_dom(rt, 1UL))
    assert_eq(
      win.renderer_eval_json("[window.scrollX,document.querySelector('#port').scrollLeft,window.calls]", "published"),
      Some("[-45,36,[1,1]]"),
    )
  })
}

///|
test "renderer globals and wheel listener defaults decide whether native scrolling is allowed" {
  if is_stub_shim() { return }
  let html = "<!doctype html><html><body><main><div></div></main></body></html>"
  let vfs = @assets.Vfs::new().add_utf8("events.html", html)
  with_runtime(vfs, rt => {
    assert_eq(dispatch_window(rt, "[\"create\",\"view\",400,300]"), 1)
    assert_eq(dispatch_window(rt, "[\"loadFile\",1,\"events.html\",null]"), 1)
    guard rt.windows.get(1UL) is Some(win) else { fail("missing window") }
    assert_true(sync_renderer_dom(rt, 1UL))
    let script =
      #|(() => {
      #|  const pane = document.querySelector('main'), field = pane.firstChild, calls = [];
      #|  const wheel = () => field.dispatchEvent(new WheelEvent('wheel',{bubbles:true,cancelable:true}));
      #|  function observe(e) { e.preventDefault(); calls.push([this === window,e.defaultPrevented]); }
      #|  const active = {handleEvent(e) { e.preventDefault(); calls.push([this === active,e.defaultPrevented]); }};
      #|  addEventListener('wheel',observe);
      #|  const allowed = [wheel()];
      #|  removeEventListener('wheel',observe);
      #|  document.addEventListener('wheel',active,{passive:false,once:true});
      #|  allowed.push(wheel(),wheel());
      #|  document.body.addEventListener('wheel',active);
      #|  allowed.push(wheel());
      #|  pane.remove();
      #|  allowed.push(wheel());
      #|  return [allowed,calls];
      #|})()
    assert_eq(
      win.renderer_eval_json(script, "delegated"),
      Some("[[true,false,true,true,true],[[true,false],[true,true],[true,false]]]"),
    )
  })
}

///|
test "a bottom-origin column exposes clamped geometry, reveal and deferred notifications" {
  if is_stub_shim() { return }
  let html =
    #|<!doctype html><html><head><style>html,body{margin:0}main{display:flex;flex-direction:column-reverse;overflow:auto;width:200px;height:164px}article{flex:none;width:144px;height:286px;position:relative}aside{position:absolute;left:4px;top:6px;width:50px;height:24px}</style></head><body><main id="port"><article id="lane"><aside id="goal"></aside></article></main></body></html>
  let vfs = @assets.Vfs::new().add_utf8("bottom.html", html)
  with_runtime(vfs, rt => {
    assert_eq(dispatch_window(rt, "[\"create\",\"view\",660,400]"), 1)
    assert_eq(dispatch_window(rt, "[\"loadFile\",1,\"bottom.html\",null]"), 1)
    guard rt.windows.get(1UL) is Some(win) else { fail("missing window") }
    assert_true(sync_renderer_dom(rt, 1UL))
    let script =
      #|(() => {
      #|  const [p,l,g]=['port','lane','goal'].map(n=>document.getElementById(n));
      #|  const read=()=>[p.scrollLeft,p.scrollTop,p.clientWidth,p.clientHeight,p.scrollWidth,p.scrollHeight,
      #|    l.getBoundingClientRect().x,l.getBoundingClientRect().y,g.getBoundingClientRect().x,g.getBoundingClientRect().y];
      #|  window.calls = []
      #|  p.addEventListener('scroll',()=>window.calls.push(p.scrollTop))
      #|  p.scrollTop=-40
      #|  const a=[read()]
      #|  p.scrollBy({top:-500})
      #|  a.push(read())
      #|  l.style.height='70px'
      #|  a.push(read())
      #|  l.style.height='286px'
      #|  a.push(read())
      #|  p.scrollTo({top:30})
      #|  a.push(read())
      #|  g.scrollIntoView({block:'nearest',inline:'nearest'})
      #|  a.push(read(),[...window.calls])
      #|  return a
      #|})()
    let layouts = win.layout.layout_pass_count()
    assert_eq(
      win.renderer_eval_json(script, "reverse"),
      Some(
        #|[[0,-40,185,164,185,286,0,-82,4,-76],[0,-122,185,164,185,286,0,0,4,6],[0,0,200,164,200,164,0,94,4,100],[0,0,185,164,185,286,0,-122,4,-116],[0,0,185,164,185,286,0,-122,4,-116],[0,-116,185,164,185,286,0,-6,4,0],[]]
      ),
    )
    assert_eq(win.layout.layout_pass_count(), layouts)
    assert_true(sync_renderer_dom(rt, 1UL))
    assert_eq(
      win.renderer_eval_json("[document.getElementById('port').scrollTop,window.calls]", "published"),
      Some("[-116,[-116]]"),
    )
  })
}

///|
test "frame timer cutoff uses custom renderer realm and its microtask checkpoint" {
  let evaluations : Array[(String, String)] = []
  let drains : Ref[Int] = { val: 0 }
  let fired : Ref[Bool] = { val: false }
  let backend : @electron_v2.RendererBackend = {
    name: "timer-test-realm",
    create_realm: fn() {
      Ok({
        backend_name: "timer-test-realm",
        eval_script: fn(_src, _file) { Ok(()) },
        eval_module: fn(_src, _spec) { Ok(()) },
        register_module: fn(_p, _s, _u, _src) { Ok(()) },
        eval_json: fn(src, file) {
          evaluations.push((src, file))
          if file == "<frame-timers>" && fired.val { Some("true") } else { Some("false") }
        },
        install_measure: fn(_h) { true },
        install_host_function: fn(_name, _h) { true },
        drain_microtasks: fn() {
          drains.val = drains.val + 1
          Ok(())
        },
        dispose: fn() { () },
      })
    },
  }
  @electron_v2.register_renderer_backend(Some(backend))
  defer @electron_v2.register_renderer_backend(None)
  with_runtime(@assets.Vfs::new(), rt => {
    assert_true(rt.create_window("TimerRealm", 320.0, 200.0) is Ok(1UL))
    guard rt.windows.get(1UL) is Some(win) else { fail("missing window") }
    assert_eq(rt.v8_renderer_contexts_created(), 0)
    assert_true(win.has_custom_renderer_realm())
    evaluations.clear()
    let before = drains.val
    assert_false(run_frame_timers(win, None))
    assert_eq(evaluations.length(), 0)
    assert_eq(drains.val, before)
    assert_false(run_frame_timers(win, Some((1000.0, 7.0))))
    assert_eq(evaluations.length(), 1)
    assert_eq(drains.val, before)
    fired.val = true
    assert_true(run_frame_timers(win, Some((1000.0, 7.0))))
    let timer_evals = evaluations.filter(e => e.1 == "<frame-timers>")
    assert_eq(timer_evals.length(), 2)
    assert_eq(timer_evals[0], timer_evals[1])
    let start = 1000.0
    let last = 7.0
    assert_true(timer_evals[0].0.contains("__emoonRunTimers([\{start},\{last}])"))
    assert_eq(drains.val, before + 1)
    assert_eq(rt.v8_renderer_contexts_created(), 0)
  })
}

///|
test "frame timer cutoff drains dual custom preload and renderer realms once" {
  let evaluations : Array[(String, String)] = []
  let renderer_drains : Ref[Int] = { val: 0 }
  let preload_drains : Ref[Int] = { val: 0 }
  let fired : Ref[Bool] = { val: false }
  fn backend(name : String, drains : Ref[Int], preload : Bool) -> @electron_v2.RendererBackend {
    {
      name,
      create_realm: fn() {
        Ok({
          backend_name: name,
          eval_script: fn(_src, _file) { Ok(()) },
          eval_module: fn(_src, _spec) { Ok(()) },
          register_module: fn(_p, _s, _u, _src) { Ok(()) },
          eval_json: fn(src, file) {
            if file == "<frame-timers>" {
              evaluations.push((src, if preload { "preload-timer" } else { file }))
              Some(if fired.val { "true" } else { "false" })
            } else {
              Some("false")
            }
          },
          install_measure: fn(_h) { true },
          install_host_function: fn(_name, _h) { true },
          drain_microtasks: fn() {
            drains.val = drains.val + 1
            Ok(())
          },
          dispose: fn() { () },
        })
      },
    }
  }
  @electron_v2.register_renderer_backend(Some(backend("timer-renderer", renderer_drains, false)))
  @electron_v2.register_preload_backend(Some(backend("timer-preload", preload_drains, true)))
  defer {
    @electron_v2.register_preload_backend(None)
    @electron_v2.register_renderer_backend(None)
  }
  with_runtime(@assets.Vfs::new(), rt => {
    assert_true(rt.create_window("DualTimerRealm", 320.0, 200.0) is Ok(1UL))
    guard rt.windows.get(1UL) is Some(win) else { fail("missing window") }
    assert_eq(rt.v8_renderer_contexts_created(), 0)
    assert_eq(rt.v8_preload_contexts_created(), 0)
    assert_true(win.has_custom_renderer_realm())
    assert_true(win.has_custom_preload_realm())
    let r = renderer_drains.val
    let p = preload_drains.val
    assert_false(run_frame_timers(win, None))
    assert_false(run_frame_timers(win, Some((1000.0, 7.0))))
    assert_eq(evaluations.length(), 1)
    assert_eq(renderer_drains.val, r)
    assert_eq(preload_drains.val, p)
    fired.val = true
    assert_true(run_frame_timers(win, Some((1000.0, 7.0))))
    assert_eq(evaluations.length(), 2)
    assert_eq(evaluations[0], evaluations[1])
    assert_eq(evaluations[0].1, "<frame-timers>")
    assert_eq(renderer_drains.val, r + 1)
    assert_eq(preload_drains.val, p + 1)
    assert_eq(rt.v8_renderer_contexts_created(), 0)
    assert_eq(rt.v8_preload_contexts_created(), 0)
  })
}

///|
test "fractional overflow keeps the signed origin across immediate reads and resizes" {
  if is_stub_shim() { return }
  let html =
    #|<!doctype html><html><head><style>html,body{margin:0}main{overflow:hidden;width:200px;height:84px;direction:rtl}main div{width:300.5px;height:68px}section{display:flex;flex-direction:column-reverse;overflow:hidden;width:180px;height:164px}section div{flex:none;width:146px;height:286.5px}</style></head><body><main id="left"><div id="row"></div></main><section id="bottom"><div id="column"></div></section></body></html>
  let vfs = @assets.Vfs::new().add_utf8("edges.html", html)
  with_runtime(vfs, rt => {
    assert_eq(dispatch_window(rt, "[\"create\",\"view\",660,400]"), 1)
    assert_eq(dispatch_window(rt, "[\"loadFile\",1,\"edges.html\",null]"), 1)
    guard rt.windows.get(1UL) is Some(win) else { fail("missing window") }
    assert_true(sync_renderer_dom(rt, 1UL))
    let script =
      #|(() => {
      #|  const [x,y,r,c]=['left','bottom','row','column'].map(key=>document.getElementById(key))
      #|  const seek=v=>{x.scrollLeft=v;y.scrollTop=v}
      #|  const resize=f=>{r.style.width=(300+f)+'px';c.style.height=(286+f)+'px'}
      #|  const rows=[]
      #|  const record=()=>rows.push([x.scrollLeft, y.scrollTop, x.clientWidth, x.scrollWidth, y.clientHeight, y.scrollHeight, r.getBoundingClientRect().x,c.getBoundingClientRect().y])
      #|  record();seek(500);record();seek(-500);record();seek(0);record()
      #|  resize(0);seek(500);record();seek(-500);record();resize(0.5);seek(500);record()
      #|  resize(0.25);record();resize(0.75);seek(-500);record();seek(500);record()
      #|  return rows
      #|})()
    let layouts = win.layout.layout_pass_count()
    assert_eq(
      win.renderer_eval_json(script, "edges"),
      Some(
        #|[[0,0,200,301,164,287,-100.5,-38.5],[1,1,200,301,164,287,-101.5,-39.5],[-100,-122,200,301,164,287,-0.5,83.5],[0,0,200,301,164,287,-100.5,-38.5],[0,0,200,300,164,286,-100,-38],[-100,-122,200,300,164,286,0,84],[1,1,200,301,164,287,-101.5,-39.5],[0,0,200,300,164,286,-100.25,-38.25],[-100,-122,200,301,164,287,-0.75,83.25],[1,1,200,301,164,287,-101.75,-39.75]]
      ),
    )
    assert_eq(win.layout.layout_pass_count(), layouts)
    assert_true(sync_renderer_dom(rt, 1UL))
    assert_eq(
      win.renderer_eval_json(
        "[document.getElementById('left').scrollLeft,document.getElementById('bottom').scrollTop]",
        "committed",
      ),
      Some("[1,1]"),
    )
  })
}
