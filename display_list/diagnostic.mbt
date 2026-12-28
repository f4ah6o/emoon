///|
/// Crater retains only tag#id in PaintNode, not arbitrary data attributes.
/// Keep author IDs for selector matching and tag otherwise anonymous elements
/// in the diagnostic document only. Never copy geometry from the input.
fn diagnostic_element(
  el : @html.Element,
  ids : Map[String, Array[String]],
  prefix : String,
  live : Bool,
  suffixes : Array[String],
  requested : Map[String, Bool]?,
) -> @html.Element {
  let children = el.children.map(fn(child) {
    match child {
      Element(item) => @html.Node::Element(diagnostic_element(item, ids, prefix, live, suffixes, requested))
      _ => child
    }
  })
  // A tagged element can match several probes. Frame traces retain every
  // requested alias. The existing VRT protocol keeps its single-key priority.
  let aliases : Array[String] = []
  if requested is Some(keys) {
    fn add(key : String) -> Unit {
      if keys.contains(key) && !aliases.contains(key) {
        aliases.push(key)
      }
    }
    if el.id is Some(id) { add(id) }
    if el.attributes.get("data-vrt-probe") is Some(probe) { add(probe) }
    if el.attributes.get("data-testid") is Some(id) { add("@testid:" + id) }
    if el.attributes.get("contenteditable") == Some("true") { add("@editor") }
    add("@tag:" + el.tag)
    for suffix in suffixes {
      if el.classes.any(fn(c) { c.has_suffix(suffix) }) {
        add("@class:" + suffix)
      }
    }
  } else {
    let mut suffix_key = None
    for suffix in suffixes {
      if el.classes.any(fn(c) { c.has_suffix(suffix) }) {
        suffix_key = Some("@class:" + suffix)
        break
      }
    }
    let key = if !live {
      el.attributes.get("data-vrt-id")
    } else if el.attributes.get("contenteditable") == Some("true") {
      Some("@editor")
    } else if el.attributes.get("data-vrt-probe") is Some(probe) {
      Some(probe)
    } else if suffix_key is Some(_) {
      suffix_key
    } else {
      el.id
    }
    if key is Some(key) { aliases.push(key) }
  }
  if aliases.is_empty() {
    return { ..el, children, }
  }
  let id = match el.id {
    Some(value) => value
    None => prefix + ids.length().to_string()
  }
  ids[el.tag + "#" + id] = aliases
  { ..el, children, id: Some(id) }
}

///|
fn diagnostic_boxes(
  node : @model.PaintNode,
  ox : Double,
  oy : Double,
  parent_opacity : Double,
  ids : Map[String, Array[String]],
  rows : Array[Json],
  class_text : Bool,
  requested : Map[String, Bool]?,
) -> String {
  let opacity = parent_opacity * node.paint.opacity
  if !node.paint.should_render() || opacity <= 0.001 {
    return ""
  }
  let x = ox + node.x
  let y = oy + node.y
  let aliases = ids.get(node.id).unwrap_or([])
  // The text is only available after visiting children. Reserve slots in
  // pre-order so an occurrence index follows document order for nested hits.
  let slot = rows.length()
  if requested is Some(_) {
    for _ in aliases { rows.push(Json::null()) }
  }
  let text = StringBuilder()
  if node.text is Some(value) {
    text.write_string(value)
  }
  for child in node.children {
    text.write_string(diagnostic_boxes(child, x, y, opacity, ids, rows, class_text, requested))
  }
  let value = text.to_string()
  for i, key in aliases {
    let text_out = if !class_text && key.has_prefix("@class:") {
      ""
    } else if key == "@editor" {
      // Strip the synthetic U+200B caret line-height placeholder emitted by
      // react_dom_shim for empty contenteditable hosts.
      value.replace_all(old="\u{200b}", new="")
    } else {
      value
    }
    let row : Map[String, Json] = {
      "id": Json::string(key),
      "x": Json::number(x),
      "y": Json::number(y),
      "width": Json::number(node.width),
      "height": Json::number(node.height),
    }
    match requested {
      None => {
        row["text"] = Json::string(text_out)
        rows.push(Json::object(row))
      }
      Some(keys) => {
        if keys.get(key) == Some(true) {
          row["text"] = Json::string(text_out)
        }
        rows[slot + i] = Json::object(row)
      }
    }
  }
  value
}

///|
/// Prime the normal GPUI submission cache from the exact tree being measured.
pub fn LiveDomLayout::prepare_diagnostic_layout(self : LiveDomLayout, live? : Bool = false, suffixes? : Array[String] = [], class_text? : Bool = false) -> String {
  self.diagnostic_rows(live, suffixes, class_text, None).stringify()
}

///|
/// Opt-in desktop traces measure the submitted tree and only expose requested
/// probe names. False requests geometry only, true also includes the label.
pub fn LiveDomLayout::prepare_frame_probes(
  self : LiveDomLayout,
  keys : Map[String, Bool],
  suffixes : Array[String],
) -> Json {
  self.diagnostic_rows(true, suffixes, true, Some(keys))
}

///|
fn LiveDomLayout::diagnostic_rows(
  self : LiveDomLayout,
  live : Bool,
  suffixes : Array[String],
  class_text : Bool,
  requested : Map[String, Bool]?,
) -> Json {
  let ids : Map[String, Array[String]] = Map([])
  let mut prefix = "__emoon_vrt_"
  while self.html.contains(prefix) {
    prefix += "_"
  }
  let doc = parse_layout_document(self.html)
  let doc = { ..doc, root: diagnostic_element(doc.root, ids, prefix, live, suffixes, requested) }
  let dark = native_theme_is_dark()
  let ctx = {
    ..@renderer.RenderContext::default(),
    color_scheme: if dark { Dark } else { Light },
    viewport_width: self.viewport_w,
    viewport_height: self.viewport_h,
  }
  let css = @css_prepare.prepare_external_css(self.css, self.viewport_w, self.viewport_h, scoped=true, dark~, document_html=self.html)
  let masks = Map([])
  let insets = Map([])
  let inert = Map([])
  let root = paint_document(doc, ctx, css, self.scroll_x, self.scroll_y, masks, insets, inert)
  let list = display_list_from_paint(
    root, self.viewport_w, self.viewport_h, self.scroll_x, self.scroll_y, self.icon_reader, masks, insets, inert,
  )
  // A synthetic probe on a child must not intercept a native click on
  // the nearest real control. Keep it available for geometry queries.
  self.cached = Some(if live {
    { ..list, hit_boxes: list.hit_boxes.filter(fn(b) { !b.id.has_prefix(prefix) }) }
  } else { list })
  self.layout_count += 1
  self.dirty = false
  let rows : Array[Json] = []
  let _ = diagnostic_boxes(root, -self.scroll_x, -self.scroll_y, 1.0, ids, rows, class_text, requested)
  Json::array(rows)
}
