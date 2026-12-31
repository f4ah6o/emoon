///|
/// Whitebox tests verifying byte-for-byte preservation of generated Main
/// bootstrap and Electron factory JS across the PR 1 host split, plus live
/// execution in a real `f4ah6o/heme` realm.

///|
test "heme_main_bootstrap_js preserves exact pre-split byte length and SHA-256" {
  let js = heme_main_bootstrap_js()
  let bytes = @utf8.encode(js)
  assert_eq(bytes.length(), 115331)
  assert_eq(
    @host_ffi.sha256_hex(bytes),
    "236be7900fd953c9f848160e138051037d701a93bf1ed6883cbecfddb3d1a95a",
  )
}

///|
test "prepare_electron_factory_js preserves exact pre-split byte length and SHA-256" {
  let js = prepare_electron_factory_js(@electron_v2.electron_virtual_module_js())
  let bytes = @utf8.encode(js)
  assert_eq(bytes.length(), 86220)
  assert_eq(
    @host_ffi.sha256_hex(bytes),
    "7f863df1ad4cea52a4d68d4e3c179505cb49ab45ead17cf211614e4e1df4455f",
  )
}

///|
test "split heme_main bootstrap and electron factory execute cleanly in heme realm" {
  let realm = match @heme_renderer.create_heme_renderer_realm() {
    Ok(r) => r
    Err(e) => fail("create_heme_renderer_realm failed: " + e)
  }
  defer (realm.dispose)()

  let exit_code : Ref[Int?] = { val: None }
  ignore((realm.install_host_function)("__emoonMainWindowCall", fn(_req) {
    "{\"rc\":-1,\"doc\":\"0\"}"
  }))
  ignore((realm.install_host_function)("__emoonMainTimerWake", fn(_due) { "" }))
  install_heme_os_host_functions(realm, exit_code, true)

  match (realm.eval_script)(heme_main_bootstrap_js(), "<wbtest-bootstrap>") {
    Ok(_) => ()
    Err(e) => fail("bootstrap eval failed: " + e)
  }
  assert_eq(
    (realm.eval_json)(
      "typeof globalThis.__emoonMainBoot === 'function' && typeof globalThis.__emoonNodeCliRun === 'function' && typeof globalThis.__emoonMainDeliverInvoke === 'function' && typeof globalThis.__emoonMainHasWork === 'function'",
      "<wbtest-bootstrap-check>",
    ),
    Some("true"),
  )

  let factory_js = prepare_electron_factory_js(
    @electron_v2.electron_virtual_module_js(),
  )
  match (realm.eval_script)(factory_js, "<wbtest-electron-factory>") {
    Ok(_) => ()
    Err(e) => fail("electron factory eval failed: " + e)
  }
  assert_eq(
    (realm.eval_json)(
      "typeof globalThis.__emoonCreateElectronModule === 'function'",
      "<wbtest-factory-check>",
    ),
    Some("true"),
  )
}
