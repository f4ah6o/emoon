///|
/// Snapshot JS only. The worker must never retain pointers into MoonBit's heap.
/// Synchronous ESM graphs only for now (no top-level await or disk fallback).
fn main_bootstrap(
  vfs : @assets.Vfs,
  manifest : @electron_v2.AppManifest,
  user_data : String,
) -> String {
  let sources : Map[String, String] = Map([])
  for path, _ in vfs.entries {
    if path.has_suffix(".js") || path.has_suffix(".mjs") {
      if vfs.get_utf8(path) is Some(source) {
        sources[path] = source
      }
    }
  }
  let loader =
    #|(function(entry, files, factory, options) {
    #|  const { registerHooks, createRequire } = require('module');
    #|  const { pathToFileURL } = require('url');
    #|  const root = 'file:///emoon-app/';
    #|  // Canonical file URLs keep CJS and ESM on the same module instance.
    #|  const moduleURL = 'file:///emoon-internal/module.mjs';
    #|  const electronURL = 'file:///emoon-internal/electron.mjs';
    #|  const modules = new Map();
    #|  for (const [path, source] of Object.entries(files)) {
    #|    if (path.includes('\\') || path.split('/').some(p => !p || p === '.' || p === '..'))
    #|      throw Error('Invalid embedded module path');
    #|    modules.set(pathToFileURL('/emoon-app/' + path).href, source);
    #|  }
    #|  const main = pathToFileURL('/emoon-app/' + entry).href;
    #|  if (!Object.hasOwn(files, entry)) throw Error('Missing embedded ESM entry');
    #|  modules.set(electronURL, factory + `
    #|    const call = globalThis.__emoonWindowCall;
    #|    delete globalThis.__emoonWindowCall;
    #|    const api = createElectronModule({
    #|      ...${JSON.stringify(options)},
    #|      appPath: '/emoon-app',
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
    #|      onFileRevoked(id, enqueue) { call(id, enqueue); },
    #|      onLoadFile(id, file, preload, enqueue, current, extraArguments, location) {
    #|        function embeddedPath(value) {
    #|          const path = value.replace(/^[/]emoon-app[/]/, '');
    #|          if (path.includes(String.fromCharCode(92)) ||
    #|              path.split('/').some(part => !part || part === '..' || part === '.'))
    #|            throw Error('Invalid embedded path');
    #|          return path;
    #|        }
    #|        if (preload !== undefined &&
    #|            (typeof preload !== 'string' || !preload.startsWith('/emoon-app/')))
    #|          throw Error('Invalid preload path');
    #|        const script = preload === undefined ? null : embeddedPath(preload);
    #|        const args = Array.isArray(extraArguments)
    #|          ? extraArguments.filter(value => typeof value === 'string') : [];
    #|        // Only the owning Node worker sees enqueue.
    #|        const request = JSON.stringify(['loadFile', id, embeddedPath(String(file)), script, args, process.platform, location]);
    #|        // Path conversion can reenter Main and supersede this load.
    #|        if (!current()) throw Error('Document revoked');
    #|        const result = call(request, enqueue);
    #|        if (result === id && id > 0) return;
    #|        if (result === -5) throw Error('Embedded preload failed');
    #|        if (result === -2) throw Error('Missing embedded document');
    #|        if (result === -3) throw Error('Document submission failed');
    #|        if (result === -4) throw Error('emoon: expected one local classic renderer script');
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
    #|    globalThis.__emoonHandleSyncIpc = (windowId, channel, argsJson) =>
    #|      api.ipcMain._sendSync(windowId, channel, argsJson);
    #|    export default api;
    #|  `);
    #|  modules.set(moduleURL, `
    #|    const api = globalThis.__emoonModule;
    #|    delete globalThis.__emoonModule;
    #|    export const { createRequire } = api;
    #|    export default api;
    #|  `);
    #|  function describe(id) {
    #|    // Never echo arbitrary URLs, absolute host paths, queries or control bytes.
    #|    if (typeof id !== 'string' || id.length > 160 ||
    #|        !/^(?:node:)?[a-zA-Z0-9_@.-][a-zA-Z0-9_@./-]*$/.test(id))
    #|      return '<redacted>';
    #|    return JSON.stringify(id);
    #|  }
    #|  function allowedBuiltin(id) {
    #|    return id === 'node:path' || id === 'node:events' || id === 'node:os';
    #|  }
    #|  function allowedElectronBuiltin(id) {
    #|    return allowedBuiltin(id) || id === 'node:child_process' || id === 'node:url' || id === 'node:stream';
    #|  }
    #|  function resolveEmbedded(id, parent) {
    #|    if (id === 'electron') return electronURL;
    #|    if (id === 'node:module') return moduleURL;
    #|    if (allowedBuiltin(id)) return id;
    #|    if (parent === electronURL && allowedElectronBuiltin(id)) return id;
    #|    const local = parent?.startsWith(root) && modules.has(parent);
    #|    if (local && typeof id === 'string' && /^\.\.?\//.test(id)) {
    #|      const url = URL.parse(id, parent)?.href;
    #|      if (url?.startsWith(root) && modules.has(url)) return url;
    #|    }
    #|    const from = local ? describe(parent.slice(root.length)) : '<bootstrap>';
    #|    throw Error('Unsupported or missing embedded import: ' + describe(id) + ' from ' + from);
    #|  }
    #|  // Validate before calling Node: CJS builtin/cache fast paths can bypass hooks.
    #|  const facade = Object.freeze({
    #|    createRequire(base) {
    #|      const parent = base instanceof URL ? base.href :
    #|        typeof base === 'string' && base.startsWith('/') ? pathToFileURL(base).href : base;
    #|      if (typeof parent !== 'string' || !parent.startsWith(root) || !modules.has(parent))
    #|        throw Error('Expected an embedded module as createRequire base');
    #|      const load = createRequire(parent);
    #|      return id => {
    #|        const target = resolveEmbedded(id, parent);
    #|        if (target === moduleURL) return facade;
    #|        const value = load(id);
    #|        return target === electronURL ? value.default : value;
    #|      };
    #|    }
    #|  });
    #|  registerHooks({
    #|    resolve(id, ctx, next) {
    #|      const url = id === main ? main : resolveEmbedded(id, ctx.parentURL);
    #|      if (url.startsWith('node:')) return next(id, ctx);
    #|      return { url, format: 'module', shortCircuit: true };
    #|    },
    #|    load(url, ctx, next) {
    #|      if (allowedElectronBuiltin(url)) return next(url, ctx);
    #|      if (!modules.has(url)) throw Error('Unknown embedded module URL');
    #|      return { format: 'module', source: modules.get(url), shortCircuit: true };
    #|    }
    #|  });
    #|  if (process.type === undefined) process.type = 'browser';
    #|  if (process.versions && typeof process.versions === 'object') {
    #|    if (!process.versions.electron) {
    #|      try { Object.defineProperty(process.versions, 'electron', { value: '40.0.0', enumerable: true }); } catch {}
    #|    }
    #|    if (!process.versions.chrome) {
    #|      try { Object.defineProperty(process.versions, 'chrome', { value: '134.0.0.0', enumerable: true }); } catch {}
    #|    }
    #|  }
    #|  globalThis.__emoonModule = facade;
    #|  try {
    #|    const start = createRequire('/emoon-app/bootstrap.cjs');
    #|    // Consume the temporary bridge before any app code, even for late imports.
    #|    start('node:module');
    #|    start(main);
    #|  } finally {
    #|    delete globalThis.__emoonModule;
    #|  }
    #|})
  let options = {
    "appName": manifest.name,
    "appVersion": manifest.version,
    "userDataDir": user_data,
  }
  // Encode all VFS-controlled strings as data, including keys like __proto__.
  let args = Json::array([
    Json::Json(manifest.main_entry),
    Json::Json(sources),
    Json::Json(@electron_v2.electron_virtual_module_js()),
    Json::Json(options),
  ])
  loader + "(...JSON.parse(" + Json::Json(args.stringify()).stringify() + "));"
}
