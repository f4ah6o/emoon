///|
/// Custom protocol & HTTP header sanitization router (Spec Section 3.5).
///
/// Enforces:
/// - Hop-by-hop / connection-level header stripping (`connection`, `keep-alive`,
///   `transfer-encoding`, `te`, `upgrade`, `proxy-connection`).
/// - Scoped session cookie injection ONLY for the owning window + owned loopback origin
///   on non-redirect requests (stripped on cross-origin redirects).
/// - `Cache-Control: no-store` enforcement on plugin responses.
pub fn is_hop_by_hop_header(name_lower : String) -> Bool {
  name_lower == "connection" ||
  name_lower == "keep-alive" ||
  name_lower == "transfer-encoding" ||
  name_lower == "te" ||
  name_lower == "upgrade" ||
  name_lower == "proxy-connection"
}

///|
/// Build sanitized outbound request headers for a custom-protocol proxy request.
pub fn sanitize_outbound_headers(
  raw_headers : Map[String, String],
  auth : ScopedSessionAuth?,
  window_id : UInt64,
  target_origin : String,
  is_redirect : Bool,
) -> Map[String, String] {
  let out : Map[String, String] = Map([])
  for k, v in raw_headers {
    let lower = k.to_lower()
    if is_hop_by_hop_header(lower) {
      continue
    }
    // Strip sensitive auth headers on cross-origin redirects
    if is_redirect && (lower == "authorization" || lower == "cookie") {
      continue
    }
    out.set(lower, v)
  }
  match auth {
    Some(a) =>
      match a.cookie_for_request(window_id, target_origin, is_redirect) {
        Some(cookie) => out.set("cookie", cookie)
        None => ()
      }
    None => ()
  }
  out
}

///|
/// Sanitize inbound response headers and enforce `Cache-Control: no-store` for plugin responses.
pub fn sanitize_response_headers(
  raw_headers : Map[String, String],
  is_plugin_response : Bool,
) -> Map[String, String] {
  let out : Map[String, String] = Map([])
  for k, v in raw_headers {
    let lower = k.to_lower()
    if is_hop_by_hop_header(lower) {
      continue
    }
    out.set(lower, v)
  }
  if is_plugin_response {
    out.set("cache-control", "no-store")
  }
  out
}
