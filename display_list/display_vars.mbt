///|
// Crater selects the formatting context before expanding display:var().
// Use a small index of formatting declarations and their custom properties
// rather than running a second full cascade over every element.
fn resolve_display_vars(root : @html.Element, prepared : @renderer.PreparedRenderDocument, ctx : @renderer.RenderContext, masks : Map[String,(String,Bool)]) -> Unit {
  let names : Map[String,Bool] = {}
  fn collect(value : String) -> Unit {
    let mut start = 0
    while value[start:].find("var(") is Some(i) {
      start += i + 4
      let mut end = start
      while end < value.length() && value[end] != ',' && value[end] != ')' { end += 1 }
      let key = value[start:end].trim().to_owned()
      if key.has_prefix("--") { names[key] = true }
    }
  }
  for sheet in prepared.stylesheets {
    for rule in sheet.rules {
      for decl in rule.declarations {
        if decl.property is ("display" | "font" | "font-size" | "line-height") && decl.value is Value(v) {
          collect(v)
        }
      }
    }
  }
  let clamps = prepared.stylesheets.any(fn(sheet) {
    sheet.rules.any(fn(rule) { rule.declarations.any(fn(d) { d.property == "-webkit-line-clamp" }) })
  })
  fn mask_prop(key : String) -> Bool {
    key is ("mask" | "-webkit-mask" | "mask-image" | "-webkit-mask-image")
  }
  let mut has_masks = false
  for _ in 0..<4 {
    let before = names.length()
    for sheet in prepared.stylesheets {
      for rule in sheet.rules {
        for decl in rule.declarations {
          if names.contains(decl.property) && decl.value is Value(v) { collect(v) }
        }
      }
    }
    if names.length() == before { break }
  }
  let index = @css.Stylesheet::new(Author)
  for sheet in prepared.stylesheets {
    for rule in sheet.rules {
      let decls = rule.declarations.filter(fn(d) {
        if mask_prop(d.property) { has_masks = true; return true }
        d.property is ("display" | "font" | "font-size" | "line-height" | "-webkit-line-clamp" | "-webkit-box-orient") || names.contains(d.property)
      })
      if !decls.is_empty() {
        match rule.media_query {
          Some(query) => index.add_rule_with_media(rule.selector_text, rule.selector, decls, query)
          None => index.add_rule(rule.selector_text, rule.selector, decls)
        }
      }
    }
  }
  // PaintNode retains tag#id only. Reserve existing IDs before temporarily
  // tagging anonymous masks; these keys must not enter the hit-test map.
  let reserved : Map[String,Bool] = {}
  fn reserve(el : @html.Element) -> Unit {
    if el.id is Some(id) { reserved[id] = true }
    if el.style is Some(style) && style.contains("mask") { has_masks = true }
    for child in el.children { if child is Element(e) { reserve(e) } }
  }
  reserve(root)
  if !has_masks && names.is_empty() && !clamps { return }
  let mut serial = 0
  let sheets = [@css.IndexedStylesheet::new(index)]
  let media = Some(@css.MediaEnvironment::with_color_scheme(ctx.viewport_width, ctx.viewport_height, ctx.color_scheme))
  fn visit(el : @html.Element, parent : @css.Element?, inherited : Map[String,String]) -> @html.Element {
    let mut sel = @css.Element::with_classes(el.tag, el.classes)
    if el.id is Some(id) { sel = sel.set_id(id) }
    if parent is Some(p) { sel = sel.set_parent(p) }
    el.attributes.each(fn(k,v) { sel = sel.set_attribute(k,v) })
    let inline = el.style.unwrap_or("")
    let inline_mask = inline.contains("mask") && el.children.is_empty()
    let declarations = if inline_mask && @css.parse_stylesheet("*{" + inline + "}").rules is [rule] {
      rule.declarations.filter(fn(d) { mask_prop(d.property) })
    } else { [] }
    let rules = @css.cascade_element_indexed(sel, sheets, declarations, media)
    let mut element = el
    if (has_masks || inline_mask) && el.children.is_empty() && !(el.tag is ("img" | "svg")) {
      for key in ["mask", "mask-image", "-webkit-mask", "-webkit-mask-image"] {
        if rules.get_value(key) is Some(value) {
          if mask_source(value) is Some(src) {
            while reserved.contains("__emoon_mask_\{serial}") { serial += 1 }
            let id = el.id.unwrap_or("__emoon_mask_\{serial}")
            serial += 1
            masks[el.tag + "#" + id] = (src, el.id is None)
            element = { ..el, id: Some(id) }
          }
          break
        }
      }
    }
    let mut vars = inherited
    if inline.contains("--") || rules.properties().any(fn(k) { names.contains(k) }) { vars = inherited.copy() }
    for key in rules.properties() {
      if names.contains(key) && rules.get_value(key) is Some(v) { vars[key] = v }
    }
    let mut explicit = false
    if inline != "" {
      for part in inline.split(";") {
        let decl = part.trim().to_owned()
        if decl.find(":") is Some(i) {
          let key = decl[:i].trim().to_owned()
          if key == "display" { explicit = true }
          if names.contains(key) { vars[key] = decl[i+1:].trim().to_owned() }
        }
      }
    }
    for i, child in el.children {
      if child is Element(e) { el.children[i] = Element(visit(e, Some(sel), vars)) }
    }
    let mut style = inline
    // Single-line legacy boxes with plain text can use the existing ellipsis path.
    if !explicit && !inline.contains("-webkit-") && !inline.contains("white-space") &&
       rules.get_value("display") == Some("-webkit-box") &&
       rules.get_value("-webkit-line-clamp") == Some("1") &&
       rules.get_value("-webkit-box-orient") == Some("vertical") &&
       !el.children.any(fn(ch) { ch is Element(_) }) {
      style += ";display:block;white-space:nowrap;text-overflow:ellipsis"
    }
    if !inline.contains("font") && !inline.contains("line-height") && el.tag != "pre" {
      if rules.get_value("font") is Some(font) && font.has_prefix("var(") && !rules.has("font-size") && !rules.has("line-height") {
        if absolute_font_pair(@css_prepare.resolve_css_variables(font, vars)) is Some((px, lh)) {
          style += ";font-size:\{px}px;line-height:\{lh}px"
        }
      } else if rules.get_value("font-size") is Some(size) && size.has_prefix("calc(") && rules.get_value("line-height") is Some(height) && height.has_prefix("calc(") {
        if font_px(@css_prepare.resolve_css_variables(size, vars),0) is Some(px) && px > 0 && font_px(@css_prepare.resolve_css_variables(height, vars),0) is Some(lh) && lh > 0 {
          style += ";font-size:\{px}px;line-height:\{lh}px"
        }
      }
    }
    if !explicit && rules.get_value("display") is Some(raw) && raw.has_prefix("var(") {
      let display = @css_prepare.resolve_css_variables(raw, vars).trim().to_owned()
      if display is ("none" | "block" | "inline" | "inline-block" | "flex" | "inline-flex" | "grid" | "contents") {
        style += ";display:" + display
      }
    }
    if style == inline { element } else { { ..element, style: Some(style) } }
  }
  ignore(visit(root, None, {}))
}

