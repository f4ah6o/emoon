///|
/// Dedicated IPC channel for owner-mediated renderer subresource fetches.
/// It is intercepted by Main before application ipcMain handlers.
fn renderer_resource_channel() -> String {
  "emoon:internal:renderer-resource"
}

///|
fn renderer_resource_checkpoint(win : @electron_v2.ManagedWindow) -> Unit {
  let mut checkpoints = 0
  while checkpoints < 8 {
    ignore(win.isolate.perform_microtask_checkpoint())
    checkpoints = checkpoints + 1
  }
}

///|
fn renderer_resource_reject(
  win : @electron_v2.ManagedWindow,
  resource_id : UInt64,
) -> Unit {
  let code = "__emoonSettleRendererResource(" +
    resource_id.to_string() +
    ", false, \"\")"
  ignore(win.renderer_ctx.eval_script(code, "<renderer-resource-reject>"))
  renderer_resource_checkpoint(win)
}

///|
fn renderer_resource_args(
  window_id : UInt64,
  document : UInt64,
  resource_id : UInt64,
  kind : String,
  reference : String,
  method : String,
  base_url : String,
) -> String {
  "[{\"id\":" +
  resource_id.to_string() +
  ",\"kind\":" +
  Json::string(kind).stringify() +
  ",\"reference\":" +
  Json::string(reference).stringify() +
  ",\"method\":" +
  Json::string(method).stringify() +
  ",\"baseUrl\":" +
  Json::string(base_url).stringify() +
  ",\"window\":" +
  window_id.to_string() +
  ",\"document\":" +
  Json::string(document.to_string()).stringify() +
  "}]"
}

///|
fn stage_renderer_resource_request(
  win : @electron_v2.ManagedWindow,
  window_id : UInt64,
  document : UInt64,
  resource_id : UInt64,
  kind : String,
  reference : String,
  method : String,
) -> Unit {
  let base_url = win.current_url
  if base_url == "" || base_url.length() > 4096 {
    renderer_resource_reject(win, resource_id)
    return
  }
  let args = renderer_resource_args(
    window_id, document, resource_id, kind, reference, method, base_url,
  )
  let request = @libnode_ffi.stage_live_invoke(
    window_id.to_int(),
    document,
    renderer_resource_channel(),
    args,
  )
  if request == 0UL {
    renderer_resource_reject(win, resource_id)
  } else {
    win.add_ipc_pending(request, {
      js_id: resource_id,
      document,
      channel: renderer_resource_channel(),
    })
  }
}

///|
/// Drain renderer-owned resource requests and stage them as live internal IPC.
/// The renderer supplies only the reference/kind; the owner supplies the exact
/// committed document base URL and native window/document identity.
fn stage_renderer_resource_outbox(
  rt : @electron_v2.ElectronV2Runtime,
  id : UInt64,
) -> Unit {
  guard rt.windows.get(id) is Some(win)
  let document = win.ipc_document_token()
  if document == 0UL {
    return
  }
  match win.renderer_ctx.eval_json(
    "__emoonTakeRendererResourceRequests()",
    "<renderer-resource-outbox>",
  ) {
    Some(outbox_json) =>
      match ipc_embedded_json_array(Some(outbox_json)) {
        Some(items) =>
          for item in items {
            match item {
              [
                Number(resource_num, ..),
                String(kind),
                String(reference),
                String(method),
              ] =>
                match json_u64(resource_num) {
                  Some(resource_id) =>
                    if (kind == "script" || kind == "fetch") &&
                      method == "GET" &&
                      reference != "" &&
                      reference.length() <= 4096 {
                      stage_renderer_resource_request(
                        win, id, document, resource_id, kind, reference, method,
                      )
                    } else {
                      renderer_resource_reject(win, resource_id)
                    }
                  None => ()
                }
              _ => ()
            }
          }
        None => ()
      }
    None => ()
  }
}

///|
/// Deliver one internal resource response into the renderer realm. Promise
/// continuations run before the owner serializes the live DOM again.
fn renderer_resource_settle(
  rt : @electron_v2.ElectronV2Runtime,
  id : UInt64,
  resource_id : UInt64,
  success : Bool,
  payload : String,
) -> Unit {
  guard rt.windows.get(id) is Some(win)
  let success_literal = if success { "true" } else { "false" }
  let code = "__emoonSettleRendererResource(" +
    resource_id.to_string() +
    ", " +
    success_literal +
    ", " +
    Json::string(payload).stringify() +
    ")"
  ignore(win.renderer_ctx.eval_script(code, "<renderer-resource-settle>"))
  renderer_resource_checkpoint(win)
  ignore(sync_renderer_dom(rt, id))
}

