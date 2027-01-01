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
    #|  let hovered = new Set();
    #|  let domRevision = 0;
    #|  let revision = 0, published = -1, scratchRevision = -1;
    #|  let scratchTargets = null;
    #|  function discardScratch() {
    #|    scratchRevision = -1;
    #|    scratchTargets = null;
    #|  }
    #|  const markHostDirty = g.__emoonMarkDirty;
    #|  g.__emoonMarkDirty = () => {
    #|    revision++;
    #|    discardScratch();
    #|    if (typeof markHostDirty === 'function') markHostDirty();
    #|  };
    #|  g.__emoonNeedsLayout = () => revision !== published || needsInitialSize();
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
    #|    preventDefault() { if (this.cancelable && !this._passive) this.defaultPrevented = true; }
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
    #|      this.relatedTarget = init.relatedTarget ?? null;
    #|      this.buttons = typeof init.buttons === 'number' ? init.buttons : 0;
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
    #|      this.keyCode = Number(init.keyCode ?? 0);
    #|      this.which = Number(init.which ?? this.keyCode);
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
    #|  class SubmitEvent extends Event {
    #|    constructor(type, init = {}) {
    #|      super(type, init);
    #|      this.submitter = init.submitter ?? null;
    #|    }
    #|  }
    #|  class PointerEvent extends MouseEvent {
    #|    constructor(type, init = {}) {
    #|      super(type, init);
    #|      this.pointerId = typeof init.pointerId === 'number' ? init.pointerId : 1;
    #|      this.pointerType = init.pointerType ?? 'mouse';
    #|      this.isPrimary = init.isPrimary !== false;
    #|    }
    #|  }
    #|  class WheelEvent extends MouseEvent {
    #|    constructor(type, init = {}) {
    #|      super(type, init);
    #|      this.deltaX = Number(init.deltaX) || 0;
    #|      this.deltaY = Number(init.deltaY) || 0;
    #|      this.deltaZ = Number(init.deltaZ) || 0;
    #|      this.deltaMode = Number(init.deltaMode) || 0;
    #|    }
    #|  }
    #|  class ClipboardEvent extends Event {
    #|    constructor(type, init = {}) {
    #|      super(type, init);
    #|      this.clipboardData = init.clipboardData ?? null;
    #|    }
    #|  }
    #|  class DragEvent extends MouseEvent {
    #|    constructor(type, init = {}) {
    #|      super(type, init);
    #|      this.dataTransfer = init.dataTransfer ?? null;
    #|    }
    #|  }
    #|  class MessageEvent extends Event {
    #|    constructor(type, init = {}) {
    #|      super(type, init);
    #|      this.data = init.data !== undefined ? init.data : null;
    #|      this.origin = init.origin != null ? String(init.origin) : '';
    #|      this.lastEventId = init.lastEventId != null ? String(init.lastEventId) : '';
    #|      this.source = init.source ?? null;
    #|      this.ports = Array.isArray(init.ports) ? init.ports.slice() : [];
    #|    }
    #|  }
    #|  class ErrorEvent extends Event {
    #|    constructor(type, init = {}) {
    #|      super(type, init);
    #|      this.message = init.message != null ? String(init.message) : '';
    #|      this.filename = init.filename != null ? String(init.filename) : '';
    #|      this.lineno = Number(init.lineno) || 0;
    #|      this.colno = Number(init.colno) || 0;
    #|      this.error = init.error !== undefined ? init.error : null;
    #|    }
    #|  }
    #|  class PromiseRejectionEvent extends Event {
    #|    constructor(type, init = {}) {
    #|      super(type, init);
    #|      this.promise = init.promise ?? null;
    #|      this.reason = init.reason;
    #|    }
    #|  }
    #|  class StorageEvent extends Event {
    #|    constructor(type, init = {}) {
    #|      super(type, init);
    #|      this.key = init.key ?? null;
    #|      this.oldValue = init.oldValue ?? null;
    #|      this.newValue = init.newValue ?? null;
    #|      this.url = init.url != null ? String(init.url) : '';
    #|      this.storageArea = init.storageArea ?? null;
    #|    }
    #|  }
    #|  class DOMRect {
    #|    constructor(x = 0, y = 0, width = 0, height = 0) {
    #|      this.x = Number(x) || 0;
    #|      this.y = Number(y) || 0;
    #|      this.width = Number(width) || 0;
    #|      this.height = Number(height) || 0;
    #|    }
    #|    get top() { return Math.min(this.y, this.y + this.height); }
    #|    get bottom() { return Math.max(this.y, this.y + this.height); }
    #|    get left() { return Math.min(this.x, this.x + this.width); }
    #|    get right() { return Math.max(this.x, this.x + this.width); }
    #|  }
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
    #|        ev._passive = l.passive;
    #|        try {
    #|          if (typeof l.fn === 'function') l.fn.call(node, ev);
    #|          else l.fn.handleEvent?.(ev);
    #|        } finally { ev._passive = false; }
    #|        if (ev._stoppedImmediate) return;
    #|      }
    #|    }
    #|    if (!capturePhase && ev.type === 'click' && typeof node._onclick === 'function' && !ev._stoppedImmediate) {
    #|      node._onclick.call(node, ev);
    #|    }
    #|    if (!capturePhase && !ev._stoppedImmediate && (ev.type === 'wheel' || ev.type === 'scroll' ||
    #|        /^(?:pointer|mouse)(?:over|out|enter|leave|move|down|up)$/.test(ev.type))) {
    #|      const handler = node['on' + ev.type];
    #|      if (typeof handler === 'function' && handler.call(node, ev) === false) ev.preventDefault();
    #|    }
    #|  }
    #|  // Only native compatibility mouse events have this boundary. Script
    #|  // dispatch and pointer events use the complete propagation path.
    #|  const mouseBoundaries = new WeakMap();
    #|  class EventTarget {
    #|    constructor() { this._listeners = new Map(); }
    #|    addEventListener(type, fn, opts) {
    #|      if (fn == null || (typeof fn !== 'function' && typeof fn !== 'object')) return;
    #|      // Window exposes the same methods as globals. A detached call uses
    #|      // Window, while an explicit EventTarget receiver keeps its own list.
    #|      const target = this ?? g;
    #|      const capture = parseCapture(opts);
    #|      const once = parseOnce(opts);
    #|      const requested = opts?.passive;
    #|      // Chromium makes document-level wheel listeners passive by default.
    #|      // Explicit false, including a capturing listener, allows cancellation.
    #|      const passive = requested === undefined
    #|        ? (type === 'wheel' || type === 'mousewheel' || type === 'touchstart' || type === 'touchmove') &&
    #|          (target === g || target === document || target === document.documentElement || target === document.body)
    #|        : Boolean(requested);
    #|      if (!target._listeners.has(type)) target._listeners.set(type, []);
    #|      const list = target._listeners.get(type);
    #|      if (list.some(l => l.fn === fn && l.capture === capture)) return;
    #|      list.push({ fn, capture, once, passive });
    #|    }
    #|    removeEventListener(type, fn, opts) {
    #|      const list = (this ?? g)._listeners.get(type);
    #|      if (!list) return;
    #|      const capture = parseCapture(opts);
    #|      const idx = list.findIndex(l => l.fn === fn && l.capture === capture);
    #|      if (idx >= 0) { list[idx].removed = true; list.splice(idx, 1); }
    #|    }
    #|    dispatchEvent(ev) {
    #|      if (this == null) return EventTarget.prototype.dispatchEvent.call(g, ev);
    #|      if (!ev || !ev.type) return true;
    #|      ev.target = this;
    #|      const path = [];
    #|      let cur = this;
    #|      const boundary = mouseBoundaries.get(ev);
    #|      if (boundary) mouseBoundaries.delete(ev);
    #|      while (cur && cur !== boundary) { path.push(cur); cur = cur.parentNode; }
    #|      // Only a real document parent connects an event to Window.
    #|      // Detached subtrees and standalone EventTargets end at their own root.
    #|      if (!boundary && path[path.length - 1] === document) path.push(g);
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
    #|      if (!boundary && ev.type === 'click' && !ev.defaultPrevented && this instanceof Element) {
    #|        focusFromClick(this);
    #|        if (ev instanceof MouseEvent && ev.button === 0) {
    #|          for (let p = this; p; p = p.parentElement) {
    #|            if (p instanceof HTMLButtonElement || p instanceof HTMLInputElement) {
    #|              if (p.type === 'submit' && !elementIsDisabled(p))
    #|                p.form?.requestSubmit(p);
    #|              break;
    #|            }
    #|          }
    #|        }
    #|      }
    #|      return !ev.defaultPrevented;
    #|    }
    #|  }
    #|
    #|  let nextUid = 1;
    #|  const importedOwners = new WeakMap();
    #|  // A detached subtree may bring a sheet into the document, or take one
    #|  // away. Count nested styles so ordinary edits never scan all descendants.
    #|  const nestedStyles = new WeakMap();
    #|  function adjustStyles(node, delta) {
    #|    if (!delta) return false;
    #|    for (let p = node; p; p = p.parentNode) {
    #|      const count = (nestedStyles.get(p) || 0) + delta;
    #|      if (count) nestedStyles.set(p, count);
    #|      else nestedStyles.delete(p);
    #|    }
    #|    return true;
    #|  }
    #|  const isSheetNode = el => el?.localName === 'style' || el?.localName === 'link';
    #|  function moveStyles(parent, child, direction) {
    #|    const count = (nestedStyles.get(child) || 0) + (isSheetNode(child) ? 1 : 0);
    #|    return adjustStyles(parent, count * direction);
    #|  }
    #|  function clearChildren(node) {
    #|    for (const c of node.childNodes) c.parentNode = null;
    #|    node.childNodes = [];
    #|    return adjustStyles(node, -(nestedStyles.get(node) || 0));
    #|  }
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
    #|    hasChildNodes() { return this.childNodes.length > 0; }
    #|    normalize() {}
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
    #|      markDirty(this, moveStyles(this, child, 1));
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
    #|      markDirty(this, moveStyles(this, child, 1));
    #|      return child;
    #|    }
    #|    removeChild(child) {
    #|      const i = this.childNodes.indexOf(child);
    #|      if (i >= 0) { this.childNodes.splice(i, 1); child.parentNode = null; }
    #|      markDirty(this, i >= 0 && moveStyles(this, child, -1));
    #|      return child;
    #|    }
    #|    get textContent() {
    #|      if (this.nodeType === 3) return this.data;
    #|      return this.childNodes.map(c => c.textContent).join('');
    #|    }
    #|    set textContent(v) {
    #|      if (this.nodeType === 3) { this.nodeValue = v; return; }
    #|      const removedStyle = clearChildren(this);
    #|      if (v !== '' && v != null) this.appendChild(new Text(String(v)));
    #|      markDirty(this, removedStyle);
    #|    }
    #|  }
    #|  Node.ELEMENT_NODE = 1;
    #|  Node.TEXT_NODE = 3;
    #|  Node.COMMENT_NODE = 8;
    #|  Node.DOCUMENT_NODE = 9;
    #|  Node.DOCUMENT_FRAGMENT_NODE = 11;
    #|  class Text extends Node {
    #|    #data;
    #|    constructor(data = '') { super(3, '#text'); this.#data = String(data); }
    #|    get data() { return this.#data; }
    #|    set data(v) {
    #|      const value = v === null ? '' : String(v);
    #|      if (this.#data === value) return;
    #|      this.#data = value;
    #|      // Direct character edits can change both line wrapping and the
    #|      // scroll range, including in a copy measured before its first frame.
    #|      markDirty(this);
    #|    }
    #|    get length() { return this.#data.length; }
    #|    get nodeValue() { return this.data; }
    #|    set nodeValue(v) { this.data = v ?? ''; }
    #|    cloneNode() { return new Text(this.data); }
    #|  }
    #|  class Comment extends Node {
    #|    constructor(data) { super(8, '#comment'); this.data = String(data); }
    #|    cloneNode() { return new Comment(this.data); }
    #|  }
    #|  class DocumentFragment extends Node {
    #|    constructor() { super(11, '#document-fragment'); }
    #|    get children() { return this.childNodes.filter(c => c.nodeType === 1); }
    #|    get childElementCount() { return this.children.length; }
    #|    get firstElementChild() { return this.children[0] || null; }
    #|    get lastElementChild() { return this.children[this.children.length - 1] || null; }
    #|    getElementById(id) {
    #|      const walk = (n) => {
    #|        if (n.nodeType === 1 && n.id === id) return n;
    #|        for (const c of n.childNodes) { const r = walk(c); if (r) return r; }
    #|        return null;
    #|      };
    #|      return walk(this);
    #|    }
    #|    querySelector(sel) { return Element.prototype.querySelector.call(this, sel); }
    #|    querySelectorAll(sel) { return Element.prototype.querySelectorAll.call(this, sel); }
    #|    getElementsByTagName(tag) { return Element.prototype.getElementsByTagName.call(this, tag); }
    #|    getElementsByTagNameNS(ns, tag) { return Element.prototype.getElementsByTagNameNS.call(this, ns, tag); }
    #|    getElementsByClassName(cls) { return Element.prototype.getElementsByClassName.call(this, cls); }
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
    #|        map.set(key, String(v)); markDirty(el); },
    #|      getPropertyValue(k) { return map.get(toKebab(k)) || ''; },
    #|      removeProperty(k) { const key = toKebab(k); const prev = map.get(key) || ''; important.delete(key); map.delete(key); markDirty(el); return prev; },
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
    #|        markDirty(el);
    #|      },
    #|    };
    #|    return new Proxy(target, {
    #|      get(t, prop) { return prop in t ? t[prop] : (map.get(toKebab(prop)) || ''); },
    #|      set(t, prop, val) {
    #|        if (prop === 'cssText') { t.cssText = val; return true; }
    #|        important.delete(toKebab(prop));
    #|        if (val === '' || val == null) map.delete(toKebab(prop));
    #|        else map.set(toKebab(prop), String(val));
    #|        markDirty(el);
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
    #|  // Keep DOM identity independent of ids, classes, probe aliases and sibling order.
    #|  const scrollRequests = new Set();
    #|  let pageMoved = false;
    #|  // Read the padding box of ordinary elements, including those no
    #|  // ResizeObserver watches. A committed query must not run layout.
    #|  function temporaryBox(el) {
    #|    // A clone or its original can be measured before the next live
    #|    // layout. An observed parent may drop an attribute to expand it.
    #|    if (cloned.has(el) || cloneSources.has(el)) return true;
    #|    if (el._layoutRect) for (let p = el; p; p = p.parentElement) {
    #|      if (p._needsMeasure) return true;
    #|    }
    #|    return false;
    #|  }
    #|  function nativeBox(el, temporary, pending = false) {
    #|    // The normal path reads a committed box by DOM identity. Neither
    #|    // synchronous path should advance the live layout or observers.
    #|    if (typeof syncRect !== 'function') return null;
    #|    if (!temporary && !pending && !pendingBox(el) && layoutTargets.uids?.get(el._uid) === el) {
    #|      const result = syncRect(JSON.stringify({uid: el._uid}));
    #|      return result ? JSON.parse(result) : null;
    #|    }
    #|    // HTML/body have no typed UID layout entry. Keep the legacy fallback.
    #|    if (el === document.documentElement || el === document.body) return null;
    #|    return scratchBox(el, temporary, el._uid);
    #|  }
    #|  // Visibility overrides belong to the queried node alone. Reuse the
    #|  // complete numeric answer across adjacent getters, never the forced
    #|  // layout tree for a different node or a normal measurement.
    #|  let privateBox = null;
    #|  function scratchBox(el, temporary, uid) {
    #|    if (temporary && privateBox && privateBox.uid === uid && privateBox.revision === revision)
    #|      return privateBox.values;
    #|    // Newly connected nodes can be synchronously measured before their
    #|    // first committed frame. Reuse an unmodified scratch tree by UID,
    #|    // never an author ID or a clone-specific forced-visibility snapshot.
    #|    if (!temporary && scratchRevision === revision) {
    #|      const result = syncRect(JSON.stringify({cachedUid:uid, scratchRevision:revision}));
    #|      if (result) return JSON.parse(result);
    #|    }
    #|    discardScratch();
    #|    const targets = new Map();
    #|    const request = layoutSnapshot(el, temporary, targets);
    #|    if (!temporary && request.queryUid != null) request.scratchRevision = revision;
    #|    const result = syncRect(JSON.stringify(request));
    #|    if (result && request.scratchRevision != null) {
    #|      scratchRevision = revision;
    #|      scratchTargets = targets;
    #|    }
    #|    const values = result ? JSON.parse(result) : null;
    #|    // Older hosts return a rectangle or a partial geometry record.
    #|    // Do not retain those answers as complete scroll measurements.
    #|    if (temporary && request.queryUid === uid && Array.isArray(values) && values.length === 14)
    #|      privateBox = {uid, revision, values};
    #|    return values;
    #|  }
    #|  // Use the same placed boxes as wheel events. A pending mutation needs a
    #|  // private snapshot and its own UID map, without publishing a frame or
    #|  // acknowledging pending scroll requests, measurements or observers.
    #|  function elementsAt(doc, x, y, all) {
    #|    x = +x;
    #|    y = +y;
    #|    if (!Number.isFinite(x) || !Number.isFinite(y)) throw new TypeError('Expected finite coordinates');
    #|    if (doc !== document || !doc.documentElement || typeof syncRect !== 'function') return [];
    #|    if (x <= -0.5 || y <= -0.5 || x >= g.innerWidth - 0.5 || y >= g.innerHeight - 0.5) return [];
    #|    const point = {hitPoint: [x, y], all};
    #|    let uids, answer;
    #|    if (revision === published && !viewportPending && layoutTargets.uids) {
    #|      uids = layoutTargets.uids;
    #|      answer = syncRect(JSON.stringify(point));
    #|    } else if (scratchRevision === revision && scratchTargets) {
    #|      uids = scratchTargets;
    #|      answer = syncRect(JSON.stringify({...point, scratchRevision: revision}));
    #|    }
    #|    if (!answer) {
    #|      discardScratch();
    #|      uids = new Map();
    #|      const request = layoutSnapshot(doc.documentElement, false, uids);
    #|      answer = syncRect(JSON.stringify({...request, ...point, scratchRevision: revision}));
    #|      if (!answer) return [];
    #|      scratchRevision = revision;
    #|      scratchTargets = uids;
    #|    }
    #|    const result = [];
    #|    for (const uid of JSON.parse(answer)) {
    #|      const el = uid === -1 ? doc.documentElement : uid === -2 ? doc.body : uids.get(uid);
    #|      if (el?.isConnected) result.push(el);
    #|    }
    #|    return result;
    #|  }
    #|  function clientMetric(el, index) {
    #|    if (!el.isConnected) return 0;
    #|    // The root measures the viewport. Its previous scroll port can
    #|    // still carry a valid offset while its dimensions are out of date.
    #|    if (el === document.documentElement && index >= 6) {
    #|      if (syncRect?.viewport && (!el._port || viewportPending || published !== revision)) {
    #|        const size = scratchBox(el, false, -1)?.[index - 2];
    #|        if (Number.isFinite(size)) return Math.round(size);
    #|      }
    #|      if (!el._port || viewportPending)
    #|        return Math.round(index === 6 ? g.innerWidth : g.innerHeight);
    #|      return index === 6 ? el._port.clientWidth : el._port.clientHeight;
    #|    }
    #|    const temporary = temporaryBox(el);
    #|    const values = nativeBox(el, temporary);
    #|    if (values?.[index] != null) return Math.round(values[index]);
    #|    if (index === 6 && el._port) return el._port.clientWidth;
    #|    if (index === 7 && el._port) return el._port.clientHeight;
    #|    if (index === 6) return Math.round(el._clientWidth ?? values?.[2] ?? el.offsetWidth);
    #|    if (index === 7) return Math.round(el._clientHeight ?? values?.[3] ?? el.offsetHeight);
    #|    return 0;
    #|  }
    #|  // Writing an offset moves descendants before the scroll event. Only
    #|  // rectangles on that path need a newer layout than the committed frame.
    #|  function pendingAncestor(el) {
    #|    if (!scrollRequests.size) return false;
    #|    for (let p = el.parentElement; p; p = p.parentElement) {
    #|      if (scrollRequests.has(p)) return true;
    #|    }
    #|    return false;
    #|  }
    #|  // A private layout can shorten the range before an event is delivered.
    #|  // Retain the resulting position, not the original out-of-range request:
    #|  // later growth in the same JS task must not move the port a second time.
    #|  function syncScroll(el) {
    #|    if (typeof syncRect !== 'function') return null;
    #|    const page = el === document.documentElement;
    #|    const values = page ? scratchBox(el, false, -1) : nativeBox(el, temporaryBox(el), true);
    #|    if (!values) return null;
    #|    const [width, height, x, y] = page ? values
    #|      : [values[10] ?? values[6], values[11] ?? values[7], values[12], values[13]];
    #|    if (Number.isFinite(x) && Number.isFinite(y)) {
    #|      if (el._scrollLeft !== x || el._scrollTop !== y) {
    #|        el._scrollLeft = x;
    #|        el._scrollTop = y;
    #|        scrollRequests.add(el);
    #|      }
    #|      el._scrollRevision = revision;
    #|    }
    #|    return [width, height];
    #|  }
    #|  function scrollOffset(el, key) {
    #|    if (!el.isConnected) return 0;
    #|    if (el[key] && published !== revision && el._scrollRevision !== revision) syncScroll(el);
    #|    return el[key];
    #|  }
    #|  function scrollSize(el, horizontal) {
    #|    if (!el.isConnected) return 0;
    #|    const page = el === document.documentElement;
    #|    const fresh = page ? !el._port || viewportPending : temporaryBox(el) || pendingBox(el) ||
    #|      layoutTargets.uids?.get(el._uid) !== el;
    #|    if (fresh || scrollRequests.has(el) || (el._port && published !== revision)) {
    #|      const size = syncScroll(el)?.[horizontal ? 0 : 1];
    #|      if (size != null) return Math.round(size);
    #|    }
    #|    return horizontal ? el._port?.width ?? el.clientWidth : el._port?.height ?? el.clientHeight;
    #|  }
    #|  // Blink uses a finite float for each coordinate. Normalize deltas
    #|  // before adding the current offset; round only the destination.
    #|  function scrollNumber(value) {
    #|    const n = Math.fround(+value);
    #|    return Number.isFinite(n) ? n : 0;
    #|  }
    #|  function requestScroll(el, x, y) {
    #|    if (!el.isConnected) return;
    #|    const page = el === document.documentElement;
    #|    if (page && viewportPending && (el._scrollLeft || el._scrollTop) && el._scrollRevision !== revision)
    #|      syncScroll(el);
    #|    const priorX = el._scrollLeft, priorY = el._scrollTop;
    #|    // Native layout resolves the origin on both axes, including
    #|    // inherited direction, reversed flex flow and wrap-reverse.
    #|    const px = value => {
    #|      const n = Math.round(Math.fround(value));
    #|      return syncRect?.viewport ? n : Math.max(0, n);
    #|    };
    #|    const left = x === undefined ? el._scrollLeft : px(x);
    #|    const top = y === undefined ? el._scrollTop : px(y);
    #|    if (el._scrollLeft === left && el._scrollTop === top) return;
    #|    el._scrollLeft = left;
    #|    el._scrollTop = top;
    #|    scrollRequests.add(el);
    #|    markDirty();
    #|    // Resolve both axes together, even when there is no immediate getter.
    #|    if (left || top) syncScroll(el);
    #|    // Retain real movement across coalesced writes, including a trip
    #|    // back to the same offset. Overshooting a stationary edge is inert.
    #|    if (page && (priorX !== el._scrollLeft || priorY !== el._scrollTop)) pageMoved = true;
    #|  }
    #|  function scrollBehavior(value) {
    #|    const behavior = value === undefined ? 'auto' : String(value);
    #|    if (behavior !== 'auto' && behavior !== 'instant' && behavior !== 'smooth')
    #|      throw new TypeError('Invalid scroll behavior');
    #|    return behavior;
    #|  }
    #|  // The two-number overload converts both values, including explicit
    #|  // undefined. In a dictionary a missing member preserves that axis.
    #|  // Convert in Web IDL order before touching layout or moving a port.
    #|  async function moveScroll(el, args, relative) {
    #|    let left, top;
    #|    if (args.length >= 2) {
    #|      left = scrollNumber(args[0]);
    #|      top = scrollNumber(args[1]);
    #|    } else if (args[0] != null) {
    #|      const options = args[0];
    #|      if (typeof options !== 'object' && typeof options !== 'function')
    #|        throw new TypeError('Expected scroll options or two coordinates');
    #|      scrollBehavior(options.behavior);
    #|      const x = options.left;
    #|      if (x !== undefined) left = scrollNumber(x);
    #|      const y = options.top;
    #|      if (y !== undefined) top = scrollNumber(y);
    #|    }
    #|    if (relative) {
    #|      if (left !== undefined) left += el.scrollLeft;
    #|      if (top !== undefined) top += el.scrollTop;
    #|    }
    #|    // The host applies scrolls synchronously, without an animation.
    #|    if (left !== undefined || top !== undefined) requestScroll(el, left, top);
    #|    return {interrupted: false};
    #|  }
    #|  function scrollAlignment(value, fallback) {
    #|    const align = value === undefined ? fallback : String(value);
    #|    if (align !== 'start' && align !== 'center' && align !== 'end' && align !== 'nearest')
    #|      throw new TypeError('Invalid scroll alignment');
    #|    return align;
    #|  }
    #|  async function revealElement(el, value) {
    #|    let block = 'start', inline = 'nearest', container = 'all';
    #|    if (value != null && (typeof value === 'object' || typeof value === 'function')) {
    #|      scrollBehavior(value.behavior);
    #|      block = scrollAlignment(value.block, 'start');
    #|      const scope = value.container;
    #|      if (scope !== undefined) container = String(scope);
    #|      if (container !== 'all' && container !== 'nearest') throw new TypeError('Invalid scroll container');
    #|      inline = scrollAlignment(value.inline, 'nearest');
    #|    } else if (value != null && !value) {
    #|      block = 'end';
    #|    }
    #|    const done = {interrupted:false};
    #|    if (!el.isConnected || typeof syncRect !== 'function') return done;
    #|    // A single private pass computes all ancestor positions from the
    #|    // same snapshot. It must not force a hidden clone into layout.
    #|    const query = layoutSnapshot(el, false);
    #|    if (query.queryUid == null) return done;
    #|    query.reveal = {block, inline, container};
    #|    discardScratch();
    #|    const result = syncRect(JSON.stringify(query));
    #|    if (!result) return done;
    #|    const offsets = JSON.parse(result);
    #|    if (!Array.isArray(offsets) || !offsets.length) return done;
    #|    const ancestors = new Map();
    #|    if (el === document.documentElement) ancestors.set(-1, el);
    #|    for (let p = el.parentElement; p; p = p.parentElement)
    #|      ancestors.set(p === document.documentElement ? -1 : p._uid, p);
    #|    let moved = false;
    #|    for (const row of offsets) {
    #|      if (!Array.isArray(row) || row.length !== 3) continue;
    #|      const [uid,x,y] = row;
    #|      const port = ancestors.get(uid);
    #|      if (!port || !Number.isFinite(x) || !Number.isFinite(y)) continue;
    #|      if (port._scrollLeft === x && port._scrollTop === y) continue;
    #|      port._scrollLeft = x;
    #|      port._scrollTop = y;
    #|      scrollRequests.add(port);
    #|      if (uid === -1) pageMoved = true;
    #|      moved = true;
    #|    }
    #|    // Leave _port untouched until the live frame has committed. That
    #|    // frame compares the final coordinates and delivers scroll once.
    #|    if (moved) markDirty();
    #|    return done;
    #|  }
    #|  // Compile the selector once per query. Match from the subject up the
    #|  // tree: ".a .b" may match any descendant, while ".a > .b" may not.
    #|  function selectorTest(selector) {
    #|    const text = String(selector).trim();
    #|    if (text === '*') return () => true;
    #|    let i = 0;
    #|    function invalid() { throw new DOMException('Invalid or unsupported selector', 'SyntaxError'); }
    #|    function read(re) {
    #|      re.lastIndex = i;
    #|      const m = re.exec(text);
    #|      if (m) i = re.lastIndex;
    #|      return m;
    #|    }
    #|    const whitespace = () => !!read(/\s+/y);
    #|    function unescape(s) {
    #|      return s.replace(/\\([a-f0-9]{1,6}\s?|.)/gi, (_, part) => {
    #|        if (!/^[a-f0-9]/i.test(part)) return part;
    #|        const n = parseInt(part, 16);
    #|        return String.fromCodePoint(n && n <= 0x10ffff && !(n >= 0xd800 && n <= 0xdfff) ? n : 0xfffd);
    #|      });
    #|    }
    #|    function ident() {
    #|      const m = read(/(?:[\w\u0080-\uffff-]|\\(?:[a-f0-9]{1,6}\s?|.))+/iy);
    #|      return m ? unescape(m[0]) : invalid();
    #|    }
    #|    function attribute() {
    #|      const m = read(/\[\s*([\w:-]+)\s*(?:([~*|^$]?=)\s*(?:"((?:\\.|[^"\\])*)"|'((?:\\.|[^'\\])*)'|([\w-]+))\s*([is])?\s*)?\]/iy);
    #|      if (!m) invalid();
    #|      const [, name, op] = m;
    #|      const fold = v => m[6]?.toLowerCase() === 'i' ? v.toLowerCase() : v;
    #|      const value = fold(unescape(m[3] ?? m[4] ?? m[5] ?? ''));
    #|      return el => {
    #|        const a = el.getAttribute(name);
    #|        if (a == null) return false;
    #|        const v = fold(a);
    #|        if (!op) return true;
    #|        if (op === '=') return v === value;
    #|        if (op === '|=') return v === value || v.startsWith(value + '-');
    #|        if (!value) return false;
    #|        if (op === '~=') return v.split(/\s+/).includes(value);
    #|        if (op === '^=') return v.startsWith(value);
    #|        if (op === '$=') return v.endsWith(value);
    #|        return v.includes(value);
    #|      };
    #|    }
    #|    function pseudo(depth) {
    #|      const name = ident().toLowerCase();
    #|      if (['not','is','where'].includes(name)) {
    #|        if (text[i++] !== '(' || depth >= 32) invalid();
    #|        whitespace();
    #|        const matches = list(depth + 1);
    #|        if (text[i++] !== ')') invalid();
    #|        return (el, scope) => matches(el, scope) !== (name === 'not');
    #|      }
    #|      if (name === 'scope') return (el, scope) => el === scope;
    #|      if (name === 'root') return el => el === el.ownerDocument?.documentElement;
    #|      if (name === 'first-child') return el => !el.previousElementSibling;
    #|      if (name === 'last-child') return el => !el.nextElementSibling;
    #|      if (name === 'only-child') return el => !el.previousElementSibling && !el.nextElementSibling;
    #|      if (name === 'empty') return el => !el.childNodes.some(n => n.nodeType === 1 || (n.nodeType === 3 && n.data));
    #|      if (name === 'hover') return el => hovered.has(el);
    #|      if (name === 'focus') return el => el === el.ownerDocument?.activeElement;
    #|      if (name === 'focus-within') return el => el.contains(el.ownerDocument?.activeElement);
    #|      if (name === 'checked') return el => !!el.checked || !!el.selected;
    #|      if (name === 'enabled' || name === 'disabled') return el =>
    #|        /^(?:button|fieldset|input|option|optgroup|select|textarea)$/.test(el.localName) &&
    #|        elementIsDisabled(el) === (name === 'disabled');
    #|      if (name === 'nth-child' || name === 'nth-last-child') {
    #|        const m = read(/\(\s*(odd|even|[+-]?\d+|[+-]?\d*n(?:\s*[+-]\s*\d+)?)\s*\)/iy);
    #|        if (!m) invalid();
    #|        const expr = m[1].replace(/\s/g, '').toLowerCase().replace('even','2n').replace('odd','2n+1');
    #|        const [a, b] = expr.includes('n') ? expr.split('n') : ['0', expr];
    #|        const step = a === '-' ? -1 : a === '+' || !a ? 1 : Number(a);
    #|        return el => {
    #|          const siblings = el.parentNode?.children ?? [el];
    #|          const index = siblings.indexOf(el);
    #|          const n = (name === 'nth-child' ? index + 1 : siblings.length - index) - Number(b);
    #|          return step ? n / step >= 0 && n % step === 0 : n === 0;
    #|        };
    #|      }
    #|      invalid();
    #|    }
    #|    function compound(depth) {
    #|      const start = i, checks = [];
    #|      if (text[i] === '*') i++;
    #|      else if (i < text.length && /[\w\\\u0080-\uffff-]/.test(text[i])) {
    #|        const tag = ident();
    #|        checks.push(el => el.localName === (el.namespaceURI === 'http://www.w3.org/1999/xhtml' ? tag.toLowerCase() : tag));
    #|      }
    #|      while (i < text.length) {
    #|        if (text[i] === '[') checks.push(attribute());
    #|        else if (text[i] === ':') { i++; checks.push(pseudo(depth)); }
    #|        else if (text[i] === '.' || text[i] === '#') {
    #|          const id = text[i++] === '#', name = ident();
    #|          checks.push(id ? el => el.id === name : el => el.classList.contains(name));
    #|        } else break;
    #|      }
    #|      if (i === start) invalid();
    #|      return (el, scope) => checks.every(check => check(el, scope));
    #|    }
    #|    function chain(depth) {
    #|      let test = compound(depth);
    #|      while (i < text.length) {
    #|        const space = whitespace();
    #|        if (i === text.length || text[i] === ')' || text[i] === ',') break;
    #|        const op = /[>+~]/.test(text[i]) ? text[i++] : space ? ' ' : invalid();
    #|        whitespace();
    #|        const left = test, right = compound(depth);
    #|        test = (el, scope) => {
    #|          if (!right(el, scope)) return false;
    #|          if (op === '>') return !!el.parentElement && left(el.parentElement, scope);
    #|          if (op === '+') return !!el.previousElementSibling && left(el.previousElementSibling, scope);
    #|          const up = op === '~' ? 'previousElementSibling' : 'parentElement';
    #|          for (let p = el[up]; p; p = p[up]) if (left(p, scope)) return true;
    #|          return false;
    #|        };
    #|      }
    #|      return test;
    #|    }
    #|    function list(depth) {
    #|      const choices = [chain(depth)];
    #|      while (text[i] === ',') { i++; whitespace(); choices.push(chain(depth)); }
    #|      return (el, scope) => choices.some(test => test(el, scope));
    #|    }
    #|    const matches = list(0);
    #|    if (i !== text.length) invalid();
    #|    return matches;
    #|  }
    #|  function selectNodes(node, sel, first) {
    #|    const test = selectorTest(sel), scope = node.documentElement || node, out = [];
    #|    const walk = n => {
    #|      for (const child of n.childNodes) {
    #|        if (child.nodeType !== 1) continue;
    #|        if (test(child, scope)) {
    #|          if (first) return child;
    #|          out.push(child);
    #|        }
    #|        const found = walk(child);
    #|        if (found) return found;
    #|      }
    #|      return null;
    #|    };
    #|    const found = walk(node);
    #|    return first ? found : out;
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
    #|      this._scrollTop = 0;
    #|      this._scrollLeft = 0;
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
    #|    get dir() {
    #|      const value = (this.getAttribute('dir') || '').toLowerCase();
    #|      return /^(ltr|rtl|auto)$/.test(value) ? value : '';
    #|    }
    #|    set dir(v) { this.setAttribute('dir', String(v)); }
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
    #|    get childElementCount() { return this.children.length; }
    #|    get firstElementChild() { return this.children[0] || null; }
    #|    get lastElementChild() { return this.children[this.children.length - 1] || null; }
    #|    get nextElementSibling() {
    #|      let cur = this.nextSibling;
    #|      while (cur) { if (cur.nodeType === 1) return cur; cur = cur.nextSibling; }
    #|      return null;
    #|    }
    #|    get previousElementSibling() {
    #|      let cur = this.previousSibling;
    #|      while (cur) { if (cur.nodeType === 1) return cur; cur = cur.previousSibling; }
    #|      return null;
    #|    }
    #|    get innerText() {
    #|      if (!this.isConnected || !this.checkVisibility()) return this.textContent;
    #|      let out = '', breaks = 0, space = false;
    #|      function flush() {
    #|        if (out && breaks) out += '\n'.repeat(breaks);
    #|        else if (space && out && !out.endsWith('\n')) out += ' ';
    #|        breaks = 0;
    #|        space = false;
    #|      }
    #|      function walk(n, preserve) {
    #|        if (n.nodeType === 3) {
    #|          const value = n.data;
    #|          if (preserve) { flush(); out += value; return; }
    #|          for (const chunk of value.split(/([ \t\r\n\f]+)/)) {
    #|            if (!chunk) continue;
    #|            if (/^[ \t\r\n\f]/.test(chunk)) space = true;
    #|            else { flush(); out += chunk; }
    #|          }
    #|          return;
    #|        }
    #|        if (n.nodeType !== 1 || /^(script|style|template)$/.test(n.localName) ||
    #|            n.style.display === 'none' || (!n.style.display && n.hasAttribute('hidden')) ||
    #|            n.style.visibility === 'hidden') return;
    #|        if (n.localName === 'br') { space = false; flush(); out += '\n'; return; }
    #|        const block = n.style.display ? /^(block|flex|grid|list-item)$/.test(n.style.display)
    #|          : /^(div|article|section|main|header|footer|p|pre|li|ul|ol|h[1-6]|tr)$/.test(n.localName);
    #|        const lines = block ? (n.localName === 'p' ? 2 : 1) : 0;
    #|        breaks = Math.max(breaks, lines);
    #|        const pre = n.style.whiteSpace ? /^(pre|pre-wrap|break-spaces)$/.test(n.style.whiteSpace)
    #|          : preserve || n.localName === 'pre';
    #|        for (const c of n.childNodes) walk(c, pre);
    #|        breaks = Math.max(breaks, lines);
    #|      }
    #|      walk(this, false);
    #|      return out;
    #|    }
    #|    set innerText(value) {
    #|      const doc = this.ownerDocument;
    #|      const parts = String(value ?? '').split(/\r\n?|\n/);
    #|      this.replaceChildren();
    #|      parts.forEach((line, i) => {
    #|        if (i) this.appendChild(doc.createElement('br'));
    #|        if (line) this.appendChild(doc.createTextNode(line));
    #|      });
    #|    }
    #|    get innerHTML() { return this.childNodes.map(c => serializeNode(c, null)).join(''); }
    #|    set innerHTML(v) {
    #|      const removedStyle = clearChildren(this);
    #|      if (v != null && v !== '') parseInto(this, String(v));
    #|      markDirty(this, removedStyle);
    #|    }
    #|    get outerHTML() { return serializeNode(this, null); }
    #|    before(...nodes) {
    #|      if (this.parentNode) this.parentNode.insertBefore(this.parentNode._collectNodes(nodes), this);
    #|    }
    #|    after(...nodes) {
    #|      if (this.parentNode) this.parentNode.insertBefore(this.parentNode._collectNodes(nodes), this.nextSibling);
    #|    }
    #|    insertAdjacentElement(position, el) {
    #|      const pos = String(position).toLowerCase();
    #|      if (pos === 'beforebegin' && this.parentNode) return this.parentNode.insertBefore(el, this);
    #|      if (pos === 'afterbegin') return this.insertBefore(el, this.firstChild);
    #|      if (pos === 'beforeend') return this.appendChild(el);
    #|      if (pos === 'afterend' && this.parentNode) return this.parentNode.insertBefore(el, this.nextSibling);
    #|      return null;
    #|    }
    #|    insertAdjacentText(position, text) {
    #|      const node = new Text(String(text));
    #|      const pos = String(position).toLowerCase();
    #|      if (pos === 'beforebegin' && this.parentNode) this.parentNode.insertBefore(node, this);
    #|      else if (pos === 'afterbegin') this.insertBefore(node, this.firstChild);
    #|      else if (pos === 'beforeend') this.appendChild(node);
    #|      else if (pos === 'afterend' && this.parentNode) this.parentNode.insertBefore(node, this.nextSibling);
    #|    }
    #|    insertAdjacentHTML(position, html) {
    #|      const tmp = document.createElement('div');
    #|      parseInto(tmp, String(html || ''));
    #|      const frag = new DocumentFragment();
    #|      while (tmp.firstChild) frag.appendChild(tmp.firstChild);
    #|      const pos = String(position).toLowerCase();
    #|      if (pos === 'beforebegin' && this.parentNode) this.parentNode.insertBefore(frag, this);
    #|      else if (pos === 'afterbegin') this.insertBefore(frag, this.firstChild);
    #|      else if (pos === 'beforeend') this.appendChild(frag);
    #|      else if (pos === 'afterend' && this.parentNode) this.parentNode.insertBefore(frag, this.nextSibling);
    #|    }
    #|    getAttributeNames() { return [...this.attributes.keys()]; }
    #|    getClientRects() { return [this.getBoundingClientRect()]; }
    #|    get scrollTop() { return scrollOffset(this, '_scrollTop'); }
    #|    set scrollTop(v) { requestScroll(this, undefined, scrollNumber(v)); }
    #|    get scrollLeft() { return scrollOffset(this, '_scrollLeft'); }
    #|    set scrollLeft(v) { requestScroll(this, scrollNumber(v), undefined); }
    #|    scroll(...args) { return moveScroll(this, args, false); }
    #|    scrollIntoView(...args) { return revealElement(this, args[0]); }
    #|    scrollTo(...args) { return moveScroll(this, args, false); }
    #|    scrollBy(...args) { return moveScroll(this, args, true); }
    #|    setPointerCapture() {}
    #|    releasePointerCapture() {}
    #|    hasPointerCapture() { return false; }
    #|    get offsetParent() { return this.parentElement; }
    #|    get offsetTop() { return Math.round(this.getBoundingClientRect().top); }
    #|    get offsetLeft() { return Math.round(this.getBoundingClientRect().left); }
    #|    get scrollWidth() { return scrollSize(this, true); }
    #|    get scrollHeight() { return scrollSize(this, false); }
    #|    get clientTop() { return clientMetric(this, 5); }
    #|    get clientLeft() { return clientMetric(this, 4); }
    #|    getElementsByTagName(tag) {
    #|      const target = String(tag);
    #|      const targetLower = target.toLowerCase();
    #|      const out = [];
    #|      const walk = (n) => {
    #|        for (const c of n.childNodes) {
    #|          if (c.nodeType === 1) {
    #|            if (target === '*' || (c.namespaceURI === 'http://www.w3.org/1999/xhtml' ? c.localName === targetLower : c.tagName === target || c.localName === target)) {
    #|              out.push(c);
    #|            }
    #|            walk(c);
    #|          }
    #|        }
    #|      };
    #|      walk(this);
    #|      return out;
    #|    }
    #|    getElementsByTagNameNS(ns, localName) {
    #|      const targetNs = ns == null ? null : String(ns);
    #|      const targetLocal = String(localName);
    #|      const out = [];
    #|      const walk = (n) => {
    #|        for (const c of n.childNodes) {
    #|          if (c.nodeType === 1) {
    #|            const nsOk = targetNs === '*' || targetNs === null || c.namespaceURI === targetNs;
    #|            const localOk = targetLocal === '*' || c.localName === targetLocal;
    #|            if (nsOk && localOk) out.push(c);
    #|            walk(c);
    #|          }
    #|        }
    #|      };
    #|      walk(this);
    #|      return out;
    #|    }
    #|    getElementsByClassName(classNames) {
    #|      const wanted = String(classNames || '').trim().split(/\s+/).filter(Boolean);
    #|      if (wanted.length === 0) return [];
    #|      const out = [];
    #|      const walk = (n) => {
    #|        for (const c of n.childNodes) {
    #|          if (c.nodeType === 1) {
    #|            if (wanted.every(cls => c.classList.contains(cls))) out.push(c);
    #|            walk(c);
    #|          }
    #|        }
    #|      };
    #|      walk(this);
    #|      return out;
    #|    }
    #|    get onclick() { return this._onclick; }
    #|    set onclick(fn) { this._onclick = typeof fn === 'function' ? fn : null; }
    #|    click() {
    #|      if (disabledMouseControl(this)) return;
    #|      return this.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }));
    #|    }
    #|    get options() { return this.querySelectorAll('option'); }
    #|    get selected() { return this.attributes.has('selected'); }
    #|    set selected(v) {
    #|      if (v) this.attributes.set('selected', '');
    #|      else this.attributes.delete('selected');
    #|      markDirty();
    #|    }
    #|    getAnimations() { return []; }
    #|    cloneNode(deep) {
    #|      const el = this.namespaceURI === 'http://www.w3.org/1999/xhtml'
    #|        ? document.createElement(this.localName)
    #|        : document.createElementNS(this.namespaceURI, this.localName);
    #|      for (const [k, v] of this.attributes.entries()) el.setAttribute(k, v);
    #|      if (this._attributeNamespaces) el._attributeNamespaces = new Map(this._attributeNamespaces);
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
    #|    _nameInNamespace(namespace, local) {
    #|      const ns = namespace == null ? '' : String(namespace);
    #|      for (const name of this.attributes.keys()) {
    #|        const uri = this._attributeNamespaces?.get(name) ?? '';
    #|        if (uri !== ns) continue;
    #|        if ((uri ? name.slice(name.indexOf(':') + 1) : name) === String(local)) return name;
    #|      }
    #|      return null;
    #|    }
    #|    setAttributeNS(namespace, name, value) {
    #|      name = String(name);
    #|      const ns = namespace == null ? '' : String(namespace);
    #|      const colon = name.indexOf(':');
    #|      if (colon >= 0 && (!ns || !colon || colon === name.length - 1 || name.includes(':', colon + 1)))
    #|        throw new DOMException('Invalid qualified name', 'NamespaceError');
    #|      const old = this._nameInNamespace(ns, name.slice(colon + 1));
    #|      if (old !== null && old !== name) this.removeAttribute(old);
    #|      this.setAttribute(name, value);
    #|      (this._attributeNamespaces ??= new Map()).set(this._attributeKey(name), ns);
    #|    }
    #|    getAttributeNS(ns, local) {
    #|      const name = this._nameInNamespace(ns, local);
    #|      return name === null ? null : this.getAttribute(name);
    #|    }
    #|    hasAttributeNS(ns, local) { return this._nameInNamespace(ns, local) !== null; }
    #|    removeAttributeNS(ns, local) {
    #|      const name = this._nameInNamespace(ns, local);
    #|      if (name !== null) this.removeAttribute(name);
    #|    }
    #|    setAttribute(k, v) {
    #|      const key = this._attributeKey(k);
    #|      const val = String(v);
    #|      if (key === 'style') this.style.cssText = val;
    #|      this.attributes.set(key, val);
    #|      if (this.localName === 'input' && key === 'value' && !this._valueDirty) this._value = val;
    #|      markDirty(this);
    #|    }
    #|    getAttribute(k) { return this.attributes.get(this._attributeKey(k)) ?? null; }
    #|    removeAttribute(k) {
    #|      const key = this._attributeKey(k);
    #|      if (this._layoutRect && this.attributes.has(key)) this._needsMeasure = true;
    #|      this.attributes.delete(key);
    #|      this._attributeNamespaces?.delete(key);
    #|      if (key === 'style') this.style.cssText = '';
    #|      if (this.localName === 'input' && key === 'value' && !this._valueDirty) this._value = '';
    #|      markDirty(this);
    #|    }
    #|    toggleAttribute(k, force) {
    #|      const key = this._attributeKey(k);
    #|      const has = this.attributes.has(key);
    #|      const next = force === undefined ? !has : Boolean(force);
    #|      if (next) this.attributes.set(key, '');
    #|      else this.attributes.delete(key);
    #|      markDirty(this);
    #|      return next;
    #|    }
    #|    matches(sel) { return selectorTest(sel)(this, this); }
    #|    closest(sel) {
    #|      const test = selectorTest(sel);
    #|      for (let el = this; el; el = el.parentElement) {
    #|        if (test(el, this)) return el;
    #|      }
    #|      return null;
    #|    }
    #|    querySelector(sel) { return selectNodes(this, sel, true); }
    #|    querySelectorAll(sel) { return selectNodes(this, sel, false); }
    #|    get offsetWidth() { return Math.round(this.#readBox(true).width); }
    #|    get offsetHeight() { return Math.round(this.#readBox(true).height); }
    #|    get clientWidth() { return clientMetric(this, 6); }
    #|    get clientHeight() { return clientMetric(this, 7); }
    #|    getBoundingClientRect() { return this.#readBox(false); }
    #|    #readBox(layoutSize) {
    #|      const values = this.isConnected && nativeBox(this,
    #|        temporaryBox(this), !layoutSize && pendingAncestor(this));
    #|      if (values) {
    #|        if (layoutSize && values[8] != null && values[9] != null)
    #|          return {width: values[8], height: values[9]};
    #|        const [x,y,width,height] = values;
    #|        return {x,y,width,height,top:y,left:x,right:x+width,bottom:y+height};
    #|      }
    #|      // Legacy hosts return a rectangle object for an element ID.
    #|      if (this.isConnected && this.id && typeof rectById === 'function') {
    #|        const rect = rectById(this.id);
    #|        if (rect) {
    #|          const {x,y,width,height} = rect;
    #|          return {x,y,width,height,top:y,left:x,right:x+width,bottom:y+height};
    #|        }
    #|      }
    #|      if (this.isConnected && this._layoutRect) {
    #|        if (layoutSize && this._borderSize) return this._borderSize;
    #|        return {...this._layoutRect};
    #|      }
    #|      return { x: 0, y: 0, width: 0, height: 0, top: 0, left: 0, right: 0, bottom: 0 };
    #|    }
    #|    checkVisibility(options = {}) {
    #|      if (!this.isConnected || this.style.display === 'contents') return false;
    #|      if ((options.visibilityProperty || options.checkVisibilityCSS) &&
    #|          g.getComputedStyle(this).visibility !== 'visible') return false;
    #|      for (let p = this; p; p = p.parentElement) {
    #|        if (p.style.display === 'none' || (!p.style.display && p.hasAttribute('hidden'))) return false;
    #|        if (p !== this && p.style.contentVisibility === 'hidden') return false;
    #|        if ((options.opacityProperty || options.checkOpacity) &&
    #|            p.style.opacity && Number(p.style.opacity) === 0) return false;
    #|      }
    #|      return true;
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
    #|  class HTMLFieldSetElement extends HTMLElement {}
    #|  class HTMLOptGroupElement extends HTMLElement {}
    #|  function formOwner(control) {
    #|    const id = control.getAttribute('form');
    #|    const form = id === null ? control.closest('form') : document.getElementById(id);
    #|    return form instanceof HTMLFormElement ? form : null;
    #|  }
    #|  class HTMLButtonElement extends HTMLElement {
    #|    get form() { return formOwner(this); }
    #|    get type() {
    #|      const type = this.getAttribute('type')?.toLowerCase();
    #|      return type === 'button' || type === 'reset' ? type : 'submit';
    #|    }
    #|    set type(value) { this.setAttribute('type', value); }
    #|  }
    #|  class HTMLAnchorElement extends HTMLElement {}
    #|  class HTMLFormElement extends HTMLElement {
    #|    requestSubmit(submitter = null) {
    #|      if (submitter !== null) {
    #|        if (!(submitter instanceof HTMLButtonElement || submitter instanceof HTMLInputElement) ||
    #|            submitter.type !== 'submit') throw TypeError('Expected a submit button');
    #|        if (submitter.form !== this) throw new DOMException('Not a member of this form', 'NotFoundError');
    #|      }
    #|      if (!this.isConnected || this._submitting) return;
    #|      this._submitting = true;
    #|      try {
    #|        this.dispatchEvent(new SubmitEvent('submit', { submitter, bubbles: true, cancelable: true }));
    #|      } finally { this._submitting = false; }
    #|    }
    #|  }
    #|  class HTMLImageElement extends HTMLElement {}
    #|  class HTMLOptionElement extends HTMLElement {}
    #|  class HTMLScriptElement extends HTMLElement {
    #|    get src() { return this.getAttribute('src') || ''; }
    #|    set src(v) { this.setAttribute('src', String(v ?? '')); }
    #|    get type() { return this.getAttribute('type') || ''; }
    #|    set type(v) { this.setAttribute('type', String(v ?? '')); }
    #|    get async() { return this.hasAttribute('async'); }
    #|    set async(v) { if (v) this.setAttribute('async', ''); else this.removeAttribute('async'); }
    #|    get defer() { return this.hasAttribute('defer'); }
    #|    set defer(v) { if (v) this.setAttribute('defer', ''); else this.removeAttribute('defer'); }
    #|    get crossOrigin() { return this.getAttribute('crossorigin'); }
    #|    set crossOrigin(v) { if (v == null) this.removeAttribute('crossorigin'); else this.setAttribute('crossorigin', String(v)); }
    #|  }
    #|  class CSSStyleSheet {
    #|    constructor() {
    #|      this.cssRules = [];
    #|      this.rules = this.cssRules;
    #|      this._disabled = false;
    #|      this.href = null;
    #|      this.ownerNode = null;
    #|    }
    #|    get disabled() { return this._disabled; }
    #|    set disabled(value) {
    #|      const next = Boolean(value);
    #|      if (this._disabled === next) return;
    #|      this._disabled = next;
    #|      markDirty(this.ownerNode);
    #|    }
    #|    insertRule(rule, index = 0) {
    #|      const pos = Math.max(0, Math.min(Number(index) || 0, this.cssRules.length));
    #|      this.cssRules.splice(pos, 0, { cssText: String(rule), parentStyleSheet: this });
    #|      markDirty(this.ownerNode);
    #|      return pos;
    #|    }
    #|    deleteRule(index) {
    #|      const pos = Number(index);
    #|      if (pos >= 0 && pos < this.cssRules.length) {
    #|        this.cssRules.splice(pos, 1);
    #|        markDirty(this.ownerNode);
    #|      }
    #|    }
    #|    replaceSync(text) {
    #|      this.cssRules.length = 0;
    #|      if (text) this.cssRules.push({ cssText: String(text), parentStyleSheet: this });
    #|      markDirty(this.ownerNode);
    #|    }
    #|    replace(text) {
    #|      this.replaceSync(text);
    #|      return Promise.resolve(this);
    #|    }
    #|  }
    #|  class HTMLStyleElement extends HTMLElement {
    #|    constructor(tag = 'style') {
    #|      super(tag);
    #|      this._sheet = new CSSStyleSheet();
    #|      this._sheet.ownerNode = this;
    #|    }
    #|    get sheet() { return this._sheet; }
    #|    get disabled() { return this._sheet.disabled; }
    #|    set disabled(value) { this._sheet.disabled = value; }
    #|  }
    #|  class HTMLLinkElement extends HTMLElement {
    #|    get disabled() { return this.hasAttribute('disabled'); }
    #|    set disabled(value) { this.toggleAttribute('disabled', Boolean(value)); }
    #|    get href() { return this.getAttribute('href') || ''; }
    #|    set href(v) { this.setAttribute('href', String(v ?? '')); }
    #|    get rel() { return this.getAttribute('rel') || ''; }
    #|    set rel(v) { this.setAttribute('rel', String(v ?? '')); }
    #|    get type() { return this.getAttribute('type') || ''; }
    #|    set type(v) { this.setAttribute('type', String(v ?? '')); }
    #|    get media() { return this.getAttribute('media') || ''; }
    #|    set media(v) { this.setAttribute('media', String(v ?? '')); }
    #|  }
    #|  class HTMLDivElement extends HTMLElement {}
    #|  class HTMLSpanElement extends HTMLElement {}
    #|  class HTMLHeadingElement extends HTMLElement {}
    #|  class HTMLParagraphElement extends HTMLElement {}
    #|  class HTMLCanvasElement extends HTMLElement {
    #|    constructor(tag = 'canvas') {
    #|      super(tag);
    #|      this.width = 300;
    #|      this.height = 150;
    #|      this._ctx2d = null;
    #|    }
    #|    getContext(type) {
    #|      if (String(type).toLowerCase() !== '2d') return null;
    #|      if (!this._ctx2d) {
    #|        const canvas = this;
    #|        this._ctx2d = {
    #|          canvas,
    #|          font: '10px sans-serif',
    #|          fillStyle: '#000000',
    #|          strokeStyle: '#000000',
    #|          lineWidth: 1,
    #|          textAlign: 'start',
    #|          textBaseline: 'alphabetic',
    #|          globalAlpha: 1,
    #|          measureText(text) {
    #|            const str = String(text ?? '');
    #|            const m = /(\d+(?:\.\d+)?)px/.exec(this.font || '');
    #|            const px = m ? Number(m[1]) : 12;
    #|            const charW = px * 0.6;
    #|            return {
    #|              width: str.length * charW,
    #|              actualBoundingBoxAscent: px * 0.8,
    #|              actualBoundingBoxDescent: px * 0.2,
    #|              fontBoundingBoxAscent: px * 0.85,
    #|              fontBoundingBoxDescent: px * 0.2,
    #|            };
    #|          },
    #|          fillRect() {}, clearRect() {}, strokeRect() {},
    #|          fillText() {}, strokeText() {},
    #|          beginPath() {}, closePath() {}, moveTo() {}, lineTo() {},
    #|          arc() {}, rect() {}, stroke() {}, fill() {}, clip() {},
    #|          save() {}, restore() {}, scale() {}, rotate() {}, translate() {},
    #|          transform() {}, setTransform() {}, resetTransform() {},
    #|          drawImage() {},
    #|          createImageData(w, h) { return { width: w || 0, height: h || 0, data: new Uint8ClampedArray((w || 0) * (h || 0) * 4) }; },
    #|          getImageData(x, y, w, h) { return { width: w || 0, height: h || 0, data: new Uint8ClampedArray((w || 0) * (h || 0) * 4) }; },
    #|          putImageData() {},
    #|        };
    #|      }
    #|      return this._ctx2d;
    #|    }
    #|    toDataURL() { return 'data:image/png;base64,'; }
    #|  }
    #|  class SVGElement extends Element {
    #|    constructor(tag, ns) {
    #|      super(tag, ns);
    #|      this.nodeName = this.tagName = this.localName = String(tag);
    #|    }
    #|  }
    #|  class HTMLInputElement extends HTMLElement {
    #|    get form() { return formOwner(this); }
    #|    constructor() {
    #|      super('input');
    #|      this._value = '';
    #|      this._valueDirty = false;
    #|      this._checked = false;
    #|      this.readOnly = false;
    #|      this.selectionStart = 0;
    #|      this.selectionEnd = 0;
    #|      this.selectionDirection = 'none';
    #|    }
    #|    get type() { return (this.getAttribute('type') || 'text').toLowerCase(); }
    #|    set type(value) { this.setAttribute('type', value); }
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
    #|    set(v) { this._value = String(v); this._valueDirty = true; markDirty(); }
    #|  });
    #|  Object.defineProperty(HTMLInputElement.prototype, 'checked', {
    #|    configurable: true,
    #|    enumerable: true,
    #|    get() { return this._checked; },
    #|    set(v) { this._checked = Boolean(v); markDirty(); }
    #|  });
    #|  class HTMLTextAreaElement extends HTMLElement {
    #|    get defaultValue() { return this.textContent; }
    #|    set defaultValue(value) {
    #|      this.textContent = String(value);
    #|      if (!this._valueDirty) this._value = this.textContent;
    #|    }
    #|    constructor() {
    #|      super('textarea');
    #|      this._value = '';
    #|      this._valueDirty = false;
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
    #|  for (const ctor of [HTMLButtonElement, HTMLInputElement, HTMLTextAreaElement, HTMLSelectElement,
    #|      HTMLFieldSetElement, HTMLOptGroupElement, HTMLOptionElement]) {
    #|    Object.defineProperty(ctor.prototype, 'disabled', {
    #|      configurable: true, enumerable: true,
    #|      get() { return this.hasAttribute('disabled'); },
    #|      set(value) { this.toggleAttribute('disabled', Boolean(value)); }
    #|    });
    #|  }
    #|  Object.defineProperty(HTMLTextAreaElement.prototype, 'value', {
    #|    configurable: true,
    #|    enumerable: true,
    #|    get() { return this._value; },
    #|    set(v) { this._value = String(v); this._valueDirty = true; markDirty(); }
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
    #|  // A mutation can resize an ancestor that had no scroll port, or
    #|  // reflow a descendant. Track the two directions separately so a
    #|  // change in one panel does not force layout for the entire page.
    #|  let changedRoots = new WeakSet(), changedPaths = new WeakSet();
    #|  function pendingBox(el) {
    #|    if (published === revision) return false;
    #|    if (changedPaths.has(el)) return true;
    #|    for (let p = el.parentElement; p; p = p.parentElement) {
    #|      if (changedRoots.has(p)) return true;
    #|    }
    #|    return false;
    #|  }
    #|  function markDirty(node, sheetsChanged = false) {
    #|    if (published >= 0 && node?.isConnected) {
    #|      let root = node.nodeType === 1 ? node : node.parentElement;
    #|      // Rule edits and sheet insertions/removals affect other branches too.
    #|      if (sheetsChanged || isSheetNode(root)) root = document.documentElement;
    #|      if (root) {
    #|        changedRoots.add(root);
    #|        for (let p = root; p && !changedPaths.has(p); p = p.parentElement)
    #|          changedPaths.add(p);
    #|      }
    #|    }
    #|    domRevision++;
    #|    if (typeof g.__emoonMarkDirty === 'function') g.__emoonMarkDirty();
    #|  }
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
    #|    if (el.hasAttribute('disabled')) return true;
    #|    if (el.localName === 'option') {
    #|      const group = el.parentElement;
    #|      return group?.localName === 'optgroup' && elementIsDisabled(group);
    #|    }
    #|    if (el.localName === 'optgroup') return false;
    #|    // Disabledness is inherited by form controls, but the first legend
    #|    // of each fieldset is exempt. The reflected property stays local.
    #|    for (let p = el.parentElement; p; p = p.parentElement) {
    #|      if (p.localName !== 'fieldset' || !p.hasAttribute('disabled')) continue;
    #|      const legend = p.children.find(child => child.localName === 'legend');
    #|      if (!legend?.contains(el)) return true;
    #|    }
    #|    return false;
    #|  }
    #|  function disabledMouseControl(el) {
    #|    return /^(?:button|input|select|textarea)$/.test(el.localName) && elementIsDisabled(el);
    #|  }
    #|  function dispatchNativeMouse(el, event) {
    #|    // The pointer handler can toggle disabled or reparent the target.
    #|    // Recompute the boundary independently for down, up and activation.
    #|    for (let p = el; p; p = p.parentElement) {
    #|      if (!disabledMouseControl(p)) continue;
    #|      if (p === el) {
    #|        if (event.type === 'mousedown' && document.activeElement !== document.body)
    #|          document.activeElement?.blur();
    #|        return;
    #|      }
    #|      mouseBoundaries.set(event, p);
    #|      break;
    #|    }
    #|    el.dispatchEvent(event);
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
    #|    get commonAncestorContainer() { return commonAncestorOf(this.startContainer, this.endContainer); }
    #|    cloneRange() {
    #|      const copy = new Range();
    #|      copy.setStart(this.startContainer, this.startOffset);
    #|      copy.setEnd(this.endContainer, this.endOffset);
    #|      return copy;
    #|    }
    #|    getClientRects() {
    #|      const rect = this.getBoundingClientRect();
    #|      return rect.width || rect.height ? [rect] : [];
    #|    }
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
    #|    setStartBefore(node) { this.setStart(node.parentNode, node.parentNode.childNodes.indexOf(node)); }
    #|    setStartAfter(node) { this.setStart(node.parentNode, node.parentNode.childNodes.indexOf(node) + 1); }
    #|    setEndBefore(node) { this.setEnd(node.parentNode, node.parentNode.childNodes.indexOf(node)); }
    #|    setEndAfter(node) { this.setEnd(node.parentNode, node.parentNode.childNodes.indexOf(node) + 1); }
    #|    selectNode(node) { this.setStartBefore(node); this.setEndAfter(node); }
    #|    collapse(toStart) {
    #|      if (toStart) { this.endContainer = this.startContainer; this.endOffset = this.startOffset; }
    #|      else { this.startContainer = this.endContainer; this.startOffset = this.endOffset; }
    #|    }
    #|    selectNodeContents(node) {
    #|      this.startContainer = node;
    #|      this.startOffset = 0;
    #|      this.endContainer = node;
    #|      this.endOffset = node?.nodeType === 3 ? node.data.length : node?.childNodes.length ?? 0;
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
    #|      bubbles: true, cancelable: true, data: value, inputType: 'insertText', isComposing: wasComposing,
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
    #|  function modifiedKey(target, key, init) {
    #|    // A printable shortcut goes through keydown/keyup but must not insert
    #|    // its key into the active form or contenteditable control.
    #|    const control = target instanceof HTMLInputElement || target instanceof HTMLTextAreaElement;
    #|    const root = editableRootFor(target);
    #|    if (init.ctrlKey || init.metaKey || init.altKey) {
    #|      if (!init.altKey && !init.shiftKey && (init.ctrlKey || init.metaKey) && key.toLowerCase() === 'a') {
    #|        if (control) target.select();
    #|        else if (root) selectionSingleton.selectAllChildren(root);
    #|        else return false;
    #|        markDirty();
    #|      }
    #|      return true;
    #|    }
    #|    if (!init.shiftKey || !isCaretNavigationKey(key)) return false;
    #|    if (control) {
    #|      const { start, end } = controlSelection(target);
    #|      const backward = target.selectionDirection === 'backward';
    #|      const anchor = backward ? end : start;
    #|      const focus = backward ? start : end;
    #|      const next = caretOffsetForKey(target.value, focus, focus, key);
    #|      if (next == null) return false;
    #|      setControlSelection(target, Math.min(anchor, next), Math.max(anchor, next));
    #|      if (next < anchor) target.selectionDirection = 'backward';
    #|      return true;
    #|    }
    #|    if (!root) return false;
    #|    const sel = selectionSingleton;
    #|    const anchor = textOffsetFromPosition(root, sel.anchorNode, sel.anchorOffset);
    #|    const focus = textOffsetFromPosition(root, sel.focusNode, sel.focusOffset);
    #|    if (anchor == null || focus == null) return false;
    #|    const next = caretOffsetForKey(root.textContent, focus, focus, key);
    #|    if (next == null) return false;
    #|    setSelectionTextOffsets(sel, root, anchor, next);
    #|    return true;
    #|  }
    #|  function legacyKeyCode(key) {
    #|    if (/^[a-z0-9 ]$/i.test(key)) return key.toUpperCase().charCodeAt(0);
    #|    return ({ Backspace: 8, Tab: 9, Enter: 13, Escape: 27, PageUp: 33,
    #|      PageDown: 34, End: 35, Home: 36, ArrowLeft: 37, ArrowUp: 38,
    #|      ArrowRight: 39, ArrowDown: 40, Delete: 46 })[key] ?? 0;
    #|  }
    #|  function dispatchKeyboardKey(key, flags = 0) {
    #|    const keyString = String(key);
    #|    let target = document.activeElement;
    #|    if (!target || target.nodeType !== 1 || target.getRootNode() !== document) target = document.body;
    #|    const init = {
    #|      key: keyString, code: keyboardCodeForKey(keyString), keyCode: legacyKeyCode(keyString),
    #|      shiftKey: !!(flags & 1), ctrlKey: !!(flags & 2), altKey: !!(flags & 4),
    #|      metaKey: !!(flags & 8), repeat: !!(flags & 16),
    #|      bubbles: true, cancelable: true, isComposing: imeComposing,
    #|    };
    #|    const keydownAllowed = target.dispatchEvent(new KeyboardEvent('keydown', init));
    #|    let action = { handled: false, canceled: false, input: false };
    #|    if (keydownAllowed) {
    #|      if (modifiedKey(target, keyString, init)) action.handled = true;
    #|      else if (!(init.ctrlKey || init.metaKey || init.altKey)) action = performKeyDefaultAction(target, keyString);
    #|    }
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
    #|  const NodeFilter = Object.freeze({
    #|    FILTER_ACCEPT: 1, FILTER_REJECT: 2, FILTER_SKIP: 3, SHOW_ALL: 0xffffffff,
    #|    SHOW_ELEMENT: 1, SHOW_ATTRIBUTE: 2, SHOW_TEXT: 4, SHOW_CDATA_SECTION: 8,
    #|    SHOW_ENTITY_REFERENCE: 16, SHOW_ENTITY: 32, SHOW_PROCESSING_INSTRUCTION: 64,
    #|    SHOW_COMMENT: 128, SHOW_DOCUMENT: 256, SHOW_DOCUMENT_TYPE: 512,
    #|    SHOW_DOCUMENT_FRAGMENT: 1024, SHOW_NOTATION: 2048,
    #|  });
    #|  function filterNode(it, node) {
    #|    if (!(it.whatToShow & (1 << (node.nodeType-1)))) return NodeFilter.FILTER_SKIP;
    #|    if (!it.filter) return NodeFilter.FILTER_ACCEPT;
    #|    if (it._active) throw new DOMException('Recursive node filter', 'InvalidStateError');
    #|    it._active = true;
    #|    try { return typeof it.filter === 'function' ? it.filter(node) : it.filter.acceptNode(node); }
    #|    finally { it._active = false; }
    #|  }
    #|  function following(root, node, descend) {
    #|    if (descend && node.firstChild) return node.firstChild;
    #|    while (node && node !== root && !node.nextSibling) node = node.parentNode;
    #|    return node && node !== root ? node.nextSibling : null;
    #|  }
    #|  function preceding(root, node) {
    #|    if (node === root) return null;
    #|    if (!node.previousSibling) return node.parentNode;
    #|    node = node.previousSibling;
    #|    while (node.lastChild) node = node.lastChild;
    #|    return node;
    #|  }
    #|  class NodeIterator {
    #|    constructor(root, mask = NodeFilter.SHOW_ALL, filter = null) {
    #|      if (!(root instanceof Node)) throw TypeError('Expected a root node');
    #|      this.root = this.referenceNode = root;
    #|      this.whatToShow = mask >>> 0;
    #|      this.filter = filter;
    #|      this.pointerBeforeReferenceNode = true;
    #|    }
    #|    _move(forward) {
    #|      let node = this.referenceNode;
    #|      let before = this.pointerBeforeReferenceNode;
    #|      while (node) {
    #|        if (forward !== before) node = forward ? following(this.root, node, true) : preceding(this.root, node);
    #|        if (!node) break;
    #|        before = !forward;
    #|        // Unlike TreeWalker, rejecting a node never skips its descendants.
    #|        if (filterNode(this, node) === NodeFilter.FILTER_ACCEPT) {
    #|          this.pointerBeforeReferenceNode = before;
    #|          return this.referenceNode = node;
    #|        }
    #|      }
    #|      return null;
    #|    }
    #|    nextNode() { return this._move(true); }
    #|    previousNode() { return this._move(false); }
    #|    detach() {}
    #|  }
    #|  class TreeWalker {
    #|    constructor(root, mask = NodeFilter.SHOW_ALL, filter = null) {
    #|      if (!(root instanceof Node)) throw TypeError('Expected a root node');
    #|      this.root = this.currentNode = root;
    #|      this.whatToShow = mask >>> 0;
    #|      this.filter = filter;
    #|    }
    #|    nextNode() {
    #|      let node = this.currentNode;
    #|      let descend = true;
    #|      while ((node = following(this.root, node, descend))) {
    #|        const result = filterNode(this, node);
    #|        if (result === NodeFilter.FILTER_ACCEPT) return this.currentNode = node;
    #|        descend = result !== NodeFilter.FILTER_REJECT;
    #|      }
    #|      return null;
    #|    }
    #|    previousNode() {
    #|      let node = this.currentNode;
    #|      while (node && node !== this.root) {
    #|        if (node.previousSibling) {
    #|          node = node.previousSibling;
    #|          let result = filterNode(this, node);
    #|          while (result !== NodeFilter.FILTER_REJECT && node.lastChild) {
    #|            node = node.lastChild;
    #|            result = filterNode(this, node);
    #|          }
    #|          if (result === NodeFilter.FILTER_ACCEPT) return this.currentNode = node;
    #|        } else {
    #|          node = node.parentNode;
    #|          if (node && filterNode(this, node) === NodeFilter.FILTER_ACCEPT) return this.currentNode = node;
    #|        }
    #|      }
    #|      return null;
    #|    }
    #|    parentNode() {
    #|      let n = this.currentNode;
    #|      while (n && n !== this.root) {
    #|        n = n.parentNode;
    #|        if (n && filterNode(this, n) === NodeFilter.FILTER_ACCEPT) return this.currentNode = n;
    #|      }
    #|      return null;
    #|    }
    #|    _child(n, forward) {
    #|      for (let c = forward ? n.firstChild : n.lastChild; c; c = forward ? c.nextSibling : c.previousSibling) {
    #|        const result = filterNode(this, c);
    #|        if (result === NodeFilter.FILTER_ACCEPT) return c;
    #|        if (result === NodeFilter.FILTER_SKIP) {
    #|          const child = this._child(c, forward);
    #|          if (child) return child;
    #|        }
    #|      }
    #|      return null;
    #|    }
    #|    firstChild() { const c = this._child(this.currentNode, true); return c ? this.currentNode = c : null; }
    #|    lastChild() { const c = this._child(this.currentNode, false); return c ? this.currentNode = c : null; }
    #|    _sibling(forward) {
    #|      let node = this.currentNode;
    #|      while (node && node !== this.root) {
    #|        const s = forward ? node.nextSibling : node.previousSibling;
    #|        if (!s) {
    #|          node = node.parentNode;
    #|          if (node && filterNode(this, node) === NodeFilter.FILTER_ACCEPT) return null;
    #|          continue;
    #|        }
    #|        const result = filterNode(this, s);
    #|        if (result === NodeFilter.FILTER_ACCEPT) return this.currentNode = s;
    #|        if (result === NodeFilter.FILTER_SKIP) {
    #|          const child = this._child(s, forward);
    #|          if (child) return this.currentNode = child;
    #|        }
    #|        node = s;
    #|      }
    #|      return null;
    #|    }
    #|    nextSibling() { return this._sibling(true); }
    #|    previousSibling() { return this._sibling(false); }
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
    #|      this.currentScript = null;
    #|      this.adoptedStyleSheets = [];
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
    #|      if (t === 'fieldset') return new HTMLFieldSetElement(t);
    #|      if (t === 'optgroup') return new HTMLOptGroupElement(t);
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
    #|    querySelector(sel) { return selectNodes(this, sel, true); }
    #|    querySelectorAll(sel) { return selectNodes(this, sel, false); }
    #|    getElementsByTagName(tag) {
    #|      const target = String(tag);
    #|      const targetLower = target.toLowerCase();
    #|      const out = [];
    #|      if (this.documentElement && (target === '*' || this.documentElement.localName === targetLower)) {
    #|        out.push(this.documentElement);
    #|      }
    #|      return out.concat(this.documentElement.getElementsByTagName(tag));
    #|    }
    #|    getElementsByTagNameNS(ns, tag) {
    #|      const targetNs = ns == null ? null : String(ns);
    #|      const targetLocal = String(tag);
    #|      const out = [];
    #|      if (this.documentElement && (targetNs === '*' || targetNs === null || this.documentElement.namespaceURI === targetNs) && (targetLocal === '*' || this.documentElement.localName === targetLocal)) {
    #|        out.push(this.documentElement);
    #|      }
    #|      return out.concat(this.documentElement.getElementsByTagNameNS(ns, tag));
    #|    }
    #|    getElementsByClassName(cls) { return this.documentElement.getElementsByClassName(cls); }
    #|    getElementsByName(name) {
    #|      const target = String(name);
    #|      return this.querySelectorAll('*').filter(el => el.getAttribute('name') === target);
    #|    }
    #|    get children() { return this.documentElement ? [this.documentElement] : []; }
    #|    get childElementCount() { return this.documentElement ? 1 : 0; }
    #|    get firstElementChild() { return this.documentElement || null; }
    #|    get lastElementChild() { return this.documentElement || null; }
    #|    get scripts() { return this.getElementsByTagName('script'); }
    #|    get links() { return this.querySelectorAll('a'); }
    #|    get images() { return this.getElementsByTagName('img'); }
    #|    get forms() { return this.getElementsByTagName('form'); }
    #|    get compatMode() { return 'CSS1Compat'; }
    #|    get characterSet() { return 'UTF-8'; }
    #|    get charset() { return 'UTF-8'; }
    #|    get URL() { return this._url ?? (g.location ? g.location.href : 'about:blank'); }
    #|    set URL(v) { this._url = String(v ?? ''); }
    #|    get documentURI() { return this.URL; }
    #|    set documentURI(v) { this._url = String(v ?? ''); }
    #|    get cookie() { return this._cookie || ''; }
    #|    set cookie(v) { this._cookie = String(v ?? ''); }
    #|    get implementation() {
    #|      return {
    #|        hasFeature() { return true; },
    #|        createHTMLDocument(title) {
    #|          const d = new Document();
    #|          if (title != null) d.title = String(title);
    #|          return d;
    #|        },
    #|      };
    #|    }
    #|    createTreeWalker(root, mask, filter) { return new TreeWalker(root, mask, filter); }
    #|    createNodeIterator(root, mask, filter) { return new NodeIterator(root, mask, filter); }
    #|    elementFromPoint(x, y) { return elementsAt(this, x, y, false)[0] ?? null; }
    #|    elementsFromPoint(x, y) { return elementsAt(this, x, y, true); }
    #|    get styleSheets() { return this.querySelectorAll('style').map(el => el.sheet); }
    #|    queryCommandSupported() { return false; }
    #|    execCommand() { return false; }
    #|    get defaultView() { return g; }
    #|  }
    #|  class MessagePort {
    #|    constructor() { this.onmessage = null; this._peer = null; }
    #|    postMessage(data) {
    #|      const peer = this._peer;
    #|      if (peer && typeof peer.onmessage === 'function') {
    #|        setTimeout(() => { if (typeof peer.onmessage === 'function') peer.onmessage({ data }); }, 0);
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
    #|  // Observing a mounted node requests a first size even if it changes
    #|  // no DOM or style. Keep this separate from the geometry revision so
    #|  // a new subscriber need not invalidate synchronous layout reads.
    #|  let queuedSize = false;
    #|  function needsInitialSize() {
    #|    if (!queuedSize) return false;
    #|    for (const observer of observers) {
    #|      for (const [el, last] of observer._targets) {
    #|        if (last.inlineSize === undefined && el.isConnected) return true;
    #|      }
    #|    }
    #|    queuedSize = false;
    #|    return false;
    #|  }
    #|  class ResizeObserver {
    #|    constructor(cb) { this._cb = cb; this._targets = new Map(); }
    #|    observe(el, options) {
    #|      liveSnapshot = null;
    #|      const box = options?.box === 'border-box' ? 'border-box' : 'content-box';
    #|      observers.add(this);
    #|      if (this._targets.get(el)?.box !== box) {
    #|        this._targets.set(el, {box});
    #|        if (el.isConnected) queuedSize = true;
    #|      }
    #|    }
    #|    unobserve(el) { liveSnapshot = null; this._targets.delete(el); if (!this._targets.size) observers.delete(this); }
    #|    disconnect() { liveSnapshot = null; this._targets.clear(); observers.delete(this); }
    #|  }
    #|  g.__emoonDeliverSizes = rows => {
    #|    const measured = new Map();
    #|    for (const [id,x,y,width,height,clientWidth = width,metrics] of rows) {
    #|      // Cloned controls can share an author ID. An old measurement
    #|      // must never fall through to a different node bearing that ID.
    #|      const el = metrics?.uid == null ? g.__emoonHitTarget(id) : layoutTargets.uids?.get(metrics.uid);
    #|      if (!el || el.getRootNode() !== document) continue;
    #|      measured.set(el, metrics);
    #|      el._clientWidth = clientWidth;
    #|      el._clientHeight = metrics?.clientHeight ?? height;
    #|      const [w, h] = metrics?.layout ?? [width, height];
    #|      el._borderSize = {width: w, height: h};
    #|      el._needsMeasure = false;
    #|      el._layoutRect = {x,y,width,height,top:y,left:x,right:x+width,bottom:y+height};
    #|    }
    #|    let changed = false;
    #|    for (const observer of [...observers]) {
    #|      const entries = [];
    #|      for (const [target, prev] of observer._targets) {
    #|        // A target observed during this pass can have a cached rectangle
    #|        // from a previous mount. Wait for its new measurement.
    #|        if (!measured.has(target) || target.getRootNode() !== document) continue;
    #|        const {width,height} = target._borderSize;
    #|        const metrics = measured.get(target);
    #|        const [x,y,w,h] = metrics?.content ?? [0,0,target._clientWidth,height];
    #|        const size = (a, b) => metrics?.vertical
    #|          ? {inlineSize:b,blockSize:a} : {inlineSize:a,blockSize:b};
    #|        const border = size(width, height), content = size(w, h);
    #|        const current = prev.box === 'border-box' ? border : content;
    #|        if (prev.inlineSize === current.inlineSize && prev.blockSize === current.blockSize) continue;
    #|        observer._targets.set(target, {box:prev.box, ...current});
    #|        entries.push({target,borderBoxSize:[border],contentBoxSize:[content],
    #|          contentRect:{x,y,width:w,height:h,top:y,left:x,right:x+w,bottom:y+h}});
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
    #|  g.__emoonRunTimers = (frame = null) => {
    #|    const now = Date.now();
    #|    let ran = false;
    #|    if (!frame) {
    #|      ran = pendingMove !== null && pendingMove !== domRevision;
    #|      pendingMove = null;
    #|    }
    #|    // Several deadlines can expire while a frame is being laid out.
    #|    // Take a stable snapshot in deadline order. An earlier callback may
    #|    // still cancel another due timer or queue work for the next turn.
    #|    const due = [];
    #|    for (const entry of __timerState.timers) {
    #|      if (entry[1].due <= now && (!frame || entry[0] <= frame[1])) due.push(entry);
    #|    }
    #|    // A normal pump owns already-due work. At a frame boundary,
    #|    // catch up only if a deadline actually passed during layout.
    #|    // Keep older due callbacks in order and leave tasks registered
    #|    // by observers on this pass for a later turn.
    #|    if (frame && !due.some(([, timer]) => timer.due > frame[0])) return false;
    #|    due.sort((a, b) => a[1].due - b[1].due);
    #|    for (const [id, timer] of due) {
    #|      if (!__timerState.timers.has(id)) continue;
    #|      if (timer.interval === null) __timerState.timers.delete(id);
    #|      else timer.due = now + timer.interval;
    #|      ran = true;
    #|      timer.fn(...timer.args);
    #|    }
    #|    return ran || (!frame && needsInitialSize());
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
    #|  // Authors can use the same names as generated click and measurement
    #|  // targets, including later in the document or in an omitted head.
    #|  // Gather their IDs lazily once per serialization, not once per key.
    #|  function layoutAuthorIds(targets) {
    #|    if (targets.authorIds) return targets.authorIds;
    #|    const ids = new Set();
    #|    function visit(node) {
    #|      if (node.nodeType === 1) {
    #|        const id = node.id;
    #|        if (id) ids.add(id);
    #|      }
    #|      for (const child of node.childNodes) visit(child);
    #|    }
    #|    visit(document.documentElement);
    #|    targets.authorIds = ids;
    #|    return ids;
    #|  }
    #|  function serializeNode(n, targets) {
    #|    if (n.nodeType === 3) return escapeHtml(n.data);
    #|    if (n.nodeType !== 1) return '';
    #|    if (targets && targets.styles) {
    #|      if (n === document.head) return '<head></head>';
    #|      if (isSheetNode(n) || n.localName === 'script') return '';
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
    #|      const ids = layoutAuthorIds(targets);
    #|      let key;
    #|      if (observed) {
    #|        key = 'emoonMeasure' + n._uid;
    #|        while (ids.has(key)) key += '_';
    #|        targets.measures.push(key);
    #|      } else do { key = 'emoonHit' + (++targets.serial); } while (ids.has(key));
    #|      targets.set(key, n);
    #|      attrs += ` id="${key}"`;
    #|    }
    #|    if (observed && n.id) targets.measures.push(n.id);
    #|    if (observed) targets.measureUids.push(n === document.documentElement || n === document.body ? null : n._uid);
    #|    // appendChild can put a block under a paragraph. Reparsing its outerHTML
    #|    // would implicitly close the paragraph, detach the child and add a stray
    #|    // empty paragraph. Use a neutral tag only on the private layout wire.
    #|    // The typed DOM id distinguishes it from an author's custom element.
    #|    const paragraph = targets?.uids && n.localName === 'p' && n.childNodes.some(c => c.nodeType === 1);
    #|    if (targets?.uids && n !== document.documentElement && n !== document.body) {
    #|      targets.uids.set(n._uid, n);
    #|      // A clone can be measured repeatedly before it enters the live
    #|      // layout. Once committed, both it and its source have real boxes.
    #|      // Keep detached copies pending and ignore private measurements.
    #|      if (!targets.query) {
    #|        cloned.delete(n);
    #|        cloneSources.delete(n);
    #|      }
    #|      attrs += ' data-crater-domid="' + (paragraph ? 'p:' : '') + n._uid + '"';
    #|    }
    #|    if (targets?.uids && hovered.has(n)) attrs += ' data-emoon-hover=""';
    #|    if (targets && n === document.activeElement && n !== document.body) attrs += ' data-emoon-focus=""';
    #|    const password = n.localName === 'input' && n.type === 'password';
    #|    for (const [k, v] of n.attributes.entries()) {
    #|      if (targets && k === 'data-emoon-focus') continue;
    #|      if (targets?.uids && (k === 'data-crater-domid' || k === 'data-emoon-hover')) continue;
    #|      if ((targets?.uids || (targets && password)) && n.localName === 'input' && k === 'value') continue;
    #|      if (anonymous && k === 'id') continue;
    #|      if (k !== 'style') attrs += ` ${k}="${escapeAttr(v)}"`;
    #|    }
    #|    let css = n.style.cssText;
    #|    // Crater omits invisible boxes from paint. Keep them in the private
    #|    // measurement tree; display:none still suppresses layout.
    #|    if (targets?.query && targets.forceVisibility && (cloned.has(n) || targets.chain.has(n))) css += ';visibility:visible!important';
    #|    // Legacy serialization has no UID table. Live snapshots reserve the
    #|    // caret line in native layout after CSS has tested :empty.
    #|    if (targets && !targets.uids && !n.childNodes.length && n.hasAttribute('contenteditable') && n.isContentEditable) {
    #|      // Reserve a line without overriding the author's min-height.
    #|      if (css) attrs += ` style="${escapeAttr(css)}"`;
    #|      return `<${n.localName}${attrs}>\u200b</${n.localName}>`;
    #|    }
    #|    if (css) attrs += ` style="${escapeAttr(css)}"`;
    #|    // input is void. Its current value is part of the replaced control,
    #|    // never a text node in the parent's layout or accessibility text.
    #|    if (n.localName === 'input' && (targets?.uids || password)) {
    #|      if (targets && (n.value || n.hasAttribute('value'))) {
    #|        // Only the mask length is needed to paint password fields.
    #|        const value = password ? n.value.replace(/[\s\S]/gu, '*') : n.value;
    #|        attrs += ' value="' + escapeAttr(value) + '"';
    #|      }
    #|      return '<input' + attrs + '>';
    #|    }
    #|    if (n.localName === 'input' || n.localName === 'textarea') {
    #|      return `<${n.localName}${attrs}>${escapeHtml(n.value)}</${n.localName}>`;
    #|    }
    #|    const tag = paragraph ? 'emoon-p' : n.localName;
    #|    return `<${tag}${attrs}>${n.childNodes.map(c => serializeNode(c, targets)).join('')}</${tag}>`;
    #|  }
    #|  const VOID_TAGS = new Set(['area','base','br','col','embed','hr','img','input','link','meta','param','source','track','wbr']);
    #|  function decodeEntities(s) {
    #|    return String(s).replace(/&(amp|lt|gt|quot|#39|nbsp);/g, (_, e) => ({
    #|      amp: '&', lt: '<', gt: '>', quot: '"', '#39': "'", nbsp: '\u00a0',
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
    #|          if (tag === 'style') {
    #|            const el = document.createElement(tag);
    #|            for (const [ak, av] of Object.entries(attrs)) el.setAttribute(ak.toLowerCase(), av);
    #|            const text = endMatch ? rest.slice(0, endMatch.index) : rest;
    #|            if (text) el.appendChild(new Text(text));
    #|            top().appendChild(el);
    #|          }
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
    #|      if (tag === 'head' || tag === 'meta') continue;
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
    #|  let navigationSheets = new WeakMap();
    #|  let orderedStyles = false;
    #|  g.__emoonSetBodyHtml = (html, slots) => {
    #|    clearChildren(document.head);
    #|    clearChildren(document.body);
    #|    if (!document.contains(document.activeElement)) document.activeElement = document.body;
    #|    if (selectionSingleton) selectionSingleton.removeAllRanges();
    #|    const src = String(html || '');
    #|    const headMatch = /<head\b[^>]*>([\s\S]*?)<\/head>/i.exec(src);
    #|    if (headMatch) {
    #|      // Module scripts are evaluated by the host with currentScript=null.
    #|      // Their inert DOM nodes still belong to document.scripts.
    #|      const headTags = /<!--[\s\S]*?-->|<(style|script)\b([^>]*)>([\s\S]*?)<\/\1\s*>|<(link)\b([^>]*)>/gi;
    #|      let sm;
    #|      while ((sm = headTags.exec(headMatch[1])) !== null) {
    #|        if (!sm[1] && !sm[4]) continue;
    #|        const el = document.createElement(sm[1] || sm[4]);
    #|        const attrRe = /([^\s=\/]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+)))?/g;
    #|        let am;
    #|        while ((am = attrRe.exec(sm[2] ?? sm[5])) !== null) {
    #|          el.setAttribute(am[1].toLowerCase(), decodeEntities(am[2] ?? am[3] ?? am[4] ?? ''));
    #|        }
    #|        if (el.localName === 'script') {
    #|          if (el.getAttribute('type')?.trim().toLowerCase() !== 'module') continue;
    #|          el._emoonEvaluated = true;
    #|        }
    #|        if (sm[3]) el.appendChild(new Text(sm[3]));
    #|        document.head.appendChild(el);
    #|      }
    #|    }
    #|    const bodyMatch = /<body\b[^>]*>[\s\S]*?<\/body>/i.exec(src);
    #|    const root = /^\s*(?:<!doctype[^>]*>\s*)?(<html\b[^>]*>)/i.exec(src);
    #|    initializingDocument = true;
    #|    const body = bodyMatch ? (root?.[1] || '') + bodyMatch[0] : (headMatch ? src.replace(headMatch[0], '') : src);
    #|    try { parseInto(document.body, body); }
    #|    finally { initializingDocument = false; }
    #|    // Bind by identity once. Moving a node moves its source, while a
    #|    // clone owns its text. Keep the original baseline on parser mismatch.
    #|    const nodes = document.querySelectorAll('style,link');
    #|    orderedStyles = Array.isArray(slots) && nodes.length > 0 && nodes.length === slots.length &&
    #|      nodes.every((el,i) => slots[i]?.[0] === el.localName && Number.isInteger(slots[i][1]));
    #|    navigationSheets = new WeakMap();
    #|    nodes.forEach((el,i) => navigationSheets.set(el, {
    #|      slot: orderedStyles ? slots[i][1] : -1, text: el.textContent, media: el.media, href: el.href,
    #|    }));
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
    #|  g.SubmitEvent = SubmitEvent;
    #|  g.CustomEvent = CustomEvent;
    #|  g.UIEvent = UIEvent;
    #|  g.MouseEvent = MouseEvent;
    #|  g.KeyboardEvent = KeyboardEvent;
    #|  g.InputEvent = InputEvent;
    #|  g.CompositionEvent = CompositionEvent;
    #|  g.FocusEvent = FocusEvent;
    #|  g.PointerEvent = PointerEvent;
    #|  g.WheelEvent = WheelEvent;
    #|  g.ClipboardEvent = ClipboardEvent;
    #|  g.DragEvent = DragEvent;
    #|  g.MessageEvent = MessageEvent;
    #|  g.ErrorEvent = ErrorEvent;
    #|  g.PromiseRejectionEvent = PromiseRejectionEvent;
    #|  g.StorageEvent = StorageEvent;
    #|  g.DOMRect = DOMRect;
    #|  g.CSSStyleSheet = CSSStyleSheet;
    #|  g.devicePixelRatio = g.devicePixelRatio || 1;
    #|  if (typeof g.innerWidth !== 'number') g.innerWidth = 1280;
    #|  if (typeof g.innerHeight !== 'number') g.innerHeight = 800;
    #|  if (typeof g.outerWidth !== 'number') g.outerWidth = g.innerWidth;
    #|  if (typeof g.outerHeight !== 'number') g.outerHeight = g.innerHeight;
    #|  // Window aliases and scrollingElement always read the same clamped
    #|  // offset, including between an assignment and the next live frame.
    #|  for (const [name, key] of [['scrollX', 'scrollLeft'], ['pageXOffset', 'scrollLeft'],
    #|    ['scrollY', 'scrollTop'], ['pageYOffset', 'scrollTop']]) {
    #|    Object.defineProperty(g, name, {
    #|      configurable: true, enumerable: true, get: () => document.documentElement[key],
    #|    });
    #|  }
    #|  g.scroll = g.scrollTo = (...args) => document.documentElement.scrollTo(...args);
    #|  g.scrollBy = (...args) => document.documentElement.scrollBy(...args);
    #|  Object.defineProperty(document, 'scrollingElement', {get: () => document.documentElement});
    #|  g.screen = g.screen || { width: 1280, height: 800, availWidth: 1280, availHeight: 800, colorDepth: 24, pixelDepth: 24 };
    #|  g.history = g.history || { length: 1, state: null, pushState() {}, replaceState() {}, back() {}, forward() {}, go() {} };
    #|  g.CSS = g.CSS || { supports() { return false; }, escape(s) { return String(s); } };
    #|  g.Image = HTMLImageElement;
    #|  g.NodeList = Array;
    #|  g.HTMLCollection = Array;
    #|  g.DOMParser = class DOMParser {
    #|    parseFromString(str) {
    #|      const doc = new Document();
    #|      parseInto(doc.body, String(str || ''));
    #|      return doc;
    #|    }
    #|  };
    #|  g.FileReader = class FileReader extends EventTarget {
    #|    constructor() { super(); this.readyState = 0; this.result = null; this.onload = null; this.onerror = null; }
    #|    readAsText(blob) {
    #|      Promise.resolve().then(() => {
    #|        this.readyState = 2;
    #|        this.result = blob && typeof blob._text === 'string' ? blob._text : String(blob ?? '');
    #|        if (typeof this.onload === 'function') this.onload(new Event('load'));
    #|        this.dispatchEvent(new Event('load'));
    #|      });
    #|    }
    #|    readAsDataURL(blob) { this.readAsText(blob); }
    #|    readAsArrayBuffer() {
    #|      Promise.resolve().then(() => {
    #|        this.readyState = 2;
    #|        this.result = new ArrayBuffer(0);
    #|        if (typeof this.onload === 'function') this.onload(new Event('load'));
    #|        this.dispatchEvent(new Event('load'));
    #|      });
    #|    }
    #|  };
    #|  if (typeof g.Blob !== 'function') {
    #|    g.Blob = class Blob {
    #|      constructor(parts = [], opts = {}) {
    #|        this._text = Array.isArray(parts) ? parts.map(p => (p && typeof p._text === 'string') ? p._text : String(p ?? '')).join('') : '';
    #|        this.type = String(opts?.type || '');
    #|        this.size = this._text.length;
    #|      }
    #|      text() { return Promise.resolve(this._text); }
    #|      arrayBuffer() { return Promise.resolve(new Uint8Array([...this._text].map(c => c.charCodeAt(0) & 0xff)).buffer); }
    #|      slice(start = 0, end = this.size, type = '') { return new g.Blob([this._text.slice(start, end)], { type }); }
    #|    };
    #|  }
    #|  if (typeof g.btoa !== 'function') {
    #|    const B64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    #|    g.btoa = (str) => {
    #|      const s = String(str);
    #|      let out = '';
    #|      for (let i = 0; i < s.length; i += 3) {
    #|        const a = s.charCodeAt(i) & 0xff;
    #|        const b = i + 1 < s.length ? s.charCodeAt(i + 1) & 0xff : 0;
    #|        const c = i + 2 < s.length ? s.charCodeAt(i + 2) & 0xff : 0;
    #|        out += B64[a >> 2] + B64[((a & 3) << 4) | (b >> 4)] + (i + 1 < s.length ? B64[((b & 15) << 2) | (c >> 6)] : '=') + (i + 2 < s.length ? B64[c & 63] : '=');
    #|      }
    #|      return out;
    #|    };
    #|  }
    #|  if (typeof g.atob !== 'function') {
    #|    const B64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    #|    g.atob = (str) => {
    #|      const s = String(str).replace(/[\s=]+/g, '');
    #|      let out = '';
    #|      for (let i = 0; i < s.length; i += 4) {
    #|        const a = B64.indexOf(s[i]), b = B64.indexOf(s[i + 1]);
    #|        const c = i + 2 < s.length ? B64.indexOf(s[i + 2]) : -1;
    #|        const d = i + 3 < s.length ? B64.indexOf(s[i + 3]) : -1;
    #|        out += String.fromCharCode((a << 2) | (b >> 4));
    #|        if (c >= 0) out += String.fromCharCode(((b & 15) << 4) | (c >> 2));
    #|        if (d >= 0) out += String.fromCharCode(((c & 3) << 6) | d);
    #|      }
    #|      return out;
    #|    };
    #|  }
    #|  if (!g.crypto) {
    #|    g.crypto = {
    #|      getRandomValues(arr) {
    #|        for (let i = 0; i < arr.length; i++) arr[i] = Math.floor(Math.random() * 256);
    #|        return arr;
    #|      },
    #|      randomUUID() {
    #|        return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, c => {
    #|          const r = Math.floor(Math.random() * 16);
    #|          return (c === 'x' ? r : (r & 3) | 8).toString(16);
    #|        });
    #|      },
    #|    };
    #|  }
    #|  g.requestIdleCallback = g.requestIdleCallback || ((cb) => g.setTimeout(() => cb({ didTimeout: false, timeRemaining: () => 50 }), 0));
    #|  g.cancelIdleCallback = g.cancelIdleCallback || ((id) => g.clearTimeout(id));
    #|  class Worker extends EventTarget {
    #|    constructor(url, opts = {}) {
    #|      super();
    #|      this._url = String(url || '');
    #|      this._opts = opts;
    #|      this.onmessage = null;
    #|      this.onerror = null;
    #|    }
    #|    postMessage() {}
    #|    terminate() {}
    #|  }
    #|  const broadcastChannels = new Map();
    #|  class BroadcastChannel extends EventTarget {
    #|    constructor(name) {
    #|      super();
    #|      this.name = String(name);
    #|      this.onmessage = null;
    #|      this.onmessageerror = null;
    #|      this._closed = false;
    #|      if (!broadcastChannels.has(this.name)) broadcastChannels.set(this.name, new Set());
    #|      broadcastChannels.get(this.name).add(this);
    #|    }
    #|    postMessage(data) {
    #|      if (this._closed) throw new Error('InvalidStateError: BroadcastChannel is closed');
    #|      const peers = broadcastChannels.get(this.name);
    #|      if (!peers) return;
    #|      for (const peer of [...peers]) {
    #|        if (peer === this || peer._closed) continue;
    #|        Promise.resolve().then(() => {
    #|          if (peer._closed) return;
    #|          const ev = new MessageEvent('message', { data });
    #|          if (typeof peer.onmessage === 'function') peer.onmessage(ev);
    #|          peer.dispatchEvent(ev);
    #|        });
    #|      }
    #|    }
    #|    close() {
    #|      if (this._closed) return;
    #|      this._closed = true;
    #|      const peers = broadcastChannels.get(this.name);
    #|      if (peers) {
    #|        peers.delete(this);
    #|        if (peers.size === 0) broadcastChannels.delete(this.name);
    #|      }
    #|    }
    #|  }
    #|  g.BroadcastChannel = BroadcastChannel;
    #|  if (typeof g.structuredClone !== 'function') {
    #|    g.structuredClone = (value) => {
    #|      if (value === null || typeof value !== 'object') return value;
    #|      try { return JSON.parse(JSON.stringify(value)); } catch { return value; }
    #|    };
    #|  }
    #|  if (!g.customElements) {
    #|    const registry = new Map();
    #|    g.customElements = {
    #|      define(name, ctor) { registry.set(String(name).toLowerCase(), ctor); },
    #|      get(name) { return registry.get(String(name).toLowerCase()); },
    #|      whenDefined(name) { return Promise.resolve(registry.get(String(name).toLowerCase())); },
    #|      upgrade() {},
    #|    };
    #|  }
    #|  class XMLHttpRequest extends EventTarget {
    #|    constructor() {
    #|      super();
    #|      this.readyState = 0;
    #|      this.status = 0;
    #|      this.statusText = '';
    #|      this.responseText = '';
    #|      this.response = '';
    #|      this.responseType = '';
    #|      this.onreadystatechange = null;
    #|      this.onload = null;
    #|      this.onerror = null;
    #|      this.onloadend = null;
    #|      this.onabort = null;
    #|      this._headers = new Map();
    #|      this._responseHeaders = new Map();
    #|      this._aborted = false;
    #|    }
    #|    open(method, url) {
    #|      this._method = String(method || 'GET').toUpperCase();
    #|      this._url = String(url || '');
    #|      this._aborted = false;
    #|      this._responseHeaders.clear();
    #|      this.readyState = 1;
    #|      if (typeof this.onreadystatechange === 'function') this.onreadystatechange(new Event('readystatechange'));
    #|      this.dispatchEvent(new Event('readystatechange'));
    #|    }
    #|    setRequestHeader(k, v) { this._headers.set(String(k).toLowerCase(), String(v)); }
    #|    getResponseHeader(k) { return this._responseHeaders.get(String(k).toLowerCase()) ?? null; }
    #|    getAllResponseHeaders() {
    #|      return [...this._responseHeaders.entries()].map(([k, v]) => `${k}: ${v}`).join('\r\n');
    #|    }
    #|    overrideMimeType() {}
    #|    abort() {
    #|      this._aborted = true;
    #|      this.readyState = 0;
    #|      if (typeof this.onabort === 'function') this.onabort(new Event('abort'));
    #|      this.dispatchEvent(new Event('abort'));
    #|    }
    #|    send(body) {
    #|      if (typeof g.fetch !== 'function') {
    #|        Promise.resolve().then(() => {
    #|          if (this._aborted) return;
    #|          this.readyState = 4;
    #|          if (typeof this.onreadystatechange === 'function') this.onreadystatechange(new Event('readystatechange'));
    #|          this.dispatchEvent(new Event('readystatechange'));
    #|          if (typeof this.onerror === 'function') this.onerror(new Event('error'));
    #|          this.dispatchEvent(new Event('error'));
    #|          if (typeof this.onloadend === 'function') this.onloadend(new Event('loadend'));
    #|          this.dispatchEvent(new Event('loadend'));
    #|        });
    #|        return;
    #|      }
    #|      const headers = Object.fromEntries(this._headers);
    #|      const opts = { method: this._method || 'GET', headers };
    #|      if (body !== undefined && body !== null && opts.method !== 'GET' && opts.method !== 'HEAD') {
    #|        opts.body = body;
    #|      }
    #|      g.fetch(this._url, opts).then(async (res) => {
    #|        if (this._aborted) return;
    #|        this.status = res.status;
    #|        this.statusText = res.statusText || '';
    #|        if (res.headers && typeof res.headers.forEach === 'function') {
    #|          res.headers.forEach((v, k) => this._responseHeaders.set(String(k).toLowerCase(), String(v)));
    #|        }
    #|        this.readyState = 2;
    #|        if (typeof this.onreadystatechange === 'function') this.onreadystatechange(new Event('readystatechange'));
    #|        this.dispatchEvent(new Event('readystatechange'));
    #|        const rt = String(this.responseType || '').toLowerCase();
    #|        if (rt === 'arraybuffer') {
    #|          this.response = await res.arrayBuffer();
    #|          this.responseText = '';
    #|        } else {
    #|          const text = await res.text();
    #|          this.responseText = text;
    #|          if (rt === 'json') {
    #|            try { this.response = JSON.parse(text); } catch { this.response = null; }
    #|          } else {
    #|            this.response = text;
    #|          }
    #|        }
    #|        if (this._aborted) return;
    #|        this.readyState = 4;
    #|        if (typeof this.onreadystatechange === 'function') this.onreadystatechange(new Event('readystatechange'));
    #|        this.dispatchEvent(new Event('readystatechange'));
    #|        if (typeof this.onload === 'function') this.onload(new Event('load'));
    #|        this.dispatchEvent(new Event('load'));
    #|        if (typeof this.onloadend === 'function') this.onloadend(new Event('loadend'));
    #|        this.dispatchEvent(new Event('loadend'));
    #|      }).catch(() => {
    #|        if (this._aborted) return;
    #|        this.readyState = 4;
    #|        if (typeof this.onreadystatechange === 'function') this.onreadystatechange(new Event('readystatechange'));
    #|        this.dispatchEvent(new Event('readystatechange'));
    #|        if (typeof this.onerror === 'function') this.onerror(new Event('error'));
    #|        this.dispatchEvent(new Event('error'));
    #|        if (typeof this.onloadend === 'function') this.onloadend(new Event('loadend'));
    #|        this.dispatchEvent(new Event('loadend'));
    #|      });
    #|    }
    #|  }
    #|  XMLHttpRequest.UNSENT = 0;
    #|  XMLHttpRequest.OPENED = 1;
    #|  XMLHttpRequest.HEADERS_RECEIVED = 2;
    #|  XMLHttpRequest.LOADING = 3;
    #|  XMLHttpRequest.DONE = 4;
    #|  g.Worker = Worker;
    #|  g.XMLHttpRequest = XMLHttpRequest;
    #|  g.EventTarget = EventTarget;
    #|  g.Node = Node;
    #|  g.NodeFilter = NodeFilter;
    #|  g.TreeWalker = TreeWalker;
    #|  g.NodeIterator = NodeIterator;
    #|  g.Document = Document;
    #|  g.HTMLDocument = Document;
    #|  g.Element = Element;
    #|  g.HTMLElement = HTMLElement;
    #|  g.HTMLIFrameElement = HTMLIFrameElement;
    #|  g.HTMLSelectElement = HTMLSelectElement;
    #|  g.HTMLFieldSetElement = HTMLFieldSetElement;
    #|  g.HTMLOptGroupElement = HTMLOptGroupElement;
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
    #|  // Unlike ordinary JS records, DOM nodes and NamedNodeMap are branded
    #|  // platform objects. Reactive libraries use this to preserve identity.
    #|  for (const ctor of [Node, Document, Element, HTMLElement, HTMLIFrameElement, HTMLSelectElement,
    #|      HTMLButtonElement, HTMLAnchorElement, HTMLFormElement, HTMLImageElement, HTMLOptionElement,
    #|      HTMLFieldSetElement, HTMLOptGroupElement,
    #|      HTMLScriptElement, HTMLStyleElement, HTMLLinkElement, HTMLDivElement, HTMLSpanElement,
    #|      HTMLHeadingElement, HTMLParagraphElement, HTMLCanvasElement, SVGElement, HTMLInputElement,
    #|      HTMLTextAreaElement, Text, Comment, DocumentFragment, Range, StaticRange, Selection]) {
    #|    Object.defineProperty(ctor.prototype, Symbol.toStringTag, {value: ctor.name, configurable: true});
    #|  }
    #|  g.NamedNodeMap = AttributeMap;
    #|  Object.defineProperty(AttributeMap.prototype, Symbol.toStringTag, {value: 'NamedNodeMap', configurable: true});
    #|  g.getSelection = () => selectionSingleton;
    #|  g.MessageChannel = MessageChannel;
    #|  g.MessagePort = MessagePort;
    #|  g.MutationObserver = MutationObserver;
    #|  g.ResizeObserver = ResizeObserver;
    #|  g.IntersectionObserver = IntersectionObserver;
    #|  g.localStorage = createStorage();
    #|  g.sessionStorage = createStorage();
    #|  g.navigator = {
    #|    userAgent: 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) emoon/0.2 Chrome/134.0.0.0 Electron/40.0.0 Safari/537.36',
    #|    language: 'en-US',
    #|    languages: ['en-US'],
    #|    platform: 'Linux x86_64',
    #|    vendor: '',
    #|    onLine: true,
    #|    hardwareConcurrency: 4,
    #|    maxTouchPoints: 0,
    #|    clipboard: { readText: async () => '', writeText: async () => {} },
    #|  };
    #|  g.location = { href: 'about:blank', origin: 'null', protocol: 'about:', pathname: 'blank', search: '', hash: '' };
    #|  const preferredScheme = 'dark';
    #|  function matchesMedia(media) {
    #|    return media.toLowerCase().split(',').some(q => {
    #|      const text = q.trim();
    #|      const negate = /^not\s+/.test(text);
    #|      const terms = text.replace(/^(?:only|not)\s+/, '').split(/\s+and\s+/);
    #|      const results = terms.map(term => {
    #|        if (term === 'screen' || term === 'all') return true;
    #|        if (term === 'print') return false;
    #|        const device = term.match(/^\(\s*(?:any-)?(hover|pointer)\s*(?::\s*([\w-]+)\s*)?\)$/);
    #|        if (device) return !device[2] || device[2] === (device[1] === 'hover' ? 'hover' : 'fine');
    #|        const scheme = term.match(/^\(\s*prefers-color-scheme\s*:\s*(light|dark)\s*\)$/);
    #|        if (scheme) return scheme[1] === preferredScheme;
    #|        const size = term.match(/^\(\s*(min-|max-)?(width|height)\s*:\s*(\d+(?:\.\d+)?)px\s*\)$/);
    #|        if (!size) return null;
    #|        const actual = size[2] === 'width' ? g.innerWidth : g.innerHeight;
    #|        const limit = Number(size[3]);
    #|        return size[1] === 'min-' ? actual >= limit : size[1] === 'max-' ? actual <= limit : actual === limit;
    #|      });
    #|      // Unsupported syntax is not a match, including under negation.
    #|      return !results.includes(null) && (negate ? !results.every(Boolean) : results.every(Boolean));
    #|    });
    #|  }
    #|  g.matchMedia = query => {
    #|    const media = String(query);
    #|    return {get matches() { return matchesMedia(media); },media,addEventListener() {}, removeEventListener() {}, addListener() {}, removeListener() {}};
    #|  };
    #|  g.getComputedStyle = (el) => {
    #|    const style = (el && el.style) ? el.style : createStyleObject(null);
    #|    const result = Object.create(style);
    #|    let visibility = '';
    #|    for (let p = el; p && !visibility; p = p.parentElement) visibility = p.style?.visibility;
    #|    Object.defineProperty(result, 'visibility', {value: visibility || 'visible', enumerable:true});
    #|    for (const key of ["paddingLeft", "paddingRight", "paddingTop", "paddingBottom", "columnGap", "rowGap"]) {
    #|      Object.defineProperty(result, key, {value: style[key] || "0px", enumerable:true});
    #|    }
    #|    return result;
    #|  };
    #|  g.performance = g.performance || {
    #|    now: () => Date.now(),
    #|    timeOrigin: Date.now(),
    #|    mark() {},
    #|    measure() {},
    #|    clearMarks() {},
    #|    clearMeasures() {},
    #|    getEntriesByName: () => [],
    #|    getEntriesByType: () => [],
    #|  };
    #|  if (!g.console || typeof g.console !== 'object') g.console = {};
    #|  for (const __lvl of ['log', 'info', 'warn', 'error', 'debug', 'trace']) {
    #|    if (typeof g.console[__lvl] !== 'function') g.console[__lvl] = function() {};
    #|  }
    #|  const hostLog = typeof g.__emoonRendererLog === 'function' ? g.__emoonRendererLog : null;
    #|  if (hostLog) {
    #|    const fmtArg = (a) => {
    #|      if (typeof a === 'string') return a;
    #|      if (a && typeof a === 'object') {
    #|        if (typeof a.stack === 'string' && a.stack) return a.stack;
    #|        if (typeof a.message === 'string' && (typeof a.name === 'string' || a instanceof Error)) return (a.name ? a.name + ': ' : '') + a.message;
    #|        try { const s = JSON.stringify(a); if (s !== undefined && s !== '{}') return s; } catch (_) {}
    #|      }
    #|      return String(a);
    #|    };
    #|    for (const level of ['log', 'info', 'warn', 'error', 'debug', 'trace']) {
    #|      g.console[level] = function(...args) {
    #|        try { hostLog(level + '\t' + args.map(fmtArg).join(' ')); } catch (_) {}
    #|      };
    #|    }
    #|  }
    #|  const rafTimers = new Map();
    #|  let rafNextId = 1;
    #|  g.requestAnimationFrame = (cb) => {
    #|    if (typeof cb !== 'function') throw new TypeError('requestAnimationFrame callback must be a function');
    #|    const rid = rafNextId++;
    #|    const handle = setTimeout(() => {
    #|      rafTimers.delete(rid);
    #|      try { cb(Date.now()); } catch (e) { try { g.console.error(e); } catch (_) {} }
    #|    }, 16);
    #|    rafTimers.set(rid, handle);
    #|    return rid;
    #|  };
    #|  g.cancelAnimationFrame = (rid) => {
    #|    const handle = rafTimers.get(rid);
    #|    if (handle !== undefined) { rafTimers.delete(rid); clearTimeout(handle); }
    #|  };
    #|  g.__emoonDispatchKey = (key, flags) => dispatchKeyboardKey(key, flags);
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
    #|  let measuredViewport = false, viewportPending = false;
    #|  let liveSnapshot = null;
    #|  let liveSnapshotPointer = null;
    #|  let liveSnapshotCount = 0;
    #|  g.__emoonLayoutSnapshot = (width, height) => {
    #|    const started = Date.now();
    #|    if (Number.isFinite(width) && Number.isFinite(height)) {
    #|      const changed = measuredViewport && (width !== g.innerWidth || height !== g.innerHeight);
    #|      g.innerWidth = width; g.innerHeight = height;
    #|      measuredViewport = true;
    #|      // A resize can reflow any descendant, even without a DOM change.
    #|      // Listeners run before the new frame and must not read the old boxes.
    #|      if (changed) {
    #|        viewportPending = true;
    #|        markDirty(document.documentElement);
    #|        g.dispatchEvent(new Event('resize'));
    #|      }
    #|    }
    #|    const initNeeded = needsInitialSize();
    #|    if (liveSnapshot && revision === published && !viewportPending && !initNeeded &&
    #|        scrollRequests.size === 0 && pointer === liveSnapshotPointer &&
    #|        (pendingMove === null || pendingMove === domRevision)) {
    #|      pendingMove = null;
    #|      const reused = { ...liveSnapshot, scrolls: [], pageMoved: false };
    #|      if (__timerState.timers.size) reused.timerFrame = [started, __timerState.nextId - 1];
    #|      else delete reused.timerFrame;
    #|      if (g.__emoonLayoutDiag === true && liveSnapshotCount < 3) { liveSnapshotCount++; try { g.console.debug('layoutSnapshot reuse ms=' + (Date.now() - started) + ' html=' + liveSnapshot.html.length + ' timers=' + __timerState.timers.size); } catch (_) {} }
    #|      return reused;
    #|    }
    #|    const snapshot = layoutSnapshot(null);
    #|    if (__timerState.timers.size) snapshot.timerFrame = [started, __timerState.nextId - 1];
    #|    liveSnapshot = snapshot;
    #|    liveSnapshotPointer = pointer;
    #|    liveSnapshotCount = 0;
    #|    if (g.__emoonLayoutDiag === true) { try { g.console.debug('layoutSnapshot full ms=' + (Date.now() - started) + ' html=' + snapshot.html.length + ' styles=' + snapshot.styles.length + ' measures=' + snapshot.measures.length + ' timers=' + __timerState.timers.size + ' queued=' + queuedSize); } catch (_) {} }
    #|    return snapshot;
    #|  };
    #|  function layoutSnapshot(query, forceVisibility = true, uids = new Map()) {
    #|    const targets = new Map();
    #|    targets.serial = 0;
    #|    targets.uids = uids;
    #|    const styles = targets.styles = [];
    #|    const measures = targets.measures = [];
    #|    const measureUids = targets.measureUids = [];
    #|    targets.watched = new Set();
    #|    targets.query = query;
    #|    targets.forceVisibility = forceVisibility;
    #|    if (query && query !== document.documentElement) {
    #|      // A body reveal uses its element type, without inserting an id
    #|      // that could change the cascade of body[id] in the private tree.
    #|      if (query !== document.body || forceVisibility) targets.watched.add(query);
    #|      targets.chain = new Set();
    #|      for (let p = query; p; p = p.parentElement) targets.chain.add(p);
    #|    }
    #|    for (const observer of observers) for (const el of observer._targets.keys()) targets.watched.add(el);
    #|    // Existing slots avoid serializing large CSS strings on every read.
    #|    // Only the navigation loader resolves URLs. Never fetch a new href here.
    #|    for (const el of document.querySelectorAll(orderedStyles ? 'style,link' : 'style')) {
    #|      const source = navigationSheets.get(el);
    #|      if (el.disabled || (el.type.trim() && el.type.trim().toLowerCase() !== 'text/css')) continue;
    #|      if (el.localName === 'link') {
    #|        if (source?.slot >= 0 && el.href === source.href && el.rel.toLowerCase().split(/\s+/).includes('stylesheet') &&
    #|            (el.media === source.media || !el.media.trim() || matchesMedia(el.media))) styles.push(source.slot);
    #|        continue;
    #|      }
    #|      const text = el.textContent;
    #|      const loaded = source?.slot >= 0 && source.text === text && source.media === el.media;
    #|      if (loaded) styles.push(source.slot);
    #|      if (el.media.trim() && !matchesMedia(el.media)) continue;
    #|      if (!loaded && (orderedStyles || !source) && text) styles.push(text);
    #|      if (el._sheet && el._sheet.cssRules.length > 0) {
    #|        styles.push(el._sheet.cssRules.map(r => r.cssText).join('\n'));
    #|      }
    #|    }
    #|    const sheets = orderedStyles ? { styles, orderedStyles } : { styles };
    #|    // Snapshots use the same standards mode as document.compatMode.
    #|    const html = '<!doctype html>' + serializeNode(document.documentElement, targets);
    #|    // Read raw assignments here. Calling the public getters during a
    #|    // measurement would recursively request another layout. Private reads
    #|    // copy the requests without consuming the next live notification.
    #|    const scrolls = [];
    #|    for (const el of scrollRequests) {
    #|      if (el.isConnected) scrolls.push([el === document.documentElement ? -1 : el._uid, el._scrollLeft, el._scrollTop]);
    #|    }
    #|    if (query === document.documentElement) return {html, ...sheets, scrolls, pageMoved, queryUid: -1};
    #|    // These two elements intentionally have no regular layout UID.
    #|    if (query === document.body && !forceVisibility)
    #|      return {html, ...sheets, scrolls, pageMoved, queryUid: -2};
    #|    if (query) {
    #|      const key = query.id || measures.find(k => targets.get(k) === query);
    #|      return {html, ...sheets, key, scrolls, pageMoved, queryUid: targets.uids.get(query._uid) === query ? query._uid : undefined};
    #|    }
    #|    targets.authorIds = null;
    #|    layoutTargets = targets;
    #|    published = revision;
    #|    // Only a live frame consumes subscriptions. A private read above
    #|    // has its own targets and never delivers observer callbacks.
    #|    queuedSize = false;
    #|    changedRoots = new WeakSet();
    #|    changedPaths = new WeakSet();
    #|    privateBox = null;
    #|    discardScratch();
    #|    scrollRequests.clear();
    #|    pendingMove = null;
    #|    const snapshot = {html, ...sheets, measures, measureUids, scrolls, pageMoved, pointer};
    #|    pageMoved = false;
    #|    return snapshot;
    #|  };
    #|  // Keep layout identities and the hovered ancestor chain private. A resize
    #|  // or scroll can change the target even when the mouse has not moved.
    #|  let pointer = null;
    #|  let pendingMove = null;
    #|  g.__emoonPointerAt = (uid, clientX, clientY, moved) => {
    #|    pointer = [clientX, clientY];
    #|    const target = uid === null ? null : layoutTargets.uids?.get(uid) || document.body;
    #|    const previous = [...hovered];
    #|    const next = [];
    #|    for (let node = target; node; node = node.parentElement) next.push(node);
    #|    let leave = previous.length, enter = next.length;
    #|    while (leave && enter && previous[leave - 1] === next[enter - 1]) { leave--; enter--; }
    #|    const changed = leave !== 0 || enter !== 0;
    #|    if (!changed && !moved) return false;
    #|    const before = domRevision;
    #|    const old = previous[0] || null;
    #|    const point = { clientX, clientY, view: g, buttons: 0 };
    #|    if (changed) {
    #|      hovered = new Set(next);
    #|      revision++;
    #|      discardScratch();
    #|      measured = null;
    #|      // Boundary events bubble only for over/out. A transition between
    #|      // siblings must not send leave or enter to their shared ancestors.
    #|      for (const kind of ['pointer', 'mouse']) {
    #|        const Ctor = kind === 'pointer' ? PointerEvent : MouseEvent;
    #|        const send = (el, suffix, relatedTarget, bubbles) => {
    #|          if (!el?.isConnected) return;
    #|          el.dispatchEvent(new Ctor(kind + suffix, {
    #|            ...point, relatedTarget, bubbles, cancelable: bubbles, composed: bubbles,
    #|            button: kind === 'pointer' ? -1 : 0,
    #|          }));
    #|        };
    #|        if (old !== target) send(old, 'out', target, true);
    #|        for (let i = 0; i < leave; i++) send(previous[i], 'leave', target, false);
    #|        if (old !== target) send(target, 'over', old, true);
    #|        for (let i = enter - 1; i >= 0; i--) send(next[i], 'enter', old, false);
    #|      }
    #|    }
    #|    if (moved && target?.isConnected) {
    #|      const options = { ...point, bubbles: true, cancelable: true, composed: true };
    #|      target.dispatchEvent(new PointerEvent('pointermove', { ...options, button: -1 }));
    #|      target.dispatchEvent(new MouseEvent('mousemove', options));
    #|      // A handler may queue a microtask. Avoid serializing and repainting
    #|      // the page for motion with no layout or content changes.
    #|      pendingMove = before;
    #|    }
    #|    return changed || before !== domRevision || needsInitialSize();
    #|  };
    #|  // Native window crossing is not an in-window hit test. Clear the
    #|  // stored point so a subsequent layout cannot revive stale hover.
    #|  g.__emoonPointerLeave = (clientX, clientY) => {
    #|    const changed = g.__emoonPointerAt(null, clientX, clientY, false);
    #|    pointer = null;
    #|    return changed;
    #|  };
    #|  g.__emoonPointerClick = (key, clientX, clientY, uid) => {
    #|    // The nearest named control wins. Anonymous areas still receive a
    #|    // bubbling click, including clicks used to dismiss a popup.
    #|    const el = key ? g.__emoonHitTarget(key) : layoutTargets.uids?.get(uid) || document.body;
    #|    if (!el) return false;
    #|    const init = { clientX, clientY, button: 0, buttons: 1, view: g, bubbles: true, cancelable: true, composed: true };
    #|    const mouse = el.dispatchEvent(new PointerEvent('pointerdown', init));
    #|    if (mouse) dispatchNativeMouse(el, new MouseEvent('mousedown', init));
    #|    init.buttons = 0;
    #|    el.dispatchEvent(new PointerEvent('pointerup', init));
    #|    if (mouse) dispatchNativeMouse(el, new MouseEvent('mouseup', init));
    #|    if (el.isConnected) dispatchNativeMouse(el, new PointerEvent('click', init));
    #|    return true;
    #|  };
    #|  g.__emoonWheel = (uid, clientX, clientY, deltaX, deltaY) => {
    #|    const target = layoutTargets.uids?.get(uid) || document.body;
    #|    return target.dispatchEvent(new WheelEvent('wheel', {
    #|      bubbles: true, cancelable: true, composed: true, clientX, clientY,
    #|      deltaX, deltaY, deltaMode: 0, view: g,
    #|    }));
    #|  };
    #|  let ports = new Set();
    #|  // Compare committed coordinates. Assignments are tentative until the
    #|  // layout pass has clamped them, and a frame may change several ports.
    #|  g.__emoonScrollMetrics = rows => {
    #|    // Wheel input can move a committed port without a DOM mutation.
    #|    privateBox = null;
    #|    discardScratch();
    #|    const next = new Set();
    #|    const notify = [];
    #|    for (const [uid, x, y, cw, ch, w, h] of rows) {
    #|      const el = uid === -1 ? document.documentElement : layoutTargets.uids?.get(uid);
    #|      if (!el) continue;
    #|      next.add(el);
    #|      if ((el._port?.x ?? 0) !== x || (el._port?.y ?? 0) !== y) notify.push(uid === -1 ? document : el);
    #|      el._port = {x, y, clientWidth: Math.round(cw), clientHeight: Math.round(ch), width: Math.round(w), height: Math.round(h)};
    #|      if (!scrollRequests.has(el)) {
    #|        el._scrollLeft = x;
    #|        el._scrollTop = y;
    #|      }
    #|    }
    #|    for (const el of ports) if (!next.has(el)) {
    #|      delete el._port;
    #|      el._scrollLeft = el._scrollTop = 0;
    #|    }
    #|    ports = next;
    #|    viewportPending = false;
    #|    for (const target of notify) target.dispatchEvent(new Event('scroll', {bubbles: target === document}));
    #|    return notify.length > 0;
    #|  };
    #|  g.__emoonSerializeLayout = () => {
    #|    const targets = new Map();
    #|    targets.serial = 0;
    #|    const html = serializeBody(targets);
    #|    targets.authorIds = null;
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
