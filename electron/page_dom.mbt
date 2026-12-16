///|
/// React 19-ready DOM, Event, and Web Platform API bootstrap for `page_realm`.
/// Provides full `Node`/`Element`/`Text`/`Comment`/`DocumentFragment` trees,
/// bubbling/capturing `Event` dispatch (supporting React 19 root delegation),
/// `fetch`/`Headers`/`Response`, `URL`/`URLSearchParams`, `localStorage`,
/// `MessageChannel`, `requestAnimationFrame`, and `MutationObserver`.
fn page_dom_bootstrap_js() -> String {
  let js =
    #|(() => {
    #|  globalThis.__emoon_dirty = true;
    #|  const byId = Object.create(null);
    #|  function escapeHtml(s) {
    #|    return String(s)
    #|      .replace(/&/g, '&amp;')
    #|      .replace(/</g, '&lt;')
    #|      .replace(/>/g, '&gt;')
    #|      .replace(/"/g, '&quot;');
    #|  }
    #|  function indexSubtree(node) {
    #|    if (!node) return;
    #|    if (node.nodeType === 1 && node.attrs && node.attrs.id) {
    #|      byId[node.attrs.id] = node;
    #|    }
    #|    if (node.childNodes) {
    #|      for (let i = 0; i < node.childNodes.length; i++) {
    #|        indexSubtree(node.childNodes[i]);
    #|      }
    #|    }
    #|  }
    #|  function unindexSubtree(node) {
    #|    if (!node) return;
    #|    if (node.nodeType === 1 && node.attrs && node.attrs.id && byId[node.attrs.id] === node) {
    #|      delete byId[node.attrs.id];
    #|    }
    #|    if (node.childNodes) {
    #|      for (let i = 0; i < node.childNodes.length; i++) {
    #|        unindexSubtree(node.childNodes[i]);
    #|      }
    #|    }
    #|  }
    #|  class EmoonEvent {
    #|    constructor(type, init) {
    #|      const o = init || {};
    #|      this.type = String(type);
    #|      this.bubbles = Boolean(o.bubbles);
    #|      this.cancelable = Boolean(o.cancelable);
    #|      this.defaultPrevented = false;
    #|      this.target = null;
    #|      this.currentTarget = null;
    #|      this.eventPhase = 0;
    #|      this.timeStamp = Date.now();
    #|      this._stopped = false;
    #|      this._stoppedImmediate = false;
    #|    }
    #|    preventDefault() {
    #|      if (this.cancelable) this.defaultPrevented = true;
    #|    }
    #|    stopPropagation() { this._stopped = true; }
    #|    stopImmediatePropagation() {
    #|      this._stopped = true;
    #|      this._stoppedImmediate = true;
    #|    }
    #|    initEvent(type, bubbles, cancelable) {
    #|      this.type = String(type);
    #|      this.bubbles = Boolean(bubbles);
    #|      this.cancelable = Boolean(cancelable);
    #|    }
    #|    initCustomEvent(type, bubbles, cancelable, detail) {
    #|      this.initEvent(type, bubbles, cancelable);
    #|      this.detail = detail !== undefined ? detail : null;
    #|    }
    #|  }
    #|  class EmoonCustomEvent extends EmoonEvent {
    #|    constructor(type, init) {
    #|      super(type, init);
    #|      this.detail = init && 'detail' in init ? init.detail : null;
    #|    }
    #|  }
    #|  class EmoonMouseEvent extends EmoonEvent {
    #|    constructor(type, init) {
    #|      super(type, init);
    #|      const o = init || {};
    #|      this.button = typeof o.button === 'number' ? o.button : 0;
    #|      this.clientX = typeof o.clientX === 'number' ? o.clientX : 0;
    #|      this.clientY = typeof o.clientY === 'number' ? o.clientY : 0;
    #|    }
    #|  }
    #|  class EmoonKeyboardEvent extends EmoonEvent {
    #|    constructor(type, init) {
    #|      super(type, init);
    #|      const o = init || {};
    #|      this.key = o.key ? String(o.key) : '';
    #|      this.code = o.code ? String(o.code) : '';
    #|    }
    #|  }
    #|  class EmoonInputEvent extends EmoonEvent {
    #|    constructor(type, init) {
    #|      super(type, init);
    #|      this.data = init && init.data != null ? String(init.data) : null;
    #|    }
    #|  }
    #|  function parseCapture(opts) {
    #|    if (typeof opts === 'boolean') return opts;
    #|    return Boolean(opts && opts.capture);
    #|  }
    #|  function parseOnce(opts) {
    #|    return Boolean(opts && typeof opts === 'object' && opts.once);
    #|  }
    #|  class EmoonNode {
    #|    constructor(nodeType, nodeName) {
    #|      this.nodeType = nodeType;
    #|      this.nodeName = nodeName;
    #|      this.parentNode = null;
    #|      this.childNodes = [];
    #|      this._listeners = Object.create(null);
    #|    }
    #|    get ownerDocument() { return globalThis.document; }
    #|    get parentElement() {
    #|      return this.parentNode && this.parentNode.nodeType === 1 ? this.parentNode : null;
    #|    }
    #|    get firstChild() { return this.childNodes.length > 0 ? this.childNodes[0] : null; }
    #|    get lastChild() { return this.childNodes.length > 0 ? this.childNodes[this.childNodes.length - 1] : null; }
    #|    get nextSibling() {
    #|      if (!this.parentNode) return null;
    #|      const list = this.parentNode.childNodes;
    #|      const i = list.indexOf(this);
    #|      return i >= 0 && i + 1 < list.length ? list[i + 1] : null;
    #|    }
    #|    get previousSibling() {
    #|      if (!this.parentNode) return null;
    #|      const list = this.parentNode.childNodes;
    #|      const i = list.indexOf(this);
    #|      return i > 0 ? list[i - 1] : null;
    #|    }
    #|    contains(other) {
    #|      let cur = other;
    #|      while (cur) {
    #|        if (cur === this) return true;
    #|        cur = cur.parentNode;
    #|      }
    #|      return false;
    #|    }
    #|    appendChild(child) {
    #|      return this.insertBefore(child, null);
    #|    }
    #|    insertBefore(newNode, refNode) {
    #|      if (!newNode) return newNode;
    #|      if (newNode.nodeType === 11) {
    #|        const fragKids = newNode.childNodes.slice();
    #|        for (let i = 0; i < fragKids.length; i++) {
    #|          this.insertBefore(fragKids[i], refNode);
    #|        }
    #|        return newNode;
    #|      }
    #|      if (newNode.parentNode) {
    #|        newNode.parentNode.removeChild(newNode);
    #|      }
    #|      newNode.parentNode = this;
    #|      if (refNode == null) {
    #|        this.childNodes.push(newNode);
    #|      } else {
    #|        const idx = this.childNodes.indexOf(refNode);
    #|        if (idx === -1) this.childNodes.push(newNode);
    #|        else this.childNodes.splice(idx, 0, newNode);
    #|      }
    #|      indexSubtree(newNode);
    #|      globalThis.__emoon_dirty = true;
    #|      return newNode;
    #|    }
    #|    removeChild(child) {
    #|      const idx = this.childNodes.indexOf(child);
    #|      if (idx !== -1) {
    #|        this.childNodes.splice(idx, 1);
    #|        child.parentNode = null;
    #|        unindexSubtree(child);
    #|        globalThis.__emoon_dirty = true;
    #|      }
    #|      return child;
    #|    }
    #|    replaceChild(newChild, oldChild) {
    #|      this.insertBefore(newChild, oldChild);
    #|      this.removeChild(oldChild);
    #|      return oldChild;
    #|    }
    #|    remove() {
    #|      if (this.parentNode) this.parentNode.removeChild(this);
    #|    }
    #|    addEventListener(type, fn, opts) {
    #|      if (typeof fn !== 'function') return;
    #|      const t = String(type);
    #|      const capture = parseCapture(opts);
    #|      const once = parseOnce(opts);
    #|      if (!this._listeners[t]) this._listeners[t] = [];
    #|      const list = this._listeners[t];
    #|      for (let i = 0; i < list.length; i++) {
    #|        if (list[i].fn === fn && list[i].capture === capture) return;
    #|      }
    #|      list.push({ fn, capture, once });
    #|    }
    #|    removeEventListener(type, fn, opts) {
    #|      const t = String(type);
    #|      const list = this._listeners[t];
    #|      if (!list) return;
    #|      const capture = parseCapture(opts);
    #|      for (let i = 0; i < list.length; i++) {
    #|        if (list[i].fn === fn && list[i].capture === capture) {
    #|          list.splice(i, 1);
    #|          return;
    #|        }
    #|      }
    #|    }
    #|    _invokeListeners(event, capturePhase) {
    #|      const list = this._listeners[event.type];
    #|      if (list && list.length > 0) {
    #|        const snap = list.slice();
    #|        for (let i = 0; i < snap.length; i++) {
    #|          const entry = snap[i];
    #|          if (entry.capture !== capturePhase) continue;
    #|          if (entry.once) this.removeEventListener(event.type, entry.fn, entry.capture);
    #|          entry.fn.call(this, event);
    #|          if (event._stoppedImmediate) return;
    #|        }
    #|      }
    #|      if (!capturePhase && event.type === 'click' && typeof this._onclick === 'function') {
    #|        this._onclick.call(this, event);
    #|      }
    #|    }
    #|    dispatchEvent(event) {
    #|      if (!event || !event.type) return true;
    #|      event.target = this;
    #|      const path = [];
    #|      let cur = this;
    #|      while (cur) {
    #|        path.push(cur);
    #|        cur = cur.parentNode;
    #|      }
    #|      if (globalThis.document && path[path.length - 1] !== globalThis.document) {
    #|        path.push(globalThis.document);
    #|      }
    #|      if (globalThis.window && path[path.length - 1] !== globalThis.window) {
    #|        path.push(globalThis.window);
    #|      }
    #|      // Capture phase (outermost -> parent of target)
    #|      event.eventPhase = 1;
    #|      for (let i = path.length - 1; i >= 1; i--) {
    #|        if (event._stopped) break;
    #|        event.currentTarget = path[i];
    #|        if (typeof path[i]._invokeListeners === 'function') {
    #|          path[i]._invokeListeners(event, true);
    #|        }
    #|      }
    #|      // Target phase
    #|      if (!event._stopped) {
    #|        event.eventPhase = 2;
    #|        event.currentTarget = this;
    #|        this._invokeListeners(event, true);
    #|        if (!event._stoppedImmediate) this._invokeListeners(event, false);
    #|      }
    #|      // Bubble phase
    #|      if (event.bubbles && !event._stopped) {
    #|        event.eventPhase = 3;
    #|        for (let i = 1; i < path.length; i++) {
    #|          if (event._stopped) break;
    #|          event.currentTarget = path[i];
    #|          if (typeof path[i]._invokeListeners === 'function') {
    #|            path[i]._invokeListeners(event, false);
    #|          }
    #|        }
    #|      }
    #|      event.currentTarget = null;
    #|      return !event.defaultPrevented;
    #|    }
    #|  }
    #|  class EmoonTextNode extends EmoonNode {
    #|    constructor(text) {
    #|      super(3, '#text');
    #|      this._data = String(text == null ? '' : text);
    #|    }
    #|    get data() { return this._data; }
    #|    set data(v) { this._data = String(v == null ? '' : v); globalThis.__emoon_dirty = true; }
    #|    get nodeValue() { return this._data; }
    #|    set nodeValue(v) { this.data = v; }
    #|    get textContent() { return this._data; }
    #|    set textContent(v) { this.data = v; }
    #|    cloneNode() { return new EmoonTextNode(this._data); }
    #|    _serialize() { return escapeHtml(this._data); }
    #|  }
    #|  class EmoonCommentNode extends EmoonNode {
    #|    constructor(text) {
    #|      super(8, '#comment');
    #|      this._data = String(text == null ? '' : text);
    #|    }
    #|    get data() { return this._data; }
    #|    set data(v) { this._data = String(v == null ? '' : v); }
    #|    get nodeValue() { return this._data; }
    #|    set nodeValue(v) { this.data = v; }
    #|    cloneNode() { return new EmoonCommentNode(this._data); }
    #|    _serialize() { return ''; }
    #|  }
    #|  class EmoonDocumentFragment extends EmoonNode {
    #|    constructor() {
    #|      super(11, '#document-fragment');
    #|    }
    #|    get children() {
    #|      return this.childNodes.filter(n => n.nodeType === 1);
    #|    }
    #|    cloneNode(deep) {
    #|      const f = new EmoonDocumentFragment();
    #|      if (deep) {
    #|        for (const c of this.childNodes) f.appendChild(c.cloneNode(true));
    #|      }
    #|      return f;
    #|    }
    #|  }
    #|  class EmoonClassList {
    #|    constructor(el) { this._el = el; }
    #|    _tokens() {
    #|      const raw = this._el.attrs['class'] || '';
    #|      return raw.split(/\s+/).filter(Boolean);
    #|    }
    #|    _save(list) {
    #|      if (list.length === 0) delete this._el.attrs['class'];
    #|      else this._el.attrs['class'] = list.join(' ');
    #|      globalThis.__emoon_dirty = true;
    #|    }
    #|    contains(cls) { return this._tokens().indexOf(String(cls)) !== -1; }
    #|    add(...classes) {
    #|      const list = this._tokens();
    #|      for (const c of classes) {
    #|        const s = String(c);
    #|        if (s && list.indexOf(s) === -1) list.push(s);
    #|      }
    #|      this._save(list);
    #|    }
    #|    remove(...classes) {
    #|      const rm = new Set(classes.map(String));
    #|      this._save(this._tokens().filter(t => !rm.has(t)));
    #|    }
    #|    toggle(cls, force) {
    #|      const s = String(cls);
    #|      if (force === true) { this.add(s); return true; }
    #|      if (force === false) { this.remove(s); return false; }
    #|      if (this.contains(s)) { this.remove(s); return false; }
    #|      this.add(s); return true;
    #|    }
    #|  }
    #|  class EmoonElement extends EmoonNode {
    #|    constructor(tag, attrs, text) {
    #|      const lower = String(tag).toLowerCase();
    #|      super(1, lower.toUpperCase());
    #|      this._tag = lower;
    #|      this.tagName = lower.toUpperCase();
    #|      this.attrs = Object.assign(Object.create(null), attrs || {});
    #|      this._onclick = null;
    #|      this.style = Object.create(null);
    #|      Object.defineProperty(this.style, 'setProperty', {
    #|        enumerable: false,
    #|        value: (k, v) => {
    #|          this.style[String(k)] = String(v);
    #|          globalThis.__emoon_dirty = true;
    #|        },
    #|      });
    #|      Object.defineProperty(this.style, 'removeProperty', {
    #|        enumerable: false,
    #|        value: (k) => {
    #|          const prev = this.style[String(k)] || '';
    #|          delete this.style[String(k)];
    #|          globalThis.__emoon_dirty = true;
    #|          return prev;
    #|        },
    #|      });
    #|      Object.defineProperty(this.style, 'getPropertyValue', {
    #|        enumerable: false,
    #|        value: (k) => this.style[String(k)] || '',
    #|      });
    #|      this.classList = new EmoonClassList(this);
    #|      if (text) {
    #|        this.childNodes.push(new EmoonTextNode(text));
    #|        this.childNodes[0].parentNode = this;
    #|      }
    #|      if (this.attrs.id) byId[this.attrs.id] = this;
    #|    }
    #|    get children() {
    #|      return this.childNodes.filter(n => n.nodeType === 1);
    #|    }
    #|    get id() { return this.attrs.id || ''; }
    #|    set id(v) {
    #|      if (this.attrs.id && byId[this.attrs.id] === this) delete byId[this.attrs.id];
    #|      this.attrs.id = String(v);
    #|      if (this.attrs.id) byId[this.attrs.id] = this;
    #|      globalThis.__emoon_dirty = true;
    #|    }
    #|    get className() { return this.attrs['class'] || ''; }
    #|    set className(v) {
    #|      const s = String(v || '');
    #|      if (s) this.attrs['class'] = s;
    #|      else delete this.attrs['class'];
    #|      globalThis.__emoon_dirty = true;
    #|    }
    #|    get htmlFor() { return this.attrs['for'] || ''; }
    #|    set htmlFor(v) { this.attrs['for'] = String(v); globalThis.__emoon_dirty = true; }
    #|    get dir() { return this.attrs.dir || ''; }
    #|    set dir(v) { this.attrs.dir = String(v); globalThis.__emoon_dirty = true; }
    #|    get title() { return this.attrs.title || ''; }
    #|    set title(v) { this.attrs.title = String(v); globalThis.__emoon_dirty = true; }
    #|    get href() { return this.attrs.href || ''; }
    #|    set href(v) { this.attrs.href = String(v); globalThis.__emoon_dirty = true; }
    #|    get src() { return this.attrs.src || ''; }
    #|    set src(v) { this.attrs.src = String(v); globalThis.__emoon_dirty = true; }
    #|    get type() { return this.attrs.type || ''; }
    #|    set type(v) { this.attrs.type = String(v); globalThis.__emoon_dirty = true; }
    #|    get placeholder() { return this.attrs.placeholder || ''; }
    #|    set placeholder(v) { this.attrs.placeholder = String(v); globalThis.__emoon_dirty = true; }
    #|    get disabled() { return 'disabled' in this.attrs; }
    #|    set disabled(v) {
    #|      if (v) this.attrs.disabled = '';
    #|      else delete this.attrs.disabled;
    #|      globalThis.__emoon_dirty = true;
    #|    }
    #|    get checked() { return 'checked' in this.attrs; }
    #|    set checked(v) {
    #|      if (v) this.attrs.checked = '';
    #|      else delete this.attrs.checked;
    #|      globalThis.__emoon_dirty = true;
    #|    }
    #|    get dataset() {
    #|      const ds = Object.create(null);
    #|      for (const k of Object.keys(this.attrs)) {
    #|        if (k.startsWith('data-')) {
    #|          const camel = k.slice(5).replace(/-([a-z])/g, (_, c) => c.toUpperCase());
    #|          ds[camel] = this.attrs[k];
    #|        }
    #|      }
    #|      return ds;
    #|    }
    #|    get value() {
    #|      if (this._tag === 'progress') {
    #|        return 'value' in this.attrs ? Number(this.attrs.value) : 0;
    #|      }
    #|      return 'value' in this.attrs ? String(this.attrs.value) : '';
    #|    }
    #|    set value(v) {
    #|      this.attrs.value = String(v);
    #|      globalThis.__emoon_dirty = true;
    #|    }
    #|    get max() {
    #|      return 'max' in this.attrs ? Number(this.attrs.max) : 100;
    #|    }
    #|    set max(v) {
    #|      this.attrs.max = String(v);
    #|      globalThis.__emoon_dirty = true;
    #|    }
    #|    get onclick() { return this._onclick; }
    #|    set onclick(fn) {
    #|      this._onclick = typeof fn === 'function' ? fn : null;
    #|    }
    #|    get textContent() {
    #|      let out = '';
    #|      for (let i = 0; i < this.childNodes.length; i++) {
    #|        const ch = this.childNodes[i];
    #|        if (ch.nodeType === 3) out += ch._data;
    #|        else if (ch.nodeType === 1) out += ch.textContent;
    #|      }
    #|      return out;
    #|    }
    #|    set textContent(v) {
    #|      for (const ch of this.childNodes) { ch.parentNode = null; unindexSubtree(ch); }
    #|      this.childNodes = [];
    #|      const s = String(v == null ? '' : v);
    #|      if (s.length > 0) {
    #|        const tn = new EmoonTextNode(s);
    #|        tn.parentNode = this;
    #|        this.childNodes.push(tn);
    #|      }
    #|      globalThis.__emoon_dirty = true;
    #|    }
    #|    get innerHTML() {
    #|      let out = '';
    #|      for (let i = 0; i < this.childNodes.length; i++) {
    #|        out += this.childNodes[i]._serialize();
    #|      }
    #|      return out;
    #|    }
    #|    set innerHTML(v) {
    #|      for (const ch of this.childNodes) { ch.parentNode = null; unindexSubtree(ch); }
    #|      this.childNodes = [];
    #|      parseHtmlInto(this, String(v == null ? '' : v));
    #|      globalThis.__emoon_dirty = true;
    #|    }
    #|    setAttribute(k, v) {
    #|      const key = String(k);
    #|      this.attrs[key] = String(v);
    #|      if (key === 'id') byId[String(v)] = this;
    #|      globalThis.__emoon_dirty = true;
    #|    }
    #|    getAttribute(k) {
    #|      const key = String(k);
    #|      return key in this.attrs ? this.attrs[key] : null;
    #|    }
    #|    removeAttribute(k) {
    #|      const key = String(k);
    #|      if (key === 'id' && this.attrs.id && byId[this.attrs.id] === this) {
    #|        delete byId[this.attrs.id];
    #|      }
    #|      delete this.attrs[key];
    #|      globalThis.__emoon_dirty = true;
    #|    }
    #|    hasAttribute(k) {
    #|      return String(k) in this.attrs;
    #|    }
    #|    getAttributeNames() {
    #|      return Object.keys(this.attrs);
    #|    }
    #|    get attributes() {
    #|      const list = [];
    #|      const keys = Object.keys(this.attrs);
    #|      for (let i = 0; i < keys.length; i++) {
    #|        const k = keys[i];
    #|        const attrObj = { name: k, value: this.attrs[k], specified: true, expando: false };
    #|        list.push(attrObj);
    #|        list[k] = attrObj;
    #|      }
    #|      list.getNamedItem = (n) => list[String(n)] || null;
    #|      return list;
    #|    }
    #|    focus() { globalThis.document.activeElement = this; }
    #|    blur() { if (globalThis.document.activeElement === this) globalThis.document.activeElement = body; }
    #|    click() {
    #|      return this.dispatchEvent(new EmoonMouseEvent('click', { bubbles: true, cancelable: true }));
    #|    }
    #|    get options() {
    #|      return this.querySelectorAll('option');
    #|    }
    #|    get selected() { return 'selected' in this.attrs; }
    #|    set selected(v) {
    #|      if (v) this.attrs.selected = '';
    #|      else delete this.attrs.selected;
    #|      globalThis.__emoon_dirty = true;
    #|    }
    #|    getRootNode() { return globalThis.document; }
    #|    getAnimations() { return []; }
    #|    scrollIntoView() {}
    #|    compareDocumentPosition() { return 0; }
    #|    setPointerCapture() {}
    #|    releasePointerCapture() {}
    #|    hasPointerCapture() { return false; }
    #|    getBoundingClientRect() {
    #|      return { top: 0, left: 0, right: 0, bottom: 0, width: 0, height: 0, x: 0, y: 0 };
    #|    }
    #|    getTotalLength() {
    #|      if (this._tag === 'circle') {
    #|        const r = parseFloat(this.attrs.r || '0');
    #|        return isNaN(r) ? 0 : 2 * Math.PI * r;
    #|      }
    #|      return 0;
    #|    }
    #|    cloneNode(deep) {
    #|      const el = new EmoonElement(this._tag, this.attrs, '');
    #|      Object.assign(el.style, this.style);
    #|      if (deep) {
    #|        for (const ch of this.childNodes) el.appendChild(ch.cloneNode(true));
    #|      }
    #|      return el;
    #|    }
    #|    _matchesSimple(sel) {
    #|      const s = sel.trim();
    #|      if (!s) return false;
    #|      if (s.startsWith('#')) return this.id === s.slice(1);
    #|      if (s.startsWith('.')) return this.classList.contains(s.slice(1));
    #|      if (s.startsWith('[') && s.endsWith(']')) {
    #|        const inner = s.slice(1, -1);
    #|        const eq = inner.indexOf('=');
    #|        if (eq === -1) return inner in this.attrs;
    #|        const k = inner.slice(0, eq).trim();
    #|        const v = inner.slice(eq + 1).trim().replace(/^['"]|['"]$/g, '');
    #|        return this.attrs[k] === v;
    #|      }
    #|      return this._tag === s.toLowerCase();
    #|    }
    #|    matches(sel) { return this._matchesSimple(sel); }
    #|    closest(sel) {
    #|      let cur = this;
    #|      while (cur && cur.nodeType === 1) {
    #|        if (cur._matchesSimple(sel)) return cur;
    #|        cur = cur.parentNode;
    #|      }
    #|      return null;
    #|    }
    #|    _collectAll(out) {
    #|      for (let i = 0; i < this.childNodes.length; i++) {
    #|        const ch = this.childNodes[i];
    #|        if (ch.nodeType === 1) {
    #|          out.push(ch);
    #|          ch._collectAll(out);
    #|        }
    #|      }
    #|    }
    #|    querySelectorAll(sel) { return querySelectorAllFrom(this, sel); }
    #|    querySelector(sel) {
    #|      const list = querySelectorAllFrom(this, sel);
    #|      return list.length > 0 ? list[0] : null;
    #|    }
    #|    getElementsByTagName(tag) {
    #|      const t = String(tag || '*').toLowerCase();
    #|      const all = [];
    #|      this._collectAll(all);
    #|      if (t === '*') return all;
    #|      return all.filter(el => el._tag === t);
    #|    }
    #|    getElementsByClassName(cls) {
    #|      const names = String(cls || '').trim().split(/\s+/).filter(Boolean);
    #|      if (names.length === 0) return [];
    #|      const all = [];
    #|      this._collectAll(all);
    #|      return all.filter(el => {
    #|        const c = (el.attrs.class || '').split(/\s+/);
    #|        return names.every(n => c.includes(n));
    #|      });
    #|    }
    #|    _serialize() {
    #|      let styleStr = this.attrs.style || '';
    #|      const dynKeys = Object.keys(this.style);
    #|      if (dynKeys.length > 0) {
    #|        let extra = '';
    #|        for (let i = 0; i < dynKeys.length; i++) {
    #|          const k = dynKeys[i];
    #|          const cssKey = k.replace(/[A-Z]/g, m => '-' + m.toLowerCase());
    #|          if (i > 0) extra += ';';
    #|          extra += cssKey + ':' + this.style[k];
    #|        }
    #|        styleStr = styleStr ? (styleStr + ';' + extra) : extra;
    #|      }
    #|      let attrStr = '';
    #|      const attrKeys = Object.keys(this.attrs);
    #|      for (let i = 0; i < attrKeys.length; i++) {
    #|        const k = attrKeys[i];
    #|        if (k === 'style') continue;
    #|        attrStr += ' ' + k + '="' + escapeHtml(this.attrs[k]) + '"';
    #|      }
    #|      if (styleStr) {
    #|        attrStr += ' style="' + escapeHtml(styleStr) + '"';
    #|      }
    #|      let inner = '';
    #|      for (let i = 0; i < this.childNodes.length; i++) {
    #|        inner += this.childNodes[i]._serialize();
    #|      }
    #|      return '<' + this._tag + attrStr + '>' + inner + '</' + this._tag + '>';
    #|    }
    #|  }
    #|  const htmlEl = new EmoonElement('html', {}, '');
    #|  const headEl = new EmoonElement('head', {}, '');
    #|  const body = new EmoonElement('body', { style: 'margin:0;' }, '');
    #|  htmlEl.appendChild(headEl);
    #|  htmlEl.appendChild(body);
    #|  const VOID_TAGS = new Set(['img', 'br', 'hr', 'input', 'meta', 'link', 'source']);
    #|  function isWs(ch) {
    #|    return ch === ' ' || ch === '\t' || ch === '\n' || ch === '\r';
    #|  }
    #|  function parseAttrs(raw) {
    #|    const attrs = Object.create(null);
    #|    let i = 0;
    #|    const n = raw.length;
    #|    while (i < n) {
    #|      while (i < n && (isWs(raw[i]) || raw[i] === '/')) i++;
    #|      if (i >= n) break;
    #|      let kStart = i;
    #|      while (i < n && !isWs(raw[i]) && raw[i] !== '=' && raw[i] !== '/') i++;
    #|      const key = raw.slice(kStart, i);
    #|      if (!key) { i++; continue; }
    #|      while (i < n && isWs(raw[i])) i++;
    #|      let val = '';
    #|      if (i < n && raw[i] === '=') {
    #|        i++;
    #|        while (i < n && isWs(raw[i])) i++;
    #|        if (i < n && (raw[i] === '"' || raw[i] === "'")) {
    #|          const q = raw[i++];
    #|          let vStart = i;
    #|          while (i < n && raw[i] !== q) i++;
    #|          val = raw.slice(vStart, i);
    #|          if (i < n) i++;
    #|        } else {
    #|          let vStart = i;
    #|          while (i < n && !isWs(raw[i]) && raw[i] !== '>') i++;
    #|          val = raw.slice(vStart, i);
    #|        }
    #|      }
    #|      attrs[key] = val;
    #|    }
    #|    return attrs;
    #|  }
    #|  function parseHtmlInto(root, html) {
    #|    const stack = [root];
    #|    let i = 0;
    #|    const n = html.length;
    #|    while (i < n) {
    #|      if (html[i] === '<') {
    #|        if (html.slice(i, i + 4) === '<!--') {
    #|          const endC = html.indexOf('-->', i + 4);
    #|          i = endC === -1 ? n : endC + 3;
    #|          continue;
    #|        }
    #|        const gt = html.indexOf('>', i + 1);
    #|        if (gt === -1) break;
    #|        const inside = html.slice(i + 1, gt).trim();
    #|        i = gt + 1;
    #|        if (!inside) continue;
    #|        if (inside[0] === '/') {
    #|          const closeTag = inside.slice(1).trim().toLowerCase();
    #|          for (let k = stack.length - 1; k >= 1; k--) {
    #|            if (stack[k]._tag === closeTag) {
    #|              stack.length = k;
    #|              break;
    #|            }
    #|          }
    #|        } else {
    #|          let selfClose = false;
    #|          let bodyPart = inside;
    #|          if (bodyPart.endsWith('/')) {
    #|            selfClose = true;
    #|            bodyPart = bodyPart.slice(0, -1).trim();
    #|          }
    #|          let sp = 0;
    #|          while (sp < bodyPart.length && !isWs(bodyPart[sp])) sp++;
    #|          const tag = bodyPart.slice(0, sp).toLowerCase();
    #|          const attrRaw = bodyPart.slice(sp);
    #|          const attrs = parseAttrs(attrRaw);
    #|          if (VOID_TAGS.has(tag)) selfClose = true;
    #|          const el = new EmoonElement(tag, attrs, '');
    #|          stack[stack.length - 1].appendChild(el);
    #|          if (!selfClose) stack.push(el);
    #|        }
    #|      } else {
    #|        const nextLt = html.indexOf('<', i);
    #|        const rawText = nextLt === -1 ? html.slice(i) : html.slice(i, nextLt);
    #|        i = nextLt === -1 ? n : nextLt;
    #|        if (rawText.trim()) {
    #|          const norm = rawText.replace(/\s+/g, ' ');
    #|          const top = stack[stack.length - 1];
    #|          const txt = top.childNodes.length === 0 ? norm.trimStart() : norm;
    #|          top.appendChild(new EmoonTextNode(txt));
    #|        }
    #|      }
    #|    }
    #|  }
    #|  function loadBodyHtml(html) {
    #|    for (const ch of body.childNodes) { ch.parentNode = null; unindexSubtree(ch); }
    #|    body.childNodes = [];
    #|    parseHtmlInto(body, html);
    #|    globalThis.__emoon_dirty = true;
    #|  }
    #|  function querySelectorAllFrom(root, sel) {
    #|    const s = String(sel || '').trim();
    #|    if (!s) return [];
    #|    if (root === body && s.startsWith('#') && !/\s/.test(s)) {
    #|      const hit = byId[s.slice(1)];
    #|      return hit ? [hit] : [];
    #|    }
    #|    const all = [];
    #|    root._collectAll(all);
    #|    if (s.includes('>')) {
    #|      const parts = s.split('>').map(p => p.trim());
    #|      if (parts.length === 2 && parts[1] === ':last-child') {
    #|        const out = [];
    #|        for (const el of all) {
    #|          const kids = el.children;
    #|          if (el._matchesSimple(parts[0]) && kids.length > 0) {
    #|            out.push(kids[kids.length - 1]);
    #|          }
    #|        }
    #|        return out;
    #|      }
    #|    }
    #|    const parts = s.split(/\s+/).filter(Boolean);
    #|    if (parts.length === 1) return all.filter(el => el._matchesSimple(parts[0]));
    #|    if (parts.length === 2) {
    #|      const out = [];
    #|      for (const el of all) {
    #|        if (!el._matchesSimple(parts[1])) continue;
    #|        let p = el.parentNode;
    #|        while (p && p.nodeType === 1) {
    #|          if (p._matchesSimple(parts[0])) { out.push(el); break; }
    #|          p = p.parentNode;
    #|        }
    #|      }
    #|      return out;
    #|    }
    #|    return [];
    #|  }
    #|  class EmoonDocument extends EmoonNode {
    #|    constructor() {
    #|      super(9, '#document');
    #|      this.documentElement = htmlEl;
    #|      this.head = headEl;
    #|      this.body = body;
    #|      this.activeElement = body;
    #|      this.readyState = 'complete';
    #|      this.title = '';
    #|    }
    #|    get defaultView() { return globalThis.window; }
    #|    createElement(tag) { return new EmoonElement(tag, {}, ''); }
    #|    createElementNS(_ns, tag) { return new EmoonElement(tag, {}, ''); }
    #|    createTextNode(text) { return new EmoonTextNode(text); }
    #|    createComment(text) { return new EmoonCommentNode(text); }
    #|    createDocumentFragment() { return new EmoonDocumentFragment(); }
    #|    createEvent(type) { return new EmoonEvent(type || 'Event', { bubbles: true, cancelable: true }); }
    #|    getElementById(id) { return byId[String(id)] || null; }
    #|    querySelector(sel) {
    #|      const list = querySelectorAllFrom(body, sel);
    #|      return list.length > 0 ? list[0] : null;
    #|    }
    #|    querySelectorAll(sel) { return querySelectorAllFrom(body, sel); }
    #|    getElementsByTagName(tag) { return htmlEl.getElementsByTagName(tag); }
    #|    getElementsByClassName(cls) { return htmlEl.getElementsByClassName(cls); }
    #|    getElementsByName(name) {
    #|      const n = String(name || '');
    #|      const all = [];
    #|      htmlEl._collectAll(all);
    #|      return all.filter(el => (el.attrs.name || '') === n);
    #|    }
    #|    get implementation() {
    #|      return {
    #|        createHTMLDocument: () => this,
    #|      };
    #|    }
    #|  }
    #|  const doc = new EmoonDocument();
    #|  htmlEl.parentNode = doc;
    #|  globalThis.document = doc;
    #|  globalThis.window = globalThis;
    #|  const _winNode = new EmoonNode(0, '#window');
    #|  globalThis.addEventListener = (t, fn, o) => _winNode.addEventListener(t, fn, o);
    #|  globalThis.removeEventListener = (t, fn, o) => _winNode.removeEventListener(t, fn, o);
    #|  globalThis.dispatchEvent = (ev) => _winNode.dispatchEvent(ev);
    #|  globalThis._invokeListeners = (ev, cap) => _winNode._invokeListeners(ev, cap);
    #|  globalThis.location = { search: '', href: 'emoon://app/', origin: 'emoon://app', pathname: '/', hash: '' };
    #|  globalThis.history = {
    #|    length: 1,
    #|    state: null,
    #|    pushState(state, _title, url) { this.state = state; this.length += 1; if (url != null) globalThis.location.pathname = String(url); },
    #|    replaceState(state, _title, url) { this.state = state; if (url != null) globalThis.location.pathname = String(url); },
    #|    back() {},
    #|    forward() {},
    #|    go() {},
    #|  };
    #|  globalThis.innerWidth = 640;
    #|  globalThis.innerHeight = 480;
    #|  globalThis.devicePixelRatio = 1;
    #|  class EmoonURLSearchParams {
    #|    constructor(init) {
    #|      this._map = Object.create(null);
    #|      const raw = String(init || '').replace(/^\?/, '');
    #|      if (raw) {
    #|        for (const pair of raw.split('&')) {
    #|          if (!pair) continue;
    #|          const eq = pair.indexOf('=');
    #|          if (eq === -1) this._map[decodeURIComponent(pair)] = '';
    #|          else this._map[decodeURIComponent(pair.slice(0, eq))] = decodeURIComponent(pair.slice(eq + 1));
    #|        }
    #|      }
    #|    }
    #|    get(k) { return k in this._map ? this._map[k] : null; }
    #|    set(k, v) { this._map[String(k)] = String(v); }
    #|    has(k) { return String(k) in this._map; }
    #|    delete(k) { delete this._map[String(k)]; }
    #|    toString() {
    #|      return Object.keys(this._map).map(k => encodeURIComponent(k) + '=' + encodeURIComponent(this._map[k])).join('&');
    #|    }
    #|  }
    #|  class EmoonURL {
    #|    constructor(raw, base) {
    #|      let s = String(raw);
    #|      if (base && !/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(s)) {
    #|        const b = String(base).replace(/\/[^/]*$/, '/');
    #|        s = s.startsWith('/') ? (b.match(/^[a-zA-Z]+:\/\/[^/]+/)?.[0] || '') + s : b + s;
    #|      }
    #|      const m = s.match(/^([a-zA-Z][a-zA-Z0-9+.-]*:)\/\/([^/?#]*)([^?#]*)(\?[^#]*)?(#.*)?$/);
    #|      this.protocol = m ? m[1] : 'https:';
    #|      this.host = m ? m[2] : '';
    #|      const hp = this.host.split(':');
    #|      this.hostname = hp[0] || '';
    #|      this.port = hp[1] || '';
    #|      this.pathname = (m && m[3]) ? m[3] : '/';
    #|      this.search = (m && m[4]) ? m[4] : '';
    #|      this.hash = (m && m[5]) ? m[5] : '';
    #|      this.origin = this.protocol + '//' + this.host;
    #|      this.searchParams = new EmoonURLSearchParams(this.search);
    #|      this.href = s;
    #|    }
    #|    toString() { return this.href; }
    #|  }
    #|  class EmoonHeaders {
    #|    constructor(init) {
    #|      this._map = Object.create(null);
    #|      if (init && typeof init === 'object') {
    #|        for (const k of Object.keys(init)) this._map[k.toLowerCase()] = String(init[k]);
    #|      }
    #|    }
    #|    get(k) { const lk = String(k).toLowerCase(); return lk in this._map ? this._map[lk] : null; }
    #|    set(k, v) { this._map[String(k).toLowerCase()] = String(v); }
    #|    has(k) { return String(k).toLowerCase() in this._map; }
    #|    delete(k) { delete this._map[String(k).toLowerCase()]; }
    #|  }
    #|  class EmoonResponse {
    #|    constructor(bodyText, init) {
    #|      const o = init || {};
    #|      this._body = bodyText == null ? '' : (typeof bodyText === 'string' ? bodyText : JSON.stringify(bodyText));
    #|      this.status = typeof o.status === 'number' ? o.status : 200;
    #|      this.statusText = o.statusText || (this.status >= 200 && this.status < 300 ? 'OK' : 'Error');
    #|      this.ok = this.status >= 200 && this.status < 300;
    #|      this.headers = new EmoonHeaders(o.headers);
    #|      this.url = o.url || '';
    #|    }
    #|    text() { return Promise.resolve(this._body); }
    #|    json() { return Promise.resolve(this._body ? JSON.parse(this._body) : null); }
    #|    clone() { return new EmoonResponse(this._body, { status: this.status, statusText: this.statusText, url: this.url }); }
    #|  }
    #|  function createStorage() {
    #|    const data = Object.create(null);
    #|    return {
    #|      get length() { return Object.keys(data).length; },
    #|      key(i) { const ks = Object.keys(data); return i >= 0 && i < ks.length ? ks[i] : null; },
    #|      getItem(k) { const s = String(k); return s in data ? data[s] : null; },
    #|      setItem(k, v) { data[String(k)] = String(v); },
    #|      removeItem(k) { delete data[String(k)]; },
    #|      clear() { for (const k of Object.keys(data)) delete data[k]; },
    #|    };
    #|  }
    #|  globalThis.URLSearchParams = EmoonURLSearchParams;
    #|  globalThis.URL = EmoonURL;
    #|  globalThis.Headers = EmoonHeaders;
    #|  globalThis.Response = EmoonResponse;
    #|  globalThis.__emoon_fetch_handler = null;
    #|  globalThis.fetch = function(input, init) {
    #|    const url = typeof input === 'string' ? input : (input && input.url ? input.url : String(input));
    #|    const opts = init || {};
    #|    if (typeof globalThis.__emoon_fetch_handler === 'function') {
    #|      try {
    #|        const res = globalThis.__emoon_fetch_handler(url, opts);
    #|        return Promise.resolve(res instanceof EmoonResponse ? res : new EmoonResponse(res, { url }));
    #|      } catch (e) {
    #|        return Promise.reject(e);
    #|      }
    #|    }
    #|    if (typeof globalThis.__emoon_host_fetch === 'function') {
    #|      try {
    #|        const method = opts.method ? String(opts.method).toUpperCase() : 'GET';
    #|        const body = opts.body != null ? String(opts.body) : '';
    #|        const hostRes = globalThis.__emoon_host_fetch(url, method, body);
    #|        if (hostRes && typeof hostRes === 'object') {
    #|          const ct = hostRes.contentType || 'application/json';
    #|          return Promise.resolve(new EmoonResponse(hostRes.body || '', {
    #|            status: typeof hostRes.status === 'number' ? hostRes.status : 200,
    #|            headers: { 'content-type': ct },
    #|            url,
    #|          }));
    #|        }
    #|      } catch (e) {
    #|        return Promise.reject(e);
    #|      }
    #|    }
    #|    return Promise.resolve(new EmoonResponse('', { status: 404, statusText: 'Not Found', url }));
    #|  };
    #|  globalThis.localStorage = createStorage();
    #|  globalThis.sessionStorage = createStorage();
    #|  EmoonNode.ELEMENT_NODE = 1;
    #|  EmoonNode.TEXT_NODE = 3;
    #|  EmoonNode.COMMENT_NODE = 8;
    #|  EmoonNode.DOCUMENT_NODE = 9;
    #|  EmoonNode.DOCUMENT_FRAGMENT_NODE = 11;
    #|  class EmoonHTMLIFrameElement extends EmoonElement {}
    #|  class EmoonHTMLInputElement extends EmoonElement {}
    #|  class EmoonHTMLTextAreaElement extends EmoonElement {}
    #|  class EmoonHTMLSelectElement extends EmoonElement {}
    #|  class EmoonHTMLButtonElement extends EmoonElement {}
    #|  class EmoonHTMLFormElement extends EmoonElement {}
    #|  class EmoonHTMLAnchorElement extends EmoonElement {}
    #|  class EmoonSVGElement extends EmoonElement {}
    #|  class EmoonShadowRoot extends EmoonDocumentFragment {}
    #|  class EmoonWindow {}
    #|  class EmoonKeyframeEffect {}
    #|  class EmoonAnimation {}
    #|  class EmoonDOMException extends Error { constructor(m, n) { super(m); this.name = n || 'DOMException'; } }
    #|  class EmoonAbortSignal { constructor() { this.aborted = false; this.reason = undefined; } addEventListener() {} removeEventListener() {} }
    #|  class EmoonAbortController { constructor() { this.signal = new EmoonAbortSignal(); } abort(r) { this.signal.aborted = true; this.signal.reason = r; } }
    #|  globalThis.EventTarget = EmoonNode;
    #|  globalThis.Node = EmoonNode;
    #|  globalThis.CharacterData = EmoonTextNode;
    #|  globalThis.Document = EmoonDocument;
    #|  globalThis.HTMLDocument = EmoonDocument;
    #|  globalThis.Window = EmoonWindow;
    #|  globalThis.ShadowRoot = EmoonShadowRoot;
    #|  globalThis.Element = EmoonElement;
    #|  globalThis.HTMLElement = EmoonElement;
    #|  globalThis.SVGElement = EmoonSVGElement;
    #|  globalThis.HTMLIFrameElement = EmoonHTMLIFrameElement;
    #|  globalThis.HTMLInputElement = EmoonHTMLInputElement;
    #|  globalThis.HTMLTextAreaElement = EmoonHTMLTextAreaElement;
    #|  globalThis.HTMLSelectElement = EmoonHTMLSelectElement;
    #|  globalThis.HTMLButtonElement = EmoonHTMLButtonElement;
    #|  globalThis.HTMLFormElement = EmoonHTMLFormElement;
    #|  globalThis.HTMLAnchorElement = EmoonHTMLAnchorElement;
    #|  globalThis.HTMLDivElement = EmoonElement;
    #|  globalThis.HTMLSpanElement = EmoonElement;
    #|  globalThis.HTMLImageElement = EmoonElement;
    #|  globalThis.HTMLProgressElement = EmoonElement;
    #|  globalThis.Text = EmoonTextNode;
    #|  globalThis.Comment = EmoonCommentNode;
    #|  globalThis.DocumentFragment = EmoonDocumentFragment;
    #|  globalThis.Event = EmoonEvent;
    #|  globalThis.UIEvent = EmoonEvent;
    #|  globalThis.FocusEvent = EmoonEvent;
    #|  globalThis.PointerEvent = EmoonMouseEvent;
    #|  globalThis.CustomEvent = EmoonCustomEvent;
    #|  globalThis.MouseEvent = EmoonMouseEvent;
    #|  globalThis.KeyboardEvent = EmoonKeyboardEvent;
    #|  globalThis.InputEvent = EmoonInputEvent;
    #|  globalThis.KeyframeEffect = EmoonKeyframeEffect;
    #|  globalThis.Animation = EmoonAnimation;
    #|  globalThis.DOMException = EmoonDOMException;
    #|  globalThis.AbortSignal = EmoonAbortSignal;
    #|  globalThis.AbortController = EmoonAbortController;
    #|  globalThis.IntersectionObserver = class IntersectionObserver { constructor(cb) { this._cb = cb; } observe() {} unobserve() {} disconnect() {} };
    #|  globalThis.CSSStyleSheet = class CSSStyleSheet { constructor() { this.cssRules = []; } replaceSync() {} };
    #|  globalThis.MessageChannel = class MessageChannel {
    #|    constructor() {
    #|      const self = this;
    #|      this.port1 = { onmessage: null, postMessage(data) { Promise.resolve().then(() => { if (self.port2.onmessage) self.port2.onmessage({ data }); }); } };
    #|      this.port2 = { onmessage: null, postMessage(data) { Promise.resolve().then(() => { if (self.port1.onmessage) self.port1.onmessage({ data }); }); } };
    #|    }
    #|  };
    #|  if (typeof globalThis.queueMicrotask !== 'function') {
    #|    globalThis.queueMicrotask = (fn) => Promise.resolve().then(fn);
    #|  }
    #|  const _nowFn = () => (typeof globalThis.__emoon_now_ms === 'function' ? globalThis.__emoon_now_ms() : Date.now());
    #|  const _startMs = _nowFn();
    #|  if (typeof globalThis.performance === 'undefined') {
    #|    globalThis.performance = { now: () => _nowFn() - _startMs };
    #|  }
    #|  globalThis.requestAnimationFrame = (cb) => setTimeout(() => cb(globalThis.performance.now()), 16);
    #|  globalThis.cancelAnimationFrame = (id) => clearTimeout(id);
    #|  globalThis.matchMedia = (q) => ({ matches: String(q).includes('dark'), media: String(q), addEventListener() {}, removeEventListener() {}, addListener() {}, removeListener() {} });
    #|  globalThis.MutationObserver = class MutationObserver { constructor(cb) { this._cb = cb; } observe() {} disconnect() {} takeRecords() { return []; } };
    #|  globalThis.ResizeObserver = class ResizeObserver { constructor(cb) { this._cb = cb; } observe() {} unobserve() {} disconnect() {} };
    #|  globalThis.getComputedStyle = (el) => (el && el.style) ? el.style : Object.create(null);
    #|  globalThis.navigator = { userAgent: 'emoon/0.1', platform: 'Linux', language: 'en-US', clipboard: { writeText: () => Promise.resolve() } };
    #|  globalThis.Audio = class Audio { constructor() {} play() { return Promise.resolve(); } pause() {} };
    #|  globalThis.Notification = class Notification { constructor() {} static requestPermission() { return Promise.resolve('granted'); } };
    #|  if (typeof globalThis.crypto === 'undefined') {
    #|    let _pUuid = 1;
    #|    globalThis.crypto = {
    #|      randomUUID: () => '10000000-0000-4000-8000-' + (_pUuid++).toString(16).padStart(12, '0'),
    #|    };
    #|  }
    #|  if (typeof globalThis.console === 'undefined') {
    #|    globalThis.console = { log() {}, warn() {}, error() {}, info() {}, debug() {} };
    #|  }
    #|  globalThis.__electronLog = { info() {}, warn() {}, error() {}, debug() {} };
    #|  globalThis.__emoon_load_body_html = loadBodyHtml;
    #|  globalThis.__emoon_serialize_html = function() {
    #|    return '<!doctype html><html>' + body._serialize() + '</html>';
    #|  };
    #|  globalThis.__emoon_dispatch_click = function(id) {
    #|    const el = byId[String(id)] || null;
    #|    if (!el) return false;
    #|    const ev = new EmoonMouseEvent('click', { bubbles: true, cancelable: true });
    #|    el.dispatchEvent(ev);
    #|    return true;
    #|  };
    #|  globalThis.__emoon_dispatch_input = function(id, value) {
    #|    const el = byId[String(id)] || null;
    #|    if (!el) return false;
    #|    el.value = String(value);
    #|    el.dispatchEvent(new EmoonInputEvent('input', { bubbles: true, data: String(value) }));
    #|    el.dispatchEvent(new EmoonEvent('change', { bubbles: true }));
    #|    return true;
    #|  };
    #|  globalThis.__emoon_dispatch_submit = function(id) {
    #|    const el = byId[String(id)] || null;
    #|    if (!el) return false;
    #|    el.dispatchEvent(new EmoonEvent('submit', { bubbles: true, cancelable: true }));
    #|    return true;
    #|  };
    #|})();
  js
}
