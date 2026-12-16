///|
/// Renderer V8 Context bootstrap providing the P0 browser DOM surface required
/// to run unmodified React 19 applications without exposing any Node.js APIs:
/// - `MessageChannel` / `MessagePort` (used by React 19 scheduler)
/// - `EventTarget` / `Event` / `KeyboardEvent` / `CompositionEvent` / `FocusEvent` (capture + bubble)
/// - `Document` / `Element` / `HTMLElement` / `HTMLInputElement` / `HTMLTextAreaElement`
///   with native `value` property descriptors for React controlled inputs
/// - `document.activeElement`, `focus()`, `blur()`
/// - Synchronous `element.getBoundingClientRect()` backed by `__emoonSyncRect` (Crater)
/// - `MutationObserver` and `ResizeObserver`
pub fn react19_dom_bootstrap_js() -> String {
  let s =
    #|(() => {
    #|  const g = globalThis;
    #|  class Event {
    #|    constructor(type, init = {}) {
    #|      this.type = String(type);
    #|      this.bubbles = Boolean(init.bubbles);
    #|      this.cancelable = Boolean(init.cancelable);
    #|      this.defaultPrevented = false;
    #|      this.target = null;
    #|      this.currentTarget = null;
    #|      this.eventPhase = 0;
    #|      this.timeStamp = Date.now();
    #|      this._stopped = false;
    #|      this._stoppedImmediate = false;
    #|      this._path = [];
    #|      Object.assign(this, init);
    #|    }
    #|    preventDefault() { if (this.cancelable) this.defaultPrevented = true; }
    #|    stopPropagation() { this._stopped = true; }
    #|    stopImmediatePropagation() { this._stopped = true; this._stoppedImmediate = true; }
    #|    composedPath() { return this._path.slice(); }
    #|  }
    #|  class CustomEvent extends Event {
    #|    constructor(type, init = {}) { super(type, init); this.detail = init.detail ?? null; }
    #|  }
    #|  class UIEvent extends Event {}
    #|  class MouseEvent extends UIEvent {
    #|    constructor(type, init = {}) {
    #|      super(type, init);
    #|      this.button = typeof init.button === 'number' ? init.button : 0;
    #|      this.clientX = typeof init.clientX === 'number' ? init.clientX : 0;
    #|      this.clientY = typeof init.clientY === 'number' ? init.clientY : 0;
    #|    }
    #|  }
    #|  class KeyboardEvent extends UIEvent {
    #|    constructor(type, init = {}) {
    #|      super(type, init);
    #|      this.key = init.key ?? '';
    #|      this.code = init.code ?? '';
    #|      this.shiftKey = Boolean(init.shiftKey);
    #|      this.isComposing = Boolean(init.isComposing);
    #|    }
    #|  }
    #|  class InputEvent extends UIEvent {
    #|    constructor(type, init = {}) { super(type, init); this.data = init.data != null ? String(init.data) : null; }
    #|  }
    #|  class CompositionEvent extends UIEvent {
    #|    constructor(type, init = {}) { super(type, init); this.data = init.data ?? ''; }
    #|  }
    #|  class FocusEvent extends UIEvent {}
    #|
    #|  function parseCapture(opts) {
    #|    return typeof opts === 'boolean' ? opts : Boolean(opts && opts.capture);
    #|  }
    #|  function parseOnce(opts) {
    #|    return Boolean(opts && typeof opts === 'object' && opts.once);
    #|  }
    #|  function invokeEventListeners(node, ev, capturePhase) {
    #|    const list = node._listeners && node._listeners.get(ev.type);
    #|    if (list && list.length > 0) {
    #|      for (const l of list.slice()) {
    #|        if (l.capture !== capturePhase || l.removed) continue;
    #|        if (l.once) EventTarget.prototype.removeEventListener.call(node, ev.type, l.fn, { capture: l.capture });
    #|        l.fn.call(node, ev);
    #|        if (ev._stoppedImmediate) return;
    #|      }
    #|    }
    #|    if (!capturePhase && ev.type === 'click' && typeof node._onclick === 'function' && !ev._stoppedImmediate) {
    #|      node._onclick.call(node, ev);
    #|    }
    #|  }
    #|  class EventTarget {
    #|    constructor() { this._listeners = new Map(); }
    #|    addEventListener(type, fn, opts) {
    #|      if (typeof fn !== 'function') return;
    #|      const capture = parseCapture(opts);
    #|      const once = parseOnce(opts);
    #|      if (!this._listeners.has(type)) this._listeners.set(type, []);
    #|      const list = this._listeners.get(type);
    #|      if (list.some(l => l.fn === fn && l.capture === capture)) return;
    #|      list.push({ fn, capture, once });
    #|    }
    #|    removeEventListener(type, fn, opts) {
    #|      const list = this._listeners.get(type);
    #|      if (!list) return;
    #|      const capture = parseCapture(opts);
    #|      const idx = list.findIndex(l => l.fn === fn && l.capture === capture);
    #|      if (idx >= 0) { list[idx].removed = true; list.splice(idx, 1); }
    #|    }
    #|    dispatchEvent(ev) {
    #|      if (!ev || !ev.type) return true;
    #|      ev.target = this;
    #|      const path = [];
    #|      let cur = this;
    #|      while (cur) { path.push(cur); cur = cur.parentNode; }
    #|      if (path[path.length - 1] !== document && this !== g) path.push(document);
    #|      if (path[path.length - 1] !== g) path.push(g);
    #|      ev._path = path;
    #|      for (let i = path.length - 1; i >= 1; i--) {
    #|        if (ev._stopped) break;
    #|        const node = path[i];
    #|        ev.currentTarget = node; ev.eventPhase = 1;
    #|        invokeEventListeners(node, ev, true);
    #|      }
    #|      if (!ev._stopped) {
    #|        ev.currentTarget = this; ev.eventPhase = 2;
    #|        invokeEventListeners(this, ev, true);
    #|        if (!ev._stoppedImmediate) invokeEventListeners(this, ev, false);
    #|      }
    #|      if (ev.bubbles && !ev._stopped) {
    #|        for (let i = 1; i < path.length; i++) {
    #|          if (ev._stopped) break;
    #|          const node = path[i];
    #|          ev.currentTarget = node; ev.eventPhase = 3;
    #|          invokeEventListeners(node, ev, false);
    #|        }
    #|      }
    #|      ev.currentTarget = null;
    #|      ev.eventPhase = 0;
    #|      return !ev.defaultPrevented;
    #|    }
    #|  }
    #|
    #|  let nextUid = 1;
    #|  class Node extends EventTarget {
    #|    constructor(nodeType, nodeName) {
    #|      super();
    #|      this._uid = nextUid++;
    #|      this.nodeType = nodeType;
    #|      this.nodeName = nodeName;
    #|      this.parentNode = null;
    #|      this.childNodes = [];
    #|    }
    #|    get firstChild() { return this.childNodes[0] || null; }
    #|    get lastChild() { return this.childNodes[this.childNodes.length - 1] || null; }
    #|    get nextSibling() {
    #|      if (!this.parentNode) return null;
    #|      const idx = this.parentNode.childNodes.indexOf(this);
    #|      return idx >= 0 ? (this.parentNode.childNodes[idx + 1] || null) : null;
    #|    }
    #|    get previousSibling() {
    #|      if (!this.parentNode) return null;
    #|      const idx = this.parentNode.childNodes.indexOf(this);
    #|      return idx > 0 ? this.parentNode.childNodes[idx - 1] : null;
    #|    }
    #|    get ownerDocument() { return this.nodeType === 9 ? null : document; }
    #|    get parentElement() { return this.parentNode && this.parentNode.nodeType === 1 ? this.parentNode : null; }
    #|    contains(other) {
    #|      let cur = other;
    #|      while (cur) { if (cur === this) return true; cur = cur.parentNode; }
    #|      return false;
    #|    }
    #|    getRootNode() {
    #|      let cur = this;
    #|      while (cur.parentNode) cur = cur.parentNode;
    #|      return cur;
    #|    }
    #|    replaceChild(newChild, oldChild) {
    #|      this.insertBefore(newChild, oldChild);
    #|      this.removeChild(oldChild);
    #|      return oldChild;
    #|    }
    #|    remove() {
    #|      if (this.parentNode) this.parentNode.removeChild(this);
    #|    }
    #|    insertBefore(child, refNode) {
    #|      if (!refNode) return this.appendChild(child);
    #|      if (child.nodeType === 11) {
    #|        for (const c of child.childNodes.slice()) this.insertBefore(c, refNode);
    #|        return child;
    #|      }
    #|      if (child.parentNode) child.parentNode.removeChild(child);
    #|      const idx = this.childNodes.indexOf(refNode);
    #|      if (idx < 0) return this.appendChild(child);
    #|      child.parentNode = this;
    #|      this.childNodes.splice(idx, 0, child);
    #|      if (typeof g.__emoonMarkDirty === 'function') g.__emoonMarkDirty();
    #|      return child;
    #|    }
    #|    appendChild(child) {
    #|      if (child.nodeType === 11) {
    #|        for (const c of child.childNodes.slice()) this.appendChild(c);
    #|        return child;
    #|      }
    #|      if (child.parentNode) child.parentNode.removeChild(child);
    #|      child.parentNode = this;
    #|      this.childNodes.push(child);
    #|      if (typeof g.__emoonMarkDirty === 'function') g.__emoonMarkDirty();
    #|      return child;
    #|    }
    #|    removeChild(child) {
    #|      const i = this.childNodes.indexOf(child);
    #|      if (i >= 0) { this.childNodes.splice(i, 1); child.parentNode = null; }
    #|      if (typeof g.__emoonMarkDirty === 'function') g.__emoonMarkDirty();
    #|      return child;
    #|    }
    #|    get textContent() {
    #|      if (this.nodeType === 3) return this.data;
    #|      return this.childNodes.map(c => c.textContent).join('');
    #|    }
    #|    set textContent(v) {
    #|      for (const c of this.childNodes) c.parentNode = null;
    #|      this.childNodes = [];
    #|      if (v !== '' && v != null) this.appendChild(new Text(String(v)));
    #|      if (typeof g.__emoonMarkDirty === 'function') g.__emoonMarkDirty();
    #|    }
    #|  }
    #|  Node.ELEMENT_NODE = 1;
    #|  Node.TEXT_NODE = 3;
    #|  Node.COMMENT_NODE = 8;
    #|  Node.DOCUMENT_NODE = 9;
    #|  Node.DOCUMENT_FRAGMENT_NODE = 11;
    #|  class Text extends Node {
    #|    constructor(data) { super(3, '#text'); this.data = String(data); }
    #|    get nodeValue() { return this.data; }
    #|    set nodeValue(v) { this.data = String(v); if (typeof g.__emoonMarkDirty === 'function') g.__emoonMarkDirty(); }
    #|    cloneNode() { return new Text(this.data); }
    #|  }
    #|  class Comment extends Node {
    #|    constructor(data) { super(8, '#comment'); this.data = String(data); }
    #|    cloneNode() { return new Comment(this.data); }
    #|  }
    #|  class DocumentFragment extends Node {
    #|    constructor() { super(11, '#document-fragment'); }
    #|    get children() { return this.childNodes.filter(c => c.nodeType === 1); }
    #|    cloneNode(deep) {
    #|      const f = new DocumentFragment();
    #|      if (deep) for (const c of this.childNodes) f.appendChild(c.cloneNode(true));
    #|      return f;
    #|    }
    #|  }
    #|  function createStyleObject(el) {
    #|    const map = new Map();
    #|    const toKebab = (k) => String(k).replace(/[A-Z]/g, (m) => '-' + m.toLowerCase());
    #|    const target = {
    #|      setProperty(k, v) { map.set(toKebab(k), String(v)); if (typeof g.__emoonMarkDirty === 'function') g.__emoonMarkDirty(); },
    #|      getPropertyValue(k) { return map.get(toKebab(k)) || ''; },
    #|      removeProperty(k) { const key = toKebab(k); const prev = map.get(key) || ''; map.delete(key); if (typeof g.__emoonMarkDirty === 'function') g.__emoonMarkDirty(); return prev; },
    #|      get cssText() { return [...map.entries()].map(([k, v]) => `${k}:${v}`).join(';'); },
    #|      set cssText(v) {
    #|        map.clear();
    #|        for (const part of String(v || '').split(';')) {
    #|          const idx = part.indexOf(':');
    #|          if (idx > 0) map.set(part.slice(0, idx).trim(), part.slice(idx + 1).trim());
    #|        }
    #|        if (typeof g.__emoonMarkDirty === 'function') g.__emoonMarkDirty();
    #|      },
    #|    };
    #|    return new Proxy(target, {
    #|      get(t, prop) { return prop in t ? t[prop] : (map.get(toKebab(prop)) || ''); },
    #|      set(t, prop, val) {
    #|        if (prop === 'cssText') { t.cssText = val; return true; }
    #|        if (val === '' || val == null) map.delete(toKebab(prop));
    #|        else map.set(toKebab(prop), String(val));
    #|        if (typeof g.__emoonMarkDirty === 'function') g.__emoonMarkDirty();
    #|        return true;
    #|      },
    #|    });
    #|  }
    #|  class Element extends Node {
    #|    constructor(tag, namespaceURI = 'http://www.w3.org/1999/xhtml') {
    #|      super(1, String(tag).toUpperCase());
    #|      this.tagName = this.nodeName;
    #|      this.localName = String(tag).toLowerCase();
    #|      this.namespaceURI = namespaceURI;
    #|      this.attributes = new Map();
    #|      this.style = createStyleObject(this);
    #|      this._onclick = null;
    #|      this.scrollTop = 0;
    #|      this.scrollLeft = 0;
    #|      const selfEl = this;
    #|      this.classList = {
    #|        _set() { return new Set((selfEl.attributes.get('class') || '').split(/\s+/).filter(Boolean)); },
    #|        add(...cls) { const s = this._set(); for (const c of cls) s.add(c); selfEl.setAttribute('class', [...s].join(' ')); },
    #|        remove(...cls) { const s = this._set(); for (const c of cls) s.delete(c); selfEl.setAttribute('class', [...s].join(' ')); },
    #|        contains(c) { return this._set().has(c); },
    #|        toggle(c, force) {
    #|          const has = this.contains(c);
    #|          const shouldAdd = force === undefined ? !has : Boolean(force);
    #|          if (shouldAdd) this.add(c); else this.remove(c);
    #|          return shouldAdd;
    #|        },
    #|      };
    #|    }
    #|    get id() { return this.attributes.get('id') || ''; }
    #|    set id(v) { this.setAttribute('id', String(v)); }
    #|    get className() { return this.attributes.get('class') || ''; }
    #|    set className(v) { this.setAttribute('class', String(v)); }
    #|    get children() { return this.childNodes.filter(c => c.nodeType === 1); }
    #|    get onclick() { return this._onclick; }
    #|    set onclick(fn) { this._onclick = typeof fn === 'function' ? fn : null; }
    #|    click() { return this.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true })); }
    #|    get options() { return this.querySelectorAll('option'); }
    #|    get selected() { return this.attributes.has('selected'); }
    #|    set selected(v) {
    #|      if (v) this.attributes.set('selected', '');
    #|      else this.attributes.delete('selected');
    #|      if (typeof g.__emoonMarkDirty === 'function') g.__emoonMarkDirty();
    #|    }
    #|    getAnimations() { return []; }
    #|    cloneNode(deep) {
    #|      const el = this.namespaceURI === 'http://www.w3.org/1999/xhtml'
    #|        ? document.createElement(this.localName)
    #|        : document.createElementNS(this.namespaceURI, this.localName);
    #|      for (const [k, v] of this.attributes.entries()) el.setAttribute(k, v);
    #|      if ('_value' in this) el._value = this._value;
    #|      if ('_checked' in this) el._checked = this._checked;
    #|      if (deep) {
    #|        for (const c of this.childNodes) {
    #|          if (typeof c.cloneNode === 'function') el.appendChild(c.cloneNode(true));
    #|        }
    #|      }
    #|      return el;
    #|    }
    #|    hasAttribute(k) { return this.attributes.has(String(k)); }
    #|    setAttribute(k, v) {
    #|      const key = String(k);
    #|      const val = String(v);
    #|      if (key === 'style') this.style.cssText = val;
    #|      this.attributes.set(key, val);
    #|      if (typeof g.__emoonMarkDirty === 'function') g.__emoonMarkDirty();
    #|    }
    #|    getAttribute(k) { return this.attributes.has(String(k)) ? this.attributes.get(String(k)) : null; }
    #|    removeAttribute(k) { this.attributes.delete(String(k)); if (typeof g.__emoonMarkDirty === 'function') g.__emoonMarkDirty(); }
    #|    toggleAttribute(k, force) {
    #|      const key = String(k);
    #|      const has = this.attributes.has(key);
    #|      const next = force === undefined ? !has : Boolean(force);
    #|      if (next) this.attributes.set(key, '');
    #|      else this.attributes.delete(key);
    #|      if (typeof g.__emoonMarkDirty === 'function') g.__emoonMarkDirty();
    #|      return next;
    #|    }
    #|    querySelector(sel) { return this.querySelectorAll(sel)[0] || null; }
    #|    querySelectorAll(sel) {
    #|      const s = String(sel).trim();
    #|      const out = [];
    #|      const walk = (n) => {
    #|        for (const c of n.childNodes) {
    #|          if (c.nodeType === 1) {
    #|            if (
    #|              (s.startsWith('#') && c.id === s.slice(1)) ||
    #|              (s.startsWith('.') && c.classList.contains(s.slice(1))) ||
    #|              c.localName === s.toLowerCase()
    #|            ) out.push(c);
    #|            walk(c);
    #|          }
    #|        }
    #|      };
    #|      walk(this);
    #|      return out;
    #|    }
    #|    getBoundingClientRect() {
    #|      if (typeof g.__emoonSyncRect === 'function') {
    #|        const r = g.__emoonSyncRect(this.id || String(this._uid));
    #|        if (r) return { x: r.x, y: r.y, width: r.width, height: r.height, top: r.y, left: r.x, right: r.x + r.width, bottom: r.y + r.height };
    #|      }
    #|      return { x: 0, y: 0, width: 0, height: 0, top: 0, left: 0, right: 0, bottom: 0 };
    #|    }
    #|    focus() {
    #|      const prev = document.activeElement;
    #|      if (prev === this) return;
    #|      if (prev && prev !== document.body) {
    #|        prev.dispatchEvent(new FocusEvent('blur', { bubbles: false }));
    #|        prev.dispatchEvent(new FocusEvent('focusout', { bubbles: true }));
    #|      }
    #|      document.activeElement = this;
    #|      this.dispatchEvent(new FocusEvent('focus', { bubbles: false }));
    #|      this.dispatchEvent(new FocusEvent('focusin', { bubbles: true }));
    #|    }
    #|    blur() {
    #|      if (document.activeElement !== this) return;
    #|      document.activeElement = document.body;
    #|      this.dispatchEvent(new FocusEvent('blur', { bubbles: false }));
    #|      this.dispatchEvent(new FocusEvent('focusout', { bubbles: true }));
    #|    }
    #|  }
    #|  class HTMLElement extends Element {}
    #|  class HTMLIFrameElement extends HTMLElement {}
    #|  class HTMLSelectElement extends HTMLElement {}
    #|  class HTMLButtonElement extends HTMLElement {}
    #|  class HTMLAnchorElement extends HTMLElement {}
    #|  class HTMLFormElement extends HTMLElement {}
    #|  class HTMLImageElement extends HTMLElement {}
    #|  class HTMLOptionElement extends HTMLElement {}
    #|  class HTMLScriptElement extends HTMLElement {}
    #|  class HTMLStyleElement extends HTMLElement {}
    #|  class HTMLLinkElement extends HTMLElement {}
    #|  class HTMLDivElement extends HTMLElement {}
    #|  class HTMLSpanElement extends HTMLElement {}
    #|  class HTMLHeadingElement extends HTMLElement {}
    #|  class HTMLParagraphElement extends HTMLElement {}
    #|  class HTMLCanvasElement extends HTMLElement {}
    #|  class SVGElement extends Element {}
    #|  class HTMLInputElement extends HTMLElement {
    #|    constructor() {
    #|      super('input');
    #|      this._value = '';
    #|      this._checked = false;
    #|      this.type = 'text';
    #|      this.disabled = false;
    #|      this.selectionStart = 0;
    #|      this.selectionEnd = 0;
    #|    }
    #|    setSelectionRange(start, end) { this.selectionStart = start; this.selectionEnd = end; }
    #|  }
    #|  Object.defineProperty(HTMLInputElement.prototype, 'value', {
    #|    configurable: true,
    #|    enumerable: true,
    #|    get() { return this._value; },
    #|    set(v) { this._value = String(v); if (typeof g.__emoonMarkDirty === 'function') g.__emoonMarkDirty(); }
    #|  });
    #|  Object.defineProperty(HTMLInputElement.prototype, 'checked', {
    #|    configurable: true,
    #|    enumerable: true,
    #|    get() { return this._checked; },
    #|    set(v) { this._checked = Boolean(v); if (typeof g.__emoonMarkDirty === 'function') g.__emoonMarkDirty(); }
    #|  });
    #|  class HTMLTextAreaElement extends HTMLElement {
    #|    constructor() { super('textarea'); this._value = ''; this.selectionStart = 0; this.selectionEnd = 0; }
    #|    setSelectionRange(start, end) { this.selectionStart = start; this.selectionEnd = end; }
    #|  }
    #|  Object.defineProperty(HTMLTextAreaElement.prototype, 'value', {
    #|    configurable: true,
    #|    enumerable: true,
    #|    get() { return this._value; },
    #|    set(v) { this._value = String(v); if (typeof g.__emoonMarkDirty === 'function') g.__emoonMarkDirty(); }
    #|  });
    #|  class Document extends Node {
    #|    constructor() {
    #|      super(9, '#document');
    #|      this.documentElement = new HTMLElement('html');
    #|      this.head = new HTMLElement('head');
    #|      this.body = new HTMLElement('body');
    #|      this.documentElement.appendChild(this.head);
    #|      this.documentElement.appendChild(this.body);
    #|      this.appendChild(this.documentElement);
    #|      this.activeElement = this.body;
    #|      this.readyState = 'complete';
    #|      this.oninput = null;
    #|    }
    #|    createElement(tag) {
    #|      const t = String(tag).toLowerCase();
    #|      if (t === 'input') return new HTMLInputElement();
    #|      if (t === 'textarea') return new HTMLTextAreaElement();
    #|      if (t === 'iframe') return new HTMLIFrameElement(t);
    #|      if (t === 'select') return new HTMLSelectElement(t);
    #|      if (t === 'button') return new HTMLButtonElement(t);
    #|      if (t === 'a') return new HTMLAnchorElement(t);
    #|      if (t === 'form') return new HTMLFormElement(t);
    #|      if (t === 'img') return new HTMLImageElement(t);
    #|      if (t === 'option') return new HTMLOptionElement(t);
    #|      if (t === 'script') return new HTMLScriptElement(t);
    #|      if (t === 'style') return new HTMLStyleElement(t);
    #|      if (t === 'link') return new HTMLLinkElement(t);
    #|      if (t === 'div') return new HTMLDivElement(t);
    #|      if (t === 'span') return new HTMLSpanElement(t);
    #|      if (/^h[1-6]$/.test(t)) return new HTMLHeadingElement(t);
    #|      if (t === 'p') return new HTMLParagraphElement(t);
    #|      if (t === 'canvas') return new HTMLCanvasElement(t);
    #|      return new HTMLElement(t);
    #|    }
    #|    createElementNS(ns, tag) {
    #|      if (String(ns) === 'http://www.w3.org/2000/svg') return new SVGElement(tag, ns);
    #|      return new Element(tag, ns);
    #|    }
    #|    createTextNode(t) { return new Text(t); }
    #|    createComment(t) { return new Comment(t); }
    #|    createDocumentFragment() { return new DocumentFragment(); }
    #|    createEvent(type) { return new Event(type || 'Event', { bubbles: true, cancelable: true }); }
    #|    getElementById(id) {
    #|      const walk = (n) => {
    #|        if (n.nodeType === 1 && n.id === id) return n;
    #|        for (const c of n.childNodes) { const r = walk(c); if (r) return r; }
    #|        return null;
    #|      };
    #|      return walk(this.documentElement);
    #|    }
    #|    querySelector(sel) { return this.documentElement.querySelector(sel); }
    #|    querySelectorAll(sel) { return this.documentElement.querySelectorAll(sel); }
    #|    get defaultView() { return g; }
    #|  }
    #|  class MessagePort {
    #|    constructor() { this.onmessage = null; this._peer = null; }
    #|    postMessage(data) {
    #|      const peer = this._peer;
    #|      if (peer && typeof peer.onmessage === 'function') {
    #|        Promise.resolve().then(() => peer.onmessage({ data }));
    #|      }
    #|    }
    #|  }
    #|  class MessageChannel {
    #|    constructor() {
    #|      this.port1 = new MessagePort();
    #|      this.port2 = new MessagePort();
    #|      this.port1._peer = this.port2;
    #|      this.port2._peer = this.port1;
    #|    }
    #|  }
    #|  class MutationObserver { constructor(cb) { this._cb = cb; } observe() {} disconnect() {} takeRecords() { return []; } }
    #|  class ResizeObserver { constructor(cb) { this._cb = cb; } observe() {} unobserve() {} disconnect() {} }
    #|  class IntersectionObserver { constructor(cb) { this._cb = cb; } observe() {} unobserve() {} disconnect() {} takeRecords() { return []; } }
    #|  function createStorage() {
    #|    const m = new Map();
    #|    return {
    #|      get length() { return m.size; },
    #|      key: (i) => [...m.keys()][i] ?? null,
    #|      getItem: (k) => (m.has(String(k)) ? m.get(String(k)) : null),
    #|      setItem: (k, v) => { m.set(String(k), String(v)); },
    #|      removeItem: (k) => { m.delete(String(k)); },
    #|      clear: () => { m.clear(); },
    #|    };
    #|  }
    #|  const __timerState = { nextId: 1, timers: new Map() };
    #|  g.setTimeout = (fn, delay = 0, ...args) => {
    #|    if (typeof fn !== 'function') throw new TypeError('setTimeout callback must be a function');
    #|    const id = __timerState.nextId++;
    #|    __timerState.timers.set(id, {
    #|      fn, args, due: Date.now() + Math.max(0, Number(delay) || 0), interval: null,
    #|    });
    #|    return id;
    #|  };
    #|  g.clearTimeout = (id) => { __timerState.timers.delete(Number(id)); };
    #|  g.setInterval = (fn, delay = 0, ...args) => {
    #|    if (typeof fn !== 'function') throw new TypeError('setInterval callback must be a function');
    #|    const id = __timerState.nextId++;
    #|    const ms = Math.max(1, Number(delay) || 1);
    #|    __timerState.timers.set(id, { fn, args, due: Date.now() + ms, interval: ms });
    #|    return id;
    #|  };
    #|  g.clearInterval = g.clearTimeout;
    #|  g.queueMicrotask = (fn) => {
    #|    if (typeof fn !== 'function') throw new TypeError('queueMicrotask callback must be a function');
    #|    Promise.resolve().then(fn);
    #|  };
    #|  g.__emoonRunTimers = () => {
    #|    const now = Date.now();
    #|    let ran = false;
    #|    for (const [id, timer] of [...__timerState.timers]) {
    #|      if (timer.due > now) continue;
    #|      if (timer.interval === null) __timerState.timers.delete(id);
    #|      else timer.due = now + timer.interval;
    #|      ran = true;
    #|      timer.fn(...timer.args);
    #|    }
    #|    return ran;
    #|  };
    #|  function escapeAttr(s) { return String(s).replace(/&/g, '&amp;').replace(/"/g, '&quot;').replace(/</g, '&lt;'); }
    #|  function escapeHtml(s) { return String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;'); }
    #|  function serializeNode(n) {
    #|    if (n.nodeType === 3) return escapeHtml(n.data);
    #|    if (n.nodeType !== 1) return '';
    #|    let attrs = '';
    #|    for (const [k, v] of n.attributes.entries()) {
    #|      if (k !== 'style') attrs += ` ${k}="${escapeAttr(v)}"`;
    #|    }
    #|    const css = n.style.cssText;
    #|    if (css) attrs += ` style="${escapeAttr(css)}"`;
    #|    if (n.localName === 'input' || n.localName === 'textarea') {
    #|      return `<${n.localName}${attrs}>${escapeHtml(n.value)}</${n.localName}>`;
    #|    }
    #|    return `<${n.localName}${attrs}>${n.childNodes.map(serializeNode).join('')}</${n.localName}>`;
    #|  }
    #|  const VOID_TAGS = new Set(['area','base','br','col','embed','hr','img','input','link','meta','param','source','track','wbr']);
    #|  function decodeEntities(s) {
    #|    return String(s).replace(/&(amp|lt|gt|quot|#39|nbsp);/g, (_, e) => ({
    #|      amp: '&', lt: '<', gt: '>', quot: '"', '#39': "'", nbsp: ' ',
    #|    }[e] || ''));
    #|  }
    #|  function parseInto(parent, html) {
    #|    const src = String(html || '');
    #|    const stack = [parent];
    #|    let i = 0;
    #|    const top = () => stack[stack.length - 1];
    #|    while (i < src.length) {
    #|      const lt = src.indexOf('<', i);
    #|      if (lt < 0) {
    #|        if (i < src.length) top().appendChild(new Text(decodeEntities(src.slice(i))));
    #|        break;
    #|      }
    #|      if (lt > i) top().appendChild(new Text(decodeEntities(src.slice(i, lt))));
    #|      if (src.startsWith('<!--', lt)) {
    #|        const end = src.indexOf('-->', lt + 4);
    #|        i = end < 0 ? src.length : end + 3;
    #|        continue;
    #|      }
    #|      if (src.startsWith('<!', lt) || src.startsWith('<?', lt)) {
    #|        const end = src.indexOf('>', lt + 2);
    #|        i = end < 0 ? src.length : end + 1;
    #|        continue;
    #|      }
    #|      let close = false;
    #|      let j = lt + 1;
    #|      if (src[j] === '/') { close = true; j++; }
    #|      let k = j;
    #|      while (k < src.length && /[A-Za-z0-9:-]/.test(src[k])) k++;
    #|      if (k === j) { top().appendChild(new Text('<')); i = lt + 1; continue; }
    #|      const tag = src.slice(j, k).toLowerCase();
    #|      const gt = src.indexOf('>', k);
    #|      if (gt < 0) break;
    #|      if (close) {
    #|        for (let s = stack.length - 1; s >= 1; s--) {
    #|          if (stack[s].localName === tag) { stack.length = s; break; }
    #|        }
    #|        i = gt + 1;
    #|        continue;
    #|      }
    #|      const rawAttrs = src.slice(k, gt);
    #|      const attrs = {};
    #|      const attrRe = /([^\s=\/]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+)))?/g;
    #|      let m;
    #|      while ((m = attrRe.exec(rawAttrs)) !== null) {
    #|        attrs[m[1]] = decodeEntities(m[2] ?? m[3] ?? m[4] ?? '');
    #|      }
    #|      const selfClosing = /\/\s*$/.test(rawAttrs) || VOID_TAGS.has(tag);
    #|      i = gt + 1;
    #|      if (tag === 'script' || tag === 'style' || tag === 'title') {
    #|        if (!selfClosing) {
    #|          const endRe = new RegExp('</' + tag + '\\s*>', 'i');
    #|          const rest = src.slice(i);
    #|          const endMatch = endRe.exec(rest);
    #|          i = endMatch ? i + endMatch.index + endMatch[0].length : src.length;
    #|        }
    #|        continue;
    #|      }
    #|      if (tag === 'head' || tag === 'html' || tag === 'body' || tag === 'meta' || tag === 'link') continue;
    #|      const el = document.createElement(tag);
    #|      for (const [ak, av] of Object.entries(attrs)) el.setAttribute(ak, av);
    #|      top().appendChild(el);
    #|      if (!selfClosing) stack.push(el);
    #|    }
    #|  }
    #|  g.__emoonSetBodyHtml = (html) => {
    #|    document.body.childNodes = [];
    #|    const src = String(html || '');
    #|    const bodyMatch = /<body\b[^>]*>([\s\S]*?)<\/body>/i.exec(src);
    #|    parseInto(document.body, bodyMatch ? bodyMatch[1] : src);
    #|    const titleMatch = /<title\b[^>]*>([\s\S]*?)<\/title>/i.exec(src);
    #|    if (titleMatch) document.title = decodeEntities(titleMatch[1]);
    #|  };
    #|
    #|  const document = new Document();
    #|  g._listeners = new Map();
    #|  g.addEventListener = EventTarget.prototype.addEventListener;
    #|  g.removeEventListener = EventTarget.prototype.removeEventListener;
    #|  g.dispatchEvent = EventTarget.prototype.dispatchEvent;
    #|  g.window = g;
    #|  g.self = g;
    #|  g.document = document;
    #|  g.Event = Event;
    #|  g.CustomEvent = CustomEvent;
    #|  g.UIEvent = UIEvent;
    #|  g.MouseEvent = MouseEvent;
    #|  g.KeyboardEvent = KeyboardEvent;
    #|  g.InputEvent = InputEvent;
    #|  g.CompositionEvent = CompositionEvent;
    #|  g.FocusEvent = FocusEvent;
    #|  g.EventTarget = EventTarget;
    #|  g.Node = Node;
    #|  g.Document = Document;
    #|  g.HTMLDocument = Document;
    #|  g.Element = Element;
    #|  g.HTMLElement = HTMLElement;
    #|  g.HTMLIFrameElement = HTMLIFrameElement;
    #|  g.HTMLSelectElement = HTMLSelectElement;
    #|  g.HTMLButtonElement = HTMLButtonElement;
    #|  g.HTMLAnchorElement = HTMLAnchorElement;
    #|  g.HTMLFormElement = HTMLFormElement;
    #|  g.HTMLImageElement = HTMLImageElement;
    #|  g.HTMLOptionElement = HTMLOptionElement;
    #|  g.HTMLScriptElement = HTMLScriptElement;
    #|  g.HTMLStyleElement = HTMLStyleElement;
    #|  g.HTMLLinkElement = HTMLLinkElement;
    #|  g.HTMLDivElement = HTMLDivElement;
    #|  g.HTMLSpanElement = HTMLSpanElement;
    #|  g.HTMLHeadingElement = HTMLHeadingElement;
    #|  g.HTMLParagraphElement = HTMLParagraphElement;
    #|  g.HTMLCanvasElement = HTMLCanvasElement;
    #|  g.SVGElement = SVGElement;
    #|  g.HTMLInputElement = HTMLInputElement;
    #|  g.HTMLTextAreaElement = HTMLTextAreaElement;
    #|  g.Text = Text;
    #|  g.Comment = Comment;
    #|  g.DocumentFragment = DocumentFragment;
    #|  g.MessageChannel = MessageChannel;
    #|  g.MessagePort = MessagePort;
    #|  g.MutationObserver = MutationObserver;
    #|  g.ResizeObserver = ResizeObserver;
    #|  g.IntersectionObserver = IntersectionObserver;
    #|  g.localStorage = createStorage();
    #|  g.sessionStorage = createStorage();
    #|  g.navigator = { userAgent: 'emoon/0.2', language: 'en-US', languages: ['en-US'], platform: 'Linux' };
    #|  g.location = { href: 'about:blank', origin: 'null', protocol: 'about:', pathname: 'blank', search: '', hash: '' };
    #|  g.matchMedia = (query) => ({ matches: String(query).includes('dark'), media: String(query), addEventListener() {}, removeEventListener() {}, addListener() {}, removeListener() {} });
    #|  g.getComputedStyle = (el) => el.style;
    #|  g.performance = g.performance || { now: () => Date.now(), timeOrigin: Date.now() };
    #|  g.console = g.console || {
    #|    log() {}, info() {}, warn() {}, error() {}, debug() {}, trace() {},
    #|  };
    #|  g.requestAnimationFrame = (cb) => { Promise.resolve().then(() => cb(Date.now())); return 1; };
    #|  g.cancelAnimationFrame = () => {};
    #|  g.__emoonSerializeDocument = () => document.body.childNodes.map(serializeNode).join('');
    #|})();
    #|
  s
}
