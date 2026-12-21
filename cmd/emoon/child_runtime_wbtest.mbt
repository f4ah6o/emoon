///|
test "find_node_script_entry skips eval/print forms and extracts script after flags" {
  assert_eq(find_node_script_entry(["emoon", "-e", "1+1"]), None)
  assert_eq(find_node_script_entry(["emoon", "--eval", "1+1"]), None)
  assert_eq(
    find_node_script_entry(["emoon", "--eval=1+1", "/app/dsh-desktop-host/lib/index.js"]),
    None,
  )
  assert_eq(
    find_node_script_entry(["emoon", "-e=1+1", "/app/dsh-desktop-host/lib/index.js"]),
    None,
  )
  assert_eq(find_node_script_entry(["emoon", "-p", "2**10"]), None)
  assert_eq(find_node_script_entry(["emoon", "--print", "2**10"]), None)
  assert_eq(
    find_node_script_entry(["emoon", "--print=2**10", "/app/dsh-desktop-host/lib/index.js"]),
    None,
  )
  assert_eq(
    find_node_script_entry(["emoon", "-p=2**10", "/app/dsh-desktop-host/lib/index.js"]),
    None,
  )
  assert_eq(find_node_script_entry(["emoon", "-pe", "2**10"]), None)
  assert_eq(find_node_script_entry(["emoon", "-ep", "2**10"]), None)
  assert_eq(find_node_script_entry(["emoon", "--version"]), None)
  assert_eq(find_node_script_entry(["emoon", "--"]), None)
  assert_eq(
    find_node_script_entry([
      "emoon", "--expose-internals", "/app/dsh-desktop-host/lib/index.js", "/app",
      "/proj", "",
    ]),
    Some("/app/dsh-desktop-host/lib/index.js"),
  )
  assert_eq(
    find_node_script_entry([
      "emoon", "--import", "tsx", "--max-old-space-size", "4096", "--env-file",
      ".env", "scripts/run.ts",
    ]),
    Some("scripts/run.ts"),
  )
  assert_eq(
    find_node_script_entry(["emoon", "--", "-weird-script.js"]),
    Some("-weird-script.js"),
  )
  assert_eq(
    find_node_script_entry(["emoon", "--", "--eval=not-a-flag.js"]),
    Some("--eval=not-a-flag.js"),
  )
  assert_eq(
    find_node_script_entry(["emoon", "", "/app/dsh-desktop-host/lib/index.js"]),
    Some(""),
  )
  assert_eq(
    find_node_script_entry([
      "emoon", "/tmp/検証 スペース/dsh-desktop-host/lib/index.js", "", "引数🚀",
    ]),
    Some("/tmp/検証 スペース/dsh-desktop-host/lib/index.js"),
  )
}

///|
test "pack_nul_argv preserves empty strings and Unicode arguments" {
  let packed = pack_nul_argv(["/bin/helper", "--flag=1", "", "日本語"])
  let expected = @utf8.encode("/bin/helper\u0000--flag=1\u0000\u0000日本語\u0000")
  assert_eq(packed, expected)
}

///|
test "child runtime config parsing validates schema, relative helper, and sha256" {
  let valid =
    #|{
    #|  "schema": 1,
    #|  "helper": "runtime/node-mbt",
    #|  "helperSha256": "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
    #|  "prependArgs": ["--compat=1"],
    #|  "matchEntrySuffixes": ["/host/lib/index.js"]
    #|}
  match parse_child_runtime_config(valid) {
    Ok(cfg) => {
      assert_eq(cfg.helper, "runtime/node-mbt")
      assert_eq(cfg.prepend_args, ["--compat=1"])
      assert_eq(cfg.match_entry_suffixes, ["/host/lib/index.js"])
    }
    Err(e) => fail("expected valid config, got: " + e)
  }

  let traversal =
    #|{
    #|  "schema": 1,
    #|  "helper": "../escape/bin",
    #|  "helperSha256": "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
    #|  "matchEntrySuffixes": ["/host/lib/index.js"]
    #|}
  assert_true(parse_child_runtime_config(traversal) is Err(_))

  let bad_hash =
    #|{
    #|  "schema": 1,
    #|  "helper": "runtime/node-mbt",
    #|  "helperSha256": "not-a-sha256",
    #|  "matchEntrySuffixes": ["/host/lib/index.js"]
    #|}
  assert_true(parse_child_runtime_config(bad_hash) is Err(_))
}

///|
test "entry_matches_suffixes matches raw, resolved, and Unicode paths" {
  assert_true(
    entry_matches_suffixes(
      "/cache/resources/app/dsh/node_modules/@scope/host/lib/index.js",
      None,
      ["/host/lib/index.js"],
    ),
  )
  assert_true(
    entry_matches_suffixes(
      "/tmp/検証 スペース/dsh-desktop-host/lib/index.js",
      None,
      ["/dsh-desktop-host/lib/index.js"],
    ),
  )
  assert_false(
    entry_matches_suffixes(
      "/cache/resources/app/cli/lib/bin.js",
      None,
      ["/host/lib/index.js"],
    ),
  )
}

