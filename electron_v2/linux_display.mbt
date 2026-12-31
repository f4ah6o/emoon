///|
/// Linux display session classification parsed from process environment variables.
#derive(Eq, Debug)
priv enum LinuxDisplaySession {
  WaylandOnly
  WaylandWithXWayland
  X11Only
  Headless
}

///|
/// Explicit Linux display backend preference from `EMOON_DISPLAY_BACKEND`.
#derive(Eq, Debug)
priv enum LinuxDisplayPreference {
  Auto
  X11
  Wayland
  Headless
}

///|
/// Ordered Linux GPUI host backend candidate to attempt at startup.
#derive(Eq, Debug)
priv enum LinuxBackendCandidate {
  Wayland
  X11
  Headless
}

///|
/// Snapshot of Linux display environment variables read at the process boundary.
priv struct LinuxDisplayEnv {
  wayland_display : String?
  wayland_socket : String?
  display : String?
  xdg_session_type : String?
  backend_override : String?
}

///|
/// Resolved Linux GPUI startup plan.
priv struct LinuxDisplayPlan {
  session : LinuxDisplaySession
  preference : LinuxDisplayPreference
  attempts : Array[LinuxBackendCandidate]
  diagnostic : String?
}

///|
fn LinuxDisplayEnv::from_process() -> LinuxDisplayEnv {
  {
    wayland_display: @env.get_env_var("WAYLAND_DISPLAY"),
    wayland_socket: @env.get_env_var("WAYLAND_SOCKET"),
    display: @env.get_env_var("DISPLAY"),
    xdg_session_type: @env.get_env_var("XDG_SESSION_TYPE"),
    backend_override: @env.get_env_var("EMOON_DISPLAY_BACKEND"),
  }
}

///|
fn non_empty_env(value : String?) -> Bool {
  match value {
    Some(text) => text.trim().to_owned() != ""
    None => false
  }
}

///|
fn normalized_env(value : String?) -> String {
  match value {
    Some(text) => text.trim().to_owned().to_lower()
    None => ""
  }
}

///|
fn detect_linux_display_session(env : LinuxDisplayEnv) -> LinuxDisplaySession {
  let has_wayland = non_empty_env(env.wayland_display) ||
    non_empty_env(env.wayland_socket) ||
    normalized_env(env.xdg_session_type) == "wayland"
  let has_x11 = non_empty_env(env.display)
  match (has_wayland, has_x11) {
    (true, true) => WaylandWithXWayland
    (true, false) => WaylandOnly
    (false, true) => X11Only
    (false, false) => Headless
  }
}

///|
fn parse_linux_display_preference(
  raw : String?,
) -> Result[LinuxDisplayPreference, String] {
  match normalized_env(raw) {
    "" | "auto" => Ok(Auto)
    "x11" => Ok(X11)
    "wayland" => Ok(Wayland)
    "headless" => Ok(Headless)
    other =>
      Err(
        "invalid EMOON_DISPLAY_BACKEND '\{other}': expected auto, x11, wayland, or headless",
      )
  }
}

///|
/// Plan which Linux GPUI backend(s) to try for the detected session and override.
/// When `native_window` is false, headless EGL is always selected directly so
/// non-interactive / test runs remain deterministic regardless of desktop env.
fn plan_linux_display(
  native_window : Bool,
  env : LinuxDisplayEnv,
) -> Result[LinuxDisplayPlan, String] {
  let session = detect_linux_display_session(env)
  if !native_window {
    return Ok({
      session,
      preference: Headless,
      attempts: [Headless],
      diagnostic: None,
    })
  }
  let preference = match parse_linux_display_preference(env.backend_override) {
    Ok(p) => p
    Err(e) => return Err(e)
  }
  match preference {
    Auto =>
      match session {
        X11Only =>
          Ok({
            session,
            preference,
            attempts: [X11, Headless],
            diagnostic: None,
          })
        WaylandWithXWayland =>
          Ok({
            session,
            preference,
            attempts: [Wayland, X11, Headless],
            diagnostic: None,
          })
        WaylandOnly =>
          Ok({
            session,
            preference,
            attempts: [Wayland, Headless],
            diagnostic: None,
          })
        Headless =>
          Ok({
            session,
            preference,
            attempts: [Headless],
            diagnostic: None,
          })
      }
    X11 =>
      match session {
        X11Only | WaylandWithXWayland =>
          Ok({
            session,
            preference,
            attempts: [X11],
            diagnostic: None,
          })
        WaylandOnly | Headless =>
          Err("EMOON_DISPLAY_BACKEND=x11 requires DISPLAY to be set")
      }
    Wayland =>
      match session {
        WaylandOnly | WaylandWithXWayland =>
          Ok({
            session,
            preference,
            attempts: [Wayland],
            diagnostic: None,
          })
        X11Only | Headless =>
          Err(
            "EMOON_DISPLAY_BACKEND=wayland requires WAYLAND_DISPLAY or WAYLAND_SOCKET",
          )
      }
    Headless =>
      Ok({
        session,
        preference,
        attempts: [Headless],
        diagnostic: None,
      })
  }
}

///|
/// Secondary diagnostic emitted only when an Auto Wayland plan falls back
/// after `@ubuntu.Host::start()` or `@x11.Host::start()` fails.
fn linux_fallback_diagnostic(
  plan : LinuxDisplayPlan,
  selected : LinuxBackendCandidate,
) -> String? {
  match (plan.session, plan.preference, selected) {
    (WaylandWithXWayland, Auto, X11) =>
      Some(
        "native Wayland (gpui-wayland) startup failed; falling back to XWayland (gpui-x11)",
      )
    (WaylandWithXWayland, Auto, Headless) =>
      Some("Wayland and XWayland startup failed; falling back to headless EGL")
    (WaylandOnly, Auto, Headless) =>
      Some(
        "native Wayland (gpui-wayland) startup failed; falling back to headless EGL",
      )
    _ => None
  }
}
