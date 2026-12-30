///|
// The renderer serializes live paragraphs with element children as neutral
// elements. Restore both tag selectors and stable ids before the CSS cascade.
// Static HTML keeps the HTML parser's normal implied end tags.
fn parse_layout_document(source : String) -> @html.Document {
  let doc = parse_preformatted_document(source)
  for i, sheet in doc.stylesheets {
    doc.stylesheets[i] = @css_prepare.prepare_embedded_selectors(sheet)
  }
  if !source.contains("<emoon-p ") { return doc }
  fn restore(parent : @html.Element) -> Unit {
    for i, child in parent.children {
      guard child is Element(el) else { continue }
      restore(el)
      if el.tag == "emoon-p" &&
         el.attributes.get(@renderer.crater_dom_id_attr) is Some(value) &&
         value.strip_prefix("p:") is Some(id) {
        let uid = @string.parse_int(id.to_owned()) catch { _ => -1 }
        if uid < 0 || uid.to_string() != id.to_owned() { continue }
        el.attributes[@renderer.crater_dom_id_attr] = id.to_owned()
        parent.children[i] = Element({ ..el, tag: "p" })
      }
    }
  }
  restore(doc.root)
  doc
}

///|
// The HTML tree builder collapses standalone whitespace before CSS is known.
// Protect only newlines between tags inside serialized preformatted content.
fn parse_preformatted_document(source : String) -> @html.Document {
  if !source.contains("<pre") || !source.contains(">\n<") { return @html.parse_document(source) }
  let result = StringBuilder()
  let mut start = 0
  while source[start:].find("<pre") is Some(offset) {
    let pos = start + offset
    let next = pos + 4
    result.write_string(source[start:next].to_owned())
    start = next
    if next >= source.length() || !(source[next] is (' ' | '>' | '\t')) { continue }
    guard source[start:].find("</pre>") is Some(end) else { break }
    let block = source[start:start+end].to_owned()
    result.write_string(block.replace_all(old=">\n<", new=">\u{200B}\n\u{200B}<"))
    start += end
  }
  result.write_string(source[start:].to_owned())
  @html.parse_document(result.to_string())
}

///|
// Only combine absolute lengths; relative units need the actual containing box.
fn font_px(input : String, depth : Int) -> Double? {
  if depth > 8 { return None }
  let s = input.trim().to_owned()
  if (s.has_prefix("min(") || s.has_prefix("max(")) && s.has_suffix(")") {
    let mut nesting = 0
    for i in 4..<(s.length()-1) {
      if s[i] == '(' { nesting += 1 }
      if s[i] == ')' { nesting -= 1 }
      if nesting == 0 && s[i] == ',' {
        guard font_px(s[4:i].to_owned(),depth+1) is Some(a) && font_px(s[i+1:s.length()-1].to_owned(),depth+1) is Some(b) else { return None }
        return Some(if (a < b) == s.has_prefix("min(") { a } else { b })
      }
    }
    return None
  }
  if s.has_prefix("calc(") && s.has_suffix(")") {
    let expr = s[5:s.length()-1].to_owned()
    let mut nesting = 0
    let mut split = -1
    for i in 0..<expr.length() {
      if expr[i] == '(' { nesting += 1 }
      if expr[i] == ')' { nesting -= 1 }
      if nesting == 0 && i > 0 && expr[i-1] == ' ' && (expr[i] == '+' || expr[i] == '-') { split = i }
    }
    if split < 0 { return font_px(expr, depth+1) }
    guard font_px(expr[:split].to_owned(), depth+1) is Some(left) && font_px(expr[split+1:].to_owned(), depth+1) is Some(right) else { return None }
    return Some(if expr[split] == '+' { left+right } else { left-right })
  }
  if s.has_suffix("px") && @computed.parse_dimension(s) is Length(px) { Some(px) } else { None }
}

