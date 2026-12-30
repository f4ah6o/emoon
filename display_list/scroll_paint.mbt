///|
/// Convert the rectangular subset of CSS clip-path to a local clip.
/// Percentages resolve against the element's border box.
fn inset_rect(
  raw : String,
  width : Double,
  height : Double,
) -> @values.ClipRect? {
  guard raw.has_prefix("inset(") && raw.has_suffix(")") else { return None }
  let terms = raw[6:raw.length() - 1]
    .split(" ")
    .filter(fn(v) { !v.is_empty() })
    .to_array()
  guard terms.length() >= 1 && terms.length() <= 4 else { return None }
  fn edge(i : Int32, dim : Double) -> Double? {
    let term = terms[i].to_owned()
    if term == "0" {
      return Some(0.0)
    }
    if !(term.has_suffix("px") || term.has_suffix("%")) {
      return None
    }
    scroll_length(@computed.parse_dimension(term), dim)
  }
  guard edge(0, height) is Some(t) &&
    edge(if terms.length() > 1 { 1 } else { 0 }, width) is Some(r) &&
    edge(if terms.length() > 2 { 2 } else { 0 }, height) is Some(b) &&
    edge(
      match terms.length() {
        4 => 3
        1 => 0
        _ => 1
      },
      width,
    )
    is Some(l) else {
    return None
  }
  Some(Rect(top=t, right=width - r, bottom=height - b, left=l))
}

///|
fn clipped_to(
  clip : LayoutBox,
  rect : @values.ClipRect,
  x : Double,
  y : Double,
) -> LayoutBox {
  match rect {
    Rect(top~, right~, bottom~, left~) =>
      intersect_clip(
        {
          ..clip,
          x: x + left,
          y: y + top,
          width: right - left,
          height: bottom - top,
        },
        clip,
      )
    Auto => clip
  }
}

///|
fn clip_cmd(box : LayoutBox, op : Int32) -> DrawCmd {
  {
    op,
    x: box.x,
    y: box.y,
    w: box.width.max(0.0),
    h: box.height.max(0.0),
    rgba: 0U,
    radius: 0,
    border_width: 0,
    text_offset: 0U,
    text_len: 0U,
    font_size: 0,
    image_id: 0U,
  }
}

///|
/// Keep generated scrollbar paint separate from DOM nodes, probe identities
/// and content extents. The thumb is proportional to the visible range.
fn append_bar(
  children : Array[@model.PaintNode],
  p : ScrollPort,
  bar : ScrollbarGutter,
  x : Double,
  y : Double,
  rtl : Bool,
  horizontal : Bool,
) -> Unit {
  // Draw along a single axis. Swap coordinates for the horizontal bar.
  let width = if horizontal { bar.height } else { bar.width }
  let height = if horizontal { p.rect.width } else { p.rect.height }
  let range = if horizontal { p.max_x } else { p.max_y }
  let reverse = if horizontal { p.reverse_x } else { p.reverse_y }
  let value = if horizontal { p.x } else { p.y }
  let offset = if reverse { range + value } else { value }
  if width <= 0 || height <= 0 {
    return
  }
  let left = p.rect.x -
    x +
    (if horizontal { 0.0 } else if rtl { -width } else { p.rect.width })
  let top = p.rect.y - y + (if horizontal { p.rect.height } else { 0.0 })
  let custom = bar.custom
  let end = if custom { 0.0 } else { width.min(height / 3.0) }
  let track = height - 2.0 * end
  let thumb = (track * height / (height + range)).max(2.0 * width).min(track)
  let pos = if range > 0 { (track - thumb) * offset / range } else { 0.0 }
  let pad = if custom { 0.0 } else { width * 0.2 }
  let paint = @model.PaintProperties::default()
  fn part(
    dx : Double,
    dy : Double,
    w : Double,
    h : Double,
    color : @values.Color,
    radius : Double,
  ) -> Unit {
    let props = {
      ..paint,
      background_color: color,
      border_top_left_radius: radius,
      border_top_right_radius: radius,
      border_bottom_left_radius: radius,
      border_bottom_right_radius: radius,
    }
    if w <= 0 || h <= 0 {
      return
    }
    let (dx, dy, w, h) = if horizontal {
      (dy, dx, h, w)
    } else {
      (dx, dy, w, h)
    }
    children.push(
      @model.PaintNode::new(
        "scrollbar",
        "scrollbar",
        left + dx,
        top + dy,
        w,
        h,
        props,
        [],
      ),
    )
  }
  let dark = native_theme_is_dark()
  let color = if custom {
    @values.Color::rgba(0, 0, 0, 0.1)
  } else {
    @values.Color::rgb(139, 139, 139)
  }
  if !custom {
    part(
      0,
      0,
      width,
      height,
      if dark {
        @values.Color::rgb(44, 44, 44)
      } else {
        @values.Color::rgb(252, 252, 252)
      },
      0,
    )
    let arrow = (end / 3).to_int()
    for i in 0..<arrow {
      let w = (2 * i + 1).to_double()
      let offset = (end - arrow.to_double()) * 0.5 + i.to_double()
      part((width - w) / 2, offset, w, 1, color, 0)
      part((width - w) / 2, height - offset - 1, w, 1, color, 0)
    }
  }
  part(
    pad,
    end + pos + pad,
    width - 2 * pad,
    thumb - 2 * pad,
    if custom && dark {
      @values.Color::rgba(255, 255, 255, 0.2)
    } else {
      color
    },
    (width - 2 * pad) * 0.5,
  )
}

