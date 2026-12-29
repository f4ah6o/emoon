///|
// Keep the original border box. Intersecting with a viewport or moving
// content in a scrollport must not move the centre of any of its arcs.
// Descendants share their ancestors' clips, even when a parent is inert.
priv struct CornerClip {
  box : LayoutBox
  radii : (Double, Double, Double, Double)
  power : Double
  shaped : Bool
  inset : (Double, Double, Double, Double)
  parent : CornerClip?
}

///|
fn rounded_clip(
  parent : CornerClip?,
  box : LayoutBox,
  paint : @model.PaintProperties,
  power : Double,
  padding~ : Bool = false,
) -> CornerClip? {
  if power == 0 ||
    box.width <= 0 ||
    box.height <= 0 ||
    (
      paint.border_top_left_radius == 0 &&
      paint.border_top_right_radius == 0 &&
      paint.border_bottom_left_radius == 0 &&
      paint.border_bottom_right_radius == 0
    ) {
    return parent
  }
  let inset = if padding {
    (
      paint.border_top_width,
      paint.border_right_width,
      paint.border_bottom_width,
      paint.border_left_width,
    )
  } else {
    (0.0, 0.0, 0.0, 0.0)
  }
  Some({
    box,
    radii: corner_radii(paint, box.width, box.height),
    inset,
    power,
    shaped: power != 2 || parent is Some({ shaped: true, .. }),
    parent,
  })
}

///|
// A child painted in its own layer retains rectangular padding clips
// and ordinary circular arcs. Electron applies the noncircular contour
// to the element itself and in-flow contents, not across this boundary.
fn layer_hit_clip(clip : CornerClip?) -> CornerClip? {
  guard clip is Some(c) && c.shaped else { return clip }
  let parent = layer_hit_clip(c.parent)
  if c.power == 2 {
    return Some({ ..c, parent, shaped: false, })
  }
  if c.inset == (0.0, 0.0, 0.0, 0.0) {
    return parent
  }
  Some({ ..c, parent, shaped: false, power: 2, radii: (0, 0, 0, 0), })
}

///|
// The rectangular clip is checked by the caller. At a rounded padding
// edge, unequal adjacent border widths leave two different inner radii.
fn inside_corners(clip : CornerClip?, x : Double, y : Double) -> Bool {
  let mut next = clip
  while next is Some(c) {
    let left = x - c.box.x
    let top = y - c.box.y
    let right = c.box.width - left
    let bottom = c.box.height - top
    let (t, r, b, l) = c.inset
    if left < l || right <= r || top < t || bottom <= b {
      return false
    }
    let (tl, tr, br, bl) = c.radii
    let radius = if top < bottom {
      if left < right {
        tl
      } else {
        tr
      }
    } else if left < right {
      bl
    } else {
      br
    }
    let dx = radius - left.min(right)
    let dy = radius - top.min(bottom)
    if c.power == 1 {
      let horizontal = if left < right { l } else { r }
      let vertical = if top < bottom { t } else { b }
      if left.min(right) + top.min(bottom) <
        radius + @math.hypot(horizontal, vertical) {
        return false
      }
    } else if dx > 0 && dy > 0 {
      let rx = radius - (if left < right { l } else { r })
      let ry = radius - (if top < bottom { t } else { b })
      let u = dx / rx
      let v = dy / ry
      let distance = if c.power == 2 {
        u * u + v * v
      } else {
        @math.pow(u, c.power) + @math.pow(v, c.power)
      }
      if distance > 1 {
        return false
      }
    }
    next = c.parent
  }
  true
}
