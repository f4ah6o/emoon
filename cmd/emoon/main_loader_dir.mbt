///|
/// Load a real, unmodified Electron application directory through the same
/// generic runtime entry. Main runs in the embedded libnode environment with
/// normal Node module resolution; the only virtualized module is `electron`.
/// Renderer/preload still run in fresh V8-only isolates without Node globals.
fn main_bootstrap_dir(
  app_dir : String,
  manifest : @electron_v2.AppManifest,
  user_data : String,
  resources_path : String,
  packaged : Bool,
  app_args : Array[String],
  test_driver : String,
) -> String {
  let loader =
    #|(function(entry, appDir, factory, options, appArgs, driver) {
    #|  const { registerHooks, createRequire } = require('module');
    #|  const { pathToFileURL } = require('url');
    #|  const path = require('path');
    #|  const electronURL = 'file:///emoon-internal/electron.mjs';
    #|  const bootstrapURL = 'file:///emoon-internal/bootstrap.mjs';
    #|  const root = path.resolve(appDir);
    #|  process.argv = [process.execPath, ...(options.isPackaged ? [] : [root]), ...appArgs];
    #|  const entryPath = path.resolve(root, entry);
    #|  if (entryPath !== root && !entryPath.startsWith(root + path.sep))
    #|    throw Error('Application entry escapes its directory');
    #|  const electronSource = factory + `
    #|    import { fileURLToPath as __emoonFileURLToPath } from 'node:url';
    #|    import { relative as __emoonRelative } from 'node:path';
    #|    import { readFileSync as __emoonRead } from 'node:fs';
    #|    // Session scripts are registered by privileged Main, which may use
    #|    // dependencies outside the app tree. Pass bytes, never file access,
    #|    // into the isolated sandbox. Keep the window preload under the root.
    #|    function preloadInput(preload, frames) {
    #|      const script = preload === undefined ? null : appRelative(preload);
    #|      if (!frames.length) return script;
    #|      const sources = frames.map(file => __emoonRead(file, 'utf8'));
    #|      return [script, sources];
    #|    }
    #|    const __appRoot = ${JSON.stringify(root)};
    #|    const call = globalThis.__emoonWindowCall;
    #|    delete globalThis.__emoonWindowCall;
    #|    const sendIpc = globalThis.__emoonSendIpc;
    #|    delete globalThis.__emoonSendIpc;
    #|    function appRelative(value) {
    #|      const text = String(value);
    #|      let rel = text;
    #|      if (rel === __appRoot) rel = '';
    #|      else if (rel.startsWith(__appRoot + '/') || rel.startsWith(__appRoot + String.fromCharCode(92)))
    #|        rel = rel.slice(__appRoot.length + 1);
    #|      else if (rel.startsWith('file://')) {
    #|        rel = __emoonRelative(__appRoot, __emoonFileURLToPath(rel));
    #|      }
    #|      rel = rel.split(String.fromCharCode(92)).join('/');
    #|      if (rel.includes(String.fromCharCode(92)))
    #|        throw Error('Invalid application path');
    #|      if (rel.split('/').some(part => !part || part === '.' || part === '..'))
    #|        throw Error('Invalid application path');
    #|      return rel;
    #|    }
    #|    const api = createElectronModule({
    #|      ...${JSON.stringify(options)},
    #|      appPath: __appRoot,
    #|      onHandle() { console.error('emoon: ipcMain.handle registered'); },
    #|      onExit(code) { process.exit(code); },
    #|      onCreateWindow({title, width, height, show}) {
    #|        const id = call(JSON.stringify(['create', title, width, height, show !== false]));
    #|        if (id > 0) return id;
    #|        if (id < 0) throw Error('BrowserWindow creation failed');
    #|        console.error('emoon: BrowserWindow host unavailable');
    #|        process.exitCode = 1;
    #|        throw Error('BrowserWindow host unavailable');
    #|      },
    #|      onWindowRaise(id) {
    #|        if (call(JSON.stringify(['raise', id])) !== 0) throw Error('Cannot raise native window');
    #|      },
    #|      onWindowVisible(id, visible) {
    #|        call(JSON.stringify(['setVisible', id, visible === true]));
    #|      },
    #|      onWindowDestroyed(id) { call(JSON.stringify(['destroy', id])); },
    #|      onIpcSend(windowId, channel, argsJson, sendId) {
    #|        return typeof sendIpc === 'function' &&
    #|          sendIpc(windowId, channel, argsJson, sendId) === true;
    #|      },
    #|      onLoadURL(id, generation, bundle, preload, enqueue, current, extraArguments, frames) {
    #|        if (!bundle || typeof bundle !== 'object') throw Error('Invalid navigation bundle');
    #|        if (preload !== undefined) {
    #|          if (typeof preload !== 'string') throw Error('Invalid preload path');
    #|          appRelative(preload);
    #|        }
    #|        const script = preloadInput(preload, frames);
    #|        const args = Array.isArray(extraArguments)
    #|          ? extraArguments.filter(value => typeof value === 'string') : [];
    #|        const request = JSON.stringify(['loadURL', id, generation, bundle, script, args, process.platform]);
    #|        if (!current()) throw Error('Document revoked');
    #|        const result = call(request, enqueue);
    #|        if (result === id && id > 0) return;
    #|        if (result === -5) throw Error('Embedded preload failed');
    #|        if (result === -2) throw Error('Missing navigation document');
    #|        if (result === -3) throw Error('Document submission failed');
    #|        if (result === -4) throw Error('emoon: renderer script collection failed');
    #|        if (result === -6) throw Error('Missing navigation renderer script');
    #|        if (result === -7) throw Error('Renderer script failed');
    #|        if (result === -8) throw Error('Interactive GUI unavailable');
    #|        if (result === -9) throw Error('Invalid navigation response');
    #|        throw Error('Invalid BrowserWindow host request');
    #|      },
    #|      onFileRevoked(id, enqueue) { call(id, enqueue); },
    #|      onLoadFile(id, file, preload, enqueue, current, extraArguments, location, frames) {
    #|        const page = appRelative(file);
    #|        if (preload !== undefined) {
    #|          if (typeof preload !== 'string') throw Error('Invalid preload path');
    #|          appRelative(preload);
    #|        }
    #|        const script = preloadInput(preload, frames);
    #|        const args = Array.isArray(extraArguments)
    #|          ? extraArguments.filter(value => typeof value === 'string') : [];
    #|        const request = JSON.stringify(['loadFile', id, page, script, args, process.platform, location]);
    #|        if (!current()) throw Error('Document revoked');
    #|        const result = call(request, enqueue);
    #|        if (result === id && id > 0) return;
    #|        if (result === -5) throw Error('Embedded preload failed');
    #|        if (result === -2) throw Error('Missing embedded document');
    #|        if (result === -3) throw Error('Document submission failed');
    #|        if (result === -4) throw Error('emoon: renderer script collection failed');
    #|        if (result === -6) throw Error('Missing embedded renderer script');
    #|        if (result === -7) throw Error('Renderer script failed');
    #|        if (result === -8) throw Error('Interactive GUI unavailable');
    #|        throw Error('Invalid BrowserWindow host request');
    #|      }
    #|    });
    #|    export const {
    #|      app, BrowserWindow, ipcMain, protocol, session, clipboard,
    #|      nativeTheme, dialog, shell, Menu, MenuItem, nativeImage, powerMonitor,
    #|      Tray, Notification, systemPreferences, sharedTexture, webUtils,
    #|      WebContentsView, View, screen, contextBridge, ipcRenderer,
    #|      webFrame, webFrameMain, net, safeStorage, globalShortcut,
    #|      desktopCapturer, crashReporter, autoUpdater, contentTracing,
    #|      TouchBar, BaseWindow, MessageChannelMain, MessagePortMain,
    #|      utilityProcess, BrowserView, IncomingMessage, ClientRequest,
    #|      webContents
    #|    } = api;
    #|    globalThis.__emoonMenuQuit = id => {
    #|      if (!BrowserWindow.getAllWindows().some(win => win.id === id && !win.isDestroyed())) return;
    #|      const seen = new Set();
    #|      function hasQuit(menu) {
    #|        const items = Array.isArray(menu) ? menu : menu?.items;
    #|        if (!Array.isArray(items) || seen.has(items)) return false;
    #|        seen.add(items);
    #|        return items.some(item => {
    #|          if (!item || item.enabled === false || item.registerAccelerator === false) return false;
    #|          if (item.visible === false && !item.acceleratorWorksWhenHidden) return false;
    #|          if (item.role !== 'quit') return hasQuit(item.submenu);
    #|          return /^(ctrl|control|cmdorctrl|commandorcontrol)[+]q$/i.test(item.accelerator ?? 'Ctrl+Q');
    #|        });
    #|      }
    #|      if (hasQuit(Menu.getApplicationMenu())) app.quit();
    #|    };
    #|    globalThis.__emoonCloseWindow = id => {
    #|      const win = BrowserWindow.getAllWindows().find(candidate => candidate.id === id);
    #|      if (win && !win.isDestroyed()) win.close();
    #|    };
    #|    globalThis.__emoonHandleSyncIpc = (windowId, channel, argsJson) =>
    #|      api.ipcMain._sendSync(windowId, channel, argsJson);
    #|    const driver = globalThis.__emoonTestDriver;
    #|    delete globalThis.__emoonTestDriver;
    #|    if (driver) driver(api, call);
    #|    export default api;
    #|  `;
    #|  process.resourcesPath = options.resourcesPath;
    #|  if (process.type === undefined) process.type = 'browser';
    #|  if (process.defaultApp === undefined) process.defaultApp = !options.isPackaged;
    #|  if (process.mas === undefined) process.mas = false;
    #|  if (process.windowsStore === undefined) process.windowsStore = false;
    #|  if (process.versions && typeof process.versions === 'object') {
    #|    if (!process.versions.electron) {
    #|      try { Object.defineProperty(process.versions, 'electron', { value: '40.0.0', enumerable: true }); } catch {}
    #|    }
    #|    if (!process.versions.chrome) {
    #|      try { Object.defineProperty(process.versions, 'chrome', { value: '134.0.0.0', enumerable: true }); } catch {}
    #|    }
    #|  }
    #|  if (process.env.EMOON_TEST_CHILD_EXIT === '1') {
    #|    const cp = require('child_process');
    #|    const observedChildren = new WeakSet();
    #|    const observeChild = (child) => {
    #|      if (!child || typeof child.once !== 'function' || observedChildren.has(child)) return child;
    #|      observedChildren.add(child);
    #|      let shutdownComplete = false;
    #|      child.on('message', (msg) => {
    #|        if (msg && typeof msg === 'object' && msg.type === 'shutdown-complete') {
    #|          shutdownComplete = true;
    #|        }
    #|      });
    #|      child.once('exit', (code, signal) => {
    #|        console.log('emoon: child_exit ' + JSON.stringify({
    #|          pid: child.pid ?? null,
    #|          ppid: process.pid,
    #|          exitCode: code,
    #|          signal: signal ?? null,
    #|          shutdownComplete,
    #|        }));
    #|      });
    #|      return child;
    #|    };
    #|    for (const fn of ['spawn', 'fork']) {
    #|      const orig = cp[fn];
    #|      if (typeof orig === 'function') {
    #|        cp[fn] = function(...args) { return observeChild(orig.apply(this, args)); };
    #|      }
    #|    }
    #|    if (typeof require('module').syncBuiltinESMExports === 'function') {
    #|      require('module').syncBuiltinESMExports();
    #|    }
    #|  }
    #|  registerHooks({
    #|    resolve(id, ctx, next) {
    #|      if (id === 'electron')
    #|        return { url: electronURL, format: 'module', shortCircuit: true };
    #|      if (id === 'original-fs' || id === 'node:original-fs')
    #|        return next('node:fs', ctx);
    #|      if (id === 'original-fs/promises' || id === 'node:original-fs/promises')
    #|        return next('node:fs/promises', ctx);
    #|      if (id === bootstrapURL)
    #|        return { url: bootstrapURL, format: 'module', shortCircuit: true };
    #|      return next(id, ctx);
    #|    },
    #|    load(url, ctx, next) {
    #|      if (url === electronURL)
    #|        return { format: 'module', source: electronSource, shortCircuit: true };
    #|      if (url === bootstrapURL)
    #|        return { format: 'module', source: 'export const boot = (url) => import(url);', shortCircuit: true };
    #|      return next(url, ctx);
    #|    }
    #|  });
    #|  const start = createRequire(path.join(root, '__emoon_bootstrap__.cjs'));
    #|  const { boot } = start(bootstrapURL);
    #|  // Explicit CLI opt-in only. The test harness owns the pipe, policy and
    #|  // transport. Neither the preload nor the renderer receives this hook.
    #|  if (driver) {
    #|    globalThis.__emoonTestDriver = (api, dispatch) => start(driver)(api, (id, source) => {
    #|      if (!Number.isSafeInteger(id) || id < 1 || typeof source !== 'string' ||
    #|          Buffer.byteLength(source) > 2 ** 20) throw Error('Invalid evaluation request');
    #|      const result = dispatch(JSON.stringify(['test-eval', id, source]));
    #|      if (typeof result !== 'string') throw Error('Renderer evaluation failed (' + result + ')');
    #|      return JSON.parse(result);
    #|    }, (id, x, y) => {
    #|      if (!Number.isSafeInteger(id) || id < 1 || !Number.isFinite(x) || !Number.isFinite(y))
    #|        throw Error('Invalid hit test');
    #|      const result = dispatch(JSON.stringify(['test-hit', id, x, y]));
    #|      if (typeof result !== 'string') throw Error('Hit test failed (' + result + ')');
    #|      return JSON.parse(result);
    #|    });
    #|  }
    #|  boot(pathToFileURL(entryPath).href).catch((error) => {
    #|    console.error(error && error.stack ? error.stack : String(error));
    #|    process.exitCode = 1;
    #|  });
    #|})
  let options = Json::object(
    Map([
      ("appName", Json::string(manifest.name)),
      ("appVersion", Json::string(manifest.version)),
      ("userDataDir", Json::string(user_data)),
      ("resourcesPath", Json::string(resources_path)),
      ("allowRegisteredHandlers", Json::boolean(true)),
      // `--app-dir` corresponds to `electron <app-dir>` (unpackaged launch).
      ("isPackaged", Json::boolean(packaged)),
      ("appPath", Json::string(app_dir)),
    ]),
  )
  let args = Json::array([
    Json::Json(manifest.main_entry),
    Json::Json(app_dir),
    Json::Json(@electron_v2.electron_virtual_module_js()),
    options,
    Json::Json(app_args),
    Json::string(test_driver),
  ])
  loader + "(...JSON.parse(" + Json::Json(args.stringify()).stringify() + "));"
}