///|
fn renderer_resources_js() -> String {
  let s =
    #|(() => {
    #|  const g = globalThis;
    #|  if (g.__emoonRendererResourcesInstalled === true) return true;
    #|  if (typeof g.Node !== 'function' || !g.Node.prototype ||
    #|      typeof g.document !== 'object' || !g.document) return false;
    #|  g.__emoonRendererResourcesInstalled = true;
    #|  const document = g.document;
    #|  const outbox = [];
    #|  const pending = new Map();
    #|  const started = new WeakSet();
    #|  let nextId = 1;
    #|
    #|  function enqueue(kind, reference, method, extra) {
    #|    if (outbox.length >= 128) return 0;
    #|    const id = nextId++;
    #|    pending.set(id, Object.assign({ kind }, extra || {}));
    #|    outbox.push([id, kind, String(reference), String(method)]);
    #|    return id;
    #|  }
    #|
    #|  g.__emoonTakeRendererResourceRequests = () => {
    #|    if (outbox.length === 0) return '[]';
    #|    const json = JSON.stringify(outbox);
    #|    outbox.length = 0;
    #|    return json;
    #|  };
    #|
    #|  function decodeBase64(text) {
    #|    const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    #|    const clean = String(text || '').replace(/\s+/g, '');
    #|    if (clean.length % 4 !== 0) throw Error('Invalid resource body encoding');
    #|    const bytes = [];
    #|    for (let i = 0; i < clean.length; i += 4) {
    #|      const c0 = clean[i];
    #|      const c1 = clean[i + 1];
    #|      const c2 = clean[i + 2];
    #|      const c3 = clean[i + 3];
    #|      const v0 = alphabet.indexOf(c0);
    #|      const v1 = alphabet.indexOf(c1);
    #|      const v2 = c2 === '=' ? 0 : alphabet.indexOf(c2);
    #|      const v3 = c3 === '=' ? 0 : alphabet.indexOf(c3);
    #|      if (v0 < 0 || v1 < 0 || (c2 !== '=' && v2 < 0) || (c3 !== '=' && v3 < 0)) {
    #|        throw Error('Invalid resource body encoding');
    #|      }
    #|      bytes.push((v0 << 2) | (v1 >> 4));
    #|      if (c2 !== '=') bytes.push(((v1 & 15) << 4) | (v2 >> 2));
    #|      if (c3 !== '=') bytes.push(((v2 & 3) << 6) | v3);
    #|    }
    #|    return new Uint8Array(bytes);
    #|  }
    #|
    #|  function decodeUtf8(bytes) {
    #|    let out = '';
    #|    let i = 0;
    #|    while (i < bytes.length) {
    #|      const first = bytes[i];
    #|      if (first < 0x80) {
    #|        out += String.fromCharCode(first);
    #|        i += 1;
    #|        continue;
    #|      }
    #|      let needed = 0;
    #|      let code = 0;
    #|      let minimum = 0;
    #|      if ((first & 0xe0) === 0xc0) {
    #|        needed = 1; code = first & 0x1f; minimum = 0x80;
    #|      } else if ((first & 0xf0) === 0xe0) {
    #|        needed = 2; code = first & 0x0f; minimum = 0x800;
    #|      } else if ((first & 0xf8) === 0xf0) {
    #|        needed = 3; code = first & 0x07; minimum = 0x10000;
    #|      } else {
    #|        out += '\ufffd'; i += 1; continue;
    #|      }
    #|      if (i + needed >= bytes.length) {
    #|        out += '\ufffd'; i += 1; continue;
    #|      }
    #|      let valid = true;
    #|      for (let j = 1; j <= needed; j++) {
    #|        const part = bytes[i + j];
    #|        if ((part & 0xc0) !== 0x80) { valid = false; break; }
    #|        code = (code << 6) | (part & 0x3f);
    #|      }
    #|      if (!valid || code < minimum || code > 0x10ffff ||
    #|          (code >= 0xd800 && code <= 0xdfff)) {
    #|        out += '\ufffd'; i += 1; continue;
    #|      }
    #|      out += String.fromCodePoint(code);
    #|      i += needed + 1;
    #|    }
    #|    return out;
    #|  }
    #|
    #|  function makeHeaders(input) {
    #|    const values = new Map();
    #|    if (input && typeof input === 'object') {
    #|      for (const key of Object.keys(input)) {
    #|        values.set(String(key).toLowerCase(), String(input[key]));
    #|      }
    #|    }
    #|    const api = {
    #|      get(name) { const value = values.get(String(name).toLowerCase()); return value === undefined ? null : value; },
    #|      has(name) { return values.has(String(name).toLowerCase()); },
    #|      forEach(fn) { values.forEach((value, key) => fn(value, key, api)); },
    #|      entries: function* entries() { yield* values.entries(); },
    #|      keys: function* keys() { yield* values.keys(); },
    #|      values: function* valuesIterator() { yield* values.values(); },
    #|    };
    #|    return api;
    #|  }
    #|
    #|  function responseBytes(payload) {
    #|    const bytes = decodeBase64(payload && payload.bodyBase64);
    #|    const expected = Number(payload && payload.byteLength);
    #|    if (Number.isSafeInteger(expected) && expected !== bytes.length) {
    #|      throw Error('Invalid renderer resource body');
    #|    }
    #|    return bytes;
    #|  }
    #|
    #|  function makeResponse(payload) {
    #|    const bytes = responseBytes(payload);
    #|    const status = Number(payload.status);
    #|    let used = false;
    #|    function consume(kind) {
    #|      if (used) return Promise.reject(TypeError('Body has already been consumed'));
    #|      used = true;
    #|      if (kind === 'arrayBuffer') {
    #|        return Promise.resolve(bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength));
    #|      }
    #|      const text = decodeUtf8(bytes);
    #|      if (kind === 'json') return Promise.resolve(JSON.parse(text));
    #|      return Promise.resolve(text);
    #|    }
    #|    const headers = makeHeaders(payload.headers);
    #|    return {
    #|      url: String(payload.url || ''),
    #|      status,
    #|      statusText: '',
    #|      ok: status >= 200 && status < 300,
    #|      redirected: false,
    #|      type: 'basic',
    #|      headers,
    #|      arrayBuffer() { return consume('arrayBuffer'); },
    #|      text() { return consume('text'); },
    #|      json() { return consume('json'); },
    #|      clone() { return makeResponse(payload); },
    #|      get bodyUsed() { return used; },
    #|    };
    #|  }
    #|
    #|  function fireScriptEvent(node, type) {
    #|    if (!node) return;
    #|    let event;
    #|    try {
    #|      event = new g.Event(type, { bubbles: false, cancelable: false });
    #|    } catch {
    #|      event = { type, target: node };
    #|    }
    #|    try {
    #|      const handler = node['on' + type];
    #|      if (typeof handler === 'function') handler.call(node, event);
    #|    } catch {}
    #|    try {
    #|      if (typeof node.dispatchEvent === 'function') node.dispatchEvent(event);
    #|    } catch {}
    #|  }
    #|
    #|  function failEntry(entry) {
    #|    if (entry.kind === 'fetch') {
    #|      entry.reject(Error('Renderer resource request failed'));
    #|    } else {
    #|      fireScriptEvent(entry.node, 'error');
    #|    }
    #|  }
    #|
    #|  function finishFetch(entry, payload) {
    #|    try {
    #|      entry.resolve(makeResponse(payload));
    #|    } catch (error) {
    #|      entry.reject(error);
    #|    }
    #|  }
    #|
    #|  function finishScript(entry, payload) {
    #|    const node = entry.node;
    #|    const status = payload && Number(payload.status);
    #|    if (!payload || !Number.isInteger(status) || status < 200 || status >= 300) {
    #|      fireScriptEvent(node, 'error');
    #|      return;
    #|    }
    #|    try {
    #|      const source = decodeUtf8(responseBytes(payload));
    #|      const url = String(payload.url || '');
    #|      (0, eval)(source + '\n//# sourceURL=' + url);
    #|      fireScriptEvent(node, 'load');
    #|    } catch {
    #|      fireScriptEvent(node, 'error');
    #|    }
    #|  }
    #|
    #|  g.__emoonSettleRendererResource = (id, success, payloadJson) => {
    #|    const key = Number(id);
    #|    const entry = pending.get(key);
    #|    if (!entry) return false;
    #|    pending.delete(key);
    #|    if (!success) {
    #|      failEntry(entry);
    #|      return true;
    #|    }
    #|    let payload;
    #|    try {
    #|      payload = JSON.parse(String(payloadJson));
    #|    } catch (error) {
    #|      if (entry.kind === 'fetch') entry.reject(error);
    #|      else fireScriptEvent(entry.node, 'error');
    #|      return true;
    #|    }
    #|    if (entry.kind === 'fetch') finishFetch(entry, payload);
    #|    else finishScript(entry, payload);
    #|    return true;
    #|  };
    #|
    #|  function inputReference(input) {
    #|    if (typeof input === 'string') return input;
    #|    if (input && typeof input.url === 'string') return input.url;
    #|    throw TypeError('Unsupported fetch input');
    #|  }
    #|
    #|  function rendererFetch(input, init) {
    #|    let reference;
    #|    let method = 'GET';
    #|    try {
    #|      reference = inputReference(input);
    #|      if (input && typeof input === 'object' && typeof input.method === 'string') {
    #|        method = input.method;
    #|      }
    #|      if (init && typeof init.method === 'string') method = init.method;
    #|      method = method.toUpperCase();
    #|      if (method !== 'GET') throw TypeError('Only GET fetch is supported for custom protocol resources');
    #|    } catch (error) {
    #|      return Promise.reject(error);
    #|    }
    #|    return new Promise((resolve, reject) => {
    #|      const id = enqueue('fetch', reference, method, { resolve, reject });
    #|      if (id === 0) reject(Error('Renderer resource queue is full'));
    #|    });
    #|  }
    #|
    #|  const hostFetch = typeof g.fetch === 'function' ? g.fetch.bind(g) : null;
    #|  g.fetch = function fetch(input, init) {
    #|    try {
    #|      const reference = inputReference(input);
    #|      if (hostFetch && /^https?:\/\//i.test(reference)) return hostFetch(input, init);
    #|    } catch {}
    #|    return rendererFetch(input, init);
    #|  };
    #|
    #|  function isConnected(node) {
    #|    let current = node;
    #|    while (current && current.parentNode) current = current.parentNode;
    #|    return current === document;
    #|  }
    #|
    #|  function scriptReference(node) {
    #|    if (typeof node.src === 'string' && node.src !== '') return node.src;
    #|    if (typeof node.getAttribute === 'function') return node.getAttribute('src') || '';
    #|    return '';
    #|  }
    #|
    #|  function scriptType(node) {
    #|    const property = typeof node.type === 'string' ? node.type : '';
    #|    const attribute = typeof node.getAttribute === 'function' ? node.getAttribute('type') || '' : '';
    #|    return String(property || attribute).trim().toLowerCase();
    #|  }
    #|
    #|  function classicScriptType(type) {
    #|    return type === '' || type === 'text/javascript' || type === 'application/javascript' ||
    #|      type === 'text/ecmascript' || type === 'application/ecmascript';
    #|  }
    #|
    #|  function maybeStartScript(node) {
    #|    if (started.has(node) || !isConnected(node)) return;
    #|    const reference = scriptReference(node);
    #|    if (!reference) {
    #|      const source = node.text || node.textContent;
    #|      if (!source || !classicScriptType(scriptType(node))) return;
    #|      started.add(node);
    #|      const previous = document.currentScript;
    #|      try {
    #|        document.currentScript = node;
    #|        (0, eval)(source);
    #|      } finally { document.currentScript = previous; }
    #|      return;
    #|    }
    #|    started.add(node);
    #|    const type = scriptType(node);
    #|    if (type === 'module') {
    #|      Promise.resolve().then(() => fireScriptEvent(node, 'error'));
    #|      return;
    #|    }
    #|    if (!classicScriptType(type)) return;
    #|    const id = enqueue('script', reference, 'GET', { node });
    #|    if (id === 0) fireScriptEvent(node, 'error');
    #|  }
    #|
    #|  function scanInserted(node) {
    #|    if (!node || typeof node !== 'object') return;
    #|    if (node.nodeType === 1 && node.localName === 'script') maybeStartScript(node);
    #|    if (node.childNodes && typeof node.childNodes.length === 'number') {
    #|      for (const child of node.childNodes.slice()) scanInserted(child);
    #|    }
    #|  }
    #|
    #|  function markExisting(node) {
    #|    if (!node || typeof node !== 'object') return;
    #|    if (node.nodeType === 1 && node.localName === 'script') started.add(node);
    #|    if (node.childNodes && typeof node.childNodes.length === 'number') {
    #|      for (const child of node.childNodes.slice()) markExisting(child);
    #|    }
    #|  }
    #|  markExisting(document);
    #|
    #|  const prototype = g.Node.prototype;
    #|  const originalAppendChild = prototype.appendChild;
    #|  const originalInsertBefore = prototype.insertBefore;
    #|  if (typeof originalAppendChild === 'function') {
    #|    prototype.appendChild = function appendChild(child) {
    #|      const result = originalAppendChild.call(this, child);
    #|      scanInserted(child);
    #|      return result;
    #|    };
    #|  }
    #|  if (typeof originalInsertBefore === 'function') {
    #|    prototype.insertBefore = function insertBefore(child, reference) {
    #|      const result = originalInsertBefore.call(this, child, reference);
    #|      scanInserted(child);
    #|      return result;
    #|    };
    #|  }
    #|  return true;
    #|})();
    #|
  s
}

///|
/// Install the generic renderer resource bridge into one live document. The
/// owner calls this after body initialization and before evaluating the first
/// document script. Installation is idempotent within that renderer context.
fn install_renderer_resources(win : @electron_v2.ManagedWindow) -> Unit {
  ignore(win.renderer_ctx.eval_script(renderer_resources_js(), "<renderer-resources>"))
}
