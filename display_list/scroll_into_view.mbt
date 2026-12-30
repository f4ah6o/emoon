///|
// A reveal query belongs only to one measurement. The normal render and
// wheel paths never need a second index from DOM nodes to their ancestors.
priv struct ScrollReveal {
  uid : Int32
  block : String
  inline_align : String
  nearest : Bool
  offsets : Array[Json]
}

///|
/// Compute absolute scroll positions, from the nearest container outwards,
/// for a private DOM measurement. The caller publishes the returned rows
/// through the same path as explicit scroll requests.
pub fn LiveDomLayout::scroll_into_view_offsets(
  self : LiveDomLayout,
  uid : Int32,
  block : String,
  inline_align : String,
  nearest : Bool,
) -> Json {
  let query : ScrollReveal = { uid, block, inline_align, nearest, offsets: [] }
  self.measure_geometry(Some(query))
  Json::array(query.offsets)
}

///|
// Negative IDs from the paint walk are anonymous boxes. Only an explicit
// document or body query may select one, and only by its element type.
fn ScrollReveal::targets(self : ScrollReveal, uid : Int, tag : String) -> Bool {
  match self.uid {
    -1 => tag == "html"
    -2 => tag == "body"
    _ => self.uid >= 0 && self.uid == uid
  }
}

///|
fn reveal_offset(
  current : Double,
  limit : Double,
  start : Double,
  size : Double,
  client : Double,
  align : String,
  reverse? : Bool = false,
) -> Double {
  let end = start + size - client
  let distance = match align {
    "start" => start
    "end" => end
    "center" => (start + end) / 2.0
    _ => {
      // Keep a fully visible target still. For a target larger than the
      // scrollport, keep a covered viewport still and invert the edge choice.
      if (start >= 0 && end <= 0) || (start <= 0 && end >= 0) {
        0.0
      } else if (start < 0 && size <= client) || (end > 0 && size > client) {
        start
      } else {
        end
      }
    }
  }
  clamp_scroll_axis((current + distance + 0.5).floor(), limit, reverse)
}

///|
fn ScrollReveal::place(
  self : ScrollReveal,
  target : LayoutBox,
  target_rtl : Bool,
  ancestor : ScrollPort,
  in_fixed : Bool,
  hints : TextLayoutHints,
) -> Unit {
  let margin = hints.scroll_margins.get(self.uid)
  // Inline start/end follow the target's own writing direction, even
  // as the revealed rectangle crosses ancestors of another direction.
  // The sign of each scroll range belongs to that ancestor instead.
  let align = match (target_rtl, self.inline_align) {
    (true, "start") => "end"
    (true, "end") => "start"
    _ => self.inline_align
  }
  let mut box = target
  let mut next = Some(ancestor)
  while next is Some(port) {
    if in_fixed && port.uid == -1 { break }
    // Padding and margin change alignment, not clipping. Each ancestor
    // gets the unexpanded fragment and resolves its own percentages.
    let client = reveal_area(port.rect, hints.scroll_padding.get(port.uid), true)
    let goal = reveal_area(box, margin, false)
    let x = reveal_offset(
      port.x, port.max_x, goal.x - client.x, goal.width, client.width, align, reverse=port.reverse_x,
    )
    let y = reveal_offset(
      port.y, port.max_y, goal.y - client.y, goal.height, client.height, self.block, reverse=port.reverse_y,
    )
    if x != port.x || y != port.y {
      self.offsets.push(Json::array([
        Json::number(port.uid.to_double()), Json::number(x), Json::number(y),
      ]))
    }
    // Even a container already at its limit is the nearest container.
    if self.nearest { break }
    // Only the part revealed by this port can be revealed by its parent.
    // Shift by the applied displacement, not the requested one.
    let moved = { ..box, x: box.x + port.x - x, y: box.y + port.y - y }
    let clipped = intersect_clip(moved, port.rect)
    // An extreme negative margin can align an edge beyond the port.
    // An empty intersection then has no origin to align in its parent.
    box = if clipped.width < 0 || clipped.height < 0 { moved } else { clipped }
    next = port.parent
  }
}

///|
// Keep the percentage term until the final reference box is known.
// Math expressions and viewport units need the CSS computation context.
fn scroll_dimension(
  value : String,
  ctx : @renderer.RenderContext,
) -> @values.Dimension {
  if value == "auto" || value == "0" || value.has_suffix("px") ||
    value.has_suffix("%") {
    @computed.parse_dimension(value)
  } else {
    let viewport = @computed.ComputeContext::with_viewport(
      ctx.viewport_width, ctx.viewport_height,
    )
    @computed.compute_inline_raw("margin-top:" + value, viewport).margin.top
  }
}

///|
// Compare the winning shorthand and longhand for each edge. Logical edges
// here follow the renderer's horizontal, left-to-right coordinate system.
fn reveal_insets(
  rules : @css.CascadedValues,
  vars : Map[String, String],
  base : String,
  ctx : @renderer.RenderContext,
) -> @values.Rect[@values.Dimension] {
  let cache : Map[String, Array[String]] = Map([])
  fn edge(side : String, axis : String, dir : String, index : Int) -> @values.Dimension {
    let mut winner = rules.get(base)
    let pair = base + axis
    for key in [base + side, pair, pair + dir] {
      if rules.get(key) is Some(d) &&
        !(winner is Some(w) && w.compare_precedence(d) > 0) {
        winner = Some(d)
      }
    }
    guard winner is Some({ property, value: Value(raw), .. }) else { return Auto }
    let parts = match cache.get(raw) {
      Some(parts) => parts
      None => {
        let parts = margin_components(@css_prepare.resolve_css_variables(raw, vars))
        cache[raw] = parts
        parts
      }
    }
    let value = if property == base {
      guard parts.length() > 0 && parts.length() <= 4 else { return Auto }
      parts.get(index).unwrap_or(if index == 3 { parts.get(1).unwrap_or(parts[0]) } else { parts[0] })
    } else if property == pair {
      guard parts.length() > 0 && parts.length() <= 2 else { return Auto }
      if dir == "-end" { parts.get(1).unwrap_or(parts[0]) } else { parts[0] }
    } else {
      guard parts is [value] else { return Auto }
      value
    }
    // Use the length-percentage computation for math and viewport units.
    // Percentages must stay unresolved until the final gutters are known.
    let dimension = scroll_dimension(value, ctx)
    if base == "scroll-margin" && dimension is (Percent(_) | Calc(_, _)) {
      Auto
    } else {
      dimension
    }
  }
  {
    top: edge("-top", "-block", "-start", 0),
    right: edge("-right", "-inline", "-end", 1),
    bottom: edge("-bottom", "-block", "-end", 2),
    left: edge("-left", "-inline", "-start", 3),
  }
}

///|
fn reveal_area(
  box : LayoutBox,
  edges : @values.Rect[@values.Dimension]?,
  padding : Bool,
) -> LayoutBox {
  guard edges is Some(e) else { return box }
  fn inset(d : @values.Dimension, size : Double) -> Double {
    let px = scroll_length(d, size).unwrap_or(0.0)
    if padding { px.max(0.0) } else { -px }
  }
  let left = inset(e.left, box.width)
  let top = inset(e.top, box.height)
  let width = box.width - left - inset(e.right, box.width)
  let height = box.height - top - inset(e.bottom, box.height)
  {
    ..box,
    x: box.x + left,
    y: box.y + top,
    width: if padding { width.max(0.0) } else { width },
    height: if padding { height.max(0.0) } else { height },
  }
}