///|
// The direct font parser consumes the unexpanded shorthand. For preformatted
// runs, resolve absolute size/leading pairs before inline line boxes are made.
fn absolute_font_pair(value : String) -> (Double, Double)? {
  guard value.find("/") is Some(slash) else { return None }
  let size = value[:slash].trim().to_owned()
  guard font_px(size, 0) is Some(px) && px > 0.0 else { return None }
  let leading = font_leading_token(value[slash + 1:])
  guard font_px(leading, 0) is Some(lh) && lh > 0.0 else { return None }
  Some((px, lh))
}

///|
fn font_leading_token(value : StringView) -> String {
  let leading = StringBuilder()
  let mut depth = 0
  for c in value.trim().to_owned() {
    if c == '(' { depth += 1 }
    if c == ')' { depth -= 1 }
    if depth == 0 && (c == ' ' || c == '\t') { break }
    leading.write_char(c)
  }
  leading.to_string()
}

///|
fn resolve_pre_fonts(root : @html.Element, prepared : @renderer.PreparedRenderDocument, ctx : @renderer.RenderContext) -> Unit {
  let media = @css.MediaEnvironment::with_color_scheme(ctx.viewport_width, ctx.viewport_height, ctx.color_scheme)
  // Only cascade the paths to pre elements, reusing the document index.
  fn has_pre(el : @html.Element) -> Bool {
    el.tag == "pre" || el.children.any(fn(n) { n is Element(e) && has_pre(e) })
  }
  fn visit(el : @html.Element, parent : @css.Element?, inherited : Map[String,String], pair : (Double, Double)?, preserve : Bool) -> @html.Element {
    let mut sel = @css.Element::with_classes(el.tag, el.classes)
    if el.id is Some(id) { sel = sel.set_id(id) }
    if parent is Some(p) { sel = sel.set_parent(p) }
    el.attributes.each(fn(k,v) { sel = sel.set_attribute(k,v) })
    let rules = @css.cascade_element_indexed(sel, prepared.indexed_stylesheets, [], Some(media))
    let vars = inherited.copy()
    for key in rules.properties() {
      if key.has_prefix("--") && rules.get_value(key) is Some(v) { vars[key] = v }
    }
    let inline = el.style.unwrap_or("")
    if inline.contains("--") {
      for part in inline.split(";") {
        let decl = part.trim().to_owned()
        if decl.has_prefix("--") && decl.find(":") is Some(i) {
          vars[decl[:i].trim().to_owned()] = decl[i+1:].trim().to_owned()
        }
      }
    }
    let font = rules.get_value("font").unwrap_or("")
    let keep_breaks = (match rules.get_value("white-space") {
      Some("pre" | "pre-wrap" | "pre-line" | "break-spaces") => true
      Some("nowrap" | "normal") => false
      _ => preserve || el.tag == "pre"
    }) && !inline.contains("white-space:normal") && !inline.contains("white-space: normal")
    let metrics = if inline.contains("font:") || inline.contains("font-size:") || inline.contains("line-height:") || rules.has("font-size") || rules.has("line-height") {
      None
    } else if el.tag == "pre" {
      absolute_font_pair(@css_prepare.resolve_css_variables(font, vars))
    } else if font == "inherit" || font == "" { pair } else { None }
    for i, child in el.children {
      if child is Element(e) && (keep_breaks || metrics is Some(_) || has_pre(e)) {
        el.children[i] = Element(visit(e, Some(sel), vars, metrics, keep_breaks))
      } else if child is Text("\u{200B}\n\u{200B}") {
        // Inline whitespace collapsing must not join two syntax-highlighted lines.
        el.children[i] = if keep_breaks && i > 0 && i+1 < el.children.length() { Element({tag:"br",id:None,classes:[],style:None,attributes:{},children:[]}) } else { Text(" ") }
      }
    }
    if metrics is Some((px, lh)) && font != "" {
      return { ..el, style: Some(inline + ";font-size:\{px}px;line-height:\{lh}px") }
    }
    el
  }
  if has_pre(root) { ignore(visit(root, None, {}, None, false)) }
}
