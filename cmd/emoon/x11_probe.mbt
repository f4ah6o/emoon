///|
/// Native X11 integration probe for the emoon window/input host.
///
/// This is an opt-in, deterministic harness (`EMOON_X11_PROBE=full`). It runs a
/// real X11 window through gpui.mbt and is driven by an external script
/// (`scripts/run_emoon_x11_integration.sh` + xdotool), which performs the
/// physical click, wheel, resize, and keyboard actions. IME preedit input is
/// injected through the existing `ElectronV2Runtime::window_ime_update` API
/// because gpui.mbt's X11 backend has no OS IME/XIM text-session ingress yet;
/// this probe therefore does not claim a real-IME qualification.
extern "C" fn probe_usleep(usec : Int) -> Int = "usleep"

///|
extern "C" fn probe_fflush(stream : Int) -> Int = "fflush"

///|
fn probe_emit(line : String) -> Unit {
  println(line)
  ignore(probe_fflush(0))
}

///|
fn probe_utf8_len(text : String) -> Int {
  @utf8.encode(text).length()
}

///|
fn probe_center(
  rt : @electron_v2.ElectronV2Runtime,
  window : UInt64,
  id : String,
) -> (Int, Int) {
  match rt.window_get_bounding_client_rect(window, id) {
    Ok(Some(b)) =>
      (
        (b.x + b.width / 2.0).to_int(),
        (b.y + b.height / 2.0).to_int(),
      )
    _ => (-1, -1)
  }
}

///|
fn probe_scroll_y(
  rt : @electron_v2.ElectronV2Runtime,
  window : UInt64,
) -> Int {
  match rt.windows.get(window) {
    Some(win) => win.dom_ime.scroll_y.to_int()
    None => -1
  }
}

///|
fn probe_bg_size(
  rt : @electron_v2.ElectronV2Runtime,
  window : UInt64,
  id : String,
) -> (Int, Int) {
  match rt.window_get_bounding_client_rect(window, id) {
    Ok(Some(b)) => (b.width.to_int(), b.height.to_int())
    _ => (-1, -1)
  }
}

///|
fn probe_arm_preedit(
  rt : @electron_v2.ElectronV2Runtime,
  window : UInt64,
  preedit : String,
  phase : Int,
) -> Unit {
  match rt.window_ime_update(window, preedit, 20.0, 30.0, 18.0) {
    Ok(_) => {
      let (composing, preedit_bytes) = match rt.windows.get(window) {
        Some(win) => (
          win.dom_ime.is_composing(),
          probe_utf8_len(win.dom_ime.preedit),
        )
        None => (false, -1)
      }
      probe_emit(
        "EMOON_X11_PROBE preedit window=\{window} phase=\{phase} composing=\{composing} utf8_bytes=\{preedit_bytes}",
      )
    }
    Err(e) => probe_emit("EMOON_X11_PROBE fail preedit=\{e}")
  }
}

