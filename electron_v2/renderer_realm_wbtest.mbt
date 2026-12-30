///|
test "register_renderer_backend skips V8 renderer context creation and invokes dispose" {
  let created : Ref[Int] = { val: 0 }
  let disposed : Ref[Int] = { val: 0 }
  let evals : Array[String] = []
  let backend : RendererBackend = {
    name: "test-custom-renderer",
    create_realm: fn() {
      created.val = created.val + 1
      Ok({
        backend_name: "test-custom-renderer",
        eval_script: fn(src, _file) {
          evals.push(src)
          Ok(())
        },
        eval_module: fn(_src, _spec) { Ok(()) },
        register_module: fn(_p, _s, _u, _src) { Ok(()) },
        eval_json: fn(_src, _file) { Some("true") },
        install_measure: fn(_h) { true },
        install_host_function: fn(_name, _h) { true },
        drain_microtasks: fn() { Ok(()) },
        dispose: fn() { disposed.val = disposed.val + 1 },
      })
    },
  }
  assert_eq(active_renderer_backend_name(), "v8")
  register_renderer_backend(Some(backend))
  defer register_renderer_backend(None)
  assert_eq(active_renderer_backend_name(), "test-custom-renderer")
  let vfs = @assets.Vfs::new().add_utf8("index.html", "<html><body></body></html>")
  let rt = match ElectronV2Runtime::start(vfs, worker_threads=1) {
    Ok(r) => r
    Err(e) => fail(e)
  }
  let win_id = match rt.create_window("CustomRenderer", 320.0, 200.0) {
    Ok(id) => id
    Err(e) => {
      let _ = rt.shutdown()
      fail(e)
    }
  }
  assert_eq(rt.v8_renderer_contexts_created(), 0)
  assert_eq(created.val, 1)
  guard rt.windows.get(win_id) is Some(win) else {
    let _ = rt.shutdown()
    fail("missing window")
  }
  assert_eq(win.renderer_backend_name(), "test-custom-renderer")
  assert_true(win.has_custom_renderer_realm())
  assert_true(win.renderer_eval_script("1+1", "<test>") is Ok(_))
  assert_eq(evals.length(), 1)
  assert_true(win.begin_document() is Ok(_))
  assert_eq(created.val, 1)
  assert_true(win.begin_document() is Ok(_))
  assert_eq(disposed.val, 1)
  assert_eq(created.val, 2)
  assert_eq(rt.v8_renderer_contexts_created(), 0)
  assert_true(rt.destroy_window(win_id) is Ok(_))
  assert_eq(disposed.val, 2)
  assert_true(rt.shutdown() is Ok(_))
}

///|
test "register_preload_backend and register_renderer_backend skip all V8 window contexts" {
  let created : Ref[Int] = { val: 0 }
  let disposed : Ref[Int] = { val: 0 }
  let backend : RendererBackend = {
    name: "test-custom-dual",
    create_realm: fn() {
      created.val = created.val + 1
      Ok({
        backend_name: "test-custom-dual",
        eval_script: fn(_src, _file) { Ok(()) },
        eval_module: fn(_src, _spec) { Ok(()) },
        register_module: fn(_p, _s, _u, _src) { Ok(()) },
        eval_json: fn(_src, _file) { Some("true") },
        install_measure: fn(_h) { true },
        install_host_function: fn(_name, _h) { true },
        drain_microtasks: fn() { Ok(()) },
        dispose: fn() { disposed.val = disposed.val + 1 },
      })
    },
  }
  assert_eq(active_preload_backend_name(), "v8")
  register_preload_backend(Some(backend))
  register_renderer_backend(Some(backend))
  defer {
    register_preload_backend(None)
    register_renderer_backend(None)
  }
  assert_eq(active_preload_backend_name(), "test-custom-dual")
  let vfs = @assets.Vfs::new().add_utf8("index.html", "<html><body></body></html>")
  let rt = match ElectronV2Runtime::start(vfs, worker_threads=1) {
    Ok(r) => r
    Err(e) => fail(e)
  }
  let win_id = match rt.create_window("CustomDual", 320.0, 200.0) {
    Ok(id) => id
    Err(e) => {
      let _ = rt.shutdown()
      fail(e)
    }
  }
  assert_eq(rt.v8_preload_contexts_created(), 0)
  assert_eq(rt.v8_renderer_contexts_created(), 0)
  assert_eq(created.val, 2)
  guard rt.windows.get(win_id) is Some(win) else {
    let _ = rt.shutdown()
    fail("missing window")
  }
  assert_eq(win.preload_backend_name(), "test-custom-dual")
  assert_eq(win.renderer_backend_name(), "test-custom-dual")
  assert_true(win.has_custom_preload_realm())
  assert_true(win.has_custom_renderer_realm())
  assert_true(win.begin_document() is Ok(_))
  assert_eq(created.val, 2)
  assert_true(win.begin_document() is Ok(_))
  assert_eq(disposed.val, 2)
  assert_eq(created.val, 4)
  assert_eq(rt.v8_preload_contexts_created(), 0)
  assert_eq(rt.v8_renderer_contexts_created(), 0)
  assert_true(rt.destroy_window(win_id) is Ok(_))
  assert_eq(disposed.val, 4)
  assert_true(rt.shutdown() is Ok(_))
}

///|
test "custom preload without custom renderer is rejected cleanly" {
  let backend : RendererBackend = {
    name: "test-preload-only",
    create_realm: fn() {
      Ok({
        backend_name: "test-preload-only",
        eval_script: fn(_src, _file) { Ok(()) },
        eval_module: fn(_src, _spec) { Ok(()) },
        register_module: fn(_p, _s, _u, _src) { Ok(()) },
        eval_json: fn(_src, _file) { Some("true") },
        install_measure: fn(_h) { true },
        install_host_function: fn(_name, _h) { true },
        drain_microtasks: fn() { Ok(()) },
        dispose: fn() { () },
      })
    },
  }
  register_preload_backend(Some(backend))
  register_renderer_backend(None)
  defer {
    register_preload_backend(None)
    register_renderer_backend(None)
  }
  assert_true(new_document() is Err(_))
}

///|
test "alloc_bridge_token produces unpredictable 128-bit hex tokens" {
  let t1 = match alloc_bridge_token() {
    Ok(t) => t
    Err(e) => fail(e)
  }
  let t2 = match alloc_bridge_token() {
    Ok(t) => t
    Err(e) => fail(e)
  }
  assert_true(t1.has_prefix("emoon_bt_"))
  assert_eq(t1.length(), 41)
  assert_true(t1 != t2)
}
