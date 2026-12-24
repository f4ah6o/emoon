///|
/// Crater retains only tag#id in PaintNode, not arbitrary data attributes.
/// Keep author IDs for selector matching and tag otherwise anonymous elements
/// in the diagnostic document only. Never copy geometry from the input.
fn diagnostic_element(
  el : @html.Element,
  ids : Map[String, String],
  prefix : String,
  live : Bool,
  suffixes : Array[String],
) -> @html.Element {
  let children = el.children.map(fn(child) {
    match child {
      Element(item) => @html.Node::Element(diagnostic_element(item, ids, prefix, live, suffixes))
      _ => child
    }
  })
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
  guard key is Some(key) else {
    return { ..el, children, }
  }
  let id = match el.id {
    Some(value) => value
    None => prefix + ids.length().to_string()
  }
  ids[el.tag + "#" + id] = key
  { ..el, children, id: Some(id) }
}

///|
fn diagnostic_boxes(
  node : @model.PaintNode,
  ox : Double,
  oy : Double,
  parent_opacity : Double,
  ids : Map[String, String],
  rows : Array[Json],
  class_text : Bool,
) -> String {
  let opacity = parent_opacity * node.paint.opacity
  if !node.paint.should_render() || opacity <= 0.001 {
    return ""
  }
  let x = ox + node.x
  let y = oy + node.y
  let text = StringBuilder()
  if node.text is Some(value) {
    text.write_string(value)
  }
  for child in node.children {
    text.write_string(diagnostic_boxes(child, x, y, opacity, ids, rows, class_text))
  }
  let value = text.to_string()
  if ids.get(node.id) is Some(key) {
    let text_out = if !class_text && key.has_prefix("@class:") {
      ""
    } else if key == "@editor" {
      // Strip the synthetic U+200B caret line-height placeholder emitted by
      // react_dom_shim for empty contenteditable hosts.
      value.replace_all(old="\u{200b}", new="")
    } else {
      value
    }
    rows.push(Json::object({
      "id": Json::string(key),
      "x": Json::number(x),
      "y": Json::number(y),
      "width": Json::number(node.width),
      "height": Json::number(node.height),
      "text": Json::string(text_out),
    }))
  }
  value
}

///|
/// Prime the normal GPUI submission cache from the exact tree being measured.
pub fn LiveDomLayout::prepare_diagnostic_layout(self : LiveDomLayout, live? : Bool = false, suffixes? : Array[String] = [], class_text? : Bool = false) -> String {
  let ids : Map[String, String] = Map([])
  let mut prefix = "__emoon_vrt_"
  while self.html.contains(prefix) {
    prefix += "_"
  }
  let doc = parse_layout_document(self.html)
  let doc = { ..doc, root: diagnostic_element(doc.root, ids, prefix, live, suffixes) }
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
  let _ = diagnostic_boxes(root, -self.scroll_x, -self.scroll_y, 1.0, ids, rows, class_text)
  Json::array(rows).stringify()
}
