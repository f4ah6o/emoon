///|
test "authorize_network_request scopes HTTP and WebSocket auth to owning window + origin (Spec 3.5 / A06)" {
  let auth = ScopedSessionAuth::new(1UL, "app-session", "super-secret-value")
  assert_true(auth.accept_ready_once("http://127.0.0.1:41234/") is Ok(_))

  // Owning window + ws:// matching owned http:// loopback origin -> authorized
  assert_eq(
    authorize_network_request(
      Some(auth),
      1UL,
      "ws://127.0.0.1:41234",
      true,
      false,
    ),
    Ok(Some("app-session=super-secret-value")),
  )

  // Foreign window attempting WebSocket -> rejected AND error message must NOT contain secret
  match
    authorize_network_request(
      Some(auth),
      2UL,
      "ws://127.0.0.1:41234",
      true,
      false,
    ) {
    Err(msg) => assert_true(!msg.contains("super-secret-value"))
    Ok(_) => fail("foreign window websocket must be rejected")
  }

  // Cross-origin HTTP fetch -> allowed without cookie (no credential leak)
  assert_eq(
    authorize_network_request(
      Some(auth),
      1UL,
      "https://api.example.com",
      false,
      false,
    ),
    Ok(None),
  )

  // Redirect HTTP fetch -> stripped
  assert_eq(
    authorize_network_request(
      Some(auth),
      1UL,
      "http://127.0.0.1:41234",
      false,
      true,
    ),
    Ok(None),
  )
}
