///|
// If all paints in a subtree share a constant opaque backdrop B,
// T(x) = opacity * x + (1 - opacity) * B distributes over source-over:
// T(a*C + (1-a)*D) = a*T(C) + (1-a)*T(D). This gives group opacity
// without a second surface. Leave the first source-over unchanged. For
// later paints, restore the source alpha and transform the RGB instead.
fn group_foreground(
  rgba : UInt32,
  backdrop : UInt32,
  opacity : Double,
) -> UInt32 {
  let scale = clamp_byte((opacity * 255 + 0.5).to_int())
  if scale == 0U || scale == 255U {
    return rgba
  }
  fn channel(shift : Int32) -> UInt32 {
    let c = (rgba >> shift) & 255U
    let b = (backdrop >> shift) & 255U
    (c * scale + b * (255U - scale) + 127U) / 255U
  }
  let alpha = (((rgba & 255U) * 255U + scale / 2U) / scale).min(255U)
  (channel(24) << 24) | (channel(16) << 16) | (channel(8) << 8) | alpha
}

///|
// Text commands already contain the measured run and at least the full
// line height. Allow for the rasterizer's four-pixel padding and one
// pixel for a fractional start. Keep extra overhang for large type.
fn paint_extent(c : DrawCmd) -> (Double, Double, Double, Double) {
  let pad = if c.op == 5 { (c.font_size * 0.25).max(5.0) } else { 0.0 }
  (
    (c.x - pad).floor(),
    (c.y - pad).floor(),
    (c.x + c.w + pad).ceil(),
    (c.y + c.h + pad).ceil(),
  )
}

///|
// Prove that the first overlapping paint below this group is an opaque
// fill covering its entire visible extent. Fallback for images, mixed
// backdrops, rounded corners or previously popped clips. Bound the
// look-back even on a page with thousands of translucent elements.
fn flatten_opacity(
  cmds : Array[DrawCmd],
  start : Int32,
  clip : LayoutBox,
  opacity : Double,
) -> Unit {
  if cmds.length() - start < 2 {
    return
  }
  let mut first = -1
  let mut l = clip.x + clip.width
  let mut t = clip.y + clip.height
  let mut r = clip.x
  let mut b = clip.y
  for i in start..<cmds.length() {
    let c = cmds[i]
    if c.op is (3 | 4) {
      continue
    }
    guard c.op is (1 | 2 | 5) else { return }
    if first < 0 {
      first = i
    }
    let (x, y, right, bottom) = paint_extent(c)
    l = l.min(x)
    t = t.min(y)
    r = r.max(right)
    b = b.max(bottom)
  }
  if first < 0 || first + 1 >= cmds.length() {
    return
  }
  l = l.max(clip.x.floor())
  t = t.max(clip.y.floor())
  r = r.min((clip.x + clip.width).ceil())
  b = b.min((clip.y + clip.height).ceil())
  if r <= l || b <= t {
    return
  }
  let mut closed = 0
  for i = start - 1; i >= 0 && i >= start - 512; i = i - 1 {
    let c = cmds[i]
    if c.op == 4 {
      closed += 1
      continue
    }
    if c.op == 3 {
      if closed > 0 {
        closed -= 1
      }
      continue
    }
    let (x, y, right, bottom) = paint_extent(c)
    if right <= l || x >= r || bottom <= t || y >= b {
      continue
    }
    guard closed == 0 &&
      c.op == 1 &&
      c.radius == 0 &&
      (c.rgba & 255U) == 255U &&
      c.x <= l &&
      c.y <= t &&
      c.x + c.w >= r &&
      c.y + c.h >= b else {
      return
    }
    for k in (first + 1)..<cmds.length() {
      let fg = cmds[k]
      if fg.op is (1 | 2 | 5) {
        cmds[k] = { ..fg, rgba: group_foreground(fg.rgba, c.rgba, opacity), }
      }
    }
    return
  }
}
