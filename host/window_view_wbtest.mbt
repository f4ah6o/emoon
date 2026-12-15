///|
test "end-to-end gpui WindowView click -> hit-test -> sync contextBridge -> ipcMain -> Crater repaint" {
  let main_js =
    #|const { app, BrowserWindow, ipcMain } = require('electron');
    #|let count = 0;
    #|ipcMain.handle('break:postpone', () => {
    #|  count += 1;
    #|  return { count, nextSeconds: 300 };
    #|});
    #|app.whenReady().then(() => {
    #|  const win = new BrowserWindow({
    #|    width: 640,
    #|    height: 400,
    #|    title: 'Stretchly Mini Break',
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
    #|const title = document.createElement('div');
    #|title.id = 'timer-text';
    #|title.setAttribute('style', 'width:320px; height:36px; color:#cdd6f4; font-size:22px;');
    #|title.textContent = 'Break: ' + window.stretchly.formatTime(20);
    #|document.body.appendChild(title);
    #|const btn = document.createElement('div');
    #|btn.id = 'postpone-btn';
    #|btn.setAttribute('style', 'width:180px; height:44px; margin-top:16px; background:#89b4fa; color:#11111b;');
    #|btn.textContent = 'Postpone 5m';
    #|btn.addEventListener('click', () => {
    #|  window.stretchly.postpone().then(res => {
    #|    title.textContent = 'Postponed #' + res.count + ' (' + window.stretchly.formatTime(res.nextSeconds) + ')';
    #|  });
    #|});
    #|document.body.appendChild(btn);

  let bundle = @assets.Bundle::new()
    .add("main.js", main_js)
    .add("preload.js", preload_js)
    .add("index.html", "<!doctype html><html><body></body></html>")
    .add("renderer.js", renderer_js)

  let rt = match @electron.ElectronRuntime::boot(bundle, "main.js") {
    Ok(r) => r
    Err(e) => fail("boot failed: " + e)
  }
  let view = ElectronWindowView::new(rt)
  let backend = match @testing.ScriptedBackend::new(640.0, 400.0, 1.0) {
    Ok(b) => b
    Err(_) => fail("ScriptedBackend::new failed")
  }
  let win = backend.window()

  let _ = match
    @app.run_window(
      backend,
      win,
      view,
      max_ticks=Some(1),
      present_on_start=true,
    ) {
    Ok(o) => o
    Err(_) => fail("initial run_window failed")
  }
  assert_eq(view.render_count(), 1)

  let mut click_x = 0.0
  let mut click_y = 0.0
  match view.last_frame() {
    Some(frame) =>
      for h in frame.hits {
        if h.id == "postpone-btn" {
          click_x = h.x + h.width / 2.0
          click_y = h.y + h.height / 2.0
        }
      }
    None => fail("missing initial frame")
  }
  let pt = match @primitives.Point::new(click_x, click_y) {
    Ok(p) => p
    Err(_) => fail("invalid point")
  }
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

  let outcome = match
    @app.run_window(
      backend,
      win,
      view,
      max_ticks=Some(10),
      present_on_start=false,
    ) {
    Ok(o) => o
    Err(_) => fail("click run_window failed")
  }
  assert_eq(view.click_count(), 1)
  assert_true(view.render_count() >= 2)
  assert_true(outcome.frames() >= 1)
  let final_html = match rt.current_html() {
    Ok(h) => h
    Err(e) => fail("current_html failed: " + e)
  }
  assert_true(final_html.contains("Postponed #1 (5:00)"))
}

///|
test "run_on_backend repaints on ScaleChanged and closes on Escape" {
  let bundle = @assets.stretchly_demo_bundle()
  let rt = match @electron.ElectronRuntime::boot(bundle, "main.js") {
    Ok(r) => r
    Err(e) => fail("boot failed: " + e)
  }
  let backend = match @testing.ScriptedBackend::new(640.0, 360.0, 1.0) {
    Ok(b) => b
    Err(_) => fail("ScriptedBackend::new failed")
  }
  let win = backend.window()
  let _ = backend.enqueue(@platform.EventKind::ScaleChanged, 2.0)
  let _ = backend.enqueue(
    @platform.EventKind::Input(
      @primitives.InputEvent::KeyPressed(
        key=@primitives.Key::Escape,
        repeat=false,
        modifiers=@primitives.Modifiers::none(),
      ),
    ),
    2.0,
  )
  let outcome = match
    run_on_backend(backend, win, rt, max_ticks=Some(10), present_on_start=true) {
    Ok(o) => o
    Err(_) => fail("run_on_backend failed")
  }
  assert_true(outcome.frames() >= 2)
  assert_true(outcome.reason() == @app.RunStopReason::Destroyed)
}

///|
test "WindowView::on_idle advances setInterval timers and repaints dirty DOM" {
  let main_js =
    #|const { BrowserWindow } = require('electron');
    #|const win = new BrowserWindow({ width: 400, height: 240, title: 'Idle Timer' });
    #|win.loadFile('index.html');
  let renderer_js =
    #|const el = document.createElement('div');
    #|el.id = 'counter';
    #|el.textContent = 'tick=0';
    #|document.body.appendChild(el);
    #|let n = 0;
    #|setInterval(() => {
    #|  n += 1;
    #|  el.textContent = 'tick=' + n;
    #|}, 50);
  let bundle = @assets.Bundle::new()
    .add("main.js", main_js)
    .add("index.html", "<!doctype html><html><body></body></html>")
    .add("renderer.js", renderer_js)
  let rt = match @electron.ElectronRuntime::boot(bundle, "main.js") {
    Ok(r) => r
    Err(e) => fail("boot failed: " + e)
  }
  let backend = match @testing.ScriptedBackend::new(400.0, 240.0, 1.0) {
    Ok(b) => b
    Err(_) => fail("backend init failed")
  }
  let view = ElectronWindowView::new(rt, tick_ms=50)
  let _ = @app.run_window(
    backend,
    backend.window(),
    view,
    max_ticks=Some(3),
    present_on_start=true,
  )
  assert_true(view.render_count() >= 3)
  let html = match rt.current_html() {
    Ok(h) => h
    Err(e) => fail("current_html failed: " + e)
  }
  assert_true(html.contains("tick="))
  assert_true(!html.contains("tick=0"))
}

///|
test "resolve_bundle_from_args selects unmodified Stretchly by default and supports --gitify and --demo" {
  let def = match resolve_bundle_from_args(["emoon"]) {
    Ok(s) => s
    Err(e) => fail("default resolve failed: " + e)
  }
  assert_eq(def.label, "stretchly-v1.22.1-unmodified")
  assert_eq(def.main_entry, "emoon-stretchly-main.js")

  let gitify = match resolve_bundle_from_args(["emoon", "--gitify"]) {
    Ok(s) => s
    Err(e) => fail("--gitify resolve failed: " + e)
  }
  assert_eq(gitify.label, "gitify-v8.3.0-compat")
  assert_eq(gitify.default_click_id, "notif-0")

  let demo = match resolve_bundle_from_args(["emoon", "--demo"]) {
    Ok(s) => s
    Err(e) => fail("--demo resolve failed: " + e)
  }
  assert_eq(demo.label, "stretchly-demo")
  assert_eq(demo.main_entry, "main.js")
}
