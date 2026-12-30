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
  ports : Map[String, ScrollPort],
  rows : Array[Json],
  class_text : Bool,
  requested : Map[String, Bool]?,
) -> String {
  let opacity = parent_opacity * node.paint.opacity
  let x = ox + node.x
  let y = oy + node.y
  // Frame probes use Element.checkVisibility with opacity and visibility.
  // Hidden children still contribute textContent, and a visible descendant
  // can override an ancestor's visibility. Only zero opacity hides a group.
  let aliases = if node.paint.visibility is Visible && opacity > 0.0 {
    ids.get(node.id).unwrap_or([])
  } else {
    []
  }
  // The text is only available after visiting children. Reserve slots in
  // pre-order so an occurrence index follows document order for nested hits.
  let slot = rows.length()
  if requested is Some(_) {
    for _ in aliases { rows.push(Json::null()) }
  }
  let text = StringBuilder()
  // Generated numbering is painted but is not part of DOM textContent.
  if node.id != "#list-marker" && node.text is Some(value) {
    text.write_string(value)
  }
  for child in node.children {
    text.write_string(diagnostic_boxes(child, x, y, opacity, ids, ports, rows, class_text, requested))
  }
  // An input's value and placeholder are painted, not DOM textContent.
  let value = if node.tag == "input" { "" } else { text.to_string() }
  for i, key in aliases {
    let text_out = if !class_text && key.has_prefix("@class:") {
      ""
    } else if key == "@editor" {
      // The synthetic caret line for an empty host is layout-only.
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
        if ports.get(node.id) is Some(port) {
          let w = port.rect.width
          let h = port.rect.height
          row["offsets"] = [Json::number(port.x),Json::number(port.y)]
          row["client"] = [Json::number((w+0.5).floor()),Json::number((h+0.5).floor())]
          row["extent"] = [Json::number((w+port.max_x+0.5).floor()),Json::number((h+port.max_y+0.5).floor())]
        }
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
  let (root,_,source) = self.render_layout(Some((live,suffixes,requested)))
  let ids = source.ids
  let rows : Array[Json] = []
  let _ = diagnostic_boxes(root, -self.scroll_x, -self.scroll_y, 1.0, ids, self.scroll.by_id, rows, class_text, requested)
  Json::array(rows)
}