///|
// A selector used during the top-down cascade has no descendants yet.
// Evaluate lists of local compound selectors bottom-up on the parsed DOM.
fn mark_descendant_lists(root : @html.Element, css : Array[String]) -> Array[String] {
  let markers : Map[String,String] = {}
  fn resolve(args : String) -> String? {
    if markers.get(args) is Some(marker) { return Some(marker) }
    if markers.length() >= 64 { return None }
    for part in args.split(",") {
      let simple = part.trim().to_owned().replace_all(old=":not([data-emoon-css-empty])", new="")
      if !(simple.has_prefix(".") || simple.has_prefix("[")) { return None }
      for c in simple {
        if !(c is ('a'..='z' | 'A'..='Z' | '0'..='9' | '-' | '_' | '.' | '[' | ']' | '=')) { return None }
      }
    }
    guard @css.parse_selector_list(args) is Some(list) else { return None }
    let attr = "data-emoon-has-\{markers.length()}"
    fn mark(el : @html.Element) -> Bool {
      let mut found = false
      for child in el.children {
        if child is Element(item) && mark(item) { found = true }
      }
      if found { el.attributes[attr] = ""; return true }
      el.attributes.remove(attr)
      let mut sel = @css.Element::with_classes(el.tag, el.classes)
      el.attributes.each(fn(k,v) { sel = sel.set_attribute(k,v) })
      @css.matches_selector_list(sel, list)
    }
    ignore(mark(root))
    let replacement = "[\{attr}]"
    markers[args] = replacement
    Some(replacement)
  }
  css.map(fn(sheet) { @css_prepare.resolve_has_lists(sheet, resolve) })
}
