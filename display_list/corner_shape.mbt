///|
// In CSS superellipse(k) means x^(2^k) + y^(2^k) = 1. Keep round
// corners on the native path. Zero denotes the square limit.
fn corner_power(value : String) -> Double {
  let token = value.to_lower()
  match token {
    "bevel" => 1.0
    "squircle" => 4.0
    "square" => 0.0
    _ => {
      guard token.has_prefix("superellipse(") && token.has_suffix(")") else {
        return 2.0
      }
      let arg = token[13:token.length() - 1].trim().to_owned()
      if arg == "infinity" {
        return 0.0
      }
      let k = @string.parse_double(arg) catch { _ => return 2.0 }
      // A concave corner needs a different curve and clipping rule.
      if !(k >= 0) || k.is_inf() {
        return 2.0
      }
      if k >= 12 {
        return 0.0
      }
      @math.pow(2.0, k)
    }
  }
}

///|
// Use the same effective outer-fill contour for painting and hit routing.
// Only the noncircular span path is limited: square is still constant
// work and round is the pre-existing native quad. Large/fractional stroke
// fallback remains separately governed by the stroke painter.
fn effective_corner_power(power : Double, radius : Double) -> Double {
  if power != 0 && power != 2 && radius > 96 { 2.0 } else { power }
}

///|
priv struct PlacedBox {
  power : Double
  layer : Bool
  fixed : Bool
  raised : Bool
  // A generated box can hit even when its origin has no author ID.
  pseudo_host : String?
  // Some CSS effects narrow paint without removing the target.
  hit_area : LayoutBox?
}

///|
// Crater's paint nodes do not retain a DOM uid. Track only the placed
// instances with a curve, clip, paint level or originating element. Neighbors can share
// an id, position, or anonymous tag. Sorting retains the same objects.
fn TextLayoutHints::placed_corner(
  self : TextLayoutHints,
  n : @model.PaintNode,
) -> PlacedBox {
  if !self.placed_corners.is_empty() &&
    self.placed_corners.get((n.id, n.x, n.y)) is Some(items) {
    for (node, placement) in items {
      if physical_equal(node, n) {
        return placement
      }
    }
  }
  { power: 2, layer: false, fixed: false, raised: false, pseudo_host: None, hit_area: None }
}

///|
// For a bevel an inset of s moves the line x+y=r by sqrt(2)*s, not s.
// Coordinates here start at the new top/left, already inset by s each.
fn inner_corner(r : Double, s : Double, power : Double) -> Double {
  let amount = if power == 1 { (2.0 - @math.hypot(1, 1)) * s } else { s }
  (r - amount).max(0.0)
}

///|
fn corner_inset(r : Double, d : Double, power : Double) -> Double {
  if d >= r || r <= 0 {
    return 0
  }
  if power == 1 {
    return r - d
  }
  let v = 1.0 - d / r
  r * (1.0 - @math.pow((1.0 - @math.pow(v, power)).max(0.0), 1.0 / power))
}

