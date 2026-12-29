///|
fn is_svg_path(src : String) -> Bool {
  if src.length() > 1023 || src.contains(":") || src.has_prefix("/") { return false }
  let mut end = src.length()
  for delim in ["?", "#"] {
    if src.find(delim) is Some(i) && i < end { end = i }
  }
  src[:end].to_owned().to_lower().has_suffix(".svg")
}

///|
/// HTML lowercases tag names, while SVG paint servers are case sensitive.
/// Restore SVG spelling before Crater serializes the inline fragment. Also
/// keep an explicit inherited fill of none on stroked descendants: the
/// serializer otherwise substitutes the enclosing CSS text color.
fn prepare_inline_svg(el : @html.Element, no_fill : Bool) -> Unit {
  fn restore_attribute(lower : String, name : String) -> Unit {
    if el.attributes.get(lower) is Some(value) {
      el.attributes.remove(lower)
      if !el.attributes.contains(name) { el.attributes[name] = value }
    }
  }
  if el.tag == "svg" {
    restore_attribute("viewbox", "viewBox")
    restore_attribute("preserveaspectratio", "preserveAspectRatio")
  } else if el.tag == "mask" {
    restore_attribute("maskunits", "maskUnits")
    restore_attribute("maskcontentunits", "maskContentUnits")
  } else if el.tag is ("linearGradient" | "lineargradient") {
    restore_attribute("gradientunits", "gradientUnits")
    restore_attribute("spreadmethod", "spreadMethod")
  }
  let inherit_none = if el.tag is ("svg" | "g") {
    match el.attributes.get("fill") {
      Some(fill) => fill.trim().to_owned().to_lower() == "none"
      None => no_fill
    }
  } else { false }
  for i, node in el.children {
    guard node is Element(child) else { continue }
    if inherit_none && !child.attributes.contains("fill") &&
       child.tag is ("rect" | "path" | "line" | "polygon" | "polyline" | "circle" | "ellipse") {
      child.attributes["fill"] = "none"
    }
    let tag = match child.tag {
      "lineargradient" => "linearGradient"
      "clippath" => "clipPath"
      name => name
    }
    if child.tag != tag {
      el.children[i] = Element({ ..child, tag })
    }
    prepare_inline_svg(child, inherit_none)
  }
}

///| Resolve only a single local use referencing a flat shape symbol. Never
/// follow another use (including cycles), external documents or stylesheets.
fn resolve_sprite_icons(root : @html.Element) -> Unit {
  let symbols : Map[String, @html.Element] = Map([])
  let icons : Array[@html.Element] = []
  let inline : Array[@html.Element] = []
  fn walk(el : @html.Element, in_svg : Bool) -> Unit {
    if el.tag == "symbol" {
      if el.id is Some(id) && el.children.length() <= 64 && el.children.all(fn(n) {
        match n {
          Element(e) => e.children.is_empty() && ["path", "circle", "rect", "line", "ellipse", "polygon", "polyline"].contains(e.tag)
          _ => false
        }
      }) { symbols["#" + id] = el }
      return
    }
    if el.tag == "svg" {
      if !in_svg { inline.push(el) }
      if el.children.length() == 1 { icons.push(el) }
    }
    for child in el.children { if child is Element(e) { walk(e, in_svg || el.tag == "svg") } }
  }
  walk(root, false)
  for el in icons {
    guard el.children[0] is Element(use_el) && use_el.tag == "use" else { continue }
    guard use_el.attributes.get("href") is Some(ref_id) && symbols.get(ref_id) is Some(sym) else { continue }
    for key, value in sym.attributes {
      if !el.attributes.contains(key) && ["viewbox", "viewBox", "fill", "stroke", "stroke-width", "stroke-linecap", "stroke-linejoin", "fill-rule"].contains(key) { el.attributes[key] = value }
    }
    el.children.clear()
    for child in sym.children {
      if child is Element(shape) {
        let attributes = shape.attributes.copy()
        for key in ["fill", "stroke", "stroke-width", "stroke-linecap", "stroke-linejoin", "fill-rule"] {
          if !attributes.contains(key) && el.attributes.get(key) is Some(value) { attributes[key] = value }
        }
        el.children.push(Element({ ..shape, attributes }))
      }
    }
  }
  for el in inline {
    // A symbol defines a template. Only an instance created by <use>
    // participates in layout, hit testing and scroll overflow. All local
    // instances above now own their shapes, so a definitions-only SVG
    // can keep its viewport without laying out the templates as children.
    // Keep mixed SVGs intact for the SVG renderer's own references.
    if only_symbol_definitions(el.children) {
      el.children.clear()
    }
    prepare_inline_svg(el, false)
  }
}

