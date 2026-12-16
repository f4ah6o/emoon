///|
let cute_desktop_plan_json : String =
  #|{
  #|  "profile": "cute-desktop",
  #|  "upstream_tag": "v26.15.0",
  #|  "upstream_commit": "d818f1a89471e73fe9d139b743784b7a9d24224c",
  #|  "configure_flags": [
  #|    "--disable-single-executable-application",
  #|    "--enable-lto",
  #|    "--shared",
  #|    "--without-amaro",
  #|    "--without-ffi",
  #|    "--without-inspector",
  #|    "--without-lief",
  #|    "--without-npm",
  #|    "--without-sqlite",
  #|    "--without-wasi"
  #|  ],
  #|  "patches": [
  #|    "patches/v26.15.0/0001-without-wasi.patch"
  #|  ],
  #|  "included_capabilities": [
  #|    "code_cache",
  #|    "compression",
  #|    "core",
  #|    "crypto",
  #|    "dns",
  #|    "filesystem",
  #|    "http",
  #|    "http2",
  #|    "intl",
  #|    "networking",
  #|    "snapshot",
  #|    "subprocess",
  #|    "tls",
  #|    "workers"
  #|  ],
  #|  "excluded_capabilities": [
  #|    "amaro",
  #|    "ffi",
  #|    "inspector",
  #|    "lief",
  #|    "npm",
  #|    "sea",
  #|    "sqlite",
  #|    "wasi"
  #|  ],
  #|  "strip_binary": true
  #|}

///|
let cute_minimal_plan_json : String =
  #|{
  #|  "profile": "cute-minimal",
  #|  "upstream_tag": "v26.15.0",
  #|  "upstream_commit": "d818f1a89471e73fe9d139b743784b7a9d24224c",
  #|  "configure_flags": [
  #|    "--disable-single-executable-application",
  #|    "--without-amaro",
  #|    "--without-ffi",
  #|    "--without-inspector",
  #|    "--without-intl",
  #|    "--without-lief",
  #|    "--without-node-code-cache",
  #|    "--without-node-snapshot",
  #|    "--without-npm",
  #|    "--without-sqlite",
  #|    "--without-ssl",
  #|    "--without-wasi"
  #|  ],
  #|  "patches": [
  #|    "patches/v26.15.0/0001-without-wasi.patch"
  #|  ],
  #|  "included_capabilities": [
  #|    "core",
  #|    "filesystem"
  #|  ],
  #|  "excluded_capabilities": [
  #|    "amaro",
  #|    "crypto",
  #|    "ffi",
  #|    "inspector",
  #|    "intl",
  #|    "lief",
  #|    "npm",
  #|    "sea",
  #|    "snapshot",
  #|    "code_cache",
  #|    "sqlite",
  #|    "tls",
  #|    "wasi"
  #|  ],
  #|  "strip_binary": true
  #|}

///|
test "parse cute-desktop plan and adapt for static libnode" {
  let plan = match parse_nodecute_plan_json(cute_desktop_plan_json) {
    Ok(p) => p
    Err(e) => fail("unexpected parse error: " + e)
  }
  assert_eq(plan.profile, "cute-desktop")
  assert_eq(plan.upstream_tag, "v26.15.0")
  assert_eq(strip_v_prefix(plan.upstream_tag), "26.15.0")

  // DeepSeek Harness validation must succeed for cute-desktop
  assert_eq(validate_for_deepseek_harness(plan), Ok(()))

  let spec = adapt_for_static_libnode(plan)
  assert_true(spec.effective_configure_flags.contains("--enable-static"))
  assert_true(!spec.effective_configure_flags.contains("--shared"))
  assert_true(!spec.effective_configure_flags.contains("--enable-lto"))
  assert_true(spec.effective_configure_flags.contains("--without-wasi"))
  assert_true(spec.effective_configure_flags.contains("--without-sqlite"))
  assert_true(spec.effective_configure_flags.contains("--without-inspector"))
  assert_true(!spec.effective_configure_flags.contains("--without-corepack"))
  assert_true(spec.effective_configure_flags.contains("--without-node-snapshot"))
  assert_true(spec.effective_configure_flags.contains("--with-intl=small-icu"))
  assert_eq(spec.patches, ["patches/v26.15.0/0001-without-wasi.patch"])
  assert_true(spec.expected_absent_symbols.contains("uvwasi_"))
  assert_true(spec.expected_absent_symbols.contains("node::wasi::"))
  assert_true(spec.expected_absent_modules.contains("node:wasi"))
  assert_true(spec.expected_absent_modules.contains("node:sqlite"))
  assert_true(spec.expected_absent_modules.contains("node:inspector"))

  let manifest = spec.to_manifest_json()
  assert_true(manifest.contains("\"builder\": \"nodecute\""))
  assert_true(manifest.contains("\"profile\": \"cute-desktop\""))
  assert_true(manifest.contains("\"0001-without-wasi.patch\"") || manifest.contains("0001-without-wasi.patch"))
}

///|
test "cute-minimal fails DeepSeek Harness capability check and preserves --without-intl" {
  let plan = match parse_nodecute_plan_json(cute_minimal_plan_json) {
    Ok(p) => p
    Err(e) => fail("unexpected parse error: " + e)
  }
  match validate_for_deepseek_harness(plan) {
    Ok(_) => fail("expected cute-minimal to fail DSH capability check")
    Err(missing) => {
      assert_true(missing.contains("crypto"))
      assert_true(missing.contains("tls"))
      assert_true(missing.contains("http"))
      assert_true(missing.contains("subprocess"))
      assert_true(missing.contains("workers"))
    }
  }
  let spec = adapt_for_static_libnode(plan)
  assert_true(spec.effective_configure_flags.contains("--without-intl"))
  assert_true(!spec.effective_configure_flags.contains("--with-intl=small-icu"))
}
