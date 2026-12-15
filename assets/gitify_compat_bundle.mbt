///|
/// Gitify v8.3.0 compatibility bundle implementing the `window.gitify`
/// preload `contextBridge` contract (`src/preload/index.ts` & `src/shared/events.ts`)
/// and a dark-theme GitHub notification triage screen based on `src/renderer/index.html`.
pub fn gitify_compat_bundle() -> Bundle {
  let main_js =
    #|const { app, BrowserWindow, ipcMain } = require('electron');
    #|let openedUrls = [];
    #|let keepOnBlur = false;
    #|const notifications = [
    #|  { id: 'notif-0', repo: 'f4ah6o/emoon', title: 'PR #4 merged: unmodified Stretchly ESM bundle', unread: true, url: 'https://github.com/f4ah6o/emoon/pull/4' },
    #|  { id: 'notif-1', repo: 'mizchi/crater', title: 'CSS grid layout alignment discussion', unread: true, url: 'https://github.com/mizchi/crater/issues/12' },
    #|  { id: 'notif-2', repo: 'gpui-mbt/gpui.mbt', title: 'macOS & Linux native text prebuild patch', unread: true, url: 'https://github.com/gpui-mbt/gpui.mbt' },
    #|];
    #|ipcMain.handle('gitify:version', () => '8.3.0');
    #|ipcMain.handle('gitify:safe-storage-encrypt', (_ev, plain) => 'enc:' + String(plain));
    #|ipcMain.handle('gitify:safe-storage-decrypt', (_ev, cipher) => ({
    #|  value: String(cipher).replace(/^enc:/, ''),
    #|  migrated: null,
    #|}));
    #|ipcMain.handle('gitify:get-notifications', () => notifications);
    #|ipcMain.handle('gitify:mark-read', (_ev, id) => {
    #|  for (const n of notifications) {
    #|    if (n.id === id) n.unread = false;
    #|  }
    #|  const unreadCount = notifications.filter(n => n.unread).length;
    #|  win.setTitle('Gitify (' + unreadCount + ' unread)');
    #|  return { unreadCount };
    #|});
    #|ipcMain.on('gitify:open-external', (_ev, payload) => {
    #|  if (payload && payload.url) openedUrls.push(payload.url);
    #|});
    #|ipcMain.on('gitify:update-title', (_ev, title) => {
    #|  win.setTitle(String(title));
    #|});
    #|ipcMain.on('gitify:update-keep-window-on-blur', (_ev, val) => {
    #|  keepOnBlur = Boolean(val);
    #|});
    #|ipcMain.handle('gitify:debug-state', () => ({ openedUrls, keepOnBlur }));
    #|const win = new BrowserWindow({
    #|  width: 520,
    #|  height: 440,
    #|  title: 'Gitify (3 unread)',
    #|  webPreferences: {
    #|    preload: 'emoon-gitify-preload.js',
    #|    contextIsolation: true,
    #|  },
    #|});
    #|win.loadFile('gitify-index.html');
  let preload_js =
    #|const { contextBridge, ipcRenderer } = require('electron');
    #|contextBridge.exposeInMainWorld('gitify', {
    #|  version: () => ipcRenderer.invoke('gitify:version'),
    #|  platform: {
    #|    isLinux: () => true,
    #|    isMacOS: () => false,
    #|    isWindows: () => false,
    #|  },
    #|  encryptValue: (value) => ipcRenderer.invoke('gitify:safe-storage-encrypt', value),
    #|  decryptValue: (value) => ipcRenderer.invoke('gitify:safe-storage-decrypt', value),
    #|  openExternalLink: (url, activate) => ipcRenderer.send('gitify:open-external', { url, activate: Boolean(activate) }),
    #|  updateTitle: (title) => ipcRenderer.send('gitify:update-title', title),
    #|  setKeepWindowOnBlur: (v) => ipcRenderer.send('gitify:update-keep-window-on-blur', Boolean(v)),
    #|  getNotifications: () => ipcRenderer.invoke('gitify:get-notifications'),
    #|  markAsRead: (id) => ipcRenderer.invoke('gitify:mark-read', id),
    #|  debugState: () => ipcRenderer.invoke('gitify:debug-state'),
    #|  onResetViews: (cb) => ipcRenderer.on('gitify:reset-views', () => cb()),
    #|});
  let index_html =
    #|<!doctype html>
    #|<html lang="en">
    #|  <head>
    #|    <title>Gitify</title>
    #|    <meta charset="utf-8" />
    #|    <link rel="stylesheet" href="gitify.css" />
    #|  </head>
    #|  <body>
    #|    <div id="root" class="bg-gitify-background">
    #|      <div id="header" class="header">
    #|        <span id="app-title" class="title">Gitify</span>
    #|        <span id="unread-badge" class="badge">3 unread</span>
    #|      </div>
    #|      <div id="list" class="list"></div>
    #|      <div id="footer" class="footer"></div>
    #|    </div>
    #|  </body>
    #|  <script type="module" src="./gitify-renderer.js"></script>
    #|</html>
  let css =
    #|body { margin: 0; background-color: #0d1117; color: #e6edf3; font-family: sans-serif; }
    #|.bg-gitify-background { width: 520px; min-height: 440px; background-color: #0d1117; padding: 16px; box-sizing: border-box; }
    #|.header { display: flex; justify-content: space-between; align-items: center; padding-bottom: 12px; border-bottom: 1px solid #30363d; }
    #|.title { font-size: 18px; color: #ffffff; }
    #|.badge { font-size: 13px; background-color: #1f6feb; color: #ffffff; padding: 4px 10px; border-radius: 12px; }
    #|.list { display: flex; flex-direction: column; gap: 10px; margin-top: 14px; }
    #|.notif-row { background-color: #161b22; border: 1px solid #30363d; border-radius: 6px; padding: 12px; }
    #|.notif-read { background-color: #0d1117; border: 1px solid #21262d; color: #8b949e; }
    #|.repo { font-size: 12px; color: #58a6ff; }
    #|.subject { font-size: 14px; color: #e6edf3; margin-top: 4px; }
    #|.footer { margin-top: 16px; font-size: 12px; color: #8b949e; }
  let renderer_js =
    #|window.onload = async () => {
    #|  const ver = await window.gitify.version();
    #|  const enc = await window.gitify.encryptValue('ghp_demo_token');
    #|  const dec = await window.gitify.decryptValue(enc);
    #|  const items = await window.gitify.getNotifications();
    #|  const list = document.querySelector('#list');
    #|  const badge = document.querySelector('#unread-badge');
    #|  const footer = document.querySelector('#footer');
    #|  footer.textContent = 'Gitify v' + ver + ' | linux=' + window.gitify.platform.isLinux() + ' | safeStorage=' + (dec.value === 'ghp_demo_token' ? 'ok' : 'err');
    #|  for (const item of items) {
    #|    const row = document.createElement('div');
    #|    row.id = item.id;
    #|    row.setAttribute('class', item.unread ? 'notif-row' : 'notif-row notif-read');
    #|    const repoEl = document.createElement('div');
    #|    repoEl.setAttribute('class', 'repo');
    #|    repoEl.textContent = item.repo;
    #|    const subjEl = document.createElement('div');
    #|    subjEl.setAttribute('class', 'subject');
    #|    subjEl.textContent = item.title;
    #|    row.appendChild(repoEl);
    #|    row.appendChild(subjEl);
    #|    row.onclick = async () => {
    #|      window.gitify.openExternalLink(item.url, true);
    #|      const res = await window.gitify.markAsRead(item.id);
    #|      row.classList.add('notif-read');
    #|      badge.textContent = res.unreadCount + ' unread';
    #|    };
    #|    list.appendChild(row);
    #|  }
    #|};
  Bundle::new()
    .add("emoon-gitify-main.js", main_js)
    .add("emoon-gitify-preload.js", preload_js)
    .add("gitify-index.html", index_html)
    .add("gitify.css", css)
    .add("gitify-renderer.js", renderer_js)
}