///|
// Use disjoint pixel spans for convex corners that a circular native
// quad cannot represent. Only the edge pixels need sampling. The open
// interval between the two curves is the stroke, so a translucent join
// never receives alpha twice. A fill has no inner curve.
fn paint_superellipse(
  cmds : Array[DrawCmd],
  source : DrawCmd,
  radii : (Double, Double, Double, Double),
  power : Double,
) -> Unit {
  let x = (source.x + 0.5).floor()
  let y = (source.y + 0.5).floor()
  let width = (source.x + source.w + 0.5).floor() - x
  let height = (source.y + source.h + 0.5).floor() - y
  if width <= 0 || height <= 0 {
    return
  }
  let stroke = source.border_width
  let outline = stroke > 0 && 2.0 * stroke < width.min(height)
  let cmd = { ..source, op: 1, radius: 0, border_width: 0, }
  let alpha = (source.rgba & 255U).to_double()
  fn span(
    l : Double,
    t : Double,
    w : Double,
    h : Double,
    coverage : Double,
  ) -> Unit {
    if w <= 0 || h <= 0 {
      return
    }
    let a = clamp_byte((alpha * coverage + 0.5).to_int())
    if a > 0U {
      cmds.push({
        ..cmd,
        x: x + l,
        y: y + t,
        w,
        h,
        rgba: (source.rgba & 0xffffff00U) | a,
      })
    }
  }
  let (tl, tr, br, bl) = radii
  let largest = tl.max(tr).max(br).max(bl)
  let edge = if outline {
    (stroke + inner_corner(largest, stroke, power)).max(largest)
  } else {
    largest
  }
  let band = edge.ceil().min((height / 2).floor())
  let split = (width / 2).floor()
  let samples = 8
  let starts = FixedArray::make(samples, 0.0)
  let ends = FixedArray::make(samples, 0.0)
  // Edge coverage stays in individual pixels. Return the contiguous
  // interior in coordinates measured from the nearer side of the box.
  fn side(
    radius : Double,
    right : Bool,
    d : Double,
    top : Double,
  ) -> (Double, Double) {
    let extent = if right { width - split } else { split }
    let inner = inner_corner(radius, stroke, power)
    let mut first = extent
    let mut solid = 0.0
    let mut stop = extent
    let mut last = 0.0
    for i in 0..<samples {
      let depth = d + (i.to_double() + 0.5) / samples.to_double()
      let a = corner_inset(radius, depth, power).min(extent)
      let b = if outline && depth >= stroke {
        (stroke + corner_inset(inner, depth - stroke, power)).min(extent)
      } else {
        extent
      }
      starts[i] = a
      ends[i] = b
      first = first.min(a)
      solid = solid.max(a)
      stop = stop.min(b)
      last = last.max(b)
    }
    fn column(l : Double, w : Double, coverage : Double) -> Unit {
      span(if right { width - l - w } else { l }, top, w, 1, coverage)
    }
    let start = solid.ceil()
    let end = stop.floor()
    let mut left = start
    let mut right_edge = end
    let mut col = first.floor()
    while col < last {
      if col == start && end > start {
        col = end
        continue
      }
      let mut total = 0.0
      for i in 0..<samples {
        total += (ends[i].min(col + 1) - starts[i].max(col)).max(0.0)
      }
      let coverage = total / samples.to_double()
      // An almost full pixel can be exactly the fill colour after
      // quantizing alpha. Fold it into the neighbouring solid span.
      if end > start &&
        (col + 1 == start || col == end) &&
        clamp_byte((alpha * coverage + 0.5).to_int()) == (source.rgba & 255U) {
        if col < start {
          left = col
        } else {
          right_edge = col + 1
        }
      } else {
        column(col, 1, coverage)
      }
      col += 1
    }
    (left, right_edge)
  }
  // These spans are all disjoint and share one straight RGBA colour.
  // Only extend an earlier quad from this same shape at the next row.
  fn extend_run(
    previous : Int32,
    l : Double,
    r : Double,
    t : Double,
    h : Double,
  ) -> Int32 {
    if l >= r || h <= 0 {
      return -1
    }
    if previous >= 0 {
      let prior = cmds[previous]
      if prior.x == x + l && prior.w == r - l && prior.y + prior.h == y + t {
        cmds[previous] = { ..prior, h: prior.h + h, }
        return previous
      }
    }
    let i = cmds.length()
    span(l, t, r - l, h, 1)
    if i < cmds.length() {
      i
    } else {
      -1
    }
  }
  let mut left_run = -1
  let mut right_run = -1
  fn row(
    t : Double,
    h : Double,
    lhs : (Double, Double),
    rhs : (Double, Double),
  ) -> Unit {
    let (l, le) = lhs
    let (r, re) = rhs
    if le == split && re == width - split {
      left_run = extend_run(left_run, l, width - r, t, h)
      right_run = -1
    } else {
      left_run = extend_run(left_run, l, le, t, h)
      right_run = extend_run(right_run, width - re, width - r, t, h)
    }
  }
  for i in 0..<band.to_int() {
    let d = i.to_double()
    row(d, 1, side(tl, false, d, d), side(tr, true, d, d))
  }
  let middle = height - 2.0 * band
  if middle > 0 {
    row(
      band,
      middle,
      (0, if outline { stroke } else { split }),
      (0, if outline { stroke } else { width - split }),
    )
  }
  for i in 0..<band.to_int() {
    let d = band - i.to_double() - 1
    let t = height - 1 - d
    row(t, 1, side(bl, false, d, t), side(br, true, d, t))
  }
}
