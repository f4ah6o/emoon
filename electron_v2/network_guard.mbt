///|
/// Renderer `fetch()` / `WebSocket` origin & credential boundary guard
/// (Spec Section 3.5 & 6 A06).
///
/// Guarantees:
/// - HTTP (`http://127.0.0.1:<port>`) and WebSocket (`ws://127.0.0.1:<port>`)
///   requests are authorized ONLY when `(window_id, target_origin)` matches
///   the active `ScopedSessionAuth`.
/// - Cross-origin or foreign-window WebSocket upgrades are denied without
///   leaking session secrets in diagnostic messages.
pub fn normalize_ws_to_http_origin(ws_or_http_origin : String) -> String {
  if ws_or_http_origin.has_prefix("ws://") {
    "http://" + ws_or_http_origin.exact_view(start=5).to_owned()
  } else if ws_or_http_origin.has_prefix("wss://") {
    "https://" + ws_or_http_origin.exact_view(start=6).to_owned()
  } else {
    ws_or_http_origin
  }
}

///|
/// Authorize a Renderer `fetch()` or `WebSocket` connection to a local backend.
/// Returns `Ok(Some(cookie_header))` if authorized for the owning window + origin,
/// `Ok(None)` for unauthenticated public requests, or `Err(reason)` when a
/// foreign window/origin attempts to open a privileged backend WebSocket.
pub fn authorize_network_request(
  auth : ScopedSessionAuth?,
  window_id : UInt64,
  request_origin : String,
  is_websocket : Bool,
  is_redirect : Bool,
) -> Result[String?, String] {
  let normalized = normalize_ws_to_http_origin(request_origin)
  match auth {
    None =>
      if is_websocket {
        Err("websocket rejected: no active scoped session")
      } else {
        Ok(None)
      }
    Some(a) =>
      match a.cookie_for_request(window_id, normalized, is_redirect) {
        Some(cookie) => Ok(Some(cookie))
        None =>
          if is_websocket {
            Err("websocket rejected: window or origin does not match active scoped session")
          } else {
            Ok(None)
          }
      }
  }
}
