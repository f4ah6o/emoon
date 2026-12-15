///|
/// Main-process virtual `electron` module factory & ESM/CJS loader hook source.
///
/// Satisfies Spec Section 2.2 ("Main の require と ESM import の双方で electron を解決する")
/// and Section 4 ("未対応 API はモジュール名とスタックを添えて明示的に失敗させる。秘密値は記録しない").
pub fn electron_virtual_module_js() -> String {
  let s =
    #|import { EventEmitter } from 'node:events';
    #|import { homedir, tmpdir } from 'node:os';
    #|import { join } from 'node:path';
    #|
    #|function makeUnimplementedProxy(modName, base = {}) {
    #|  return new Proxy(base, {
    #|    get(target, prop, receiver) {
    #|      if (prop in target) return Reflect.get(target, prop, receiver);
    #|      if (typeof prop === 'symbol' || prop === 'then' || prop === '__esModule') return undefined;
    #|      return function unimplementedElectronApi() {
    #|        const err = new Error(`emoon: unimplemented Electron API 'electron.${modName}.${String(prop)}'`);
    #|        err.code = 'EMOON_UNIMPLEMENTED_API';
    #|        throw err;
    #|      };
    #|    },
    #|  });
    #|}
    #|
    #|export function createElectronModule(hostBridge = {}) {
    #|  const userDataDir = hostBridge.userDataDir || join(tmpdir(), 'emoon-userdata');
    #|  const logsDir = hostBridge.logsDir || join(userDataDir, 'logs');
    #|  const appEmitter = new EventEmitter();
    #|  let readyResolved = false;
    #|  let resolveReady;
    #|  const readyPromise = new Promise((r) => { resolveReady = r; });
    #|  const markReady = () => {
    #|    if (!readyResolved) {
    #|      readyResolved = true;
    #|      resolveReady();
    #|      appEmitter.emit('ready');
    #|    }
    #|  };
    #|  queueMicrotask(markReady);
    #|
    #|  const app = makeUnimplementedProxy('app', {
    #|    on: (...a) => appEmitter.on(...a),
    #|    once: (...a) => appEmitter.once(...a),
    #|    off: (...a) => appEmitter.off(...a),
    #|    emit: (...a) => appEmitter.emit(...a),
    #|    whenReady: () => readyPromise,
    #|    isReady: () => readyResolved,
    #|    isPackaged: Boolean(hostBridge.isPackaged ?? true),
    #|    getVersion: () => String(hostBridge.appVersion || '0.0.0'),
    #|    getName: () => String(hostBridge.appName || 'emoon'),
    #|    getLocale: () => String(hostBridge.locale || 'en-US'),
    #|    getPath(name) {
    #|      switch (name) {
    #|        case 'userData': return userDataDir;
    #|        case 'logs': return logsDir;
    #|        case 'temp': return tmpdir();
    #|        case 'home': return homedir();
    #|        default: return join(userDataDir, String(name));
    #|      }
    #|    },
    #|    setAppLogsPath() {},
    #|    requestSingleInstanceLock: () => true,
    #|    quit() { appEmitter.emit('before-quit'); appEmitter.emit('will-quit'); },
    #|    exit(code = 0) { if (typeof hostBridge.onExit === 'function') hostBridge.onExit(code); },
    #|    relaunch() {},
    #|  });
    #|
    #|  const ipcHandlers = new Map();
    #|  const ipcEmitter = new EventEmitter();
    #|  const ipcMain = makeUnimplementedProxy('ipcMain', {
    #|    handle(channel, listener) {
    #|      if (ipcHandlers.has(channel)) throw new Error(`Attempted to register a second handler for '${channel}'`);
    #|      ipcHandlers.set(channel, listener);
    #|    },
    #|    handleOnce(channel, listener) {
    #|      ipcHandlers.set(channel, (...args) => { ipcHandlers.delete(channel); return listener(...args); });
    #|    },
    #|    removeHandler(channel) { ipcHandlers.delete(channel); },
    #|    on: (ch, fn) => ipcEmitter.on(ch, fn),
    #|    once: (ch, fn) => ipcEmitter.once(ch, fn),
    #|    off: (ch, fn) => ipcEmitter.off(ch, fn),
    #|    removeListener: (ch, fn) => ipcEmitter.removeListener(ch, fn),
    #|    async _invoke(channel, event, ...args) {
    #|      const fn = ipcHandlers.get(channel);
    #|      if (!fn) throw new Error(`No handler registered for '${channel}'`);
    #|      return await fn(event, ...args);
    #|    },
    #|  });
    #|
    #|  const privilegedSchemes = [];
    #|  const protocolHandlers = new Map();
    #|  const protocol = makeUnimplementedProxy('protocol', {
    #|    registerSchemesAsPrivileged(schemes) {
    #|      for (const s of schemes || []) privilegedSchemes.push(s);
    #|    },
    #|    handle(scheme, handler) { protocolHandlers.set(String(scheme), handler); },
    #|    unhandle(scheme) { protocolHandlers.delete(String(scheme)); },
    #|    isProtocolHandled: (scheme) => protocolHandlers.has(String(scheme)),
    #|  });
    #|
    #|  const defaultSession = makeUnimplementedProxy('session.defaultSession', {
    #|    protocol,
    #|    webRequest: {
    #|      onBeforeSendHeaders() {},
    #|      onHeadersReceived() {},
    #|    },
    #|    cookies: makeUnimplementedProxy('session.cookies', {
    #|      get: async () => [],
    #|      set: async () => {},
    #|      remove: async () => {},
    #|    }),
    #|  });
    #|
    #|  const session = makeUnimplementedProxy('session', {
    #|    defaultSession,
    #|    fromPartition: () => defaultSession,
    #|  });
    #|
    #|  const windows = new Set();
    #|  let nextWinId = 1;
    #|  class BrowserWindow extends EventEmitter {
    #|    constructor(opts = {}) {
    #|      super();
    #|      this.id = nextWinId++;
    #|      this._bounds = { x: 0, y: 0, width: opts.width || 1280, height: opts.height || 800 };
    #|      this._title = opts.title || '';
    #|      this._destroyed = false;
    #|      const wcEmitter = new EventEmitter();
    #|      this.webContents = makeUnimplementedProxy('webContents', {
    #|        id: this.id,
    #|        session: defaultSession,
    #|        on: (...a) => wcEmitter.on(...a),
    #|        once: (...a) => wcEmitter.once(...a),
    #|        off: (...a) => wcEmitter.off(...a),
    #|        send(channel, ...args) { wcEmitter.emit('ipc-send', channel, args); },
    #|        isDestroyed: () => this._destroyed,
    #|        loadURL: async (url) => { this._url = String(url); wcEmitter.emit('did-finish-load'); },
    #|        loadFile: async (file) => { this._url = 'file://' + String(file); wcEmitter.emit('did-finish-load'); },
    #|      });
    #|      windows.add(this);
    #|    }
    #|    static getAllWindows() { return [...windows]; }
    #|    loadURL(url) { return this.webContents.loadURL(url); }
    #|    loadFile(file) { return this.webContents.loadFile(file); }
    #|    show() { this.emit('show'); }
    #|    hide() { this.emit('hide'); }
    #|    focus() { this.emit('focus'); }
    #|    setTitle(t) { this._title = String(t); }
    #|    getTitle() { return this._title; }
    #|    getBounds() { return { ...this._bounds }; }
    #|    setBounds(b) { Object.assign(this._bounds, b); }
    #|    isDestroyed() { return this._destroyed; }
    #|    close() { this.emit('close'); this.destroy(); }
    #|    destroy() {
    #|      if (this._destroyed) return;
    #|      this._destroyed = true;
    #|      windows.delete(this);
    #|      this.emit('closed');
    #|    }
    #|  }
    #|
    #|  let clipboardText = '';
    #|  const clipboard = makeUnimplementedProxy('clipboard', {
    #|    readText: () => clipboardText,
    #|    writeText(t) { clipboardText = String(t); },
    #|  });
    #|
    #|  const nativeTheme = makeUnimplementedProxy('nativeTheme', {
    #|    shouldUseDarkColors: true,
    #|    themeSource: 'system',
    #|    on() {},
    #|    off() {},
    #|  });
    #|
    #|  return {
    #|    app,
    #|    BrowserWindow,
    #|    ipcMain,
    #|    protocol,
    #|    session,
    #|    clipboard,
    #|    nativeTheme,
    #|    dialog: makeUnimplementedProxy('dialog'),
    #|    shell: makeUnimplementedProxy('shell'),
    #|    Menu: makeUnimplementedProxy('Menu'),
    #|    nativeImage: makeUnimplementedProxy('nativeImage'),
    #|    powerMonitor: makeUnimplementedProxy('powerMonitor'),
    #|    Tray: makeUnimplementedProxy('Tray'),
    #|    Notification: makeUnimplementedProxy('Notification'),
    #|    systemPreferences: makeUnimplementedProxy('systemPreferences'),
    #|    sharedTexture: makeUnimplementedProxy('sharedTexture'),
    #|    webUtils: makeUnimplementedProxy('webUtils'),
    #|    WebContentsView: makeUnimplementedProxy('WebContentsView'),
    #|    View: makeUnimplementedProxy('View'),
    #|  };
    #|}
    #|
  s
}
