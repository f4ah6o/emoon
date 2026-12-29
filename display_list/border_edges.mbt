///|
// The diagonal from the outside corner to the inside corner divides a
// pixel between two edges. Interpolate premultiplied channels, then emit
// one straight-alpha fill, including when one of the edges is transparent.
fn border_join_color(
  horizontal : UInt32,
  vertical : UInt32,
  coverage : Double,
) -> UInt32 {
  let ha = (horizontal & 255U).to_double() * coverage
  let va = (vertical & 255U).to_double() * (1.0 - coverage)
  let alpha = ha + va
  if alpha < 0.5 {
    return 0U
  }
  fn channel(shift : Int32) -> UInt32 {
    let h = ((horizontal >> shift) & 255U).to_double()
    let v = ((vertical >> shift) & 255U).to_double()
    clamp_byte(((h * ha + v * va) / alpha + 0.5).to_int())
  }
  (channel(24) << 24) |
  (channel(16) << 16) |
  (channel(8) << 8) |
  clamp_byte((alpha + 0.5).to_int())
}

///|
fn paint_border_edges(
  cmds : Array[DrawCmd],
  box : LayoutBox,
  props : @model.PaintProperties,
  opacity : Double,
) -> Unit {
  fn fill(
    x : Double,
    y : Double,
    w : Double,
    h : Double,
    rgba : UInt32,
  ) -> Unit {
    if w > 0 && h > 0 && (rgba & 255U) != 0U {
      cmds.push({
        op: 1,
        x,
        y,
        w,
        h,
        rgba,
        radius: 0,
        border_width: 0,
        text_offset: 0U,
        text_len: 0U,
        font_size: 0,
        image_id: 0U,
      })
    }
  }
  let t = props.border_top_width
  let b = props.border_bottom_width
  let l = props.border_left_width
  let r = props.border_right_width
  let top = pack_rgba_with_opacity(props.border_top_color, opacity)
  let bottom = pack_rgba_with_opacity(props.border_bottom_color, opacity)
  let left = pack_rgba_with_opacity(props.border_left_color, opacity)
  let right = pack_rgba_with_opacity(props.border_right_color, opacity)
  let x = box.x
  let y = box.y
  let w = box.width
  let h = box.height
  // Only split square, integer-pixel joins. Bound the number of commands
  // for pathological border widths and keep the single-edge fast path.
  fn supported(size : Double) -> Bool {
    size >= 0 && size <= 64 && size == size.floor()
  }
  if (l == 0 && r == 0) ||
    (t == 0 && b == 0) ||
    w < l + r ||
    h < t + b ||
    effective_radius(props, w, h) > 0 ||
    !supported(t) ||
    !supported(b) ||
    !supported(l) ||
    !supported(r) {
    fill(x, y, w, t, top)
    fill(x, y + h - b, w, b, bottom)
    fill(x, y, l, h, left)
    fill(x + w - r, y, r, h, right)
    return
  }
  fill(x + l, y, w - l - r, t, top)
  fill(x + l, y + h - b, w - l - r, b, bottom)
  fill(x, y + t, l, h - t - b, left)
  fill(x + w - r, y + t, r, h - t - b, right)
  fn positive_square(value : Double) -> Double {
    if value > 0 {
      value * value
    } else {
      0.0
    }
  }
  fn corner(
    width : Double,
    height : Double,
    horizontal : UInt32,
    vertical : UInt32,
    east : Bool,
    south : Bool,
  ) -> Unit {
    if width == 0 || height == 0 || ((horizontal | vertical) & 255U) == 0U {
      return
    }
    let cx = if east { x + w - width } else { x }
    let cy = if south { y + h - height } else { y }
    if horizontal == vertical {
      fill(cx, cy, width, height, horizontal)
      return
    }
    // Emit the two solid spans per row. Only pixels crossing the line
    // need area coverage, so this is linear in width + height.
    for row = 0; row < height.to_int(); row = row + 1 {
      let j = row.to_double()
      let screen_y = if south { cy + height - j - 1 } else { cy + j }
      let start = (j * width / height).floor()
      let end = ((j + 1) * width / height).ceil()
      fill(
        if east {
          cx + width - start
        } else {
          cx
        },
        screen_y,
        start,
        1,
        vertical,
      )
      fill(
        if east {
          cx
        } else {
          cx + end
        },
        screen_y,
        width - end,
        1,
        horizontal,
      )
      for i = start.to_int(); i < end.to_int(); i = i + 1 {
        let u = i.to_double()
        // Area of the half-plane inside a unit pixel, computed as a
        // triangle minus its portions beyond the two far edges.
        let d = (u + 1) * height - j * width
        let fraction = (
            d * d - positive_square(d - height) - positive_square(d - width)
          ) /
          (2 * width * height)
        let rgba = border_join_color(horizontal, vertical, fraction)
        fill(
          if east {
            cx + width - u - 1
          } else {
            cx + u
          },
          screen_y,
          1,
          1,
          rgba,
        )
      }
    }
  }
  corner(l, t, top, left, false, false)
  corner(r, t, top, right, true, false)
  corner(l, b, bottom, left, false, true)
  corner(r, b, bottom, right, true, true)
}