///|
fn only_symbol_definitions(children : Array[@html.Node]) -> Bool {
  let mut found = false
  for child in children {
    match child {
      Element(e) if e.tag == "symbol" => found = true
      Text(t) if t.trim().is_empty() => ()
      _ => return false
    }
  }
  found
}

///| The path parser repeats the last command on implicit arguments. In
/// particular, never pass a number following a zero-argument close command.
fn icon_geometry(value : StringView, path : Bool) -> Bool {
  let mut rest = value
  let mut count = 0
  let mut arity = if path { 0 } else { 1 }
  let mut args = 0
  while rest is [_, ..] {
    rest = lexmatch rest with longest {
      (re"^[ ,\t\n\r]+", after=tail) => tail
      (re"^[MmLlHhVvCcSsQqTtAaZz]" as cmd, after=tail) => {
        if !path || (count == 0 && cmd != 'M' && cmd != 'm') || (arity > 0 && (args == 0 || args % arity != 0)) { return false }
        arity = match cmd {
          'H' | 'h' | 'V' | 'v' => 1
          'C' | 'c' => 6
          'S' | 's' | 'Q' | 'q' => 4
          'A' | 'a' => 7
          'Z' | 'z' => 0
          _ => 2
        }
        args = 0
        tail
      }
      (re"^[+\-]?([0-9]+(\.[0-9]*)?|\.[0-9]+)" as n, after=tail) => {
        if arity == 0 || n.length() > 24 || count >= 4096 { return false }
        let num = @string.parse_double(n) catch { _ => return false }
        if num.abs() > 1024 { return false }
        count += 1
        args += 1
        tail
      }
      _ => return false
    }
  }
  count > 0 && (arity == 0 || (args > 0 && args % arity == 0))
}

///| Only a top-level group can transform an icon. Limit the entire chain,
/// not just individual numbers, and never pass malformed calls to the parser.
fn icon_transform(value : StringView) -> Bool {
  let mut rest = value.trim()
  let mut count = 0
  let mut scale = 1.0
  while rest is [_, ..] {
    if count >= 4 { return false }
    rest = lexmatch rest {
      (re"^(translate|scale|rotate)\([+\-0-9., ]+\)" as item, after=tail) => {
        guard item.find("(") is Some(i) else { return false }
        let name = item[:i]
        let args = item[i+1:item.length()-1].to_owned().replace_all(old=",", new=" ").split(" ").filter(fn(a) { a != "" }).to_array()
        if args.length() < 1 || args.length() > (if name == "translate" { 2 } else { 1 }) { return false }
        for arg in args {
          if arg.length() > 16 { return false }
          let n = @string.parse_double(arg) catch { _ => return false }
          if name == "scale" {
            scale *= n
            if n <= 0 || scale < 0.125 || scale > 4 { return false }
          } else if n.abs() > 360 { return false }
        }
        tail.trim()
      }
      _ => return false
    }
    count += 1
  }
  count > 0
}

///| Allow static palette variables in a local SVG. Remove the style block,
/// accept only bounded hex colors, then validate the resulting markup with
/// the same shape and attribute allowlist as any other icon.
fn static_svg_palette(xml : String) -> String? {
  guard xml.find("<style>") is Some(i) else { return Some(xml) }
  guard xml.find("</style>") is Some(j) && i < j && j - i <= 4096 else { return None }
  let css = @css_prepare.strip_inactive_dark_media(xml[i+7:j].to_owned(), dark=native_theme_is_dark())
  let vars : Map[String, String] = Map([])
  for rule in @css.parse_stylesheet(css).rules {
    guard rule.selector_text.trim() == ":root" else { return None }
    for d in rule.declarations {
      guard d.property.has_prefix("--") && d.value is Value(value) else { return None }
      let v = value.trim().to_owned()
      if !(v.length() is (4|7|9)) || !v.has_prefix("#") { return None }
      for c in v[1:] { if !(c is ('0'..='9'|'a'..='f'|'A'..='F')) { return None } }
      vars[d.property] = v
    }
  }
  let plain = xml[:i].to_owned() + xml[j+8:].to_owned()
  let result = @css_prepare.resolve_css_variables(plain,vars)
  if result.contains("var(") || result.length() > 32768 { None } else { Some(result) }
}

