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
    #|      this._stopped = false;
    #|      this._path = [];
    #|      Object.assign(this, init);
    #|    }
    #|    preventDefault() { if (this.cancelable) this.defaultPrevented = true; }
    #|    stopPropagation() { this._stopped = true; }
    #|    stopImmediatePropagation() { this._stopped = true; }
    #|    composedPath() { return this._path.slice(); }
    #|  }
    #|  class CustomEvent extends Event {
    #|    constructor(type, init = {}) { super(type, init); this.detail = init.detail ?? null; }
    #|  }
    #|  class UIEvent extends Event {}
    #|  class MouseEvent extends UIEvent {}
    #|  class KeyboardEvent extends UIEvent {
    #|    constructor(type, init = {}) {
    #|      super(type, init);
    #|      this.key = init.key ?? '';
    #|      this.shiftKey = Boolean(init.shiftKey);
    #|      this.isComposing = Boolean(init.isComposing);
    #|    }
    #|  }
    #|  class InputEvent extends UIEvent {}
    #|  class CompositionEvent extends UIEvent {
    #|    constructor(type, init = {}) { super(type, init); this.data = init.data ?? ''; }
    #|  }
    #|  class FocusEvent extends UIEvent {}
    #|
    #|  class EventTarget {
    #|    constructor() { this._listeners = new Map(); }
    #|    addEventListener(type, fn, opts) {
    #|      if (typeof fn !== 'function') return;
    #|      const capture = typeof opts === 'boolean' ? opts : Boolean(opts && opts.capture);
    #|      if (!this._listeners.has(type)) this._listeners.set(type, []);
    #|      this._listeners.get(type).push({ fn, capture });
    #|    }
    #|    removeEventListener(type, fn, opts) {
    #|      const list = this._listeners.get(type);
    #|      if (!list) return;
    #|      const capture = typeof opts === 'boolean' ? opts : Boolean(opts && opts.capture);
    #|      this._listeners.set(type, list.filter(l => !(l.fn === fn && l.capture === capture)));
    #|    }
    #|    dispatchEvent(ev) {
    #|      ev.target = this;
    #|      const path = [];
    #|      let cur = this;
    #|      while (cur) { path.push(cur); cur = cur.parentNode || (cur === document ? g : null); }
    #|      ev._path = path;
    #|      for (let i = path.length - 1; i >= 1 && !ev._stopped; i--) {
    #|        const node = path[i];
    #|        ev.currentTarget = node; ev.eventPhase = 1;
    #|        for (const l of (node._listeners.get(ev.type) || []).slice()) {
    #|          if (l.capture && !ev._stopped) l.fn.call(node, ev);
    #|        }
    #|      }
    #|      if (!ev._stopped) {
    #|        ev.currentTarget = this; ev.eventPhase = 2;
    #|        for (const l of (this._listeners.get(ev.type) || []).slice()) {
    #|          if (!ev._stopped) l.fn.call(this, ev);
    #|        }
    #|      }
    #|      if (ev.bubbles) {
    #|        for (let i = 1; i < path.length && !ev._stopped; i++) {
    #|          const node = path[i];
    #|          ev.currentTarget = node; ev.eventPhase = 3;
    #|          for (const l of (node._listeners.get(ev.type) || []).slice()) {
    #|            if (!l.capture && !ev._stopped) l.fn.call(node, ev);
    #|          }
    #|        }
    #|      }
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
    #|      this.childNodes = [];
    #|      if (v !== '' && v != null) this.appendChild(new Text(String(v)));
    #|      if (typeof g.__emoonMarkDirty === 'function') g.__emoonMarkDirty();
    #|    }
    #|  }
    #|  class Text extends Node {
    #|    constructor(data) { super(3, '#text'); this.data = String(data); }
    #|    get nodeValue() { return this.data; }
    #|    set nodeValue(v) { this.data = String(v); if (typeof g.__emoonMarkDirty === 'function') g.__emoonMarkDirty(); }
    #|  }
    #|  class Comment extends Node { constructor(data) { super(8, '#comment'); this.data = String(data); } }
    #|  class DocumentFragment extends Node { constructor() { super(11, '#document-fragment'); } }
    #|  class Element extends Node {
    #|    constructor(tag) {
    #|      super(1, String(tag).toUpperCase());
    #|      this.tagName = this.nodeName;
    #|      this.attributes = new Map();
    #|      this.style = {};
    #|      this.scrollTop = 0;
    #|      this.scrollLeft = 0;
    #|    }
    #|    get id() { return this.attributes.get('id') || ''; }
    #|    set id(v) { this.attributes.set('id', String(v)); }
    #|    setAttribute(k, v) { this.attributes.set(String(k), String(v)); if (typeof g.__emoonMarkDirty === 'function') g.__emoonMarkDirty(); }
    #|    getAttribute(k) { return this.attributes.has(String(k)) ? this.attributes.get(String(k)) : null; }
    #|    removeAttribute(k) { this.attributes.delete(String(k)); if (typeof g.__emoonMarkDirty === 'function') g.__emoonMarkDirty(); }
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
    #|  class HTMLInputElement extends HTMLElement {
    #|    constructor() { super('input'); this._value = ''; }
    #|  }
    #|  Object.defineProperty(HTMLInputElement.prototype, 'value', {
    #|    configurable: true,
    #|    enumerable: true,
    #|    get() { return this._value; },
    #|    set(v) { this._value = String(v); if (typeof g.__emoonMarkDirty === 'function') g.__emoonMarkDirty(); }
    #|  });
    #|  class HTMLTextAreaElement extends HTMLElement {
    #|    constructor() { super('textarea'); this._value = ''; }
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
    #|    }
    #|    createElement(tag) {
    #|      const t = String(tag).toLowerCase();
    #|      if (t === 'input') return new HTMLInputElement();
    #|      if (t === 'textarea') return new HTMLTextAreaElement();
    #|      return new HTMLElement(t);
    #|    }
    #|    createTextNode(t) { return new Text(t); }
    #|    createComment(t) { return new Comment(t); }
    #|    createDocumentFragment() { return new DocumentFragment(); }
    #|    getElementById(id) {
    #|      const walk = (n) => {
    #|        if (n.nodeType === 1 && n.id === id) return n;
    #|        for (const c of n.childNodes) { const r = walk(c); if (r) return r; }
    #|        return null;
    #|      };
    #|      return walk(this.documentElement);
    #|    }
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
    #|  g.Element = Element;
    #|  g.HTMLElement = HTMLElement;
    #|  g.HTMLInputElement = HTMLInputElement;
    #|  g.HTMLTextAreaElement = HTMLTextAreaElement;
    #|  g.Text = Text;
    #|  g.Comment = Comment;
    #|  g.DocumentFragment = DocumentFragment;
    #|  g.MessageChannel = MessageChannel;
    #|  g.MessagePort = MessagePort;
    #|  g.MutationObserver = MutationObserver;
    #|  g.ResizeObserver = ResizeObserver;
    #|  g.requestAnimationFrame = (cb) => { Promise.resolve().then(() => cb(Date.now())); return 1; };
    #|  g.cancelAnimationFrame = () => {};
    #|})();
    #|
  s
}
