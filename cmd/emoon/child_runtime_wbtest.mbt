///|
test "find_node_script_entry skips eval/print and extracts script after flags" {
  assert_eq(find_node_script_entry(["emoon", "-e", "1+1"]), None)
  assert_eq(find_node_script_entry(["emoon", "-p", "2**10"]), None)
  assert_eq(find_node_script_entry(["emoon", "--version"]), None)
  assert_eq(
    find_node_script_entry([
      "emoon", "--expose-internals", "/app/dsh-desktop-host/lib/index.js", "/app",
      "/proj", "",
    ]),
    Some("/app/dsh-desktop-host/lib/index.js"),
  )
  assert_eq(
    find_node_script_entry([
      "emoon", "--import", "tsx", "scripts/run.ts",
    ]),
    Some("scripts/run.ts"),
  )
  assert_eq(
    find_node_script_entry(["emoon", "--", "-weird-script.js"]),
    Some("-weird-script.js"),
  )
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
test "entry_matches_suffixes matches raw or resolved paths" {
  assert_true(
    entry_matches_suffixes(
      "/cache/resources/app/dsh/node_modules/@scope/host/lib/index.js",
      None,
      ["/host/lib/index.js"],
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
