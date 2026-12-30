///|
// An inherited number scales with the child's font, while a computed length
// stays fixed. Only explicit requests for normal leading need native metrics.
priv enum WebLeading {
  DefaultNormal
  FontMetrics
  Fixed(Double)
  Multiple(String)
}

///|
// A later font:inherit needs the parent's leading (fixed or relative)
// and weight, even if both came from a shorthand. Only read absolute
// font sizes here. Relative weights still belong to Crater.
fn shorthand_metrics(value : String) -> (String?, WebLeading?) {
  let slash = value.find("/").unwrap_or(value.length())
  let mut weight = None
  let mut size = false
  let prefix = value[:slash].trim().to_owned().replace_all(old="\t", new=" ")
  for part in prefix.split(" ") {
    if part.is_empty() { continue }
    let word = part.to_lower().to_owned()
    if font_px(word, 0) is Some(px) && px > 0 {
      size = true
      break
    }
    match word {
      "bold" => weight = Some("700")
      "normal" | "italic" | "oblique" | "small-caps" => ()
      _ => {
        let w = @string.parse_double(word) catch { _ => 0.0 }
        if w >= 1 && w <= 1000 { weight = Some(w.to_string()) }
      }
    }
  }
  if !size { return (None, None) }
  if slash == value.length() { return (weight, None) }
  let token = font_leading_token(value[slash + 1:])
  if font_px(token, 0) is Some(h) && h >= 0 { return (weight, Some(Fixed(h))) }
  let scale = @string.parse_double(token) catch { _ => return (weight, None) }
  (weight, if scale >= 0 && !scale.is_inf() { Some(Multiple(token)) } else { None })
}

///|
// The private text leaf has a line height but no CSS line-height kind,
// spacing policy or overflow mode. Keep those values out of the DOM.
priv struct TextPaintHint {
  autospace : Bool
  ellipsis : Bool
  baseline : Double?
}

///|
priv enum MaskBox {
  Border
  Padding
  Content
}

///|
priv struct MaskArea {
  bounded : Bool
  horizontal : MaskBox?
  vertical : MaskBox?
}

///|
// For an ordinary CSS box the first geometry in the shorthand supplies
// the origin. The last supplies the clip, unless no-clip was specified.
// A non-repeated, auto-sized gradient covers just the positioning area.
fn mask_area_hint(clip : String, origin : String, repeat : String) -> MaskArea {
  fn box(value : String) -> MaskBox? {
    match value {
      "border-box" | "stroke-box" | "view-box" => Some(Border)
      "padding-box" => Some(Padding)
      "content-box" | "fill-box" => Some(Content)
      _ => None
    }
  }
  let mut bounded = true
  let mut edge : MaskBox = Border
  for word in css_components(clip) {
    if word == "no-clip" { bounded = false }
    if box(word) is Some(value) { edge = value }
  }
  let mut start : MaskBox = Border
  for word in css_components(origin) {
    if box(word) is Some(value) {
      start = value
      break
    }
  }
  let repeats = css_components(repeat).filter(word => word is
    ("repeat-x" | "repeat-y" | "no-repeat" | "repeat" | "space" | "round"))
  let (once_x, once_y) = match repeats {
    ["repeat-x"] => (false, true)
    ["repeat-y"] => (true, false)
    ["no-repeat"] => (true, true)
    [a, b] => (a == "no-repeat", b == "no-repeat")
    _ => (false, false)
  }
  fn limit(once : Bool) -> MaskBox? {
    if !bounded { return if once { Some(start) } else { None } }
    // The border clip has already been applied to both paint and input.
    if edge is Content || (once && start is Content) { Some(Content) } else if edge is Padding || (once && start is Padding) { Some(Padding) } else { None }
  }
  { bounded, horizontal: limit(once_x), vertical: limit(once_y) }
}

///|
// Compositing effects are independent of scroll and positioning ancestry.
priv struct LayerHint {
  isolated : Bool
  promoted : Bool
  z_change : Bool
  paint_clip : Bool
  mask_area : MaskArea?
}

///|
// Hints lost when Crater resolves CSS to lengths and intrinsic control sizes.
priv struct TextLayoutHints {
  scroll_margins : Map[Int, @values.Rect[@values.Dimension]]
  scroll_padding : Map[Int, @values.Rect[@values.Dimension]]
  document_height : Double?
  mut viewport_bar : ScrollbarGutter?
  mut has_fixed : Bool
  mut needs_inline_alignment : Bool
  mut has_absolute : Bool
  positioned_overflow : PositionedOverflow
  mut has_sticky : Bool
  sticky_insets : Map[Int, @values.Rect[@values.Dimension]]
  fixed_containers : Map[Int, Bool]
  local_fixed : Map[Int, Bool]
  layers : Map[Int, LayerHint]
  mut paint_order : PaintLevel?
  mut page_anchor : Bool
  // Root opt-out excludes ordinary flow. A viewport-positioned absolute
  // box can still be selected, in document order, before that fallback.
  mut flow_anchor : Bool
  // Each entry records the exclusive end of its descendant range.
  anchor_order : Array[(Int, Int)]
  live_anchors : Map[Int, String]
  families : Map[Int, String]
  normal_text : Map[Int, Bool]
  normal_lines : Map[Int, (Double, Double)]
  placed_text : Map[String, TextPaintHint]
  auto_inputs : Map[Int, Bool]
  button_edges : Map[Int, ButtonEdge]
  autospace : Map[Int, Bool]
  clip_svg : Map[Int, Bool]
  input_styles : Map[Int, BoxInputStyle]
  pseudo_styles : Map[(Int, String), BoxInputStyle]
  wrapped : Map[Int, WrappedText]
  markers : Map[Int, DecimalMarker]
  corner_shapes : Map[Int, Double]
  pseudo_hosts : Map[Int, (String, Int)]
  placed_corners : Map[(String, Double, Double), Array[(@model.PaintNode, PlacedBox)]]
  borders : Map[Int, @values.Rect[@values.Color?]]
}

///|
fn TextLayoutHints::spaces_text(self : TextLayoutHints, uid : Int?) -> Bool {
  uid is Some(id) && self.autospace.contains(id)
}

///|
// Resolve inherited input properties on the DOM tree, before anonymous
// wrappers and display:contents change the parent seen by the painter.
priv struct BoxInputStyle {
  disabled : Bool
  hidden : Bool
}

