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
