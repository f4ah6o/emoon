///|
/// Built-in Stretchly-inspired Electron PoC bundle embedded directly into
/// single-binary executables (zero external files, zero text input required).
pub fn stretchly_demo_bundle() -> Bundle {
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

  Bundle::new()
  .add("main.js", main_js)
  .add("preload.js", preload_js)
  .add("index.html", "<!doctype html><html><body></body></html>")
  .add("renderer.js", renderer_js)
}
