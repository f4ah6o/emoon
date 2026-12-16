///|
test "live_http_fetch validates URLs, normalizes methods, and quotes shell args" {
  assert_true(is_valid_http_url("https://api.github.com/notifications"))
  assert_true(is_valid_http_url("http://127.0.0.1:8080/health"))
  assert_false(is_valid_http_url("file:///etc/passwd"))
  assert_false(is_valid_http_url("javascript:alert(1)"))
  assert_false(is_valid_http_url("http://example.com/a\nb"))
  assert_eq(normalize_http_method("post"), "POST")
  assert_eq(normalize_http_method("  patch "), "PATCH")
  assert_eq(normalize_http_method("BOGUS"), "GET")
  assert_eq(shell_quote_single("a'b"), "'a'\\''b'")
  let rejected = live_http_fetch("file:///etc/passwd", "GET", "")
  assert_eq(rejected.status, 400)
  assert_true(rejected.body.contains("invalid"))
}
