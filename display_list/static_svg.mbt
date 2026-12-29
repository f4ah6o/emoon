///|
/// Some inline artwork uses a clipped, transformed HTML box to provide
/// a paint that SVG cannot express. Only recognize a single empty div
/// with a static background. Never run a document, fetch resources, or
/// allocate a buffer in the (potentially very large) box coordinates.
priv struct AngularPaint {
  from : Double
  ramp : @svg.LinearGradient
}

///|
fn icon_number(raw : StringView) -> Double? {
  let s = raw.trim()
  guard s.length() > 0 && s.length() <= 24 else { return None }
  let n = @string.parse_double(s) catch { _ => return None }
  if n >= -8192.0 && n <= 8192.0 {
    Some(n)
  } else {
    None
  }
}

///|
fn icon_numbers(raw : String) -> Array[Double]? {
  let parts : Array[Double] = []
  for s in raw.replace_all(old=",", new=" ").split(" ") {
    if s.is_empty() {
      continue
    }
    guard parts.length() < 6 && icon_number(s) is Some(n) else { return None }
    parts.push(n)
  }
  Some(parts)
}

///|
fn icon_angle(raw : StringView) -> Double? {
  let s = raw.trim()
  let end = s.length()
  if s == "0" {
    return Some(0)
  }
  let (units, divisor) = if s.has_suffix("turn") {
    (4, 1.0)
  } else if s.has_suffix("deg") {
    (3, 360.0)
  } else if s.has_suffix("%") {
    (1, 100.0)
  } else {
    return None
  }
  icon_number(s[:end - units]).map(fn(n) { n / divisor })
}

///|
fn angular_paint(raw : String) -> AngularPaint? {
  let value = raw.trim().to_owned().to_lower()
  guard value.length() <= 2048 &&
    value.has_prefix("conic-gradient(") &&
    value.has_suffix(")") else {
    return None
  }
  let mut rest = value[15:value.length() - 1].trim()
  let mut from = 0.0
  if rest.has_prefix("from ") {
    guard rest.find(",") is Some(k) &&
      k >= 5 &&
      !rest[5:k].trim().has_suffix("%") &&
      icon_angle(rest[5:k]) is Some(angle) else {
      return None
    }
    from = angle
    rest = rest[k + 1:].trim()
  }
  let stops : Array[@svg.GradientStop] = []
  let mut last = 0
  while true {
    guard stops.length() < 16 else { return None }
    let (token, tail) = lexmatch rest with longest {
      (re"^#[0-9a-f]+" as s, after=next) => {
        guard s.length() is (4 | 7) else { return None }
        (s, next)
      }
      (re"^rgb\( *[0-9]+ *, *[0-9]+ *, *[0-9]+ *\)" as s, after=next) => {
        guard s.length() <= 32 else { return None }
        for channel in s[4:s.length() - 1].split(",") {
          if channel.trim().length() > 3 {
            return None
          }
        }
        (s, next)
      }
      _ => return None
    }
    guard @css.parse_color(token.to_owned()) is Resolved(c) else { return None }
    let color = @svg.Color::rgb(c.r, c.g, c.b)
    let comma = tail.find(",")
    let pos = tail[:comma.unwrap_or(tail.length())].trim()
    let index = stops.length()
    let offset = if pos.is_empty() {
      if index == 0 {
        0.0
      } else if comma is None {
        1.0
      } else {
        -1.0
      }
    } else {
      guard icon_angle(pos) is Some(n) && n >= 0 && n <= 1 else { return None }
      n
    }
    stops.push({ offset, color, })
    // Unpositioned stops divide the distance between their neighbors.
    if offset >= 0 && index > 0 {
      let start = stops[last].offset
      guard offset >= start else { return None }
      for j in (last + 1)..<index {
        let t = (j - last).to_double() / (index - last).to_double()
        stops[j] = { ..stops[j], offset: start + t * (offset - start), }
      }
      last = index
    }
    guard comma is Some(k) else { break }
    rest = tail[k + 1:].trim()
  }
  guard stops.length() >= 2 else { return None }
  Some({ from, ramp: @svg.LinearGradient::new(0, 0, 1, 0, stops), })
}

///|
fn AngularPaint::sample(
  self : AngularPaint,
  x : Double,
  y : Double,
) -> @svg.Color {
  // CSS zero is up and positive rotation is clockwise.
  let angle = @math.atan2(x, -y) / 6.283185307179586 - self.from
  let turn = angle - angle.floor()
  let stops = self.ramp.stops
  let last = stops[stops.length() - 1]
  if turn <= stops[0].offset {
    return stops[0].color
  }
  if turn >= last.offset {
    return last.color
  }
  self.ramp.color_at(turn)
}