///| Small static SVG subset. Bound nesting and check the attribute vocabulary
/// before invoking the rasterizer. Only paint-server fragment URLs are local.
fn icon_source(src : String) -> String? {
  guard src.length() <= 45000 else { return None }
  let xml = if src.has_prefix("data:image/svg+xml;base64,") {
    let bytes = @base64.decode(src[26:]) catch { _ => return None }
    @utf8.decode(bytes[:]) catch { _ => return None }
  } else if src.has_prefix("data:image/svg+xml,") {
    src[19:].to_owned()
  } else { return None }
  guard xml.length() <= 32768 && xml.has_prefix("<svg") else { return None }
  guard static_svg_palette(xml) is Some(xml) else { return None }
  let mut rest = xml[:]
  let stack : Array[String] = []
  let mut tags = 0
  let normalized = StringBuilder()
  let mut start = 0
  while rest is [_, ..] {
    rest = lexmatch rest with longest {
      (re"^[ \n\t\r]+", after=tail) => tail
      (re"^</[A-Za-z]+>" as close, after=tail) => {
        if stack.pop() != Some(close[2:close.length()-1].to_owned()) { return None }
        tail
      }
      (re"^<[A-Za-z]+" as open, after=tail) => {
        let tag = open[1:].to_owned()
        if (tag == "svg") != (tags == 0) || (tags > 0 && stack.is_empty()) || tags >= 128 || stack.length() >= 12 { return None }
        if !["svg", "g", "path", "line", "circle", "ellipse", "rect", "polygon", "polyline", "defs", "clipPath", "clippath", "mask", "linearGradient", "lineargradient", "stop"].contains(tag) { return None }
        if tag is ("mask" | "clipPath" | "clippath") && !(stack is ["svg", "defs"]) { return None }
        if stack is ["svg","defs",("clipPath"|"clippath")] && tag != "rect" { return None }
        if stack is ["svg","defs",("clipPath"|"clippath"), ..] && stack.length() > 3 { return None }
        tags += 1
        stack.push(tag)
        let mut rx : String? = None
        let mut ry : String? = None
        let mut attrs = tail
        while true {
          attrs = lexmatch attrs with longest {
            (re"^[ \n\t\r]+", after=more) => more
            (re"^/>", after=more) => { ignore(stack.pop()); attrs = more; break }
            (re"^>", after=more) => { attrs = more; break }
            (re"^[a-zA-Z_:][a-zA-Z0-9_:\-]*=" as key, after=more) => {
              let name = key[:key.length()-1].to_owned().to_lower()
              let (value, next) = lexmatch more {
                (re"^\u{22}[^\u{22}<>]*\u{22}" as tok, after=next) => (tok[1:tok.length()-1], next)
                (re"^'[^'<>]*'" as tok, after=next) => (tok[1:tok.length()-1], next)
                _ => return None
              }
              if name.has_prefix("on") || name.contains("href") || name == "filter" { return None }
              if name.contains("transform") && !(name == "transform" &&
                 stack is (["svg", "g"] | ["svg","defs",("clipPath"|"clippath"),"rect"]) && icon_transform(value)) { return None }
              if name == "clip-path" && (!(stack is ["svg","g"]) || !value.has_prefix("url(#") || !value.has_suffix(")")) { return None }
              if name == "mask" && (!(stack is ["svg", "g", "path"]) || !value.has_prefix("url(#") || !value.has_suffix(")")) { return None }
              if ["d", "points", "viewbox", "stroke-width", "x", "y", "cx", "cy", "r", "rx", "ry", "x1", "x2", "y1", "y2", "width", "height"].contains(name) && !icon_geometry(value, name == "d") { return None }
              if tag == "rect" {
                if key == "rx=" { rx = Some(value.to_owned()) }
                if key == "ry=" { ry = Some(value.to_owned()) }
              }
              let lower = value.to_owned().to_lower()
              if lower.contains("url(") && !lower.has_prefix("url(#") { return None }
              if name == "style" && (lower.contains("transform") || lower.contains("stroke-width") || lower.contains("url(")) { return None }
              next
            }
            _ => return None
          }
        }
        // The SVG parser collapses both an omitted radius and explicit
        // zero to 0. Copy a lone validated radius while they still differ.
        match (rx, ry) {
          (Some(radius), None) | (None, Some(radius)) => {
            let pos = xml.length() - tail.length()
            normalized.write_string(xml[start:pos].to_owned())
            normalized.write_string(if rx is None { " rx=\"" } else { " ry=\"" })
            normalized.write_string(radius)
            normalized.write_char('"')
            start = pos
          }
          _ => ()
        }
        attrs
      }
      _ => return None
    }
  }
  if !stack.is_empty() { return None }
  if start == 0 { return Some(xml) }
  normalized.write_string(xml[start:].to_owned())
  let result = normalized.to_string()
  if result.length() <= 32768 { Some(result) } else { None }
}

