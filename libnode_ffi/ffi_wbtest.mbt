///|
test "libnode_ffi platform and window isolate lifecycle" {
  let ver = shim_version()
  assert_true(ver.contains("24.22.3"))
  assert_true(platform_init(threads=2) is Ok(_))
  let iso = match isolate_create() {
    Ok(i) => i
    Err(e) => fail(e)
  }
  let preload = match iso.create_context(ContextKind::Preload) {
    Ok(c) => c
    Err(e) => fail(e)
  }
  let renderer = match iso.create_context(ContextKind::Renderer) {
    Ok(c) => c
    Err(e) => fail(e)
  }
  assert_true(
    context_bridge_expose(preload, renderer, "dshDesktop", "{\"methods\":[\"getVersion\"]}")
    is Ok(_),
  )
  assert_true(iso.perform_microtask_checkpoint() is Ok(_))
  assert_true(preload.revoke_handles() is Ok(_))
  assert_true(preload.destroy() is Ok(_))
  assert_true(renderer.destroy() is Ok(_))
  assert_true(iso.destroy() is Ok(_))
  assert_true(platform_shutdown() is Ok(_))
}