///|
fn box_input_style(
  rules : @css.CascadedValues,
  vars : Map[String, String],
  disabled : Bool,
  hidden : Bool,
) -> BoxInputStyle {
  fn keyword(key : String) -> String {
    match rules.get(key) {
      Some({ value: Initial, .. }) => "initial"
      Some({ value: Value(v), .. }) =>
        @css_prepare.resolve_css_variables(v, vars).trim().to_owned().to_lower()
      _ => ""
    }
  }
  let disabled = match keyword("pointer-events") {
    "none" => true
    "auto" | "initial" | "all" | "visible" | "visiblepainted" |
    "visiblefill" | "visiblestroke" | "fill" | "stroke" | "painted" |
    "bounding-box" => false
    _ => disabled
  }
  let hidden = match keyword("visibility") {
    "visible" | "initial" => false
    "hidden" | "collapse" => true
    _ => hidden
  }
  { disabled, hidden }
}

///|
// Use the originating selector for generated boxes. Their own declarations
// can opt back in even when the origin does not accept pointer input.
fn pseudo_input_sheets(
  index : @renderer.PseudoRuleIndex,
  names : Map[String, Bool],
) -> Array[@css.IndexedStylesheet] {
  let sheet = @css.Stylesheet::new(Author)
  let mut found = false
  for rule in index.rules {
    if rule.base_selector is Some(selector) {
      let props = rule.declarations.filter(fn(d) {
        if d.property is ("pointer-events" | "visibility") {
          found = true
          return true
        }
        names.contains(d.property)
      })
      if !props.is_empty() {
        match rule.media_query {
          Some(query) =>
            sheet.add_rule_with_media(rule.base_selector_text, selector, props, query)
          None => sheet.add_rule(rule.base_selector_text, selector, props)
        }
      }
    }
  }
  if found { [@css.IndexedStylesheet::new(sheet)] } else { [] }
}