///|
/// Inline SVG includes the outer element's style in its serialized image.
/// The CSS box has already consumed a quarter turn. Remove just that
/// declaration from its root before applying the usual image checks.
/// Do not change nested markup or the source of an img or mask.
fn inline_svg_source(src : String) -> String {
  guard src.length() <= 45000 && src.has_prefix("data:image/svg+xml,<svg") &&
    src.find(" style=\"") is Some(i) && src.find(">") is Some(end) &&
    i < end else { return src }
  let start = i + 8
  guard src[start:].find("\"") is Some(n) && start + n < end else { return src }
  let keep : Array[String] = []
  let mut removed = false
  for field in src[start:start+n].split(";") {
    if field.find(":") is Some(j) &&
      field[:j].trim().to_owned().to_lower() == "transform" {
      let value = field[j+1:].trim().to_owned().to_lower()
      guard value.length() <= 18 && value.has_prefix("rotate(") &&
        value.has_suffix("deg)") else { return src }
      let degrees = @string.parse_int(value[7:value.length()-4]) catch { _ => return src }
      if degrees % 90 != 0 { return src }
      removed = true
    } else {
      keep.push(field.to_owned())
    }
  }
  if removed {
    // The serializer can emit the same style from both the parsed
    // property and the original attribute map. Limit both to the root.
    let old = src[i:start+n+1].to_owned()
    let new = " style=\"" + keep.join(";") + "\""
    src[:end].to_owned().replace_all(old~, new~) + src[end:].to_owned()
  } else {
    src
  }
}

///|
/// Crater computes the transformed bounds but elides the polygon for
/// axis-aligned rectangles. Retain the source corner order for images so
/// that a quarter turn rotates the pixels as well as the destination box.
fn image_corners(
  src : @node.Node,
  n : @model.PaintNode,
) -> Array[(Double, Double)] {
  let t = src.style.transform
  if !n.visual_polygon.is_empty() || t.rotate_degrees == 0 ||
    (n.src is None && n.paint.background_color.is_transparent()) {
    return n.visual_polygon
  }
  let w = n.width
  let h = n.height
  match t.quarter_turns() {
    1 => [(w, 0), (w, h), (0, h), (0, 0)]
    2 => [(w, h), (0, h), (0, 0), (w, 0)]
    3 => [(0, h), (0, 0), (w, 0), (w, h)]
    _ => n.visual_polygon
  }
}

///|
fn image_turns(n : @model.PaintNode) -> Int {
  let w = n.width
  let h = n.height
  match n.visual_polygon {
    [(x, 0.0), (u, v), (0.0, y), (0.0, 0.0)] if x == w && u == w && v == h && y == h => 1
    [(x, y), (0.0, v), (0.0, 0.0), (u, 0.0)] if x == w && y == h && v == h && u == w => 2
    [(0.0, y), (0.0, 0.0), (u, 0.0), (v, z)] if y == h && u == w && v == w && z == h => 3
    _ => 0
  }
}

///|
/// The snapped destination is in device pixels. The SVG viewport is in
/// supersamples, before clipping an inline drawing or fitting an image.
#derive(Eq, Hash)
priv struct IconRasterSize {
  w : Int
  h : Int
  scale : Int
  viewport_w : Int
  viewport_h : Int
  fit : Bool
}

