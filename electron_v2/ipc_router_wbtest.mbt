///|
test "IpcRouter enforces origin allowlist, navigation handle revocation, and window teardown (A06)" {
  let router = IpcRouter::new()
  let gen1 = router.register_window(1UL)
  router.handle(
    "desktop:read-config",
    allowed_origins=["app://local"],
    fn(_sender, payload) { Ok("echo:" + payload) },
  )

  let valid_sender : IpcSender = {
    window_id: 1UL,
    frame_generation: gen1,
    origin: "app://local",
  }
  assert_eq(router.invoke(valid_sender, "desktop:read-config", "ok"), Ok("echo:ok"))

  // Cross-origin access must be rejected
  let cross_origin_sender : IpcSender = {
    window_id: 1UL,
    frame_generation: gen1,
    origin: "https://untrusted.example",
  }
  assert_true(router.invoke(cross_origin_sender, "desktop:read-config", "steal") is Err(_))

  // Navigation revokes gen1 handles immediately
  let gen2 = router.advance_navigation(1UL)
  assert_true(router.invoke(valid_sender, "desktop:read-config", "stale") is Err(_))

  let gen2_sender : IpcSender = {
    window_id: 1UL,
    frame_generation: gen2,
    origin: "app://local",
  }
  assert_eq(router.invoke(gen2_sender, "desktop:read-config", "fresh"), Ok("echo:fresh"))

  // Window destruction revokes all future calls
  router.revoke_window(1UL)
  assert_true(router.invoke(gen2_sender, "desktop:read-config", "after-close") is Err(_))
}
