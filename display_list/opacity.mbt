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
// A single rounded edge can produce hundreds of small quads. Count
// disjoint runs as one look-back step so they cannot hide the backdrop
// of a later opacity group. Bounds are valid only for this paint pass.
// Never skip clip commands; a popped layer is not a usable backdrop.
priv struct BackdropIndex {
  runs : Map[Int, (Double, Double, Double, Double)?]
}

///|
const BACKDROP_RUN : Int = 16

///|
const BACKDROP_STEPS : Int = 512

///|
fn BackdropIndex::bounds(
  self : BackdropIndex,
  cmds : Array[DrawCmd],
  end : Int,
) -> (Double, Double, Double, Double)? {
  if self.runs.get(end) is Some(bounds) { return bounds }
  let start = end - BACKDROP_RUN
  let (x, y, right, bottom) = paint_extent(cmds[start])
  let mut l = x
  let mut t = y
  let mut r = right
  let mut b = bottom
  for i in start..<end {
    if cmds[i].op is (3 | 4) {
      self.runs[end] = None
      return None
    }
    if i == start { continue }
    let (x, y, right, bottom) = paint_extent(cmds[i])
    l = l.min(x)
    t = t.min(y)
    r = r.max(right)
    b = b.max(bottom)
  }
  let bounds = Some((l, t, r, b))
  self.runs[end] = bounds
  bounds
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
  index : BackdropIndex,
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
  let mut end = start
  for _ in 0..<BACKDROP_STEPS {
    if end == 0 { return }
    if start > BACKDROP_STEPS && end % BACKDROP_RUN == 0 &&
      index.bounds(cmds, end) is Some((x, y, right, bottom)) &&
      (right <= l || x >= r || bottom <= t || y >= b) {
      end -= BACKDROP_RUN
      continue
    }
    end -= 1
    let i = end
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