///|
fn icon_raster_size(
  w : Double, h : Double, iw : Int, ih : Int, inline_svg : Bool, artwork : Bool,
) -> IconRasterSize {
  let scale = if (iw <= 64 && ih <= 64) || (artwork && iw <= 128 && ih <= 128) { 4 } else { 2 }
  let vw = (w * scale.to_double() + 0.5).to_int()
  let vh = (h * scale.to_double() + 0.5).to_int()
  // Keep foreignObject's raster path. If rounding the logical viewport
  // exceeds the 2x area limit, retain the existing destination allocation.
  let (viewport_w, viewport_h) = if artwork || vw * vh > 262144 {
    (iw * scale, ih * scale)
  } else {
    (vw, vh)
  }
  let fit = !inline_svg && (viewport_w != iw * scale || viewport_h != ih * scale)
  { w: iw, h: ih, scale, viewport_w, viewport_h, fit }
}

///| A new layout can borrow matching rasters during its first paint.
/// Always re-read local assets and validate the XML before lookup. A path
/// may name different content over time. Neither position nor display-list
/// offsets belong to the reusable pixels.
priv struct IconRasterCache {
  images : Map[(String, IconRasterSize, Int, UInt?, Double), Bytes]
  mut bytes : Int
  mut previous : IconRasterCache?
}

///|
fn IconRasterCache::new() -> IconRasterCache {
  { images: {}, bytes: 0, previous: None }
}

///|
fn IconRasterCache::emit_svg(
  self : IconRasterCache,
  src : String,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
  opacity : Double,
  cmds : Array[DrawCmd],
  pool : Array[Byte],
  tint? : UInt? = None,
  turns? : Int = 0,
  inline_svg? : Bool = false,
) -> Unit {
  guard w >= 1 && h >= 1 && w <= 1024 && h <= 1024 && w*h <= 65536 && pool.length() < 8388608 else { return }
  let artwork = inline_svg && src.length() <= 32787 && src.has_prefix("data:image/svg+xml,<svg ") &&
    (src.contains("<foreignobject ") || src.contains("<foreignObject "))
  let xml = if artwork {
    src[19:].to_owned()
  } else {
    guard icon_source(src) is Some(xml) else { return }
    xml
  }
  // Replaced content snaps the viewport edges, not the width in isolation.
  // Keep the DOM and hit boxes fractional. Give the texture sampler an
  // integral origin as well as the exact number of painted pixels.
  let left = (x + 0.5).floor()
  let top = (y + 0.5).floor()
  let width = (x + w + 0.5).floor() - left
  let height = (y + h + 0.5).floor() - top
  guard width >= 1 && height >= 1 && width <= 1024 && height <= 1024 else { return }
  // At the raster limit, retain the old allocation instead of growing
  // it by an extra row or column for a fractional origin.
  let (iw, ih) = if width * height > 65536 {
    ((w + 0.5).to_int(), (h + 0.5).to_int())
  } else {
    (width.to_int(), height.to_int())
  }
  let size = icon_raster_size(w, h, iw, ih, inline_svg, artwork)
  let key = (xml, size, turns, tint, opacity)
  let start = pool.length()
  if self.images.get(key) is Some(data) {
    for b in data { pool.push(b) }
  } else {
    let reused = self.previous.bind(old => old.images.get(key))
    if reused is Some(data) {
      for b in data { pool.push(b) }
    } else {
      append_icon_pixels(xml, size, opacity, tint, pool, turns, artwork)
    }
    if pool.length() == start { return }
    // Include UTF-16 keys in the budget. A full cache only costs time.
    let cost = pool.length() - start + 2 * xml.length()
    if self.images.length() < 64 && self.bytes + cost <= 1048576 {
      self.images[key] = match reused {
        Some(data) => data
        None => Bytes::from_array(pool[start:])
      }
      self.bytes += cost
    }
  }
  cmds.push({ op: 6, x: left, y: top, w: iw.to_double(), h: ih.to_double(), rgba: 0U, radius: 0, border_width: 0, text_offset: start.reinterpret_as_uint(), text_len: (pool.length() - start).reinterpret_as_uint(), font_size: 0, image_id: 0U })
}

