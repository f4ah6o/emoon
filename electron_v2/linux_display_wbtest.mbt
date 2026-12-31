///|
fn make_linux_env(
  wayland_display? : String? = None,
  wayland_socket? : String? = None,
  display? : String? = None,
  xdg_session_type? : String? = None,
  backend_override? : String? = None,
) -> LinuxDisplayEnv {
  {
    wayland_display,
    wayland_socket,
    display,
    xdg_session_type,
    backend_override,
  }
}

///|
test "detect_linux_display_session classifies X11, Wayland+XWayland, Wayland-only, and Headless" {
  assert_eq(
    detect_linux_display_session(make_linux_env(display=Some(":99"))),
    X11Only,
  )
  assert_eq(
    detect_linux_display_session(
      make_linux_env(wayland_display=Some("wayland-0"), display=Some(":0")),
    ),
    WaylandWithXWayland,
  )
  assert_eq(
    detect_linux_display_session(
      make_linux_env(wayland_socket=Some("5"), display=None),
    ),
    WaylandOnly,
  )
  assert_eq(
    detect_linux_display_session(
      make_linux_env(xdg_session_type=Some("Wayland"), display=None),
    ),
    WaylandOnly,
  )
  assert_eq(
    detect_linux_display_session(
      make_linux_env(wayland_display=Some("  "), display=Some("")),
    ),
    Headless,
  )
}

///|
test "plan_linux_display auto mode prefers native Wayland on Wayland sessions and preserves X11" {
  // Pure X11: exact existing X11 -> Headless sequence with no extra diagnostic
  let x11_plan = match
    plan_linux_display(true, make_linux_env(display=Some(":99"))) {
    Ok(p) => p
    Err(e) => fail(e)
  }
  assert_eq(x11_plan.session, X11Only)
  assert_eq(x11_plan.attempts, [X11, Headless])
  assert_eq(x11_plan.diagnostic, None)

  // Wayland + XWayland: tries native Wayland first, then XWayland, then Headless
  let xwayland_plan = match
    plan_linux_display(
      true,
      make_linux_env(wayland_display=Some("wayland-0"), display=Some(":0")),
    ) {
    Ok(p) => p
    Err(e) => fail(e)
  }
  assert_eq(xwayland_plan.session, WaylandWithXWayland)
  assert_eq(xwayland_plan.attempts, [Wayland, X11, Headless])
  assert_eq(xwayland_plan.diagnostic, None)

  // Pure Wayland without DISPLAY: tries native Wayland, then Headless (never X11)
  let wayland_only_plan = match
    plan_linux_display(true, make_linux_env(wayland_display=Some("wayland-0"))) {
    Ok(p) => p
    Err(e) => fail(e)
  }
  assert_eq(wayland_only_plan.session, WaylandOnly)
  assert_eq(wayland_only_plan.attempts, [Wayland, Headless])
  assert_eq(wayland_only_plan.diagnostic, None)

  // No display vars: Headless with no diagnostic
  let headless_plan = match plan_linux_display(true, make_linux_env()) {
    Ok(p) => p
    Err(e) => fail(e)
  }
  assert_eq(headless_plan.session, Headless)
  assert_eq(headless_plan.attempts, [Headless])
  assert_eq(headless_plan.diagnostic, None)
}

