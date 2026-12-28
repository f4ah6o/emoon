///|
// Crater selects the formatting context before expanding display:var().
// Use a small index of formatting declarations and their custom properties
// rather than running a second full cascade over every element.
fn resolve_display_vars(root : @html.Element, prepared : @renderer.PreparedRenderDocument, ctx : @renderer.RenderContext, masks : Map[String,(String,Bool)], gutters : Map[Int,ScrollbarGutter], inert : Map[String,Bool], effects : Map[Int,ScrollStyle]) -> Unit {
  let names : Map[String,Bool] = Map([])
  let mut scrollbar = false
  let mut effects_found = false
  let mut pointer = false
  let mut typography = false
  let hide_scrollbars = @env.get_env_var("EMOON_HIDE_SCROLLBARS") == Some("1")
  fn gutter_prop(key : String) -> Bool {
    key is ("scrollbar-gutter" | "scrollbar-width" | "overflow" | "overflow-y" | "overflow-x")
  }
  fn effect_prop(key : String) -> Bool {
    key is ("outline" | "outline-style" | "outline-width" | "position" | "translate" | "overscroll-behavior" | "overscroll-behavior-x" | "overscroll-behavior-y" | "clip-path" | "list-style" | "list-style-type")
  }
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
      let bar = rule.selector_text.contains("[data-emoon-scrollbar]")
      if bar { scrollbar = true }
      for decl in rule.declarations {
        if gutter_prop(decl.property) { scrollbar = true }
        if effect_prop(decl.property) { effects_found = true }
        if ((bar && decl.property is ("width" | "height")) || gutter_prop(decl.property) || effect_prop(decl.property) ||
            decl.property is ("display" | "font" | "font-size" | "line-height")) && decl.value is Value(v) {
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
      let decls = if rule.selector_text.contains("[data-emoon-scrollbar]") {
        rule.declarations.filter(fn(d) { d.property is ("width" | "height" | "display") }).map(fn(d) {
          { ..d, property: match d.property { "width" => "-emoon-scrollbar-size"; "height" => "-emoon-scrollbar-height"; _ => "-emoon-scrollbar-display" } }
        })
      } else { rule.declarations.filter(fn(d) {
        if d.property is ("text-align" | "font-weight" | "line-height" | "font") { typography = true; return true }
        if d.property == "pointer-events" { pointer = true; return true }
        if gutter_prop(d.property) || effect_prop(d.property) { return true }
        if mask_prop(d.property) { has_masks = true; return true }
        d.property is ("display" | "font-size" | "-webkit-line-clamp" | "-webkit-box-orient") || names.contains(d.property)
      }) }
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
  let reserved : Map[String,Bool] = Map([])
  fn reserve(el : @html.Element) -> Unit {
    el.attributes.remove("data-emoon-scrollbar")
    if el.attributes.get(@renderer.crater_dom_id_attr) is Some(id) { reserved[id] = true }
    if el.attributes.contains("data-emoon-focus") { effects_found = true }
    if el.style is Some(style) {
      if style.contains("overflow") || style.contains("scrollbar-") { scrollbar = true }
      if style.contains("position") || style.contains("translate") || style.contains("overscroll") || style.contains("clip-path") || style.contains("list-style") { effects_found = true }
    }
    if el.id is Some(id) { reserved[id] = true }
    if el.style is Some(style) && style.contains("pointer-events") { pointer = true }
    if el.style is Some(style) && style.contains("mask") { has_masks = true }
    for child in el.children { if child is Element(e) { reserve(e) } }
  }
  reserve(root)
  if !typography && !has_masks && names.is_empty() && !clamps && !scrollbar && !effects_found && !pointer { return }
  let mut serial = 0
  let sheets = [@css.IndexedStylesheet::new(index)]
  let media = Some(@css.MediaEnvironment::with_color_scheme(ctx.viewport_width, ctx.viewport_height, ctx.color_scheme))
  fn visit(el : @html.Element, parent : @css.Element?, inherited : Map[String,String], parent_leading : Double?, centered : Bool, weight : String?, blocked : Bool) -> @html.Element {
    let mut sel = @css.Element::with_classes(el.tag, el.classes)
    if el.id is Some(id) { sel = sel.set_id(id) }
    if parent is Some(p) { sel = sel.set_parent(p) }
    el.attributes.each(fn(k,v) { if k != @renderer.crater_dom_id_attr { sel = sel.set_attribute(k,v) } })
    if scrollbar { sel = sel.set_attribute("data-emoon-scrollbar", "") }
    let inline = el.style.unwrap_or("")
    let inline_mask = inline.contains("mask") && el.children.is_empty()
    let declarations = if !inline.is_empty() && (inline.contains("pointer-events") || inline_mask || scrollbar || effects_found) && @css.parse_stylesheet("*{" + inline + "}").rules is [rule] {
      rule.declarations.filter(fn(d) { mask_prop(d.property) || gutter_prop(d.property) || effect_prop(d.property) || d.property == "pointer-events" })
    } else { [] }
    let rules = @css.cascade_element_indexed(sel, sheets, declarations, media)
    let disabled = match rules.get_value("pointer-events") {
      Some("none") => true
      Some("auto" | "initial" | "all") => false
      _ => blocked
    }
    if disabled && el.id is Some(id) { inert[id] = true }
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
    // The live renderer already supplied a stable id. Static documents may
    // need a private id as well. It is excluded from selector matching.
    fn dom_id() -> Int {
      if el.attributes.get(@renderer.crater_dom_id_attr) is Some(value) {
        let uid = @string.parse_int(value) catch { _ => -1 }
        if uid >= 0 { return uid }
      }
      while reserved.contains(serial.to_string()) { serial += 1 }
      let uid = serial
      serial += 1
      el.attributes[@renderer.crater_dom_id_attr] = uid.to_string()
      uid
    }
    fn resolved(key : String, fallback : String) -> String {
      match rules.get_value(key) {
        Some(v) => @css_prepare.resolve_css_variables(v, vars).trim().to_owned()
        None => fallback
      }
    }
    if effects_found {
      let focus = el.tag is ("textarea"|"input") && el.attributes.contains("data-emoon-focus") &&
        resolved("outline","auto") == "auto" && resolved("outline-style","auto") == "auto" &&
        !(resolved("outline-width","") is ("0"|"0px"))
      let sticky = resolved("position","") == "sticky"
      let translate = resolved("translate","")
      let clip = resolved("clip-path","")
      let none = resolved("list-style-type",resolved("list-style","")) == "none"
      let over = resolved("overscroll-behavior","auto")
      let parts = over.split(" ").filter(fn(v) { !v.is_empty() }).to_array()
      let stop_x = resolved("overscroll-behavior-x",if parts.is_empty() { "auto" } else { parts[0].to_owned() }) is ("contain" | "none")
      let stop_y = resolved("overscroll-behavior-y",if parts.is_empty() { "auto" } else { parts[parts.length()-1].to_owned() }) is ("contain" | "none")
      if focus || sticky || translate != "" || stop_x || stop_y || none || clip.has_prefix("inset(") {
        effects[dom_id()] = { focus, sticky, translate, stop_x, stop_y, no_marker: none, clip }
      }
    }
    if scrollbar && (rules.has("scrollbar-gutter") || rules.has("overflow") || rules.has("overflow-y") || rules.has("overflow-x")) &&
       rules.get_value("-emoon-scrollbar-display") != Some("none") {
      let gutter = resolved("scrollbar-gutter","auto")
      let mode = resolved("scrollbar-width","auto")
      // Chromium on Linux uses non-overlay 15px scrollbars at scale 1.
      fn size(prop : String) -> Double {
        if mode == "thin" { return 10.0 }
        let value = resolved(prop,"15px")
        if value == "0" { return 0.0 }
        font_px(value,0).unwrap_or(15.0).max(0.0)
      }
      if (!hide_scrollbars || gutter != "auto") &&
         gutter is ("auto" | "stable" | "stable both-edges" | "both-edges stable") &&
         mode is ("auto" | "thin") {
        gutters[dom_id()] = { width:size("-emoon-scrollbar-size"), height:size("-emoon-scrollbar-height"),
          stable: gutter != "auto", both: gutter.contains("both-edges"),
          custom: rules.has("-emoon-scrollbar-size") || rules.has("-emoon-scrollbar-height"),
          vertical:false, horizontal:false }
      }
    }
    let mut style = inline
    // Preserve inherited centering unless the child specifies its own alignment.
    let center = !inline.contains("text-align") && (match rules.get_value("text-align") {
      Some("center") => true
      None | Some("inherit" | "unset") => centered
      _ => false
    })
    if center && centered && rules.get_value("text-align") != Some("center") && !(el.tag is ("input" | "textarea" | "select")) {
      style += ";text-align:center"
    }
    let inherited_weight = match rules.get_value("font-weight") {
      None | Some("inherit" | "unset") => weight
      Some(w) => Some(w)
    }
    if rules.get_value("font") == Some("inherit") && !rules.has("font-weight") && !inline.contains("font") && weight is Some(w) {
      style += ";font-weight:" + w
    }
    // Single-line legacy boxes with plain text can use the existing ellipsis path.
    if !explicit && !inline.contains("-webkit-") && !inline.contains("white-space") &&
       rules.get_value("display") == Some("-webkit-box") &&
       rules.get_value("-webkit-line-clamp") == Some("1") &&
       rules.get_value("-webkit-box-orient") == Some("vertical") &&
       !el.children.any(fn(ch) { ch is Element(_) }) {
      style += ";display:block;white-space:nowrap;text-overflow:ellipsis"
    }
    let mut leading = None
    if !inline.contains("font") && !inline.contains("line-height") && el.tag != "pre" {
      // Crater parses explicit inherit as a fresh line-height. Carry only
      // known absolute lengths, never a unitless multiplier or percentage.
      if rules.get_value("line-height") == Some("inherit") ||
         (!rules.has("line-height") && (!rules.has("font") || rules.get_value("font") == Some("inherit"))) {
        leading = parent_leading
        if (rules.has("line-height") || rules.get_value("font") == Some("inherit")) && leading is Some(lh) { style += ";line-height:\{lh}px" }
      }
      if rules.get_value("font") is Some(font) && font.has_prefix("var(") && !rules.has("line-height") {
        if absolute_font_pair(@css_prepare.resolve_css_variables(font, vars)) is Some((px, lh)) {
          leading = Some(lh)
          // A font-size override does not reset the shorthand’s leading.
          if !rules.has("font-size") { style += ";font-size:\{px}px" }
          style += ";line-height:\{lh}px"
        }
      } else if rules.get_value("line-height") is Some(px) && px.has_suffix("px") {
        leading = font_px(px, 0)
      } else if rules.get_value("line-height") is Some(height) && height.has_prefix("calc(") {
        if font_px(@css_prepare.resolve_css_variables(height, vars),0) is Some(lh) && lh > 0 {
          leading = Some(lh)
          if rules.get_value("font-size") is Some(size) && size.has_prefix("calc(") &&
             font_px(@css_prepare.resolve_css_variables(size, vars),0) is Some(px) && px > 0 {
            style += ";font-size:\{px}px"
          }
          style += ";line-height:\{lh}px"
        }
      }
    }
    if !explicit && rules.get_value("display") is Some(raw) && raw.has_prefix("var(") {
      let display = @css_prepare.resolve_css_variables(raw, vars).trim().to_owned()
      if display is ("none" | "block" | "inline" | "inline-block" | "flex" | "inline-flex" | "grid" | "contents") {
        style += ";display:" + display
      }
    }
    for i, child in el.children {
      if child is Element(e) { el.children[i] = Element(visit(e, Some(sel), vars, leading, center, inherited_weight, disabled)) }
    }
    if style == inline { element } else { { ..element, style: Some(style) } }
  }
  ignore(visit(root, None, Map([]), None, false, None, false))
}

///|
// A selector used during the top-down cascade has no descendants yet.
// Evaluate lists of local compound selectors bottom-up on the parsed DOM.
fn mark_descendant_lists(root : @html.Element, css : Array[String]) -> Array[String] {
  let markers : Map[String,String] = Map([])
  fn resolve(args : String) -> String? {
    if markers.get(args) is Some(marker) { return Some(marker) }
    if markers.length() >= 64 { return None }
    // During top-down matching a node cannot see its following siblings.
    // For ~compound and ~compound > * a reverse pass suffices.
    if args.trim().has_prefix("~") {
      let tests = []
      for part in args.split(",") {
        let item = part.trim().to_owned()
        guard item.has_prefix("~") else { return None }
        let sides = item[1:].split(">").to_array()
        guard sides.length() == 1 || (sides.length() == 2 && sides[1].trim() == "*") else { return None }
        let simple = sides[0].trim().to_owned()
        if simple.is_empty() { return None }
        for c in simple {
          if !(c is ('a'..='z' | 'A'..='Z' | '0'..='9' | '-' | '_' | '.' | '[' | ']' | '=')) { return None }
        }
        guard @css.parse_selector_list(simple) is Some(list) else { return None }
        tests.push((list, sides.length() == 2))
      }
      let attr = "data-emoon-has-\{markers.length()}"
      fn siblings(parent : @html.Element) -> Unit {
        let mut later = false
        for i = parent.children.length() - 1; i >= 0; i = i - 1 {
          guard parent.children[i] is Element(el) else { continue }
          siblings(el)
          if later { el.attributes[attr] = ""; continue }
          el.attributes.remove(attr)
          let mut sel = @css.Element::with_classes(el.tag, el.classes)
          el.attributes.each(fn(k,v) { sel = sel.set_attribute(k,v) })
          for condition in tests {
            let (list, needs_child) = condition
            if (!needs_child || el.children.any(fn(c) { c is Element(_) })) && @css.matches_selector_list(sel, list) {
              later = true
              break
            }
          }
        }
      }
      siblings(root)
      let replacement = "[\{attr}]"
      markers[args] = replacement
      return Some(replacement)
    }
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
