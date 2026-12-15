///|
test "NativeAddonRegistry records ABI/extraction and fails explicitly on unresolved addons (Spec 2.2)" {
  let reg = NativeAddonRegistry::new(137) // Node 24 ABI
  reg.register({
    name: "@deepseek-ai/dsh-shared-texture",
    napi_version: 9,
    requires_physical_file: true,
    status: AddonStatus::Unresolved("Linux shared-texture native build not staged"),
  })
  reg.register({
    name: "builtin-test-addon",
    napi_version: 9,
    requires_physical_file: false,
    status: AddonStatus::Resolved("static:builtin_test_addon"),
  })

  assert_eq(reg.resolve("builtin-test-addon"), Ok("static:builtin_test_addon"))
  match reg.resolve("@deepseek-ai/dsh-shared-texture") {
    Err(msg) => {
      assert_true(msg.contains("dsh-shared-texture"))
      assert_true(msg.contains("physical_extract=true"))
    }
    Ok(_) => fail("unresolved native addon must fail explicitly")
  }
  assert_true(reg.resolve("unknown-addon") is Err(_))
}
