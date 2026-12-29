///|
// Half-length of a scanline through an ellipse offset by d in the
// direction of its unit normal. Simply adding d to both radii gives
// noticeably thinner diagonal strokes on eccentric ellipses.
// Use the long axis as x (a >= b). On the outer branch of an inset,
// y = sin(t) * (b + d*a/L) grows monotonically once it is nonnegative.
// Taking the last solution also handles an inset with a cusp at y = 0.
fn outline_span(a : Double, b : Double, y : Double, d : Double) -> Double {
  if y >= b + d {
    return -1
  }
  if a == b {
    return ((a + d) * (a + d) - y * y).max(0.0).sqrt()
  }
  if d == 0 {
    return a * (1.0 - y * y / (b * b)).max(0.0).sqrt()
  }
  // u = tan(t/2) stays in [0,1]. Work per line is independent of
  // stroke width and of how far the path extends beyond the viewport.
  let mut lo = 0.0
  let mut hi = 1.0
  let mut x = 0.0
  for _ in 0..<24 {
    let u = (lo + hi) * 0.5
    let sin = 2.0 * u / (1.0 + u * u)
    let cos = (1.0 - u * u) / (1.0 + u * u)
    let normal = d / (a * a * sin * sin + b * b * cos * cos).sqrt()
    if sin * (b + normal * a) <= y {
      lo = u
    } else {
      hi = u
    }
    x = cos * (a + normal * b)
  }
  x
}

///|
fn icon_has_outline(n : @svg.SVGNode) -> Bool {
  n.shape is (Circle(..) | Ellipse(..)) &&
  n.stroke.width > 0 &&
  n.stroke.paint is (SolidColor(_) | CurrentColor) &&
  n.fill is (None | SolidColor(_) | CurrentColor) &&
  n.stroke.dasharray is None &&
  n.transform.is_identity() &&
  n.children.is_empty()
}

///|
fn outline_alpha(c : @svg.Color, opacity : Double) -> @svg.Color {
  { ..c, a: (opacity * c.a.to_double() + 0.5).to_int().max(0).min(255), }
}

///|
// The SVG backend draws circle and ellipse outlines one sample wide
// even on the supersampled surface. Test sample centres in user space,
// so a stroke scales with the viewBox (including non-uniform scaling).
// Other paint servers, effects and nested transforms stay on the normal
// SVG path. The only allocation uses the existing bounded output size.
fn render_outline(
  root : @svg.SVGNode,
  n : @svg.SVGNode,
  width : Int32,
  height : Int32,
) -> @svg.Image? {
  guard icon_has_outline(n) &&
    root.view_box is Some(v) &&
    root.transform.is_identity() &&
    root.opacity == 1 &&
    v.width > 0 &&
    v.height > 0 &&
    root.clip_path_id is None &&
    n.clip_path_id is None &&
    n.mask_id is None else {
    return None
  }
  let (cx, cy, rx, ry) = match n.shape {
    Circle(cx~, cy~, r~) => (cx, cy, r, r)
    Ellipse(cx~, cy~, rx~, ry~) => (cx, cy, rx, ry)
    _ => return None
  }
  let img = @svg.Image::new(width, height)
  if rx <= 0 || ry <= 0 || n.opacity <= 0 {
    return Some(img)
  }
  fn paint(p : @svg.Paint, opacity : Double) -> @svg.Color {
    let color = match p {
      SolidColor(c) => c
      CurrentColor =>
        n.color.unwrap_or(root.color.unwrap_or(@svg.Color::black()))
      _ => @svg.Color::transparent()
    }
    outline_alpha(color, opacity)
  }
  let fill = paint(n.fill, n.fill_opacity)
  let stroke = paint(n.stroke.paint, n.stroke_opacity)
  let mut over = @svg.Color::transparent()
  for item in n.paint_order.order {
    match item {
      Fill => over = @svg.blend_with_mode(over, fill, Normal)
      Stroke => over = @svg.blend_with_mode(over, stroke, Normal)
      Markers => ()
    }
  }
  let overlap = outline_alpha(over, n.opacity)
  let interior = outline_alpha(fill, n.opacity)
  let border = outline_alpha(stroke, n.opacity)
  let t = v.get_transform(
    width.to_double(),
    height.to_double(),
    root.preserve_aspect_ratio,
  )
  let (ox, oy) = t.apply(cx, cy)
  let vertical = ry > rx
  let (a, b, x0, y0, sx, sy, w, h) = if vertical {
    (ry, rx, oy, ox, t.d, t.a, height, width)
  } else {
    (rx, ry, ox, oy, t.a, t.d, width, height)
  }
  let half = n.stroke.width / 2
  for row in 0..<h {
    let y = (row.to_double() + 0.5 - y0).abs() / sy
    let outer = outline_span(a, b, y, half)
    if outer < 0 {
      continue
    }
    let inner = outline_span(a, b, y, -half)
    let edge = outline_span(a, b, y, 0)
    for col in 0..<w {
      let x = (col.to_double() + 0.5 - x0).abs() / sx
      if x > outer {
        continue
      }
      let c = if x < inner {
        interior
      } else if x <= edge {
        overlap
      } else {
        border
      }
      if vertical {
        img.set_pixel(row, col, c)
      } else {
        img.set_pixel(col, row, c)
      }
    }
  }
  Some(img)
}
