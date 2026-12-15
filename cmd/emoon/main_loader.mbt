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
    #|  const modules = new Map();
    #|  for (const [path, source] of Object.entries(files)) {
    #|    if (path.includes('\\') || path.split('/').some(p => !p || p === '.' || p === '..'))
    #|      throw Error('Invalid embedded module path');
    #|    modules.set(pathToFileURL('/emoon-app/' + path).href, source);
    #|  }
    #|  const main = pathToFileURL('/emoon-app/' + entry).href;
    #|  if (!Object.hasOwn(files, entry)) throw Error('Missing embedded ESM entry');
    #|  modules.set('emoon:electron', factory + `
    #|    const call = globalThis.__emoonWindowCall;
    #|    delete globalThis.__emoonWindowCall;
    #|    const api = createElectronModule({
    #|      ...${JSON.stringify(options)},
    #|      appPath: '/emoon-app',
    #|      onHandle() { console.error('emoon: ipcMain.handle registered'); },
    #|      onCreateWindow({title, width, height}) {
    #|        const id = call(JSON.stringify(['create', title, width, height]));
    #|        if (id > 0) return id;
    #|        if (id < 0) throw Error('BrowserWindow creation failed');
    #|        console.error('emoon: BrowserWindow host unavailable');
    #|        process.exitCode = 1;
    #|        throw Error('BrowserWindow host unavailable');
    #|      },
    #|      onFileRevoked(id, enqueue) { call(id, enqueue); },
    #|      onLoadFile(id, file, preload, enqueue, current) {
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
    #|        // Only the owning Node worker sees enqueue.
    #|        const request = JSON.stringify(['loadFile', id, embeddedPath(String(file)), script]);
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
    #|    export const { app, BrowserWindow, ipcMain } = api;
    #|    export default api;
    #|  `);
    #|  registerHooks({
    #|    resolve(id, ctx, next) {
    #|      if (['node:path', 'node:events', 'node:os'].includes(id)) return next(id, ctx);
    #|      let url;
    #|      if (id === 'electron') url = 'emoon:electron';
    #|      else if (id === main) url = main;
    #|      else if (ctx.parentURL?.startsWith(root) && /^\.\.?\//.test(id))
    #|        url = new URL(id, ctx.parentURL).href;
    #|      if (!modules.has(url)) throw Error('Unsupported or missing embedded import');
    #|      return { url, format: 'module', shortCircuit: true };
    #|    },
    #|    load(url, ctx, next) {
    #|      if (!modules.has(url)) return next(url, ctx);
    #|      return { format: 'module', source: modules.get(url), shortCircuit: true };
    #|    }
    #|  });
    #|  createRequire('/emoon-app/bootstrap.cjs')(main);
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
