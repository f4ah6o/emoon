///|
test "BackendLifecycle wipes old session on crash and issues fresh credential on restart (A02)" {
  let lc = BackendLifecycle::new(1UL, "app-session")
  assert_eq(lc.state(), BackendLifecycleState::Idle)

  // Launch #1
  let auth1 = match lc.on_starting("run-1", "token-launch-1") {
    Ok(a) => a
    Err(e) => fail(e)
  }
  assert_eq(lc.state(), BackendLifecycleState::Starting)
  assert_eq(
    lc.on_ready("http://127.0.0.1:41001/"),
    Ok("http://127.0.0.1:41001"),
  )
  assert_eq(lc.state(), BackendLifecycleState::Ready)
  assert_eq(
    auth1.cookie_for_request(1UL, "http://127.0.0.1:41001", false),
    Some("app-session=token-launch-1"),
  )
  // Duplicate ready must be rejected
  assert_true(lc.on_ready("http://127.0.0.1:41002/") is Err(_))

  // Simulate crash -> old credential must be immediately invalidated
  lc.on_disconnect_or_failure("SIGSEGV")
  assert_eq(lc.state(), BackendLifecycleState::Failed)
  assert_eq(auth1.cookie_for_request(1UL, "http://127.0.0.1:41001", false), None)
  assert_true(lc.active_auth() is None)

  // Restart (Launch #2) -> brand-new credential, old one stays dead
  let auth2 = match lc.on_starting("run-2", "token-launch-2") {
    Ok(a) => a
    Err(e) => fail(e)
  }
  assert_eq(lc.launch_count(), 2)
  assert_eq(
    lc.on_ready("http://127.0.0.1:41002/"),
    Ok("http://127.0.0.1:41002"),
  )
  assert_eq(auth1.cookie_for_request(1UL, "http://127.0.0.1:41001", false), None)
  assert_eq(
    auth2.cookie_for_request(1UL, "http://127.0.0.1:41002", false),
    Some("app-session=token-launch-2"),
  )

  // Graceful shutdown wipes auth2
  lc.on_shutdown_complete()
  assert_eq(lc.state(), BackendLifecycleState::Stopped)
  assert_eq(auth2.cookie_for_request(1UL, "http://127.0.0.1:41002", false), None)
}
