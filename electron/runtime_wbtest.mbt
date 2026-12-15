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

///|
test "setTimeout, clearTimeout, setInterval, clearInterval, and Date.now across realms" {
  let main_js =
    #|const { BrowserWindow, ipcMain } = require('electron');
    #|let mainTicks = 0;
    #|const mainTimer = setInterval(() => { mainTicks += 1; }, 50);
    #|setTimeout(() => { clearInterval(mainTimer); }, 125);
    #|ipcMain.handle('get-main-ticks', () => mainTicks);
    #|const win = new BrowserWindow({
    #|  width: 400,
    #|  height: 300,
    #|  title: 'Timer Test',
    #|  webPreferences: { preload: 'preload.js' },
    #|});
    #|win.loadFile('index.html');
  let preload_js =
    #|const { contextBridge, ipcRenderer } = require('electron');
    #|contextBridge.exposeInMainWorld('api', {
    #|  getMainTicks: () => ipcRenderer.invoke('get-main-ticks'),
    #|});
  let renderer_js =
    #|globalThis.__log = [];
    #|const start = Date.now();
    #|const cancelled = setTimeout(() => { globalThis.__log.push('BAD'); }, 30);
    #|clearTimeout(cancelled);
    #|setTimeout((label) => { globalThis.__log.push(label + ':' + (Date.now() - start)); }, 40, 'once');
    #|let n = 0;
    #|const iv = setInterval(() => {
    #|  n += 1;
    #|  globalThis.__log.push('iv' + n);
    #|  if (n >= 2) clearInterval(iv);
    #|}, 50);
    #|globalThis.__syncMainTicks = async () => {
    #|  globalThis.__mainTicks = await window.api.getMainTicks();
    #|};
  let bundle = @assets.Bundle::new()
    .add("main.js", main_js)
    .add("preload.js", preload_js)
    .add("index.html", "<!doctype html><html><body></body></html>")
    .add("renderer.js", renderer_js)

  let rt = match ElectronRuntime::boot(bundle, "main.js") {
    Ok(r) => r
    Err(e) => fail("boot failed: " + e)
  }
  assert_true(rt.pending_timer_count() >= 3)
  let fired1 = match rt.tick(60) {
    Ok(c) => c
    Err(e) => fail("tick(60) failed: " + e)
  }
  assert_true(fired1 >= 3)
  assert_eq(rt.eval_page("globalThis.__log.join(',')"), Ok("once:60,iv1"))

  let _ = match rt.tick(100) {
    Ok(c) => c
    Err(e) => fail("tick(100) failed: " + e)
  }
  assert_eq(rt.eval_page("globalThis.__log.join(',')"), Ok("once:60,iv1,iv2"))
  assert_eq(rt.pending_timer_count(), 0)
  let _ = rt.eval_page("globalThis.__syncMainTicks()")
  assert_eq(rt.eval_page("String(globalThis.__mainTicks)"), Ok("2"))
}

