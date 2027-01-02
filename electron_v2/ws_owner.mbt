///|
/// Owner-side WebSocket command multiplexer for renderer documents.
///
/// The embedded source is intentionally lexical JavaScript: it declares the
/// `emoonSocketCommand` and `emoonDropSockets` functions for the integrating
/// owner scope without exporting or installing renderer-visible globals. The
/// host provides `emoonBeforeSendHeaders` and `emoonOpenSocket` in that scope.
/// Only plaintext `ws:` URLs whose host is the canonical `127.0.0.1` or
/// `[::1]` loopback IP literal pass owner validation.
pub fn ws_owner_js() -> String {
  let s =
    #|const __emoonWsOwner = (() => {
    #|  const MAX_COMMAND_BYTES = 24000;
    #|  const MAX_URL_LENGTH = 2048;
    #|  const MAX_ORIGIN_LENGTH = 4096;
    #|  const MAX_SOCKETS_PER_WINDOW = 64;
    #|  const MAX_PROTOCOLS = 32;
    #|  const MAX_EVENTS_PER_SOCKET = 256;
    #|  const MAX_EVENT_BYTES_PER_SOCKET = 1024 * 1024;
    #|  const CLOSE_EVENT_RESERVE_BYTES = 2048;
    #|  const MAX_HEADER_FIELDS = 64;
    #|  const MAX_HEADER_NAME_BYTES = 128;
    #|  const MAX_HEADER_VALUE_BYTES = 4096;
    #|  const MAX_HEADER_VALUES = 8;
    #|  // Idle poll wait. Events, errors and closes settle the pending waiter
    #|  // immediately via settlePollWaiter(), so this only bounds the idle
    #|  // Main<->Renderer keepalive traffic (40 Hz -> 0.2 Hz) without adding
    #|  // latency to real messages.
    #|  const POLL_TIMEOUT_MS = 5000;
    #|
    #|  const socketsByWindow = new Map();
    #|
    #|  function wsError(code, message) {
    #|    const error = new Error(message);
    #|    error.code = code;
    #|    return error;
    #|  }
    #|
    #|  function invalidCommandError() {
    #|    return wsError('EMOON_WS_INVALID_COMMAND', 'Invalid WebSocket command');
    #|  }
    #|
    #|  function revokedError() {
    #|    return wsError('EMOON_WS_REVOKED', 'WebSocket owner revoked');
    #|  }
    #|
    #|  function unknownSocketError() {
    #|    return wsError('EMOON_WS_UNKNOWN_SOCKET', 'Unknown WebSocket');
    #|  }
    #|
    #|  function deniedError() {
    #|    return wsError('EMOON_WS_DENIED', 'WebSocket connection denied');
    #|  }
    #|
    #|  function utf8Bytes(text) {
    #|    let bytes = 0;
    #|    for (let i = 0; i < text.length; i++) {
    #|      const unit = text.charCodeAt(i);
    #|      if (unit <= 0x7f) {
    #|        bytes += 1;
    #|      } else if (unit <= 0x7ff) {
    #|        bytes += 2;
    #|      } else if (unit >= 0xd800 && unit <= 0xdbff) {
    #|        if (i + 1 >= text.length) return -1;
    #|        const low = text.charCodeAt(i + 1);
    #|        if (low < 0xdc00 || low > 0xdfff) return -1;
    #|        bytes += 4;
    #|        i++;
    #|      } else if (unit >= 0xdc00 && unit <= 0xdfff) {
    #|        return -1;
    #|      } else {
    #|        bytes += 3;
    #|      }
    #|    }
    #|    return bytes;
    #|  }
    #|
    #|  function validUnicodeString(value) {
    #|    return typeof value === 'string' && utf8Bytes(value) >= 0;
    #|  }
    #|
    #|  function parseIpv4Loopback(host) {
    #|    return host === '127.0.0.1';
    #|  }
    #|
    #|  function parseIpv6Loopback(host) {
    #|    return host === '::1';
    #|  }
    #|
    #|  function validPort(text) {
    #|    if (!/^[0-9]+$/.test(text) || text.length > 5) return false;
    #|    const port = Number(text);
    #|    return port >= 1 && port <= 65535;
    #|  }
    #|
    #|  function validateLoopbackWsUrl(url) {
    #|    if (!validUnicodeString(url) || url.length === 0 || url.length > MAX_URL_LENGTH) {
    #|      throw invalidCommandError();
    #|    }
    #|    for (let i = 0; i < url.length; i++) {
    #|      const unit = url.charCodeAt(i);
    #|      if (unit <= 0x20 || unit === 0x7f) throw invalidCommandError();
    #|      if (url[i] === '\\') throw invalidCommandError();
    #|      if (url[i] === '%') {
    #|        if (i + 2 >= url.length || !/^[0-9a-fA-F]{2}$/.test(url.slice(i + 1, i + 3))) {
    #|          throw invalidCommandError();
    #|        }
    #|        i += 2;
    #|      }
    #|    }
    #|    if (url.includes('#')) throw invalidCommandError();
    #|    if (!url.startsWith('ws://')) throw invalidCommandError();
    #|    const rest = url.slice(5);
    #|    let authorityEnd = rest.length;
    #|    for (const marker of ['/', '?']) {
    #|      const index = rest.indexOf(marker);
    #|      if (index >= 0 && index < authorityEnd) authorityEnd = index;
    #|    }
    #|    const authority = rest.slice(0, authorityEnd);
    #|    if (!authority || authority.includes('@')) throw invalidCommandError();
    #|    let host;
    #|    let port = null;
    #|    let isLoopback = false;
    #|    if (authority[0] === '[') {
    #|      const end = authority.indexOf(']');
    #|      if (end <= 1) throw invalidCommandError();
    #|      host = authority.slice(1, end);
    #|      const tail = authority.slice(end + 1);
    #|      if (tail) {
    #|        if (tail[0] !== ':') throw invalidCommandError();
    #|        port = tail.slice(1);
    #|      }
    #|      isLoopback = parseIpv6Loopback(host);
    #|    } else {
    #|      if (authority.includes('[') || authority.includes(']')) throw invalidCommandError();
    #|      const colon = authority.lastIndexOf(':');
    #|      if (colon >= 0) {
    #|        if (authority.indexOf(':') !== colon) throw invalidCommandError();
    #|        host = authority.slice(0, colon);
    #|        port = authority.slice(colon + 1);
    #|      } else {
    #|        host = authority;
    #|      }
    #|      isLoopback = parseIpv4Loopback(host);
    #|    }
    #|    if (!isLoopback) throw invalidCommandError();
    #|    if (port !== null && !validPort(port)) throw invalidCommandError();
    #|    return url;
    #|  }
    #|
    #|  function requireKeys(value, op, required) {
    #|    const allowed = new Set(['op', 'id', 'url', 'protocols', 'data', 'code', 'reason']);
    #|    for (const key of Object.keys(value)) {
    #|      if (!allowed.has(key)) throw invalidCommandError();
    #|    }
    #|    const expected = new Set(['op', 'id', ...required]);
    #|    for (const key of expected) {
    #|      if (!Object.prototype.hasOwnProperty.call(value, key)) throw invalidCommandError();
    #|    }
    #|    if (Object.keys(value).length !== expected.size) throw invalidCommandError();
    #|    if (value.op !== op) throw invalidCommandError();
    #|  }
    #|
    #|  function parseCommand(input) {
    #|    let value = input;
    #|    if (typeof input === 'string') {
    #|      const inputBytes = utf8Bytes(input);
    #|      if (inputBytes < 0) throw invalidCommandError();
    #|      if (inputBytes > MAX_COMMAND_BYTES) {
    #|        throw wsError('EMOON_WS_COMMAND_TOO_LARGE', 'WebSocket command too large');
    #|      }
    #|      try {
    #|        value = JSON.parse(input);
    #|      } catch (_) {
    #|        throw invalidCommandError();
    #|      }
    #|    } else {
    #|      let serialized;
    #|      try {
    #|        serialized = JSON.stringify(input);
    #|      } catch (_) {
    #|        throw invalidCommandError();
    #|      }
    #|      if (typeof serialized !== 'string') throw invalidCommandError();
    #|      const serializedBytes = utf8Bytes(serialized);
    #|      if (serializedBytes < 0) throw invalidCommandError();
    #|      if (serializedBytes > MAX_COMMAND_BYTES) {
    #|        throw wsError('EMOON_WS_COMMAND_TOO_LARGE', 'WebSocket command too large');
    #|      }
    #|      value = JSON.parse(serialized);
    #|    }
    #|    if (!value || typeof value !== 'object' || Array.isArray(value)) throw invalidCommandError();
    #|    if (!Number.isSafeInteger(value.id) || value.id < 1) throw invalidCommandError();
    #|    const command = { op: value.op, id: value.id };
    #|    switch (value.op) {
    #|      case 'open': {
    #|        requireKeys(value, 'open', ['url', 'protocols']);
    #|        if (!Array.isArray(value.protocols) || value.protocols.length > MAX_PROTOCOLS) {
    #|          throw invalidCommandError();
    #|        }
    #|        const protocols = [];
    #|        const seen = new Set();
    #|        for (const protocol of value.protocols) {
    #|          if (!validUnicodeString(protocol) || seen.has(protocol)) throw invalidCommandError();
    #|          seen.add(protocol);
    #|          protocols.push(protocol);
    #|        }
    #|        command.url = validateLoopbackWsUrl(value.url);
    #|        command.protocols = protocols;
    #|        break;
    #|      }
    #|      case 'poll':
    #|        requireKeys(value, 'poll', []);
    #|        break;
    #|      case 'send':
    #|        requireKeys(value, 'send', ['data']);
    #|        if (!validUnicodeString(value.data)) throw invalidCommandError();
    #|        command.data = value.data;
    #|        break;
    #|      case 'close':
    #|        requireKeys(value, 'close', ['code', 'reason']);
    #|        if (!Number.isSafeInteger(value.code) || value.code < 0 || value.code > 65535 ||
    #|            !validUnicodeString(value.reason)) {
    #|          throw invalidCommandError();
    #|        }
    #|        command.code = value.code;
    #|        command.reason = value.reason;
    #|        break;
    #|      default:
    #|        throw invalidCommandError();
    #|    }
    #|    return command;
    #|  }
    #|
    #|  function validOriginValue(origin) {
    #|    if (!validUnicodeString(origin) || origin.length === 0 || origin.length > MAX_ORIGIN_LENGTH) {
    #|      return false;
    #|    }
    #|    for (let i = 0; i < origin.length; i++) {
    #|      const unit = origin.charCodeAt(i);
    #|      if (unit <= 0x20 || unit === 0x7f) return false;
    #|    }
    #|    return true;
    #|  }
    #|
    #|  function validateEndpoint(windowId, nativeDocument, webContentsId, origin) {
    #|    if (!Number.isSafeInteger(windowId) || windowId < 1 ||
    #|        !Number.isSafeInteger(webContentsId) || webContentsId < 1 ||
    #|        nativeDocument === null || nativeDocument === undefined ||
    #|        !validOriginValue(origin)) {
    #|      throw invalidCommandError();
    #|    }
    #|  }
    #|
    #|  function validateHeaderName(name) {
    #|    return typeof name === 'string' && name.length > 0 &&
    #|      utf8Bytes(name) >= 0 && utf8Bytes(name) <= MAX_HEADER_NAME_BYTES &&
    #|      /^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$/.test(name);
    #|  }
    #|
    #|  function validateHeaderValue(value) {
    #|    if (!validUnicodeString(value) || utf8Bytes(value) > MAX_HEADER_VALUE_BYTES) return false;
    #|    return !value.includes('\r') && !value.includes('\n') && !value.includes('\0');
    #|  }
    #|
    #|  function copyRequestHeaders(headers) {
    #|    if (!headers || typeof headers !== 'object' || Array.isArray(headers)) {
    #|      throw wsError('EMOON_WS_HEADERS_DENIED', 'WebSocket request headers denied');
    #|    }
    #|    const entries = Object.entries(headers);
    #|    if (entries.length > MAX_HEADER_FIELDS) {
    #|      throw wsError('EMOON_WS_HEADERS_DENIED', 'WebSocket request headers denied');
    #|    }
    #|    const out = {};
    #|    const put = (name, value) => {
    #|      Object.defineProperty(out, name, {
    #|        value,
    #|        writable: true,
    #|        enumerable: true,
    #|        configurable: true,
    #|      });
    #|    };
    #|    for (const [name, value] of entries) {
    #|      if (!validateHeaderName(name)) {
    #|        throw wsError('EMOON_WS_HEADERS_DENIED', 'WebSocket request headers denied');
    #|      }
    #|      if (typeof value === 'string') {
    #|        if (!validateHeaderValue(value)) {
    #|          throw wsError('EMOON_WS_HEADERS_DENIED', 'WebSocket request headers denied');
    #|        }
    #|        put(name, value);
    #|      } else if (Array.isArray(value) && value.length <= MAX_HEADER_VALUES) {
    #|        const copied = [];
    #|        for (const item of value) {
    #|          if (!validateHeaderValue(item)) {
    #|            throw wsError('EMOON_WS_HEADERS_DENIED', 'WebSocket request headers denied');
    #|          }
    #|          copied.push(item);
    #|        }
    #|        put(name, copied);
    #|      } else {
    #|        throw wsError('EMOON_WS_HEADERS_DENIED', 'WebSocket request headers denied');
    #|      }
    #|    }
    #|    return out;
    #|  }
    #|
    #|  function hookHeaders(result) {
    #|    if (!result || typeof result !== 'object' || Array.isArray(result) ||
    #|        typeof result.cancel !== 'boolean') {
    #|      throw deniedError();
    #|    }
    #|    if (result.cancel) throw deniedError();
    #|    return copyRequestHeaders(result.requestHeaders);
    #|  }
    #|
    #|  function isRegistered(record) {
    #|    const byId = socketsByWindow.get(record.windowId);
    #|    return Boolean(byId && byId.get(record.id) === record);
    #|  }
    #|
    #|  function removeRecord(record) {
    #|    const byId = socketsByWindow.get(record.windowId);
    #|    if (!byId || byId.get(record.id) !== record) return;
    #|    byId.delete(record.id);
    #|    if (byId.size === 0) socketsByWindow.delete(record.windowId);
    #|  }
    #|
    #|  function destroyHandle(record) {
    #|    const handle = record.handle;
    #|    if (!handle) return;
    #|    try {
    #|      handle.destroy();
    #|    } catch (_) {}
    #|  }
    #|
    #|  function clearPollWaiter(record, reject) {
    #|    const waiter = record.pollWaiter;
    #|    if (!waiter) return;
    #|    record.pollWaiter = null;
    #|    clearTimeout(waiter.timer);
    #|    if (reject) waiter.reject(revokedError());
    #|  }
    #|
    #|  function revokeRecord(record) {
    #|    if (record.revoked) return;
    #|    record.revoked = true;
    #|    record.terminal = true;
    #|    record.state = 'revoked';
    #|    record.queue = [];
    #|    record.queueBytes = 0;
    #|    if (record.rejectOpening) record.rejectOpening(revokedError());
    #|    clearPollWaiter(record, true);
    #|    removeRecord(record);
    #|    destroyHandle(record);
    #|  }
    #|
    #|  function measureEvent(event) {
    #|    let bytes = utf8Bytes(event.type);
    #|    if (typeof event.protocol === 'string') bytes += utf8Bytes(event.protocol);
    #|    if (typeof event.data === 'string') bytes += utf8Bytes(event.data);
    #|    if (typeof event.reason === 'string') bytes += utf8Bytes(event.reason);
    #|    return bytes + 32;
    #|  }
    #|
    #|  function appendEvent(record, event, bytes) {
    #|    record.queue.push(event);
    #|    record.queueBytes += bytes;
    #|  }
    #|
    #|  function evictOldest(record) {
    #|    const event = record.queue.shift();
    #|    if (event) record.queueBytes -= measureEvent(event);
    #|    if (record.queueBytes < 0) record.queueBytes = 0;
    #|  }
    #|
    #|  function settlePollWaiter(record) {
    #|    const waiter = record.pollWaiter;
    #|    if (!waiter) return;
    #|    record.pollWaiter = null;
    #|    clearTimeout(waiter.timer);
    #|    const events = drainEvents(record);
    #|    waiter.resolve({ events });
    #|  }
    #|
    #|  function drainEvents(record) {
    #|    const events = record.queue;
    #|    record.queue = [];
    #|    record.queueBytes = 0;
    #|    if (events.some((event) => event.type === 'close')) removeRecord(record);
    #|    return events;
    #|  }
    #|
    #|  function makeRoomFor(record, bytes, count) {
    #|    while (record.queue.length + count > MAX_EVENTS_PER_SOCKET ||
    #|           record.queueBytes + bytes > MAX_EVENT_BYTES_PER_SOCKET) {
    #|      if (record.queue.length === 0) break;
    #|      evictOldest(record);
    #|    }
    #|  }
    #|
    #|  function overflowQueue(record) {
    #|    if (record.terminal) return;
    #|    const errorEvent = { type: 'error', data: 'event-queue-overflow' };
    #|    const closeEvent = {
    #|      type: 'close',
    #|      code: 1006,
    #|      reason: 'event queue overflow',
    #|      wasClean: false,
    #|    };
    #|    const needed = measureEvent(errorEvent) + measureEvent(closeEvent);
    #|    makeRoomFor(record, needed, 2);
    #|    appendEvent(record, errorEvent, measureEvent(errorEvent));
    #|    appendEvent(record, closeEvent, measureEvent(closeEvent));
    #|    record.terminal = true;
    #|    record.state = 'closed';
    #|    destroyHandle(record);
    #|    settlePollWaiter(record);
    #|  }
    #|
    #|  function enqueueEvent(record, event) {
    #|    const bytes = measureEvent(event);
    #|    if (event.type === 'close') {
    #|      makeRoomFor(record, bytes, 1);
    #|      appendEvent(record, event, bytes);
    #|      record.terminal = true;
    #|      record.state = 'closed';
    #|      settlePollWaiter(record);
    #|      return;
    #|    }
    #|    const nonCloseLimit = MAX_EVENTS_PER_SOCKET - 1;
    #|    const byteLimit = MAX_EVENT_BYTES_PER_SOCKET - CLOSE_EVENT_RESERVE_BYTES;
    #|    if (bytes > byteLimit || record.queue.length + 1 > nonCloseLimit ||
    #|        record.queueBytes + bytes > byteLimit) {
    #|      overflowQueue(record);
    #|      return;
    #|    }
    #|    appendEvent(record, event, bytes);
    #|    settlePollWaiter(record);
    #|  }
    #|
    #|  function normalizeCloseField(value, name) {
    #|    if (name === 'code') {
    #|      if (!Number.isInteger(value) || value < 0 || value > 65535) throw TypeError('Invalid WebSocket event');
    #|      return value;
    #|    }
    #|    if (name === 'reason') {
    #|      if (!validUnicodeString(value) || utf8Bytes(value) > 1024) throw TypeError('Invalid WebSocket event');
    #|      return value;
    #|    }
    #|    if (typeof value !== 'boolean') throw TypeError('Invalid WebSocket event');
    #|    return value;
    #|  }
    #|
    #|  function normalizeEvent(input) {
    #|    if (!input || typeof input !== 'object' || Array.isArray(input)) {
    #|      throw TypeError('Invalid WebSocket event');
    #|    }
    #|    switch (input.type) {
    #|      case 'open': {
    #|        const event = { type: 'open' };
    #|        if (input.protocol !== undefined) {
    #|          if (!validUnicodeString(input.protocol) || utf8Bytes(input.protocol) > 256) {
    #|            throw TypeError('Invalid WebSocket event');
    #|          }
    #|          event.protocol = input.protocol;
    #|        }
    #|        return event;
    #|      }
    #|      case 'message':
    #|        if (!validUnicodeString(input.data)) throw TypeError('Invalid WebSocket event');
    #|        return { type: 'message', data: input.data };
    #|      case 'error': {
    #|        const event = { type: 'error' };
    #|        if (input.data !== undefined) {
    #|          if (!validUnicodeString(input.data) || utf8Bytes(input.data) > 256) {
    #|            throw TypeError('Invalid WebSocket event');
    #|          }
    #|          event.data = input.data;
    #|        }
    #|        return event;
    #|      }
    #|      case 'close': {
    #|        const event = { type: 'close' };
    #|        if (input.code !== undefined) event.code = normalizeCloseField(input.code, 'code');
    #|        if (input.reason !== undefined) event.reason = normalizeCloseField(input.reason, 'reason');
    #|        if (input.wasClean !== undefined) event.wasClean = normalizeCloseField(input.wasClean, 'wasClean');
    #|        return event;
    #|      }
    #|      default:
    #|        throw TypeError('Invalid WebSocket event');
    #|    }
    #|  }
    #|
    #|  function receiveEvent(record, input) {
    #|    if (record.revoked || record.terminal) return;
    #|    const event = normalizeEvent(input);
    #|    enqueueEvent(record, event);
    #|  }
    #|
    #|  function validateHandle(handle) {
    #|    return Boolean(handle && typeof handle === 'object' &&
    #|      typeof handle.send === 'function' && typeof handle.close === 'function' &&
    #|      typeof handle.destroy === 'function');
    #|  }
    #|
    #|  function abortOpening(record) {
    #|    if (!record.terminal) {
    #|      enqueueEvent(record, { type: 'close', code: 1006, reason: '', wasClean: false });
    #|    }
    #|    return { events: [] };
    #|  }
    #|
    #|  async function openCommand(command, record) {
    #|    const request = {
    #|      url: command.url,
    #|      method: 'GET',
    #|      resourceType: 'websocket',
    #|      webContentsId: record.webContentsId,
    #|      requestHeaders: { origin: record.origin },
    #|    };
    #|    let hookPromise;
    #|    try {
    #|      if (typeof emoonBeforeSendHeaders !== 'function') throw Error('missing hook');
    #|      hookPromise = Promise.resolve(emoonBeforeSendHeaders(request));
    #|    } catch (_) {
    #|      hookPromise = Promise.reject(Error('hook failed'));
    #|    }
    #|    let hookResult;
    #|    let aborted = false;
    #|    try {
    #|      const hooked = hookPromise.then((result) => ({ hook: true, result }));
    #|      const outcome = await Promise.race([hooked, record.openRevocation, record.openAbort]);
    #|      if (outcome && outcome.hook === true) hookResult = outcome.result;
    #|      else aborted = true;
    #|    } catch (_) {
    #|      removeRecord(record);
    #|      if (record.revoked) throw revokedError();
    #|      throw wsError('EMOON_WS_HOOK_FAILED', 'WebSocket before-send-headers failed');
    #|    } finally {
    #|      record.rejectOpening = null;
    #|      record.openRevocation = null;
    #|      record.resolveOpenAbort = null;
    #|      record.openAbort = null;
    #|    }
    #|    if (record.revoked || !isRegistered(record)) {
    #|      removeRecord(record);
    #|      throw revokedError();
    #|    }
    #|    if (aborted || record.closeRequested) return abortOpening(record);
    #|    let headers;
    #|    try {
    #|      headers = hookHeaders(hookResult);
    #|    } catch (error) {
    #|      removeRecord(record);
    #|      throw error;
    #|    }
    #|    let handle;
    #|    try {
    #|      if (typeof emoonOpenSocket !== 'function') throw Error('missing socket factory');
    #|      handle = emoonOpenSocket(
    #|        command.url,
    #|        command.protocols.slice(),
    #|        headers,
    #|        (event) => receiveEvent(record, event),
    #|      );
    #|      if (!validateHandle(handle)) throw TypeError('invalid socket handle');
    #|    } catch (_) {
    #|      removeRecord(record);
    #|      throw wsError('EMOON_WS_OPEN_FAILED', 'WebSocket open failed');
    #|    }
    #|    if (record.revoked || !isRegistered(record)) {
    #|      try { handle.destroy(); } catch (_) {}
    #|      removeRecord(record);
    #|      throw revokedError();
    #|    }
    #|    record.handle = handle;
    #|    if (!record.terminal) record.state = 'open';
    #|    return { events: [] };
    #|  }
    #|
    #|  function lookupSocket(command, windowId, nativeDocument) {
    #|    const byId = socketsByWindow.get(windowId);
    #|    const record = byId && byId.get(command.id);
    #|    if (!record || record.nativeDocument !== nativeDocument || record.revoked) {
    #|      throw unknownSocketError();
    #|    }
    #|    return record;
    #|  }
    #|
    #|  async function sendCommand(command, record) {
    #|    if (record.state !== 'open' || !record.handle) {
    #|      throw wsError('EMOON_WS_INVALID_STATE', 'WebSocket is not open');
    #|    }
    #|    try {
    #|      const result = await record.handle.send(command.data);
    #|      if (result === false) throw Error('send rejected');
    #|    } catch (_) {
    #|      throw wsError('EMOON_WS_SEND_FAILED', 'WebSocket send failed');
    #|    }
    #|    if (record.revoked) throw revokedError();
    #|    return { events: [] };
    #|  }
    #|
    #|  async function closeCommand(command, record) {
    #|    if (record.state === 'opening') {
    #|      if (!record.closeRequested) {
    #|        record.closeRequested = true;
    #|        if (record.resolveOpenAbort) record.resolveOpenAbort({ abort: true });
    #|      }
    #|      return { events: [] };
    #|    }
    #|    if (record.state === 'closing' || record.state === 'closed' || record.terminal) {
    #|      return { events: [] };
    #|    }
    #|    if (record.state !== 'open' || !record.handle) {
    #|      throw wsError('EMOON_WS_INVALID_STATE', 'WebSocket is not open');
    #|    }
    #|    try {
    #|      const result = record.handle.close(command.code, command.reason);
    #|      if (!record.terminal) record.state = 'closing';
    #|      await result;
    #|    } catch (_) {
    #|      throw wsError('EMOON_WS_CLOSE_FAILED', 'WebSocket close failed');
    #|    }
    #|    if (record.revoked) throw revokedError();
    #|    return { events: [] };
    #|  }
    #|
    #|  async function pollCommand(record) {
    #|    if (record.queue.length > 0) return { events: drainEvents(record) };
    #|    if (record.terminal) return { events: [] };
    #|    if (record.pollWaiter) {
    #|      throw wsError('EMOON_WS_POLL_PENDING', 'WebSocket poll already pending');
    #|    }
    #|    if (typeof setTimeout !== 'function' || typeof clearTimeout !== 'function') {
    #|      throw wsError('EMOON_WS_TIMER_UNAVAILABLE', 'WebSocket poll timer unavailable');
    #|    }
    #|    return await new Promise((resolve, reject) => {
    #|      const waiter = { resolve, reject, timer: null };
    #|      waiter.timer = setTimeout(() => {
    #|        if (record.pollWaiter !== waiter) return;
    #|        record.pollWaiter = null;
    #|        if (record.revoked) {
    #|          reject(revokedError());
    #|          return;
    #|        }
    #|        resolve({ events: drainEvents(record) });
    #|      }, POLL_TIMEOUT_MS);
    #|      record.pollWaiter = waiter;
    #|    });
    #|  }
    #|
    #|  async function commandImpl(input, windowId, nativeDocument, webContentsId, origin) {
    #|    validateEndpoint(windowId, nativeDocument, webContentsId, origin);
    #|    const command = parseCommand(input);
    #|    if (command.op === 'open') {
    #|      let byId = socketsByWindow.get(windowId);
    #|      if (!byId) {
    #|        byId = new Map();
    #|        socketsByWindow.set(windowId, byId);
    #|      }
    #|      if (byId.has(command.id)) {
    #|        throw wsError('EMOON_WS_DUPLICATE_SOCKET', 'Duplicate WebSocket id');
    #|      }
    #|      if (byId.size >= MAX_SOCKETS_PER_WINDOW) {
    #|        throw wsError('EMOON_WS_TOO_MANY_SOCKETS', 'Too many WebSockets for window');
    #|      }
    #|      const record = {
    #|        id: command.id,
    #|        windowId,
    #|        nativeDocument,
    #|        webContentsId,
    #|        origin,
    #|        handle: null,
    #|        state: 'opening',
    #|        terminal: false,
    #|        revoked: false,
    #|        queue: [],
    #|        queueBytes: 0,
    #|        pollWaiter: null,
    #|        rejectOpening: null,
    #|        openRevocation: null,
    #|        closeRequested: false,
    #|        resolveOpenAbort: null,
    #|        openAbort: null,
    #|      };
    #|      record.openRevocation = new Promise((_, reject) => {
    #|        record.rejectOpening = reject;
    #|      });
    #|      record.openAbort = new Promise((resolve) => {
    #|        record.resolveOpenAbort = resolve;
    #|      });
    #|      byId.set(command.id, record);
    #|      return await openCommand(command, record);
    #|    }
    #|    const record = lookupSocket(command, windowId, nativeDocument);
    #|    if (command.op === 'poll') return await pollCommand(record);
    #|    if (command.op === 'send') return await sendCommand(command, record);
    #|    return await closeCommand(command, record);
    #|  }
    #|
    #|  function dropImpl(windowId) {
    #|    if (!Number.isSafeInteger(windowId) || windowId < 1) throw invalidCommandError();
    #|    const byId = socketsByWindow.get(windowId);
    #|    if (!byId) return;
    #|    for (const record of Array.from(byId.values())) revokeRecord(record);
    #|  }
    #|
    #|  return Object.freeze({ command: commandImpl, drop: dropImpl });
    #|})();
    #|
    #|async function emoonSocketCommand(command, windowId, nativeDocument, webContentsId, origin) {
    #|  return await __emoonWsOwner.command(command, windowId, nativeDocument, webContentsId, origin);
    #|}
    #|
    #|function emoonDropSockets(windowId) {
    #|  __emoonWsOwner.drop(windowId);
    #|}
    #|
  s
}