///|
/// Default high-contrast focus indicator for editable controls. The two
/// rings paint after neighboring content and do not participate in layout.
fn append_focus_ring(
  nodes : Array[@model.PaintNode],
  target : @model.PaintNode,
) -> Unit {
  if !target.paint.should_render() ||
    target.paint.opacity <= 0.001 ||
    target.width <= 0 ||
    target.height <= 0 {
    return
  }
  let r = effective_radius(target.paint, target.width, target.height).max(2.0)
  for
    (out, stroke, color) in [
      (2.0, 1.0, @values.Color::white()),
      (1.0, 2.0, @values.Color::rgb(229, 151, 0)),
    ] {
    let paint = {
      ..@model.PaintProperties::default(),
      border_top_width: stroke,
      border_bottom_width: stroke,
      border_left_width: stroke,
      border_right_width: stroke,
      border_top_color: color,
      border_bottom_color: color,
      border_left_color: color,
      border_right_color: color,
      border_top_left_radius: r + out,
      border_top_right_radius: r + out,
      border_bottom_left_radius: r + out,
      border_bottom_right_radius: r + out,
    }
    nodes.push(
      @model.PaintNode::new(
        "outline",
        "outline",
        target.x - out,
        target.y - out,
        target.width + 2 * out,
        target.height + 2 * out,
        paint,
        [],
      ),
    )
  }
}

///|
// A single-line input paints its value inside its content box. This is a
// paint-only run: it must never contribute a sibling or a scroll extent.
fn place_input_text(
  input : @model.PaintNode,
  box : @core_layout.Layout,
  value : String,
) -> @model.PaintNode {
  let x = box.border.left + box.padding.left
  let y = box.border.top + box.padding.top
  let w = input.width - x - box.border.right - box.padding.right
  let h = input.height - y - box.border.bottom - box.padding.bottom
  let p = input.paint
  if w > 0 && h > 0 && p.line_height > 0 {
    let leading = (h - p.line_height) / 2
    let paint = {
      ..@model.PaintProperties::default(),
      color: p.color,
      font_family: p.font_family,
      font_weight: p.font_weight,
      is_bold: p.is_bold,
      font_size: p.font_size,
      line_height: p.line_height,
    }
    input.children.push(
      @model.PaintNode::new(
        "#text", "#text", x, y + leading, w, p.line_height, paint, [],
        text=Some(value),
        clip=Rect(left=0.0, top= -leading, right=w, bottom=h - leading),
      ),
    )
  }
  { ..input, text: None }
}
