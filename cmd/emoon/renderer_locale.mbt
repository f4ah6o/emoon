///|
let renderer_dom_bootstrap_base_cache : Ref[String?] = { val: None }

///|
let preload_dom_bootstrap_base_cache : Ref[String?] = { val: None }

///|
fn locale_env_setup_js() -> String {
  for key in ["LC_ALL", "LC_MESSAGES", "LANG"] {
    if @env.get_env_var(key) is Some(raw) && !raw.is_empty() {
      let setup =
        #|(raw => {
        #|  const tag = raw.split(/[.@]/)[0].replaceAll("_", "-");
        #|  if (!/^[a-z]{2,3}(-[a-z0-9]{2,8})*$/i.test(tag)) return;
        #|  const language = tag.split("-")[0];
        #|  navigator.language = tag;
        #|  navigator.languages = tag === language ? [tag] : [tag, language];
        #|})
      return ";" + setup + "(" + Json::string(raw).stringify() + ");"
    }
  }
  ""
}

///|
/// Lightweight DOM/EventTarget bootstrap for isolated Preload realms.
/// Preload never renders layout into Crater, so it only needs Event/EventTarget,
/// document/window lifecycle dispatch, location, navigator locale, and basic timers.
fn preload_dom_bootstrap() -> String {
  let bootstrap = match preload_dom_bootstrap_base_cache.val {
    Some(cached) => cached
    None => {
      let src =
        #|(() => {
        #|  const g = globalThis;
        #|  class Event {
        #|    constructor(type, init = {}) {
        #|      this.type = String(type);
        #|      this.bubbles = Boolean(init && init.bubbles);
        #|      this.cancelable = Boolean(init && init.cancelable);
        #|      this.defaultPrevented = false;
        #|      this.target = null;
        #|      this.currentTarget = null;
        #|      this.timeStamp = Date.now();
        #|      if (init && typeof init === 'object') {
        #|        for (const k of Object.keys(init)) {
        #|          if (!(k in this)) this[k] = init[k];
        #|        }
        #|      }
        #|    }
        #|    preventDefault() { if (this.cancelable) this.defaultPrevented = true; }
        #|    stopPropagation() {}
        #|    stopImmediatePropagation() { this._stopped = true; }
        #|  }
        #|  class CustomEvent extends Event {
        #|    constructor(type, init = {}) {
        #|      super(type, init);
        #|      this.detail = init && 'detail' in init ? init.detail : null;
        #|    }
        #|  }
        #|  class EventTarget {
        #|    constructor() { this._listeners = new Map(); }
        #|    addEventListener(type, listener, opts) {
        #|      if (typeof listener !== 'function') return;
        #|      const key = String(type);
        #|      let list = this._listeners.get(key);
        #|      if (!list) { list = []; this._listeners.set(key, list); }
        #|      if (list.some(e => e.listener === listener)) return;
        #|      list.push({ listener, once: Boolean(opts && typeof opts === 'object' ? opts.once : false) });
        #|    }
        #|    removeEventListener(type, listener) {
        #|      const list = this._listeners.get(String(type));
        #|      if (!list) return;
        #|      const i = list.findIndex(e => e.listener === listener);
        #|      if (i >= 0) list.splice(i, 1);
        #|    }
        #|    dispatchEvent(event) {
        #|      if (!event || typeof event.type !== 'string') return true;
        #|      event.target = event.target || this;
        #|      event.currentTarget = this;
        #|      const list = this._listeners.get(event.type);
        #|      if (list) {
        #|        for (const entry of list.slice()) {
        #|          if (entry.once) this.removeEventListener(event.type, entry.listener);
        #|          entry.listener.call(this, event);
        #|          if (event._stopped) break;
        #|        }
        #|      }
        #|      return !event.defaultPrevented;
        #|    }
        #|  }
        #|  g.Event = Event;
        #|  g.CustomEvent = CustomEvent;
        #|  g.EventTarget = EventTarget;
        #|  const winTarget = new EventTarget();
        #|  g.window = g;
        #|  g.self = g;
        #|  g.addEventListener = (t, l, o) => winTarget.addEventListener(t, l, o);
        #|  g.removeEventListener = (t, l) => winTarget.removeEventListener(t, l);
        #|  g.dispatchEvent = (e) => winTarget.dispatchEvent(e);
        #|  const doc = new EventTarget();
        #|  doc.readyState = 'loading';
        #|  doc.visibilityState = 'visible';
        #|  doc.hidden = false;
        #|  doc.location = {};
        #|  doc.URL = 'about:blank';
        #|  doc.documentURI = 'about:blank';
        #|  doc.baseURI = 'about:blank';
        #|  class PreloadElement extends EventTarget {
        #|    constructor() {
        #|      super();
        #|      const attrs = new Map();
        #|      this._attrs = attrs;
        #|      const toAttr = (k) => 'data-' + String(k).replace(/[A-Z]/g, (m) => '-' + m.toLowerCase());
        #|      this.dataset = new Proxy({}, {
        #|        get(_t, prop) {
        #|          if (typeof prop !== 'string') return undefined;
        #|          const v = attrs.get(toAttr(prop));
        #|          return v === undefined ? undefined : v;
        #|        },
        #|        set(_t, prop, value) {
        #|          if (typeof prop === 'string') attrs.set(toAttr(prop), String(value));
        #|          return true;
        #|        },
        #|        deleteProperty(_t, prop) {
        #|          if (typeof prop === 'string') attrs.delete(toAttr(prop));
        #|          return true;
        #|        },
        #|      });
        #|    }
        #|    getAttribute(name) {
        #|      const k = String(name).toLowerCase();
        #|      return this._attrs.has(k) ? this._attrs.get(k) : null;
        #|    }
        #|    setAttribute(name, value) { this._attrs.set(String(name).toLowerCase(), String(value)); }
        #|    removeAttribute(name) { this._attrs.delete(String(name).toLowerCase()); }
        #|    hasAttribute(name) { return this._attrs.has(String(name).toLowerCase()); }
        #|  }
        #|  doc.documentElement = new PreloadElement();
        #|  doc.head = new PreloadElement();
        #|  doc.body = new PreloadElement();
        #|  doc.getElementById = () => null;
        #|  doc.querySelector = () => null;
        #|  doc.querySelectorAll = () => [];
        #|  g.document = doc;
        #|  g.location = doc.location;
        #|  g.navigator = {
        #|    language: 'en-US',
        #|    languages: ['en-US'],
        #|    userAgent: 'Mozilla/5.0 (X11; Linux x86_64) emoon',
        #|    platform: 'Linux x86_64',
        #|  };
        #|  if (typeof g.queueMicrotask !== 'function') {
        #|    g.queueMicrotask = (fn) => { Promise.resolve().then(fn); };
        #|  }
        #|  let nextTimer = 1;
        #|  const cancelledTimers = new Set();
        #|  if (typeof g.setTimeout !== 'function') {
        #|    g.setTimeout = (fn, _delay, ...args) => {
        #|      const id = nextTimer++;
        #|      if (typeof fn === 'function') {
        #|        Promise.resolve().then(() => {
        #|          if (!cancelledTimers.delete(id)) fn(...args);
        #|        });
        #|      }
        #|      return id;
        #|    };
        #|    g.clearTimeout = (id) => { cancelledTimers.add(Number(id)); };
        #|  }
        #|  if (typeof g.setInterval !== 'function') {
        #|    g.setInterval = () => nextTimer++;
        #|    g.clearInterval = (id) => { cancelledTimers.add(Number(id)); };
        #|  }
        #|})();
      let compacted = @heme_renderer.compact_js_source(src)
      preload_dom_bootstrap_base_cache.val = Some(compacted)
      compacted
    }
  }
  bootstrap + locale_env_setup_js()
}

