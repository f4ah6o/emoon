///|
/// Per-window, per-origin scoped session credential manager for any Electron app
/// that pairs a local loopback backend/host process with a BrowserWindow.
///
/// Guarantees:
/// - `ready` is accepted at most once per backend lifecycle and only for an owned loopback URL (`127.0.0.1`).
/// - The configured session cookie (e.g. `dsh-desktop-session` or any app-defined cookie)
///   is bound strictly to `(owner_window_id, owned_host_origin)`.
/// - Cross-origin redirects strip authentication (never forwarded).
/// - Backend disconnect immediately invalidates the old credential so it can never be reused.
pub struct ScopedSessionAuth {
  owner_window_id : UInt64
  cookie_name : String
  mut owned_host_origin : String
  mut session_cookie : String
  mut ready_accepted : Bool
  mut active : Bool
}

///|
pub fn ScopedSessionAuth::new(
  owner_window_id : UInt64,
  cookie_name : String,
  session_cookie : String,
) -> ScopedSessionAuth {
  {
    owner_window_id,
    cookie_name,
    owned_host_origin: "",
    session_cookie,
    ready_accepted: false,
    active: false,
  }
}

///|
/// Validate that a backend URL is an owned loopback origin (`127.0.0.1`).
pub fn is_owned_loopback_url(url : String) -> Bool {
  (url.has_prefix("http://127.0.0.1:") || url.has_prefix("https://127.0.0.1:")) &&
  url.has_suffix("/") &&
  !url.contains("@") &&
  !url.contains("?") &&
  !url.contains("#")
}

///|
fn extract_origin(url : String) -> String {
  if url.has_suffix("/") {
    url.exact_view(end=url.length() - 1).to_owned()
  } else {
    url
  }
}

///|
/// Accept backend `ready` at most once per launch.
pub fn ScopedSessionAuth::accept_ready_once(
  self : ScopedSessionAuth,
  host_url : String,
) -> Result[String, String] {
  if self.ready_accepted {
    return Err("backend ready event already accepted for this launch")
  }
  if !is_owned_loopback_url(host_url) {
    return Err("backend ready URL rejected (must be owned 127.0.0.1 origin): " + host_url)
  }
  self.ready_accepted = true
  self.active = true
  self.owned_host_origin = extract_origin(host_url)
  Ok(self.owned_host_origin)
}

///|
/// Return the scoped cookie ONLY for the owning window + owned backend origin
/// on non-redirect requests. Never exposes the credential to other windows, origins, or redirects.
pub fn ScopedSessionAuth::cookie_for_request(
  self : ScopedSessionAuth,
  window_id : UInt64,
  request_origin : String,
  is_redirect : Bool,
) -> String? {
  if !self.active || is_redirect {
    return None
  }
  if window_id != self.owner_window_id {
    return None
  }
  if request_origin != self.owned_host_origin {
    return None
  }
  if self.session_cookie == "" || self.cookie_name == "" {
    return None
  }
  Some(self.cookie_name + "=" + self.session_cookie)
}

///|
/// Immediately wipe credentials on backend disconnect so old sessions can never be reused.
pub fn ScopedSessionAuth::invalidate_on_disconnect(
  self : ScopedSessionAuth,
) -> Unit {
  self.active = false
  self.session_cookie = ""
  self.owned_host_origin = ""
}

///|
pub fn ScopedSessionAuth::is_active(self : ScopedSessionAuth) -> Bool {
  self.active
}