///|
// Crater selects the formatting context before expanding display:var().
// Use a small index of formatting declarations and their custom properties
// rather than running a second full cascade over every element.
fn resolve_display_vars(
  root : @html.Element,
  prepared : @renderer.PreparedRenderDocument,
  ctx : @renderer.RenderContext,
  masks : Map[String,(String,Bool)],
  gutters : Map[Int,ScrollbarGutter],
  inert : Map[String,Bool],
  effects : Map[Int,ScrollStyle],
  hints : TextLayoutHints,
) -> Unit {
  let available : Map[String, String] = Map([])
  let names : Map[String,Bool] = Map([])
  let mut scrollbar = false
  let mut effects_found = false
  let mut anchors = false
  let mut display_rules = false
  let mut pointer = false
  let mut typography = false
  let mut inputs = false
  let mut buttons = false
  let mut mixes = false
  let mut border_colors = false
  let mut curves = false
  let mut shadow_vars = false
  let hide_scrollbars = @env.get_env_var("EMOON_HIDE_SCROLLBARS") == Some("1")
  fn gutter_prop(key : String) -> Bool {
    key is ("scrollbar-gutter" | "scrollbar-width" | "overflow" | "overflow-y" | "overflow-x")
  }
  let mut insets = false
  fn mask_prop(key : String) -> Bool {
    key is ("mask" | "-webkit-mask" | "mask-image" | "-webkit-mask-image")
  }
  let mut has_masks = false
  // Expand only the local hints. A mask shorthand resets each longhand
  // with its original priority and source order. Resolve variables after
  // cascade so a single var() can supply the image and both boxes.
  fn mask_names(decls : Array[@css.Declaration]) -> Array[@css.Declaration] {
    if !has_masks || !decls.any(d => mask_prop(d.property) ||
      d.property.has_prefix("-webkit-mask-")) { return decls }
    let out = []
    for d in decls {
      match d.property {
        "mask" | "-webkit-mask" =>
          for property in ["mask-image", "mask-clip", "mask-origin", "mask-repeat"] {
            out.push({ ..d, property })
          }
        "-webkit-mask-image" | "-webkit-mask-clip" | "-webkit-mask-origin" |
        "-webkit-mask-repeat" =>
          out.push({ ..d, property: d.property[8:].to_owned() })
        _ => out.push(d)
      }
    }
    out
  }
  fn layer_prop(key : String) -> Bool {
    key is ("transform" | "rotate" | "scale" | "perspective" | "will-change" |
      "isolation" | "transform-style" | "backface-visibility" | "mix-blend-mode" |
      "content-visibility" | "contain" | "mask-clip" | "-webkit-mask-clip" |
      "mask-origin" | "-webkit-mask-origin" | "mask-repeat" | "-webkit-mask-repeat")
  }
  fn effect_prop(key : String) -> Bool {
    (insets && (key.has_prefix("scroll-margin") || key.has_prefix("scroll-padding"))) ||
    key is ("visibility" | "outline" | "outline-style" | "outline-width" | "position" | "translate" | "overflow-anchor" | "overscroll-behavior" | "overscroll-behavior-x" | "overscroll-behavior-y" | "clip-path" | "list-style" | "list-style-type") ||
    (anchors && layer_prop(key))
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
        if decl.property is ("background" | "background-color") &&
           decl.value is Value(v) && v.has_prefix("color-mix(") && v.contains("var(") {
          mixes = true
          collect(v)
        }
        if border_color_property(decl.property) && decl.value is Value(v) &&
          (decl.property.has_suffix("-color") || v.contains("rgb") || v.contains("var(") || v.contains("color-mix(")) {
          border_colors = true
          collect(v)
        }
        if decl.property == "box-shadow" && decl.value is Value(v) && v.contains("var(") {
          shadow_vars = true
          collect(v)
        }
        if decl.property == "corner-shape" && decl.value is Value(v) {
          curves = true
          collect(v)
        }
        if gutter_prop(decl.property) { scrollbar = true }
        if mask_prop(decl.property) {
          has_masks = true
          effects_found = true
          if decl.value is Value(v) { collect(v) }
        }
        if decl.property is ("overflow-anchor" | "position" | "translate") ||
          layer_prop(decl.property) || mask_prop(decl.property) {
          anchors = true
        }
        if decl.property.has_prefix("scroll-margin") || decl.property.has_prefix("scroll-padding") {
          insets = true
        }
        if effect_prop(decl.property) { effects_found = true }
        if decl.property == "display" && !bar { display_rules = true }
        if ((bar && decl.property is ("width" | "height")) || gutter_prop(decl.property) || effect_prop(decl.property) ||
            decl.property is ("pointer-events" | "display" | "font" | "font-family" | "font-size" | "font-weight" | "line-height" | "text-autospace")) && decl.value is Value(v) {
          collect(v)
        }
      }
    }
  }
  let mut clamps = prepared.stylesheets.any(fn(sheet) {
    sheet.rules.any(fn(rule) { rule.declarations.any(fn(d) { d.property == "-webkit-line-clamp" }) })
  })
  // PaintNode retains tag#id only. Reserve existing IDs before temporarily
  // tagging anonymous masks; these keys must not enter the hit-test map.
  // A name can block a whole surface only when it uniquely identifies
  // its owner. Repeated author IDs still have distinct layout identities.
  let reserved : Map[String, Int] = Map([])
  fn reserve_id(id : String) -> Unit {
    reserved[id] = reserved.get(id).unwrap_or(0) + 1
  }
  let synthetic : Map[Int, Bool] = Map([])
  let ordered : Array[@html.Element] = []
  // A local use can precede or follow its template. Reserve every ID as
  // usual, even in templates which will not need a display cascade.
  let uses : Map[String,Bool] = Map([])
  fn reserve(el : @html.Element) -> Unit {
    // Both the first HTML paint and later live snapshots need the same
    // empty caret line. Add it only to the private rendering tree, after
    // :empty matching, so it follows line-height and any authored minimum.
    if el.children.is_empty() && el.attributes.get("contenteditable") is Some(mode) &&
      mode.to_lower() is ("" | "true" | "plaintext-only") &&
      !(el.tag is ("input" | "textarea" | "select" | "img" | "svg" | "br" | "hr")) {
      el.children.push(Text("\u{200b}"))
    }
    if el.tag == "ol" { ordered.push(el) }
    if el.tag == "input" { inputs = true }
    if el.tag == "button" { typography = true; buttons = true }
    if el.tag == "svg" { scrollbar = true }
    if el.tag == "use" {
      if el.attributes.get("href") is Some(ref_id) { uses[ref_id] = true }
      if el.attributes.get("xlink:href") is Some(ref_id) { uses[ref_id] = true }
    }
    el.attributes.remove("data-emoon-scrollbar")
    if el.attributes.get(@renderer.crater_dom_id_attr) is Some(id) { reserve_id(id) }
    if el.attributes.contains("data-emoon-focus") { effects_found = true }
    if el.style is Some(style) {
      if style.contains("corner-shape") {
        curves = true
        collect(style)
      }
      if style.contains("box-shadow") && style.contains("var(") {
        shadow_vars = true
        collect(style)
      }
      if style.contains("border") && (style.contains("-color") || style.contains("rgb") || style.contains("var(") || style.contains("color-mix(")) {
        border_colors = true
        collect(style)
      }
      if style.contains("-webkit-line-clamp") { clamps = true }
      if style.contains("font") || style.contains("line-height") || style.contains("text-autospace") {
        typography = true
        collect(style)
      }
      if style.contains("overflow") || style.contains("scrollbar-") { scrollbar = true }
      if style.contains("visibility") {
        effects_found = true
        collect(style)
      }
      if style.contains("scroll-margin") || style.contains("scroll-padding") {
        insets = true
        effects_found = true
        collect(style)
      }
      if style.contains("overflow-anchor") || style.contains("position") ||
        style.contains("transform") || style.contains("translate") ||
        style.contains("rotate") || style.contains("scale") ||
        style.contains("perspective") || style.contains("will-change") || style.contains("isolation") ||
        style.contains("content-visibility") || style.contains("contain") ||
        style.contains("backface-visibility") ||
        style.contains("mix-blend-mode") || style.contains("mask") {
        anchors = true
        effects_found = true
        collect(style)
      }
      if style.contains("position") || style.contains("translate") || style.contains("overscroll") || style.contains("clip-path") || style.contains("list-style") { effects_found = true }
    }
    if el.id is Some(id) { reserve_id(id) }
    if el.style is Some(style) && style.contains("pointer-events") {
      pointer = true
      collect(style)
    }
    if el.style is Some(style) && style.contains("mask") { has_masks = true }
    for child in el.children { if child is Element(e) { reserve(e) } }
  }
  reserve(root)
  let mut serial = 0
  // The live renderer already supplied a stable id. Static documents may
  // need a private id as well. It is excluded from selector matching.
  fn layout_id(el : @html.Element) -> Int {
    if el.attributes.get(@renderer.crater_dom_id_attr) is Some(value) {
      let uid = @string.parse_int(value) catch { _ => -1 }
      if uid >= 0 { return uid }
    }
    while reserved.contains(serial.to_string()) { serial += 1 }
    let uid = serial
    serial += 1
    synthetic[uid] = true
    el.attributes[@renderer.crater_dom_id_attr] = uid.to_string()
    uid
  }
  for list in ordered { collect_ordered_items(list, layout_id, hints.markers) }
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
  let controls = @css.Stylesheet::new(Author)
  for sheet in prepared.stylesheets {
    for rule in sheet.rules {
      // Keep form-control declarations out of the cascade used for every
      // text run. This second index is queried only for actual buttons.
      if buttons && !rule.selector_text.contains("[data-emoon-scrollbar]") {
        let props = rule.declarations.filter(d => button_property(d.property))
        if !props.is_empty() {
          match rule.media_query {
            Some(query) => controls.add_rule_with_media(rule.selector_text, rule.selector, props, query)
            None => controls.add_rule(rule.selector_text, rule.selector, props)
          }
        }
      }
      let decls = if rule.selector_text.contains("[data-emoon-scrollbar]") {
        rule.declarations.filter(fn(d) { d.property is ("width" | "height" | "display") }).map(fn(d) {
          { ..d, property: match d.property { "width" => "-emoon-scrollbar-size"; "height" => "-emoon-scrollbar-height"; _ => "-emoon-scrollbar-display" } }
        })
      } else { rule.declarations.filter(fn(d) {
        if d.property is ("text-align" | "font-family" | "font-weight" | "line-height" | "font" | "text-autospace") { typography = true; return true }
        if buttons && d.property == "color-scheme" { return true }
        if d.property == "pointer-events" { pointer = true; return true }
        if d.property == "corner-shape" { return true }
        if shadow_vars && d.property == "box-shadow" { return true }
        if border_colors && border_color_property(d.property) { return true }
        if mixes && d.property is ("background" | "background-color") { return true }
        if gutter_prop(d.property) || effect_prop(d.property) { return true }
        if mask_prop(d.property) { has_masks = true; return true }
        d.property is ("width" | "box-sizing" | "display" | "font-size" | "-webkit-line-clamp" | "-webkit-box-orient") || names.contains(d.property)
      }) }
      if !decls.is_empty() {
        let decls = mask_names(decls)
        match rule.media_query {
          Some(query) => index.add_rule_with_media(rule.selector_text, rule.selector, decls, query)
          None => index.add_rule(rule.selector_text, rule.selector, decls)
        }
      }
    }
  }
  if !inputs && !display_rules && !curves && !border_colors && !typography && !has_masks && names.is_empty() && !clamps && !scrollbar && !effects_found && !pointer { return }
  let sheets = [@css.IndexedStylesheet::new(index)]
  let button_sheets = if buttons { [@css.IndexedStylesheet::new(controls)] } else { [] }
  let before = pseudo_input_sheets(prepared.before_index, names)
  let after = pseudo_input_sheets(prepared.after_index, names)
  narrow_style_candidates(root, sheets, scrollbars=scrollbar)
  let mut body_can_style_bar = true
  let media = Some(@css.MediaEnvironment::with_color_scheme(ctx.viewport_width, ctx.viewport_height, ctx.color_scheme))
  fn visit(el : @html.Element, parent : @css.Element?, inherited : Map[String,String], parent_leading : WebLeading?, centered : Bool, weight : String?, blocked : Bool, inherited_spacing : Bool, inherited_family : String?, in_svg : Bool, viewport_container : Bool, flow : Bool, dark_controls : Bool, in_disabled_group : Bool, parent_hidden : Bool) -> @html.Element {
    let mut sel = @css.Element::with_classes(el.tag, el.classes)
    if el.id is Some(id) { sel = sel.set_id(id) }
    if parent is Some(p) { sel = sel.set_parent(p) }
    el.attributes.each(fn(k,v) { if k != @renderer.crater_dom_id_attr { sel = sel.set_attribute(k,v) } })
    if scrollbar { sel = sel.set_attribute("data-emoon-scrollbar", "") }
    let inline = el.style.unwrap_or("")
    let input_type = if el.tag == "input" { el.attributes.get("type").unwrap_or("text").to_lower() } else { "" }
    let text_input = el.tag == "input" && input_type is
      ("" | "text" | "number" | "tel" | "email" | "url" | "password" | "search")
    let inline_mask = inline.contains("mask") && el.children.is_empty()
    let inline_font = inline.contains("font") || inline.contains("line-height") || inline.contains("text-autospace")
    let inline_border = border_colors && inline.contains("border")
    let inline_curve = curves && inline.contains("corner-shape")
    let inline_shadow = shadow_vars && inline.contains("box-shadow")
    let inline_clamp = clamps && (inline.contains("display") || inline.contains("-webkit-"))
    let declarations = if !inline.is_empty() && (inline.contains("pointer-events") || inline_mask || (buttons && (el.tag == "button" || inline.contains("color-scheme"))) || text_input || inline_font || inline_curve || inline_shadow || inline_border || inline_clamp || scrollbar || effects_found) && @css.parse_stylesheet("*{" + inline + "}").rules is [rule] {
      rule.declarations.filter(fn(d) { d.property == "color-scheme" || (el.tag == "button" && button_property(d.property)) || mask_prop(d.property) || gutter_prop(d.property) || effect_prop(d.property) || d.property == "pointer-events" ||
        (inline_curve && d.property == "corner-shape") ||
        (inline_shadow && d.property == "box-shadow") ||
        (inline_border && border_color_property(d.property)) ||
        (inline_font && d.property is ("font" | "font-family" | "font-size" | "font-weight" | "line-height" | "text-autospace")) ||
        (inline_clamp && d.property is ("display" | "-webkit-line-clamp" | "-webkit-box-orient")) ||
        (text_input && d.property is ("box-sizing" | "width")) })
    } else { [] }
    let rules = @css.cascade_element_indexed(sel, sheets, mask_names(declarations), media)
    let mut element = el
    if (has_masks || inline_mask) && el.children.is_empty() && !(el.tag is ("img" | "svg")) {
      if rules.get_value("mask-image") is Some(value) &&
        mask_source(value) is Some(src) {
        while reserved.contains("__emoon_mask_\{serial}") { serial += 1 }
        let id = el.id.unwrap_or("__emoon_mask_\{serial}")
        serial += 1
        masks[el.tag + "#" + id] = (src, el.id is None)
        element = { ..el, id: Some(id) }
      }
    }
    let mut vars = inherited
    let properties = rules.properties()
    if inline.contains("--") || properties.any(fn(k) { names.contains(k) }) { vars = inherited.copy() }
    for key in properties {
      if names.contains(key) && rules.get_value(key) is Some(v) { vars[key] = v }
    }
    let mut explicit = false
    let mut positioned = false
    if inline != "" {
      for part in inline.split(";") {
        let decl = part.trim().to_owned()
        if decl.find(":") is Some(i) {
          let key = decl[:i].trim().to_owned()
          if key.to_lower() == "display" { explicit = true }
          if key.to_lower() == "position" { positioned = true }
          if names.contains(key) { vars[key] = decl[i+1:].trim().to_owned() }
        }
      }
    }
    fn resolved(key : String, fallback : String) -> String {
      match rules.get_value(key) {
        Some(v) => @css_prepare.resolve_css_variables(v, vars).trim().to_owned()
        None => fallback
      }
    }
    let input = box_input_style(rules, vars, blocked, parent_hidden)
    let { disabled, hidden } = input
    if disabled && el.id is Some(id) && reserved.get(id) == Some(1) {
      inert[id] = true
    }
    if disabled || hidden || blocked || parent_hidden ||
      rules.has("pointer-events") || rules.has("visibility") {
      hints.input_styles[layout_id(el)] = input
    }
    fn pseudo(tag : String, list : Array[@css.IndexedStylesheet]) -> Unit {
      if list.is_empty() { return }
      let own = @css.cascade_element_indexed(sel, list, [], media)
      if !own.has("pointer-events") && !own.has("visibility") { return }
      let mut pseudo_vars = vars
      if !names.is_empty() {
        for key in own.properties() {
          if names.contains(key) && own.get_value(key) is Some(value) {
            if physical_equal(pseudo_vars, vars) { pseudo_vars = vars.copy() }
            pseudo_vars[key] = value
          }
        }
      }
      hints.pseudo_styles[(layout_id(el), tag)] = box_input_style(
        own, pseudo_vars, disabled, hidden,
      )
    }
    if !before.is_empty() { pseudo("#pseudo::before", before) }
    if !after.is_empty() { pseudo("#pseudo::after", after) }
    if insets {
      if properties.any(fn(k) { k.has_prefix("scroll-margin") }) {
        let target = match el.tag {
          "html" => -1
          "body" => -2
          _ => layout_id(el)
        }
        hints.scroll_margins[target] = reveal_insets(rules, vars, "scroll-margin", ctx)
      }
      if properties.any(fn(k) { k.has_prefix("scroll-padding") }) {
        let port = if el.tag == "html" { -1 } else { layout_id(el) }
        hints.scroll_padding[port] = reveal_insets(rules, vars, "scroll-padding", ctx)
      }
    }
    if curves && rules.has("corner-shape") {
      let power = corner_power(resolved("corner-shape", "round"))
      if power != 2 { hints.corner_shapes[layout_id(el)] = power }
    }
    // An embedded SVG has a clipped viewport by default. Respect explicit
    // presentation attributes and the CSS cascade, including visible.
    if el.tag == "svg" && parent is Some(_) &&
      el.attributes.get("overflow").unwrap_or("hidden") == "hidden" &&
      !rules.has("overflow") && !rules.has("overflow-x") && !rules.has("overflow-y") {
      hints.clip_svg[layout_id(el)] = true
    }
    let mut child_viewport = viewport_container
    let mut child_flow = flow
    let anchor_start = hints.anchor_order.length()
    let position = if effects_found { resolved("position", "").to_lower() } else { "" }
    if anchors {
      let transform = resolved("transform", "none").to_lower()
      let transformed = transform != "none" ||
        resolved("translate", "none").to_lower() != "none" ||
        resolved("rotate", "none").to_lower() != "none" ||
        resolved("scale", "none").to_lower() != "none"
      // Keep positioning, promotion and isolation separate. In particular
      // a hint for mask or opacity must not reparent a fixed child.
      let mut fixed_box = transformed ||
        resolved("perspective", "none").to_lower() != "none" ||
        resolved("transform-style", "flat").to_lower() == "preserve-3d"
      let auto_paint = resolved("content-visibility", "visible").to_lower() == "auto"
      let promoted = resolved("backface-visibility", "visible").to_lower() == "hidden"
      let mut isolated = position == "fixed" ||
        resolved("isolation", "auto").to_lower() == "isolate" ||
        resolved("mix-blend-mode", "normal").to_lower() is
          ("multiply" | "screen" | "overlay" | "darken" | "lighten" | "color-dodge" |
           "color-burn" | "hard-light" | "soft-light" | "difference" | "exclusion" |
           "hue" | "saturation" | "color" | "luminosity" | "plus-lighter")
      let mut z_change = false
      if rules.has("will-change") {
        for key in resolved("will-change", "").to_lower().split(",") {
          match key.trim().to_owned() {
            "transform" | "translate" | "rotate" | "scale" | "perspective" |
            "filter" | "backdrop-filter" | "contain" | "transform-style" => fixed_box = true
            "opacity" | "clip-path" | "isolation" | "mix-blend-mode" |
            "mask" | "mask-image" | "-webkit-mask" | "-webkit-mask-image" => isolated = true
            "z-index" => z_change = true
            _ => ()
          }
        }
      }
      let mut mask_area : MaskArea? = None
      if has_masks && rules.has("mask-image") {
        let image = resolved("mask-image", "").to_lower()
        if image.contains("url(") || image.contains("gradient(") || image.contains("image-set(") {
          isolated = true
          mask_area = Some(mask_area_hint(
            resolved("mask-clip", "border-box").to_lower(),
            resolved("mask-origin", "border-box").to_lower(),
            resolved("mask-repeat", "repeat").to_lower(),
          ))
        }
      }
      // Crater also sets contain.paint for filters to establish a
      // containing block. Only explicit paint containment clips overflow.
      let paint_clip = auto_paint || (rules.has("contain") &&
        resolved("contain", "").to_lower().split(" ").any(fn(v) {
          v.trim().to_owned() is ("paint" | "content" | "strict")
        }))
      if fixed_box || paint_clip { hints.fixed_containers[layout_id(el)] = true }
      if isolated || promoted || z_change || paint_clip {
        hints.layers[layout_id(el)] = { isolated, promoted, z_change, paint_clip, mask_area }
      }
      if flow || viewport_container {
        let off = resolved("overflow-anchor", "auto").to_lower() == "none"
        if el.tag == "body" && off { hints.page_anchor = false }
        if el.tag == "html" && off { hints.flow_anchor = false }
        let positioned = position is ("relative" | "absolute" | "sticky" | "fixed")
        // A positioned or transformed ancestor establishes the containing
        // block even for an identity transform. Overflow alone does not.
        if positioned || transformed { child_viewport = false }
        child_flow = flow && !off && position != "fixed"
        let independent = viewport_container && position == "absolute" && !off
        if independent || (child_flow && (positioned || transformed)) {
          let id = layout_id(el)
          hints.anchor_order.push((id, anchor_start + 1))
          // Layout-only IDs may be reused on the next snapshot. Keep
          // motion history only for nodes identified by the renderer.
          if !synthetic.contains(id) {
            // An identity operation still establishes a transform context.
            hints.live_anchors[id] = if !transformed { "" } else if transform.find("(") is Some(i) {
              transform[:i].to_owned()
            } else { "individual" }
          }
        }
      }
    }
    let is_anchor = hints.anchor_order.length() > anchor_start
    if effects_found {
      let focus = el.tag is ("textarea"|"input") && el.attributes.contains("data-emoon-focus") &&
        resolved("outline","auto") == "auto" && resolved("outline-style","auto") == "auto" &&
        !(resolved("outline-width","") is ("0"|"0px"))
      if position == "fixed" { hints.has_fixed = true }
      if position == "absolute" { hints.has_absolute = true }
      let sticky = position == "sticky"
      if sticky { hints.has_sticky = true }
      let translate = resolved("translate", "")
      if translate != "" && translate != "none" {
        let parts = margin_components(translate)
        if parts.length() >= 1 && parts.length() <= 3 {
          let dx = scroll_dimension(parts[0], ctx)
          let dy = if parts.length() > 1 {
            scroll_dimension(parts[1], ctx)
          } else { Length(0.0) }
          hints.positioned_overflow.translations[layout_id(el)] = (dx, dy)
        }
      }
      let clip = resolved("clip-path","")
      let none = resolved("list-style-type",resolved("list-style","")) == "none"
      let over = resolved("overscroll-behavior","auto")
      let parts = over.split(" ").filter(fn(v) { !v.is_empty() }).to_array()
      let stop_x = resolved("overscroll-behavior-x",if parts.is_empty() { "auto" } else { parts[0].to_owned() }) is ("contain" | "none")
      let stop_y = resolved("overscroll-behavior-y",if parts.is_empty() { "auto" } else { parts[parts.length()-1].to_owned() }) is ("contain" | "none")
      if focus || sticky || stop_x || stop_y || none || clip.has_prefix("inset(") {
        effects[layout_id(el)] = { focus, sticky, stop_x, stop_y, no_marker: none, clip }
      }
    }
    let local_bar = rules.has("scrollbar-gutter") || rules.has("overflow") ||
      rules.has("overflow-y") || rules.has("overflow-x")
    if scrollbar && (local_bar || el.tag == "html" || el.tag == "body") {
      let hide = resolved("-emoon-scrollbar-display", "auto") == "none"
      let custom = rules.has("-emoon-scrollbar-size") || rules.has("-emoon-scrollbar-height")
      let gutter = resolved("scrollbar-gutter","auto")
      let mode = resolved("scrollbar-width","auto")
      // Chromium on Linux uses non-overlay 15px scrollbars at scale 1.
      fn size(prop : String) -> Double {
        if mode == "thin" { return 10.0 }
        let value = resolved(prop,"15px")
        if value == "0" { return 0.0 }
        font_px(value,0).unwrap_or(15.0).max(0.0)
      }
      // Standard scrollbar properties belong to HTML. The legacy
      // pseudo may instead style the document through its body.
      if el.tag == "html" && hints.viewport_bar is Some(_) {
        body_can_style_bar = !custom && mode == "auto"
        hints.viewport_bar = if (hide && mode == "auto") || mode == "none" {
          None
        } else {
          Some({
            width: size("-emoon-scrollbar-size"), height: size("-emoon-scrollbar-height"),
            stable: gutter.contains("stable"), both: gutter.contains("both-edges"),
            custom: custom && mode == "auto", vertical: false, horizontal: false,
          })
        }
      } else if el.tag == "body" && body_can_style_bar && hints.viewport_bar is Some(bar) {
        if hide {
          hints.viewport_bar = None
        } else if custom {
          hints.viewport_bar = Some({
            ..bar, width: size("-emoon-scrollbar-size"), height: size("-emoon-scrollbar-height"),
            custom: true,
          })
        }
      }
      if local_bar && !hide && (!hide_scrollbars || gutter != "auto") &&
         gutter is ("auto" | "stable" | "stable both-edges" | "both-edges stable") &&
         mode is ("auto" | "thin") {
        gutters[layout_id(el)] = { width:size("-emoon-scrollbar-size"), height:size("-emoon-scrollbar-height"),
          stable: gutter != "auto", both: gutter.contains("both-edges"),
          custom,
          vertical:false, horizontal:false }
      }
    }
    if border_colors && properties.any(border_color_property) &&
       border_color_hints(rules, vars) is Some(colors) {
      hints.borders[layout_id(el)] = colors
    }
    let mut style = inline
    let dark_controls = if buttons && rules.has("color-scheme") {
      let scheme = resolved("color-scheme", "normal").to_lower()
      if scheme is ("inherit" | "unset") { dark_controls } else {
        scheme.contains("dark") && (!scheme.contains("light") || ctx.color_scheme is Dark)
      }
    } else { dark_controls }
    let mut reset_button = false
    if el.tag == "button" {
      let props = @css.cascade_element_indexed(sel, button_sheets, declarations, media)
      reset_button = props.get_value("all") is Some("unset")
      let (defaults, edge) = button_defaults(
        el, props, rules, dark_controls, in_disabled_group || el.attributes.contains("disabled"),
      )
      if edge is Some(b) { hints.button_edges[layout_id(el)] = b }
      style += defaults
    }
    // Scoped custom properties can only be expanded after the cascade.
    // The shorthand parser can split a var() fallback into several shadow
    // layers. Expand the winning value first, preserving the scope of its
    // custom properties. Only append a single inert shadow declaration.
    if shadow_vars && rules.get_value("box-shadow") is Some(raw) && raw.contains("var(") {
      let value = resolved("box-shadow", "")
      if value.contains("inset") && !value.contains("var(") &&
        value.to_array().all(fn(c) {
          c is ('a'..='z' | 'A'..='Z' | '0'..='9' | '#' | '.' | ',' | '%' | '(' | ')' |
               '-' | '+' | '/' | ' ' | '\t' | '\n' | '\r')
        }) {
        style += ";box-shadow:" + value
      }
    }
    // Mixing a solid color with transparent changes alpha once. Reuse
    // the stylesheet normalization here for simple variable-backed fills.
    if mixes && !inline.contains("background") {
      let key = if rules.has("background") { "background" } else { "background-color" }
      if !(rules.has("background") && rules.has("background-color")) &&
         rules.get_value(key) is Some(raw) && raw.has_prefix("color-mix(in srgb,") {
        let value = resolved(key, "")
        let color = @css_prepare.resolve_color_mix(value)
        if color.has_prefix("rgba(") && color.has_suffix(")") &&
           !color.contains(";") && !color[5:color.length() - 1].contains(")") {
          style += ";" + key + ":" + color
        }
      }
    }
    if text_input {
      // Search fields use border-box in Chromium. Other single-line edit
      // controls default to content-box unless the author has changed it.
      if !rules.has("box-sizing") && input_type != "search" {
        style += ";box-sizing:content-box"
      }
      if resolved("width", "auto") == "auto" { hints.auto_inputs[layout_id(el)] = true }
    }
    // Chromium centers a button's label by default. An author declaration
    // (including start, inherit or initial) takes precedence over this UA rule.
    let button_center = el.tag == "button" && !reset_button && !rules.has("text-align") && !inline.contains("text-align")
    let center = !inline.contains("text-align") && (match rules.get_value("text-align") {
      Some("center") => true
      None => button_center || centered
      Some("inherit" | "unset") => centered
      _ => false
    })
    if button_center || (center && centered && rules.get_value("text-align") != Some("center") &&
      !(el.tag is ("input" | "textarea" | "select"))) {
      style += ";text-align:center"
    }
    // Crater can drop a weight at an intermediate wrapper or when the
    // leaf has its own font size. Forward only computed numeric values.
    // A new font shorthand resets the weight, as do native form controls.
    // Shorthands and longhands are indexed separately.
    fn reset_by_font(property : String) -> Bool {
      rules.get("font") is Some(short) && rules.get(property) is Some(long) &&
      short.compare_precedence(long) > 0
    }
    let local_weight = if reset_by_font("font-weight") { "" } else {
      resolved("font-weight", "").to_lower()
    }
    let font = rules.get_value("font")
    let inherit_font = font is Some("inherit" | "unset")
    let family = if rules.has("font-family") && !reset_by_font("font-family") {
      match resolved("font-family", "") {
        "inherit" | "unset" => inherited_family
        value => web_family_stack(value, available)
      }
    } else if inherit_font {
      inherited_family
    } else if font is Some(raw) {
      let resolved_font = @css_prepare.resolve_css_variables(raw, vars)
      let reset = reset_by_font("font-family")
      if (reset || resolved_font.contains(",")) && shorthand_families(resolved_font) is Some(list) {
        web_family_stack(list, available, reset~)
      } else { None }
    } else if el.tag is ("textarea" | "input" | "select" | "button" | "code" |
                         "pre" | "samp" | "kbd" | "tt") {
      None
    } else { inherited_family }
    // Inline formatting also uses the parent face for its baseline,
    // even when all the text belongs to an inline child.
    if family is Some(f) && !el.children.is_empty() {
      hints.families[layout_id(el)] = f
    }
    let (short_weight, short_leading) = match font {
      Some(value) if !inherit_font => shorthand_metrics(value)
      _ => (None, None)
    }
    let inherit_weight = local_weight is ("inherit" | "unset") ||
      (local_weight == "" && inherit_font)
    let inherited_weight = match local_weight {
      "inherit" | "unset" => weight
      "bold" => Some("700")
      "normal" | "initial" => Some("400")
      "" if inherit_font => weight
      "" if font is Some(_) => short_weight
      "" if el.tag is ("input" | "textarea" | "button" | "select") => None
      "" if el.tag is ("b" | "strong" | "h1" | "h2" | "h3" | "h4" | "h5" | "h6" | "th") =>
        Some("700")
      "" => weight
      value => {
        let w = @string.parse_double(value) catch { _ => 0.0 }
        if w >= 1 && w <= 1000 { Some(w.to_string()) } else { None }
      }
    }
    if inherited_weight is Some(w) &&
      (inherit_weight || (local_weight == "" && font is None &&
        w != "400" && el.children.any(fn(ch) { ch is Text(_) }))) {
      style += ";font-weight:" + w
    }
    // Single-line legacy boxes with plain text can use the existing ellipsis path.
    if clamps && !inline.contains("white-space") &&
       rules.get_value("display") == Some("-webkit-box") &&
       rules.get_value("-webkit-line-clamp") == Some("1") &&
       rules.get_value("-webkit-box-orient") == Some("vertical") &&
       !el.children.any(fn(ch) { ch is Element(_) }) {
      style += ";display:block;white-space:nowrap;text-overflow:ellipsis"
    }
    let mut leading : WebLeading? = None
    if el.tag != "pre" {
      let height = if reset_by_font("line-height") {
        None
      } else {
        rules.get_value("line-height")
      }
      let inherits = height is Some("inherit" | "unset") ||
        (height is None && font is Some("inherit" | "unset"))
      if inherits || (height is None && font is None) {
        leading = parent_leading
        match parent_leading {
          Some(Fixed(lh)) if inherits => style += ";line-height:\{lh}px"
          Some(Multiple(value)) if inherits || rules.has("font-size") =>
            style += ";line-height:" + value
          Some(DefaultNormal) if inherits => leading = Some(FontMetrics)
          _ => ()
        }
      } else if height is Some(raw) {
        let value = resolved("line-height", "")
        if value is ("normal" | "initial") {
          leading = Some(FontMetrics)
        } else if font_px(value, 0) is Some(lh) && lh >= 0 {
          leading = Some(Fixed(lh))
          // A later font-size makes Crater rescale even a line-height
          // specified in px. Restore the winning fixed length after the
          // size, except where a font shorthand resets the leading.
          let size_after = rules.get("font-size") is Some(size) &&
            rules.get("line-height") is Some(line) &&
            (size.source_order > line.source_order || inline.contains("font-size")) &&
            !(rules.get("font") is Some(short) && short.compare_precedence(line) > 0)
          if raw != value || raw.has_prefix("calc(") || size_after {
            if rules.get_value("font-size") is Some(size) && size.has_prefix("calc(") &&
               font_px(resolved("font-size", ""),0) is Some(px) && px > 0 {
              style += ";font-size:\{px}px"
            }
            style += ";line-height:\{lh}px"
          }
        } else {
          let multiple = @string.parse_double(value) catch { _ => -1.0 }
          if multiple >= 0 && !multiple.is_inf() {
            leading = Some(Multiple(value))
            if raw != value { style += ";line-height:" + value }
          }
        }
      } else if font is Some(raw) && raw.has_prefix("var(") {
        if absolute_font_pair(@css_prepare.resolve_css_variables(raw, vars)) is Some((px, lh)) {
          leading = Some(Fixed(lh))
          // A font-size override does not reset the shorthand’s leading.
          if !rules.has("font-size") { style += ";font-size:\{px}px" }
          style += ";line-height:\{lh}px"
        }
      } else {
        leading = short_leading
      }
    }
    // Only an explicit normal opts in. Keep inherited spacing through
    // wrappers and honor local resets, including in code and preformatted text.
    let spacing = match resolved("text-autospace", "inherit").to_lower() {
      "normal" => true
      "no-autospace" | "initial" | "revert" => false
      _ => inherited_spacing
    }
    if spacing && el.children.any(fn(c) { c is Text(_) }) {
      hints.autospace[layout_id(el)] = true
    }
    if el.tag == "button" && !rules.has("line-height") &&
      (!rules.has("font") || (inherit_font && parent_leading is (None | Some(DefaultNormal)))) {
      leading = Some(FontMetrics)
    }
    if leading is Some(FontMetrics) && el.children.any(fn(c) { c is Text(_) }) {
      hints.normal_text[layout_id(el)] = true
    }
    // Crater tests an inline child in isolation before combining its
    // text with the parent. A descendant selector is invisible there.
    // Carry the winning structural declarations on the private style
    // only, leaving the author's attributes and selector matches intact.
    let plain_inline = el.id is None && el.classes.is_empty() && !in_svg &&
      el.tag is ("abbr" | "bdi" | "bdo" | "cite" | "code" | "data" | "dfn" |
        "em" | "i" | "kbd" | "label" | "mark" | "output" | "q" | "samp" |
        "small" | "span" | "sub" | "sup" | "time" | "var")
    if !explicit && rules.get_value("display") is Some(raw) &&
       (plain_inline || raw.has_prefix("var(")) {
      let display = @css_prepare.resolve_css_variables(raw, vars).trim().to_owned().to_lower()
      if display is ("none" | "block" | "inline-block" | "flex" | "inline-flex" | "grid" | "inline-grid") ||
         (raw.has_prefix("var(") && display is ("inline" | "contents")) {
        style += ";display:" + display
      }
    }
    if plain_inline && !positioned {
      let position = resolved("position", "").to_lower()
      if position is ("absolute" | "fixed" | "relative" | "sticky") {
        style += ";position:" + position
      }
    }
    // Only outer, definitions-only SVGs are cleared by resolve_sprite_icons.
    // Keep the markup intact for selector matching and instance expansion.
    let definitions = !in_svg && el.tag == "svg" && only_symbol_definitions(el.children)
    let nested = in_svg || el.tag is ("svg" | "symbol")
    let disabled_group = buttons && el.tag == "fieldset" && el.attributes.contains("disabled")
    let mut first_legend = disabled_group
    for i, child in el.children {
      if child is Element(e) {
        if definitions && !(e.id is Some(id) && uses.contains("#" + id)) {
          continue
        }
        let exempt = first_legend && e.tag == "legend"
        if exempt { first_legend = false }
        el.children[i] = Element(visit(e, Some(sel), vars, leading, center,
          inherited_weight, disabled, spacing, family, nested, child_viewport, child_flow,
          dark_controls, in_disabled_group || (disabled_group && !exempt), hidden))
      }
    }
    if is_anchor {
      let order = hints.anchor_order
      order[anchor_start] = (order[anchor_start].0, order.length())
    }
    if style == inline { element } else { { ..element, style: Some(style) } }
  }
  ignore(visit(root, None, Map([]), Some(DefaultNormal), false, None, false, false, None, false, true, true, false, false, false))
}