///|
fn angular_box(element : @html.Element) -> AngularPaint? {
  guard element.tag == "div" &&
    element.children.is_empty() &&
    element.style is Some(style) &&
    style.length() <= 2304 else {
    return None
  }
  let mut width = false
  let mut height = false
  let mut paint = None
  for field in style.split(";") {
    if field.trim().is_empty() {
      continue
    }
    guard field.find(":") is Some(i) else { return None }
    let value = field[i + 1:].trim()
    match field[:i].trim().to_owned().to_lower() {
      "background" | "background-image" =>
        paint = angular_paint(value.to_owned())
      "width" => width = value == "100%"
      "height" => height = value == "100%"
      _ => return None
    }
  }
  if width && height {
    paint
  } else {
    None
  }
}

///|
fn artwork_attributes(e : @html.Element, allowed : Array[String]) -> Bool {
  for name, _ in e.attributes {
    if name == "xmlns" || name.has_prefix("data-") || name.has_prefix("aria-") {
      continue
    }
    if !allowed.contains(name) {
      return false
    }
  }
  e.tag == "div" || e.style is None
}

///|
fn artwork_children(e : @html.Element) -> Array[@html.Element]? {
  let children : Array[@html.Element] = []
  for node in e.children {
    match node {
      Text(t) => if !t.trim().is_empty() { return None }
      Element(child) => children.push(child)
    }
  }
  Some(children)
}

///|
/// Rebuild flat geometry only, subject to the ordinary SVG preflight,
/// including path arity and coordinate limits. No HTML enters that parser.
fn artwork_shape(
  e : @html.Element,
  view : String,
  width : Int32,
  height : Int32,
  clip : Bool,
) -> @svg.Image? {
  guard e.children.is_empty() &&
    e.style is None &&
    e.tag
    is ("circle"
    | "ellipse"
    | "rect"
    | "polygon"
    | "path"
    | "line"
    | "polyline") else {
    return None
  }
  let out = StringBuilder()
  out.write_string("<svg viewBox=\"\{view}\"><\{e.tag}")
  for name, value in e.attributes {
    if name.has_prefix("data-") || name.has_prefix("aria-") {
      continue
    }
    guard name
      is ("d"
      | "points"
      | "x"
      | "y"
      | "rx"
      | "ry"
      | "r"
      | "cx"
      | "cy"
      | "x1"
      | "y1"
      | "x2"
      | "y2"
      | "width"
      | "height"
      | "stroke"
      | "stroke-width"
      | "stroke-linecap"
      | "stroke-linejoin"
      | "fill"
      | "fill-rule"
      | "clip-rule"
      | "opacity"
      | "fill-opacity"
      | "stroke-opacity") &&
      !value.contains("\"") &&
      !value.contains("<") &&
      !value.contains(">") &&
      !value.to_lower().contains("url(") else {
      return None
    }
    if clip &&
      (
        name.has_prefix("stroke") ||
        name.has_prefix("fill") ||
        name == "opacity"
      ) {
      continue
    }
    let attr = if clip && name == "clip-rule" { "fill-rule" } else { name }
    out.write_string(" \{attr}=\"\{value}\"")
  }
  if clip {
    out.write_string(" fill=\"#fff\"")
  }
  out.write_string("/></svg>")
  guard icon_source("data:image/svg+xml," + out.to_string()) is Some(s) &&
    @svg.parse_svg_document(s) is Some(doc) else {
    return None
  }
  Some(render_icon(doc, width, height))
}

///|
fn artwork_transform(value : String) -> @svg.Transform? {
  let s = value.trim()
  if icon_transform(s) {
    return Some(@svg.parse_transform(s.to_owned()))
  }
  guard s.has_prefix("matrix(") &&
    s.has_suffix(")") &&
    icon_numbers(s[7:s.length() - 1].to_owned()) is Some([a, b, c, d, e, f]) else {
    return None
  }
  Some(@svg.Transform::matrix(a, b, c, d, e, f))
}