///|
test "parse_packed_policy_bytes handles absent, corrupt, and valid embedded policy" {
  match parse_packed_policy_bytes(Bytes::from_array([])) {
    Ok(None) => ()
    _ => fail("expected Ok(None) for empty bytes")
  }
  assert_true(parse_packed_policy_bytes(Bytes::from_array([b'\x00'])) is Err(_))
  let valid =
    #|{
    #|  "schema": 1,
    #|  "helper": "runtime/node-mbt",
    #|  "helperSha256": "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
    #|  "prependArgs": ["--node-mbt-compat=dsh"],
    #|  "matchEntrySuffixes": ["/dsh-desktop-host/lib/index.js"]
    #|}
  match parse_packed_policy_bytes(@utf8.encode(valid)) {
    Ok(Some(policy)) => {
      assert_true(config_matches_packed_policy(policy, policy))
      let mismatched_hash : ChildRuntimeConfig = {
        helper: policy.helper,
        helper_sha256: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
        prepend_args: policy.prepend_args,
        match_entry_suffixes: policy.match_entry_suffixes,
      }
      assert_false(config_matches_packed_policy(mismatched_hash, policy))
      let mismatched_scope : ChildRuntimeConfig = {
        helper: policy.helper,
        helper_sha256: policy.helper_sha256,
        prepend_args: policy.prepend_args,
        match_entry_suffixes: ["/dsh-desktop-host/lib/index.js", "/extra/lib/index.js"],
      }
      assert_false(config_matches_packed_policy(mismatched_scope, policy))
      let mismatched_args : ChildRuntimeConfig = {
        helper: policy.helper,
        helper_sha256: policy.helper_sha256,
        prepend_args: [],
        match_entry_suffixes: policy.match_entry_suffixes,
      }
      assert_false(config_matches_packed_policy(mismatched_args, policy))
      assert_false(should_unpack_distribution_for_handoff(None, false))
      assert_false(should_unpack_distribution_for_handoff(None, true))
      assert_false(should_unpack_distribution_for_handoff(Some(policy), false))
      assert_true(should_unpack_distribution_for_handoff(Some(policy), true))
    }
    _ => fail("expected Ok(Some(policy)) for valid embedded JSON")
  }
}

///|
test "find_node_script_entry handles check/help flags and value-taking flags before --" {
  assert_eq(find_node_script_entry(["emoon", "-c", "/app/dsh-desktop-host/lib/index.js"]), None)
  assert_eq(find_node_script_entry(["emoon", "--check", "/app/dsh-desktop-host/lib/index.js"]), None)
  assert_eq(find_node_script_entry(["emoon", "-h"]), None)
  assert_eq(find_node_script_entry(["emoon", "--help"]), None)
  assert_eq(find_node_script_entry(["emoon", "-r", "preload.js", "--eval=1+1"]), None)
  assert_eq(
    find_node_script_entry([
      "emoon", "-r", "preload.js", "--", "/tmp/日本語 space/dsh-desktop-host/lib/index.js", "",
    ]),
    Some("/tmp/日本語 space/dsh-desktop-host/lib/index.js"),
  )
}

///|
test "parse_child_runtime_config rejects failClosed false, empty suffixes, and unsafe paths" {
  let sha = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  let bad_cases = [
    "{\"schema\":1,\"helper\":\"runtime/node-mbt\",\"helperSha256\":\"" + sha + "\",\"matchEntrySuffixes\":[\"/host/lib/index.js\"],\"failClosed\":false}",
    "{\"schema\":1,\"helper\":\"runtime/node-mbt\",\"helperSha256\":\"" + sha + "\",\"matchEntrySuffixes\":[]}",
    "{\"schema\":1,\"helper\":\"runtime/node-mbt\",\"helperSha256\":\"" + sha + "\",\"matchEntrySuffixes\":[\"\"]}",
    "{\"schema\":1,\"helper\":\"/abs/node-mbt\",\"helperSha256\":\"" + sha + "\",\"matchEntrySuffixes\":[\"/host/lib/index.js\"]}",
    "{\"schema\":1,\"helper\":\"runtime\\\\node-mbt\",\"helperSha256\":\"" + sha + "\",\"matchEntrySuffixes\":[\"/host/lib/index.js\"]}",
    "{\"schema\":1,\"helper\":\"./runtime/node-mbt\",\"helperSha256\":\"" + sha + "\",\"matchEntrySuffixes\":[\"/host/lib/index.js\"]}",
    "{\"schema\":1,\"helper\":\"runtime/node-mbt\",\"helperSha256\":\"0123456789ABCDEF0123456789abcdef0123456789abcdef0123456789abcdef\",\"matchEntrySuffixes\":[\"/host/lib/index.js\"]}",
    "{\"schema\":2,\"helper\":\"runtime/node-mbt\",\"helperSha256\":\"" + sha + "\",\"matchEntrySuffixes\":[\"/host/lib/index.js\"]}",
    "{not-json",
  ]
  for raw in bad_cases {
    assert_true(parse_child_runtime_config(raw) is Err(_))
  }
}

