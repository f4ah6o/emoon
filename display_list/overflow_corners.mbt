///|
// GPUI's scissor stack is rectangular. For a solid rectangular fill
// touching a rounded overflow edge, draw the stationary padding shape
// through the intersection with the moving child. The corner centre
// must not follow either the child's scroll offset or its visible part.
fn paint_clipped_fill(
  cmds : Array[DrawCmd],
  box : LayoutBox,
  clip : LayoutBox,
  corners : CornerClip?,
  rgba : UInt32,
) -> Bool {
  guard corners is Some(_) else { return false }
  let visible = intersect_clip(box, clip)
  if visible.width <= 0 || visible.height <= 0 {
    return false
  }
  let mut edge = None
  let mut next = corners
  while next is Some(c) {
    next = c.parent
    let l = visible.x - c.box.x
    let t = visible.y - c.box.y
    let r = c.box.x + c.box.width - visible.x - visible.width
    let b = c.box.y + c.box.height - visible.y - visible.height
    let (tl, tr, br, bl) = c.radii
    let (top, right, bottom, left) = c.inset
    fn enters(
      x : Double,
      y : Double,
      rx : Double,
      ry : Double,
      radius : Double,
    ) -> Bool {
      if c.power == 1 {
        return x + y < radius + @math.hypot(rx, ry)
      }
      x < radius && y < radius
    }
    if enters(l, t, left, top, tl) ||
      enters(r, t, right, top, tr) ||
      enters(r, b, right, bottom, br) ||
      enters(l, b, left, bottom, bl) {
      // A single native contour cannot describe crossing curves or an
      // elliptical inner arc at the junction of unequal border widths.
      if edge is Some(_) || top != right || top != left || top != bottom {
        return false
      }
      edge = Some(c)
    }
  }
  guard edge is Some(c) else { return false }
  let s = c.inset.0
  let pane = {
    ..c.box,
    x: c.box.x + s,
    y: c.box.y + s,
    width: c.box.width - 2.0 * s,
    height: c.box.height - 2.0 * s,
  }
  let (tl, tr, br, bl) = c.radii
  fn inner(r : Double) -> Double {
    inner_corner(r, s, c.power)
  }
  let radii = (inner(tl), inner(tr), inner(br), inner(bl))
  if radii == (0.0, 0.0, 0.0, 0.0) {
    return false
  }
  let crop = visible.width < pane.width || visible.height < pane.height
  if crop {
    cmds.push(clip_cmd(visible, 3))
  }
  paint_contour(cmds, pane, rgba, 0, c.power, radii)
  if crop {
    cmds.push(clip_cmd(visible, 4))
  }
  true
}
