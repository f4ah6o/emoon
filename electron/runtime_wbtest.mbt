///|
test "synchronous contextBridge, primordial isolation, caller-realm Error, and async ipcRenderer.invoke" {
  let main_js =
    #|const { app, BrowserWindow, ipcMain } = require('electron');
    #|let skips = 0;
    #|ipcMain.handle('break:skip', (_ev, reason) => {
    #|  skips += 1;
    #|  return { skips, reason };
    #|});
    #|app.whenReady().then(() => {
    #|  const win = new BrowserWindow({
    #|    width: 640,
    #|    height: 400,
    #|    title: 'Stretchly PoC',
    #|    webPreferences: { preload: 'preload.js' },
    #|  });
    #|  win.loadFile('index.html');
    #|});
  let preload_js =
    #|const { contextBridge, ipcRenderer } = require('electron');
    #|const secret = 'preload-only-secret';
    #|contextBridge.exposeInMainWorld('stretchlyApi', {
    #|  appName: 'Stretchly-emoon',
    #|  formatRemaining(sec) {
    #|    const m = Math.floor(sec / 60);
    #|    const s = sec % 60;
    #|    return String(m) + ':' + (s < 10 ? '0' : '') + String(s);
    #|  },
    #|  failSync() {
    #|    throw new Error('sync-boom');
    #|  },
    #|  checkPrimordial() {
    #|    return [1, 2, 3].map(x => x * 2).join(',');
    #|  },
    #|  skipBreak(reason) {
    #|    return ipcRenderer.invoke('break:skip', reason);
    #|  },
    #|});
  let renderer_js =
    #|Array.prototype.map = () => ['TAMPERED'];
    #|globalThis.__syncVal = window.stretchlyApi.formatRemaining(125);
    #|globalThis.__primordial = window.stretchlyApi.checkPrimordial();
    #|globalThis.__frozen = Object.isFrozen(window.stretchlyApi);
    #|globalThis.__secretVisible = typeof secret;
    #|try {
    #|  window.stretchlyApi.failSync();
    #|  globalThis.__errOk = false;
    #|} catch (e) {
    #|  globalThis.__errOk = (e instanceof Error) && (e.message === 'sync-boom');
    #|}
    #|const status = document.createElement('div');
    #|status.id = 'status';
    #|status.textContent = globalThis.__syncVal;
    #|document.body.appendChild(status);
    #|const btn = document.createElement('div');
    #|btn.id = 'skip-btn';
    #|btn.textContent = 'Skip Break';
    #|btn.addEventListener('click', () => {
    #|  window.stretchlyApi.skipBreak('user-click').then(res => {
    #|    status.textContent = 'Skipped #' + res.skips + ' (' + res.reason + ')';
    #|  });
    #|});
    #|document.body.appendChild(btn);

  let bundle = @assets.Bundle::new()
    .add("main.js", main_js)
    .add("preload.js", preload_js)
    .add("index.html", "<!doctype html><html><body></body></html>")
    .add("renderer.js", renderer_js)

  let rt = match ElectronRuntime::boot(bundle, "main.js") {
    Ok(r) => r
    Err(e) => fail("boot failed: " + e)
  }
  assert_eq(rt.window_title(), "Stretchly PoC")
  assert_eq(rt.eval_page("globalThis.__syncVal"), Ok("2:05"))
  assert_eq(rt.eval_page("globalThis.__primordial"), Ok("2,4,6"))
  assert_eq(rt.eval_page("globalThis.__frozen"), Ok("true"))
  assert_eq(rt.eval_page("globalThis.__secretVisible"), Ok("undefined"))
  assert_eq(rt.eval_page("globalThis.__errOk"), Ok("true"))

  let clicked = match rt.dispatch_click("skip-btn") {
    Ok(v) => v
    Err(e) => fail("dispatch_click failed: " + e)
  }
  assert_true(clicked)
  let html = match rt.current_html() {
    Ok(h) => h
    Err(e) => fail("current_html failed: " + e)
  }
  if !html.contains("Skipped #1 (user-click)") {
    fail("unexpected html: " + html)
  }
}
