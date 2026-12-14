///|
/// Single-binary PoC: embeds a Stretchly-inspired Electron app (main.js +
/// preload.js with synchronous contextBridge + HTML/CSS/JS renderer) directly
/// into the executable, renders via Crater -> gpui.mbt SceneSnapshot, and
/// exercises a real pointer click -> hit-test -> sync contextBridge -> ipcMain
/// -> DOM mutation -> repaint cycle.
fn embedded_stretchly_poc() -> @assets.Bundle {
  let main_js =
    #|const { app, BrowserWindow, ipcMain } = require('electron');
    #|let postponed = 0;
    #|ipcMain.handle('break:postpone', () => {
    #|  postponed += 1;
    #|  return { postponed, remainingSec: 300 };
    #|});
    #|app.whenReady().then(() => {
    #|  const win = new BrowserWindow({
    #|    width: 640,
    #|    height: 360,
    #|    title: 'Stretchly (emoon single-binary PoC)',
    #|    webPreferences: { preload: 'preload.js' },
    #|  });
    #|  win.loadFile('index.html');
    #|});
  let preload_js =
    #|const { contextBridge, ipcRenderer } = require('electron');
    #|contextBridge.exposeInMainWorld('stretchly', {
    #|  formatTime(sec) {
    #|    const m = Math.floor(sec / 60);
    #|    const s = sec % 60;
    #|    return String(m) + ':' + (s < 10 ? '0' : '') + String(s);
    #|  },
    #|  postpone() {
    #|    return ipcRenderer.invoke('break:postpone');
    #|  },
    #|});
  let renderer_js =
    #|document.body.setAttribute('style', 'margin:0; padding:24px; background:#1e1e2e;');
    #|const card = document.createElement('div');
    #|card.id = 'card';
    #|card.setAttribute('style', 'width:560px; height:280px; padding:24px; background:#313244;');
    #|const heading = document.createElement('div');
    #|heading.id = 'heading';
    #|heading.setAttribute('style', 'width:480px; height:32px; color:#cdd6f4; font-size:20px;');
    #|heading.textContent = 'Take a short break - ' + window.stretchly.formatTime(20);
    #|card.appendChild(heading);
    #|const btn = document.createElement('div');
    #|btn.id = 'postpone-btn';
    #|btn.setAttribute('style', 'width:180px; height:44px; margin-top:24px; background:#89b4fa; color:#11111b;');
    #|btn.textContent = 'Postpone 5m';
    #|btn.addEventListener('click', () => {
    #|  window.stretchly.postpone().then(res => {
    #|    heading.textContent = 'Postponed #' + res.postponed + ' - ' + window.stretchly.formatTime(res.remainingSec);
    #|  });
    #|});
    #|card.appendChild(btn);
    #|document.body.appendChild(card);

  @assets.Bundle::new()
  .add("main.js", main_js)
  .add("preload.js", preload_js)
  .add("index.html", "<!doctype html><html><body></body></html>")
  .add("renderer.js", renderer_js)
}

///|
fn main {
  let bundle = embedded_stretchly_poc()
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
