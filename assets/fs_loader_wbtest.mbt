///|
test "Bundle::list_paths returns sorted normalized keys" {
  let b = Bundle::new()
    .add("./css/break.css", "body {}")
    .add("/miniBreak.html", "<html></html>")
    .add("main.js", "")
  assert_eq(b.list_paths(), ["css/break.css", "main.js", "miniBreak.html"])
}

///|
test "Bundle::from_dir rejects missing directory" {
  match Bundle::from_dir("/nonexistent_emoon_dir_12345") {
    Ok(_) => fail("expected error for missing directory")
    Err(msg) => assert_true(msg.contains("does not exist"))
  }
}

///|
test "Bundle::from_dir loads text assets from existing directory" {
  let b = match Bundle::from_dir("assets") {
    Ok(bundle) => bundle
    Err(msg) => fail("from_dir failed: " + msg)
  }
  // assets/ has .mbt files (not web text assets), so bundle should succeed cleanly
  assert_eq(b.len(), 0)
}