///|
// :has() probes only support local compounds. Build a selector once per
// element, before adding any private match attributes, and share it across
// the probes in this cascade. Nothing is retained across DOM updates.
priv struct LocalSelectorNode {
  element : @html.Element
  selector : @css.Element
  children : Array[LocalSelectorNode]
}

///|
fn LocalSelectorNode::new(el : @html.Element) -> LocalSelectorNode {
  let selector = @css.Element::with_classes(el.tag, el.classes)
  el.attributes.each(fn(name, value) {
    selector.attributes.push({ name, value })
  })
  let children = []
  for child in el.children {
    if child is Element(e) {
      children.push(LocalSelectorNode::new(e))
    }
  }
  { element: el, selector, children }
}

///|
// The cascade builds selector elements top-down. A local :has() argument
// instead needs the subtree or a following element that is not built yet.
// Keep only the parsed tests in the page's sheet cache, never DOM nodes.
priv struct RelativeProbe {
  marker : String
  descendants : Array[@css.SelectorList]
  children : Array[@css.SelectorList]
  adjacent : Array[(@css.SelectorList, Bool)]
  following : Array[(@css.SelectorList, Bool)]
}

///|
// Match local compounds only. Leave an unsupported list intact rather
// than matching a subset of its alternatives. For a sibling followed
// by "> *", require an element child, not just a text node.
fn RelativeProbe::parse(args : String, marker : String) -> RelativeProbe? {
  let probe : RelativeProbe = {
    marker, descendants: [], children: [], adjacent: [], following: [],
  }
  for part in args.split(",") {
    let item = part.trim().to_owned()
    guard !item.is_empty() else { return None }
    let relation = item[0]
    let sibling = relation is ('+' | '~')
    let term = if sibling || relation == '>' {
      item[1:].trim().to_owned()
    } else {
      item
    }
    let sides = term.split(">").to_array()
    let needs_child = sides.length() == 2 && sibling && sides[1].trim() == "*"
    guard sides.length() == 1 || needs_child else { return None }
    let compound = sides[0].trim().to_owned()
    let simple = compound.replace_all(old=":not([data-emoon-css-empty])", new="")
    guard !simple.is_empty() &&
      (relation == '~' || simple.has_prefix(".") || simple.has_prefix("[")) else {
      return None
    }
    for c in simple {
      if !(c is ('a'..='z' | 'A'..='Z' | '0'..='9' | '-' | '_' | '.' | '[' | ']' | '=')) {
        return None
      }
    }
    guard @css.parse_selector_list(compound) is Some(list) &&
      list.selectors is [sel] && sel.tail.is_empty() else { return None }
    if relation == '~' {
      probe.following.push((list, needs_child))
    } else if relation == '+' {
      probe.adjacent.push((list, needs_child))
    } else if relation == '>' {
      probe.children.push(list)
    } else {
      probe.descendants.push(list)
    }
  }
  Some(probe)
}

