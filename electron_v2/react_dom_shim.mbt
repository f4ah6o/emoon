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
    #|  class ModifierEvent extends UIEvent {
    #|    constructor(type, init = {}) {
    #|      super(type, init);
    #|      this.shiftKey = Boolean(init.shiftKey);
    #|      this.ctrlKey = Boolean(init.ctrlKey);
    #|      this.altKey = Boolean(init.altKey);
    #|      this.metaKey = Boolean(init.metaKey);
    #|      this._modifiers = new Set();
    #|      for (const name of ['AltGraph','CapsLock','Fn','FnLock','Hyper','NumLock','ScrollLock','Super','Symbol','SymbolLock']) {
    #|        if (init['modifier' + name]) this._modifiers.add(name);
    #|      }
    #|    }
    #|    getModifierState(name) {
    #|      if (name === 'Control') return this.ctrlKey;
    #|      if (name === 'Shift') return this.shiftKey;
    #|      if (name === 'Meta') return this.metaKey;
    #|      if (name === 'Alt') return this.altKey;
    #|      return this._modifiers.has(name);
    #|    }
    #|  }
    #|  class MouseEvent extends ModifierEvent {
    #|    constructor(type, init = {}) {
    #|      super(type, init);
    #|      this.button = typeof init.button === 'number' ? init.button : 0;
    #|      this.clientX = typeof init.clientX === 'number' ? init.clientX : 0;
    #|      this.clientY = typeof init.clientY === 'number' ? init.clientY : 0;
    #|    }
    #|  }
    #|  class KeyboardEvent extends ModifierEvent {
    #|    constructor(type, init = {}) {
    #|      super(type, init);
    #|      this.key = init.key ?? '';
    #|      this.code = init.code ?? '';
    #|      this.repeat = Boolean(init.repeat);
    #|      this.isComposing = Boolean(init.isComposing);
    #|    }
    #|  }
    #|  class StaticRange {
    #|    constructor(init = {}) {
    #|      if (!init.startContainer || !init.endContainer) throw new TypeError('StaticRange requires start and end containers');
    #|      this.startContainer = init.startContainer;
    #|      this.startOffset = Math.max(0, Number(init.startOffset) || 0);
    #|      this.endContainer = init.endContainer;
    #|      this.endOffset = Math.max(0, Number(init.endOffset) || 0);
    #|      Object.freeze(this);
    #|    }
    #|    get collapsed() { return this.startContainer === this.endContainer && this.startOffset === this.endOffset; }
    #|  }
    #|  const inputEventTargetRanges = new WeakMap();
    #|  function setInputEventTargetRanges(ev, ranges) {
    #|    inputEventTargetRanges.set(ev, Object.freeze(ranges.slice()));
    #|  }
    #|  class InputEvent extends UIEvent {
    #|    constructor(type, init = {}) {
    #|      super(type, init);
    #|      this.data = init.data != null ? String(init.data) : null;
    #|      this.inputType = init.inputType ?? '';
    #|      this.isComposing = Boolean(init.isComposing);
    #|    }
    #|    getTargetRanges() {
    #|      const ranges = inputEventTargetRanges.get(this);
    #|      return ranges ? ranges.slice() : [];
    #|    }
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
    #|      if (ev.type === 'click' && !ev.defaultPrevented && this instanceof Element) focusFromClick(this);
    #|      return !ev.defaultPrevented;
    #|    }
    #|  }
    #|
    #|  let nextUid = 1;
    #|  const importedOwners = new WeakMap();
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
    #|    get ownerDocument() { return this.nodeType === 9 ? null : importedOwners.get(this) ?? document; }
    #|    get parentElement() { return this.parentNode && this.parentNode.nodeType === 1 ? this.parentNode : null; }
    #|    contains(other) {
    #|      let cur = other;
    #|      while (cur) { if (cur === this) return true; cur = cur.parentNode; }
    #|      return false;
    #|    }
    #|    get isConnected() { return this.getRootNode().nodeType === 9; }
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
    #|    replaceWith(...nodes) {
    #|      const parent = this.parentNode;
    #|      if (!parent) return;
    #|      let after = this.nextSibling;
    #|      while (after && nodes.includes(after)) after = after.nextSibling;
    #|      const fragment = parent._collectNodes(nodes);
    #|      if (this.parentNode === parent) parent.removeChild(this);
    #|      parent.insertBefore(fragment, after);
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
    #|    _collectNodes(nodes) {
    #|      const fragment = new DocumentFragment();
    #|      for (const item of nodes) {
    #|        const node = item instanceof Node ? item : new Text(String(item));
    #|        if (node === this || node.contains(this)) throw new Error("HierarchyRequestError");
    #|        fragment.appendChild(node);
    #|      }
    #|      return fragment;
    #|    }
    #|    append(...nodes) { this.appendChild(this._collectNodes(nodes)); }
    #|    prepend(...nodes) { this.insertBefore(this._collectNodes(nodes), this.firstChild); }
    #|    replaceChildren(...nodes) {
    #|      const fragment = this._collectNodes(nodes);
    #|      while (this.firstChild) this.removeChild(this.firstChild);
    #|      this.appendChild(fragment);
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
    #|    const map = new Map(), important = new Set();
    #|    const toKebab = (k) => String(k).startsWith('--') ? String(k) : String(k).replace(/[A-Z]/g, (m) => '-' + m.toLowerCase());
    #|    const target = {
    #|      getPropertyPriority(k) { return important.has(toKebab(k)) ? 'important' : ''; },
    #|      setProperty(k, v, priority = '') {
    #|        if (v == null || v === '') { target.removeProperty(k); return; }
    #|        const key = toKebab(k), p = String(priority ?? '').toLowerCase();
    #|        if (p && p !== 'important') return;
    #|        if (p) important.add(key); else important.delete(key);
    #|        map.set(key, String(v)); if (typeof g.__emoonMarkDirty === 'function') g.__emoonMarkDirty(); },
    #|      getPropertyValue(k) { return map.get(toKebab(k)) || ''; },
    #|      removeProperty(k) { const key = toKebab(k); const prev = map.get(key) || ''; important.delete(key); map.delete(key); if (typeof g.__emoonMarkDirty === 'function') g.__emoonMarkDirty(); return prev; },
    #|      get cssText() { return [...map.entries()].map(([k, v]) => `${k}:${v}${important.has(k) ? ' !important' : ''}`).join(';'); },
    #|      set cssText(v) {
    #|        map.clear(); important.clear();
    #|        for (const part of String(v || '').split(';')) {
    #|          const idx = part.indexOf(':');
    #|          if (idx <= 0) continue;
    #|          const key = part.slice(0, idx).trim(), value = part.slice(idx + 1).trim();
    #|          const suffix = /!\s*important$/i;
    #|          if (suffix.test(value)) important.add(key); else important.delete(key);
    #|          map.set(key, value.replace(suffix, '').trim());
    #|        }
    #|        if (typeof g.__emoonMarkDirty === 'function') g.__emoonMarkDirty();
    #|      },
    #|    };
    #|    return new Proxy(target, {
    #|      get(t, prop) { return prop in t ? t[prop] : (map.get(toKebab(prop)) || ''); },
    #|      set(t, prop, val) {
    #|        if (prop === 'cssText') { t.cssText = val; return true; }
    #|        important.delete(toKebab(prop));
    #|        if (val === '' || val == null) map.delete(toKebab(prop));
    #|        else map.set(toKebab(prop), String(val));
    #|        if (typeof g.__emoonMarkDirty === 'function') g.__emoonMarkDirty();
    #|        return true;
    #|      },
    #|    });
    #|  }
    #|  // Serialization and cloning use entries(); DOM consumers iterate attribute records.
    #|  class AttributeMap extends Map {
    #|    get length() { return this.size; }
    #|    getNamedItem(name) {
    #|      name = String(name);
    #|      return this.has(name) ? {name, value: this.get(name)} : null;
    #|    }
    #|    item(index) {
    #|      index = Number(index) >>> 0;
    #|      if (index >= this.size) return null;
    #|      for (const attr of this) if (index-- === 0) return attr;
    #|      return null;
    #|    }
    #|    *[Symbol.iterator]() {
    #|      for (const [name, value] of this.entries()) yield {name, value};
    #|    }
    #|  }
    #|  class Element extends Node {
    #|    constructor(tag, namespaceURI = 'http://www.w3.org/1999/xhtml') {
    #|      super(1, String(tag).toUpperCase());
    #|      this.tagName = this.nodeName;
    #|      this.localName = String(tag).toLowerCase();
    #|      this.namespaceURI = namespaceURI;
    #|      this.attributes = new AttributeMap();
    #|      this.style = createStyleObject(this);
    #|      if (this.localName === 'style') {
    #|        Object.defineProperties(this, {
    #|          innerHTML: {get: () => this.textContent, set: v => { this.textContent = v ?? ''; }},
    #|          media: {get: () => this.getAttribute('media') || '', set: v => this.setAttribute('media', v)},
    #|          type: {get: () => this.getAttribute('type') || '', set: v => this.setAttribute('type', v)},
    #|        });
    #|      }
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
    #|    get dataset() {
    #|      if (this._dataset) return this._dataset;
    #|      const attr = k => 'data-' + k.replace(/[A-Z]/g, c => '-' + c.toLowerCase());
    #|      const el = this;
    #|      return this._dataset = new Proxy(Object.create(null), {
    #|        get: (_, k) => typeof k === 'string' ? el.getAttribute(attr(k)) ?? undefined : undefined,
    #|        has: (_, k) => typeof k === 'string' && el.hasAttribute(attr(k)),
    #|        set(_, k, v) {
    #|          if (typeof k !== 'string') return false;
    #|          if (/-[a-z]/.test(k)) throw new SyntaxError('Invalid dataset key');
    #|          el.setAttribute(attr(k), String(v)); return true;
    #|        },
    #|        deleteProperty(_, k) { if (typeof k === 'string') el.removeAttribute(attr(k)); return true; },
    #|        ownKeys: () => [...el.attributes.keys()].filter(k => /^data-[^A-Z]*$/.test(k)).map(k => k.slice(5).replace(/-([a-z])/g, (_, c) => c.toUpperCase())),
    #|        getOwnPropertyDescriptor(_, k) {
    #|          if (this.has(_, k)) return { enumerable: true, configurable: true, writable: true, value: this.get(_, k) };
    #|        },
    #|      });
    #|    }
    #|    get id() { return this.attributes.get('id') || ''; }
    #|    set id(v) { this.setAttribute('id', String(v)); }
    #|    get className() { return this.attributes.get('class') || ''; }
    #|    set className(v) { this.setAttribute('class', String(v)); }
    #|    get tabIndex() {
    #|      if (this.attributes.has('tabindex')) {
    #|        const raw = Number(this.attributes.get('tabindex'));
    #|        return Number.isFinite(raw) ? Math.trunc(raw) : 0;
    #|      }
    #|      return isFocusableElement(this) ? 0 : -1;
    #|    }
    #|    set tabIndex(v) { this.setAttribute('tabindex', String(v)); }
    #|    get contentEditable() { return this.attributes.has('contenteditable') ? this.attributes.get('contenteditable') : 'inherit'; }
    #|    set contentEditable(v) { this.setAttribute('contenteditable', String(v)); }
    #|    get isContentEditable() { return isContentEditableElement(this); }
    #|    // No open shadow tree is attached in this DOM.
    #|    get shadowRoot() { return null; }
    #|    get children() { return this.childNodes.filter(c => c.nodeType === 1); }
    #|    get onclick() { return this._onclick; }
    #|    set onclick(fn) { this._onclick = typeof fn === 'function' ? fn : null; }
    #|    click() {
    #|      return this.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }));
    #|    }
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
    #|      cloneSources.add(this);
    #|      cloned.add(el);
    #|      el.style.cssText = this.style.cssText;
    #|      if ('_value' in this) el._value = this._value;
    #|      if ('_valueDirty' in this) el._valueDirty = this._valueDirty;
    #|      if ('_checked' in this) el._checked = this._checked;
    #|      if (deep) {
    #|        for (const c of this.childNodes) {
    #|          if (typeof c.cloneNode === 'function') el.appendChild(c.cloneNode(true));
    #|        }
    #|      }
    #|      return el;
    #|    }
    #|    _attributeKey(k) {
    #|      const name = String(k);
    #|      return this.namespaceURI === 'http://www.w3.org/1999/xhtml'
    #|        ? name.replace(/[A-Z]/g, c => c.toLowerCase()) : name;
    #|    }
    #|    hasAttribute(k) { return this.attributes.has(this._attributeKey(k)); }
    #|    setAttribute(k, v) {
    #|      const key = this._attributeKey(k);
    #|      const val = String(v);
    #|      if (key === 'style') this.style.cssText = val;
    #|      this.attributes.set(key, val);
    #|      if (this.localName === 'input' && key === 'type') this.type = val || 'text';
    #|      if (this.localName === 'input' && key === 'value' && !this._valueDirty) this._value = val;
    #|      if (typeof g.__emoonMarkDirty === 'function') g.__emoonMarkDirty();
    #|    }
    #|    getAttribute(k) { return this.attributes.get(this._attributeKey(k)) ?? null; }
    #|    removeAttribute(k) {
    #|      const key = this._attributeKey(k);
    #|      if (this._layoutRect && this.attributes.has(key)) this._needsMeasure = true;
    #|      this.attributes.delete(key);
    #|      if (key === 'style') this.style.cssText = '';
    #|      if (this.localName === 'input' && key === 'type') this.type = 'text';
    #|      if (this.localName === 'input' && key === 'value' && !this._valueDirty) this._value = '';
    #|      if (typeof g.__emoonMarkDirty === 'function') g.__emoonMarkDirty();
    #|    }
    #|    toggleAttribute(k, force) {
    #|      const key = this._attributeKey(k);
    #|      const has = this.attributes.has(key);
    #|      const next = force === undefined ? !has : Boolean(force);
    #|      if (next) this.attributes.set(key, '');
    #|      else this.attributes.delete(key);
    #|      if (typeof g.__emoonMarkDirty === 'function') g.__emoonMarkDirty();
    #|      return next;
    #|    }
    #|    matches(sel) {
    #|      return this._matchesAny(String(sel).split(",").map(s => s.trim()).filter(Boolean));
    #|    }
    #|    closest(sel) {
    #|      const selectors = String(sel).split(',').map(s => s.trim()).filter(Boolean);
    #|      for (let el = this; el; el = el.parentElement) {
    #|        if (el._matchesAny(selectors)) return el;
    #|      }
    #|      return null;
    #|    }
    #|    _matchesAny(selectors) {
    #|      const matchAttribute = s => {
    #|        const m = /^([\w-]*)\[([\w:-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([\w-]+))\]$/.exec(s);
    #|        return !!m && (!m[1] || this._matchesAny([m[1]])) && this.getAttribute(m[2]) === (m[3] ?? m[4] ?? m[5]);
    #|      };
    #|      return selectors.some(s =>
    #|        s === '*' ||
    #|        (/^(?:button|input|select|textarea):not\(:disabled\)$/.test(s) && this.localName === s.split(':')[0] && !this.disabled && !this.hasAttribute('disabled')) ||
    #|        (s.includes('=') && matchAttribute(s)) ||
    #|        (/^\[[\w:-]+\]$/.test(s) && this.hasAttribute(s.slice(1, -1))) ||
    #|        (s.startsWith('#') && this.id === s.slice(1)) ||
    #|        (s.startsWith('.') && this.classList.contains(s.slice(1))) ||
    #|        this.localName === (this.namespaceURI === 'http://www.w3.org/1999/xhtml' ? s.toLowerCase() : s)
    #|      );
    #|    }
    #|    querySelector(sel) { return this.querySelectorAll(sel)[0] || null; }
    #|    querySelectorAll(sel) {
    #|      const selectors = String(sel).split(',').map(s => s.trim()).filter(Boolean);
    #|      const out = [];
    #|      const walk = (n) => {
    #|        for (const c of n.childNodes) {
    #|          if (c.nodeType === 1) {
    #|            if (c._matchesAny(selectors)) out.push(c);
    #|            walk(c);
    #|          }
    #|        }
    #|      };
    #|      walk(this);
    #|      return out;
    #|    }
    #|    get offsetWidth() { return Math.round(this.getBoundingClientRect().width); }
    #|    get offsetHeight() { return Math.round(this.getBoundingClientRect().height); }
    #|    get clientWidth() { return this.isConnected && this._clientWidth != null ? Math.round(this._clientWidth) : this.offsetWidth; }
    #|    get clientHeight() { return this.offsetHeight; }
    #|    getBoundingClientRect() {
    #|      // Legacy hosts return a rectangle object for an element ID.
    #|      if (this.isConnected && this.id && typeof rectById === 'function') {
    #|        const rect = rectById(this.id);
    #|        if (rect) {
    #|          const {x,y,width,height} = rect;
    #|          return {x,y,width,height,top:y,left:x,right:x+width,bottom:y+height};
    #|        }
    #|      }
    #|      // Only clones and their originals need the temporary tree. Avoid
    #|      // serializing a full document on each caret or pointer query.
    #|      // An observed ancestor can temporarily drop an attribute to measure expanded content.
    #|      let refresh = false;
    #|      if (this._layoutRect) for (let p = this; p; p = p.parentElement) {
    #|        if (p._needsMeasure) { refresh = true; break; }
    #|      }
    #|      if (this.isConnected && (refresh || cloned.has(this) || cloneSources.has(this)) && typeof syncRect === 'function') {
    #|        const result = syncRect(JSON.stringify(layoutSnapshot(this)));
    #|        if (result) {
    #|          const [x,y,width,height] = JSON.parse(result);
    #|          return {x,y,width,height,top:y,left:x,right:x+width,bottom:y+height};
    #|        }
    #|      }
    #|      if (this.isConnected && this._layoutRect) return {...this._layoutRect};
    #|      return { x: 0, y: 0, width: 0, height: 0, top: 0, left: 0, right: 0, bottom: 0 };
    #|    }
    #|    focus() {
    #|      if (this !== document.body && !isFocusableElement(this)) return;
    #|      if (this.getRootNode() !== document) return;
    #|      const prev = document.activeElement;
    #|      if (prev === this) return;
    #|      if (prev && prev !== document.body) {
    #|        prev.dispatchEvent(new FocusEvent('blur', { bubbles: false }));
    #|        prev.dispatchEvent(new FocusEvent('focusout', { bubbles: true }));
    #|      }
    #|      document.activeElement = this;
    #|      markDirty();
    #|      this.dispatchEvent(new FocusEvent('focus', { bubbles: false }));
    #|      this.dispatchEvent(new FocusEvent('focusin', { bubbles: true }));
    #|    }
    #|    blur() {
    #|      if (document.activeElement !== this) return;
    #|      document.activeElement = document.body;
    #|      markDirty();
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
    #|  class SVGElement extends Element {
    #|    constructor(tag, ns) {
    #|      super(tag, ns);
    #|      this.nodeName = this.tagName = this.localName = String(tag);
    #|    }
    #|  }
    #|  class HTMLInputElement extends HTMLElement {
    #|    constructor() {
    #|      super('input');
    #|      this._value = '';
    #|      this._valueDirty = false;
    #|      this._checked = false;
    #|      this.type = 'text';
    #|      this.disabled = false;
    #|      this.readOnly = false;
    #|      this.selectionStart = 0;
    #|      this.selectionEnd = 0;
    #|      this.selectionDirection = 'none';
    #|    }
    #|    setSelectionRange(start, end) {
    #|      const len = this.value.length;
    #|      this.selectionStart = clampSelectionOffset(start, len);
    #|      this.selectionEnd = clampSelectionOffset(end, len);
    #|      this.selectionDirection = this.selectionStart === this.selectionEnd ? 'none' : 'forward';
    #|    }
    #|    select() { this.setSelectionRange(0, this.value.length); }
    #|  }
    #|  Object.defineProperty(HTMLInputElement.prototype, 'value', {
    #|    configurable: true,
    #|    enumerable: true,
    #|    get() { return this._value; },
    #|    set(v) { this._value = String(v); this._valueDirty = true; if (typeof g.__emoonMarkDirty === 'function') g.__emoonMarkDirty(); }
    #|  });
    #|  Object.defineProperty(HTMLInputElement.prototype, 'checked', {
    #|    configurable: true,
    #|    enumerable: true,
    #|    get() { return this._checked; },
    #|    set(v) { this._checked = Boolean(v); if (typeof g.__emoonMarkDirty === 'function') g.__emoonMarkDirty(); }
    #|  });
    #|  class HTMLTextAreaElement extends HTMLElement {
    #|    constructor() {
    #|      super('textarea');
    #|      this._value = '';
    #|      this._valueDirty = false;
    #|      this.disabled = false;
    #|      this.readOnly = false;
    #|      this.selectionStart = 0;
    #|      this.selectionEnd = 0;
    #|      this.selectionDirection = 'none';
    #|    }
    #|    setSelectionRange(start, end) {
    #|      const len = this.value.length;
    #|      this.selectionStart = clampSelectionOffset(start, len);
    #|      this.selectionEnd = clampSelectionOffset(end, len);
    #|      this.selectionDirection = this.selectionStart === this.selectionEnd ? 'none' : 'forward';
    #|    }
    #|    select() { this.setSelectionRange(0, this.value.length); }
    #|  }
    #|  Object.defineProperty(HTMLTextAreaElement.prototype, 'value', {
    #|    configurable: true,
    #|    enumerable: true,
    #|    get() { return this._value; },
    #|    set(v) { this._value = String(v); this._valueDirty = true; if (typeof g.__emoonMarkDirty === 'function') g.__emoonMarkDirty(); }
    #|  });
    #|  const inputValueDescriptor = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value');
    #|  const textareaValueDescriptor = Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value');
    #|  const NAMED_KEYS = new Set([
    #|    'Alt', 'AltGraph', 'CapsLock', 'Control', 'Dead', 'Escape', 'Meta', 'NumLock', 'ScrollLock', 'Shift',
    #|    'Tab', 'Enter', 'Backspace', 'Delete', 'Insert', 'ArrowLeft', 'ArrowRight', 'ArrowUp', 'ArrowDown',
    #|    'Home', 'End', 'PageUp', 'PageDown', 'ContextMenu', 'PrintScreen', 'Pause', 'Unidentified', 'Space', 'Spacebar',
    #|    'F1', 'F2', 'F3', 'F4', 'F5', 'F6', 'F7', 'F8', 'F9', 'F10', 'F11', 'F12',
    #|  ]);
    #|  const NON_TEXT_INPUT_TYPES = new Set([
    #|    'button', 'checkbox', 'color', 'file', 'hidden', 'image', 'radio', 'range', 'reset', 'submit',
    #|  ]);
    #|  function markDirty() { if (typeof g.__emoonMarkDirty === 'function') g.__emoonMarkDirty(); }
    #|  function clampSelectionOffset(v, len) {
    #|    const n = Number(v);
    #|    if (!Number.isFinite(n)) return 0;
    #|    return Math.max(0, Math.min(len, Math.trunc(n)));
    #|  }
    #|  function isPrintableKey(key) { return key.length > 0 && !NAMED_KEYS.has(key); }
    #|  function containsNode(root, node) {
    #|    let cur = node;
    #|    while (cur) { if (cur === root) return true; cur = cur.parentNode; }
    #|    return false;
    #|  }
    #|  function contentEditableRule(node) {
    #|    let cur = node && node.nodeType === 3 ? node.parentNode : node;
    #|    while (cur && cur.nodeType === 1) {
    #|      const raw = typeof cur.getAttribute === 'function' ? cur.getAttribute('contenteditable') : null;
    #|      if (raw != null) {
    #|        const value = String(raw).toLowerCase();
    #|        if (value === '' || value === 'true' || value === 'plaintext-only') return { enabled: true, root: cur };
    #|        if (value === 'false') return { enabled: false, root: null };
    #|      }
    #|      cur = cur.parentNode;
    #|    }
    #|    return { enabled: false, root: null };
    #|  }
    #|  function editableRootFor(node) {
    #|    const rule = contentEditableRule(node);
    #|    return rule.enabled ? rule.root : null;
    #|  }
    #|  function isContentEditableElement(el) {
    #|    return Boolean(el && el.nodeType === 1 && editableRootFor(el));
    #|  }
    #|  function elementIsDisabled(el) {
    #|    if (!['input', 'textarea', 'select', 'button', 'fieldset', 'optgroup', 'option'].includes(el.localName)) return false;
    #|    return Boolean(el.disabled) || el.attributes.has('disabled');
    #|  }
    #|  function elementIsReadOnly(el) {
    #|    if (el.localName !== 'input' && el.localName !== 'textarea') return false;
    #|    return Boolean(el.readOnly) || el.attributes.has('readonly');
    #|  }
    #|  function isFocusableElement(el) {
    #|    if (!(el instanceof Element) || elementIsDisabled(el)) return false;
    #|    if (editableRootFor(el) === el) return true;
    #|    if (el.attributes.has('tabindex')) return true;
    #|    if (el.localName === 'input') return el.type !== 'hidden';
    #|    if (el.localName === 'textarea' || el.localName === 'select' || el.localName === 'button') return true;
    #|    if (el.localName === 'a' && el.attributes.has('href')) return true;
    #|    if ((el.localName === 'audio' || el.localName === 'video') && el.attributes.has('controls')) return true;
    #|    return false;
    #|  }
    #|  function nearestFocusable(node) {
    #|    let cur = node && node.nodeType === 3 ? node.parentNode : node;
    #|    while (cur) {
    #|      if (cur.nodeType === 1 && isFocusableElement(cur)) return cur;
    #|      cur = cur.parentNode;
    #|    }
    #|    return null;
    #|  }
    #|  function focusFromClick(node) {
    #|    const target = nearestFocusable(node);
    #|    if (!target || target.getRootNode() !== document) return;
    #|    target.focus();
    #|    placeCaretAtEnd(target);
    #|  }
    #|  function focusableElementsInDocument() {
    #|    const entries = [];
    #|    let order = 0;
    #|    const walk = (n) => {
    #|      for (const child of n.childNodes) {
    #|        if (child.nodeType !== 1) continue;
    #|        if (isFocusableElement(child)) {
    #|          const raw = child.attributes.has('tabindex') ? Number(child.attributes.get('tabindex')) : 0;
    #|          const tabIndex = Number.isFinite(raw) ? Math.trunc(raw) : 0;
    #|          entries.push({ el: child, tabIndex, order: order++ });
    #|        }
    #|        walk(child);
    #|      }
    #|    };
    #|    walk(document.documentElement);
    #|    const positive = entries.filter(e => e.tabIndex > 0).sort((a, b) => (a.tabIndex - b.tabIndex) || (a.order - b.order));
    #|    const zero = entries.filter(e => e.tabIndex === 0).sort((a, b) => a.order - b.order);
    #|    return positive.concat(zero).map(e => e.el);
    #|  }
    #|  function moveFocusForward() {
    #|    const items = focusableElementsInDocument();
    #|    if (items.length === 0) return false;
    #|    const idx = items.indexOf(document.activeElement);
    #|    const next = items[idx < 0 ? 0 : (idx + 1) % items.length];
    #|    next.focus();
    #|    placeCaretAtEnd(next);
    #|    return true;
    #|  }
    #|  function textLength(node) {
    #|    if (!node) return 0;
    #|    if (node.nodeType === 3) return node.data.length;
    #|    let len = 0;
    #|    for (const child of node.childNodes || []) len += textLength(child);
    #|    return len;
    #|  }
    #|  function commonAncestorOf(a, b) {
    #|    const ancestors = new Set();
    #|    let cur = a;
    #|    while (cur) { ancestors.add(cur); cur = cur.parentNode; }
    #|    cur = b;
    #|    while (cur) { if (ancestors.has(cur)) return cur; cur = cur.parentNode; }
    #|    return null;
    #|  }
    #|  class Range {
    #|    constructor() {
    #|      this.startContainer = null;
    #|      this.startOffset = 0;
    #|      this.endContainer = null;
    #|      this.endOffset = 0;
    #|    }
    #|    get collapsed() { return this.startContainer === this.endContainer && this.startOffset === this.endOffset; }
    #|    getBoundingClientRect() {
    #|      // Crater exposes element boxes, not individual glyph runs. Approximate
    #|      // a range by its enclosing element, with a zero-width collapsed caret.
    #|      let node = this.startContainer && this.endContainer && commonAncestorOf(this.startContainer, this.endContainer);
    #|      if (node?.nodeType === 3) node = node.parentElement;
    #|      if (node?.nodeType !== 1 || node.getRootNode() !== document) {
    #|        return { x:0, y:0, width:0, height:0, top:0, left:0, right:0, bottom:0 };
    #|      }
    #|      const box = node.getBoundingClientRect();
    #|      return this.collapsed ? { ...box, width:0, right:box.left } : box;
    #|    }
    #|    setStart(node, offset) { this.startContainer = node; this.startOffset = Math.max(0, Number(offset) || 0); }
    #|    setEnd(node, offset) { this.endContainer = node; this.endOffset = Math.max(0, Number(offset) || 0); }
    #|    collapse(toStart) {
    #|      if (toStart) { this.endContainer = this.startContainer; this.endOffset = this.startOffset; }
    #|      else { this.startContainer = this.endContainer; this.startOffset = this.endOffset; }
    #|    }
    #|    selectNodeContents(node) {
    #|      this.startContainer = node;
    #|      this.startOffset = 0;
    #|      this.endContainer = node;
    #|      this.endOffset = node && node.childNodes ? node.childNodes.length : 0;
    #|    }
    #|    toString() {
    #|      if (!this.startContainer || !this.endContainer) return '';
    #|      if (this.startContainer === this.endContainer && this.startContainer.nodeType === 3) {
    #|        return this.startContainer.data.slice(Math.min(this.startOffset, this.endOffset), Math.max(this.startOffset, this.endOffset));
    #|      }
    #|      const root = commonAncestorOf(this.startContainer, this.endContainer);
    #|      if (!root) return '';
    #|      const start = textOffsetFromPosition(root, this.startContainer, this.startOffset);
    #|      const end = textOffsetFromPosition(root, this.endContainer, this.endOffset);
    #|      if (start == null || end == null) return '';
    #|      return root.textContent.slice(Math.min(start, end), Math.max(start, end));
    #|    }
    #|  }
    #|  let selectionSingleton = null;
    #|  class Selection {
    #|    constructor() {
    #|      this._anchorNode = null;
    #|      this._anchorOffset = 0;
    #|      this._focusNode = null;
    #|      this._focusOffset = 0;
    #|    }
    #|    get anchorNode() { return this._anchorNode; }
    #|    get anchorOffset() { return this._anchorOffset; }
    #|    get focusNode() { return this._focusNode; }
    #|    get focusOffset() { return this._focusOffset; }
    #|    get isCollapsed() { return this._anchorNode === this._focusNode && this._anchorOffset === this._focusOffset; }
    #|    get rangeCount() { return this._anchorNode ? 1 : 0; }
    #|    getRangeAt(index) {
    #|      if (index !== 0 || !this._anchorNode) return null;
    #|      const range = new Range();
    #|      range.setStart(this._anchorNode, this._anchorOffset);
    #|      range.setEnd(this._focusNode, this._focusOffset);
    #|      return range;
    #|    }
    #|    addRange(range) {
    #|      if (!range || !range.startContainer || !range.endContainer) return;
    #|      this.setBaseAndExtent(range.startContainer, range.startOffset, range.endContainer, range.endOffset);
    #|    }
    #|    removeAllRanges() {
    #|      this._anchorNode = null;
    #|      this._anchorOffset = 0;
    #|      this._focusNode = null;
    #|      this._focusOffset = 0;
    #|      markDirty();
    #|    }
    #|    collapse(node, offset = 0) { this.setBaseAndExtent(node, offset, node, offset); }
    #|    extend(node, offset = 0) {
    #|      if (!this._anchorNode) { this.collapse(node, offset); return; }
    #|      this.setBaseAndExtent(this._anchorNode, this._anchorOffset, node, offset);
    #|    }
    #|    modify(alter, direction, granularity) {
    #|      const alterName = String(alter).toLowerCase();
    #|      if (alterName !== 'move' && alterName !== 'extend') return;
    #|      if (String(granularity).toLowerCase() !== 'character') return;
    #|      const sign = characterDirectionSign(direction);
    #|      if (sign === 0) return;
    #|      modifySelectionByCharacter(this, alterName, sign);
    #|    }
    #|    selectAllChildren(node) {
    #|      if (!node) { this.removeAllRanges(); return; }
    #|      this.setBaseAndExtent(node, 0, node, node.childNodes ? node.childNodes.length : 0);
    #|    }
    #|    setBaseAndExtent(anchorNode, anchorOffset, focusNode, focusOffset) {
    #|      if (!anchorNode || !focusNode) { this.removeAllRanges(); return; }
    #|      this._anchorNode = anchorNode;
    #|      this._anchorOffset = Math.max(0, Number(anchorOffset) || 0);
    #|      this._focusNode = focusNode;
    #|      this._focusOffset = Math.max(0, Number(focusOffset) || 0);
    #|      markDirty();
    #|    }
    #|    toString() {
    #|      const range = this.getRangeAt(0);
    #|      return range ? range.toString() : '';
    #|    }
    #|  }
    #|  function collectTextNodes(root) {
    #|    const out = [];
    #|    const walk = (n) => {
    #|      for (const child of n.childNodes || []) {
    #|        if (child.nodeType === 3) out.push(child);
    #|        else if (child.nodeType === 1 || child.nodeType === 11) walk(child);
    #|      }
    #|    };
    #|    walk(root);
    #|    return out;
    #|  }
    #|  function textOffsetFromPosition(root, node, offset) {
    #|    if (!containsNode(root, node)) return null;
    #|    let total = 0;
    #|    let found = false;
    #|    const visit = (n) => {
    #|      if (found) return;
    #|      if (n === node) {
    #|        if (n.nodeType === 3) total += clampSelectionOffset(offset, n.data.length);
    #|        else {
    #|          const count = clampSelectionOffset(offset, n.childNodes.length);
    #|          for (let i = 0; i < count; i++) total += textLength(n.childNodes[i]);
    #|        }
    #|        found = true;
    #|        return;
    #|      }
    #|      if (n.nodeType === 3) { total += n.data.length; return; }
    #|      for (const child of n.childNodes) {
    #|        if (found) return;
    #|        if (child === node || containsNode(child, node)) visit(child);
    #|        else total += textLength(child);
    #|      }
    #|    };
    #|    visit(root);
    #|    return found ? total : null;
    #|  }
    #|  function positionFromTextOffset(root, offset) {
    #|    const total = textLength(root);
    #|    let remaining = clampSelectionOffset(offset, total);
    #|    const nodes = collectTextNodes(root);
    #|    for (const node of nodes) {
    #|      const len = node.data.length;
    #|      if (remaining <= len) return { node, offset: remaining };
    #|      remaining -= len;
    #|    }
    #|    if (nodes.length > 0) {
    #|      const last = nodes[nodes.length - 1];
    #|      return { node: last, offset: last.data.length };
    #|    }
    #|    return { node: root, offset: root.childNodes ? root.childNodes.length : 0 };
    #|  }
    #|  function collapseSelectionAtTextOffset(root, offset) {
    #|    if (!selectionSingleton) return;
    #|    const pos = positionFromTextOffset(root, offset);
    #|    selectionSingleton.collapse(pos.node, pos.offset);
    #|  }
    #|  function selectionOffsetsForRoot(root) {
    #|    if (!selectionSingleton || !selectionSingleton.anchorNode || !selectionSingleton.focusNode) return null;
    #|    if (editableRootFor(selectionSingleton.anchorNode) !== root || editableRootFor(selectionSingleton.focusNode) !== root) return null;
    #|    const anchor = textOffsetFromPosition(root, selectionSingleton.anchorNode, selectionSingleton.anchorOffset);
    #|    const focus = textOffsetFromPosition(root, selectionSingleton.focusNode, selectionSingleton.focusOffset);
    #|    if (anchor == null || focus == null) return null;
    #|    return { start: Math.min(anchor, focus), end: Math.max(anchor, focus), anchor, focus };
    #|  }
    #|  function characterDirectionSign(direction) {
    #|    const value = String(direction).toLowerCase();
    #|    if (value === 'forward' || value === 'right') return 1;
    #|    if (value === 'backward' || value === 'left') return -1;
    #|    return 0;
    #|  }
    #|  function editableRootForSelection(selection) {
    #|    if (!selection || !selection.anchorNode || !selection.focusNode) return null;
    #|    const root = editableRootFor(selection.anchorNode);
    #|    return root && root === editableRootFor(selection.focusNode) ? root : null;
    #|  }
    #|  function moveTextOffsetByCharacter(text, offset, sign) {
    #|    const pos = clampSelectionOffset(offset, text.length);
    #|    return sign < 0 ? previousCodePointBoundary(text, pos) : nextCodePointBoundary(text, pos);
    #|  }
    #|  function setSelectionTextOffsets(selection, root, anchorOffset, focusOffset) {
    #|    const anchor = positionFromTextOffset(root, anchorOffset);
    #|    const focus = positionFromTextOffset(root, focusOffset);
    #|    selection.setBaseAndExtent(anchor.node, anchor.offset, focus.node, focus.offset);
    #|  }
    #|  function modifySelectionByCharacter(selection, alter, sign) {
    #|    const root = editableRootForSelection(selection);
    #|    if (!root) return;
    #|    const text = root.textContent;
    #|    const anchor = textOffsetFromPosition(root, selection.anchorNode, selection.anchorOffset);
    #|    const focus = textOffsetFromPosition(root, selection.focusNode, selection.focusOffset);
    #|    if (anchor == null || focus == null) return;
    #|    let nextAnchor = anchor;
    #|    let nextFocus = focus;
    #|    if (alter === 'move') {
    #|      const next = selection.isCollapsed
    #|        ? moveTextOffsetByCharacter(text, focus, sign)
    #|        : (sign < 0 ? Math.min(anchor, focus) : Math.max(anchor, focus));
    #|      nextAnchor = next;
    #|      nextFocus = next;
    #|    } else {
    #|      nextFocus = moveTextOffsetByCharacter(text, focus, sign);
    #|    }
    #|    setSelectionTextOffsets(selection, root, nextAnchor, nextFocus);
    #|  }
    #|  function staticRangeFromTextOffsets(root, start, end) {
    #|    const total = textLength(root);
    #|    const first = clampSelectionOffset(Math.min(start, end), total);
    #|    const last = clampSelectionOffset(Math.max(start, end), total);
    #|    const startPos = positionFromTextOffset(root, first);
    #|    const endPos = positionFromTextOffset(root, last);
    #|    return new StaticRange({
    #|      startContainer: startPos.node,
    #|      startOffset: startPos.offset,
    #|      endContainer: endPos.node,
    #|      endOffset: endPos.offset,
    #|    });
    #|  }
    #|  function deleteTextRange(root, start, end) {
    #|    const entries = [];
    #|    let pos = 0;
    #|    for (const node of collectTextNodes(root)) {
    #|      const len = node.data.length;
    #|      entries.push({ node, start: pos, end: pos + len });
    #|      pos += len;
    #|    }
    #|    for (const entry of entries) {
    #|      const s = Math.max(start, entry.start);
    #|      const e = Math.min(end, entry.end);
    #|      if (s >= e) continue;
    #|      const localStart = s - entry.start;
    #|      const localEnd = e - entry.start;
    #|      entry.node.nodeValue = entry.node.data.slice(0, localStart) + entry.node.data.slice(localEnd);
    #|    }
    #|  }
    #|  function insertTextAtOffset(root, offset, text) {
    #|    if (!text) return;
    #|    const pos = positionFromTextOffset(root, offset);
    #|    if (pos.node.nodeType === 3) {
    #|      pos.node.nodeValue = pos.node.data.slice(0, pos.offset) + text + pos.node.data.slice(pos.offset);
    #|    } else if (pos.node.nodeType === 1 || pos.node.nodeType === 11 || pos.node.nodeType === 9) {
    #|      pos.node.insertBefore(new Text(text), pos.node.childNodes[pos.offset] || null);
    #|    }
    #|  }
    #|  function replaceEditableText(root, start, end, replacement) {
    #|    if (end > start) deleteTextRange(root, start, end);
    #|    if (replacement) insertTextAtOffset(root, start, replacement);
    #|    markDirty();
    #|  }
    #|  function placeCaretAtEnd(el) {
    #|    if (el instanceof HTMLInputElement || el instanceof HTMLTextAreaElement) {
    #|      const len = el.value.length;
    #|      el.setSelectionRange(len, len);
    #|      markDirty();
    #|      return;
    #|    }
    #|    const root = editableRootFor(el);
    #|    if (root) collapseSelectionAtTextOffset(root, textLength(root));
    #|  }
    #|  function previousCodePointBoundary(text, pos) {
    #|    if (pos <= 0) return 0;
    #|    let next = pos - 1;
    #|    const low = text.charCodeAt(next);
    #|    if (next > 0 && low >= 0xdc00 && low <= 0xdfff) {
    #|      const high = text.charCodeAt(next - 1);
    #|      if (high >= 0xd800 && high <= 0xdbff) next -= 1;
    #|    }
    #|    return next;
    #|  }
    #|  function nextCodePointBoundary(text, pos) {
    #|    if (pos >= text.length) return text.length;
    #|    let next = pos + 1;
    #|    const high = text.charCodeAt(pos);
    #|    if (next < text.length && high >= 0xd800 && high <= 0xdbff) {
    #|      const low = text.charCodeAt(next);
    #|      if (low >= 0xdc00 && low <= 0xdfff) next += 1;
    #|    }
    #|    return next;
    #|  }
    #|  function lineBounds(text, caret) {
    #|    const pos = clampSelectionOffset(caret, text.length);
    #|    const previousBreak = pos === 0 ? -1 : text.lastIndexOf('\n', pos - 1);
    #|    const start = previousBreak + 1;
    #|    let end = text.indexOf('\n', pos);
    #|    if (end < 0) end = text.length;
    #|    return { start, end };
    #|  }
    #|  function moveCaretByLine(text, caret, direction) {
    #|    const bounds = lineBounds(text, caret);
    #|    const column = clampSelectionOffset(caret, text.length) - bounds.start;
    #|    if (direction < 0) {
    #|      if (bounds.start === 0) return clampSelectionOffset(caret, text.length);
    #|      const previousEnd = bounds.start - 1;
    #|      const previousStart = previousEnd <= 0 ? 0 : text.lastIndexOf('\n', previousEnd - 1) + 1;
    #|      return Math.min(previousStart + column, previousEnd);
    #|    }
    #|    if (bounds.end >= text.length) return clampSelectionOffset(caret, text.length);
    #|    const nextStart = bounds.end + 1;
    #|    let nextEnd = text.indexOf('\n', nextStart);
    #|    if (nextEnd < 0) nextEnd = text.length;
    #|    return Math.min(nextStart + column, nextEnd);
    #|  }
    #|  function caretOffsetForKey(text, start, end, key) {
    #|    const collapsed = start === end;
    #|    if (key === 'ArrowLeft') return collapsed ? previousCodePointBoundary(text, start) : start;
    #|    if (key === 'ArrowRight') return collapsed ? nextCodePointBoundary(text, end) : end;
    #|    if (key === 'Home' || key === 'End') {
    #|      const caret = collapsed ? start : (key === 'Home' ? start : end);
    #|      const bounds = lineBounds(text, caret);
    #|      return key === 'Home' ? bounds.start : bounds.end;
    #|    }
    #|    if (key === 'ArrowUp' || key === 'ArrowDown') {
    #|      const caret = collapsed ? start : (key === 'ArrowUp' ? start : end);
    #|      return moveCaretByLine(text, caret, key === 'ArrowUp' ? -1 : 1);
    #|    }
    #|    return null;
    #|  }
    #|  function isCaretNavigationKey(key) {
    #|    return key === 'ArrowLeft' || key === 'ArrowRight' || key === 'ArrowUp' || key === 'ArrowDown' || key === 'Home' || key === 'End';
    #|  }
    #|  function controlSelection(el) {
    #|    const len = el.value.length;
    #|    const anchor = clampSelectionOffset(el.selectionStart, len);
    #|    const focus = clampSelectionOffset(el.selectionEnd, len);
    #|    return { start: Math.min(anchor, focus), end: Math.max(anchor, focus) };
    #|  }
    #|  function setControlSelection(el, start, end) {
    #|    el.setSelectionRange(start, end);
    #|    markDirty();
    #|  }
    #|  function isEditableTextControl(el) {
    #|    if (!(el instanceof HTMLInputElement || el instanceof HTMLTextAreaElement)) return false;
    #|    if (elementIsDisabled(el) || elementIsReadOnly(el)) return false;
    #|    return !(el instanceof HTMLInputElement) || !NON_TEXT_INPUT_TYPES.has(String(el.type).toLowerCase());
    #|  }
    #|  function textEditPlan(text, start, end, key, allowNewline, enterInputType) {
    #|    if (isPrintableKey(key)) {
    #|      return { start, end, replacement: key, inputType: 'insertText', data: key };
    #|    }
    #|    if (key === 'Enter' && allowNewline) {
    #|      return { start, end, replacement: '\n', inputType: enterInputType, data: null };
    #|    }
    #|    if (key === 'Backspace') {
    #|      if (start !== end) return { start, end, replacement: '', inputType: 'deleteContentBackward', data: null };
    #|      if (start > 0) {
    #|        const deletionStart = previousCodePointBoundary(text, start);
    #|        return { start: deletionStart, end: start, replacement: '', inputType: 'deleteContentBackward', data: null };
    #|      }
    #|      return null;
    #|    }
    #|    if (key === 'Delete') {
    #|      if (start !== end) return { start, end, replacement: '', inputType: 'deleteContentForward', data: null };
    #|      if (start < text.length) {
    #|        const deletionEnd = nextCodePointBoundary(text, start);
    #|        return { start, end: deletionEnd, replacement: '', inputType: 'deleteContentForward', data: null };
    #|      }
    #|      return null;
    #|    }
    #|    return null;
    #|  }
    #|  function performControlDefaultAction(el, key) {
    #|    if (isCaretNavigationKey(key)) {
    #|      const selection = controlSelection(el);
    #|      const next = caretOffsetForKey(el.value, selection.start, selection.end, key);
    #|      if (next != null) setControlSelection(el, next, next);
    #|      return { handled: next != null, canceled: false, input: false };
    #|    }
    #|    if (!isEditableTextControl(el)) return { handled: false, canceled: false, input: false };
    #|    const multiline = el instanceof HTMLTextAreaElement;
    #|    const enterInputType = multiline ? 'insertLineBreak' : 'insertParagraph';
    #|    const initialSelection = controlSelection(el);
    #|    const initialPlan = textEditPlan(el.value, initialSelection.start, initialSelection.end, key, multiline, enterInputType);
    #|    if (!initialPlan) return { handled: false, canceled: false, input: false };
    #|    const beforeAllowed = el.dispatchEvent(new InputEvent('beforeinput', {
    #|      bubbles: true, cancelable: true, data: initialPlan.data, inputType: initialPlan.inputType,
    #|    }));
    #|    if (!beforeAllowed) return { handled: true, canceled: true, input: false };
    #|    const selection = controlSelection(el);
    #|    const plan = textEditPlan(el.value, selection.start, selection.end, key, multiline, enterInputType);
    #|    if (!plan) return { handled: true, canceled: false, input: false };
    #|    const current = el.value;
    #|    const nextValue = current.slice(0, plan.start) + plan.replacement + current.slice(plan.end);
    #|    const descriptor = multiline ? textareaValueDescriptor : inputValueDescriptor;
    #|    descriptor.set.call(el, nextValue);
    #|    const caret = plan.start + plan.replacement.length;
    #|    setControlSelection(el, caret, caret);
    #|    el.dispatchEvent(new InputEvent('input', {
    #|      bubbles: true, cancelable: false, data: plan.data, inputType: plan.inputType,
    #|    }));
    #|    return { handled: true, canceled: false, input: true };
    #|  }
    #|  function performContentEditableDefaultAction(target, root, key) {
    #|    if (isCaretNavigationKey(key)) {
    #|      const total = textLength(root);
    #|      const selection = selectionOffsetsForRoot(root) || { start: total, end: total };
    #|      const next = caretOffsetForKey(root.textContent, selection.start, selection.end, key);
    #|      if (next != null) collapseSelectionAtTextOffset(root, next);
    #|      return { handled: next != null, canceled: false, input: false };
    #|    }
    #|    const initialTotal = textLength(root);
    #|    const initialSelection = selectionOffsetsForRoot(root) || { start: initialTotal, end: initialTotal };
    #|    const initialPlan = textEditPlan(root.textContent, initialSelection.start, initialSelection.end, key, true, 'insertParagraph');
    #|    if (!initialPlan) return { handled: false, canceled: false, input: false };
    #|    const beforeInput = new InputEvent('beforeinput', {
    #|      bubbles: true, cancelable: true, data: initialPlan.data, inputType: initialPlan.inputType,
    #|    });
    #|    setInputEventTargetRanges(beforeInput, [staticRangeFromTextOffsets(root, initialPlan.start, initialPlan.end)]);
    #|    const beforeAllowed = target.dispatchEvent(beforeInput);
    #|    if (!beforeAllowed) return { handled: true, canceled: true, input: false };
    #|    const total = textLength(root);
    #|    const selection = selectionOffsetsForRoot(root) || { start: total, end: total };
    #|    const plan = textEditPlan(root.textContent, selection.start, selection.end, key, true, 'insertParagraph');
    #|    if (!plan) return { handled: true, canceled: false, input: false };
    #|    replaceEditableText(root, plan.start, plan.end, plan.replacement);
    #|    collapseSelectionAtTextOffset(root, plan.start + plan.replacement.length);
    #|    target.dispatchEvent(new InputEvent('input', {
    #|      bubbles: true, cancelable: false, data: plan.data, inputType: plan.inputType,
    #|    }));
    #|    return { handled: true, canceled: false, input: true };
    #|  }
    #|  function performKeyDefaultAction(target, key) {
    #|    if (key === 'Tab') {
    #|      return { handled: moveFocusForward(), canceled: false, input: false };
    #|    }
    #|    if (target instanceof HTMLInputElement || target instanceof HTMLTextAreaElement) {
    #|      return performControlDefaultAction(target, key);
    #|    }
    #|    const editableRoot = editableRootFor(target);
    #|    if (editableRoot) return performContentEditableDefaultAction(target, editableRoot, key);
    #|    return { handled: false, canceled: false, input: false };
    #|  }
    #|  function keyboardCodeForKey(key) {
    #|    if (key === ' ') return 'Space';
    #|    if (/^[a-z]$/i.test(key)) return 'Key' + key.toUpperCase();
    #|    if (/^[0-9]$/.test(key)) return 'Digit' + key;
    #|    return key;
    #|  }
    #|  let imeComposing = false;
    #|  function activeElementTarget() {
    #|    let target = document.activeElement;
    #|    if (!target || target.nodeType !== 1 || target.getRootNode() !== document) target = document.body;
    #|    return target;
    #|  }
    #|  function dispatchImeUpdate(text) {
    #|    const value = String(text);
    #|    const target = activeElementTarget();
    #|    if (!imeComposing) {
    #|      imeComposing = true;
    #|      target.dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true, cancelable: true, data: '' }));
    #|    }
    #|    target.dispatchEvent(new CompositionEvent('compositionupdate', { bubbles: true, cancelable: true, data: value }));
    #|    markDirty();
    #|    return true;
    #|  }
    #|  function dispatchImeCommit(text) {
    #|    const value = String(text);
    #|    const target = activeElementTarget();
    #|    const wasComposing = imeComposing;
    #|    imeComposing = false;
    #|    if (wasComposing) {
    #|      target.dispatchEvent(new CompositionEvent('compositionend', { bubbles: true, cancelable: true, data: value }));
    #|    }
    #|    if (!value) {
    #|      markDirty();
    #|      return true;
    #|    }
    #|    const beforeInput = new InputEvent('beforeinput', {
    #|      bubbles: true, cancelable: true, data: value, inputType: 'insertText', isComposing: true,
    #|    });
    #|    const root = editableRootFor(target);
    #|    if (root) {
    #|      const selection = selectionOffsetsForRoot(root) || { start: textLength(root), end: textLength(root) };
    #|      setInputEventTargetRanges(beforeInput, [staticRangeFromTextOffsets(root, selection.start, selection.end)]);
    #|    }
    #|    if (!target.dispatchEvent(beforeInput)) {
    #|      markDirty();
    #|      return true;
    #|    }
    #|    if (isEditableTextControl(target)) {
    #|      const selection = controlSelection(target);
    #|      const nextValue = target.value.slice(0, selection.start) + value + target.value.slice(selection.end);
    #|      const descriptor = target instanceof HTMLTextAreaElement ? textareaValueDescriptor : inputValueDescriptor;
    #|      descriptor.set.call(target, nextValue);
    #|      const caret = selection.start + value.length;
    #|      setControlSelection(target, caret, caret);
    #|      target.dispatchEvent(new InputEvent('input', {
    #|        bubbles: true, cancelable: false, data: value, inputType: 'insertText', isComposing: false,
    #|      }));
    #|      return true;
    #|    }
    #|    if (root) {
    #|      const selection = selectionOffsetsForRoot(root) || { start: textLength(root), end: textLength(root) };
    #|      replaceEditableText(root, selection.start, selection.end, value);
    #|      collapseSelectionAtTextOffset(root, selection.start + value.length);
    #|      target.dispatchEvent(new InputEvent('input', {
    #|        bubbles: true, cancelable: false, data: value, inputType: 'insertText', isComposing: false,
    #|      }));
    #|      return true;
    #|    }
    #|    markDirty();
    #|    return false;
    #|  }
    #|  function dispatchImeCancel() {
    #|    const target = activeElementTarget();
    #|    const wasComposing = imeComposing;
    #|    imeComposing = false;
    #|    if (wasComposing) {
    #|      target.dispatchEvent(new CompositionEvent('compositionend', { bubbles: true, cancelable: true, data: '' }));
    #|    }
    #|    markDirty();
    #|    return true;
    #|  }
    #|  function dispatchKeyboardKey(key) {
    #|    const keyString = String(key);
    #|    let target = document.activeElement;
    #|    if (!target || target.nodeType !== 1 || target.getRootNode() !== document) target = document.body;
    #|    const init = { key: keyString, code: keyboardCodeForKey(keyString), bubbles: true, cancelable: true, isComposing: imeComposing };
    #|    const keydownAllowed = target.dispatchEvent(new KeyboardEvent('keydown', init));
    #|    let action = { handled: false, canceled: false, input: false };
    #|    if (keydownAllowed) action = performKeyDefaultAction(target, keyString);
    #|    let keyupTarget = document.activeElement;
    #|    if (!keyupTarget || keyupTarget.nodeType !== 1 || keyupTarget.getRootNode() !== document) keyupTarget = document.body;
    #|    const keyupAllowed = keyupTarget.dispatchEvent(new KeyboardEvent('keyup', init));
    #|    if (g.__emoonInputDiagEnabled === true) {
    #|      g.__emoonLastKeyDiag = {
    #|        key: NAMED_KEYS.has(keyString) ? keyString : 'printable',
    #|        targetTag: target && target.tagName ? target.tagName : null,
    #|        targetEditable: Boolean(target && target.isContentEditable),
    #|        keydownAllowed,
    #|        actionHandled: Boolean(action && action.handled),
    #|        actionCanceled: Boolean(action && action.canceled),
    #|        actionInput: Boolean(action && action.input),
    #|        keyupAllowed,
    #|        isComposing: imeComposing,
    #|      };
    #|    }
    #|    return keydownAllowed && !action.canceled && keyupAllowed;
    #|  }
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
    #|      // BrowserWindow documents start visible (no background tabs).
    #|      this.visibilityState = 'visible';
    #|      this.hidden = false;
    #|      // No downloadable faces yet: the initial set is already settled.
    #|      const fonts = new EventTarget();
    #|      fonts.status = 'loaded';
    #|      fonts.ready = Promise.resolve(fonts);
    #|      Object.defineProperty(this, 'fonts', { value: fonts, enumerable: true });
    #|      this.oninput = null;
    #|    }
    #|    hasFocus() { return !this.hidden && this.activeElement != null; }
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
    #|    importNode(source, deep = false) {
    #|      if (!(source instanceof Node)) throw new TypeError('Expected a Node');
    #|      if (source.nodeType === 9) {
    #|        const error = new Error('Cannot import a document');
    #|        error.name = 'NotSupportedError';
    #|        throw error;
    #|      }
    #|      const copy = source.cloneNode(Boolean(deep));
    #|      const pending = [copy];
    #|      while (pending.length) {
    #|        const node = pending.pop();
    #|        importedOwners.set(node, this);
    #|        for (const child of node.childNodes) pending.push(child);
    #|      }
    #|      return copy;
    #|    }
    #|    createTextNode(t) { return new Text(t); }
    #|    createComment(t) { return new Comment(t); }
    #|    createDocumentFragment() { return new DocumentFragment(); }
    #|    createEvent(type) { return new Event(type || 'Event', { bubbles: true, cancelable: true }); }
    #|    createRange() { return new Range(); }
    #|    getSelection() { return selectionSingleton; }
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
    #|  const observers = new Set();
    #|  class ResizeObserver {
    #|    constructor(cb) { this._cb = cb; this._targets = new Map(); }
    #|    observe(el) { observers.add(this); if (!this._targets.has(el)) this._targets.set(el, null); }
    #|    unobserve(el) { this._targets.delete(el); if (!this._targets.size) observers.delete(this); }
    #|    disconnect() { this._targets.clear(); observers.delete(this); }
    #|  }
    #|  g.__emoonDeliverSizes = rows => {
    #|    for (const [id,x,y,width,height,clientWidth = width] of rows) {
    #|      const el = g.__emoonHitTarget(id);
    #|      if (el) { el._clientWidth = clientWidth; el._needsMeasure = false; }
    #|      if (el) el._layoutRect = {x,y,width,height,top:y,left:x,right:x+width,bottom:y+height};
    #|    }
    #|    let changed = false;
    #|    for (const observer of [...observers]) {
    #|      const entries = [];
    #|      for (const [target, prev] of observer._targets) {
    #|        if (!target._layoutRect || target.getRootNode() !== document) continue;
    #|        const {width,height} = target._layoutRect;
    #|        const clientWidth = target._clientWidth;
    #|        if (prev && prev.width === width && prev.height === height && prev.clientWidth === clientWidth) continue;
    #|        observer._targets.set(target,{width,height,clientWidth});
    #|        const size = [{inlineSize:width,blockSize:height}];
    #|        entries.push({target,borderBoxSize:size,contentBoxSize:size,contentRect:{x:0,y:0,width,height,top:0,left:0,right:width,bottom:height}});
    #|      }
    #|      if (entries.length) { changed = true; observer._cb(entries, observer); }
    #|    }
    #|    return changed;
    #|  };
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
    #|  // Layout-only identities: never mutate attributes or expose them in DOM serialization.
    #|  let layoutTargets = new Map();
    #|  const cloned = new WeakSet();
    #|  const cloneSources = new WeakSet();
    #|  const rectById = g.__emoonSyncRect;
    #|  const syncRect = g.__emoonMeasureSnapshot;
    #|  delete g.__emoonMeasureSnapshot;
    #|  delete g.__emoonSyncRect;
    #|  function serializeNode(n, targets) {
    #|    if (n.nodeType === 3) return escapeHtml(n.data);
    #|    if (n.nodeType !== 1) return '';
    #|    if (targets && targets.styles) {
    #|      if (n === document.head) return '<head></head>';
    #|      if (n.localName === 'style' || n.localName === 'script') return '';
    #|    }
    #|    let attrs = '';
    #|    const observed = targets?.watched?.has(n) || (targets?.query && cloned.has(n));
    #|    // Delegated clicks (e.g. React) still need a live DOM hit target when
    #|    // the author supplied no id. Only the serialized tree gets this key.
    #|    const anonymous = targets && !n.id && (observed || n.localName === 'input' || n.localName === 'textarea' ||
    #|      n.onclick || n.localName === 'button' || n.hasAttribute('tabindex') ||
    #|      (n.localName === 'a' && n.hasAttribute('href')) || n.getAttribute('role') === 'button' ||
    #|      (n.hasAttribute('contenteditable') && n.isContentEditable));
    #|    if (anonymous) {
    #|      let key;
    #|      if (observed) {
    #|        key = 'emoonMeasure' + n._uid;
    #|        while (document.getElementById(key)) key += '_';
    #|        targets.measures.push(key);
    #|      } else do { key = 'emoonHit' + (++targets.serial); } while (document.getElementById(key));
    #|      targets.set(key, n);
    #|      attrs += ` id="${key}"`;
    #|    }
    #|    if (observed && n.id) targets.measures.push(n.id);
    #|    if (targets && n === document.activeElement && n !== document.body) attrs += ' data-emoon-focus=""';
    #|    for (const [k, v] of n.attributes.entries()) {
    #|      if (targets && k === 'data-emoon-focus') continue;
    #|      if (anonymous && k === 'id') continue;
    #|      if (k !== 'style') attrs += ` ${k}="${escapeAttr(v)}"`;
    #|    }
    #|    let css = n.style.cssText;
    #|    // Crater omits invisible boxes from paint. Keep them in the private
    #|    // measurement tree; display:none still suppresses layout.
    #|    if (targets?.query && (cloned.has(n) || targets.chain.has(n))) css += ';visibility:visible!important';
    #|    // Empty editing hosts need one line for the caret even before text exists.
    #|    if (targets && !n.childNodes.length && n.hasAttribute('contenteditable') && n.isContentEditable) {
    #|      // Reserve a line without overriding the author's min-height.
    #|      if (css) attrs += ` style="${escapeAttr(css)}"`;
    #|      return `<${n.localName}${attrs}>\u200b</${n.localName}>`;
    #|    }
    #|    if (css) attrs += ` style="${escapeAttr(css)}"`;
    #|    if (n.localName === 'input' || n.localName === 'textarea') {
    #|      return `<${n.localName}${attrs}>${escapeHtml(n.value)}</${n.localName}>`;
    #|    }
    #|    return `<${n.localName}${attrs}>${n.childNodes.map(c => serializeNode(c, targets)).join('')}</${n.localName}>`;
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
    #|      if (tag === 'html' || tag === 'body') {
    #|        if (parent === document.body && initializingDocument) {
    #|          const root = tag === 'html' ? document.documentElement : document.body;
    #|          for (const [ak, av] of Object.entries(attrs)) root.setAttribute(ak.toLowerCase(), av);
    #|        }
    #|        continue;
    #|      }
    #|      if (tag === 'head' || tag === 'meta' || tag === 'link') continue;
    #|      const el = document.createElement(tag);
    #|      for (const [ak, av] of Object.entries(attrs)) el.setAttribute(ak, av);
    #|      top().appendChild(el);
    #|      if (!selfClosing) stack.push(el);
    #|    }
    #|  }
    #|  function initializeParsedControlValues(root) {
    #|    const walk = (n) => {
    #|      for (const child of n.childNodes) {
    #|        if (child.nodeType !== 1) continue;
    #|        if (child.localName === 'textarea' && !child._valueDirty) child._value = child.textContent;
    #|        walk(child);
    #|      }
    #|    };
    #|    walk(root);
    #|  }
    #|  g.__emoonSetBodyHtml = (html) => {
    #|    for (const child of document.body.childNodes) child.parentNode = null;
    #|    document.body.childNodes = [];
    #|    if (!document.contains(document.activeElement)) document.activeElement = document.body;
    #|    if (selectionSingleton) selectionSingleton.removeAllRanges();
    #|    const src = String(html || '');
    #|    const bodyMatch = /<body\b[^>]*>[\s\S]*?<\/body>/i.exec(src);
    #|    const root = /^\s*(?:<!doctype[^>]*>\s*)?(<html\b[^>]*>)/i.exec(src);
    #|    initializingDocument = true;
    #|    try { parseInto(document.body, bodyMatch ? (root?.[1] || '') + bodyMatch[0] : src); }
    #|    finally { initializingDocument = false; }
    #|    initializeParsedControlValues(document.body);
    #|    const titleMatch = /<title\b[^>]*>([\s\S]*?)<\/title>/i.exec(src);
    #|    if (titleMatch) document.title = decodeEntities(titleMatch[1]);
    #|  };
    #|
    #|  let initializingDocument = false;
    #|  const document = new Document();
    #|  selectionSingleton = new Selection();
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
    #|  g.Range = Range;
    #|  g.StaticRange = StaticRange;
    #|  g.getSelection = () => selectionSingleton;
    #|  g.MessageChannel = MessageChannel;
    #|  g.MessagePort = MessagePort;
    #|  g.MutationObserver = MutationObserver;
    #|  g.ResizeObserver = ResizeObserver;
    #|  g.IntersectionObserver = IntersectionObserver;
    #|  g.localStorage = createStorage();
    #|  g.sessionStorage = createStorage();
    #|  g.navigator = { userAgent: 'emoon/0.2', language: 'en-US', languages: ['en-US'], platform: 'Linux' };
    #|  g.location = { href: 'about:blank', origin: 'null', protocol: 'about:', pathname: 'blank', search: '', hash: '' };
    #|  const preferredScheme = 'dark';
    #|  function matchesMedia(media) {
    #|    return media.toLowerCase().split(',').some(q => {
    #|      const terms = q.trim().replace(/^only\s+/, '').split(/\s+and\s+/);
    #|      return terms.every(term => {
    #|        if (term === 'screen' || term === 'all') return true;
    #|        const scheme = term.match(/^\(\s*prefers-color-scheme\s*:\s*(light|dark)\s*\)$/);
    #|        if (scheme) return scheme[1] === preferredScheme;
    #|        const size = term.match(/^\(\s*(min-|max-)?(width|height)\s*:\s*(\d+(?:\.\d+)?)px\s*\)$/);
    #|        if (!size) return false;
    #|        const actual = size[2] === 'width' ? g.innerWidth : g.innerHeight;
    #|        const limit = Number(size[3]);
    #|        return size[1] === 'min-' ? actual >= limit : size[1] === 'max-' ? actual <= limit : actual === limit;
    #|      });
    #|    });
    #|  }
    #|  g.matchMedia = query => {
    #|    const media = String(query);
    #|    return {get matches() { return matchesMedia(media); },media,addEventListener() {}, removeEventListener() {}, addListener() {}, removeListener() {}};
    #|  };
    #|  g.getComputedStyle = (el) => {
    #|    const result = Object.create(el.style);
    #|    for (const key of ["paddingLeft", "paddingRight", "paddingTop", "paddingBottom", "columnGap", "rowGap"]) {
    #|      Object.defineProperty(result, key, {value: el.style[key] || "0px", enumerable:true});
    #|    }
    #|    return result;
    #|  };
    #|  g.performance = g.performance || { now: () => Date.now(), timeOrigin: Date.now() };
    #|  g.console = g.console || {
    #|    log() {}, info() {}, warn() {}, error() {}, debug() {}, trace() {},
    #|  };
    #|  g.requestAnimationFrame = (cb) => { Promise.resolve().then(() => cb(Date.now())); return 1; };
    #|  g.cancelAnimationFrame = () => {};
    #|  g.__emoonDispatchKey = (key) => dispatchKeyboardKey(key);
    #|  g.__emoonImeUpdate = (text) => dispatchImeUpdate(text);
    #|  g.__emoonImeCommit = (text) => dispatchImeCommit(text);
    #|  g.__emoonImeCancel = () => dispatchImeCancel();
    #|  g.__emoonImeComposing = () => imeComposing;
    #|  function serializeBody(targets) {
    #|    return document.body.childNodes.map(n => serializeNode(n, targets)).join('');
    #|  }
    #|  g.__emoonSerializeDocument = () => serializeBody(null);
    #|  // Initial sheets are already collected by the host. Only live style
    #|  // nodes are present here. Rebuild in tree order, including removals.
    #|  g.__emoonLayoutSnapshot = (width, height) => {
    #|    if (Number.isFinite(width) && Number.isFinite(height)) {
    #|      g.innerWidth = width; g.innerHeight = height;
    #|    }
    #|    return layoutSnapshot(null);
    #|  };
    #|  function layoutSnapshot(query) {
    #|    const targets = new Map();
    #|    targets.serial = 0;
    #|    const styles = targets.styles = [];
    #|    const measures = targets.measures = [];
    #|    targets.watched = new Set();
    #|    targets.query = query;
    #|    if (query) {
    #|      targets.watched.add(query);
    #|      targets.chain = new Set();
    #|      for (let p = query; p; p = p.parentElement) targets.chain.add(p);
    #|    }
    #|    for (const observer of observers) for (const el of observer._targets.keys()) targets.watched.add(el);
    #|    for (const el of document.querySelectorAll('style')) {
    #|      if (el.disabled || (el.type && el.type.trim().toLowerCase() !== 'text/css')) continue;
    #|      if (el.media.trim() && !matchesMedia(el.media)) continue;
    #|      const text = el.textContent;
    #|      if (text) styles.push(text);
    #|    }
    #|    const html = serializeNode(document.documentElement, targets);
    #|    if (query) {
    #|      const key = query.id || measures.find(k => targets.get(k) === query);
    #|      return {html, styles, key};
    #|    }
    #|    layoutTargets = targets;
    #|    return {html, styles, measures};
    #|  };
    #|  g.__emoonSerializeLayout = () => {
    #|    const targets = new Map();
    #|    targets.serial = 0;
    #|    const html = serializeBody(targets);
    #|    layoutTargets = targets;
    #|    return html;
    #|  };
    #|  g.__emoonHitTarget = key => {
    #|    const node = layoutTargets.get(key);
    #|    if (!node) return document.getElementById(key);
    #|    return node.getRootNode() === document ? node : null;
    #|  };
    #|})();
    #|
  if @display_list.native_theme_is_dark() { s } else {
    s.replace_all(old="const preferredScheme = 'dark'", new="const preferredScheme = 'light'")
  }
}
