///|
test "host_ffi provides pure POSIX helpers without libnode or V8" {
  let t0 = now_ms()
  sleep_ms(1)
  let t1 = now_ms()
  assert_true(t1 >= t0)

  let tok1 = match random_hex_16() {
    Some(s) => s
    None => fail("random_hex_16 returned None")
  }
  let tok2 = match random_hex_16() {
    Some(s) => s
    None => fail("random_hex_16 returned None")
  }
  assert_eq(tok1.length(), 32)
  assert_true(tok1 != tok2)

  let digest = sha256_hex(@utf8.encode("abc"))
  assert_eq(
    digest,
    "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
  )

  let plat = platform_name()
  assert_true(plat == "linux" || plat == "darwin")
  let arch = arch_name()
  assert_true(arch == "x64" || arch == "arm64" || arch == "unknown")
  assert_true(env_json().has_prefix("{"))
  assert_true(real_path("/").is_some())
  assert_true(stat_json("/").contains("\"isDirectory\":true"))
}
