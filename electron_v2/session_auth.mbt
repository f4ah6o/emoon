///|
/// Per-launch Host session credential scoping (Spec Section 3.4 & 3.5).
///
/// Guarantees:
/// - `ready` is accepted at most once per Host lifecycle and only for an owned loopback URL (`127.0.0.1`).
/// - `dsh-desktop-session` is bound strictly to `(owner_window_id, owned_host_origin)`.
/// - Cross-origin redirects strip authentication (never forwarded).
/// - Host disconnect immediately invalidates the old credential so it can never be reused.
pub struct DesktopSessionAuth {
  owner_window_id : UInt64
  mut owned_host_origin : String
  mut session_cookie : String
  mut ready_accepted : Bool
  mut active : Bool
}

///|
pub fn DesktopSessionAuth::new(
  owner_window_id : UInt64,
  session_cookie : String,
) -> DesktopSessionAuth {
  {
    owner_window_id,
    owned_host_origin: "",
    session_cookie,
    ready_accepted: false,
    active: false,
  }
}

///|
/// Validate that a Host URL is an owned loopback origin matching upstream `isOwnedHostUrl`.
pub fn is_owned_host_url(url : String) -> Bool {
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
/// Accept Host `ready` at most once per launch.
pub fn DesktopSessionAuth::accept_ready_once(
  self : DesktopSessionAuth,
  host_url : String,
) -> Result[String, String] {
  if self.ready_accepted {
    return Err("host ready event already accepted for this launch")
  }
  if !is_owned_host_url(host_url) {
    return Err("host ready URL rejected (must be owned 127.0.0.1 origin): " + host_url)
  }
  self.ready_accepted = true
  self.active = true
  self.owned_host_origin = extract_origin(host_url)
  Ok(self.owned_host_origin)
}

///|
/// Return the `dsh-desktop-session` cookie ONLY for the owning window + owned Host origin
/// on non-redirect requests. Never exposes the credential to other windows, origins, or redirects.
pub fn DesktopSessionAuth::cookie_for_request(
  self : DesktopSessionAuth,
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
  if self.session_cookie == "" {
    return None
  }
  Some("dsh-desktop-session=" + self.session_cookie)
}

///|
/// Immediately wipe credentials on Host disconnect so old sessions can never be reused (A02/A06).
pub fn DesktopSessionAuth::invalidate_on_host_disconnect(
  self : DesktopSessionAuth,
) -> Unit {
  self.active = false
  self.session_cookie = ""
  self.owned_host_origin = ""
}

///|
pub fn DesktopSessionAuth::is_active(self : DesktopSessionAuth) -> Bool {
  self.active
}
