///|
/// Unit tests for stale-generation / hidden / destroyed event filtering and
/// separate hide-vs-destroy lifecycle semantics (run on every host).
test "is_stale_window_event blocks destroyed, unknown, closed, and hidden input/focus events" {
  let rt = match ElectronV2Runtime::start(@assets.Vfs::new(), native_window=false) {
    Ok(r) => r
    Err(e) => fail(e)
  }
  let w1 = match rt.create_window("win-1", 160.0, 120.0) {
    Ok(id) => id
    Err(e) => fail(e)
  }
  let w2 = match rt.create_window("win-2", 200.0, 150.0) {
    Ok(id) => id
    Err(e) => fail(e)
  }
  let ptr_pos = match @primitives.Point::new(10.0, 10.0) {
    Ok(p) => p
    Err(_) => fail("point")
  }
  let move_ev = @platform.EventKind::Input(@primitives.InputEvent::PointerMoved(position=ptr_pos))

  // Live visible window accepts input and focus
  let win1 = rt.windows.get(w1)
  assert_false(is_stale_window_event(win1, false, move_ev))
  assert_false(is_stale_window_event(win1, false, @platform.FocusChanged(true)))

  // Separate hide vs destroy: hide bumps generation, keeps window_count == 2 and closed == false
  let gen_before = rt.window_surface_generation(w1)
  assert_true(rt.window_set_visible(w1, false) is Ok(_))
  assert_eq(rt.window_count(), 2)
  assert_false(rt.window_is_visible(w1))
  assert_true(rt.window_surface_generation(w1) > gen_before)
  assert_true(rt.window_is_visible(w2))

  // Delayed input and focus-in events for hidden window are blocked
  let win1_hidden = rt.windows.get(w1)
  assert_true(is_stale_window_event(win1_hidden, false, move_ev))
  assert_true(is_stale_window_event(win1_hidden, false, @platform.FocusChanged(true)))
  // VisibilityChanged(true) and FrameCompleted are still allowed while hidden
  assert_false(is_stale_window_event(win1_hidden, false, @platform.VisibilityChanged(true)))
  assert_false(is_stale_window_event(win1_hidden, false, @platform.FrameCompleted))

  // Re-showing bumps generation and restores visibility without recreating realms
  let gen_hidden = rt.window_surface_generation(w1)
  assert_true(rt.window_set_visible(w1, true) is Ok(_))
  assert_true(rt.window_is_visible(w1))
  assert_true(rt.window_surface_generation(w1) > gen_hidden)

  // Destroying w1 removes it and records its GPUI handle as destroyed
  let gpui_id1 = match rt.windows.get(w1) {
    Some(w) => w.gpui_window.value()
    None => fail("missing w1")
  }
  assert_true(rt.destroy_window(w1) is Ok(_))
  assert_eq(rt.window_count(), 1)
  assert_true(rt.destroyed_gpui_windows.contains(gpui_id1))
  assert_true(is_stale_window_event(None, true, move_ev))
  assert_true(is_stale_window_event(None, true, @platform.CloseRequested))
  // Global ExitRequested is never dropped as stale
  assert_false(is_stale_window_event(None, true, @platform.ExitRequested))

  assert_true(rt.destroy_window(w2) is Ok(_))
  assert_true(rt.shutdown() is Ok(_))
}

///|
fn wayland_drain_events(rt : ElectronV2Runtime, max_polls : Int) -> Unit {
  for _i = 0; _i < max_polls; _i = _i + 1 {
    if rt.poll_event() is None {
      break
    }
  }
}

///|
fn wayland_wait_scale(
  rt : ElectronV2Runtime,
  window_id : UInt64,
  expect_scale : Double,
  max_polls : Int,
) -> Double {
  let mut scale = rt.window_scale_factor(window_id)
  for _i = 0; _i < max_polls; _i = _i + 1 {
    if scale == expect_scale {
      break
    }
    ignore(rt.poll_event_with_timeout(50))
    scale = rt.window_scale_factor(window_id)
  }
  scale
}