///|
test "real Stretchly miniBreak.html markup, linked CSS, classList, onclick, and setInterval countdown" {
  let mini_break_html =
    #|<!DOCTYPE html>
    #|<html>
    #|  <head>
    #|    <link rel="stylesheet" type="text/css" href="css/normalize.css">
    #|    <link rel="stylesheet" type="text/css" href="css/break.css">
    #|  </head>
    #|  <body>
    #|    <div class="breaks">
    #|      <div>
    #|        <div class="mini-break-idea" dir="auto"></div>
    #|        <progress id='progress' max="10000"></progress>
    #|        <span id='progress-time'></span>
    #|      </div>
    #|      <div>
    #|        <a id="postpone" class="tooltip top hidden">
    #|          <span data-i18next="break.postpone">Postpone</span>
    #|        </a>
    #|      </div>
    #|    </div>
    #|  </body>
    #|  <script type="module" src="./miniBreak-renderer.js"></script>
    #|</html>
  let main_js =
    #|const { BrowserWindow, ipcMain } = require('electron');
    #|let postponed = 0;
    #|ipcMain.handle('postpone', () => { postponed += 1; return postponed; });
    #|const win = new BrowserWindow({
    #|  width: 640,
    #|  height: 400,
    #|  title: 'Stretchly Mini Break',
    #|  webPreferences: { preload: 'preload.js' },
    #|});
    #|win.loadFile('miniBreak.html');
  let preload_js =
    #|const { contextBridge, ipcRenderer } = require('electron');
    #|contextBridge.exposeInMainWorld('breaks', {
    #|  postpone: () => ipcRenderer.invoke('postpone'),
    #|});
  let renderer_js =
    #|window.onload = () => {
    #|  let rem = 20;
    #|  document.querySelector('.mini-break-idea').innerHTML = '<b>Rest</b> your eyes';
    #|  const pt = document.querySelector('#progress-time');
    #|  const postpone = document.querySelector('#postpone');
    #|  postpone.classList.remove('hidden');
    #|  postpone.onclick = async () => {
    #|    const n = await window.breaks.postpone();
    #|    pt.textContent = 'Postponed #' + n;
    #|  };
    #|  pt.textContent = rem + 's';
    #|  setInterval(() => {
    #|    rem -= 1;
    #|    pt.textContent = rem + 's';
    #|  }, 1000);
    #|};
  let bundle = @assets.Bundle::new()
    .add("main.js", main_js)
    .add("preload.js", preload_js)
    .add("miniBreak.html", mini_break_html)
    .add("css/normalize.css", "body { margin: 0; }")
    .add("css/break.css", ".hidden { display: none; }")
    .add("miniBreak-renderer.js", renderer_js)

  let rt = match ElectronRuntime::boot(bundle, "main.js") {
    Ok(r) => r
    Err(e) => fail("boot failed: " + e)
  }
  assert_eq(rt.css_files().length(), 2)
  let html0 = match rt.current_html() {
    Ok(h) => h
    Err(e) => fail("current_html failed: " + e)
  }
  assert_true(html0.contains("Rest your eyes"))
  assert_true(html0.contains("20s"))
  assert_true(!html0.contains("hidden"))

  let _ = match rt.tick(2000) {
    Ok(c) => c
    Err(e) => fail("tick failed: " + e)
  }
  let html1 = match rt.current_html() {
    Ok(h) => h
    Err(e) => fail("current_html failed: " + e)
  }
  assert_true(html1.contains("18s"))

  let clicked = match rt.dispatch_click("postpone") {
    Ok(v) => v
    Err(e) => fail("click failed: " + e)
  }
  assert_true(clicked)
  let html2 = match rt.current_html() {
    Ok(h) => h
    Err(e) => fail("current_html failed: " + e)
  }
  assert_true(html2.contains("Postponed #1"))
}

///|
test "unmodified Stretchly v1.22.1 miniBreak ESM bundle runs end-to-end" {
  let bundle = @assets.stretchly_real_bundle()
  let rt = match ElectronRuntime::boot(bundle, "emoon-stretchly-main.js") {
    Ok(r) => r
    Err(e) => fail("stretchly_real_bundle boot failed: " + e)
  }
  assert_eq(rt.css_files().length(), 4)
  assert_eq(rt.pending_timer_count(), 1)
  let html0 = match rt.current_html() {
    Ok(h) => h
    Err(e) => fail("current_html failed: " + e)
  }
  assert_true(html0.contains("class=\"linux 478484\""))
  assert_true(html0.contains("dir=\"ltr\""))
  assert_true(html0.contains("Look away from the screen"))
  assert_true(html0.contains("Postpone this break"))
  assert_true(html0.contains("CmdOrCtrl+X"))

  // Advance real setInterval(..., 100) by 2000ms
  let fired = match rt.tick(2000) {
    Ok(n) => n
    Err(e) => fail("tick(2000) failed: " + e)
  }
  assert_true(fired >= 20)
  let html1 = match rt.current_html() {
    Ok(h) => h
    Err(e) => fail("current_html after tick failed: " + e)
  }
  assert_true(html1.contains("18 seconds left"))
  assert_true(html1.contains("value=\"9000\""))
  assert_true(html1.contains("<a id=\"postpone\" class=\"tooltip top\">"))

  // Click #postpone (handled by Stretchly's unmodified runOnce + contextBridge)
  let clicked = match rt.dispatch_click("postpone") {
    Ok(v) => v
    Err(e) => fail("click postpone failed: " + e)
  }
  assert_true(clicked)
}

