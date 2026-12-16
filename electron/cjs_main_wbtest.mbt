///|
test "CommonJS main supports fs/path/os/relative require, BrowserWindow.loadURL, Menu/Tray, and nodeIntegration" {
  let main_js =
    #|const { app, BrowserWindow, Menu, Tray } = require('electron');
    #|const path = require('path');
    #|const os = require('os');
    #|const fs = require('fs');
    #|const pkg = require('./package.json');
    #|const helper = require('./helper');
    #|app.on('ready', () => {
    #|  const win = new BrowserWindow({
    #|    width: 800,
    #|    height: 500,
    #|    title: helper.banner(pkg.productName) + ' (' + os.platform() + ')',
    #|    webPreferences: { nodeIntegration: true },
    #|  });
    #|  Menu.setApplicationMenu(Menu.buildFromTemplate([{ label: 'File' }]));
    #|  const tray = new Tray(path.join('app', 'icon.png'));
    #|  tray.setToolTip(pkg.productName);
    #|  const _exists = fs.existsSync('/nonexistent-emoon-test');
    #|  win.loadURL('file:///index.html');
    #|});
  let index_html =
    #|<!doctype html><html><body>
    #|  <div id="out">pending</div>
    #|  <script src="renderer.js"></script>
    #|</body></html>
  let renderer_js =
    #|const showdown = require('showdown');
    #|const conv = new showdown.Converter();
    #|const el = document.getElementById('out');
    #|el.textContent = conv.makeHtml('hello-cjs');
  let b = @assets.Bundle::new()
    .add(
      "package.json",
      "{\"name\":\"cjs-test\",\"productName\":\"CJS Markdown App\",\"main\":\"main.js\"}",
    )
    .add(
      "helper.js",
      "exports.banner = function(name) { return 'Hello ' + name; };",
    )
    .add("main.js", main_js)
    .add("index.html", index_html)
    .add("renderer.js", renderer_js)
  match ElectronRuntime::boot(b, "main.js") {
    Ok(rt) => {
      assert_eq(rt.window_title(), "Hello CJS Markdown App (linux)")
      match rt.current_html() {
        Ok(html) => assert_true(html.contains("hello-cjs"))
        Err(e) => fail("current_html failed: " + e)
      }
    }
    Err(e) => fail("boot failed: " + e)
  }
}

///|
test "inline script, CSS @import, SVG getTotalLength, initCustomEvent, and virtual rAF clock" {
  let main_js =
    #|const { app, BrowserWindow, screen, powerSaveBlocker } = require('electron');
    #|powerSaveBlocker.start('prevent-app-suspension');
    #|const disp = screen.getPrimaryDisplay().bounds;
    #|app.on('ready', () => {
    #|  const win = new BrowserWindow({
    #|    width: disp.width > 0 ? 350 : 300,
    #|    height: 450,
    #|    title: 'Svelte Timer',
    #|    webPreferences: { nodeIntegration: true },
    #|  });
    #|  win.loadFile('public/index.html');
    #|});
  let index_html =
    #|<!doctype html><html><head>
    #|  <link rel="stylesheet" href="./styles/main.css" />
    #|</head><body>
    #|  <script>require('./build/bundle.js');</script>
    #|</body></html>
  let bundle_js =
    #|const ev = document.createEvent('CustomEvent');
    #|ev.initCustomEvent('ping', false, false, { ok: true });
    #|const c = document.createElementNS('http://www.w3.org/2000/svg', 'circle');
    #|c.setAttribute('r', '10');
    #|const len = Math.round(c.getTotalLength());
    #|const el = document.createElement('div');
    #|el.id = 'status';
    #|el.textContent = 'len=' + len + ',ev=' + ev.type;
    #|document.body.appendChild(el);
    #|requestAnimationFrame((t) => { el.textContent += ',raf=' + Math.round(t); });
  let b = @assets.Bundle::new()
    .add("index.js", main_js)
    .add("public/index.html", index_html)
    .add("public/styles/main.css", "@import \"./vars.css\";\nbody { color: var(--fg); }")
    .add("public/styles/vars.css", ":root { --fg: #112233; }")
    .add("public/build/bundle.js", bundle_js)
  match ElectronRuntime::boot(b, "index.js") {
    Ok(rt) => {
      assert_eq(rt.css_files().length(), 2)
      let _ = rt.tick(32)
      match rt.current_html() {
        Ok(html) => {
          assert_true(html.contains("len=63"))
          assert_true(html.contains("ev=ping"))
          assert_true(html.contains("raf=16"))
        }
        Err(e) => fail("current_html failed: " + e)
      }
    }
    Err(e) => fail("boot failed: " + e)
  }
}