///|
/// Real native Wayland E2E test executed under headless Weston in Linux CI
/// with `DISPLAY` unset, XWayland disabled, `EMOON_DISPLAY_BACKEND=wayland`,
/// and `EMOON_WAYLAND_E2E=1` (tested at both scale=1 and scale=2).
test "Wayland E2E 2-window hide/show/focus/close, scale 1/2, IME, and repeated open/close" {
  if @env.get_env_var("EMOON_WAYLAND_E2E") != Some("1") {
    return
  }
  let expect_scale = match @env.get_env_var("EMOON_WAYLAND_EXPECT_SCALE") {
    Some("2") => 2.0
    _ => 1.0
  }
  let rt = match ElectronV2Runtime::start(@assets.Vfs::new(), native_window=true) {
    Ok(r) => r
    Err(e) => fail("Wayland ElectronV2Runtime::start failed: " + e)
  }
  assert_eq(rt.gpui_backend_name(), Ok("gpui-wayland"))

  // 1. Create two concurrent native Wayland windows with distinct HTML/CSS
  let w1 = match rt.create_window("wayland-win-1", 160.0, 120.0) {
    Ok(id) => id
    Err(e) => fail("create w1 failed: " + e)
  }
  let w2 = match rt.create_window("wayland-win-2", 200.0, 150.0) {
    Ok(id) => id
    Err(e) => fail("create w2 failed: " + e)
  }
  assert_true(w1 != w2)
  assert_eq(rt.window_count(), 2)
  assert_true(rt.window_is_visible(w1))
  assert_true(rt.window_is_visible(w2))

  // Render initial scenes and wait for Weston wl_surface.enter / FrameCompleted
  // so output scale (1.0 or 2.0) is settled before capturing.
  assert_true(
    rt.window_set_html(
      w1,
      "<div style=\"width:160px;height:120px;background:#ff0000\"></div>",
    )
    is Ok(_),
  )
  assert_true(
    rt.window_set_html(
      w2,
      "<div style=\"width:200px;height:150px;background:#0000ff\"></div>",
    )
    is Ok(_),
  )
  // Commit initial frames so Weston maps both surfaces onto the headless output
  // and dispatches wl_surface.enter / ScaleChanged (1.0 or 2.0) before capture.
  assert_true(rt.window_render_to_gpui(w1) is Ok(_))
  assert_true(rt.window_render_to_gpui(w2) is Ok(_))
  let s1 = wayland_wait_scale(rt, w1, expect_scale, 40)
  let s2 = wayland_wait_scale(rt, w2, expect_scale, 40)
  assert_eq(s1, expect_scale)
  assert_eq(s2, expect_scale)
  let (c1w, c1h, px1) = match rt.window_capture_frame(w1, 160, 120) {
    Ok(frame) => frame
    Err(e) => fail("capture w1 failed: " + e)
  }
  let (c2w, c2h, px2) = match rt.window_capture_frame(w2, 200, 150) {
    Ok(frame) => frame
    Err(e) => fail("capture w2 failed: " + e)
  }
  assert_eq(c1w, (160.0 * expect_scale).to_int())
  assert_eq(c1h, (120.0 * expect_scale).to_int())
  assert_eq(c2w, (200.0 * expect_scale).to_int())
  assert_eq(c2h, (150.0 * expect_scale).to_int())
  let mid1 = (c1h / 2 * c1w + c1w / 2) * 4
  let mid2 = (c2h / 2 * c2w + c2w / 2) * 4
  assert_true(px1[mid1].to_int() > 200 && px1[mid1 + 2].to_int() < 50)
  assert_true(px2[mid2 + 2].to_int() > 200 && px2[mid2].to_int() < 50)

  // 2. Separate hide vs destroy on w1 while w2 stays active
  let gen1_before = rt.window_surface_generation(w1)
  assert_true(rt.window_set_visible(w1, false) is Ok(_))
  assert_false(rt.window_is_visible(w1))
  assert_false(rt.window_is_focused(w1))
  assert_eq(rt.window_count(), 2)
  assert_true(rt.window_surface_generation(w1) > gen1_before)
  wayland_drain_events(rt, 32)

  // w2 continues rendering cleanly while w1 is hidden
  assert_true(
    rt.window_set_html(
      w2,
      "<div style=\"width:200px;height:150px;background:#00cc44\"></div>",
    )
    is Ok(_),
  )
  let (c2gw, c2gh, px2g) = match rt.window_capture_frame(w2, 200, 150) {
    Ok(frame) => frame
    Err(e) => fail("capture w2 green while w1 hidden failed: " + e)
  }
  let mid2g = (c2gh / 2 * c2gw + c2gw / 2) * 4
  assert_true(px2g[mid2g + 1].to_int() > 160 && px2g[mid2g].to_int() < 60)

  // 3. Re-show w1 and verify IME preedit + caret + commit work cleanly
  let gen1_hidden = rt.window_surface_generation(w1)
  assert_true(rt.window_set_visible(w1, true) is Ok(_))
  assert_true(rt.window_is_visible(w1))
  assert_true(rt.window_surface_generation(w1) > gen1_hidden)
  wayland_drain_events(rt, 32)

  assert_true(rt.window_ime_update(w1, "nihon", 24.0, 32.0, 18.0) is Ok(_))
  let committed = match rt.window_ime_commit(w1, "日本") {
    Ok(t) => t
    Err(e) => fail("IME commit failed: " + e)
  }
  assert_eq(committed, "日本")

  // Re-capture w1 after show (re-settle output scale if surface was remapped)
  assert_true(rt.window_render_to_gpui(w1) is Ok(_))
  assert_eq(wayland_wait_scale(rt, w1, expect_scale, 40), expect_scale)
  let (c1w2, c1h2, px1_after) = match rt.window_capture_frame(w1, 160, 120) {
    Ok(frame) => frame
    Err(e) => fail("capture w1 after show failed: " + e)
  }
  assert_eq(c1w2, (160.0 * expect_scale).to_int())
  assert_eq(c1h2, (120.0 * expect_scale).to_int())
  let mid1_after = (c1h2 / 2 * c1w2 + c1w2 / 2) * 4
  assert_true(px1_after[mid1_after].to_int() > 200 && px1_after[mid1_after + 2].to_int() < 50)

  // 4. Destroy w1, verify w2 survives and renders, then destroy w2
  assert_true(rt.destroy_window(w1) is Ok(_))
  assert_eq(rt.window_count(), 1)
  wayland_drain_events(rt, 32)
  assert_true(rt.window_render_to_gpui(w2) is Ok(_))
  assert_true(rt.destroy_window(w2) is Ok(_))
  assert_eq(rt.window_count(), 0)

  // 5. Repeated open/render/hide/show/close stress (20 cycles)
  for cycle = 0; cycle < 20; cycle = cycle + 1 {
    let wid = match rt.create_window("wayland-cycle-\{cycle}", 140.0, 100.0) {
      Ok(id) => id
      Err(e) => fail("cycle \{cycle} create failed: " + e)
    }
    assert_true(
      rt.window_set_html(
        wid,
        "<div style=\"width:140px;height:100px;background:#336699\"></div>",
      )
      is Ok(_),
    )
    assert_true(rt.window_render_to_gpui(wid) is Ok(_))
    assert_true(rt.window_set_visible(wid, false) is Ok(_))
    assert_true(rt.window_set_visible(wid, true) is Ok(_))
    assert_true(rt.destroy_window(wid) is Ok(_))
    wayland_drain_events(rt, 16)
  }
  assert_eq(rt.window_count(), 0)
  assert_true(rt.shutdown() is Ok(_))
}
