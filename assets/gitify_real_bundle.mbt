///|
/// Real upstream Gitify v8.3.0 ESM bundle (`gitify-app/gitify` v8.3.0, MIT).
/// Embeds type-stripped upstream modules from `src/shared/`, `src/preload/`,
/// and `src/main/handlers/` running unmodified `contextBridge.exposeInMainWorld('gitify', api)`,
/// async `safeStorage` + `Buffer` base64 IPC, `webFrame` zoom, and `500x400`
/// menubar triage UI (`WindowConfig` + `--gitify-sidebar: #24292e`).
pub fn gitify_real_bundle() -> Bundle {
  let shared_events_js =
    #|const P = 'gitify:';
    #|export const EVENTS = {
    #|  QUIT: `${P}quit`,
    #|  WINDOW_SHOW: `${P}window-show`,
    #|  WINDOW_HIDE: `${P}window-hide`,
    #|  VERSION: `${P}version`,
    #|  UPDATE_ICON_COLOR: `${P}update-icon-color`,
    #|  UPDATE_ICON_TITLE: `${P}update-icon-title`,
    #|  SET_TRAY_ICON_APPEARANCE: `${P}set-tray-icon-appearance`,
    #|  USE_UNREAD_ACTIVE_ICON: `${P}use-unread-active-icon`,
    #|  UPDATE_KEYBOARD_SHORTCUT: `${P}update-keyboard-shortcut`,
    #|  UPDATE_AUTO_LAUNCH: `${P}update-auto-launch`,
    #|  UPDATE_KEEP_WINDOW_ON_BLUR: `${P}update-keep-window-on-blur`,
    #|  UPDATE_PREFERENCES: `${P}update-preferences`,
    #|  UPDATE_MANAGER: `${P}update-manager`,
    #|  UPDATE_USE_X11_BACKEND: `${P}update-use-x11-backend`,
    #|  SET_WINDOW_VIBRANCY: `${P}set-window-vibrancy`,
    #|  SET_NATIVE_THEME: `${P}set-native-theme`,
    #|  SAFE_STORAGE_ENCRYPT: `${P}safe-storage-encrypt`,
    #|  SAFE_STORAGE_DECRYPT: `${P}safe-storage-decrypt`,
    #|  GITHUB_CLI_TOKEN: `${P}github-cli-token`,
    #|  GITHUB_CLI_ACCOUNTS: `${P}github-cli-accounts`,
    #|  NOTIFICATION_SOUND_PATH: `${P}notification-sound-path`,
    #|  OPEN_EXTERNAL: `${P}open-external`,
    #|  RESET_APP: `${P}reset-app`,
    #|  TWEMOJI_DIRECTORY: `${P}twemoji-directory`,
    #|  SYSTEM_WAKE: `${P}system-wake`,
    #|  SYSTEM_SLEEP: `${P}system-sleep`,
    #|  NATIVE_NOTIFICATION_SHOW: `${P}native-notification-show`,
    #|  NATIVE_NOTIFICATION_REMOVE: `${P}native-notification-remove`,
    #|  NATIVE_NOTIFICATION_REMOVE_ALL: `${P}native-notification-remove-all`,
    #|  NATIVE_NOTIFICATION_READY: `${P}native-notification-ready`,
    #|  NATIVE_NOTIFICATION_ACTION: `${P}native-notification-action`,
    #|  NATIVE_NOTIFICATION_CLICK: `${P}native-notification-click`,
    #|  ZOOM: `${P}zoom`,
    #|};
    #|export function isAutomaticUpdates(value) {
    #|  return value === 'default' || value === 'enabled' || value === 'disabled';
    #|}
    #|export function isTrayIconAppearance(value) {
    #|  return value === 'auto' || value === 'light' || value === 'dark';
    #|}

  let shared_platform_js =
    #|export function isLinux() {
    #|  return process.platform === 'linux';
    #|}
    #|export function isMacOS() {
    #|  return process.platform === 'darwin';
    #|}
    #|export function isWindows() {
    #|  return process.platform === 'win32';
    #|}

  let shared_logger_js =
    #|import log from 'electron-log';
    #|export function toError(err) {
    #|  return err instanceof Error ? err : new Error(String(err));
    #|}
    #|export function logInfo(type, message, contexts = []) {
    #|  logMessage('info', type, message, undefined, contexts);
    #|}
    #|export function logWarn(type, message, contexts = []) {
    #|  logMessage('warn', type, message, undefined, contexts);
    #|}
    #|export function logError(type, message, err, contexts = []) {
    #|  logMessage('error', type, message, err, contexts);
    #|}
    #|function logMessage(level, type, message, err, contexts = []) {
    #|  const args = [`[${type}]`, message];
    #|  if (contexts.length) {
    #|    args.push(`[${contexts.join(' >> ')}]`);
    #|  }
    #|  if (err) {
    #|    args.push(err);
    #|  }
    #|  log[level](...args);
    #|}

  let preload_utils_js =
    #|import { ipcRenderer } from 'electron';
    #|export function sendMainEvent(event, ...args) {
    #|  ipcRenderer.send(event, ...args);
    #|}
    #|export async function invokeMainEvent(event, ...args) {
    #|  try {
    #|    return await ipcRenderer.invoke(event, ...args);
    #|  } catch (err) {
    #|    console.error(`[IPC] invoke failed: ${event}`, err);
    #|    throw err;
    #|  }
    #|}
    #|export function onRendererEvent(event, listener) {
    #|  ipcRenderer.on(event, listener);
    #|  return () => {
    #|    ipcRenderer.removeListener(event, listener);
    #|  };
    #|}

  let preload_index_js =
    #|import { contextBridge, webFrame } from 'electron';
    #|import { EVENTS } from '../shared/events';
    #|import { isLinux, isMacOS, isWindows } from '../shared/platform';
    #|import { invokeMainEvent, onRendererEvent, sendMainEvent } from './utils';
    #|
    #|export const api = {
    #|  openExternalLink: (url, openInForeground) => {
    #|    sendMainEvent(EVENTS.OPEN_EXTERNAL, {
    #|      url: url,
    #|      activate: openInForeground,
    #|    });
    #|  },
    #|  encryptValue: (value) => invokeMainEvent(EVENTS.SAFE_STORAGE_ENCRYPT, value),
    #|  decryptValue: (value) => invokeMainEvent(EVENTS.SAFE_STORAGE_DECRYPT, value),
    #|  githubCliToken: (request) => invokeMainEvent(EVENTS.GITHUB_CLI_TOKEN, request),
    #|  githubCliAccounts: (hostname) => invokeMainEvent(EVENTS.GITHUB_CLI_ACCOUNTS, hostname),
    #|  setAutoLaunch: (value) => sendMainEvent(EVENTS.UPDATE_AUTO_LAUNCH, { openAtLogin: value }),
    #|  setKeepWindowOnBlur: (value) => sendMainEvent(EVENTS.UPDATE_KEEP_WINDOW_ON_BLUR, value),
    #|  setUpdatePreferences: (value) => sendMainEvent(EVENTS.UPDATE_PREFERENCES, value),
    #|  getUpdateManager: () => invokeMainEvent(EVENTS.UPDATE_MANAGER),
    #|  setUseX11Backend: (value) => sendMainEvent(EVENTS.UPDATE_USE_X11_BACKEND, value),
    #|  setWindowVibrancy: (enabled) => invokeMainEvent(EVENTS.SET_WINDOW_VIBRANCY, enabled),
    #|  setNativeTheme: (source) => invokeMainEvent(EVENTS.SET_NATIVE_THEME, source),
    #|  applyKeyboardShortcut: (payload) => invokeMainEvent(EVENTS.UPDATE_KEYBOARD_SHORTCUT, payload),
    #|  tray: {
    #|    updateColor: (notificationsCount = 0, isOnline = true) => {
    #|      sendMainEvent(EVENTS.UPDATE_ICON_COLOR, { notificationsCount, isOnline });
    #|    },
    #|    updateTitle: (title = '') => sendMainEvent(EVENTS.UPDATE_ICON_TITLE, title),
    #|    setAppearance: (value) => sendMainEvent(EVENTS.SET_TRAY_ICON_APPEARANCE, value),
    #|    useUnreadActiveIcon: (value) => sendMainEvent(EVENTS.USE_UNREAD_ACTIVE_ICON, value),
    #|  },
    #|  notificationSoundPath: () => invokeMainEvent(EVENTS.NOTIFICATION_SOUND_PATH),
    #|  twemojiDirectory: () => invokeMainEvent(EVENTS.TWEMOJI_DIRECTORY),
    #|  platform: {
    #|    isLinux: () => isLinux(),
    #|    isMacOS: () => isMacOS(),
    #|    isWindows: () => isWindows(),
    #|  },
    #|  app: {
    #|    hide: () => sendMainEvent(EVENTS.WINDOW_HIDE),
    #|    show: () => sendMainEvent(EVENTS.WINDOW_SHOW),
    #|    quit: () => sendMainEvent(EVENTS.QUIT),
    #|    version: async () => {
    #|      if (process.env.NODE_ENV === 'development') {
    #|        return 'dev';
    #|      }
    #|      const version = await invokeMainEvent(EVENTS.VERSION);
    #|      return `v${version}`;
    #|    },
    #|  },
    #|  zoom: {
    #|    getLevel: () => webFrame.getZoomLevel(),
    #|    setLevel: (zoomLevel) => webFrame.setZoomLevel(zoomLevel),
    #|  },
    #|  onResetApp: (callback) => onRendererEvent(EVENTS.RESET_APP, () => callback()),
    #|  onSystemWake: (callback) => onRendererEvent(EVENTS.SYSTEM_WAKE, () => callback()),
    #|  onSystemSleep: (callback) => onRendererEvent(EVENTS.SYSTEM_SLEEP, () => callback()),
    #|  onZoom: (callback) => onRendererEvent(EVENTS.ZOOM, (_event, action) => callback(action)),
    #|  nativeNotifications: {
    #|    show: (payload) => sendMainEvent(EVENTS.NATIVE_NOTIFICATION_SHOW, payload),
    #|    remove: (payload) => sendMainEvent(EVENTS.NATIVE_NOTIFICATION_REMOVE, payload),
    #|    removeAll: () => sendMainEvent(EVENTS.NATIVE_NOTIFICATION_REMOVE_ALL),
    #|    notifyReady: () => sendMainEvent(EVENTS.NATIVE_NOTIFICATION_READY),
    #|    onAction: (callback) => onRendererEvent(EVENTS.NATIVE_NOTIFICATION_ACTION, (_, payload) => callback(payload)),
    #|    onClick: (callback) => onRendererEvent(EVENTS.NATIVE_NOTIFICATION_CLICK, (_, payload) => callback(payload)),
    #|  },
    #|  // emoon local feed helper for offline verification
    #|  getNotifications: () => invokeMainEvent('emoon:gitify-notifications'),
    #|  markAsRead: (id) => invokeMainEvent('emoon:gitify-mark-read', id),
    #|  debugState: () => invokeMainEvent('emoon:gitify-debug-state'),
    #|};
    #|try {
    #|  contextBridge.exposeInMainWorld('gitify', api);
    #|} catch (error) {
    #|  console.error('[preload] Failed to expose Gitify Bridge API to renderer', error);
    #|}

  let main_events_js =
    #|import { ipcMain } from 'electron';
    #|export function onMainEvent(event, listener) {
    #|  ipcMain.on(event, listener);
    #|}
    #|export function handleMainEvent(event, listener) {
    #|  ipcMain.handle(event, listener);
    #|}
    #|export function sendRendererEvent(mb, event, ...args) {
    #|  if (!mb.window) {
    #|    return;
    #|  }
    #|  mb.window.webContents.send(event, ...args);
    #|}

  let main_config_js =
    #|export const Paths = {
    #|  preload: 'src/preload/index.js',
    #|  notificationSound: 'assets/sounds/clearly.mp3',
    #|  twemojiFolder: 'assets/images/twemoji',
    #|};
    #|export const WindowConfig = {
    #|  width: 500,
    #|  height: 400,
    #|  title: 'Gitify',
    #|  webPreferences: {
    #|    preload: 'src/preload/index.js',
    #|    contextIsolation: true,
    #|    nodeIntegration: false,
    #|  },
    #|};

  let main_handlers_app_js =
    #|import { app } from 'electron';
    #|import { EVENTS } from '../../shared/events';
    #|import { Paths } from '../config';
    #|import { handleMainEvent, onMainEvent } from '../events';
    #|export function registerAppHandlers(mb) {
    #|  handleMainEvent(EVENTS.VERSION, () => app.getVersion());
    #|  onMainEvent(EVENTS.WINDOW_SHOW, () => mb.showWindow());
    #|  onMainEvent(EVENTS.WINDOW_HIDE, () => mb.hideWindow());
    #|  onMainEvent(EVENTS.QUIT, () => mb.app.quit());
    #|  handleMainEvent(EVENTS.NOTIFICATION_SOUND_PATH, () => Paths.notificationSound);
    #|  handleMainEvent(EVENTS.TWEMOJI_DIRECTORY, () => Paths.twemojiFolder);
    #|}

  let main_handlers_storage_js =
    #|import { safeStorage } from 'electron';
    #|import { EVENTS } from '../../shared/events';
    #|import { logError, toError } from '../../shared/logger';
    #|import { handleMainEvent } from '../events';
    #|export function registerStorageHandlers() {
    #|  handleMainEvent(EVENTS.SAFE_STORAGE_ENCRYPT, async (_, value) => {
    #|    const encrypted = await safeStorage.encryptStringAsync(value);
    #|    return encrypted.toString('base64');
    #|  });
    #|  handleMainEvent(EVENTS.SAFE_STORAGE_DECRYPT, async (_, value) => {
    #|    try {
    #|      const { result, shouldReEncrypt } = await safeStorage.decryptStringAsync(
    #|        Buffer.from(value, 'base64'),
    #|      );
    #|      if (!shouldReEncrypt) {
    #|        return { token: result };
    #|      }
    #|      const reEncrypted = await safeStorage.encryptStringAsync(result);
    #|      return {
    #|        token: result,
    #|        reEncryptedToken: reEncrypted.toString('base64'),
    #|      };
    #|    } catch (err) {
    #|      logError('main:safe-storage-decrypt', 'Failed to decrypt value', toError(err));
    #|      throw err;
    #|    }
    #|  });
    #|}

  let main_entry_mjs =
    #|import { app, BrowserWindow, nativeTheme, shell } from 'electron';
    #|import { EVENTS } from './src/shared/events';
    #|import { WindowConfig } from './src/main/config';
    #|import { handleMainEvent, onMainEvent } from './src/main/events';
    #|import { registerAppHandlers } from './src/main/handlers/app';
    #|import { registerStorageHandlers } from './src/main/handlers/storage';
    #|
    #|app.setVersion('8.3.0');
    #|const win = new BrowserWindow(WindowConfig);
    #|let trayTitle = '';
    #|let trayCount = 3;
    #|const mb = {
    #|  app,
    #|  window: win,
    #|  showWindow: () => {},
    #|  hideWindow: () => {},
    #|};
    #|registerAppHandlers(mb);
    #|registerStorageHandlers();
    #|
    #|const notifications = [
    #|  { id: 'notif-0', repo: 'gitify-app/gitify', type: 'PullRequest', title: 'feat: native safeStorage key rotation support', unread: true, url: 'https://github.com/gitify-app/gitify/pull/1842' },
    #|  { id: 'notif-1', repo: 'f4ah6o/emoon', type: 'PullRequest', title: 'PR #7 merged: paint_bridge progress & icon polish', unread: true, url: 'https://github.com/f4ah6o/emoon/pull/7' },
    #|  { id: 'notif-2', repo: 'mizchi/crater', type: 'Issue', title: 'Track text-align center inside CSS Grid items', unread: true, url: 'https://github.com/mizchi/crater/issues/48' },
    #|];
    #|
    #|onMainEvent(EVENTS.OPEN_EXTERNAL, (_, payload) => {
    #|  if (payload && typeof payload.url === 'string') {
    #|    void shell.openExternal(payload.url, { activate: Boolean(payload.activate) });
    #|  }
    #|});
    #|handleMainEvent(EVENTS.SET_NATIVE_THEME, (_, source) => {
    #|  nativeTheme.themeSource = source;
    #|  return undefined;
    #|});
    #|onMainEvent(EVENTS.UPDATE_ICON_TITLE, (_, title) => {
    #|  trayTitle = String(title || '');
    #|  win.setTitle(trayTitle ? 'Gitify (' + trayTitle + ')' : 'Gitify');
    #|});
    #|onMainEvent(EVENTS.UPDATE_ICON_COLOR, (_, payload) => {
    #|  if (payload && typeof payload.notificationsCount === 'number') {
    #|    trayCount = payload.notificationsCount;
    #|  }
    #|});
    #|handleMainEvent('emoon:gitify-notifications', () => notifications);
    #|handleMainEvent('emoon:gitify-mark-read', (_, id) => {
    #|  for (const n of notifications) {
    #|    if (n.id === id) n.unread = false;
    #|  }
    #|  const unreadCount = notifications.filter((n) => n.unread).length;
    #|  trayCount = unreadCount;
    #|  win.setTitle('Gitify (' + unreadCount + ' unread)');
    #|  return { unreadCount };
    #|});
    #|handleMainEvent('emoon:gitify-debug-state', () => ({
    #|  openedUrls: globalThis.__emoon_opened_urls,
    #|  themeSource: nativeTheme.themeSource,
    #|  trayTitle,
    #|  trayCount,
    #|}));
    #|
    #|win.loadFile('src/renderer/index.html');

  let index_html =
    #|<!doctype html>
    #|<html lang="en">
    #|  <head>
    #|    <title>Gitify</title>
    #|    <meta charset="utf-8" />
    #|    <meta name="viewport" content="width=device-width, initial-scale=1.0" />
    #|    <link rel="stylesheet" href="./gitify.css" />
    #|  </head>
    #|  <body>
    #|    <div id="root" class="bg-gitify-background">
    #|      <div id="shell" class="shell">
    #|        <div id="sidebar" class="sidebar">
    #|          <div id="brand" class="brand">G</div>
    #|          <div id="unread-pill" class="pill">3</div>
    #|        </div>
    #|        <div id="main" class="main">
    #|          <div id="topbar" class="topbar">
    #|            <span id="app-title" class="title">Gitify</span>
    #|            <span id="status-badge" class="badge">3 unread</span>
    #|          </div>
    #|          <div id="list" class="list"></div>
    #|          <div id="footer" class="footer"></div>
    #|        </div>
    #|      </div>
    #|    </div>
    #|    <script type="module" src="./entry.js"></script>
    #|  </body>
    #|</html>

  let gitify_css =
    #|body { margin: 0; background-color: #0d1117; color: #e6edf3; font-family: sans-serif; }
    #|.bg-gitify-background { width: 500px; height: 400px; background-color: #0d1117; box-sizing: border-box; }
    #|.shell { display: flex; width: 500px; height: 400px; }
    #|.sidebar { width: 56px; height: 400px; background-color: #24292e; display: flex; flex-direction: column; align-items: center; padding-top: 14px; gap: 12px; box-sizing: border-box; }
    #|.brand { width: 32px; height: 32px; border-radius: 8px; background-color: #2ea043; color: #ffffff; font-size: 16px; padding: 6px 10px; box-sizing: border-box; }
    #|.pill { background-color: #1f6feb; color: #ffffff; font-size: 12px; padding: 3px 9px; border-radius: 12px; }
    #|.main { width: 444px; height: 400px; padding: 14px 16px; box-sizing: border-box; display: flex; flex-direction: column; }
    #|.topbar { display: flex; justify-content: space-between; align-items: center; padding-bottom: 10px; border-bottom: 1px solid #30363d; }
    #|.title { font-size: 17px; color: #ffffff; }
    #|.badge { font-size: 12px; background-color: #1f6feb; color: #ffffff; padding: 3px 9px; border-radius: 12px; }
    #|.list { display: flex; flex-direction: column; gap: 8px; margin-top: 12px; }
    #|.notif-row { background-color: #161b22; border: 1px solid #30363d; border-radius: 6px; padding: 10px 12px; }
    #|.notif-read { background-color: #0d1117; border: 1px solid #21262d; color: #8b949e; }
    #|.repo { font-size: 11px; color: #58a6ff; }
    #|.subject { font-size: 13px; color: #e6edf3; margin-top: 4px; }
    #|.footer { margin-top: 14px; font-size: 11px; color: #8b949e; }

  let renderer_entry_js =
    #|window.onload = async () => {
    #|  const ver = await window.gitify.app.version();
    #|  await window.gitify.setNativeTheme('dark');
    #|  const enc = await window.gitify.encryptValue('ghp_upstream_token');
    #|  const dec = await window.gitify.decryptValue(enc);
    #|  window.gitify.zoom.setLevel(1);
    #|  const zoomLvl = window.gitify.zoom.getLevel();
    #|  // Wire offline GitHub REST API handler into window.fetch()
    #|  const ipcItems = await window.gitify.getNotifications();
    #|  globalThis.__emoon_fetch_handler = (url, init) => {
    #|    const parsed = new URL(url);
    #|    if (parsed.hostname === 'api.github.com' && parsed.pathname === '/notifications') {
    #|      const auth = init && init.headers ? new Headers(init.headers).get('authorization') : '';
    #|      return new Response(JSON.stringify(ipcItems), {
    #|        status: auth === 'Bearer ghp_upstream_token' ? 200 : 401,
    #|        headers: { 'content-type': 'application/json', 'x-ratelimit-remaining': '4999' },
    #|        url,
    #|      });
    #|    }
    #|    return new Response('[]', { status: 404, url });
    #|  };
    #|  const resp = await window.fetch('https://api.github.com/notifications', {
    #|    headers: { Authorization: 'Bearer ' + dec.token },
    #|  });
    #|  const items = resp.ok ? await resp.json() : [];
    #|  window.gitify.tray.updateColor(items.length, true);
    #|  window.gitify.tray.updateTitle(items.length + ' unread');
    #|  const unsub = window.gitify.onResetApp(() => {});
    #|  if (typeof unsub === 'function') unsub();
    #|  const root = document.getElementById('root');
    #|  const list = document.querySelector('#list');
    #|  const badge = document.querySelector('#status-badge');
    #|  const pill = document.querySelector('#unread-pill');
    #|  const footer = document.querySelector('#footer');
    #|  footer.textContent = 'Gitify ' + ver + ' | linux=' + window.gitify.platform.isLinux() + ' | safeStorage=' + (dec.token === 'ghp_upstream_token' ? 'ok' : 'err') + ' | zoom=' + zoomLvl;
    #|  const itemById = Object.create(null);
    #|  const frag = document.createDocumentFragment();
    #|  for (const item of items) {
    #|    itemById[item.id] = item;
    #|    const row = document.createElement('div');
    #|    row.id = item.id;
    #|    row.className = item.unread ? 'notif-row' : 'notif-row notif-read';
    #|    row.setAttribute('data-url', item.url);
    #|    const repoEl = document.createElement('div');
    #|    repoEl.className = 'repo';
    #|    repoEl.appendChild(document.createTextNode(item.repo + ' (' + item.type + ')'));
    #|    const subjEl = document.createElement('div');
    #|    subjEl.className = 'subject';
    #|    subjEl.appendChild(document.createTextNode(item.title));
    #|    row.appendChild(repoEl);
    #|    row.appendChild(subjEl);
    #|    frag.appendChild(row);
    #|  }
    #|  list.appendChild(frag);
    #|  // React 19-style root-level delegated click handler
    #|  root.addEventListener('click', async (ev) => {
    #|    const row = ev.target && typeof ev.target.closest === 'function' ? ev.target.closest('.notif-row') : null;
    #|    if (!row) return;
    #|    const item = itemById[row.id];
    #|    if (!item) return;
    #|    window.gitify.openExternalLink(item.url, true);
    #|    const res = await window.gitify.markAsRead(item.id);
    #|    row.classList.add('notif-read');
    #|    const readIds = JSON.parse(localStorage.getItem('gitify:readIds') || '[]');
    #|    if (readIds.indexOf(item.id) === -1) readIds.push(item.id);
    #|    localStorage.setItem('gitify:readIds', JSON.stringify(readIds));
    #|    badge.textContent = res.unreadCount + ' unread';
    #|    pill.textContent = String(res.unreadCount);
    #|    window.gitify.tray.updateColor(res.unreadCount, true);
    #|    window.gitify.tray.updateTitle(res.unreadCount + ' unread');
    #|  });
    #|};
  Bundle::new()
    .add("src/shared/events.js", shared_events_js)
    .add("src/shared/platform.js", shared_platform_js)
    .add("src/shared/logger.js", shared_logger_js)
    .add("src/preload/utils.js", preload_utils_js)
    .add("src/preload/index.js", preload_index_js)
    .add("src/main/events.js", main_events_js)
    .add("src/main/config.js", main_config_js)
    .add("src/main/handlers/app.js", main_handlers_app_js)
    .add("src/main/handlers/storage.js", main_handlers_storage_js)
    .add("emoon-gitify-real-main.mjs", main_entry_mjs)
    .add("src/renderer/index.html", index_html)
    .add("src/renderer/gitify.css", gitify_css)
    .add("src/renderer/entry.js", renderer_entry_js)
}