///|
fn append_icon_pixels(
  xml : String,
  size : IconRasterSize,
  opacity : Double,
  tint : UInt?,
  pool : Array[Byte],
  turns : Int,
  artwork : Bool,
) -> Unit {
  let (iw, ih, scale) = (size.w, size.h, size.scale)
  let (sw, sh, vw, vh) = if turns is (1 | 3) {
    (ih, iw, size.viewport_h, size.viewport_w)
  } else {
    (iw, ih, size.viewport_w, size.viewport_h)
  }
  let samples = scale * scale
  let img = if artwork {
    guard render_inline_artwork(xml, sw * scale, sh * scale) is Some(img) else { return }
    img
  } else {
    guard @svg.parse_svg_document(xml) is Some(doc) else { return }
    if doc.root.view_box is Some(v) {
      if v.width < 1 || v.height < 1 { return }
    } else {
      doc.root.view_box = Some({
        min_x: 0, min_y: 0,
        width: vw.to_double() / scale.to_double(), height: vh.to_double() / scale.to_double(),
      })
    }
    render_icon(doc, vw, vh)
  }
  for row in 0..<ih {
    for col in 0..<iw {
      // Invert once per destination pixel. Quarter turns preserve the
      // entire square of supersamples without further interpolation.
      let (sx, sy) = match turns {
        1 => (row, sh - 1 - col)
        2 => (sw - 1 - col, sh - 1 - row)
        3 => (sw - 1 - row, col)
        _ => (col, row)
      }
      let mut r = 0
      let mut g = 0
      let mut b = 0
      let mut alpha = 0
      for dy in 0..<scale {
        for dx in 0..<scale {
          // An inline SVG is clipped at the snapped edge. Samples beyond
          // its own viewport are transparent. A replaced image maps its
          // entire viewport to the snapped destination instead.
          let px = sx * scale + dx
          let py = sy * scale + dy
          let c = if size.fit {
            img.get_pixel(
              (2 * px + 1) * vw / (2 * sw * scale),
              (2 * py + 1) * vh / (2 * sh * scale),
            )
          } else {
            img.get_pixel(px, py)
          }
          alpha += c.a
          r += c.r * c.a
          g += c.g * c.a
          b += c.b * c.a
        }
      }
      let total = if alpha == 0 { 1 } else { alpha }
      if tint is Some(color) {
        pool.push((color >> 24).to_byte())
        pool.push((color >> 16).to_byte())
        pool.push((color >> 8).to_byte())
      } else {
        pool.push((r / total).to_byte())
        pool.push((g / total).to_byte())
        pool.push((b / total).to_byte())
      }
      pool.push(clamp_byte((alpha.to_double() * opacity / samples.to_double() + 0.5).to_int()).to_byte())
    }
  }
}

