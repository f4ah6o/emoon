///|
/// Headless single-binary PoC: embeds the Stretchly-inspired Electron app
/// directly into the executable, renders via Crater -> gpui.mbt SceneSnapshot,
/// and exercises a pointer click -> hit-test -> sync contextBridge -> ipcMain
/// -> DOM mutation -> repaint cycle with zero GUI library dependencies.
fn main {
  let bundle = @assets.stretchly_demo_bundle()
  let rt = match @electron.ElectronRuntime::boot(bundle, "main.js") {
    Ok(r) => r
    Err(e) => {
      println("boot error: " + e)
      return
    }
  }
  let (w, h) = rt.window_size()
  let view = @host.ElectronWindowView::new(rt)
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
        "\" quads=" +
        frame.quad_count.to_string() +
        " texts=" +
        frame.text_count.to_string() +
        " hits=" +
        frame.hits.length().to_string(),
      )
      for entry in frame.hits {
        if entry.id == "postpone-btn" {
          click_x = entry.x + entry.width / 2.0
          click_y = entry.y + entry.height / 2.0
        }
      }
    }
    None => ()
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
