///|
let cute_emoon_plan_json : String =
  #|{
  #|  "lockfile_version": 1,
  #|  "profile": "cute-emoon",
  #|  "target": "linux-amd64",
  #|  "build_mode": "libnode-static",
  #|  "upstream_tag": "v26.15.0",
  #|  "upstream_commit": "d818f1a89471e73fe9d139b743784b7a9d24224c",
  #|  "configure_flags": [
  #|    "--disable-single-executable-application",
  #|    "--enable-static",
  #|    "--with-intl=small-icu",
  #|    "--without-amaro",
  #|    "--without-brotli",
  #|    "--without-ffi",
  #|    "--without-inspector",
  #|    "--without-lief",
  #|    "--without-node-code-cache",
  #|    "--without-node-snapshot",
  #|    "--without-npm",
  #|    "--without-sqlite",
  #|    "--without-wasi",
  #|    "--without-zstd"
  #|  ],
  #|  "patches": [
  #|    "patches/v26.15.0/0001-without-wasi.patch",
  #|    "patches/v26.15.0/0002-js2c-exclude-file.patch",
  #|    "patches/v26.15.0/0003-without-zstd-brotli.patch"
  #|  ],
  #|  "js2c_excludes": [
  #|    "lib/ffi.js",
  #|    "lib/inspector.js",
  #|    "lib/sqlite.js",
  #|    "lib/wasi.js"
  #|  ],
  #|  "included_capabilities": [
  #|    "compression",
  #|    "core",
  #|    "crypto",
  #|    "dns",
  #|    "filesystem",
  #|    "http",
  #|    "http2",
  #|    "intl",
  #|    "networking",
  #|    "subprocess",
  #|    "tls",
  #|    "workers"
  #|  ],
  #|  "excluded_capabilities": [
  #|    "amaro",
  #|    "brotli",
  #|    "code_cache",
  #|    "ffi",
  #|    "inspector",
  #|    "lief",
  #|    "npm",
  #|    "sea",
  #|    "snapshot",
  #|    "sqlite",
  #|    "wasi",
  #|    "zstd"
  #|  ],
  #|  "strip_binary": true
  #|}

///|
let cute_minimal_plan_json : String =
  #|{
  #|  "lockfile_version": 1,
  #|  "profile": "cute-minimal",
  #|  "build_mode": "executable",
  #|  "upstream_tag": "v26.15.0",
  #|  "upstream_commit": "d818f1a89471e73fe9d139b743784b7a9d24224c",
  #|  "configure_flags": [
  #|    "--without-intl",
  #|    "--without-ssl",
  #|    "--without-wasi"
  #|  ],
  #|  "patches": [
  #|    "patches/v26.15.0/0001-without-wasi.patch"
  #|  ],
  #|  "js2c_excludes": [],
  #|  "included_capabilities": ["core", "filesystem"],
  #|  "excluded_capabilities": ["crypto", "tls", "http", "subprocess", "workers", "intl", "wasi"],
  #|  "strip_binary": true
  #|}

///|
test "parse cute-emoon libnode-static plan with P1 patches and js2c_excludes" {
  let plan = match parse_nodecute_plan_json(cute_emoon_plan_json) {
    Ok(p) => p
    Err(e) => fail("unexpected parse error: " + e)
  }
  assert_eq(plan.profile, "cute-emoon")
  assert_eq(plan.build_mode, "libnode-static")
  assert_eq(strip_v_prefix(plan.upstream_tag), "26.15.0")
  assert_eq(validate_for_deepseek_harness(plan), Ok(()))

  let spec = adapt_for_static_libnode(plan)
  assert_true(spec.effective_configure_flags.contains("--enable-static"))
  assert_true(!spec.effective_configure_flags.contains("--shared"))
  assert_true(spec.effective_configure_flags.contains("--with-intl=small-icu"))
  assert_true(spec.effective_configure_flags.contains("--without-wasi"))
  assert_true(spec.effective_configure_flags.contains("--without-brotli"))
  assert_true(spec.effective_configure_flags.contains("--without-zstd"))
  assert_true(spec.effective_configure_flags.contains("--without-sqlite"))
  assert_true(spec.effective_configure_flags.contains("--without-lief"))
  assert_true(spec.effective_configure_flags.contains("--without-node-code-cache"))
  assert_eq(spec.patches.length(), 3)
  assert_true(spec.js2c_excludes.contains("lib/wasi.js"))
  assert_true(spec.js2c_excludes.contains("lib/sqlite.js"))
  assert_true(spec.expected_absent_symbols.contains("uvwasi_"))
  assert_true(spec.expected_absent_symbols.contains("BrotliDecoder"))
  assert_true(spec.expected_absent_symbols.contains("node::zlib::Zstd"))
  assert_true(spec.expected_absent_modules.contains("node:wasi"))
  assert_true(spec.expected_absent_modules.contains("node:sqlite"))

  let manifest = spec.to_manifest_json()
  assert_true(manifest.contains("\"profile\": \"cute-emoon\""))
  assert_true(manifest.contains("0003-without-zstd-brotli.patch"))
  assert_true(manifest.contains("js2c_excludes"))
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
