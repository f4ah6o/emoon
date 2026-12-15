///|
/// Headless single-binary PoC runner:
/// - Default / `--stretchly-real`: embedded unmodified Stretchly v1.22.1 `miniBreak` bundle.
/// - `--stretchly-dir <path>`: loads unmodified Stretchly assets from disk.
/// - `--gitify`: boots the Gitify v8.3.0 `window.gitify` compatibility bundle.
/// - `--demo`: boots the minimal built-in Stretchly PoC bundle.
fn main {
  let selected = match @host.resolve_bundle_from_args(@env.args()) {
    Ok(app) => app
    Err(msg) => {
      println("resolve_bundle_from_args error: " + msg)
      return
    }
  }
  println(
    "[emoon] app=" +
    selected.label +
    " files=" +
    selected.bundle.len().to_string(),
  )
  let rt = match @electron.ElectronRuntime::boot(
    selected.bundle,
    selected.main_entry,
  ) {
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
        if entry.id == selected.default_click_id {
          click_x = entry.x + entry.width / 2.0
          click_y = entry.y + entry.height / 2.0
        }
      }
    }
    None => ()
  }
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
            " title=\"" +
            rt.window_title() +
            "\"): " +
            html,
          )
        Err(e) => println("serialize error: " + e)
      }
    }
    Err(_) => println("invalid click point")
  }
}