///|
fn artwork_background(
  layer : @html.Element,
  view : String,
  origin : (Double, Double),
  step : Double,
  width : Int32,
  height : Int32,
  clips : Map[String, @html.Element],
) -> @svg.Image? {
  let mut object = layer
  let mut mask = None
  let mut transform = None
  for _ in 0..<4 {
    guard object.tag == "g" else { break }
    guard artwork_attributes(object, ["clip-path", "transform"]) &&
      artwork_children(object) is Some([child]) else {
      return None
    }
    // The local clipping path stays in the outer SVG's user space.
    if object.attributes.get("clip-path") is Some(url) {
      guard mask is None &&
        transform is None &&
        !object.attributes.contains("transform") &&
        clips.get(url) is Some(shape) &&
        artwork_shape(shape, view, width, height, true) is Some(coverage) else {
        return None
      }
      mask = Some(coverage)
    }
    if object.attributes.get("transform") is Some(t) {
      guard transform is None && artwork_transform(t) is Some(m) else {
        return None
      }
      transform = Some(m)
    }
    object = child
  }
  guard object.tag == "foreignobject" &&
    artwork_attributes(object, ["x", "y", "width", "height", "transform"]) &&
    artwork_children(object) is Some([box]) &&
    artwork_attributes(box, []) &&
    angular_box(box) is Some(paint) else {
    return None
  }
  if object.attributes.get("transform") is Some(t) {
    guard transform is None && artwork_transform(t) is Some(m) else {
      return None
    }
    transform = Some(m)
  }
  let matrix = transform.unwrap_or(@svg.Transform::identity())
  guard matrix.is_invertible() else { return None }
  let inverse = matrix.inverse()
  fn number(key : String) -> Double? {
    icon_number(object.attributes.get(key).unwrap_or("0")[:])
  }
  guard number("x") is Some(x) &&
    number("y") is Some(y) &&
    number("width") is Some(w) &&
    number("height") is Some(h) &&
    w > 0 &&
    h > 0 else {
    return None
  }
  let img = @svg.Image::new(width, height)
  let (left, top) = origin
  for row in 0..<height {
    for col in 0..<width {
      let alpha = match mask {
        Some(mask) => mask.get_pixel(col, row).a
        None => 255
      }
      if alpha == 0 {
        continue
      }
      let (u, v) = inverse.apply(
        left + (col.to_double() + 0.5) * step,
        top + (row.to_double() + 0.5) * step,
      )
      if u < x || v < y || u >= x + w || v >= y + h {
        continue
      }
      let c = paint.sample(u - x - w / 2, v - y - h / 2)
      img.set_pixel(col, row, { ..c, a: alpha, })
    }
  }
  Some(img)
}

///|
/// Only called for a serialized inline SVG, never for image files,
/// data URL images, or masks. Limit both the input tree and painted layers.
fn render_inline_artwork(
  xml : String,
  width : Int32,
  height : Int32,
) -> @svg.Image? {
  guard xml.length() <= 32768 &&
    xml.has_prefix("<svg ") &&
    xml.has_suffix("</svg>") &&
    width >= 1 &&
    height >= 1 &&
    width <= 2048 &&
    height <= 2048 &&
    width * height <= 262144 else {
    return None
  }
  let mut tags = 0
  for c in xml {
    if c == '<' {
      tags += 1
    }
    if tags > 64 {
      return None
    }
  }
  guard @html.parse(xml) is Some(root) &&
    root.tag == "svg" &&
    artwork_attributes(root, [
      "viewBox", "viewbox", "width", "height", "fill", "role", "focusable",
    ]) &&
    artwork_children(root) is Some(children) else {
    return None
  }
  let view = root.attributes
    .get("viewBox")
    .unwrap_or(root.attributes.get("viewbox").unwrap_or(""))
  guard icon_numbers(view) is Some([x, y, w, h]) &&
    w >= 1 &&
    h >= 1 &&
    w * height.to_double() == h * width.to_double() &&
    icon_geometry(view[:], false) else {
    return None
  }
  let clips : Map[String, @html.Element] = Map([])
  let layers : Array[@html.Element] = []
  for node in children {
    if node.tag == "defs" {
      guard artwork_attributes(node, []) && artwork_children(node) is Some(defs) else {
        return None
      }
      for def in defs {
        guard clips.length() < 4 &&
          def.tag == "clippath" &&
          def.id is Some(id) &&
          !id.is_empty() &&
          id.length() <= 128 &&
          artwork_attributes(def, []) &&
          artwork_children(def) is Some([shape]) else {
          return None
        }
        let url = "url(#\{id})"
        if clips.contains(url) {
          return None
        }
        clips[url] = shape
      }
    } else {
      if layers.length() >= 8 {
        return None
      }
      layers.push(node)
    }
  }
  let mut result = @svg.Image::new(width, height)
  for layer in layers {
    let image = if layer.tag is ("g" | "foreignobject") {
      artwork_background(
        layer,
        view,
        (x, y),
        w / width.to_double(),
        width,
        height,
        clips,
      )
    } else {
      artwork_shape(layer, view, width, height, false)
    }
    guard image is Some(img) else { return None }
    result = @svg.blend_images(result, img, Normal)
  }
  Some(result)
}
