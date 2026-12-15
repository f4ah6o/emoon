///|
test "ProfileStore persists and reloads across restarts while blocking path traversal (A05)" {
  let store = ProfileStore::new("/tmp/emoon-profile-wbtest")
  // Reject traversal and absolute paths
  assert_true(store.write_text("../escape.json", "{}") is Err(_))
  assert_true(store.write_text("/etc/passwd", "x") is Err(_))

  // Persist settings & history and reload via a fresh ProfileStore instance (simulating restart)
  assert_true(
    store.write_text("settings.json", "{\"theme\":\"dark\",\"lang\":\"ja\"}") is Ok(_),
  )
  let reloaded = ProfileStore::new("/tmp/emoon-profile-wbtest")
  assert_true(reloaded.exists("settings.json"))
  assert_eq(
    reloaded.read_text("settings.json"),
    Ok("{\"theme\":\"dark\",\"lang\":\"ja\"}"),
  )
}