///|
/// Run the full native-window click/scroll/resize/2-window/IME-guard probe.
/// Returns true only when every expected observation occurred and no internal
/// invariant failed. The structured log is independently checked by
/// `scripts/verify_emoon_x11_integration.mbtx`.
fn run_x11_probe(
  rt : @electron_v2.ElectronV2Runtime,
  mode : String,
) -> Bool {
  if mode != "full" {
    probe_emit("EMOON_X11_PROBE fail unknown_mode=" + mode)
    return false
  }
  let errors : Array[String] = []
  let w1 = match rt.create_window("emoon-probe-main", 360.0, 240.0) {
    Ok(id) => id
    Err(e) => {
      probe_emit("EMOON_X11_PROBE fail create_w1=" + e)
      return false
    }
  }
  let w2 = match rt.create_window("emoon-probe-second", 260.0, 180.0) {
    Ok(id) => id
    Err(e) => {
      probe_emit("EMOON_X11_PROBE fail create_w2=" + e)
      return false
    }
  }
  probe_emit("EMOON_X11_PROBE windows w1=\{w1} w2=\{w2}")
  guard rt.windows.get(w1) is Some(win1) else {
    probe_emit("EMOON_X11_PROBE fail missing w1 state")
    return false
  }
  guard rt.windows.get(w2) is Some(win2) else {
    probe_emit("EMOON_X11_PROBE fail missing w2 state")
    return false
  }
  match win1.begin_document() {
    Ok(_) => ()
    Err(e) => {
      probe_emit("EMOON_X11_PROBE fail begin_document w1=" + e)
      return false
    }
  }
  match win2.begin_document() {
    Ok(_) => ()
    Err(e) => {
      probe_emit("EMOON_X11_PROBE fail begin_document w2=" + e)
      return false
    }
  }
  // A real 40px overflow keeps the target visible after a clamped tick.
  let html1 =
    #|<div id="bg"><button id="send">Send</button><div id="overlay"></div><input id="editor" /></div><div style="height:40px"></div>
  let css1 =
    "html,body{margin:0;height:100%}#bg{position:relative;width:100%;height:100%;background:#102030}#send{position:absolute;left:48px;top:32px;width:96px;height:36px;background:#20a040;color:#fff}#overlay{position:absolute;left:110px;top:40px;width:60px;height:40px;background:#c04020}#editor{position:absolute;left:48px;top:90px;width:180px;height:28px;background:#fff;color:#111}"
  let html2 = #|<div id="bg2"><button id="send2">Go</button></div>
  let css2 =
    "html,body{margin:0;height:100%}#bg2{position:relative;width:100%;height:100%;background:#502060}#send2{position:absolute;left:30px;top:30px;width:80px;height:30px;background:#e0c020}"
  match rt.window_set_html(w1, html1, css=[css1]) {
    Ok(_) => ()
    Err(e) => errors.push("set_html w1: " + e)
  }
  match rt.window_set_html(w2, html2, css=[css2]) {
    Ok(_) => ()
    Err(e) => errors.push("set_html w2: " + e)
  }

  // Two-window Busy recovery: presenting the same window twice back-to-back
  // hits the X11 frame fence (Deferred -> redraw_pending). FrameCompleted must
  // clear the fence and re-present without losing the window.
  match rt.window_render_to_gpui(w1) {
    Ok(_) => ()
    Err(e) => errors.push("initial render w1: " + e)
  }
  match rt.window_render_to_gpui(w1) {
    Ok(_) => ()
    Err(e) => errors.push("second render w1: " + e)
  }
  let busy1 = match rt.windows.get(w1) {
    Some(win) => win.redraw_pending
    None => false
  }
  probe_emit("EMOON_X11_PROBE busy window=\{w1} pending=\{busy1}")
  let mut recovered1 = false
  for _i = 0; _i < 200; _i = _i + 1 {
    ignore(rt.poll_event())
    match rt.windows.get(w1) {
      Some(win) =>
        if !win.redraw_pending {
          recovered1 = true
          break
        }
      None => ()
    }
    ignore(probe_usleep(5000))
  }
  probe_emit("EMOON_X11_PROBE recovered window=\{w1} pending=\{!recovered1}")
  if !busy1 || !recovered1 {
    errors.push("w1 Busy recovery failed")
  }

  match rt.window_render_to_gpui(w2) {
    Ok(_) => ()
    Err(e) => errors.push("initial render w2: " + e)
  }
  match rt.window_render_to_gpui(w2) {
    Ok(_) => ()
    Err(e) => errors.push("second render w2: " + e)
  }
  let busy2 = match rt.windows.get(w2) {
    Some(win) => win.redraw_pending
    None => false
  }
  probe_emit("EMOON_X11_PROBE busy window=\{w2} pending=\{busy2}")
  let mut recovered2 = false
  for _i = 0; _i < 200; _i = _i + 1 {
    ignore(rt.poll_event())
    match rt.windows.get(w2) {
      Some(win) =>
        if !win.redraw_pending {
          recovered2 = true
          break
        }
      None => ()
    }
    ignore(probe_usleep(5000))
  }
  probe_emit("EMOON_X11_PROBE recovered window=\{w2} pending=\{!recovered2}")
  if !busy2 || !recovered2 {
    errors.push("w2 Busy recovery failed")
  }
  // Drain any remaining startup frame events before announcing readiness.
  for _i = 0; _i < 20; _i = _i + 1 {
    ignore(rt.poll_event())
    ignore(probe_usleep(2000))
  }

  let (send_x, send_y) = probe_center(rt, w1, "send")
  let (overlay_x, overlay_y) = probe_center(rt, w1, "overlay")
  let (editor_x, editor_y) = probe_center(rt, w1, "editor")
  let (send2_x, send2_y) = probe_center(rt, w2, "send2")
  if send_x < 0 || overlay_x < 0 || editor_x < 0 || send2_x < 0 {
    errors.push("layout center measurement failed")
  }
  probe_emit(
    "EMOON_X11_PROBE ready w1=\{w1} w2=\{w2} send=\{send_x},\{send_y} overlay=\{overlay_x},\{overlay_y} editor=\{editor_x},\{editor_y} send2=\{send2_x},\{send2_y} bg=\{probe_bg_size(rt, w1, "bg").0}x\{probe_bg_size(rt, w1, "bg").1} scale=1",
  )

  let mut click_send = 0
  let mut click_overlay = 0
  let mut click_editor = 0
  let mut click_send_scrolled = 0
  let mut click_send_resized = 0
  let mut click_old_scrolled = 0
  let mut click_w2 = 0
  let mut keystroke_commit = 0
  let mut keystroke_enter_plain = 0
  let mut keystroke_cancel = 0
  let mut keystroke_escape_plain = 0
  let mut keystroke_w2 = 0
  let mut preedit_stage = 0
  let mut scroll_seen = 0
  let mut last_scroll_y = 0
  let mut resized_seen = false
  let mut last_bg_w = 360
  let mut last_bg_h = 240
  let mut done = false
  let mut ticks = 0
  while ticks < 3500 && !done {
    ticks += 1
    match rt.poll_event() {
      Some(event) =>
        match event.kind {
          1 => {
            let target = match
              rt.window_hit_test_id(event.window_id, event.x, event.y) {
              Ok(Some(id)) => id
              Ok(None) => "none"
              Err(_) => "error"
            }
            let scroll_y = probe_scroll_y(rt, event.window_id)
            probe_emit(
              "EMOON_X11_PROBE click window=\{event.window_id} x=\{event.x.to_int()} y=\{event.y.to_int()} target=\{target} scroll_y=\{scroll_y}",
            )
            if event.window_id == w1 {
              if target == "send" {
                if scroll_y == 0 {
                  click_send += 1
                } else if resized_seen {
                  click_send_resized += 1
                } else {
                  click_send_scrolled += 1
                }
              } else if target == "overlay" {
                click_overlay += 1
              } else if target == "editor" {
                click_editor += 1
                if scroll_y > 0 {
                  click_old_scrolled += 1
                }
                if preedit_stage == 0 {
                  preedit_stage = 1
                  // Conversion update: initial reading -> selected candidate.
                  probe_arm_preedit(rt, w1, "にほんご", 1)
                  probe_arm_preedit(rt, w1, "日本語", 2)
                } else if preedit_stage == 1 {
                  preedit_stage = 2
                  probe_arm_preedit(rt, w1, "とりけし", 3)
                }
              }
            } else if event.window_id == w2 && target == "send2" {
              click_w2 += 1
            }
          }
          3 => {
            let composing_before = match rt.windows.get(event.window_id) {
              Some(win) => win.dom_ime.is_composing()
              None => false
            }
            let plan = native_key_action_label(
              plan_native_key(composing_before, event.button),
            )
            let dispatched = dispatch_native_key(
              rt, event.window_id, event.button,
            )
            let (composing_after, committed_bytes, preedit_bytes) = match
              rt.windows.get(event.window_id) {
              Some(win) => (
                win.dom_ime.is_composing(),
                probe_utf8_len(win.dom_ime.text()),
                probe_utf8_len(win.dom_ime.preedit),
              )
              None => (false, -1, -1)
            }
            probe_emit(
              "EMOON_X11_PROBE key window=\{event.window_id} sym=\{event.button} plan=\{plan} composing_before=\{composing_before} composing_after=\{composing_after} dispatched=\{dispatched} committed_utf8=\{committed_bytes} preedit_utf8=\{preedit_bytes}",
            )
            if event.window_id == w1 {
              if plan == "commit_preedit" {
                keystroke_commit += 1
                if composing_after {
                  errors.push("composing Enter left composition active")
                }
                if committed_bytes != 9 || preedit_bytes != 0 {
                  errors.push(
                    "composing Enter committed_bytes=\{committed_bytes} preedit_bytes=\{preedit_bytes}",
                  )
                }
              } else if plan == "cancel_preedit" {
                keystroke_cancel += 1
                if composing_after {
                  errors.push("composing Escape left composition active")
                }
                if committed_bytes != 9 || preedit_bytes != 0 {
                  errors.push(
                    "composing Escape committed_bytes=\{committed_bytes} preedit_bytes=\{preedit_bytes}",
                  )
                }
              } else if plan == "dispatch:Enter" {
                keystroke_enter_plain += 1
                if composing_before {
                  errors.push("plain Enter arrived while composing")
                }
              } else if plan == "dispatch:Escape" {
                keystroke_escape_plain += 1
              }
            } else if event.window_id == w2 {
              keystroke_w2 += 1
              if composing_before || composing_after || committed_bytes != 0 {
                errors.push("w2 key contaminated IME state")
              }
            }
          }
          4 => {
            probe_emit("EMOON_X11_PROBE close window=\{event.window_id}")
            done = true
          }
          7 => {
            probe_emit("EMOON_X11_PROBE exit window=\{event.window_id}")
            done = true
          }
          _ => ()
        }
      None => ()
    }
    // Observe wheel-driven scrolling through the public window state.
    let scroll_y = probe_scroll_y(rt, w1)
    if scroll_y != last_scroll_y {
      let previous = last_scroll_y
      last_scroll_y = scroll_y
      scroll_seen += 1
      probe_emit(
        "EMOON_X11_PROBE scroll window=\{w1} previous_y=\{previous} y=\{scroll_y}",
      )
    }
    // Observe resize after poll_event() applied Resized and re-presented.
    let (bg_w, bg_h) = probe_bg_size(rt, w1, "bg")
    if bg_w >= 0 && (bg_w != last_bg_w || bg_h != last_bg_h) {
      last_bg_w = bg_w
      last_bg_h = bg_h
      if bg_w == 420 && bg_h == 280 {
        resized_seen = true
        probe_emit(
          "EMOON_X11_PROBE resized window=\{w1} width=\{bg_w} height=\{bg_h} scroll_y=\{scroll_y}",
        )
      }
    }
    if click_send >= 1 &&
      click_overlay >= 1 &&
      preedit_stage == 2 &&
      keystroke_commit == 1 &&
      keystroke_enter_plain == 1 &&
      keystroke_cancel == 1 &&
      keystroke_escape_plain >= 2 &&
      keystroke_w2 >= 1 &&
      scroll_seen >= 1 &&
      click_send_scrolled >= 1 &&
      click_old_scrolled >= 1 &&
      resized_seen &&
      click_send_resized >= 1 &&
      click_w2 >= 1 &&
      last_scroll_y > 0 {
      done = true
    } else {
      ignore(probe_usleep(10000))
    }
  }
  let w2_composing = match rt.windows.get(w2) {
    Some(win) => win.dom_ime.is_composing()
    None => true
  }
  let w1_committed = match rt.windows.get(w1) {
    Some(win) => probe_utf8_len(win.dom_ime.text())
    None => -1
  }
  let complete = click_send >= 1 &&
    click_overlay >= 1 &&
    preedit_stage == 2 &&
    keystroke_commit == 1 &&
    keystroke_enter_plain == 1 &&
    keystroke_cancel == 1 &&
    keystroke_escape_plain >= 2 &&
    keystroke_w2 >= 1 &&
    scroll_seen >= 1 &&
    click_send_scrolled >= 1 &&
    click_old_scrolled >= 1 &&
    resized_seen &&
    click_send_resized >= 1 &&
    click_w2 >= 1 &&
    last_scroll_y == 40 &&
    w1_committed == 9 &&
    !w2_composing &&
    errors.length() == 0
  if !complete {
    errors.push("probe sequence incomplete")
  }
  for err in errors {
    probe_emit("EMOON_X11_PROBE fail " + err)
  }
  if errors.length() > 0 || !complete {
    return false
  }
  probe_emit(
    "EMOON_X11_PROBE_PASS w1=\{w1} w2=\{w2} send_click=\{click_send} overlay_click=\{click_overlay} editor_click=\{click_editor} preedit_phases=3 commit_enter=1 plain_enter=1 cancel_escape=1 plain_escape=\{keystroke_escape_plain} w2_key=\{keystroke_w2} scroll_y=40 scroll_click=\{click_send_scrolled} old_click=\{click_old_scrolled} resize=420x280 resize_click=\{click_send_resized} w2_click=\{click_w2} committed_utf8=9 scale=1",
  )
  true
}