///| The SVG backend supports linear gradients on rectangles but not paths.
/// When all paths share one paint server, rasterize their coverage once
/// and apply the gradient in viewBox coordinates. Never recolor mixed art.
fn render_icon(doc : @svg.SVGDocument, width : Int, height : Int) -> @svg.Image {
  let shapes = doc.root.children.filter(fn(child) { !(child.shape is Group && child.children.is_empty()) })
  // The generic mask backend allocates using untrusted path bounds. Here
  // all intermediate layers, including masks, use the bounded output size.
  let safe = { ..doc, masks: @svg.MaskRegistry::new() }
  if shapes is [group] && group.shape is Group && group.children.length() <= 8 &&
     group.children.all(fn(n) { n.shape is Path(..) && n.children.is_empty() }) &&
     group.transform.is_invertible() && doc.root.view_box is Some(v) &&
     v.width > 0 && v.height > 0 {
    let mut result = @svg.Image::new(width, height)
    let inv = group.transform.inverse()
    fn layer(children : Array[@svg.SVGNode]) -> @svg.SVGDocument {
      { ..safe, root: { ..safe.root, children: [{ ..group, children }] } }
    }
    for path in group.children {
      let mut img = render_paths(layer([path]), [path], width, height, inv)
      if path.mask_id is Some(id) {
        guard doc.masks.get(id) is Some(mask) && mask.mask_units == UserSpaceOnUse &&
          mask.mask_content_units == UserSpaceOnUse && mask.content.length() <= 8 &&
          mask.x == v.min_x && mask.y == v.min_y && mask.width == v.width && mask.height == v.height else { continue }
        let pixels = @svg.render_svg_document_to_image(layer(mask.content), width, height)
        img = @svg.apply_mask_to_image(img, pixels, mask.mask_type)
      }
      result = @svg.blend_images(result, img, Normal)
    }
    return result
  }
  if !doc.masks.masks.is_empty() { return @svg.Image::new(width, height) }
  if shapes is [n] && render_outline(safe.root, n, width, height) is Some(img) {
    return img
  }
  // The SVG backend writes solid shapes directly into its output image.
  // Composite translucent siblings in painter order, as for paint servers
  // that require separate coverage maps. Keep intermediate images bounded.
  if shapes.length() > 1 && shapes.length() <= 8 && width <= 256 && height <= 256 &&
     shapes.any(fn(n) {
       n.fill is PaintServerRef(_, _) || n.stroke.paint is PaintServerRef(_, _) ||
       n.opacity < 1 || n.fill_opacity < 1 || n.stroke_opacity < 1 || icon_has_outline(n)
     }) &&
     shapes.all(fn(n) { n.children.is_empty() && !(n.shape is Group) }) {
    let mut result = @svg.Image::new(width, height)
    for shape in shapes {
      let layer = { ..safe, root: { ..safe.root, children: [shape] } }
      let img = match render_outline(safe.root, shape, width, height) {
        Some(img) => img
        None => render_paths(layer, [shape], width, height, @svg.Transform::identity())
      }
      result = @svg.blend_images(result, img, Normal)
    }
    return result
  }
  render_paths(safe, shapes, width, height, @svg.Transform::identity())
}

///|
fn render_paths(doc : @svg.SVGDocument, shapes : Array[@svg.SVGNode], width : Int, height : Int, inverse : @svg.Transform) -> @svg.Image {
  let mut server = None
  for path in shapes {
    if path.shape is Group { return @svg.render_svg_document_to_image(doc, width, height) }
    for paint in [path.fill, path.stroke.paint] {
      match paint {
        None => ()
        PaintServerRef(id, _) if server is None || server == Some(id) => server = Some(id)
        _ => return @svg.render_svg_document_to_image(doc, width, height)
      }
    }
  }
  guard server is Some(id) &&
    doc.gradients.get(id) is Some(Linear(grad)) && grad.units == UserSpaceOnUse &&
    !grad.stops.is_empty() && doc.root.view_box is Some(v) &&
    v.width > 0 && v.height > 0 else {
    return @svg.render_svg_document_to_image(doc, width, height)
  }
  // Use the same alignment, letterboxing and non-uniform scaling
  // as the coverage pass. A fractional SVG can lose its exact ratio
  // on the supersample grid even when the CSS box is proportional.
  let viewport = v.get_transform(
    width.to_double(), height.to_double(), doc.root.preserve_aspect_ratio,
  )
  let combined = viewport.multiply(doc.root.transform)
  guard combined.is_invertible() else {
    return @svg.render_svg_document_to_image(doc, width, height)
  }
  let device_to_user = inverse.multiply(combined.inverse())
  for path in shapes {
    if path.fill is PaintServerRef(_, _) { path.fill = SolidColor(@svg.Color::black()) }
    if path.stroke.paint is PaintServerRef(_, _) {
      path.stroke = { ..path.stroke, paint: SolidColor(@svg.Color::black()) }
    }
  }
  let img = @svg.render_svg_document_to_image(doc, width, height)
  let dx = grad.x2 - grad.x1
  let dy = grad.y2 - grad.y1
  let len2 = dx * dx + dy * dy
  for y in 0..<height {
    for x in 0..<width {
      let coverage = img.get_pixel(x, y).a
      if coverage == 0 { continue }
      let (gx, gy) = device_to_user.apply(x.to_double() + 0.5, y.to_double() + 0.5)
      let u = gx - grad.x1
      let z = gy - grad.y1
      let color = grad.color_at(if len2 == 0 { 1.0 } else { (u * dx + z * dy) / len2 })
      img.set_pixel(x, y, { ..color, a: color.a * coverage / 255 })
    }
  }
  img
}