///|
// A single possible alternative keeps the entire predicate. The normal
// matcher still decides element order, ancestry, and attribute values.
fn RelativeProbe::possible(self : RelativeProbe, names : SelectorNames) -> Bool {
  fn possible(list : @css.SelectorList) -> Bool {
    list.selectors.any(fn(sel) { !names.excludes(sel) })
  }
  self.descendants.any(possible) || self.children.any(possible) ||
  self.adjacent.any(fn(pair) { possible(pair.0) }) ||
  self.following.any(fn(pair) { possible(pair.0) })
}

///|
fn apply_descendant_lists(
  root : @html.Element,
  probes : Array[RelativeProbe],
) -> Unit {
  if probes.is_empty() { return }
  let names = SelectorNames::new(root)
  names.scan()
  let active = probes.filter(fn(probe) {
    // An existing marker must still be cleared on a miss. Snapshot names
    // and selector elements before adding any of our own attributes.
    names.attributes.contains(probe.marker) || probe.possible(names)
  })
  if active.is_empty() { return }
  let tree = LocalSelectorNode::new(root)
  for probe in active { probe.apply(tree) }
}

///|
fn RelativeProbe::apply(self : RelativeProbe, root : LocalSelectorNode) -> Unit {
  fn matches_peer(
    el : LocalSelectorNode,
    tests : Array[(@css.SelectorList, Bool)],
  ) -> Bool {
    for (list, needs_child) in tests {
      if (!needs_child || !el.children.is_empty()) &&
        @css.matches_selector_list(el.selector, list) {
        return true
      }
    }
    false
  }
  // The return value is only for the descendant arms. A direct child
  // or sibling match marks its subject, never the subject's ancestors.
  fn visit(item : LocalSelectorNode, peer : Bool) -> Bool {
    let mut below = false
    let mut direct = false
    let mut next = false
    let mut later = false
    for i = item.children.length() - 1; i >= 0; i = i - 1 {
      let child = item.children[i]
      if visit(child, next || later) { below = true }
      if !direct {
        for list in self.children {
          if @css.matches_selector_list(child.selector, list) {
            direct = true
            break
          }
        }
      }
      if i > 0 {
        if !self.adjacent.is_empty() { next = matches_peer(child, self.adjacent) }
        if !later && !self.following.is_empty() {
          later = matches_peer(child, self.following)
        }
      }
    }
    if below || direct || peer {
      item.element.attributes[self.marker] = ""
    } else {
      item.element.attributes.remove(self.marker)
    }
    if below { return true }
    for list in self.descendants {
      if @css.matches_selector_list(item.selector, list) { return true }
    }
    false
  }
  ignore(visit(root, false))
}

///|
fn prepare_descendant_lists(
  css : Array[String],
) -> (Array[String], Array[RelativeProbe]) {
  let markers : Map[String, String] = Map([])
  let probes : Array[RelativeProbe] = []
  fn resolve(args : String) -> String? {
    if markers.get(args) is Some(marker) { return Some(marker) }
    if markers.length() >= 64 { return None }
    let attr = "data-emoon-has-\{markers.length()}"
    guard RelativeProbe::parse(args, attr) is Some(probe) else { return None }
    probes.push(probe)
    let replacement = "[\{attr}]"
    markers[args] = replacement
    Some(replacement)
  }
  let rewritten = css.map(fn(sheet) { @css_prepare.resolve_has_lists(sheet, resolve) })
  (rewritten, probes)
}
