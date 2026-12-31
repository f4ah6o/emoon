///|
/// PR 2 Layer 2 (Host reload bookkeeping & Main activeDocs eviction) tests.

///|
test "begin_document_load clears stale timer and dirty-flag bookkeeping maps" {
  with_runtime(@assets.Vfs::new(), fn(rt) {
    let id = match rt.create_window("PR2 Host Reload", 200.0, 120.0, visible=false) {
      Ok(w) => w
      Err(e) => fail(e)
    }
    renderer_timers_active.set(id, true)
    preload_ipc_dirty.set(id, true)
    renderer_res_dirty.set(id, true)
    assert_true(begin_document_load(rt, id))
    assert_true(renderer_timers_active.get(id) is None)
    assert_true(preload_ipc_dirty.get(id) is None)
    assert_true(renderer_res_dirty.get(id) is None)
  })
}

///|
test "Main bootstrap onLoadFile evicts superseded document keys from activeDocs" {
  let realm = match @heme_renderer.create_heme_renderer_realm() {
    Ok(r) => r
    Err(e) => fail("create_heme_renderer_realm failed: " + e)
  }
  defer (realm.dispose)()

  let vfs = @assets.Vfs::new()
    .add_utf8(
      "main.js",
      "const { app, BrowserWindow, ipcMain } = require('electron');\n" +
      "ipcMain.handle('ping', () => 'pong');\n" +
      "app.whenReady().then(async () => {\n" +
      "  const win = new BrowserWindow({ width: 320, height: 240, show: false });\n" +
      "  for (let i = 0; i < 25; i++) { await win.loadFile('index.html'); }\n" +
      "});\n",
    )
    .add_utf8("index.html", "<!doctype html><html><body>ok</body></html>")

  let exit_code : Ref[Int?] = { val: None }
  let doc_seq : Ref[Int] = { val: 0 }
  ignore((realm.install_host_function)("__emoonMainWindowCall", fn(req) {
    if req.contains("\"create\"") {
      "{\"rc\":1,\"doc\":\"0\"}"
    } else if req.contains("\"loadFile\"") {
      doc_seq.val += 1
      "{\"rc\":1,\"doc\":\"" + doc_seq.val.to_string() + "\"}"
    } else {
      "{\"rc\":0,\"doc\":\"0\"}"
    }
  }))
  ignore((realm.install_host_function)("__emoonMainTimerWake", fn(_due) { "" }))
  install_heme_os_host_functions(realm, exit_code, true, vfs=Some(vfs))

  match (realm.eval_script)(heme_main_bootstrap_js(), "<pr2-bootstrap>") {
    Ok(_) => ()
    Err(e) => fail("bootstrap eval failed: " + e)
  }
  match (realm.eval_script)(
    prepare_electron_factory_js(@electron_v2.electron_virtual_module_js()),
    "<pr2-factory>",
  ) {
    Ok(_) => ()
    Err(e) => fail("factory eval failed: " + e)
  }
  let cfg = Json::object(
    Map([
      ("appDir", Json::string("/@emoon-vfs")),
      ("entry", Json::string("main.js")),
      ("appName", Json::string("pr2-test")),
      ("appVersion", Json::string("0.0.1")),
      ("userDataDir", Json::string("/tmp/emoon-pr2-wbtest")),
      ("resourcesPath", Json::string("/@emoon-vfs")),
      ("execPath", Json::string("emoon")),
      ("isPackaged", Json::boolean(false)),
      ("appArgs", Json::array([])),
      ("testDriver", Json::string("")),
    ]),
  ).stringify()
  match (realm.call_global_str)("__emoonMainBoot", [cfg]) {
    Ok(_) => ()
    Err(e) => fail("__emoonMainBoot failed: " + e)
  }
  ignore((realm.call_global_str)("__emoonMainRunTimers", []))
  ignore((realm.drain_microtasks)())
  assert_eq(doc_seq.val, 25)
  assert_eq(
    (realm.eval_json)(
      "(() => { const c = globalThis.__emoonMainResourceCounts(); return c.activeDocs === 1 && c.latestDocByWindow === 1; })()",
      "<pr2-counts-after-25-loads>",
    ),
    Some("true"),
  )
  // Stale document token (1) must be rejected while latest document token (25) is accepted.
  assert_eq(
    (realm.call_global_str)("__emoonMainDeliverInvoke", ["1", "1", "100", "ping", "[]"]),
    Ok(Some("false")),
  )
  assert_eq(
    (realm.call_global_str)("__emoonMainDeliverInvoke", ["1", "25", "101", "ping", "[]"]),
    Ok(Some("true")),
  )
  ignore((realm.drain_microtasks)())
  (realm.collect_garbage)()
}