///|
test "Gitify v8.3.0 window.gitify contextBridge + IPC contract runs end-to-end" {
  let bundle = @assets.gitify_compat_bundle()
  let rt = match ElectronRuntime::boot(bundle, "emoon-gitify-main.js") {
    Ok(r) => r
    Err(e) => fail("gitify_compat_bundle boot failed: " + e)
  }
  assert_eq(rt.window_title(), "Gitify (3 unread)")
  assert_eq(rt.css_files().length(), 1)
  let html0 = match rt.current_html() {
    Ok(h) => h
    Err(e) => fail("current_html failed: " + e)
  }
  assert_true(html0.contains("Gitify v8.3.0 | linux=true | safeStorage=ok"))
  assert_true(html0.contains("PR #4 merged: unmodified Stretchly ESM bundle"))
  assert_true(html0.contains("3 unread"))
  assert_eq(
    rt.eval_page("String(window.gitify.platform.isLinux())"),
    Ok("true"),
  )
  assert_eq(
    rt.eval_page("String(Object.isFrozen(window.gitify))"),
    Ok("true"),
  )

  // Click #notif-0 -> markAsRead + openExternalLink + updateTitle
  let clicked = match rt.dispatch_click("notif-0") {
    Ok(v) => v
    Err(e) => fail("click notif-0 failed: " + e)
  }
  assert_true(clicked)
  assert_eq(rt.window_title(), "Gitify (2 unread)")
  let html1 = match rt.current_html() {
    Ok(h) => h
    Err(e) => fail("current_html after click failed: " + e)
  }
  assert_true(html1.contains("2 unread"))
  assert_true(html1.contains("notif-read"))
}

///|
test "real upstream Gitify v8.3.0 ESM main+preload+shared bundle runs end-to-end" {
  let bundle = @assets.gitify_real_bundle()
  let rt = match ElectronRuntime::boot(bundle, "emoon-gitify-real-main.mjs") {
    Ok(r) => r
    Err(e) => fail("gitify_real_bundle boot failed: " + e)
  }
  assert_eq(rt.window_size(), (500.0, 400.0))
  assert_eq(rt.window_title(), "Gitify (3 unread)")
  assert_eq(rt.css_files().length(), 1)
  let html0 = match rt.current_html() {
    Ok(h) => h
    Err(e) => fail("current_html failed: " + e)
  }
  assert_true(
    html0.contains("Gitify v8.3.0 | linux=true | safeStorage=ok | zoom=1"),
  )
  assert_true(html0.contains("native safeStorage key rotation support"))
  assert_true(html0.contains("3 unread"))
  assert_eq(
    rt.eval_page("String(window.gitify.platform.isLinux())"),
    Ok("true"),
  )
  assert_eq(
    rt.eval_page("String(window.gitify.zoom.getLevel())"),
    Ok("1"),
  )
  assert_eq(
    rt.eval_page("String(Object.isFrozen(window.gitify))"),
    Ok("true"),
  )

  // Click #notif-0 -> real EVENTS.OPEN_EXTERNAL (shell.openExternal) + markAsRead + tray.updateTitle
  let clicked = match rt.dispatch_click("notif-0") {
    Ok(v) => v
    Err(e) => fail("click notif-0 failed: " + e)
  }
  assert_true(clicked)
  assert_eq(rt.window_title(), "Gitify (2 unread)")
  let html1 = match rt.current_html() {
    Ok(h) => h
    Err(e) => fail("current_html after click failed: " + e)
  }
  assert_true(html1.contains("2 unread"))
  assert_true(html1.contains("notif-read"))
}