///|
// Pass only the locale to the renderer and isolated preload worlds, and patch
// DOM layout/motion primitives needed by React 19 chat flow transitions.
fn renderer_dom_bootstrap() -> String {
  let bootstrap = match renderer_dom_bootstrap_base_cache.val {
    Some(cached) => cached
    None => {
      let motion_patch =
        #|;(() => {
        #|  const g = globalThis;
        #|  if (typeof g.Node === 'function') {
        #|    g.Node.DOCUMENT_POSITION_DISCONNECTED = 1;
        #|    g.Node.DOCUMENT_POSITION_PRECEDING = 2;
        #|    g.Node.DOCUMENT_POSITION_FOLLOWING = 4;
        #|    g.Node.DOCUMENT_POSITION_CONTAINS = 8;
        #|    g.Node.DOCUMENT_POSITION_CONTAINED_BY = 16;
        #|    g.Node.DOCUMENT_POSITION_IMPLEMENTATION_SPECIFIC = 32;
        #|    if (typeof g.Node.prototype.compareDocumentPosition !== 'function') {
        #|      g.Node.prototype.compareDocumentPosition = function compareDocumentPosition(other) {
        #|        if (other === this) return 0;
        #|        if (!(other instanceof g.Node)) return 1 | 32;
        #|        if (this.getRootNode() !== other.getRootNode()) {
        #|          return 1 | 32 | ((this._uid || 0) < (other._uid || 0) ? 4 : 2);
        #|        }
        #|        if (this.contains(other)) return 16 | 4;
        #|        if (other.contains(this)) return 8 | 2;
        #|        const ancestorsA = [];
        #|        for (let cur = this; cur; cur = cur.parentNode) ancestorsA.push(cur);
        #|        const ancestorsB = [];
        #|        for (let cur = other; cur; cur = cur.parentNode) ancestorsB.push(cur);
        #|        let i = ancestorsA.length - 1;
        #|        let j = ancestorsB.length - 1;
        #|        while (i >= 0 && j >= 0 && ancestorsA[i] === ancestorsB[j]) { i--; j--; }
        #|        const lca = ancestorsA[i + 1];
        #|        if (!lca) return 1 | 32 | ((this._uid || 0) < (other._uid || 0) ? 4 : 2);
        #|        const idxA = lca.childNodes.indexOf(ancestorsA[i]);
        #|        const idxB = lca.childNodes.indexOf(ancestorsB[j]);
        #|        return idxA < idxB ? 4 : 2;
        #|      };
        #|    }
        #|  }
        #|  if (typeof g.getComputedStyle === 'function') {
        #|    const baseGetComputedStyle = g.getComputedStyle;
        #|    g.getComputedStyle = (el) => {
        #|      const result = baseGetComputedStyle(el);
        #|      for (const key of ['marginLeft', 'marginRight', 'marginTop', 'marginBottom']) {
        #|        if (!(key in result) || result[key] === '') {
        #|          Object.defineProperty(result, key, { value: (el && el.style && el.style[key]) || '0px', enumerable: true, configurable: true });
        #|        }
        #|      }
        #|      return result;
        #|    };
        #|  }
        #|  if (typeof g.setTimeout === 'function' && typeof g.clearTimeout === 'function') {
        #|    g.requestAnimationFrame = (cb) => {
        #|      if (typeof cb !== 'function') throw new TypeError('requestAnimationFrame callback must be a function');
        #|      return g.setTimeout(() => cb(Date.now()), 16);
        #|    };
        #|    g.cancelAnimationFrame = (id) => { g.clearTimeout(id); };
        #|  }
        #|})();
      let compacted = @heme_renderer.compact_js_source(
        @electron_v2.react19_dom_bootstrap_js() + motion_patch,
      )
      renderer_dom_bootstrap_base_cache.val = Some(compacted)
      compacted
    }
  }
  bootstrap + locale_env_setup_js()
}
