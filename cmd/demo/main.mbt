///|
fn find_stretchly_dir_arg(args : Array[String]) -> String? {
  for i = 0; i < args.length(); i = i + 1 {
    if args[i] == "--stretchly-dir" && i + 1 < args.length() {
      return Some(args[i + 1])
    }
  }
  None
}

///|
/// Headless single-binary PoC:
/// - Default: embeds the Stretchly-inspired Electron app directly into the binary.
/// - `--stretchly-dir <path>`: loads real Stretchly `miniBreak.html` + CSS files
///   from disk via `@assets.stretchly_from_dir`, ticks `setInterval` countdowns,
///   and renders via Crater -> gpui.mbt SceneSnapshot.
fn main {
  let (bundle, main_entry, click_target) = match
    find_stretchly_dir_arg(@env.args()) {
    Some(dir) =>
      match @assets.stretchly_from_dir(dir) {
        Ok(b) => {
          println(
            "[emoon] loaded real Stretchly assets from \"" +
            dir +
            "\" (" +
            b.len().to_string() +
            " text files)",
          )
          (b, "emoon-stretchly-main.js", "postpone")
        }
        Err(msg) => {
          println("stretchly_from_dir error: " + msg)
          return
        }
      }
    None => (@assets.stretchly_demo_bundle(), "main.js", "postpone-btn")
  }
  let rt = match @electron.ElectronRuntime::boot(bundle, main_entry) {
    Ok(r) => r
    Err(e) => {
      println("boot error: " + e)
      return
    }
  }
  let (w, h) = rt.window_size()
  let view = @host.ElectronWindowView::new(rt, tick_ms=1000)
  let backend = match @testing.ScriptedBackend::new(w, h, 1.0) {
    Ok(b) => b
    Err(_) => {
      println("backend init error")
      return
    }
  }
  let win = backend.window()
  let _ = @app.run_window(
    backend,
    win,
    view,
    max_ticks=Some(1),
    present_on_start=true,
  )
  let mut click_x = 0.0
  let mut click_y = 0.0
  match view.last_frame() {
    Some(frame) => {
      println(
        "[emoon] initial frame: title=\"" +
        rt.window_title() +
        "\" css=" +
        rt.css_files().length().to_string() +
        " quads=" +
        frame.quad_count.to_string() +
        " texts=" +
        frame.text_count.to_string() +
        " hits=" +
        frame.hits.length().to_string(),
      )
      for entry in frame.hits {
        if entry.id == click_target {
          click_x = entry.x + entry.width / 2.0
          click_y = entry.y + entry.height / 2.0
        }
      }
    }
    None => ()
  }
  // Tick once via idle/timer if timers are active
  if rt.pending_timer_count() > 0 {
    let _ = rt.tick(2000)
    match rt.current_html() {
      Ok(html) => println("[emoon] after 2s timer tick: " + html)
      Err(e) => println("serialize error: " + e)
    }
  }
  match @primitives.Point::new(click_x, click_y) {
    Ok(pt) => {
      let _ = backend.enqueue(
        @platform.EventKind::Input(
          @primitives.InputEvent::PointerButtonPressed(
            position=pt,
            button=@primitives.MouseButton::Primary,
            modifiers=@primitives.Modifiers::none(),
          ),
        ),
        1.0,
      )
      let _ = backend.enqueue(@platform.EventKind::CloseRequested, 1.0)
      let _ = @app.run_window(
        backend,
        win,
        view,
        max_ticks=Some(10),
        present_on_start=false,
      )
      match rt.current_html() {
        Ok(html) =>
          println(
            "[emoon] after click (renders=" +
            view.render_count().to_string() +
            "): " +
            html,
          )
        Err(e) => println("serialize error: " + e)
      }
    }
    Err(_) => println("invalid click point")
  }
}
