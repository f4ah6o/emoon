///|
/// Inert XML `DOMParser` support for `image/svg+xml` in the renderer shim.
/// The parser constructs DOM nodes only: it never evaluates script text, event
/// handlers, URLs, or external entities. Malformed XML is reported through the
/// browser-style `parsererror` document instead of executing fallback HTML.
/// Internal entity expansion is textual and bounded; markup-bearing entities,
/// parameter entities, and external entities are rejected.
pub fn svg_parser_js() -> String {
  let s =
    #|(() => {
    #|  const g = globalThis;
    #|  if (!g.document || typeof g.Document !== 'function') {
    #|    throw new Error('svg DOMParser requires the React DOM bootstrap');
    #|  }
    #|
    #|  const XML_NS = 'http://www.w3.org/XML/1998/namespace';
    #|  const XMLNS_NS = 'http://www.w3.org/2000/xmlns/';
    #|  const PARSERERROR_NS = 'http://www.mozilla.org/newlayout/xml/parsererror.xml';
    #|  const XML_MIMES = new Set(['image/svg+xml', 'text/xml', 'application/xml']);
    #|
    #|  class XMLParseError extends Error {
    #|    constructor(message) {
    #|      super(message);
    #|      this.name = 'XMLParseError';
    #|    }
    #|  }
    #|
    #|  function fail(message) {
    #|    throw new XMLParseError(message);
    #|  }
    #|
    #|  function isXmlSpace(ch) {
    #|    return ch === ' ' || ch === '\t' || ch === '\n' || ch === '\r';
    #|  }
    #|
    #|  function isXmlWhitespaceString(value) {
    #|    for (let i = 0; i < value.length; i++) if (!isXmlSpace(value[i])) return false;
    #|    return true;
    #|  }
    #|
    #|  function isXmlCodePoint(cp) {
    #|    return cp === 0x9 || cp === 0xa || cp === 0xd ||
    #|      (cp >= 0x20 && cp <= 0xd7ff) ||
    #|      (cp >= 0xe000 && cp <= 0xfffd) ||
    #|      (cp >= 0x10000 && cp <= 0x10ffff);
    #|  }
    #|
    #|  function validateInputChars(input) {
    #|    for (let i = 0; i < input.length; i++) {
    #|      let cp = input.charCodeAt(i);
    #|      if (cp >= 0xd800 && cp <= 0xdbff) {
    #|        if (i + 1 >= input.length) fail('unpaired surrogate in XML input');
    #|        const low = input.charCodeAt(i + 1);
    #|        if (low < 0xdc00 || low > 0xdfff) fail('unpaired surrogate in XML input');
    #|        cp = 0x10000 + ((cp - 0xd800) << 10) + (low - 0xdc00);
    #|        i++;
    #|      } else if (cp >= 0xdc00 && cp <= 0xdfff) {
    #|        fail('unpaired surrogate in XML input');
    #|      }
    #|      if (!isXmlCodePoint(cp)) fail('forbidden XML control character');
    #|    }
    #|  }
    #|
    #|  function isNameStartChar(ch) {
    #|    const cp = ch.codePointAt(0);
    #|    return ch === '_' || ch === ':' ||
    #|      (cp >= 0x41 && cp <= 0x5a) || (cp >= 0x61 && cp <= 0x7a) || cp >= 0x80;
    #|  }
    #|
    #|  function isNameChar(ch) {
    #|    const cp = ch.codePointAt(0);
    #|    return isNameStartChar(ch) || ch === '-' || ch === '.' ||
    #|      (cp >= 0x30 && cp <= 0x39);
    #|  }
    #|
    #|  function isValidName(name) {
    #|    if (name.length === 0 || !isNameStartChar(name[0])) return false;
    #|    for (let i = 1; i < name.length; i++) if (!isNameChar(name[i])) return false;
    #|    return true;
    #|  }
    #|
    #|  function splitQName(name) {
    #|    const index = name.indexOf(':');
    #|    if (index < 0) return { prefix: null, local: name };
    #|    return { prefix: name.slice(0, index), local: name.slice(index + 1) };
    #|  }
    #|
    #|  function validateQName(name) {
    #|    if (!isValidName(name)) fail('invalid XML name');
    #|    const first = name.indexOf(':');
    #|    if (first < 0) return;
    #|    if (first === 0 || first === name.length - 1 || name.indexOf(':', first + 1) >= 0) {
    #|      fail('malformed XML qualified name');
    #|    }
    #|  }
    #|
    #|  function applyElementName(element, qname, namespaceURI) {
    #|    const qnameParts = splitQName(qname);
    #|    element.nodeName = qname;
    #|    element.tagName = qname;
    #|    element.localName = qnameParts.local;
    #|    element.prefix = qnameParts.prefix;
    #|    element.namespaceURI = namespaceURI;
    #|  }
    #|
    #|  function setOwnerDocument(node, owner) {
    #|    Object.defineProperty(node, 'ownerDocument', {
    #|      configurable: true,
    #|      value: owner,
    #|    });
    #|  }
    #|
    #|  function newXmlDocument(contentType) {
    #|    const xmlDocument = new g.Document();
    #|    for (const child of xmlDocument.childNodes.slice()) xmlDocument.removeChild(child);
    #|    xmlDocument.documentElement = null;
    #|    xmlDocument.head = null;
    #|    xmlDocument.body = null;
    #|    xmlDocument.activeElement = null;
    #|    xmlDocument.contentType = contentType;
    #|    xmlDocument.readyState = 'complete';
    #|    return xmlDocument;
    #|  }
    #|
    #|  function ownedText(owner, data) {
    #|    const node = owner.createTextNode(data);
    #|    setOwnerDocument(node, owner);
    #|    return node;
    #|  }
    #|
    #|  function ownedComment(owner, data) {
    #|    const node = owner.createComment(data);
    #|    setOwnerDocument(node, owner);
    #|    return node;
    #|  }
    #|
    #|  function parserErrorDocument(contentType, message) {
    #|    const xmlDocument = newXmlDocument(contentType);
    #|    const root = xmlDocument.createElementNS(PARSERERROR_NS, 'parsererror');
    #|    applyElementName(root, 'parsererror', PARSERERROR_NS);
    #|    setOwnerDocument(root, xmlDocument);
    #|    root.appendChild(ownedText(xmlDocument, message));
    #|    xmlDocument.appendChild(root);
    #|    xmlDocument.documentElement = root;
    #|    return xmlDocument;
    #|  }
    #|
    #|  function parseXmlDocument(source, contentType) {
    #|    let input = String(source);
    #|    if (input.charCodeAt(0) === 0xfeff) input = input.slice(1);
    #|    input = input.replace(/\r\n?/g, '\n');
    #|
    #|    const xmlDocument = newXmlDocument(contentType);
    #|    const entities = new Map();
    #|    const predefinedEntities = {
    #|      amp: '&', lt: '<', gt: '>', quot: '"', apos: "'",
    #|    };
    #|    const nsBindings = new Map([
    #|      ['xml', [XML_NS]],
    #|      ['xmlns', [XMLNS_NS]],
    #|    ]);
    #|    const expansion = {
    #|      count: 0,
    #|      limit: Math.min(1000000, Math.max(65536, input.length * 20)),
    #|    };
    #|    const stack = [];
    #|    let pos = 0;
    #|    let root = null;
    #|    let doctypeSeen = false;
    #|
    #|    function skipWhitespace() {
    #|      const start = pos;
    #|      while (pos < input.length && isXmlSpace(input[pos])) pos++;
    #|      return pos - start;
    #|    }
    #|
    #|    function requireWhitespace() {
    #|      if (pos >= input.length || !isXmlSpace(input[pos])) fail('missing required XML whitespace');
    #|      return skipWhitespace();
    #|    }
    #|
    #|    function readName() {
    #|      if (pos >= input.length || !isNameStartChar(input[pos])) fail('expected XML name');
    #|      const start = pos;
    #|      pos++;
    #|      while (pos < input.length && isNameChar(input[pos])) pos++;
    #|      return input.slice(start, pos);
    #|    }
    #|
    #|    function keywordAhead(keyword) {
    #|      if (!input.startsWith(keyword, pos)) return false;
    #|      const next = input[pos + keyword.length];
    #|      return next === undefined || !isNameChar(next);
    #|    }
    #|
    #|    function scanQuotedLiteral() {
    #|      const quote = input[pos];
    #|      if (quote !== '"' && quote !== "'") fail('expected quoted XML literal');
    #|      pos++;
    #|      const start = pos;
    #|      while (pos < input.length && input[pos] !== quote) pos++;
    #|      if (pos >= input.length) fail('unterminated quoted XML literal');
    #|      const value = input.slice(start, pos);
    #|      pos++;
    #|      return value;
    #|    }
    #|
    #|    function decodeCharReference(name) {
    #|      let cp;
    #|      if (name[1] === 'x') {
    #|        const digits = name.slice(2);
    #|        if (!/^[0-9A-Fa-f]+$/.test(digits)) fail('malformed hexadecimal character reference');
    #|        cp = Number.parseInt(digits, 16);
    #|      } else {
    #|        const digits = name.slice(1);
    #|        if (!/^[0-9]+$/.test(digits)) fail('malformed decimal character reference');
    #|        cp = Number.parseInt(digits, 10);
    #|      }
    #|      if (!isXmlCodePoint(cp)) fail('character reference is not an XML character');
    #|      return String.fromCodePoint(cp);
    #|    }
    #|
    #|    function expandEntityText(text, inAttribute, depth, active) {
    #|      if (depth > 16) fail('entity expansion is too deep');
    #|      if (!text.includes('&')) return text;
    #|      const chunks = [];
    #|      let last = 0;
    #|      for (let i = 0; i < text.length; i++) {
    #|        if (text[i] !== '&') continue;
    #|        const semi = text.indexOf(';', i + 1);
    #|        if (semi < 0) fail('unterminated XML entity reference');
    #|        const name = text.slice(i + 1, semi);
    #|        chunks.push(text.slice(last, i));
    #|        let replacement;
    #|        if (name[0] === '#') {
    #|          replacement = decodeCharReference(name);
    #|        } else if (Object.prototype.hasOwnProperty.call(predefinedEntities, name)) {
    #|          replacement = predefinedEntities[name];
    #|        } else {
    #|          if (!isValidName(name)) fail('malformed XML entity reference');
    #|          if (!entities.has(name)) fail('undefined XML entity');
    #|          if (active.has(name)) fail('recursive XML entity expansion');
    #|          const rawReplacement = entities.get(name);
    #|          if (rawReplacement.includes('<')) fail('markup-bearing entities are not supported');
    #|          active.add(name);
    #|          try {
    #|            replacement = expandEntityText(rawReplacement, inAttribute, depth + 1, active);
    #|          } finally {
    #|            active.delete(name);
    #|          }
    #|          expansion.count += replacement.length;
    #|          if (expansion.count > expansion.limit) fail('XML entity expansion limit exceeded');
    #|        }
    #|        chunks.push(replacement);
    #|        last = semi + 1;
    #|        i = semi;
    #|      }
    #|      chunks.push(text.slice(last));
    #|      return chunks.join('');
    #|    }
    #|
    #|    function decodeReferences(raw, inAttribute) {
    #|      const prepared = inAttribute ? raw.replace(/[\t\n]/g, ' ') : raw;
    #|      return expandEntityText(prepared, inAttribute, 0, new Set());
    #|    }
    #|
    #|    function pushNamespace(prefix, uri, undo) {
    #|      let bindings = nsBindings.get(prefix);
    #|      if (!bindings) {
    #|        bindings = [];
    #|        nsBindings.set(prefix, bindings);
    #|      }
    #|      bindings.push(uri);
    #|      undo.push(prefix);
    #|    }
    #|
    #|    function restoreNamespaces(undo) {
    #|      for (let i = undo.length - 1; i >= 0; i--) {
    #|        const prefix = undo[i];
    #|        const bindings = nsBindings.get(prefix);
    #|        bindings.pop();
    #|        if (bindings.length === 0 && prefix !== 'xml' && prefix !== 'xmlns') nsBindings.delete(prefix);
    #|      }
    #|    }
    #|
    #|    function lookupNamespace(prefix) {
    #|      const bindings = nsBindings.get(prefix);
    #|      if (!bindings || bindings.length === 0) return null;
    #|      const value = bindings[bindings.length - 1];
    #|      return value === '' ? null : value;
    #|    }
    #|
    #|    function declareNamespace(prefix, uri, undo) {
    #|      if (prefix === 'xmlns') fail('the xmlns prefix must not be rebound');
    #|      if (prefix === 'xml' && uri !== XML_NS) fail('the xml prefix has a fixed namespace');
    #|      if (prefix !== 'xml' && uri === XML_NS) fail('the xml namespace is reserved');
    #|      if (uri === XMLNS_NS) fail('the xmlns namespace is reserved');
    #|      if (prefix !== '' && uri === '') fail('prefixed namespaces must not be empty');
    #|      pushNamespace(prefix, uri, undo);
    #|    }
    #|
    #|    function appendToCurrentParent(node) {
    #|      const parent = stack.length === 0 ? xmlDocument : stack[stack.length - 1].node;
    #|      parent.appendChild(node);
    #|    }
    #|
    #|    function scanCommentContent() {
    #|      const end = input.indexOf('-->', pos + 4);
    #|      if (end < 0) fail('unterminated XML comment');
    #|      const content = input.slice(pos + 4, end);
    #|      if (content.includes('--') || content.endsWith('-')) fail('malformed XML comment');
    #|      pos = end + 3;
    #|      return content;
    #|    }
    #|
    #|    function scanComment() {
    #|      appendToCurrentParent(ownedComment(xmlDocument, scanCommentContent()));
    #|    }
    #|
    #|    function validateXmlDeclaration(content) {
    #|      if (!/^\s+version\s*=\s*("1\.[0-9]+"|'1\.[0-9]+')(?:\s+encoding\s*=\s*("[A-Za-z][A-Za-z0-9._-]*"|'[A-Za-z][A-Za-z0-9._-]*'))?(?:\s+standalone\s*=\s*("yes"|"no"|'yes'|'no'))?\s*$/.test(content)) {
    #|        fail('malformed XML declaration');
    #|      }
    #|    }
    #|
    #|    function scanProcessingInstruction() {
    #|      const end = input.indexOf('?>', pos + 2);
    #|      if (end < 0) fail('unterminated processing instruction');
    #|      const piStart = pos;
    #|      pos += 2;
    #|      const target = readName();
    #|      if (target.toLowerCase() === 'xml') {
    #|        if (piStart !== 0) fail('XML declaration is only allowed at the document start');
    #|        validateXmlDeclaration(input.slice(pos, end));
    #|      } else if (pos < end && !isXmlSpace(input[pos])) {
    #|        fail('malformed processing instruction');
    #|      }
    #|      pos = end + 2;
    #|    }
    #|
    #|    function scanCdata() {
    #|      if (stack.length === 0) fail('CDATA is not allowed outside the document element');
    #|      const end = input.indexOf(']]>', pos + 9);
    #|      if (end < 0) fail('unterminated CDATA section');
    #|      const content = input.slice(pos + 9, end);
    #|      pos = end + 3;
    #|      if (content.length !== 0) {
    #|        stack[stack.length - 1].node.appendChild(ownedText(xmlDocument, content));
    #|      }
    #|    }
    #|
    #|    function scanExternalId() {
    #|      if (keywordAhead('SYSTEM')) {
    #|        pos += 'SYSTEM'.length;
    #|        requireWhitespace();
    #|        scanQuotedLiteral();
    #|        return true;
    #|      }
    #|      if (keywordAhead('PUBLIC')) {
    #|        pos += 'PUBLIC'.length;
    #|        requireWhitespace();
    #|        scanQuotedLiteral();
    #|        requireWhitespace();
    #|        scanQuotedLiteral();
    #|        return true;
    #|      }
    #|      return false;
    #|    }
    #|
    #|    function validateEntityValueReferences(value) {
    #|      for (let i = 0; i < value.length; i++) {
    #|        if (value[i] !== '&') continue;
    #|        const semi = value.indexOf(';', i + 1);
    #|        if (semi < 0) fail('unterminated entity reference in entity declaration');
    #|        const name = value.slice(i + 1, semi);
    #|        if (name[0] === '#') decodeCharReference(name);
    #|        else if (!isValidName(name)) fail('malformed entity reference in entity declaration');
    #|        i = semi;
    #|      }
    #|    }
    #|
    #|    function scanEntityDeclaration() {
    #|      pos += '<!ENTITY'.length;
    #|      requireWhitespace();
    #|      if (input[pos] === '%') fail('parameter entities are rejected');
    #|      const name = readName();
    #|      validateQName(name);
    #|      requireWhitespace();
    #|      if (keywordAhead('SYSTEM') || keywordAhead('PUBLIC')) fail('external entities are rejected');
    #|      const quote = input[pos];
    #|      if (quote !== '"' && quote !== "'") fail('malformed entity declaration');
    #|      pos++;
    #|      const start = pos;
    #|      while (pos < input.length && input[pos] !== quote) {
    #|        if (input[pos] === '%') fail('parameter entity references are rejected');
    #|        pos++;
    #|      }
    #|      if (pos >= input.length) fail('unterminated entity declaration');
    #|      const replacement = input.slice(start, pos);
    #|      pos++;
    #|      validateEntityValueReferences(replacement);
    #|      if (!entities.has(name)) entities.set(name, replacement);
    #|      skipWhitespace();
    #|      if (input[pos] !== '>') fail('malformed entity declaration');
    #|      pos++;
    #|    }
    #|
    #|    function skipMarkupDeclaration() {
    #|      let quote = null;
    #|      while (pos < input.length) {
    #|        const ch = input[pos];
    #|        if (quote !== null) {
    #|          if (ch === quote) quote = null;
    #|        } else if (ch === '"' || ch === "'") {
    #|          quote = ch;
    #|        } else if (ch === '>') {
    #|          pos++;
    #|          return;
    #|        }
    #|        pos++;
    #|      }
    #|      fail('unterminated DTD declaration');
    #|    }
    #|
    #|    function scanInternalSubset() {
    #|      pos++;
    #|      while (true) {
    #|        skipWhitespace();
    #|        if (pos >= input.length) fail('unterminated DTD internal subset');
    #|        if (input[pos] === ']') {
    #|          pos++;
    #|          return;
    #|        }
    #|        if (input.startsWith('<!--', pos)) {
    #|          scanCommentContent();
    #|        } else if (input.startsWith('<?', pos)) {
    #|          scanProcessingInstruction();
    #|        } else if (input.startsWith('<!ENTITY', pos)) {
    #|          scanEntityDeclaration();
    #|        } else if (input.startsWith('<!ELEMENT', pos)) {
    #|          pos += '<!ELEMENT'.length;
    #|          requireWhitespace();
    #|          skipMarkupDeclaration();
    #|        } else if (input.startsWith('<!ATTLIST', pos)) {
    #|          pos += '<!ATTLIST'.length;
    #|          requireWhitespace();
    #|          skipMarkupDeclaration();
    #|        } else if (input.startsWith('<!NOTATION', pos)) {
    #|          pos += '<!NOTATION'.length;
    #|          requireWhitespace();
    #|          skipMarkupDeclaration();
    #|        } else if (input[pos] === '%') {
    #|          fail('parameter entities are rejected');
    #|        } else {
    #|          fail('unsupported or malformed DTD declaration');
    #|        }
    #|      }
    #|    }
    #|
    #|    function scanDoctype() {
    #|      if (doctypeSeen) fail('duplicate XML document type declaration');
    #|      if (root !== null) fail('document type declaration must precede the document element');
    #|      doctypeSeen = true;
    #|      pos += '<!DOCTYPE'.length;
    #|      requireWhitespace();
    #|      const name = readName();
    #|      validateQName(name);
    #|      skipWhitespace();
    #|      scanExternalId();
    #|      skipWhitespace();
    #|      if (input[pos] === '[') scanInternalSubset();
    #|      skipWhitespace();
    #|      if (input[pos] !== '>') fail('malformed document type declaration');
    #|      pos++;
    #|    }
    #|
    #|    function validateAttributes(attrs, undo) {
    #|      for (const attr of attrs) {
    #|        const qnameParts = splitQName(attr.qname);
    #|        if (attr.qname === 'xmlns') declareNamespace('', attr.value, undo);
    #|        else if (qnameParts.prefix === 'xmlns') declareNamespace(qnameParts.local, attr.value, undo);
    #|      }
    #|      const expanded = new Set();
    #|      for (const attr of attrs) {
    #|        const qnameParts = splitQName(attr.qname);
    #|        if (attr.qname === 'xmlns' || qnameParts.prefix === 'xmlns') continue;
    #|        let attributeNamespace = null;
    #|        if (qnameParts.prefix !== null) {
    #|          attributeNamespace = lookupNamespace(qnameParts.prefix);
    #|          if (attributeNamespace === null) fail('unbound XML namespace prefix');
    #|          if (attributeNamespace === XMLNS_NS) fail('the xmlns namespace is reserved');
    #|        }
    #|        const expandedName = (attributeNamespace || '') + String.fromCharCode(1) + qnameParts.local;
    #|        if (expanded.has(expandedName)) fail('duplicate XML attribute');
    #|        expanded.add(expandedName);
    #|      }
    #|    }
    #|
    #|    function processElement(qname, attrs, selfClosing) {
    #|      const qnameParts = splitQName(qname);
    #|      if (qnameParts.prefix === 'xmlns') fail('the xmlns prefix must not be used for elements');
    #|      const undo = [];
    #|      try {
    #|        validateAttributes(attrs, undo);
    #|        let elementNamespace = null;
    #|        if (qnameParts.prefix !== null) {
    #|          elementNamespace = lookupNamespace(qnameParts.prefix);
    #|          if (elementNamespace === null) fail('unbound XML namespace prefix');
    #|        } else {
    #|          elementNamespace = lookupNamespace('');
    #|        }
    #|        if (elementNamespace === XMLNS_NS) fail('the xmlns namespace is reserved');
    #|        const parent = stack.length === 0 ? xmlDocument : stack[stack.length - 1].node;
    #|        if (parent === xmlDocument && root !== null) fail('XML documents must contain exactly one document element');
    #|        const element = xmlDocument.createElementNS(elementNamespace || '', qname);
    #|        applyElementName(element, qname, elementNamespace);
    #|        setOwnerDocument(element, xmlDocument);
    #|        for (const attr of attrs) element.setAttribute(attr.qname, attr.value);
    #|        parent.appendChild(element);
    #|        if (parent === xmlDocument) {
    #|          root = element;
    #|          xmlDocument.documentElement = element;
    #|        }
    #|        if (selfClosing) restoreNamespaces(undo);
    #|        else stack.push({ qname, node: element, undo });
    #|      } catch (error) {
    #|        restoreNamespaces(undo);
    #|        throw error;
    #|      }
    #|    }
    #|
    #|    function scanStartTag() {
    #|      pos++;
    #|      const qname = readName();
    #|      validateQName(qname);
    #|      const attrs = [];
    #|      const seen = new Set();
    #|      let selfClosing = false;
    #|      while (true) {
    #|        const spaces = skipWhitespace();
    #|        if (pos >= input.length) fail('unterminated XML start tag');
    #|        if (input[pos] === '>') {
    #|          pos++;
    #|          break;
    #|        }
    #|        if (input[pos] === '/') {
    #|          if (input[pos + 1] !== '>') fail('malformed empty-element tag');
    #|          pos += 2;
    #|          selfClosing = true;
    #|          break;
    #|        }
    #|        if (spaces === 0) fail('missing whitespace before XML attribute');
    #|        const attrName = readName();
    #|        validateQName(attrName);
    #|        if (seen.has(attrName)) fail('duplicate XML attribute');
    #|        seen.add(attrName);
    #|        skipWhitespace();
    #|        if (input[pos] !== '=') fail('expected XML attribute equals sign');
    #|        pos++;
    #|        skipWhitespace();
    #|        const quote = input[pos];
    #|        if (quote !== '"' && quote !== "'") fail('XML attribute values must be quoted');
    #|        pos++;
    #|        const start = pos;
    #|        while (pos < input.length && input[pos] !== quote) {
    #|          if (input[pos] === '<') fail('XML attribute values must not contain <');
    #|          pos++;
    #|        }
    #|        if (pos >= input.length) fail('unterminated XML attribute value');
    #|        const rawValue = input.slice(start, pos);
    #|        pos++;
    #|        attrs.push({ qname: attrName, value: decodeReferences(rawValue, true) });
    #|      }
    #|      processElement(qname, attrs, selfClosing);
    #|    }
    #|
    #|    function scanEndTag() {
    #|      pos += 2;
    #|      const qname = readName();
    #|      validateQName(qname);
    #|      skipWhitespace();
    #|      if (input[pos] !== '>') fail('malformed XML end tag');
    #|      pos++;
    #|      if (stack.length === 0) fail('XML end tag without a start tag');
    #|      const frame = stack[stack.length - 1];
    #|      if (frame.qname !== qname) fail('mismatched XML end tag');
    #|      stack.pop();
    #|      restoreNamespaces(frame.undo);
    #|    }
    #|
    #|    function scanText() {
    #|      let end = input.indexOf('<', pos);
    #|      if (end < 0) end = input.length;
    #|      const raw = input.slice(pos, end);
    #|      pos = end;
    #|      if (raw.length === 0) return;
    #|      if (raw.includes(']]>')) fail('CDATA terminator is not allowed in character data');
    #|      if (stack.length === 0) {
    #|        if (!isXmlWhitespaceString(raw)) fail('character data outside the document element');
    #|        return;
    #|      }
    #|      const decoded = decodeReferences(raw, false);
    #|      if (decoded.length !== 0) {
    #|        stack[stack.length - 1].node.appendChild(ownedText(xmlDocument, decoded));
    #|      }
    #|    }
    #|
    #|    try {
    #|      validateInputChars(input);
    #|      while (pos < input.length) {
    #|        if (input[pos] === '<') {
    #|          if (input.startsWith('<!--', pos)) scanComment();
    #|          else if (input.startsWith('<![CDATA[', pos)) scanCdata();
    #|          else if (input.startsWith('<!DOCTYPE', pos)) scanDoctype();
    #|          else if (input.startsWith('<?', pos)) scanProcessingInstruction();
    #|          else if (input[pos + 1] === '/') scanEndTag();
    #|          else if (input.startsWith('<!', pos)) fail('unsupported XML declaration');
    #|          else scanStartTag();
    #|        } else {
    #|          scanText();
    #|        }
    #|      }
    #|      if (stack.length !== 0) fail('unclosed XML element');
    #|      if (root === null) fail('XML document has no document element');
    #|      return xmlDocument;
    #|    } catch (error) {
    #|      if (error instanceof XMLParseError) return parserErrorDocument(contentType, error.message);
    #|      throw error;
    #|    }
    #|  }
    #|
    #|  class DOMParser {
    #|    parseFromString(source, mimeType) {
    #|      const normalizedType = String(mimeType).toLowerCase();
    #|      if (!XML_MIMES.has(normalizedType)) {
    #|        throw new TypeError('DOMParser supports XML MIME types only in this runtime');
    #|      }
    #|      return parseXmlDocument(source, normalizedType);
    #|    }
    #|  }
    #|
    #|  g.DOMParser = DOMParser;
    #|})();
    #|
  s
}
