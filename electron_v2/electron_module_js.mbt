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
    #|  const ipcDiagnostics = typeof process !== 'undefined' && process.env &&
    #|    process.env.EMOON_IPC_DIAGNOSTICS === '1';
    #|  function navigationLogParts(value) {
    #|    try {
    #|      const url = new URL(String(value));
    #|      return { origin: `${url.protocol}//${url.host}`, path: url.pathname };
    #|    } catch {
    #|      return { origin: 'invalid', path: '' };
    #|    }
    #|  }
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
    #|  let appName = String(hostBridge.appName || 'emoon');
    #|  const appPath = String(hostBridge.appPath || userDataDir);
    #|  let loginItemSettings = { openAtLogin: false, openAsHidden: false };
    #|  let aboutPanel = {};
    #|  let userTasks = [];
    #|  const cmdSwitches = new Map();
    #|  const app = makeUnimplementedProxy('app', {
    #|    on: (...a) => appEmitter.on(...a),
    #|    once: (...a) => appEmitter.once(...a),
    #|    off: (...a) => appEmitter.off(...a),
    #|    removeListener: (...a) => appEmitter.removeListener(...a),
    #|    emit: (...a) => appEmitter.emit(...a),
    #|    whenReady: () => readyPromise,
    #|    isReady: () => readyResolved,
    #|    isPackaged: Boolean(hostBridge.isPackaged ?? true),
    #|    getVersion: () => String(hostBridge.appVersion || '0.0.0'),
    #|    getName: () => appName,
    #|    setName(n) { appName = String(n); },
    #|    get name() { return appName; },
    #|    getAppPath: () => appPath,
    #|    getLocale: () => String(hostBridge.locale || 'en-US'),
    #|    getPreferredSystemLanguages: () => Array.isArray(hostBridge.systemLanguages)
    #|      ? [...hostBridge.systemLanguages]
    #|      : [String(hostBridge.locale || 'en-US')],
    #|    getSystemLocale: () => String(hostBridge.locale || 'en-US'),
    #|    isInApplicationsFolder: () => true,
    #|    setAppUserModelId() {},
    #|    getApplicationNameForProtocol: () => '',
    #|    getApplicationInfoForProtocol: async () => ({}),
    #|    setAboutPanelOptions(options) { aboutPanel = { ...(options || {}) }; },
    #|    showAboutPanel() {},
    #|    setUserTasks(tasks) { userTasks = Array.isArray(tasks) ? [...tasks] : []; },
    #|    getFileIcon: async () => makeNativeImage(0, 0),
    #|    createThumbnailFromPath: async () => makeNativeImage(0, 0),
    #|    getPath(name) {
    #|      switch (name) {
    #|        case 'userData': return userDataDir;
    #|        case 'logs': return logsDir;
    #|        case 'temp': return tmpdir();
    #|        case 'home': return homedir();
    #|        case 'appData': return userDataDir;
    #|        default: return join(userDataDir, String(name));
    #|      }
    #|    },
    #|    setAppLogsPath() {},
    #|    setAsDefaultProtocolClient: () => true,
    #|    removeAsDefaultProtocolClient: () => true,
    #|    getLoginItemSettings: () => ({ ...loginItemSettings }),
    #|    setLoginItemSettings(s) { Object.assign(loginItemSettings, s || {}); },
    #|    requestSingleInstanceLock: () => true,
    #|    commandLine: {
    #|      appendSwitch(k, v = '') { cmdSwitches.set(String(k), String(v)); },
    #|      hasSwitch: (k) => cmdSwitches.has(String(k)),
    #|      getSwitchValue: (k) => cmdSwitches.get(String(k)) || '',
    #|    },
    #|    dock: {
    #|      show: async () => {},
    #|      hide() {},
    #|      setBadge() {},
    #|      getBadge: () => '',
    #|      setMenu() {},
    #|      setIcon() {},
    #|    },
    #|    quit() { appEmitter.emit('before-quit'); appEmitter.emit('will-quit'); },
    #|    quit() {
    #|      const before = { defaultPrevented: false, preventDefault() { this.defaultPrevented = true; } };
    #|      appEmitter.emit('before-quit', before);
    #|      if (before.defaultPrevented) return;
    #|      const will = { defaultPrevented: false, preventDefault() { this.defaultPrevented = true; } };
    #|      appEmitter.emit('will-quit', will);
    #|      if (will.defaultPrevented) return;
    #|      appEmitter.emit('quit', { preventDefault() {} }, 0);
    #|      if (typeof hostBridge.onExit === 'function') hostBridge.onExit(0);
    #|      else process.exit(0);
    #|    },
    #|    exit(code = 0) {
    #|      if (typeof hostBridge.onExit === 'function') hostBridge.onExit(code);
    #|      else process.exit(Number(code) || 0);
    #|    },
    #|    relaunch() {},
    #|  });
    #|
    #|  const ipcHandlers = new Map();
    #|  const ipcEmitter = new EventEmitter();
    #|  const ipcMain = makeUnimplementedProxy('ipcMain', {
    #|    handle(channel, listener) {
    #|      if (ipcHandlers.has(channel)) throw new Error(`Attempted to register a second handler for '${channel}'`);
    #|      ipcHandlers.set(channel, listener);
    #|      hostBridge.onHandle?.();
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
    #|  const sessionEmitter = new EventEmitter();
    #|  const defaultSession = makeUnimplementedProxy('session.defaultSession', {
    #|    protocol,
    #|    on: (...a) => sessionEmitter.on(...a),
    #|    once: (...a) => sessionEmitter.once(...a),
    #|    off: (...a) => sessionEmitter.off(...a),
    #|    removeListener: (...a) => sessionEmitter.removeListener(...a),
    #|    emit: (...a) => sessionEmitter.emit(...a),
    #|    webRequest: {
    #|      onBeforeSendHeaders() {},
    #|      onHeadersReceived() {},
    #|      onBeforeRequest() {},
    #|    },
    #|    setPermissionRequestHandler() {},
    #|    setPermissionCheckHandler() {},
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
    #|  let nextWcId = 1;
    #|  const invalidateDocument = new WeakMap();
    #|  function createWebContents(owner) {
    #|    const wcId = nextWcId++;
    #|    const wcEmitter = new EventEmitter();
    #|    let currentUrl = 'about:blank';
    #|    let loading = false;
    #|    let generation = 0;
    #|    let revoke;
    #|    let sendSequence = 0;
    #|    let sendQueue = [];
    #|    let sendFlushScheduled = false;
    #|    function flushSends() {
    #|      sendFlushScheduled = false;
    #|      const batch = sendQueue;
    #|      sendQueue = [];
    #|      for (const entry of batch) {
    #|        if (owner._destroyed || entry.generation !== generation) {
    #|          if (ipcDiagnostics) console.error(`emoon: ipc main-send-drop window=${wcId} generation=${entry.generation} send_id=${entry.id} channel=${JSON.stringify(entry.channel)} reason=stale-document`);
    #|          continue;
    #|        }
    #|        let accepted = false;
    #|        if (typeof hostBridge.onIpcSend === 'function') {
    #|          try {
    #|            accepted = hostBridge.onIpcSend(wcId, entry.channel, entry.args, entry.id) === true;
    #|          } catch {
    #|            accepted = false;
    #|          }
    #|        }
    #|        if (ipcDiagnostics) {
    #|          if (!accepted) {
    #|            console.error(`emoon: ipc main-send-drop window=${wcId} generation=${entry.generation} send_id=${entry.id} channel=${JSON.stringify(entry.channel)} reason=not-sent`);
    #|          }
    #|        }
    #|      }
    #|    }
    #|    function enqueueSend(channel, args) {
    #|      if (typeof channel !== 'string' || !channel || channel.length > 256) {
    #|        if (ipcDiagnostics) console.error(`emoon: ipc main-send-failed window=${wcId} generation=${generation} reason=channel`);
    #|        throw TypeError('Invalid IPC channel');
    #|      }
    #|      let argsJson;
    #|      try {
    #|        argsJson = JSON.stringify(args);
    #|      } catch (error) {
    #|        if (ipcDiagnostics) console.error(`emoon: ipc main-send-failed window=${wcId} generation=${generation} reason=serialize`);
    #|        throw TypeError('Invalid IPC arguments');
    #|      }
    #|      if (typeof argsJson !== 'string' || argsJson.length > 65536) {
    #|        if (ipcDiagnostics) console.error(`emoon: ipc main-send-failed window=${wcId} generation=${generation} reason=size`);
    #|        throw TypeError('Invalid IPC arguments');
    #|      }
    #|      const id = ++sendSequence;
    #|      if (sendQueue.length >= 64) {
    #|        if (ipcDiagnostics) console.error(`emoon: ipc main-send-overflow window=${wcId} generation=${generation} send_id=${id} channel=${JSON.stringify(channel)} capacity=64`);
    #|        return;
    #|      }
    #|      if (ipcDiagnostics) console.error(`emoon: ipc main-send window=${wcId} generation=${generation} send_id=${id} channel=${JSON.stringify(channel)}`);
    #|      sendQueue.push({ id, generation, channel, args: argsJson });
    #|      if (!sendFlushScheduled) {
    #|        sendFlushScheduled = true;
    #|        Promise.resolve().then(flushSends);
    #|      }
    #|    }
    #|    function invalidate() {
    #|      ++generation;
    #|      const cancel = revoke;
    #|      revoke = undefined;
    #|      cancel?.();
    #|    }
    #|    invalidateDocument.set(owner, invalidate);
    #|    // Only the embedding host receives this document-bound entry point.
    #|    // Sender identity never comes from the serialized renderer arguments.
    #|    function receiver(document, windowId) {
    #|      function check(channel) {
    #|        if (owner._destroyed || document !== generation ||
    #|            typeof channel !== 'string' || !channel)
    #|          throw Error('IPC denied');
    #|        const allowed = typeof hostBridge.allowInvoke === 'function'
    #|          ? hostBridge.allowInvoke(windowId, document, channel) === true
    #|          : hostBridge.allowRegisteredHandlers === true && ipcHandlers.has(channel);
    #|        if (!allowed) throw Error('IPC denied');
    #|      }
    #|      // A host can enqueue during load, but only Main can commit.
    #|      const pending = new Set();
    #|      let committed = false;
    #|      function cancel() {
    #|        for (const job of pending) job.reject(Error('IPC denied'));
    #|        pending.clear();
    #|        hostBridge.onFileRevoked?.(windowId, enqueue);
    #|      }
    #|      async function start(job) {
    #|        const { channel, args: argsJson } = job;
    #|        try {
    #|          // Unwind host dispatch before entering application code.
    #|          await Promise.resolve();
    #|          check(channel);
    #|          const args = JSON.parse(argsJson);
    #|          if (!Array.isArray(args)) throw TypeError('Invalid IPC arguments');
    #|          const event = { sender: wc, senderFrame: wc.mainFrame };
    #|          const diagBase = `window=${wcId} generation=${document} document=${job.nativeDocument ?? '?'} request=${job.nativeRequest ?? '?'} channel=${JSON.stringify(channel)}`;
    #|          if (ipcDiagnostics) console.error(`emoon: ipc main-handler-start ${diagBase}`);
    #|          let value;
    #|          let handlerError = null;
    #|          try {
    #|            value = await ipcMain._invoke(channel, event, ...args);
    #|          } catch (error) {
    #|            handlerError = error;
    #|          }
    #|          if (ipcDiagnostics) {
    #|            const type = handlerError ? 'error' : value === null ? 'null' : typeof value;
    #|            console.error(`emoon: ipc main-handler-done ${diagBase} ok=${handlerError ? 'false' : 'true'} type=${type}`);
    #|          }
    #|          if (handlerError) throw handlerError;
    #|          check(channel);
    #|          const json = JSON.stringify(value);
    #|          let reply;
    #|          if (json === undefined) {
    #|            if (value !== undefined) throw TypeError('Invalid IPC reply');
    #|            reply = 'undefined';
    #|          } else {
    #|            reply = json;
    #|          }
    #|          check(channel);
    #|          job.resolve(reply);
    #|        } catch (error) {
    #|          job.reject(error);
    #|        } finally {
    #|          pending.delete(job);
    #|        }
    #|      }
    #|      function enqueue(channel, args, nativeDocument, nativeRequest) {
    #|        return new Promise((resolve, reject) => {
    #|          if (owner._destroyed || generation !== document || revoke !== cancel ||
    #|              pending.size >= 64 || typeof channel !== 'string' || !channel ||
    #|              channel.length > 256 || typeof args !== 'string' || args.length > 65536)
    #|            return reject(Error('IPC denied'));
    #|          const job = {
    #|            channel, args, resolve, reject,
    #|            nativeDocument: typeof nativeDocument === 'bigint' ? nativeDocument.toString() : undefined,
    #|            nativeRequest: typeof nativeRequest === 'bigint' ? nativeRequest.toString() : undefined,
    #|          };
    #|          pending.add(job);
    #|          if (committed) start(job);
    #|        });
    #|      }
    #|      function commit() {
    #|        committed = true;
    #|        for (const job of pending) start(job);
    #|      }
    #|      return { enqueue, commit, cancel };
    #|    }
    #|    let zoomFactor = 1.0;
    #|    let windowOpenHandler = null;
    #|    const wc = makeUnimplementedProxy('webContents', {
    #|      id: wcId,
    #|      session: defaultSession,
    #|      mainFrame: { routingId: wcId, url: currentUrl, origin: 'null' },
    #|      on: (...a) => wcEmitter.on(...a),
    #|      once: (...a) => wcEmitter.once(...a),
    #|      off: (...a) => wcEmitter.off(...a),
    #|      removeListener: (...a) => wcEmitter.removeListener(...a),
    #|      send(channel, ...args) {
    #|        enqueueSend(channel, args);
    #|        wcEmitter.emit('ipc-send', channel, args);
    #|      },
    #|      isDestroyed: () => owner._destroyed,
    #|      isLoading: () => loading,
    #|      getURL: () => currentUrl,
    #|      setZoomFactor(f) { zoomFactor = Number(f) || 1.0; },
    #|      getZoomFactor: () => zoomFactor,
    #|      setWindowOpenHandler(fn) { windowOpenHandler = fn; },
    #|      _invokeWindowOpenHandler(details) {
    #|        return typeof windowOpenHandler === 'function' ? windowOpenHandler(details) : { action: 'deny' };
    #|      },
    #|      openDevTools() {},
    #|      closeDevTools() {},
    #|      focus() { wcEmitter.emit('focus'); },
    #|      blur() { wcEmitter.emit('blur'); },
    #|      isFocused: () => focusedWindow === owner,
    #|      sendInputEvent() {},
    #|      setIgnoreMenuShortcuts() {},
    #|      setAudioMuted() {},
    #|      setBackgroundThrottling() {},
    #|      setVisualZoomLevelLimits: async () => {},
    #|      reload() { invalidate(); wcEmitter.emit('did-finish-load'); },
    #|      executeJavaScript: async (code) => (typeof hostBridge.executeJavaScript === 'function' ? hostBridge.executeJavaScript(wcId, code) : undefined),
    #|      loadURL: async (url) => {
    #|        invalidate();
    #|        if (owner._destroyed) throw Error('Window destroyed');
    #|        const target = String(url);
    #|        const nav = navigationLogParts(target);
    #|        const navBase = `window=${wcId} generation=${generation} kind=loadURL`;
    #|        if (ipcDiagnostics) console.error(`emoon: navigation-request ${navBase} origin=${JSON.stringify(nav.origin)} path=${JSON.stringify(nav.path)}`);
    #|        if (typeof hostBridge.onLoadURL === 'function') {
    #|          loading = true;
    #|          try {
    #|            await hostBridge.onLoadURL(wcId, generation, target);
    #|            loading = false;
    #|            if (ipcDiagnostics) console.error(`emoon: navigation-done ${navBase} ok=true`);
    #|            return;
    #|          } catch (error) {
    #|            loading = false;
    #|            const code = error && typeof error.code === 'string' ? error.code : 'error';
    #|            if (ipcDiagnostics) console.error(`emoon: navigation-done ${navBase} ok=false code=${JSON.stringify(code)}`);
    #|            throw error;
    #|          }
    #|        }
    #|        // Synthetic hosts may simulate loadURL success. The real
    #|        // --app-dir loader supplies onLoadURL and never fakes a document.
    #|        loading = true;
    #|        currentUrl = target;
    #|        wc.mainFrame.url = currentUrl;
    #|        loading = false;
    #|        owner._loaded = true;
    #|        updateKeepAlive();
    #|        wcEmitter.emit('did-finish-load');
    #|      },
    #|      loadFile: async (file) => {
    #|        invalidate();
    #|        if (owner._destroyed) throw Error('Window destroyed');
    #|        if (hostBridge.onLoadFile) {
    #|          const document = generation;
    #|          const id = owner.id;
    #|          const { enqueue, commit, cancel } = receiver(document, id);
    #|          revoke = cancel;
    #|          try {
    #|            const current = () => !owner._destroyed && document === generation;
    #|            const result = await hostBridge.onLoadFile(id, file, owner._preload, enqueue, current, owner._additionalArguments);
    #|            if (current()) {
    #|              hostBridge.onFileLoaded?.(id, document, enqueue);
    #|              commit();
    #|              owner._loaded = true;
    #|              updateKeepAlive();
    #|            }
    #|            return result;
    #|          } catch (error) {
    #|            if (document === generation) invalidate();
    #|            throw error;
    #|          }
    #|        }
    #|        loading = true;
    #|        currentUrl = 'file://' + String(file);
    #|        wc.mainFrame.url = currentUrl;
    #|        loading = false;
    #|        owner._loaded = true;
    #|        updateKeepAlive();
    #|        wcEmitter.emit('did-finish-load');
    #|      },
    #|    });
    #|    return wc;
    #|  }
    #|
    #|  class View extends EventEmitter {
    #|    constructor() {
    #|      super();
    #|      this._bounds = { x: 0, y: 0, width: 0, height: 0 };
    #|      this._visible = true;
    #|      this.children = [];
    #|    }
    #|    setBounds(b) { Object.assign(this._bounds, b); }
    #|    getBounds() { return { ...this._bounds }; }
    #|    setVisible(v) { this._visible = Boolean(v); }
    #|    getVisible() { return this._visible; }
    #|    addChildView(child) {
    #|      if (!this.children.includes(child)) this.children.push(child);
    #|    }
    #|    removeChildView(child) {
    #|      const idx = this.children.indexOf(child);
    #|      if (idx >= 0) this.children.splice(idx, 1);
    #|    }
    #|  }
    #|
    #|  class WebContentsView extends View {
    #|    constructor(opts = {}) {
    #|      super();
    #|      this._destroyed = false;
    #|      this._opts = opts;
    #|      this.webContents = createWebContents(this);
    #|    }
    #|  }
    #|
    #|  const windows = new Set();
    #|  let keepAlive = null;
    #|  function updateKeepAlive() {
    #|    let needed = false;
    #|    if (typeof hostBridge.onCreateWindow === 'function') {
    #|      for (const w of windows) if (w._loaded) needed = true;
    #|    }
    #|    if (needed) {
    #|      if (keepAlive === null) keepAlive = setInterval(() => {}, 2147483647);
    #|    } else if (keepAlive !== null) {
    #|      clearInterval(keepAlive);
    #|      keepAlive = null;
    #|    }
    #|  }
    #|  const wcToWindow = new WeakMap();
    #|  let focusedWindow = null;
    #|  let nextWinId = 1;
    #|  class BrowserWindow extends EventEmitter {
    #|    constructor(opts = {}) {
    #|      super();
    #|      const { title = '', width = 1280, height = 800 } = opts;
    #|      this._preload = opts.webPreferences?.preload;
    #|      this._additionalArguments = Array.isArray(opts.webPreferences?.additionalArguments)
    #|        ? opts.webPreferences.additionalArguments.map(String) : [];
    #|      const show = opts.show !== false;
    #|      this.id = hostBridge.onCreateWindow
    #|        ? hostBridge.onCreateWindow({ title, width, height, show })
    #|        : nextWinId++;
    #|      if (!Number.isSafeInteger(this.id) || this.id <= 0)
    #|        throw Error('Invalid BrowserWindow host ID');
    #|      this._bounds = { x: 0, y: 0, width, height };
    #|      this._title = title;
    #|      this._destroyed = false;
    #|      this._loaded = false;
    #|      this._visible = show;
    #|      this._minimized = false;
    #|      this._maximized = false;
    #|      this._menu = null;
    #|      this.contentView = new View();
    #|      this.webContents = createWebContents(this);
    #|      wcToWindow.set(this.webContents, this);
    #|      windows.add(this);
    #|      updateKeepAlive();
    #|      if (this._visible) focusedWindow = this;
    #|    }
    #|    static getAllWindows() { return [...windows]; }
    #|    static getFocusedWindow() { return focusedWindow && !focusedWindow._destroyed ? focusedWindow : null; }
    #|    static fromWebContents(wc) { return wcToWindow.get(wc) || null; }
    #|    loadURL(url) { return this.webContents.loadURL(url); }
    #|    loadFile(file) { return this.webContents.loadFile(file); }
    #|    show() {
    #|      this._visible = true;
    #|      focusedWindow = this;
    #|      hostBridge.onWindowVisible?.(this.id, true);
    #|      this.emit('show');
    #|    }
    #|    hide() {
    #|      this._visible = false;
    #|      hostBridge.onWindowVisible?.(this.id, false);
    #|      this.emit('hide');
    #|    }
    #|    focus() { focusedWindow = this; this.emit('focus'); }
    #|    minimize() { this._minimized = true; this.emit('minimize'); }
    #|    maximize() { this._maximized = true; this.emit('maximize'); }
    #|    unmaximize() { this._maximized = false; this.emit('unmaximize'); }
    #|    restore() { this._minimized = false; this.emit('restore'); }
    #|    isMinimized() { return this._minimized; }
    #|    isMaximized() { return this._maximized; }
    #|    isVisible() { return this._visible; }
    #|    setMinimumSize() {}
    #|    setMenu(m) { this._menu = m; }
    #|    setContentView(v) { this.contentView = v; }
    #|    setTitle(t) { this._title = String(t); }
    #|    getTitle() { return this._title; }
    #|    getBounds() { return { ...this._bounds }; }
    #|    setBounds(b) { Object.assign(this._bounds, b); }
    #|    isDestroyed() { return this._destroyed; }
    #|    close() { this.emit('close'); this.destroy(); }
    #|    destroy() {
    #|      if (this._destroyed) return;
    #|      this._destroyed = true;
    #|      invalidateDocument.get(this)();
    #|      hostBridge.onWindowDestroyed?.(this.id);
    #|      windows.delete(this);
    #|      updateKeepAlive();
    #|      if (windows.size === 0) appEmitter.emit('window-all-closed');
    #|      if (focusedWindow === this) focusedWindow = null;
    #|      this.emit('closed');
    #|    }
    #|  }
    #|
    #|  let clipboardText = '';
    #|  const clipboard = makeUnimplementedProxy('clipboard', {
    #|    readText: () => clipboardText,
    #|    writeText(t) { clipboardText = String(t); },
    #|    clear() { clipboardText = ''; },
    #|  });
    #|
    #|  const themeEmitter = new EventEmitter();
    #|  const nativeTheme = makeUnimplementedProxy('nativeTheme', {
    #|    shouldUseDarkColors: true,
    #|    themeSource: 'system',
    #|    on: (...a) => themeEmitter.on(...a),
    #|    once: (...a) => themeEmitter.once(...a),
    #|    off: (...a) => themeEmitter.off(...a),
    #|  });
    #|
    #|  const dialog = makeUnimplementedProxy('dialog', {
    #|    async showOpenDialog(winOrOpts, maybeOpts) {
    #|      const opts = maybeOpts || winOrOpts || {};
    #|      if (typeof hostBridge.showOpenDialog === 'function') return hostBridge.showOpenDialog(opts);
    #|      return { canceled: true, filePaths: [] };
    #|    },
    #|    async showSaveDialog(winOrOpts, maybeOpts) {
    #|      const opts = maybeOpts || winOrOpts || {};
    #|      if (typeof hostBridge.showSaveDialog === 'function') return hostBridge.showSaveDialog(opts);
    #|      return { canceled: true, filePath: undefined };
    #|    },
    #|    async showMessageBox(winOrOpts, maybeOpts) {
    #|      const opts = maybeOpts || winOrOpts || {};
    #|      if (typeof hostBridge.showMessageBox === 'function') return hostBridge.showMessageBox(opts);
    #|      return { response: 0, checkboxChecked: false };
    #|    },
    #|    showErrorBox(title, content) {
    #|      if (typeof hostBridge.showErrorBox === 'function') hostBridge.showErrorBox(title, content);
    #|    },
    #|  });
    #|
    #|  const shell = makeUnimplementedProxy('shell', {
    #|    async openExternal(url) {
    #|      const parsed = new URL(String(url));
    #|      if (parsed.protocol !== 'https:' && parsed.protocol !== 'http:' && parsed.protocol !== 'mailto:') {
    #|        throw new Error(`emoon: shell.openExternal blocked disallowed protocol '${parsed.protocol}'`);
    #|      }
    #|      if (typeof hostBridge.openExternal === 'function') return hostBridge.openExternal(parsed.toString());
    #|    },
    #|    async openPath(fullPath) {
    #|      if (typeof hostBridge.openPath === 'function') return hostBridge.openPath(String(fullPath));
    #|      return '';
    #|    },
    #|    showItemInFolder(fullPath) {
    #|      if (typeof hostBridge.showItemInFolder === 'function') hostBridge.showItemInFolder(String(fullPath));
    #|    },
    #|    async trashItem(fullPath) {
    #|      if (typeof hostBridge.trashItem === 'function') return hostBridge.trashItem(String(fullPath));
    #|    },
    #|  });
    #|
    #|  let appMenu = null;
    #|  class Menu {
    #|    constructor(items = []) {
    #|      this.items = items;
    #|    }
    #|    popup() {}
    #|    static buildFromTemplate(template = []) {
    #|      return new Menu(Array.isArray(template) ? [...template] : []);
    #|    }
    #|    static setApplicationMenu(menu) { appMenu = menu; }
    #|    static getApplicationMenu() { return appMenu; }
    #|  }
    #|
    #|  function makeNativeImage(width = 0, height = 0, buf = new Uint8Array(0)) {
    #|    return {
    #|      isEmpty: () => width === 0 || height === 0,
    #|      getSize: () => ({ width, height }),
    #|      toPNG: () => buf,
    #|      toDataURL: () => 'data:image/png;base64,',
    #|      resize: (opts = {}) => makeNativeImage(opts.width || width, opts.height || height, buf),
    #|    };
    #|  }
    #|  const nativeImage = makeUnimplementedProxy('nativeImage', {
    #|    createEmpty: () => makeNativeImage(0, 0),
    #|    createFromPath: () => makeNativeImage(16, 16),
    #|    createFromBuffer: (buf) => makeNativeImage(16, 16, buf),
    #|    createFromDataURL: () => makeNativeImage(16, 16),
    #|  });
    #|
    #|  const powerEmitter = new EventEmitter();
    #|  const powerMonitor = makeUnimplementedProxy('powerMonitor', {
    #|    on: (...a) => powerEmitter.on(...a),
    #|    once: (...a) => powerEmitter.once(...a),
    #|    off: (...a) => powerEmitter.off(...a),
    #|    getSystemIdleState: () => 'active',
    #|    getSystemIdleTime: () => 0,
    #|    isOnBatteryPower: () => false,
    #|  });
    #|
    #|  class Tray extends EventEmitter {
    #|    constructor(image) {
    #|      super();
    #|      this._image = image;
    #|      this._tooltip = '';
    #|      this._menu = null;
    #|      this._destroyed = false;
    #|    }
    #|    setToolTip(t) { this._tooltip = String(t); }
    #|    setContextMenu(m) { this._menu = m; }
    #|    setImage(img) { this._image = img; }
    #|    isDestroyed() { return this._destroyed; }
    #|    destroy() { this._destroyed = true; }
    #|  }
    #|
    #|  class Notification extends EventEmitter {
    #|    constructor(opts = {}) {
    #|      super();
    #|      this.title = opts.title || '';
    #|      this.body = opts.body || '';
    #|    }
    #|    static isSupported() { return true; }
    #|    show() { this.emit('show'); }
    #|    close() { this.emit('close'); }
    #|  }
    #|
    #|  const systemPreferences = makeUnimplementedProxy('systemPreferences', {
    #|    getMediaAccessStatus: () => 'granted',
    #|    isDarkMode: () => nativeTheme.shouldUseDarkColors,
    #|    getAccentColor: () => '58a6ffff',
    #|    subscribeNotification: () => 0,
    #|    unsubscribeNotification() {},
    #|  });
    #|
    #|  const webUtils = makeUnimplementedProxy('webUtils', {
    #|    getPathForFile(file) {
    #|      return file && typeof file.path === 'string' ? file.path : '';
    #|    },
    #|  });
    #|
    #|  const screenEmitter = new EventEmitter();
    #|  const primaryDisplay = {
    #|    id: 1,
    #|    bounds: { x: 0, y: 0, width: 1920, height: 1080 },
    #|    workArea: { x: 0, y: 0, width: 1920, height: 1040 },
    #|    scaleFactor: 1,
    #|  };
    #|  const screen = makeUnimplementedProxy('screen', {
    #|    on: (...a) => screenEmitter.on(...a),
    #|    off: (...a) => screenEmitter.off(...a),
    #|    getPrimaryDisplay: () => ({ ...primaryDisplay }),
    #|    getAllDisplays: () => [{ ...primaryDisplay }],
    #|    getCursorScreenPoint: () => ({ x: 0, y: 0 }),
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
    #|    dialog,
    #|    shell,
    #|    Menu,
    #|    nativeImage,
    #|    powerMonitor,
    #|    Tray,
    #|    Notification,
    #|    systemPreferences,
    #|    sharedTexture: makeUnimplementedProxy('sharedTexture'),
    #|    webUtils,
    #|    WebContentsView,
    #|    View,
    #|    screen,
    #|  };
    #|}
    #|
  s
}
