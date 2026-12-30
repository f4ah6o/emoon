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

///|
test "posix_os_helpers platform, sha256, random_bytes, and spawn_sync" {
  let p = platform_name()
  assert_true(p == "linux" || p == "darwin")
  let a = arch_name()
  assert_true(a == "x64" || a == "arm64")
  assert_eq(
    sha256_hex(@utf8.encode("abc")),
    "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
  )
  match random_bytes_hex(16) {
    Some(h) => assert_eq(h.length(), 32)
    None => fail("random_bytes_hex failed")
  }
  let env_s = env_json()
  assert_true(env_s.has_prefix("{") && env_s.has_suffix("}"))
  let out = spawn_sync_json("/bin/echo", ["/bin/echo", "ok"], "", [], 5000)
  assert_true(out.contains("\"status\":0"))
}
