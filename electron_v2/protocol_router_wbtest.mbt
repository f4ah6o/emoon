///|
test "sanitize_outbound_headers strips hop-by-hop, injects scoped cookie, and strips auth on redirect (Spec 3.5)" {
  let auth = ScopedSessionAuth::new(1UL, "app-session", "tok-123")
  assert_true(auth.accept_ready_once("http://127.0.0.1:45678/") is Ok(_))

  let raw : Map[String, String] = Map([
    ("Connection", "keep-alive"),
    ("Transfer-Encoding", "chunked"),
    ("Accept", "application/json"),
    ("Authorization", "Bearer top-secret"),
  ])

  // Non-redirect request from owning window to owned origin -> keeps Accept, strips hop-by-hop, injects cookie
  let ok_headers = sanitize_outbound_headers(
    raw,
    Some(auth),
    1UL,
    "http://127.0.0.1:45678",
    false,
  )
  assert_eq(ok_headers.get("connection"), None)
  assert_eq(ok_headers.get("transfer-encoding"), None)
  assert_eq(ok_headers.get("accept"), Some("application/json"))
  assert_eq(ok_headers.get("cookie"), Some("app-session=tok-123"))

  // Redirect request -> strips Authorization AND does NOT inject cookie
  let redir_headers = sanitize_outbound_headers(
    raw,
    Some(auth),
    1UL,
    "http://127.0.0.1:45678",
    true,
  )
  assert_eq(redir_headers.get("authorization"), None)
  assert_eq(redir_headers.get("cookie"), None)
}

///|
test "sanitize_response_headers enforces Cache-Control: no-store on plugin responses" {
  let raw : Map[String, String] = Map([
    ("Connection", "close"),
    ("Cache-Control", "public, max-age=3600"),
    ("Content-Type", "application/javascript"),
  ])
  let plugin_res = sanitize_response_headers(raw, true)
  assert_eq(plugin_res.get("connection"), None)
  assert_eq(plugin_res.get("cache-control"), Some("no-store"))
  assert_eq(plugin_res.get("content-type"), Some("application/javascript"))
}
