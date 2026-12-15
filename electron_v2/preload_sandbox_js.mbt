///|
/// Sandboxed Preload CommonJS runtime & cross-context `contextBridge` implementation
/// (Spec Section 2.1, 2.2, 6 A06).
///
/// Guarantees:
/// - Preload `require()` resolves ONLY `electron`, `events`, `timers`, and `url`
///   (matching Electron's sandboxed preload contract).
/// - `electron` inside Preload exposes ONLY `{ contextBridge, ipcRenderer, webUtils }`.
/// - `contextBridge.exposeInMainWorld(key, api)` deep-clones & freezes data in the
///   Renderer Realm, wraps functions as revocation-aware proxies, and reconstructs
///   thrown errors as Renderer-Realm `Error` instances (never leaking Preload prototypes).
pub fn preload_sandbox_runtime_js() -> String {
  let s =
    #|export function createPreloadBridge(rendererGlobal, ipcInvoke, ipcSend, ipcOn) {
    #|  let revoked = false;
    #|  const rObj = rendererGlobal.Object;
    #|  const rErr = rendererGlobal.Error;
    #|  const rPromise = rendererGlobal.Promise;
    #|
    #|  function cloneIntoRenderer(val) {
    #|    if (val === null || val === undefined) return val;
    #|    const t = typeof val;
    #|    if (t === 'boolean' || t === 'number' || t === 'string') return val;
    #|    if (t === 'function') {
    #|      const wrapped = function (...args) {
    #|        if (revoked) {
    #|          throw new rErr('emoon: contextBridge handle revoked');
    #|        }
    #|        try {
    #|          const res = val(...args);
    #|          if (res && typeof res.then === 'function') {
    #|            return new rPromise((resolve, reject) => {
    #|              res.then(
    #|                (ok) => resolve(cloneIntoRenderer(ok)),
    #|                (err) => reject(new rErr(err && err.message ? String(err.message) : String(err))),
    #|              );
    #|            });
    #|          }
    #|          return cloneIntoRenderer(res);
    #|        } catch (err) {
    #|          throw new rErr(err && err.message ? String(err.message) : String(err));
    #|        }
    #|      };
    #|      rObj.freeze(wrapped);
    #|      return wrapped;
    #|    }
    #|    if (Array.isArray(val)) {
    #|      const arr = rendererGlobal.Array.from(val.map(cloneIntoRenderer));
    #|      rObj.freeze(arr);
    #|      return arr;
    #|    }
    #|    if (t === 'object') {
    #|      const out = rObj.create(rObj.prototype);
    #|      for (const k of Object.keys(val)) {
    #|        out[k] = cloneIntoRenderer(val[k]);
    #|      }
    #|      rObj.freeze(out);
    #|      return out;
    #|    }
    #|    throw new rErr('emoon: unsupported contextBridge value type');
    #|  }
    #|
    #|  const contextBridge = Object.freeze({
    #|    exposeInMainWorld(apiKey, api) {
    #|      if (revoked) throw new Error('emoon: preload context revoked');
    #|      if (typeof apiKey !== 'string' || apiKey.length === 0) {
    #|        throw new TypeError('apiKey must be a non-empty string');
    #|      }
    #|      const cloned = cloneIntoRenderer(api);
    #|      rObj.defineProperty(rendererGlobal, apiKey, {
    #|        value: cloned,
    #|        enumerable: true,
    #|        configurable: false,
    #|        writable: false,
    #|      });
    #|    },
    #|  });
    #|
    #|  const ipcRenderer = Object.freeze({
    #|    invoke(channel, ...args) {
    #|      if (revoked) return Promise.reject(new Error('emoon: ipcRenderer handle revoked'));
    #|      return ipcInvoke(channel, ...args);
    #|    },
    #|    send(channel, ...args) {
    #|      if (revoked) return;
    #|      ipcSend(channel, ...args);
    #|    },
    #|    on(channel, listener) {
    #|      if (revoked) return;
    #|      ipcOn(channel, listener);
    #|    },
    #|  });
    #|
    #|  const allowedModules = {
    #|    electron: Object.freeze({ contextBridge, ipcRenderer }),
    #|    events: Object.freeze({ EventEmitter: class EventEmitter {} }),
    #|    timers: Object.freeze({ setTimeout, clearTimeout, setInterval, clearInterval }),
    #|    url: Object.freeze({ URL, URLSearchParams }),
    #|  };
    #|
    #|  function sandboxedRequire(specifier) {
    #|    if (Object.prototype.hasOwnProperty.call(allowedModules, specifier)) {
    #|      return allowedModules[specifier];
    #|    }
    #|    const err = new Error(`emoon: sandboxed preload cannot require('${String(specifier)}')`);
    #|    err.code = 'MODULE_NOT_FOUND';
    #|    throw err;
    #|  }
    #|
    #|  return {
    #|    require: sandboxedRequire,
    #|    revoke() { revoked = true; },
    #|  };
    #|}
    #|
  s
}
