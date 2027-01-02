///|
/// Main-process virtual `electron` module factory & ESM/CJS loader hook source.
///
/// Satisfies Spec Section 2.2 ("Main の require と ESM import の双方で electron を解決する")
/// and Section 4 ("未対応 API はモジュール名とスタックを添えて明示的に失敗させる。秘密値は記録しない").
pub fn electron_virtual_module_js() -> String {
  let s =
    #|import { execFile } from 'node:child_process';
    #|import { EventEmitter } from 'node:events';
    #|import { Readable } from 'node:stream';
    #|import { homedir, tmpdir } from 'node:os';
    #|import { dirname, isAbsolute, join, resolve } from 'node:path';
    #|import { fileURLToPath, pathToFileURL } from 'node:url';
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
    #|  const env = process.env;
    #|  const tag = (env.LC_ALL || env.LC_MESSAGES || env.LANG || "").split(/[.@]/)[0].replaceAll("_", "-");
    #|  const locale = String(hostBridge.locale || (/^[a-z]{2,3}(-[a-z0-9]{2,8})*$/i.test(tag) ? tag : "en-US"));
    #|  const userDataDir = hostBridge.userDataDir || join(tmpdir(), 'emoon-userdata');
    #|  const paths = new Map();
    #|  const pathNames = new Set(['home', 'appData', 'userData', 'sessionData', 'temp', 'exe',
    #|    'module', 'desktop', 'documents', 'downloads', 'music', 'pictures', 'videos',
    #|    'recent', 'logs', 'crashDumps', 'assets']);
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
    #|  // Main must be able to install its ready listener while the entry graph loads.
    #|  setImmediate(markReady);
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
    #|    removeAllListeners: (...a) => appEmitter.removeAllListeners(...a),
    #|    emit: (...a) => appEmitter.emit(...a),
    #|    whenReady: () => readyPromise,
    #|    isReady: () => readyResolved,
    #|    isPackaged: Boolean(hostBridge.isPackaged ?? true),
    #|    getVersion: () => String(hostBridge.appVersion || '0.0.0'),
    #|    getName: () => appName,
    #|    setName(n) { appName = String(n); },
    #|    get name() { return appName; },
    #|    set name(n) { appName = String(n); },
    #|    getAppPath: () => appPath,
    #|    getLocale: () => locale,
    #|    getPreferredSystemLanguages: () => Array.isArray(hostBridge.systemLanguages)
    #|      ? [...hostBridge.systemLanguages]
    #|      : [locale],
    #|    getSystemLocale: () => locale,
    #|    isInApplicationsFolder: () => true,
    #|    moveToApplicationsFolder: () => true,
    #|    getAppMetrics: () => [],
    #|    addRecentDocument() {},
    #|    clearRecentDocuments() {},
    #|    focus() {},
    #|    hide() {},
    #|    show() {},
    #|    setAppUserModelId() {},
    #|    getApplicationNameForProtocol: () => '',
    #|    getApplicationInfoForProtocol: async () => ({}),
    #|    setAboutPanelOptions(options) { aboutPanel = { ...(options || {}) }; },
    #|    showAboutPanel() {},
    #|    setUserTasks(tasks) { userTasks = Array.isArray(tasks) ? [...tasks] : []; },
    #|    getFileIcon: async () => makeNativeImage(0, 0),
    #|    createThumbnailFromPath: async () => makeNativeImage(0, 0),
    #|    setPath(name, value) {
    #|      if (typeof value !== 'string' || !isAbsolute(value) || value.includes('\0'))
    #|        throw Error('Path must be absolute');
    #|      if (!pathNames.has(name)) throw Error('Failed to set path');
    #|      paths.set(name, value);
    #|    },
    #|    getPath(name) {
    #|      if (paths.has(name)) return paths.get(name);
    #|      const profile = paths.get('userData') ?? userDataDir;
    #|      switch (name) {
    #|        case 'userData': return userDataDir;
    #|        case 'sessionData': return profile;
    #|        case 'logs': return hostBridge.logsDir || join(profile, 'logs');
    #|        case 'temp': return tmpdir();
    #|        case 'home': return homedir();
    #|        case 'appData': return userDataDir;
    #|        case 'exe':
    #|        case 'module': return process.execPath;
    #|        case 'crashDumps': return join(profile, 'Crashpad');
    #|        default: return join(userDataDir, String(name));
    #|      }
    #|    },
    #|    setAppLogsPath(value) {
    #|      if (value === undefined) paths.delete('logs');
    #|      else app.setPath('logs', value);
    #|    },
    #|    isDefaultProtocolClient: () => false,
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
    #|      isVisible: () => true,
    #|      bounce: () => 0,
    #|      cancelBounce() {},
    #|      setBadge() {},
    #|      getBadge: () => '',
    #|      setMenu() {},
    #|      setIcon() {},
    #|    },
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
    #|  const INTERNAL_IPC_PREFIX = 'emoon:internal:';
    #|  const RENDERER_RESOURCE_CHANNEL = 'emoon:internal:renderer-resource';
    #|  const RENDERER_SEND_CHANNEL = 'emoon:internal:renderer-send';
    #|  function isReservedIpcChannel(channel) {
    #|    return typeof channel === 'string' && channel.startsWith(INTERNAL_IPC_PREFIX);
    #|  }
    #|  function assertPublicIpcChannel(channel) {
    #|    if (isReservedIpcChannel(channel)) throw new Error(`IPC channel '${channel}' is reserved`);
    #|  }
    #|  const ipcMain = makeUnimplementedProxy('ipcMain', {
    #|    handle(channel, listener) {
    #|      assertPublicIpcChannel(channel);
    #|      if (ipcHandlers.has(channel)) throw new Error(`Attempted to register a second handler for '${channel}'`);
    #|      ipcHandlers.set(channel, listener);
    #|      hostBridge.onHandle?.();
    #|    },
    #|    handleOnce(channel, listener) {
    #|      assertPublicIpcChannel(channel);
    #|      ipcHandlers.set(channel, (...args) => { ipcHandlers.delete(channel); return listener(...args); });
    #|    },
    #|    removeHandler(channel) { ipcHandlers.delete(channel); },
    #|    emit(channel, ...args) {
    #|      assertPublicIpcChannel(channel);
    #|      return ipcEmitter.emit(channel, ...args);
    #|    },
    #|    listeners(channel) { return ipcEmitter.listeners(channel); },
    #|    listenerCount(channel) { return ipcEmitter.listenerCount(channel); },
    #|    on(channel, fn) {
    #|      assertPublicIpcChannel(channel);
    #|      ipcEmitter.on(channel, fn);
    #|      return ipcMain;
    #|    },
    #|    once(channel, fn) {
    #|      assertPublicIpcChannel(channel);
    #|      ipcEmitter.once(channel, fn);
    #|      return ipcMain;
    #|    },
    #|    off(channel, fn) {
    #|      ipcEmitter.off(channel, fn);
    #|      return ipcMain;
    #|    },
    #|    removeListener(channel, fn) {
    #|      ipcEmitter.removeListener(channel, fn);
    #|      return ipcMain;
    #|    },
    #|    removeAllListeners(channel) {
    #|      if (channel === undefined) ipcEmitter.removeAllListeners();
    #|      else ipcEmitter.removeAllListeners(channel);
    #|      return ipcMain;
    #|    },
    #|    async _invoke(channel, event, ...args) {
    #|      const fn = ipcHandlers.get(channel);
    #|      if (!fn) throw new Error(`No handler registered for '${channel}'`);
    #|      return await fn(event, ...args);
    #|    },
    #|    _sendSync(windowId, channel, argsJson) {
    #|      assertPublicIpcChannel(channel);
    #|      const args = JSON.parse(String(argsJson));
    #|      if (!Array.isArray(args)) throw TypeError('Invalid IPC arguments');
    #|      let senderWin = null;
    #|      for (const w of windows) {
    #|        if (w.id === Number(windowId)) { senderWin = w; break; }
    #|      }
    #|      const senderWc = senderWin ? senderWin.webContents : null;
    #|      const event = {
    #|        type: 'frame',
    #|        processId: senderWc ? senderWc.mainFrame.processId : 0,
    #|        frameId: senderWc ? senderWc.mainFrame.routingId : 0,
    #|        sender: senderWc,
    #|        senderFrame: senderWc ? senderWc.mainFrame : null,
    #|        ports: [],
    #|        returnValue: undefined,
    #|        reply(replyChannel, ...replyArgs) {
    #|          if (senderWc) senderWc.send(replyChannel, ...replyArgs);
    #|        },
    #|      };
    #|      ipcEmitter.emit(channel, event, ...args);
    #|      if (event.returnValue === undefined) return 'undefined';
    #|      const json = JSON.stringify(event.returnValue);
    #|      return json === undefined ? 'undefined' : json;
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
    #|  function navigationError(code, message) {
    #|    const error = Error(message);
    #|    error.code = code;
    #|    return error;
    #|  }
    #|  function parseRendererSendRequest(input) {
    #|    if (!input || typeof input !== 'object' || Array.isArray(input)) {
    #|      throw TypeError('Invalid renderer send request');
    #|    }
    #|    const fields = Object.keys(input);
    #|    if (fields.length !== 2 || !fields.includes('channel') || !fields.includes('args')) {
    #|      throw TypeError('Invalid renderer send request');
    #|    }
    #|    const channel = input.channel;
    #|    if (typeof channel !== 'string' || !channel || channel.length > 256 || isReservedIpcChannel(channel)) {
    #|      throw Error('IPC denied');
    #|    }
    #|    if (!Array.isArray(input.args)) throw TypeError('Invalid renderer send request');
    #|    return { channel, args: input.args };
    #|  }
    #|  /* socket-owner */
    #|  /* emoon-nav-webrequest-start */
    #|  const NAVIGATION_BODY_LIMIT = 8 * 1024 * 1024;
    #|  const NAVIGATION_RESOURCE_LIMIT = 64;
    #|  const NAVIGATION_TOTAL_LIMIT = 24 * 1024 * 1024;
    #|  const RENDERER_FETCH_BODY_LIMIT = 16 * 1024;
    #|  const RENDERER_FETCH_BODY_BASE64_LIMIT = Math.ceil(RENDERER_FETCH_BODY_LIMIT / 3) * 4;
    #|  const RENDERER_FETCH_HEADER_COUNT_LIMIT = 32;
    #|  const RENDERER_FETCH_HEADER_TOTAL_LIMIT = 8 * 1024;
    #|  const HTTP_TOKEN_RE = /^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$/;
    #|  function validRendererHeaderValue(value) {
    #|    if (typeof value !== 'string' || value.length > 4096) return false;
    #|    for (let i = 0; i < value.length; i++) {
    #|      const code = value.charCodeAt(i);
    #|      if ((code < 32 && code !== 9) || code === 127) return false;
    #|    }
    #|    return true;
    #|  }
    #|  function forbiddenRendererRequestHeader(name) {
    #|    const key = String(name).toLowerCase();
    #|    return key === 'accept-charset' || key === 'accept-encoding' ||
    #|      key === 'access-control-request-headers' || key === 'access-control-request-method' ||
    #|      key === 'connection' || key === 'content-length' || key === 'cookie' ||
    #|      key === 'cookie2' || key === 'date' || key === 'dnt' || key === 'expect' ||
    #|      key === 'host' || key === 'keep-alive' || key === 'origin' || key === 'referer' ||
    #|      key === 'te' || key === 'trailer' || key === 'transfer-encoding' ||
    #|      key === 'upgrade' || key === 'via' || key.startsWith('proxy-') || key.startsWith('sec-');
    #|  }
    #|  function validateRendererRequestMethod(method) {
    #|    return typeof method === 'string' && method.length <= 32 && HTTP_TOKEN_RE.test(method) &&
    #|      method !== 'CONNECT' && method !== 'TRACE' && method !== 'TRACK';
    #|  }
    #|  function validateRendererRequestHeaders(input) {
    #|    if (input === undefined) return [];
    #|    if (!Array.isArray(input) || input.length > RENDERER_FETCH_HEADER_COUNT_LIMIT) {
    #|      throw TypeError('Invalid renderer fetch headers');
    #|    }
    #|    const headers = [];
    #|    let total = 0;
    #|    for (const pair of input) {
    #|      if (!Array.isArray(pair) || pair.length !== 2 ||
    #|          typeof pair[0] !== 'string' || typeof pair[1] !== 'string') {
    #|        throw TypeError('Invalid renderer fetch headers');
    #|      }
    #|      const name = pair[0].toLowerCase();
    #|      const value = pair[1];
    #|      if (!HTTP_TOKEN_RE.test(name) || name.length > 128 || forbiddenRendererRequestHeader(name)) {
    #|        throw TypeError('Forbidden renderer fetch header');
    #|      }
    #|      if (!validRendererHeaderValue(value)) throw TypeError('Invalid renderer fetch header value');
    #|      total += name.length + value.length;
    #|      if (total > RENDERER_FETCH_HEADER_TOTAL_LIMIT) throw TypeError('Renderer fetch headers are too large');
    #|      headers.push([name, value]);
    #|    }
    #|    return headers;
    #|  }
    #|  function validateRendererRequestBody(input, method) {
    #|    if (input.hasBody !== undefined && typeof input.hasBody !== 'boolean') {
    #|      throw TypeError('Invalid renderer fetch body');
    #|    }
    #|    const hasBody = input.hasBody === true;
    #|    const bodyBase64 = input.bodyBase64 === undefined ? '' : input.bodyBase64;
    #|    const byteLength = input.byteLength === undefined ? 0 : Number(input.byteLength);
    #|    if (typeof bodyBase64 !== 'string' || bodyBase64.length > RENDERER_FETCH_BODY_BASE64_LIMIT ||
    #|        !Number.isSafeInteger(byteLength) || byteLength < 0 || byteLength > RENDERER_FETCH_BODY_LIMIT) {
    #|      throw TypeError('Renderer fetch body is too large or invalid');
    #|    }
    #|    if (!hasBody) {
    #|      if (bodyBase64 !== '' || byteLength !== 0) throw TypeError('Invalid renderer fetch body');
    #|      return { hasBody: false, bytes: new Uint8Array(0) };
    #|    }
    #|    if (method === 'GET' || method === 'HEAD') throw TypeError('Invalid renderer fetch body');
    #|    const bytes = decodeBase64(bodyBase64);
    #|    if (bytes.length !== byteLength) throw TypeError('Invalid renderer fetch body');
    #|    return { hasBody: true, bytes };
    #|  }
    #|  function forbiddenRendererResponseHeader(name) {
    #|    const key = String(name).toLowerCase();
    #|    return key === 'set-cookie' || key === 'set-cookie2' || key === 'connection' ||
    #|      key === 'keep-alive' || key === 'proxy-authenticate' || key === 'proxy-authorization' ||
    #|      key === 'te' || key === 'trailer' || key === 'transfer-encoding' ||
    #|      key === 'upgrade' || key === 'content-length' || key === 'content-encoding';
    #|  }
    #|  function filterRendererResponseHeaders(input) {
    #|    const out = Object.create(null);
    #|    for (const key of Object.keys(input || {})) {
    #|      if (!forbiddenRendererResponseHeader(key)) out[key] = input[key];
    #|    }
    #|    return out;
    #|  }
    #|  function navigationParts(target) {
    #|    const parsed = new URL(String(target));
    #|    const origin = parsed.host ? `${parsed.protocol}//${parsed.host}` : 'null';
    #|    return {
    #|      parsed,
    #|      url: parsed.href,
    #|      origin,
    #|      protocol: parsed.protocol,
    #|      host: parsed.host,
    #|      hostname: parsed.hostname,
    #|      port: parsed.port,
    #|      pathname: parsed.pathname,
    #|      search: parsed.search,
    #|      hash: parsed.hash,
    #|    };
    #|  }
    #|  function copyBodyBytes(value) {
    #|    if (value instanceof ArrayBuffer) return new Uint8Array(value.slice(0));
    #|    if (ArrayBuffer.isView(value)) {
    #|      return new Uint8Array(value.buffer.slice(value.byteOffset, value.byteOffset + value.byteLength));
    #|    }
    #|    return null;
    #|  }
    #|  function appendBodyChunk(chunks, chunk) {
    #|    let bytes = copyBodyBytes(chunk);
    #|    if (!bytes && typeof chunk === 'string') bytes = new TextEncoder().encode(chunk);
    #|    if (!bytes) throw TypeError('Unsupported protocol response body chunk');
    #|    chunks.push(bytes);
    #|    return bytes.length;
    #|  }
    #|  async function bodyToBytes(body) {
    #|    if (body === undefined || body === null) return new Uint8Array(0);
    #|    const direct = copyBodyBytes(body);
    #|    if (direct) return direct;
    #|    if (typeof body === 'string') return new TextEncoder().encode(body);
    #|    if (typeof body.arrayBuffer === 'function') {
    #|      return new Uint8Array(await body.arrayBuffer());
    #|    }
    #|    const chunks = [];
    #|    let total = 0;
    #|    if (body && typeof body.getReader === 'function') {
    #|      const reader = body.getReader();
    #|      while (true) {
    #|        const part = await reader.read();
    #|        if (part.done) break;
    #|        total += appendBodyChunk(chunks, part.value);
    #|        if (total > NAVIGATION_BODY_LIMIT) throw navigationError('ERR_INVALID_RESPONSE', 'Protocol response body is too large');
    #|      }
    #|    } else if (body && typeof body[Symbol.asyncIterator] === 'function') {
    #|      for await (const chunk of body) {
    #|        total += appendBodyChunk(chunks, chunk);
    #|        if (total > NAVIGATION_BODY_LIMIT) throw navigationError('ERR_INVALID_RESPONSE', 'Protocol response body is too large');
    #|      }
    #|    } else {
    #|      throw TypeError('Unsupported protocol response body');
    #|    }
    #|    const out = new Uint8Array(total);
    #|    let offset = 0;
    #|    for (const chunk of chunks) {
    #|      out.set(chunk, offset);
    #|      offset += chunk.length;
    #|    }
    #|    return out;
    #|  }
    #|  function encodeBase64(bytes) {
    #|    const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    #|    const parts = [];
    #|    let chunk = '';
    #|    for (let i = 0; i < bytes.length; i += 3) {
    #|      const a = bytes[i];
    #|      const hasB = i + 1 < bytes.length;
    #|      const hasC = i + 2 < bytes.length;
    #|      const b = hasB ? bytes[i + 1] : 0;
    #|      const c = hasC ? bytes[i + 2] : 0;
    #|      chunk += alphabet[a >> 2]
    #|        + alphabet[((a & 3) << 4) | (b >> 4)]
    #|        + (hasB ? alphabet[((b & 15) << 2) | (c >> 6)] : '=')
    #|        + (hasC ? alphabet[c & 63] : '=');
    #|      if (chunk.length >= 4096) { parts.push(chunk); chunk = ''; }
    #|    }
    #|    if (chunk.length > 0) parts.push(chunk);
    #|    return parts.join('');
    #|  }
    #|  function normalizeHeaderMap(input) {
    #|    const out = Object.create(null);
    #|    if (!input) return out;
    #|    const put = (key, value) => {
    #|      if (typeof key !== 'string' || !key) return;
    #|      const text = Array.isArray(value) ? value.map(String).join(', ') : String(value);
    #|      out[key.toLowerCase()] = text;
    #|    };
    #|    if (typeof input.forEach === 'function') {
    #|      input.forEach((value, key) => put(key, value));
    #|    } else if (typeof input === 'object') {
    #|      for (const [key, value] of Object.entries(input)) put(key, value);
    #|    }
    #|    return out;
    #|  }
    #|  async function normalizeProtocolResponse(value) {
    #|    if (!value || typeof value !== 'object') {
    #|      throw navigationError('ERR_INVALID_RESPONSE', 'Protocol handler did not return a response object');
    #|    }
    #|    let status;
    #|    let headers;
    #|    let bytes;
    #|    const statusText = typeof value.statusText === 'string' ? value.statusText : '';
    #|    if (typeof value._bodyB64 === 'string' && typeof value._bodyByteLength === 'number' && value.headers && !value.bodyUsed) {
    #|      status = Number(value.status);
    #|      headers = normalizeHeaderMap(value.headers);
    #|      if (!Number.isInteger(status) || status < 100 || status > 599) {
    #|        throw navigationError('ERR_INVALID_RESPONSE', 'Protocol response status is invalid');
    #|      }
    #|      const byteLen = value._bodyByteLength;
    #|      if (!Number.isInteger(byteLen) || byteLen < 0 || byteLen > NAVIGATION_BODY_LIMIT) {
    #|        throw navigationError('ERR_INVALID_RESPONSE', 'Protocol response body is too large');
    #|      }
    #|      const b64 = value._bodyB64;
    #|      const maxB64Len = Math.ceil(NAVIGATION_BODY_LIMIT / 3) * 4;
    #|      if (b64.length > maxB64Len) {
    #|        throw navigationError('ERR_INVALID_RESPONSE', 'Protocol response body is too large');
    #|      }
    #|      const decodedLen = validateBase64Strict(b64);
    #|      if (decodedLen < 0 || decodedLen !== byteLen) {
    #|        throw navigationError('ERR_INVALID_RESPONSE', 'Invalid protocol body encoding');
    #|      }
    #|      if (typeof value._markBodyUsed === 'function') {
    #|        value._markBodyUsed();
    #|      } else {
    #|        try { value.bodyUsed = true; } catch {}
    #|      }
    #|      return {
    #|        status,
    #|        headers,
    #|        statusText,
    #|        bodyBase64: b64,
    #|        byteLength: byteLen,
    #|      };
    #|    }
    #|    if (typeof value.arrayBuffer === 'function' && value.headers) {
    #|      status = Number(value.status);
    #|      headers = normalizeHeaderMap(value.headers);
    #|      bytes = new Uint8Array(await value.arrayBuffer());
    #|    } else {
    #|      status = Number(value.status ?? value.statusCode ?? 200);
    #|      headers = normalizeHeaderMap(value.headers);
    #|      const contentType = value.mimeType ?? value.contentType;
    #|      if (contentType !== undefined && headers['content-type'] === undefined) {
    #|        headers['content-type'] = String(contentType);
    #|      }
    #|      bytes = await bodyToBytes(value.body ?? value.data);
    #|    }
    #|    if (!Number.isInteger(status) || status < 100 || status > 599) {
    #|      throw navigationError('ERR_INVALID_RESPONSE', 'Protocol response status is invalid');
    #|    }
    #|    if (bytes.length > NAVIGATION_BODY_LIMIT) {
    #|      throw navigationError('ERR_INVALID_RESPONSE', 'Protocol response body is too large');
    #|    }
    #|    return {
    #|      status,
    #|      headers,
    #|      statusText,
    #|      bodyBase64: encodeBase64(bytes),
    #|      byteLength: bytes.length,
    #|    };
    #|  }
    #|  function decodeHtmlEntities(text) {
    #|    return String(text)
    #|      .replace(/&quot;/g, '"')
    #|      .replace(/&#39;/g, "'")
    #|      .replace(/&lt;/g, '<')
    #|      .replace(/&gt;/g, '>')
    #|      .replace(/&amp;/g, '&');
    #|  }
    #|  function parseTagAttributes(text) {
    #|    const attrs = Object.create(null);
    #|    const re = /([A-Za-z_][A-Za-z0-9_.:-]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))/g;
    #|    let match;
    #|    while ((match = re.exec(text))) {
    #|      attrs[match[1].toLowerCase()] = decodeHtmlEntities(match[2] ?? match[3] ?? match[4] ?? '');
    #|    }
    #|    return attrs;
    #|  }
    #|  function scanHtmlResourceReferences(html) {
    #|    const source = String(html).replace(/<!--[\s\S]*?-->/g, '');
    #|    const out = [];
    #|    const scriptRe = /<script\b([^>]*)>([\s\S]*?)<\/script\s*>/gi;
    #|    let match;
    #|    while ((match = scriptRe.exec(source))) {
    #|      const attrs = parseTagAttributes(match[1]);
    #|      const type = String(attrs.type || '').trim().toLowerCase();
    #|      const kind = type === 'module' ? 'module' : 'script';
    #|      if (attrs.src) out.push({ reference: attrs.src, kind });
    #|      else if (match[2] && match[2].trim()) out.push({ inline: match[2], kind });
    #|    }
    #|    const selfClosingScriptRe = /<script\b([^>]*)\/\s*>/gi;
    #|    while ((match = selfClosingScriptRe.exec(source))) {
    #|      const attrs = parseTagAttributes(match[1]);
    #|      if (attrs.src) {
    #|        const type = String(attrs.type || '').trim().toLowerCase();
    #|        out.push({ reference: attrs.src, kind: type === 'module' ? 'module' : 'script' });
    #|      }
    #|    }
    #|    const linkRe = /<link\b([^>]*)\/?\s*>/gi;
    #|    while ((match = linkRe.exec(source))) {
    #|      const attrs = parseTagAttributes(match[1]);
    #|      if (attrs.href && String(attrs.rel || '').toLowerCase().split(/\s+/).includes('stylesheet')) {
    #|        out.push({ reference: attrs.href, kind: 'css' });
    #|      }
    #|    }
    #|    const styleRe = /<style\b[^>]*>([\s\S]*?)<\/style\s*>/gi;
    #|    while ((match = styleRe.exec(source))) {
    #|      if (match[1] && match[1].trim()) out.push({ inline: match[1], kind: 'css' });
    #|    }
    #|    return out;
    #|  }
    #|  function scanCssImports(source) {
    #|    const text = String(source);
    #|    let hasImport = false;
    #|    let idx = text.indexOf('@');
    #|    while (idx >= 0 && idx + 7 <= text.length) {
    #|      if (text.slice(idx + 1, idx + 7).toLowerCase() === 'import') {
    #|        hasImport = true;
    #|        break;
    #|      }
    #|      idx = text.indexOf('@', idx + 1);
    #|    }
    #|    if (!hasImport) return [];
    #|    const out = [];
    #|    const re = /@import\s+(?:url\(\s*)?["']?([^"')\s;]+)["']?\s*\)?\s*;/gi;
    #|    let match;
    #|    while ((match = re.exec(text))) {
    #|      if (!out.includes(match[1])) out.push(match[1]);
    #|    }
    #|    return out;
    #|  }
    #|  function scanJsImports(source) {
    #|    const text = String(source);
    #|    if (typeof globalThis.__emoonScanJsImports === 'function') {
    #|      return JSON.parse(globalThis.__emoonScanJsImports(text));
    #|    }
    #|    const out = [];
    #|    const add = (specifier) => {
    #|      if (specifier && !out.includes(specifier)) out.push(specifier);
    #|    };
    #|    let match;
    #|    const staticRe = /(?:^|[;\s])(?:import|export)\s+[^'";]+?\s+from\s*['"]([^'"]+)['"]/g;
    #|    while ((match = staticRe.exec(text))) add(match[1]);
    #|    const sideEffectRe = /(?:^|[;\s])import\s*['"]([^'"]+)['"]/g;
    #|    while ((match = sideEffectRe.exec(text))) add(match[1]);
    #|    const dynamicRe = /\bimport\s*\(\s*['"]([^'"]+)['"]\s*\)/g;
    #|    while ((match = dynamicRe.exec(text))) add(match[1]);
    #|    return out;
    #|  }
    #|  async function fetchProtocolResponse(url, requestData) {
    #|    const parts = navigationParts(url);
    #|    const scheme = parts.protocol.endsWith(':') ? parts.protocol.slice(0, -1) : parts.protocol;
    #|    const handler = protocolHandlers.get(scheme);
    #|    if (typeof handler !== 'function') {
    #|      throw navigationError('ERR_UNKNOWN_URL_SCHEME', `No protocol handler registered for scheme '${scheme}'`);
    #|    }
    #|    const method = requestData && typeof requestData.method === 'string' ? requestData.method : 'GET';
    #|    const headers = requestData && Array.isArray(requestData.headers) ? requestData.headers : [];
    #|    if (typeof Request !== 'function' || typeof Headers !== 'function') {
    #|      throw navigationError('ERR_INVALID_RESPONSE', 'Fetch Request API is unavailable');
    #|    }
    #|    const init = { method, headers: new Headers(headers) };
    #|    if (requestData && requestData.hasBody === true) init.body = requestData.bytes;
    #|    const request = new Request(parts.url, init);
    #|    return normalizeProtocolResponse(await handler(request));
    #|  }
    #|  async function handleRendererResourceRequest(input, job, windowId, wcId) {
    #|    if (!input || typeof input !== 'object' || Array.isArray(input)) {
    #|      throw TypeError('Invalid renderer resource request');
    #|    }
    #|    const nativeDocument = job && typeof job.nativeDocument === 'string' ? job.nativeDocument : '';
    #|    if (!nativeDocument || String(input.document) !== nativeDocument ||
    #|        Number(input.window) !== Number(windowId)) {
    #|      throw Error('IPC denied');
    #|    }
    #|    const id = Number(input.id);
    #|    const kind = String(input.kind || '');
    #|    const reference = String(input.reference || '');
    #|    const baseUrl = String(input.baseUrl || '');
    #|    if (kind === 'ws') {
    #|      if (!Number.isSafeInteger(id) || id < 1 || reference.length > 24000) throw Error('Invalid socket request');
    #|      const origin = navigationParts(baseUrl).origin;
    #|      const command = JSON.parse(reference);
    #|      const op = ['open','poll','send','close'].includes(command?.op) ? command.op : 'invalid';
    #|      if (ipcDiagnostics) console.error(`emoon: transport ws-start ${op}`);
    #|      const result = await emoonSocketCommand(command, windowId, nativeDocument, wcId, origin).catch(error => {
    #|        if (ipcDiagnostics) {
    #|          const known = ["EMOON_WS_INVALID_COMMAND","EMOON_WS_REVOKED","EMOON_WS_UNKNOWN_SOCKET","EMOON_WS_DENIED","EMOON_WS_COMMAND_TOO_LARGE","EMOON_WS_HEADERS_DENIED","EMOON_WS_HOOK_FAILED","EMOON_WS_OPEN_FAILED","EMOON_WS_INVALID_STATE","EMOON_WS_SEND_FAILED","EMOON_WS_CLOSE_FAILED","EMOON_WS_POLL_PENDING","EMOON_WS_TIMER_UNAVAILABLE","EMOON_WS_DUPLICATE_SOCKET","EMOON_WS_TOO_MANY_SOCKETS"];
    #|          console.error('emoon: transport ws-failure', known.includes(error?.code) ? error.code : 'unknown', 'code=' + String(error && error.code || '') + ' msg=' + String(error && error.message || error) + ' url=' + String(command && command.url || '') + ' base=' + String(baseUrl || ''));
    #|        }
    #|        throw error;
    #|      });
    #|      if (ipcDiagnostics) {
    #|        for (const event of result.events || []) {
    #|          if (['open','message','error','close'].includes(event.type)) {
    #|            console.error(`emoon: transport ws-event ${event.type} code=${Number(event.code)||0} length=${event.data?.length||0} data=${event.type === 'error' ? String(event.data || '') : ''}`);
    #|          }
    #|        }
    #|      }
    #|      return result;
    #|    }
    #|    const method = String(input.method || 'GET').toUpperCase();
    #|    if (!Number.isSafeInteger(id) || id < 1 ||
    #|        (kind !== 'script' && kind !== 'fetch') ||
    #|        !reference || reference.length > 4096 || !baseUrl || baseUrl.length > 4096) {
    #|      throw TypeError('Invalid renderer resource request');
    #|    }
    #|    if (!validateRendererRequestMethod(method)) throw TypeError('Invalid renderer fetch method');
    #|    const headers = validateRendererRequestHeaders(input.headers);
    #|    const requestBody = validateRendererRequestBody(input, method);
    #|    if (kind === 'script' && (method !== 'GET' || headers.length !== 0 || requestBody.hasBody)) {
    #|      throw TypeError('Invalid renderer script request');
    #|    }
    #|    let base;
    #|    let resolved;
    #|    try {
    #|      base = navigationParts(baseUrl);
    #|      resolved = navigationParts(new URL(reference, base.url).href);
    #|    } catch {
    #|      throw navigationError('ERR_INVALID_URL', 'Renderer resource URL is invalid');
    #|    }
    #|    if (!base.host || !resolved.host || resolved.protocol !== base.protocol || resolved.host !== base.host) {
    #|      throw navigationError('ERR_ACCESS_DENIED', 'Renderer resource is not same-origin');
    #|    }
    #|    const scheme = resolved.protocol.endsWith(':') ? resolved.protocol.slice(0, -1) : resolved.protocol;
    #|    if (scheme === 'http' || scheme === 'https' || scheme === 'file' || scheme === 'about' ||
    #|        scheme === 'data' || scheme === 'blob' || scheme === 'javascript' || scheme === 'mailto') {
    #|      throw navigationError('ERR_ACCESS_DENIED', 'Renderer resource scheme is not a custom protocol');
    #|    }
    #|    const response = await fetchProtocolResponse(resolved.url, {
    #|      method,
    #|      headers,
    #|      hasBody: requestBody.hasBody,
    #|      bytes: requestBody.bytes,
    #|    });
    #|    if (ipcDiagnostics) console.error(`emoon: transport resource status=${response.status} bytes=${response.byteLength}`);
    #|    return {
    #|      id,
    #|      kind,
    #|      url: resolved.url,
    #|      status: response.status,
    #|      statusText: response.statusText,
    #|      headers: filterRendererResponseHeaders(response.headers),
    #|      bodyBase64: response.bodyBase64,
    #|      byteLength: response.byteLength,
    #|    };
    #|  }
    #|  const B64_DECODE_LUT = new Int16Array(128).fill(-1);
    #|  {
    #|    const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    #|    for (let i = 0; i < alphabet.length; i++) B64_DECODE_LUT[alphabet.charCodeAt(i)] = i;
    #|  }
    #|  function validateBase64Strict(clean) {
    #|    if (typeof clean !== 'string' || clean.length % 4 !== 0) return -1;
    #|    if (typeof globalThis.__emoonValidateBase64Strict === 'function') {
    #|      return Number(globalThis.__emoonValidateBase64Strict(clean));
    #|    }
    #|    let decodedLen = 0;
    #|    for (let i = 0; i < clean.length; i += 4) {
    #|      const isLast = i + 4 === clean.length;
    #|      const c0 = clean.charCodeAt(i);
    #|      const c1 = clean.charCodeAt(i + 1);
    #|      const c2 = clean.charCodeAt(i + 2);
    #|      const c3 = clean.charCodeAt(i + 3);
    #|      if (!isLast && (c2 === 61 || c3 === 61)) return -1;
    #|      if (c2 === 61 && c3 !== 61) return -1;
    #|      const v0 = c0 < 128 ? B64_DECODE_LUT[c0] : -1;
    #|      const v1 = c1 < 128 ? B64_DECODE_LUT[c1] : -1;
    #|      const v2 = c2 === 61 ? 0 : (c2 < 128 ? B64_DECODE_LUT[c2] : -1);
    #|      const v3 = c3 === 61 ? 0 : (c3 < 128 ? B64_DECODE_LUT[c3] : -1);
    #|      if (v0 < 0 || v1 < 0 || (c2 !== 61 && v2 < 0) || (c3 !== 61 && v3 < 0)) return -1;
    #|      if (c2 === 61 && (v1 & 0x0f) !== 0) return -1;
    #|      if (c3 === 61 && (v2 & 0x03) !== 0) return -1;
    #|      decodedLen += 1 + (c2 !== 61 ? 1 : 0) + (c3 !== 61 ? 1 : 0);
    #|    }
    #|    return decodedLen;
    #|  }
    #|  function decodeBase64(text) {
    #|    const clean = String(text).replace(/\s+/g, '');
    #|    if (clean.length % 4 !== 0) throw navigationError('ERR_INVALID_RESPONSE', 'Invalid protocol body encoding');
    #|    const out = new Uint8Array((clean.length / 4) * 3);
    #|    let off = 0;
    #|    for (let i = 0; i < clean.length; i += 4) {
    #|      const isLast = i + 4 === clean.length;
    #|      const c0 = clean.charCodeAt(i);
    #|      const c1 = clean.charCodeAt(i + 1);
    #|      const c2 = clean.charCodeAt(i + 2);
    #|      const c3 = clean.charCodeAt(i + 3);
    #|      if (!isLast && (c2 === 61 || c3 === 61)) {
    #|        throw navigationError('ERR_INVALID_RESPONSE', 'Invalid protocol body encoding');
    #|      }
    #|      if (c2 === 61 && c3 !== 61) {
    #|        throw navigationError('ERR_INVALID_RESPONSE', 'Invalid protocol body encoding');
    #|      }
    #|      const v0 = c0 < 128 ? B64_DECODE_LUT[c0] : -1;
    #|      const v1 = c1 < 128 ? B64_DECODE_LUT[c1] : -1;
    #|      const v2 = c2 === 61 ? 0 : (c2 < 128 ? B64_DECODE_LUT[c2] : -1);
    #|      const v3 = c3 === 61 ? 0 : (c3 < 128 ? B64_DECODE_LUT[c3] : -1);
    #|      if (v0 < 0 || v1 < 0 || (c2 !== 61 && v2 < 0) || (c3 !== 61 && v3 < 0)) {
    #|        throw navigationError('ERR_INVALID_RESPONSE', 'Invalid protocol body encoding');
    #|      }
    #|      out[off++] = (v0 << 2) | (v1 >> 4);
    #|      if (c2 !== 61) out[off++] = ((v1 & 15) << 4) | (v2 >> 2);
    #|      if (c3 !== 61) out[off++] = ((v2 & 3) << 6) | v3;
    #|    }
    #|    return off === out.length ? out : out.subarray(0, off);
    #|  }
    #|  function responseText(response) {
    #|    if (typeof globalThis.__emoonBase64ToUtf8 === 'function') {
    #|      const raw = String(response.bodyBase64);
    #|      if (validateBase64Strict(raw) >= 0) {
    #|        return globalThis.__emoonBase64ToUtf8(raw);
    #|      }
    #|      const clean = raw.replace(/\s+/g, '');
    #|      if (validateBase64Strict(clean) < 0) {
    #|        throw navigationError('ERR_INVALID_RESPONSE', 'Invalid protocol body encoding');
    #|      }
    #|      return globalThis.__emoonBase64ToUtf8(clean);
    #|    }
    #|    return new TextDecoder('utf-8').decode(decodeBase64(response.bodyBase64));
    #|  }
    #|  async function collectNavigationBundle(target) {
    #|    const t0 = Date.now();
    #|    const initial = navigationParts(target);
    #|    if (ipcDiagnostics) {
    #|      console.error(`emoon: navigation-bundle-start origin=${JSON.stringify(initial.origin)} path=${JSON.stringify(initial.pathname)}`);
    #|    }
    #|    const main = await fetchProtocolResponse(initial.url);
    #|    if (ipcDiagnostics) {
    #|      console.error(`emoon: navigation-bundle-main status=${main.status} bytes=${main.byteLength} ms=${Date.now() - t0}`);
    #|    }
    #|    const html = responseText(main);
    #|    const resources = [];
    #|    const seenEdges = new Set();
    #|    const fetched = new Map();
    #|    const scannedUrls = new Set();
    #|    const work = [];
    #|    let totalBytes = main.byteLength;
    #|    const enqueue = (parent, reference, kind) => {
    #|      if (typeof reference !== 'string' || !reference || reference.startsWith('#')) return;
    #|      if (/^(?:javascript|data|blob|mailto):/i.test(reference)) return;
    #|      let resolved;
    #|      try {
    #|        resolved = new URL(reference, parent).href;
    #|      } catch {
    #|        return;
    #|      }
    #|      let parts;
    #|      try {
    #|        parts = navigationParts(resolved);
    #|      } catch {
    #|        return;
    #|      }
    #|      const scheme = parts.protocol.endsWith(':') ? parts.protocol.slice(0, -1) : parts.protocol;
    #|      if (!protocolHandlers.has(scheme)) return;
    #|      const key = `${parent}\n${reference}`;
    #|      if (seenEdges.has(key)) return;
    #|      if (seenEdges.size >= NAVIGATION_RESOURCE_LIMIT) {
    #|        throw navigationError('ERR_INVALID_RESPONSE', 'Navigation resource limit exceeded');
    #|      }
    #|      seenEdges.add(key);
    #|      work.push({ parent, reference, url: parts.url, kind });
    #|    };
    #|    for (const item of scanHtmlResourceReferences(html)) {
    #|      if (item.reference) {
    #|        enqueue(initial.url, item.reference, item.kind);
    #|      } else if (item.inline) {
    #|        const imports = item.kind === 'css' ? scanCssImports(item.inline) : scanJsImports(item.inline);
    #|        for (const specifier of imports) enqueue(initial.url, specifier, item.kind === 'css' ? 'css' : 'script');
    #|      }
    #|    }
    #|    for (let index = 0; index < work.length; index++) {
    #|      const item = work[index];
    #|      let entry = fetched.get(item.url);
    #|      if (!entry) {
    #|        let response;
    #|        try {
    #|          response = await fetchProtocolResponse(item.url);
    #|        } catch {
    #|          continue;
    #|        }
    #|        totalBytes += response.byteLength;
    #|        if (totalBytes > NAVIGATION_TOTAL_LIMIT) {
    #|          throw navigationError('ERR_INVALID_RESPONSE', 'Navigation resources are too large');
    #|        }
    #|        entry = { response, imports: [], kind: item.kind };
    #|        fetched.set(item.url, entry);
    #|      }
    #|      if (!scannedUrls.has(item.url)) {
    #|        scannedUrls.add(item.url);
    #|        const text = responseText(entry.response);
    #|        entry.imports = entry.kind === 'css' ? scanCssImports(text) : scanJsImports(text);
    #|        for (const specifier of entry.imports) {
    #|          enqueue(item.url, specifier, entry.kind === 'css' ? 'css' : 'script');
    #|        }
    #|        if (ipcDiagnostics) {
    #|          console.error(`emoon: navigation-bundle-item idx=${index} kind=${item.kind} path=${JSON.stringify(navigationParts(item.url).pathname)} bytes=${entry.response.byteLength} imports=${entry.imports.length} ms=${Date.now() - t0}`);
    #|        }
    #|      }
    #|      resources.push({
    #|        parent: item.parent,
    #|        reference: item.reference,
    #|        url: item.url,
    #|        status: entry.response.status,
    #|        headers: entry.response.headers,
    #|        bodyBase64: entry.response.bodyBase64,
    #|        byteLength: entry.response.byteLength,
    #|        imports: entry.imports,
    #|      });
    #|    }
    #|    if (ipcDiagnostics) {
    #|      console.error(`emoon: navigation-bundle resources=${resources.length} total_bytes=${totalBytes} ms=${Date.now() - t0}`);
    #|    }
    #|    return {
    #|      url: initial.url,
    #|      origin: initial.origin,
    #|      protocol: initial.protocol,
    #|      host: initial.host,
    #|      hostname: initial.hostname,
    #|      port: initial.port,
    #|      pathname: initial.pathname,
    #|      search: initial.search,
    #|      hash: initial.hash,
    #|      status: main.status,
    #|      headers: main.headers,
    #|      bodyBase64: main.bodyBase64,
    #|      byteLength: main.byteLength,
    #|      resources,
    #|    };
    #|  }
    #|
    #|  const WEB_REQUEST_CALLBACK_TIMEOUT_MS = 5000;
    #|  const WEB_REQUEST_HEADER_NAME = /^[!#$%&'*+.^_`{|}~0-9A-Za-z-]+$/;
    #|  const WEB_REQUEST_MAX_HEADERS = 128;
    #|  const WEB_REQUEST_MAX_HEADER_BYTES = 65536;
    #|  function invalidWebRequestRegistration(message) {
    #|    return new TypeError(`Invalid webRequest registration: ${message}`);
    #|  }
    #|  function cloneWebRequestHeaders(input, lowercaseNames) {
    #|    if (!input || typeof input !== 'object' || Array.isArray(input)) return null;
    #|    const out = Object.create(null);
    #|    let count = 0;
    #|    let totalBytes = 0;
    #|    try {
    #|      for (const [name, value] of Object.entries(input)) {
    #|        if (!WEB_REQUEST_HEADER_NAME.test(name)) return null;
    #|        const values = Array.isArray(value) ? value : [value];
    #|        if (values.length === 0 || values.length > 32) return null;
    #|        const parts = [];
    #|        for (const item of values) {
    #|          if (item === undefined || item === null) return null;
    #|          const text = String(item);
    #|          if (text.length > 16384 || /[\r\n\0]/.test(text)) return null;
    #|          totalBytes += name.length + text.length;
    #|          parts.push(text);
    #|        }
    #|        ++count;
    #|        if (count > WEB_REQUEST_MAX_HEADERS || totalBytes > WEB_REQUEST_MAX_HEADER_BYTES) return null;
    #|        out[lowercaseNames ? name.toLowerCase() : name] = parts.join(', ');
    #|      }
    #|    } catch {
    #|      return null;
    #|    }
    #|    return out;
    #|  }
    #|  function copyWebRequestHeaders(headers) {
    #|    const out = Object.create(null);
    #|    for (const name of Object.keys(headers)) out[name] = headers[name];
    #|    return out;
    #|  }
    #|  function escapeWebRequestPattern(text) {
    #|    return text.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    #|  }
    #|  function parseWebRequestPatternAuthority(text) {
    #|    let host = '';
    #|    let port;
    #|    let bracketed = false;
    #|    if (text.startsWith('[')) {
    #|      bracketed = true;
    #|      const end = text.indexOf(']');
    #|      if (end < 0) return null;
    #|      host = text.slice(0, end + 1);
    #|      const remainder = text.slice(end + 1);
    #|      if (remainder) {
    #|        if (!remainder.startsWith(':')) return null;
    #|        port = remainder.slice(1);
    #|      }
    #|    } else {
    #|      const colon = text.lastIndexOf(':');
    #|      if (colon >= 0) {
    #|        host = text.slice(0, colon);
    #|        port = text.slice(colon + 1);
    #|      } else {
    #|        host = text;
    #|      }
    #|    }
    #|    host = host.toLowerCase();
    #|    if (host.endsWith('.')) host = host.slice(0, -1);
    #|    if (!host || host.length > 253 || /[\s/?#@]/.test(host)) return null;
    #|    if (bracketed) {
    #|      if (!/^\[[0-9A-Fa-f:.%]+\]$/.test(host)) return null;
    #|    } else if (host.includes(':') || host.includes('[') || host.includes(']')) {
    #|      return null;
    #|    }
    #|    if (host.includes('*')) {
    #|      if (host !== '*' && !host.startsWith('*.')) return null;
    #|      if (host.startsWith('*.') && (host.length <= 2 || host.slice(2).includes('*'))) return null;
    #|    }
    #|    if (port !== undefined && port !== '*') {
    #|      if (!/^\d{1,5}$/.test(port)) return null;
    #|      const portNumber = Number(port);
    #|      if (portNumber > 65535) return null;
    #|      port = String(portNumber);
    #|    }
    #|    return { host, port };
    #|  }
    #|  function compileWebRequestUrlPattern(pattern) {
    #|    if (typeof pattern !== 'string' || !pattern || pattern.length > 4096) {
    #|      throw invalidWebRequestRegistration('URL patterns must be non-empty strings');
    #|    }
    #|    if (pattern === '<all_urls>') return { allUrls: true };
    #|    const schemeEnd = pattern.indexOf('://');
    #|    if (schemeEnd <= 0) throw invalidWebRequestRegistration('URL pattern scheme is invalid');
    #|    const scheme = pattern.slice(0, schemeEnd).toLowerCase();
    #|    if (!/^(?:\*|[a-z][a-z0-9+.-]*)$/.test(scheme)) {
    #|      throw invalidWebRequestRegistration('URL pattern scheme is invalid');
    #|    }
    #|    const rest = pattern.slice(schemeEnd + 3);
    #|    const slash = rest.indexOf('/');
    #|    const authority = slash < 0 ? rest : rest.slice(0, slash);
    #|    const path = slash < 0 ? '/*' : rest.slice(slash);
    #|    if (!authority || authority.length > 2048 || path.length > 2048) {
    #|      throw invalidWebRequestRegistration('URL pattern authority is invalid');
    #|    }
    #|    const parsedAuthority = parseWebRequestPatternAuthority(authority);
    #|    if (!parsedAuthority) throw invalidWebRequestRegistration('URL pattern authority is invalid');
    #|    const pathSource = path.split('*').map(escapeWebRequestPattern).join('.*');
    #|    return {
    #|      allUrls: false,
    #|      scheme,
    #|      host: parsedAuthority.host,
    #|      port: parsedAuthority.port,
    #|      pathRegex: new RegExp(`^${pathSource}$`),
    #|    };
    #|  }
    #|  function defaultWebRequestPort(scheme) {
    #|    if (scheme === 'http' || scheme === 'ws') return '80';
    #|    if (scheme === 'https' || scheme === 'wss') return '443';
    #|    return '';
    #|  }
    #|  function webRequestHostMatches(patternHost, actualHost) {
    #|    const host = String(actualHost).toLowerCase().replace(/\.$/, '');
    #|    if (patternHost === '*') return true;
    #|    if (patternHost.startsWith('*.')) {
    #|      const base = patternHost.slice(2);
    #|      return host === base || host.endsWith(`.${base}`);
    #|    }
    #|    return host === patternHost;
    #|  }
    #|  function webRequestUrlPatternMatches(compiled, target) {
    #|    let url;
    #|    try {
    #|      url = new URL(String(target));
    #|    } catch {
    #|      return false;
    #|    }
    #|    if (compiled.allUrls) return true;
    #|    const scheme = url.protocol.endsWith(':') ? url.protocol.slice(0, -1).toLowerCase() : url.protocol.toLowerCase();
    #|    if (compiled.scheme === '*') {
    #|      if (scheme !== 'http' && scheme !== 'https' && scheme !== 'ws' && scheme !== 'wss') return false;
    #|    } else if (scheme !== compiled.scheme) {
    #|      return false;
    #|    }
    #|    if (!webRequestHostMatches(compiled.host, url.hostname)) return false;
    #|    if (compiled.port !== undefined && compiled.port !== '*') {
    #|      const actualPort = url.port || defaultWebRequestPort(scheme);
    #|      if (actualPort !== compiled.port) return false;
    #|    }
    #|    return compiled.pathRegex.test(url.pathname);
    #|  }
    #|  function compileWebRequestFilter(filter) {
    #|    if (filter === undefined) return null;
    #|    if (!filter || typeof filter !== 'object' || Array.isArray(filter) || !Array.isArray(filter.urls)) {
    #|      throw invalidWebRequestRegistration('filter.urls must be an array');
    #|    }
    #|    return { patterns: filter.urls.map(compileWebRequestUrlPattern) };
    #|  }
    #|  function webRequestFilterMatches(matcher, url) {
    #|    if (matcher === null) return true;
    #|    return matcher.patterns.some((pattern) => webRequestUrlPatternMatches(pattern, url));
    #|  }
    #|  function createWebRequestSlot() {
    #|    return { listener: null, matcher: null };
    #|  }
    #|  function registerWebRequestListener(slot, filterOrListener, maybeListener) {
    #|    let filter = filterOrListener;
    #|    let listener = maybeListener;
    #|    if (maybeListener === undefined &&
    #|        (typeof filterOrListener === 'function' || filterOrListener === null)) {
    #|      filter = undefined;
    #|      listener = filterOrListener;
    #|    }
    #|    if (listener === null) {
    #|      slot.listener = null;
    #|      slot.matcher = null;
    #|      return;
    #|    }
    #|    if (typeof listener !== 'function') {
    #|      throw invalidWebRequestRegistration('listener must be a function or null');
    #|    }
    #|    const matcher = compileWebRequestFilter(filter);
    #|    slot.listener = listener;
    #|    slot.matcher = matcher;
    #|  }
    #|  const webRequestSlots = {
    #|    beforeSendHeaders: createWebRequestSlot(),
    #|  };
    #|  function failClosedWebRequestResult() {
    #|    return { cancel: true, requestHeaders: null };
    #|  }
    #|  function normalizeBeforeSendHeadersResponse(response, originalHeaders) {
    #|    if (!response || typeof response !== 'object' || Array.isArray(response)) {
    #|      return failClosedWebRequestResult();
    #|    }
    #|    if (response.cancel) return failClosedWebRequestResult();
    #|    let headers = originalHeaders;
    #|    if (Object.prototype.hasOwnProperty.call(response, 'requestHeaders')) {
    #|      headers = cloneWebRequestHeaders(response.requestHeaders, false);
    #|      if (!headers) return failClosedWebRequestResult();
    #|    }
    #|    return { cancel: false, requestHeaders: copyWebRequestHeaders(headers) };
    #|  }
    #|  function prepareBeforeSendHeadersDetails(details) {
    #|    if (!details || typeof details !== 'object' || Array.isArray(details)) return null;
    #|    try {
    #|      if (typeof details.url !== 'string' || !details.url || details.url.length > 8192) return null;
    #|      const normalizedUrl = new URL(details.url).href;
    #|      const originalHeaders = cloneWebRequestHeaders(details.requestHeaders, true);
    #|      if (!originalHeaders) return null;
    #|      return {
    #|        url: normalizedUrl,
    #|        originalHeaders,
    #|        details: {
    #|          ...details,
    #|          url: normalizedUrl,
    #|          requestHeaders: copyWebRequestHeaders(originalHeaders),
    #|        },
    #|      };
    #|    } catch {
    #|      return null;
    #|    }
    #|  }
    #|  async function emoonBeforeSendHeaders(details) {
    #|    const prepared = prepareBeforeSendHeadersDetails(details);
    #|    if (!prepared) return failClosedWebRequestResult();
    #|    const slot = webRequestSlots.beforeSendHeaders;
    #|    const listener = slot.listener;
    #|    const matcher = slot.matcher;
    #|    if (typeof listener !== 'function' || !webRequestFilterMatches(matcher, prepared.url)) {
    #|      return { cancel: false, requestHeaders: null };
    #|    }
    #|    return await new Promise((resolve) => {
    #|      let settled = false;
    #|      let timer;
    #|      const finish = (result) => {
    #|        if (settled) return;
    #|        settled = true;
    #|        if (timer !== undefined) clearTimeout(timer);
    #|        resolve(result);
    #|      };
    #|      timer = setTimeout(() => {
    #|        finish(failClosedWebRequestResult());
    #|      }, WEB_REQUEST_CALLBACK_TIMEOUT_MS);
    #|      const callback = (response) => {
    #|        if (settled) return;
    #|        let result;
    #|        try {
    #|          result = normalizeBeforeSendHeadersResponse(response, prepared.originalHeaders);
    #|        } catch {
    #|          result = failClosedWebRequestResult();
    #|        }
    #|        finish(result);
    #|      };
    #|      try {
    #|        const returned = listener(prepared.details, callback);
    #|        if (returned && typeof returned.then === 'function') {
    #|          returned.then(undefined, () => finish(failClosedWebRequestResult()));
    #|        }
    #|      } catch {
    #|        finish(failClosedWebRequestResult());
    #|      }
    #|    });
    #|  }
    #|
    #|  function registerBeforeSendHeaders(filter, listener) {
    #|    registerWebRequestListener(webRequestSlots.beforeSendHeaders, filter, listener);
    #|  }
    #|  /* emoon-nav-webrequest-end */
    #|
    #|  const sessionEmitter = new EventEmitter();
    #|  const frameScripts = new Map();
    #|  let nextScript = 0;
    #|  const framePaths = () => Array.from(frameScripts.values(), script => script.filePath);
    #|  const defaultSession = makeUnimplementedProxy('session.defaultSession', {
    #|    protocol,
    #|    registerPreloadScript({ type, filePath, id }) {
    #|      if (type !== 'frame') throw Error('Unsupported session preload type');
    #|      if (typeof filePath !== 'string' || !isAbsolute(filePath) || filePath.includes('\0'))
    #|        throw Error('Preload path must be absolute');
    #|      if (id === undefined) {
    #|        do { id = String(++nextScript); } while (frameScripts.has(id));
    #|      }
    #|      if (typeof id !== 'string' || !id || frameScripts.has(id)) throw Error('Invalid or duplicate preload ID');
    #|      frameScripts.set(id, { type, filePath, id });
    #|      return id;
    #|    },
    #|    unregisterPreloadScript(id) {
    #|      if (!frameScripts.delete(id)) throw Error('Unknown preload ID');
    #|    },
    #|    getPreloadScripts() { return Array.from(frameScripts.values(), script => ({ ...script })); },
    #|    on: (...a) => sessionEmitter.on(...a),
    #|    once: (...a) => sessionEmitter.once(...a),
    #|    off: (...a) => sessionEmitter.off(...a),
    #|    removeListener: (...a) => sessionEmitter.removeListener(...a),
    #|    emit: (...a) => sessionEmitter.emit(...a),
    #|    webRequest: makeUnimplementedProxy('session.webRequest', {
    #|      onBeforeSendHeaders(filter, listener) {
    #|        registerBeforeSendHeaders(filter, listener);
    #|      },
    #|    }),
    #|    setPermissionRequestHandler() {},
    #|    setPermissionCheckHandler() {},
    #|    clearCache: async () => {},
    #|    clearStorageData: async () => {},
    #|    setSpellCheckerEnabled() {},
    #|    getUserAgent: () => 'Mozilla/5.0 (X11; Linux x86_64) emoon',
    #|    setUserAgent() {},
    #|    getAllExtensions: () => [],
    #|    getExtension: () => null,
    #|    loadExtension: async () => ({ id: '', name: '', path: '', version: '' }),
    #|    removeExtension() {},
    #|    extensions: {
    #|      getAllExtensions: () => [],
    #|      getExtension: () => null,
    #|      loadExtension: async () => ({ id: '', name: '', path: '', version: '' }),
    #|      removeExtension() {},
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
    #|  let nextWcId = 1;
    #|  const allWebContents = new Map();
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
    #|      if (typeof emoonDropSockets === 'function') emoonDropSockets(owner.id);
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
    #|        const allowed = channel === RENDERER_RESOURCE_CHANNEL ||
    #|          channel === RENDERER_SEND_CHANNEL ||
    #|          (typeof hostBridge.allowInvoke === 'function'
    #|            ? hostBridge.allowInvoke(windowId, document, channel) === true
    #|            : hostBridge.allowRegisteredHandlers === true && ipcHandlers.has(channel));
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
    #|          const event = {
    #|            type: 'frame',
    #|            processId: wc.mainFrame.processId,
    #|            frameId: wc.mainFrame.routingId,
    #|            sender: wc,
    #|            senderFrame: wc.mainFrame,
    #|          };
    #|          const diagBase = `window=${wcId} generation=${document} document=${job.nativeDocument ?? '?'} request=${job.nativeRequest ?? '?'} channel=${JSON.stringify(channel)}`;
    #|          if (ipcDiagnostics) console.error(`emoon: ipc main-handler-start ${diagBase}`);
    #|          let value;
    #|          let handlerError = null;
    #|          try {
    #|            if (channel === RENDERER_RESOURCE_CHANNEL) {
    #|              if (args.length !== 1) throw TypeError('Invalid renderer resource request');
    #|              value = await handleRendererResourceRequest(args[0], job, windowId, wcId);
    #|            } else if (channel === RENDERER_SEND_CHANNEL) {
    #|              if (args.length !== 1) throw TypeError('Invalid renderer send request');
    #|              const request = parseRendererSendRequest(args[0]);
    #|              event.ports = [];
    #|              event.reply = (replyChannel, ...replyArgs) => wc.send(replyChannel, ...replyArgs);
    #|              ipcEmitter.emit(request.channel, event, ...request.args);
    #|              value = undefined;
    #|            } else {
    #|              value = await ipcMain._invoke(channel, event, ...args);
    #|            }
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
    #|    let rendererGone = false;
    #|    wcEmitter.on('render-process-gone', (_, details) => {
    #|      rendererGone = details?.reason !== 'clean-exit';
    #|    });
    #|    wcEmitter.on('did-finish-load', () => { rendererGone = false; });
    #|    let windowOpenHandler = null;
    #|    const wc = makeUnimplementedProxy('webContents', {
    #|      id: wcId,
    #|      session: defaultSession,
    #|      mainFrame: { processId: wcId, routingId: wcId, url: currentUrl, origin: 'null' },
    #|      on: (...a) => wcEmitter.on(...a),
    #|      once: (...a) => wcEmitter.once(...a),
    #|      off: (...a) => wcEmitter.off(...a),
    #|      removeListener: (...a) => wcEmitter.removeListener(...a),
    #|      removeAllListeners: (...a) => wcEmitter.removeAllListeners(...a),
    #|      send(channel, ...args) {
    #|        enqueueSend(channel, args);
    #|        wcEmitter.emit('ipc-send', channel, args);
    #|      },
    #|      postMessage(channel, message) {
    #|        enqueueSend(channel, [message]);
    #|        wcEmitter.emit('ipc-send', channel, [message]);
    #|      },
    #|      isDestroyed: () => owner._destroyed,
    #|      isCrashed: () => rendererGone,
    #|      isLoading: () => loading,
    #|      getURL: () => currentUrl,
    #|      getTitle: () => owner._title || '',
    #|      getUserAgent: () => 'Mozilla/5.0 (X11; Linux x86_64) emoon',
    #|      setUserAgent() {},
    #|      setZoomFactor(f) { zoomFactor = Number(f) || 1.0; },
    #|      getZoomFactor: () => zoomFactor,
    #|      setWindowOpenHandler(fn) { windowOpenHandler = fn; },
    #|      _invokeWindowOpenHandler(details) {
    #|        return typeof windowOpenHandler === 'function' ? windowOpenHandler(details) : { action: 'deny' };
    #|      },
    #|      openDevTools() {},
    #|      closeDevTools() {},
    #|      toggleDevTools() {},
    #|      isDevToolsOpened: () => false,
    #|      isDevToolsFocused: () => false,
    #|      inspectElement() {},
    #|      devToolsWebContents: null,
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
    #|        const target = String(url);
    #|        if (target.startsWith('file://')) {
    #|          const url = new URL(target);
    #|          return wc.loadFile(fileURLToPath(url), { search: url.search, hash: url.hash });
    #|        }
    #|        invalidate();
    #|        if (owner._destroyed) throw Error('Window destroyed');
    #|        const nav = navigationLogParts(target);
    #|        const document = generation;
    #|        const navBase = `window=${wcId} generation=${document} kind=loadURL`;
    #|        if (ipcDiagnostics) console.error(`emoon: navigation-request ${navBase} origin=${JSON.stringify(nav.origin)} path=${JSON.stringify(nav.path)}`);
    #|        if (typeof hostBridge.onLoadURL === 'function') {
    #|          loading = true;
    #|          try {
    #|            const bundle = await collectNavigationBundle(target);
    #|            const id = owner.id;
    #|            const current = () => !owner._destroyed && document === generation;
    #|            if (!current()) throw navigationError('ERR_ABORTED', 'Navigation aborted');
    #|            const { enqueue, commit, cancel } = receiver(document, id);
    #|            revoke = cancel;
    #|            const result = await hostBridge.onLoadURL(
    #|              id, document, bundle, owner._preload, enqueue, current,
    #|              owner._additionalArguments, framePaths(),
    #|            );
    #|            if (!current()) throw navigationError('ERR_ABORTED', 'Navigation aborted');
    #|            currentUrl = bundle.url;
    #|            wc.mainFrame.url = currentUrl;
    #|            wc.mainFrame.origin = bundle.origin;
    #|            hostBridge.onFileLoaded?.(id, document, enqueue);
    #|            commit();
    #|            owner._loaded = true;
    #|            updateKeepAlive();
    #|            loading = false;
    #|            if (ipcDiagnostics) console.error(`emoon: navigation-done ${navBase} ok=true`);
    #|            wcEmitter.emit('dom-ready');
    #|            wcEmitter.emit('did-finish-load');
    #|            if (typeof owner.emit === 'function') owner.emit('ready-to-show');
    #|            return result;
    #|          } catch (error) {
    #|            if (document === generation || owner._destroyed) loading = false;
    #|            if (document === generation) invalidate();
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
    #|        wcEmitter.emit('dom-ready');
    #|        wcEmitter.emit('did-finish-load');
    #|        if (typeof owner.emit === 'function') owner.emit('ready-to-show');
    #|      },
    #|      loadFile: async (file, options = {}) => {
    #|        invalidate();
    #|        if (owner._destroyed) throw Error('Window destroyed');
    #|        const document = generation;
    #|        // String conversion and option getters can reenter navigation.
    #|        // Never attach the old request to the replacement document.
    #|        const path = String(file);
    #|        const url = pathToFileURL(resolve(appPath, path));
    #|        if (options.search !== undefined) url.search = options.search;
    #|        else if (options.query !== undefined) url.search = new URLSearchParams(options.query).toString();
    #|        if (options.hash !== undefined) url.hash = options.hash;
    #|        const location = [url.href, url.pathname, url.search, url.hash];
    #|        if (owner._destroyed || document !== generation) throw Error('Document revoked');
    #|        if (hostBridge.onLoadFile) {
    #|          loading = true;
    #|          const id = owner.id;
    #|          const { enqueue, commit, cancel } = receiver(document, id);
    #|          revoke = cancel;
    #|          try {
    #|            const current = () => !owner._destroyed && document === generation;
    #|            const result = await hostBridge.onLoadFile(id, path, owner._preload, enqueue, current, owner._additionalArguments, location, framePaths());
    #|            if (current()) {
    #|              currentUrl = url.href;
    #|              wc.mainFrame.url = currentUrl;
    #|              hostBridge.onFileLoaded?.(id, document, enqueue);
    #|              commit();
    #|              owner._loaded = true;
    #|              updateKeepAlive();
    #|              loading = false;
    #|              wcEmitter.emit('dom-ready');
    #|              wcEmitter.emit('did-finish-load');
    #|              if (typeof owner.emit === 'function') owner.emit('ready-to-show');
    #|            }
    #|            return result;
    #|          } catch (error) {
    #|            if (document === generation || owner._destroyed) loading = false;
    #|            if (document === generation) invalidate();
    #|            throw error;
    #|          }
    #|        }
    #|        loading = true;
    #|        currentUrl = url.href;
    #|        wc.mainFrame.url = currentUrl;
    #|        loading = false;
    #|        owner._loaded = true;
    #|        updateKeepAlive();
    #|        wcEmitter.emit('dom-ready');
    #|        wcEmitter.emit('did-finish-load');
    #|        if (typeof owner.emit === 'function') owner.emit('ready-to-show');
    #|      },
    #|    });
    #|    allWebContents.set(wcId, wc);
    #|    return wc;
    #|  }
    #|  const webContents = makeUnimplementedProxy('webContents', {
    #|    fromId: (id) => allWebContents.get(Number(id)),
    #|    getAllWebContents: () => [...allWebContents.values()],
    #|    getFocusedWebContents: () => (focusedWindow && !focusedWindow._destroyed ? focusedWindow.webContents : null),
    #|  });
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
    #|      this._visibleOnAllWorkspaces = false;
    #|      this._minimized = false;
    #|      this._maximized = false;
    #|      this._fullscreen = Boolean(opts.fullscreen);
    #|      this._alwaysOnTop = Boolean(opts.alwaysOnTop);
    #|      this._vibrancy = opts.vibrancy == null ? null : String(opts.vibrancy);
    #|      this._vibrancyOptions = null;
    #|      this._backgroundColor = opts.backgroundColor === undefined ? undefined : String(opts.backgroundColor);
    #|      this._menu = null;
    #|      this.contentView = new View();
    #|      this.webContents = createWebContents(this);
    #|      wcToWindow.set(this.webContents, this);
    #|      windows.add(this);
    #|      updateKeepAlive();
    #|      if (this._visible) focusedWindow = this;
    #|      appEmitter.emit('browser-window-created', {}, this);
    #|    }
    #|    static getAllWindows() { return [...windows]; }
    #|    static fromId(id) { return [...windows].find(w => w.id === id) || null; }
    #|    static getFocusedWindow() { return focusedWindow && !focusedWindow._destroyed ? focusedWindow : null; }
    #|    static fromWebContents(wc) { return wcToWindow.get(wc) || null; }
    #|    loadURL(url) { return this.webContents.loadURL(url); }
    #|    loadFile(file, options) { return this.webContents.loadFile(file, options); }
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
    #|    moveTop() {
    #|      if (this._destroyed) throw Error('Window destroyed');
    #|      if (!hostBridge.onWindowRaise) throw Error('Native stacking unavailable');
    #|      hostBridge.onWindowRaise(this.id);
    #|    }
    #|    minimize() { this._minimized = true; this.emit('minimize'); }
    #|    maximize() { this._maximized = true; this.emit('maximize'); }
    #|    unmaximize() { this._maximized = false; this.emit('unmaximize'); }
    #|    restore() { this._minimized = false; this.emit('restore'); }
    #|    isMinimized() { return this._minimized; }
    #|    isMaximized() { return this._maximized; }
    #|    isVisible() { return this._visible; }
    #|    setVisibleOnAllWorkspaces(visible) { this._visibleOnAllWorkspaces = Boolean(visible); }
    #|    isVisibleOnAllWorkspaces() { return this._visibleOnAllWorkspaces; }
    #|    // Compatibility state/events only: these three setters do not change the native window.
    #|    isFullScreen() { return this._fullscreen; }
    #|    isAlwaysOnTop() { return this._alwaysOnTop; }
    #|    setAlwaysOnTop(flag) { this._alwaysOnTop = Boolean(flag); }
    #|    setFullScreen(flag) {
    #|      const fullscreen = Boolean(flag);
    #|      if (this._fullscreen === fullscreen) return;
    #|      this._fullscreen = fullscreen;
    #|      this.emit(fullscreen ? 'enter-full-screen' : 'leave-full-screen');
    #|    }
    #|    setVibrancy(material, options) {
    #|      this._vibrancy = material === null ? null : String(material);
    #|      this._vibrancyOptions = material !== null && options && typeof options === 'object'
    #|        ? { ...options }
    #|        : null;
    #|    }
    #|    setBackgroundColor(color) { this._backgroundColor = String(color); }
    #|    setMinimumSize() {}
    #|    setAutoHideMenuBar() {}
    #|    isMenuBarAutoHide() { return false; }
    #|    setMenuBarVisibility() {}
    #|    isMenuBarVisible() { return true; }
    #|    setProgressBar() {}
    #|    setResizable() {}
    #|    isResizable() { return true; }
    #|    setSkipTaskbar() {}
    #|    center() {}
    #|    setSize(w, h) { this._bounds.width = Number(w) || this._bounds.width; this._bounds.height = Number(h) || this._bounds.height; }
    #|    getSize() { return [this._bounds.width, this._bounds.height]; }
    #|    getContentSize() { return [this._bounds.width, this._bounds.height]; }
    #|    setPosition(x, y) { this._bounds.x = Number(x) || 0; this._bounds.y = Number(y) || 0; }
    #|    getPosition() { return [this._bounds.x, this._bounds.y]; }
    #|    getNormalBounds() { return { ...this._bounds }; }
    #|    setSheetOffset() {}
    #|    setDocumentEdited() {}
    #|    setRepresentedFilename() {}
    #|    setMenu(m) { this._menu = m; }
    #|    setContentView(v) { this.contentView = v; }
    #|    setTitle(t) { this._title = String(t); }
    #|    getTitle() { return this._title; }
    #|    getBounds() { return { ...this._bounds }; }
    #|    setBounds(b) { Object.assign(this._bounds, b); }
    #|    isDestroyed() { return this._destroyed; }
    #|    close() {
    #|      if (this._destroyed) return;
    #|      const event = { defaultPrevented: false, preventDefault() { this.defaultPrevented = true; } };
    #|      this.emit('close', event);
    #|      if (!event.defaultPrevented) this.destroy();
    #|    }
    #|    destroy() {
    #|      if (this._destroyed) return;
    #|      this._destroyed = true;
    #|      allWebContents.delete(this.webContents.id);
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
    #|    get shouldUseDarkColors() { return this.themeSource === 'system' ? process.env.EMOON_COLOR_SCHEME !== 'light' : this.themeSource === 'dark'; },
    #|    themeSource: 'system',
    #|    on: (...a) => themeEmitter.on(...a),
    #|    once: (...a) => themeEmitter.once(...a),
    #|    off: (...a) => themeEmitter.off(...a),
    #|    removeListener: (...a) => themeEmitter.removeListener(...a),
    #|    removeAllListeners: (...a) => themeEmitter.removeAllListeners(...a),
    #|  });
    #|
    #|  function normalizeOpenDialogOptions(input) {
    #|    const source = input && typeof input === 'object' ? input : {};
    #|    const out = {};
    #|    if (Array.isArray(source.properties)) {
    #|      out.properties = source.properties.filter((property) => typeof property === 'string');
    #|    }
    #|    for (const key of ['defaultPath', 'title', 'buttonLabel']) {
    #|      if (typeof source[key] === 'string') out[key] = source[key];
    #|    }
    #|    if (Array.isArray(source.filters)) {
    #|      out.filters = source.filters.map((filter) => {
    #|        const item = filter && typeof filter === 'object' ? filter : {};
    #|        return {
    #|          name: typeof item.name === 'string' ? item.name : '',
    #|          extensions: Array.isArray(item.extensions)
    #|            ? item.extensions.filter((extension) => typeof extension === 'string')
    #|            : [],
    #|        };
    #|      });
    #|    }
    #|    return out;
    #|  }
    #|  function validateOpenDialogResult(value) {
    #|    if (!value || typeof value !== 'object' || typeof value.canceled !== 'boolean' ||
    #|        !Array.isArray(value.filePaths) ||
    #|        value.filePaths.some((path) => typeof path !== 'string') ||
    #|        (value.canceled && value.filePaths.length !== 0) ||
    #|        (!value.canceled && value.filePaths.length === 0)) {
    #|      throw new Error('emoon: invalid open dialog result');
    #|    }
    #|    return { canceled: value.canceled, filePaths: [...value.filePaths] };
    #|  }
    #|  function parseOpenDialogOutput(stdout) {
    #|    let value;
    #|    try {
    #|      value = JSON.parse(stdout);
    #|    } catch {
    #|      throw new Error('emoon: invalid open dialog output');
    #|    }
    #|    return validateOpenDialogResult(value);
    #|  }
    #|  function runOpenDialogHelper(options) {
    #|    return new Promise((resolvePromise, rejectPromise) => {
    #|      const payload = JSON.stringify(normalizeOpenDialogOptions(options));
    #|      const helper = resolve(dirname(process.execPath), 'emoon-open-dialog');
    #|      const child = execFile(helper, [], { encoding: 'utf8', maxBuffer: 16 * 1024 * 1024 }, (error, stdout, stderr) => {
    #|        if (error) {
    #|          const detail = typeof stderr === 'string' && stderr.trim()
    #|            ? `: ${stderr.trim().split('\n')[0]}`
    #|            : '';
    #|          const failure = new Error(`emoon: open dialog helper failed${detail}`);
    #|          failure.code = 'EMOON_OPEN_DIALOG_FAILED';
    #|          failure.cause = error;
    #|          rejectPromise(failure);
    #|          return;
    #|        }
    #|        try {
    #|          resolvePromise(parseOpenDialogOutput(stdout));
    #|        } catch (parseError) {
    #|          rejectPromise(parseError);
    #|        }
    #|      });
    #|      // A failed spawn/early exit may close stdin first; execFile reports
    #|      // the process failure and bounds/validates its output above.
    #|      child.stdin.on('error', () => {});
    #|      child.stdin.end(payload, 'utf8');
    #|    });
    #|  }
    #|
    #|  const dialog = makeUnimplementedProxy('dialog', {
    #|    async showOpenDialog(winOrOpts, maybeOpts) {
    #|      const opts = (winOrOpts instanceof BrowserWindow ? maybeOpts : winOrOpts) ?? {};
    #|      if (typeof hostBridge.showOpenDialog === 'function') return hostBridge.showOpenDialog(opts);
    #|      if (process.platform !== 'darwin') return { canceled: true, filePaths: [] };
    #|      return runOpenDialogHelper(opts);
    #|    },
    #|    async showSaveDialog(winOrOpts, maybeOpts) {
    #|      const opts = (winOrOpts instanceof BrowserWindow ? maybeOpts : winOrOpts) ?? {};
    #|      if (typeof hostBridge.showSaveDialog === 'function') return hostBridge.showSaveDialog(opts);
    #|      return { canceled: true, filePath: undefined };
    #|    },
    #|    async showMessageBox(winOrOpts, maybeOpts) {
    #|      const opts = (winOrOpts instanceof BrowserWindow ? maybeOpts : winOrOpts) ?? {};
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
    #|  class MenuItem {
    #|    constructor(opts = {}) {
    #|      this.enabled = this.visible = true;
    #|      this.type = opts.submenu ? 'submenu' : 'normal';
    #|      Object.assign(this, opts);
    #|      if (Array.isArray(this.submenu)) this.submenu = Menu.buildFromTemplate(this.submenu);
    #|    }
    #|  }
    #|  class Menu {
    #|    constructor(items = []) {
    #|      this.items = items;
    #|    }
    #|    popup() {}
    #|    append(item) { this.items.push(item); }
    #|    insert(pos, item) { this.items.splice(Number(pos) || 0, 0, item); }
    #|    getMenuItemById(id) {
    #|      const walk = (list) => {
    #|        for (const item of list || []) {
    #|          if (item && item.id === id) return item;
    #|          if (item && item.submenu) {
    #|            const sub = Array.isArray(item.submenu) ? item.submenu : item.submenu.items;
    #|            const found = walk(sub);
    #|            if (found) return found;
    #|          }
    #|        }
    #|        return null;
    #|      };
    #|      return walk(this.items);
    #|    }
    #|    static buildFromTemplate(template = []) {
    #|      return new Menu(Array.isArray(template) ? template.map(item =>
    #|        item instanceof MenuItem ? item : new MenuItem(item)) : []);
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
    #|    removeListener: (...a) => powerEmitter.removeListener(...a),
    #|    removeAllListeners: (...a) => powerEmitter.removeAllListeners(...a),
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
    #|      this._title = '';
    #|      this._menu = null;
    #|      this._bounds = { x: 0, y: 0, width: 22, height: 22 };
    #|      this._ignoreDoubleClickEvents = false;
    #|      this._destroyed = false;
    #|    }
    #|    setToolTip(t) { this._tooltip = String(t); }
    #|    setTitle(t) { this._title = String(t); }
    #|    getTitle() { return this._title; }
    #|    setContextMenu(m) { this._menu = m; }
    #|    popUpContextMenu() {}
    #|    setImage(img) { this._image = img; }
    #|    setPressedImage() {}
    #|    getBounds() { return { ...this._bounds }; }
    #|    setIgnoreDoubleClickEvents(v) { this._ignoreDoubleClickEvents = Boolean(v); }
    #|    getIgnoreDoubleClickEvents() { return this._ignoreDoubleClickEvents; }
    #|    isDestroyed() { return this._destroyed; }
    #|    destroy() { this._destroyed = true; }
    #|  }
    #|
    #|  const registeredShortcuts = new Map();
    #|  const globalShortcut = makeUnimplementedProxy('globalShortcut', {
    #|    register(accelerator, callback) {
    #|      const key = String(accelerator || '').trim();
    #|      if (!key || typeof callback !== 'function') return false;
    #|      registeredShortcuts.set(key, callback);
    #|      return true;
    #|    },
    #|    registerAll(accelerators, callback) {
    #|      if (!Array.isArray(accelerators)) return;
    #|      for (const acc of accelerators) globalShortcut.register(acc, callback);
    #|    },
    #|    isRegistered(accelerator) {
    #|      return registeredShortcuts.has(String(accelerator || '').trim());
    #|    },
    #|    unregister(accelerator) {
    #|      registeredShortcuts.delete(String(accelerator || '').trim());
    #|    },
    #|    unregisterAll() {
    #|      registeredShortcuts.clear();
    #|    },
    #|  });
    #|
    #|  function safeStorageUnavailableErr(detail) {
    #|    const err = new Error(`emoon: safeStorage encryption unavailable (${detail || 'no OS keyring'})`);
    #|    err.code = 'EMOON_SAFE_STORAGE_UNAVAILABLE';
    #|    return err;
    #|  }
    #|  function querySafeStorageStatus() {
    #|    if (typeof hostBridge.safeStorageStatus !== 'function') {
    #|      return { available: false, backend: 'unknown' };
    #|    }
    #|    try {
    #|      const s = hostBridge.safeStorageStatus();
    #|      return {
    #|        available: Boolean(s && s.available === true),
    #|        backend: (s && typeof s.backend === 'string' && s.backend) ? s.backend : 'unknown',
    #|      };
    #|    } catch {
    #|      return { available: false, backend: 'unknown' };
    #|    }
    #|  }
    #|  const safeStorage = makeUnimplementedProxy('safeStorage', {
    #|    isEncryptionAvailable() {
    #|      return querySafeStorageStatus().available;
    #|    },
    #|    getSelectedStorageBackend() {
    #|      return querySafeStorageStatus().backend;
    #|    },
    #|    setUsePlainTextEncryption() {},
    #|    encryptString(plainText) {
    #|      if (typeof hostBridge.safeStorageEncrypt !== 'function' || !querySafeStorageStatus().available) {
    #|        throw safeStorageUnavailableErr('OS keyring unavailable');
    #|      }
    #|      const res = hostBridge.safeStorageEncrypt(Buffer.from(String(plainText), 'utf8'));
    #|      if (!res || !res.ok || typeof res.dataB64 !== 'string') {
    #|        throw safeStorageUnavailableErr(res && res.error ? res.error : 'encrypt failed');
    #|      }
    #|      return Buffer.from(res.dataB64, 'base64');
    #|    },
    #|    decryptString(encrypted) {
    #|      if (typeof hostBridge.safeStorageDecrypt !== 'function' || !querySafeStorageStatus().available) {
    #|        throw safeStorageUnavailableErr('OS keyring unavailable');
    #|      }
    #|      const buf = Buffer.isBuffer(encrypted) ? encrypted : Buffer.from(encrypted);
    #|      const res = hostBridge.safeStorageDecrypt(buf);
    #|      if (!res || !res.ok || typeof res.dataB64 !== 'string') {
    #|        throw safeStorageUnavailableErr(res && res.error ? res.error : 'decrypt failed');
    #|      }
    #|      return Buffer.from(res.dataB64, 'base64').toString('utf8');
    #|    },
    #|  });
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
    #|    getUserDefault(_key, type) {
    #|      switch (type) {
    #|        case 'string':
    #|        case 'url': return '';
    #|        case 'boolean': return false;
    #|        case 'integer':
    #|        case 'float':
    #|        case 'double': return 0;
    #|        case 'array': return [];
    #|        case 'dictionary': return {};
    #|        default: return undefined;
    #|      }
    #|    },
    #|    setUserDefault() {},
    #|    getColor: () => '#000000',
    #|    getAnimationSettings: () => ({
    #|      shouldRenderRichAnimation: true,
    #|      scrollAnimationsEnabledBySystem: true,
    #|      prefersReducedMotion: false,
    #|    }),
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
    #|    removeListener: (...a) => screenEmitter.removeListener(...a),
    #|    getPrimaryDisplay: () => ({ ...primaryDisplay }),
    #|    getAllDisplays: () => [{ ...primaryDisplay }],
    #|    getDisplayMatching: () => ({ ...primaryDisplay }),
    #|    getDisplayNearestPoint: () => ({ ...primaryDisplay }),
    #|    getCursorScreenPoint: () => ({ x: 0, y: 0 }),
    #|  });
    #|
    #|  class MessagePortMain extends EventEmitter {
    #|    constructor() {
    #|      super();
    #|      this._peer = null;
    #|      this._started = false;
    #|      this._queue = [];
    #|    }
    #|    start() {
    #|      if (this._started) return;
    #|      this._started = true;
    #|      const pending = this._queue.splice(0);
    #|      for (const msg of pending) queueMicrotask(() => this.emit('message', { data: msg, ports: [] }));
    #|    }
    #|    close() {
    #|      this._peer = null;
    #|      this.emit('close');
    #|    }
    #|    postMessage(data) {
    #|      const peer = this._peer;
    #|      if (!peer) return;
    #|      if (peer._started) queueMicrotask(() => peer.emit('message', { data, ports: [] }));
    #|      else peer._queue.push(data);
    #|    }
    #|  }
    #|  class MessageChannelMain {
    #|    constructor() {
    #|      this.port1 = new MessagePortMain();
    #|      this.port2 = new MessagePortMain();
    #|      this.port1._peer = this.port2;
    #|      this.port2._peer = this.port1;
    #|    }
    #|  }
    #|
    #|  const crashExtraParams = new Map();
    #|  let crashUploadToServer = false;
    #|  const crashReporter = makeUnimplementedProxy('crashReporter', {
    #|    start(opts = {}) {
    #|      if (opts && opts.extra && typeof opts.extra === 'object') {
    #|        for (const [k, v] of Object.entries(opts.extra)) crashExtraParams.set(String(k), String(v));
    #|      }
    #|      if (opts && typeof opts.uploadToServer === 'boolean') crashUploadToServer = opts.uploadToServer;
    #|    },
    #|    addExtraParameter(k, v) { crashExtraParams.set(String(k), String(v)); },
    #|    removeExtraParameter(k) { crashExtraParams.delete(String(k)); },
    #|    getParameters: () => Object.fromEntries(crashExtraParams),
    #|    getLastCrashReport: () => null,
    #|    getUploadedReports: () => [],
    #|    getUploadToServer: () => crashUploadToServer,
    #|    setUploadToServer(v) { crashUploadToServer = Boolean(v); },
    #|  });
    #|
    #|  // This adapter uses Node's fetch and Readable, not Chromium's network stack.
    #|  class ClientRequest extends EventEmitter {
    #|    constructor(opts = {}) {
    #|      super();
    #|      const cfg = typeof opts === 'string' ? { url: opts } : (opts || {});
    #|      this._url = cfg.url || `${cfg.protocol || 'http:'}//${cfg.hostname || cfg.host || ''}${cfg.port ? ':' + cfg.port : ''}${cfg.path || '/'}`;
    #|      this._method = String(cfg.method || 'GET').toUpperCase();
    #|      this._headers = new Map();
    #|      for (const [name, value] of Object.entries(cfg.headers || {})) this.setHeader(name, value);
    #|      this._chunks = [];
    #|      this._aborted = false;
    #|      this._ended = false;
    #|      this._closed = false;
    #|      this._incoming = null;
    #|      this._controller = new AbortController();
    #|    }
    #|    setHeader(name, value) { this._headers.set(String(name).toLowerCase(), String(value)); }
    #|    getHeader(name) { return this._headers.get(String(name).toLowerCase()); }
    #|    removeHeader(name) { this._headers.delete(String(name).toLowerCase()); }
    #|    write(chunk, encoding, callback) {
    #|      if (typeof encoding === 'function') { callback = encoding; encoding = undefined; }
    #|      if (this._ended || this._aborted || this._closed) {
    #|        const error = new Error('write after end');
    #|        queueMicrotask(() => { if (callback) callback(error); else if (!this._closed) this.emit('error', error); });
    #|        return false;
    #|      }
    #|      if (chunk !== undefined && chunk !== null) {
    #|        this._chunks.push(typeof chunk === 'string' ? Buffer.from(chunk, encoding) : Buffer.from(chunk));
    #|      }
    #|      if (callback) queueMicrotask(() => callback());
    #|      return true;
    #|    }
    #|    _close() {
    #|      if (this._closed) return;
    #|      this._closed = true;
    #|      this._chunks = [];
    #|      this.emit('close');
    #|    }
    #|    abort() {
    #|      if (this._closed || this._aborted || this._incoming?.readableEnded) return;
    #|      this._aborted = true;
    #|      this._controller.abort();
    #|      this.emit('abort');
    #|      if (this._incoming) {
    #|        this._incoming.emit('aborted');
    #|        this._incoming.destroy();
    #|      } else {
    #|        this._close();
    #|      }
    #|    }
    #|    end(chunk, encoding, callback) {
    #|      if (typeof chunk === 'function') { callback = chunk; chunk = undefined; }
    #|      if (typeof encoding === 'function') { callback = encoding; encoding = undefined; }
    #|      if (this._aborted || this._ended || this._closed) return this;
    #|      if (chunk !== undefined) this.write(chunk, encoding);
    #|      this._ended = true;
    #|      if (callback) this.once('finish', callback);
    #|      const headers = Object.fromEntries(this._headers);
    #|      const body = this._chunks.length && this._method !== 'GET' && this._method !== 'HEAD'
    #|        ? Buffer.concat(this._chunks) : undefined;
    #|      this._chunks = [];
    #|      const fail = error => {
    #|        if (this._aborted || this._closed) return;
    #|        try { this.emit('error', error); } finally { this._close(); }
    #|      };
    #|      queueMicrotask(() => {
    #|        if (this._aborted || this._closed) return;
    #|        this.emit('finish');
    #|        if (this._aborted || this._closed) return;
    #|        if (typeof globalThis.fetch !== 'function') {
    #|          fail(new Error('emoon: fetch unavailable'));
    #|          return;
    #|        }
    #|        globalThis.fetch(this._url, { method: this._method, headers, body, signal: this._controller.signal })
    #|          .then(res => {
    #|            if (this._aborted || this._closed) {
    #|              res.body?.cancel().catch(() => {});
    #|              return;
    #|            }
    #|            // Readable.fromWeb pulls on demand and supplies Buffer chunks. Do
    #|            // not consume arrayBuffer() or emit data manually: pipe/pause and
    #|            // ordinary Node Writable backpressure depend on stream machinery.
    #|            const incoming = res.body ? Readable.fromWeb(res.body) : Readable.from([]);
    #|            this._incoming = incoming;
    #|            incoming.statusCode = res.status;
    #|            incoming.statusMessage = res.statusText || '';
    #|            incoming.headers = {};
    #|            res.headers.forEach((v, k) => { incoming.headers[k.toLowerCase()] = v; });
    #|            const cookies = res.headers.getSetCookie?.();
    #|            if (cookies?.length) incoming.headers['set-cookie'] = cookies;
    #|            incoming.once('close', () => {
    #|              this._incoming = null;
    #|              if (!incoming.readableEnded) this._controller.abort();
    #|              this._close();
    #|            });
    #|            // Dispatch listener exceptions in the normal event turn rather
    #|            // than reclassifying them as transport/network promise failures.
    #|            queueMicrotask(() => {
    #|              if (!this._aborted && !this._closed) this.emit('response', incoming);
    #|            });
    #|          }, error => queueMicrotask(() => fail(error)));
    #|      });
    #|      return this;
    #|    }
    #|  }
    #|  const net = makeUnimplementedProxy('net', {
    #|    online: true,
    #|    isOnline: () => true,
    #|    fetch: (...a) => globalThis.fetch(...a),
    #|    request: (opts) => new ClientRequest(opts),
    #|  });
    #|
    #|  const autoUpdater = makeUnimplementedProxy('autoUpdater', new EventEmitter());
    #|  let autoUpdaterFeedUrl = '';
    #|  autoUpdater.setFeedURL = (options) => {
    #|    const url = typeof options === 'string' ? options : options?.url;
    #|    autoUpdaterFeedUrl = typeof url === 'string' ? url : '';
    #|  };
    #|  autoUpdater.getFeedURL = () => autoUpdaterFeedUrl;
    #|  autoUpdater.checkForUpdates = () => {
    #|    queueMicrotask(() => {
    #|      autoUpdater.emit('checking-for-update');
    #|      autoUpdater.emit('update-not-available');
    #|    });
    #|  };
    #|  autoUpdater.quitAndInstall = () => {};
    #|
    #|  return {
    #|    app,
    #|    autoUpdater,
    #|    BrowserWindow,
    #|    ipcMain,
    #|    protocol,
    #|    session,
    #|    clipboard,
    #|    nativeTheme,
    #|    dialog,
    #|    shell,
    #|    Menu,
    #|    MenuItem,
    #|    MessageChannelMain,
    #|    MessagePortMain,
    #|    crashReporter,
    #|    net,
    #|    ClientRequest,
    #|    webContents,
    #|    nativeImage,
    #|    powerMonitor,
    #|    Tray,
    #|    globalShortcut,
    #|    safeStorage,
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
  ws_wire_js() + "\n" + s.replace_all(old="/* socket-owner */", new=ws_owner_js())
}