///|
test "plan_linux_display honors explicit EMOON_DISPLAY_BACKEND overrides and fails closed" {
  // Explicit x11 with DISPLAY does not silently fall back to Headless
  let x11_only = match
    plan_linux_display(
      true,
      make_linux_env(
        wayland_display=Some("wayland-0"),
        display=Some(":0"),
        backend_override=Some(" X11 "),
      ),
    ) {
    Ok(p) => p
    Err(e) => fail(e)
  }
  assert_eq(x11_only.attempts, [X11])

  // Explicit x11 without DISPLAY fails closed
  match
    plan_linux_display(
      true,
      make_linux_env(
        wayland_display=Some("wayland-0"),
        backend_override=Some("x11"),
      ),
    ) {
    Err(msg) => assert_true(msg.contains("requires DISPLAY"))
    Ok(_) => fail("expected explicit x11 without DISPLAY to fail closed")
  }

  // Explicit wayland with WAYLAND_DISPLAY selects ONLY Wayland (never falls back to X11 or Headless)
  let wayland_only = match
    plan_linux_display(
      true,
      make_linux_env(
        wayland_display=Some("wayland-0"),
        display=Some(":0"),
        backend_override=Some("wayland"),
      ),
    ) {
    Ok(p) => p
    Err(e) => fail(e)
  }
  assert_eq(wayland_only.attempts, [Wayland])
  assert_eq(wayland_only.diagnostic, None)

  // Explicit wayland on non-Wayland session fails closed without falling back to X11
  match
    plan_linux_display(
      true,
      make_linux_env(display=Some(":0"), backend_override=Some("wayland")),
    ) {
    Err(msg) => assert_true(msg.contains("WAYLAND_DISPLAY"))
    Ok(_) => fail("expected explicit wayland on X11-only to fail closed")
  }

  // Explicit auto and whitespace-only override normalize to Auto
  let explicit_auto = match
    plan_linux_display(
      true,
      make_linux_env(display=Some(":0"), backend_override=Some(" AUTO ")),
    ) {
    Ok(p) => p
    Err(e) => fail(e)
  }
  assert_eq(explicit_auto.preference, Auto)
  assert_eq(explicit_auto.attempts, [X11, Headless])

  let blank_auto = match
    plan_linux_display(
      true,
      make_linux_env(display=Some(":0"), backend_override=Some("   ")),
    ) {
    Ok(p) => p
    Err(e) => fail(e)
  }
  assert_eq(blank_auto.preference, Auto)

  // Explicit headless bypasses X11 even when DISPLAY is set
  let forced_headless = match
    plan_linux_display(
      true,
      make_linux_env(display=Some(":0"), backend_override=Some("headless")),
    ) {
    Ok(p) => p
    Err(e) => fail(e)
  }
  assert_eq(forced_headless.attempts, [Headless])

  // Invalid override fails closed with diagnostic
  match
    plan_linux_display(
      true,
      make_linux_env(display=Some(":0"), backend_override=Some("mir")),
    ) {
    Err(msg) => assert_true(msg.contains("invalid EMOON_DISPLAY_BACKEND"))
    Ok(_) => fail("expected invalid override to fail closed")
  }
}

///|
test "plan_linux_display keeps native_window=false deterministic regardless of Wayland/override env" {
  let plan = match
    plan_linux_display(
      false,
      make_linux_env(
        wayland_display=Some("wayland-0"),
        display=Some(":0"),
        backend_override=Some("wayland"),
      ),
    ) {
    Ok(p) => p
    Err(e) => fail(e)
  }
  assert_eq(plan.session, WaylandWithXWayland)
  assert_eq(plan.preference, Headless)
  assert_eq(plan.attempts, [Headless])
  assert_eq(plan.diagnostic, None)
}

///|
test "linux_fallback_diagnostic reports fallback only when Auto Wayland falls back" {
  let xwayland_auto = match
    plan_linux_display(
      true,
      make_linux_env(wayland_display=Some("wayland-0"), display=Some(":0")),
    ) {
    Ok(p) => p
    Err(e) => fail(e)
  }
  assert_eq(linux_fallback_diagnostic(xwayland_auto, Wayland), None)
  assert_true(
    match linux_fallback_diagnostic(xwayland_auto, X11) {
      Some(msg) => msg.contains("gpui-wayland") && msg.contains("XWayland")
      None => false
    },
  )
  assert_true(
    match linux_fallback_diagnostic(xwayland_auto, Headless) {
      Some(msg) => msg.contains("XWayland") && msg.contains("headless EGL")
      None => false
    },
  )

  let x11_auto = match
    plan_linux_display(true, make_linux_env(display=Some(":99"))) {
    Ok(p) => p
    Err(e) => fail(e)
  }
  assert_eq(linux_fallback_diagnostic(x11_auto, Headless), None)

  let wayland_only = match
    plan_linux_display(true, make_linux_env(wayland_display=Some("wayland-0"))) {
    Ok(p) => p
    Err(e) => fail(e)
  }
  assert_eq(linux_fallback_diagnostic(wayland_only, Wayland), None)
  assert_true(
    match linux_fallback_diagnostic(wayland_only, Headless) {
      Some(msg) => msg.contains("gpui-wayland") && msg.contains("headless EGL")
      None => false
    },
  )

  let forced_headless = match
    plan_linux_display(
      true,
      make_linux_env(
        wayland_display=Some("wayland-0"),
        display=Some(":0"),
        backend_override=Some("headless"),
      ),
    ) {
    Ok(p) => p
    Err(e) => fail(e)
  }
  assert_eq(linux_fallback_diagnostic(forced_headless, Headless), None)
}
