///|
/// Properties missing from the layout engine's style model.
priv struct ScrollStyle {
  focus : Bool
  sticky : Bool
  stop_x : Bool
  stop_y : Bool
  translate : String
  no_marker : Bool
  clip : String
}

///|
/// A scrollport lives in CSS pixels. Only its descendants move. Keep the
/// parent link for chaining at an edge (never search a covered sibling).
priv struct ScrollPort {
  uid : Int32
  parent : ScrollPort?
  rect : LayoutBox
  max_x : Double
  max_y : Double
  wheel_x : Bool
  wheel_y : Bool
  stop_x : Bool
  stop_y : Bool
  mut x : Double
  mut y : Double
}

///|
/// The visual border bounds are in viewport coordinates. Layout sizes
/// exclude visual rotation; the content origin is local to the padding box.
pub struct BoxGeometry {
  border : LayoutBox
  layout_width : Double
  layout_height : Double
  client_left : Double
  client_top : Double
  client_width : Double
  client_height : Double
  content_x : Double
  content_y : Double
  content_width : Double
  content_height : Double
  vertical : Bool
}

///|
priv struct ScrollState {
  mut ports : Map[Int32, ScrollPort]
  by_id : Map[String, ScrollPort]
  mut native_page : Bool
  hits : Array[(LayoutBox, Int32, ScrollPort, CornerClip?)]
  bounds : Map[Int32, BoxGeometry]
  requested : Map[Int32, (Double, Double)]
}

///|
fn ScrollState::new() -> ScrollState {
  {
    ports: Map([]),
    by_id: Map([]),
    hits: [],
    bounds: Map([]),
    requested: Map([]),
    native_page: false,
  }
}

///|
fn ScrollState::hit(
  self : ScrollState,
  x : Double,
  y : Double,
) -> (Int32, ScrollPort?) {
  for i = self.hits.length() - 1; i >= 0; i = i - 1 {
    let (b, uid, port, corners) = self.hits[i]
    if x >= b.x && y >= b.y && x < b.x + b.width && y < b.y + b.height &&
      inside_corners(corners, x, y) {
      return (uid, Some(port))
    }
  }
  (-1, self.ports.get(-1))
}

///|
/// Viewport border box for a live element, without the clip applied to
/// pointer targets. Reading the last placed tree must not run layout from
/// inside a renderer callback.
pub fn LiveDomLayout::committed_bounds(
  self : LiveDomLayout,
  uid : Int32,
) -> LayoutBox? {
  self.scroll.bounds.get(uid).map(m => m.border)
}

///|
pub fn LiveDomLayout::committed_geometry(
  self : LiveDomLayout,
  uid : Int32,
) -> BoxGeometry? {
  self.scroll.bounds.get(uid)
}

///|
/// Local scroll dimensions and clamped offsets from a completed layout.
/// A non-scrolling element still has the size of its padding box.
pub fn LiveDomLayout::committed_scroll(
  self : LiveDomLayout,
  uid : Int32,
) -> (Double, Double, Double, Double)? {
  if self.scroll.ports.get(uid) is Some(p) {
    return Some((p.rect.width + p.max_x, p.rect.height + p.max_y, p.x, p.y))
  }
  self.scroll.bounds.get(uid).map(b => (b.client_width, b.client_height, 0.0, 0.0))
}

///|
/// Start a private measurement at the live offsets. Never share mutable
/// ports or consume the live requests. A port absent from the live layout
/// may have moved in a previous measurement, so restore its origin too.
pub fn LiveDomLayout::copy_scroll_from(
  self : LiveDomLayout,
  live : LiveDomLayout,
) -> Unit {
  self.set_scroll(live.scroll_x, live.scroll_y)
  // A native page offset must also clamp when a temporary document
  // shrinks. Preserve explicitly supplied render-only offsets otherwise.
  self.scroll.native_page = live.scroll.native_page
  self.scroll.requested.clear()
  for uid, p in self.scroll.ports {
    if uid >= 0 && (p.x != 0 || p.y != 0) && !live.scroll.ports.contains(uid) {
      self.request_scroll(uid, 0, 0)
    }
  }
  for uid, p in live.scroll.ports {
    if uid < 0 { continue }
    if self.scroll.ports.get(uid) is Some(prev) {
      if prev.x == p.x && prev.y == p.y { continue }
    } else if p.x == 0 && p.y == 0 {
      continue
    }
    self.request_scroll(uid, p.x, p.y)
  }
}

///|
pub fn LiveDomLayout::wheel_target(
  self : LiveDomLayout,
  x : Double,
  y : Double,
) -> Int32 {
  ignore(self.ensure_layout())
  self.scroll.hit(x, y).0
}

///|
/// One wheel impulse belongs to the innermost port which can move. Clamp
/// there. A new impulse at the boundary may chain to an ancestor.
pub fn LiveDomLayout::wheel(
  self : LiveDomLayout,
  x : Double,
  y : Double,
  dx : Double,
  dy : Double,
  discrete? : Bool = false,
) -> Int32? {
  ignore(self.ensure_layout())
  let mut next = self.scroll.hit(x, y).1
  let mut delta_x = dx
  let mut delta_y = dy
  while next is Some(p) {
    // Chromium limits one discrete notch to one client dimension.
    // Apply this after hit testing, separately for every receiving port:
    // a small child at its edge must not shorten the parent's movement.
    let step_x = if discrete { delta_x.max(-p.rect.width).min(p.rect.width) } else { delta_x }
    let step_y = if discrete { delta_y.max(-p.rect.height).min(p.rect.height) } else { delta_y }
    let sx = if p.wheel_x { (p.x + step_x).max(0.0).min(p.max_x) } else { p.x }
    let sy = if p.wheel_y { (p.y + step_y).max(0.0).min(p.max_y) } else { p.y }
    if sx != p.x || sy != p.y {
      p.x = sx
      p.y = sy
      if p.uid == -1 {
        self.set_scroll(sx, sy)
        self.scroll.native_page = true
      }
      self.dirty = true
      return Some(p.uid)
    }
    if p.stop_x {
      delta_x = 0
    }
    if p.stop_y {
      delta_y = 0
    }
    next = p.parent
  }
  None
}

///|
fn LiveDomLayout::sync_page_offset(self : LiveDomLayout) -> Unit {
  if self.scroll.ports.get(-1) is Some(p) {
    self.scroll_x = p.x
    self.scroll_y = p.y
  }
}

///|
pub fn LiveDomLayout::reset_scroll(self : LiveDomLayout) -> Unit {
  self.source = None
  self.sheets = None
  self.recent_icons = None
  self.scroll.native_page = false
  self.scroll.ports.clear()
  self.scroll.by_id.clear()
  self.scroll.hits.clear()
  self.scroll.bounds.clear()
  self.scroll.requested.clear()
  self.set_scroll(0, 0)
  self.dirty = true
}

///|
/// Numeric tuples for the renderer. A negative id denotes the viewport.
/// Include hidden ports for JS scrolling and passive overflow for CSSOM
/// measurements. No element names or text cross the boundary.
pub fn LiveDomLayout::scroll_metrics(self : LiveDomLayout) -> Json {
  let rows = []
  self.scroll.ports.each(fn(_, p) {
    rows.push(
      Json::array(
        [
          p.uid.to_double(),
          p.x,
          p.y,
          p.rect.width,
          p.rect.height,
          p.rect.width + p.max_x,
          p.rect.height + p.max_y,
        ].map(fn(n) { Json::number(n) }),
      ),
    )
  })
  Json::array(rows)
}

///|
pub fn LiveDomLayout::request_scroll(
  self : LiveDomLayout,
  uid : Int32,
  x : Double,
  y : Double,
) -> Unit {
  if !x.is_inf() && !y.is_inf() && !x.is_nan() && !y.is_nan() {
    self.scroll.requested[uid] = (x, y)
    self.dirty = true
  }
}

///|
fn scroll_length(d : @values.Dimension, size : Double) -> Double? {
  match d {
    Length(x) => Some(x)
    Percent(p) => Some(size * p)
    Calc(x, p) => Some(x + size * p)
    _ => None
  }
}

///|
/// Whitespace between block or flex children can be omitted in the layout.
/// Match the surviving children in tree order.
fn matching_child(node : @node.Node, start : Int32) -> Int32 {
  let mut i = start
  while i < node.children.length() &&
        node.children[i].id == "#text" &&
        node.children[i].text.unwrap_or("").trim().is_empty() {
    i += 1
  }
  i
}

///|
/// The layout tree retains SVG shapes to paint the image. Their local
/// coordinates (and whitespace between them) are not HTML flow boxes.
/// Only the SVG viewport participates in an ancestor's scrollable area.
fn svg_viewport(node : @node.Node) -> Bool {
  node.id == "svg" || node.id.has_prefix("svg#") || node.id.has_prefix("svg.")
}

///|
/// Use the visible overflow of descendants. A clipped grandchild cannot
/// lengthen the outer scroller. Absolute children contribute, viewport-fixed
/// layers do not. Layout coordinates are relative to the parent border box.
fn overflow_end(
  node : @node.Node,
  b : @core_layout.Layout,
  x_axis : Bool,
  cache? : Map[Int32, Double],
) -> Double {
  if svg_viewport(node) { return 0.0 }
  // Ancestors and descendants can both ask for their scroll dimensions.
  // Share each axis within a placement, never across reflows.
  if cache is Some(values) && values.get(node.uid) is Some(value) {
    return value
  }
  let mut end = 0.0
  let mut j = 0
  for child in b.children {
    j = matching_child(node, j)
    if j >= node.children.length() {
      break
    }
    let src = node.children[j]
    j += 1
    if src.style.position == Fixed {
      continue
    }
    let a = if x_axis { child.x } else { child.y }
    // Visible overflow propagates border edges. Margins participate only
    // in the containing flow, never in a passive element's own extent.
    end = end.max(a + (if x_axis { child.width } else { child.height }))
    // The line box (including the font descent) may overflow a fixed-height
    // parent even when the only image fits. Ordinary trailing block margins
    // still do not extend passive scroll bounds.
    if !x_axis && single_image_line(node, src) {
      end = end.max(a + child.height + child.margin.bottom)
    }
    if (if x_axis { child.overflow_x } else { child.overflow_y }) == Visible &&
      !child.children.is_empty() {
      end = end.max(a + overflow_end(src, child, x_axis, cache?))
    }
  }
  if cache is Some(values) {
    values[node.uid] = end
  }
  end
}

///|
/// Fixed explicit grid tracks (including empty ones) determine the flow
/// area. A grid item's margin does not enlarge a fixed track. Fall back to
/// measured items for implicit tracks, mixed placement or intrinsic sizes.
fn grid_flow_end(
  src : @node.Node,
  b : @core_layout.Layout,
  horizontal : Bool,
) -> Double? {
  let s = src.style
  guard s.display is (Grid | InlineGrid) && s.writing_mode == HorizontalTb &&
    s.direction == Ltr else { return None }
  let tracks = if horizontal { s.grid_template_columns } else { s.grid_template_rows }
  let align = if horizontal { s.justify_content } else { s.align_content }
  guard !tracks.is_empty() && align is (Start | FlexStart | Stretch | Left | Center | End | FlexEnd) else {
    return None
  }
  let gap = if horizontal { s.column_gap } else { s.row_gap }
  let mut size = if tracks.length() == 1 {
    0.0
  } else {
    guard gap is Length(g) else { return None }
    g * (tracks.length() - 1).to_double()
  }
  for t in tracks {
    guard t is Length(length) else { return None }
    size += length
  }
  let mut count = 0
  let mut placed = false
  for n in src.children {
    if n.style.position is (Absolute | Fixed) ||
      (n.id == "#text" && n.text.unwrap_or("").trim().is_empty()) {
      continue
    }
    let item = if horizontal { n.style.grid_column } else { n.style.grid_row }
    if item is { start: Line(i), end: Auto } && i >= 1 && i <= tracks.length() {
      placed = true
    } else if n.style.grid_column == @values.GridLine::auto() &&
      n.style.grid_row == @values.GridLine::auto() {
      count += 1
    } else {
      return None
    }
  }
  if placed && count > 0 { return None }
  if (s.grid_auto_flow is (Row | RowDense)) != horizontal {
    let across = if horizontal { s.grid_template_rows } else { s.grid_template_columns }
    if count > tracks.length() * across.length().max(1) {
      return None
    }
  }
  let start = if horizontal { b.border.left + b.padding.left } else { b.border.top + b.padding.top }
  let available = if horizontal {
    b.width - start - b.border.right - b.padding.right
  } else {
    b.height - start - b.border.bottom - b.padding.bottom
  }
  let offset = match align {
    Center => (available - size) / 2.0
    End | FlexEnd => available - size
    _ => 0.0
  }
  Some(start + offset + size)
}

///|
fn flow_end(
  src : @node.Node,
  b : @core_layout.Layout,
  horizontal : Bool,
) -> Double {
  if grid_flow_end(src, b, horizontal) is Some(edge) {
    return edge
  }
  let mut flow = 0.0
  let mut j = 0
  for child in b.children {
    j = matching_child(src, j)
    let idx = j
    j += 1
    if idx < src.children.length() &&
      src.children[idx].style.position is (Fixed | Absolute) {
      continue
    }
    let edge = if horizontal {
      child.x + child.width + child.margin.right
    } else {
      child.y + child.height + child.margin.bottom
    }
    flow = flow.max(edge)
  }
  flow
}

///|
/// Padding contributes at the end of in-flow content. Descendant visual
/// overflow (e.g. a full-bleed positioned child) is already in border-box
/// coordinates and must not receive a second copy of the padding.
fn scroll_limit(
  src : @node.Node,
  b : @core_layout.Layout,
  horizontal : Bool,
  client : Double,
  origin : Double,
  cache? : Map[Int32, Double],
) -> Double {
  if svg_viewport(src) { return 0.0 }
  let flow = flow_end(src, b, horizontal)
  let padded = if horizontal {
    flow + b.padding.right + b.border.right - b.width
  } else {
    flow + b.padding.bottom + b.border.bottom - b.height
  }
  let visible = overflow_end(src, b, horizontal, cache?) - origin - client
  padded.max(visible).max(0.0)
}

///|
fn place_sticky(
  start : Double,
  size : Double,
  lower : Double,
  client : Double,
  end : Double,
  before : @values.Dimension,
  after : @values.Dimension,
) -> Double {
  let mut out = start
  if scroll_length(after, client) is Some(px) {
    out = out.min(lower + client - size - px)
  }
  if scroll_length(before, client) is Some(px) {
    out = out.max(lower + px).min(end - size)
  }
  out
}

///|
/// Keep the unscrolled layout intact. Apply independent offsets *before*
/// drawing, DOM measurements, diagnostic probes and hit testing. We need
/// the full tree because a wheel can reveal previously culled children.
fn ScrollState::place(
  self : ScrollState,
  root : @node.Node,
  layout : @core_layout.Layout,
  paint : @model.PaintNode,
  viewport_w : Double,
  viewport_h : Double,
  scroll_x : Double,
  scroll_y : Double,
  effects : Map[Int32, ScrollStyle],
  gutters : Map[Int32, ScrollbarGutter],
  hints : TextLayoutHints,
) -> @model.PaintNode {
  hints.placed_corners.clear()
  hints.placed_text.clear()
  let old = self.ports
  self.ports = Map([])
  self.by_id.clear()
  self.hits.clear()
  self.bounds.clear()
  let viewport : LayoutBox = {
    id: "",
    tag: "",
    x: 0,
    y: 0,
    width: viewport_w,
    height: viewport_h,
  }
  let mut root_x = root.style.overflow_x
  let mut root_y = root.style.overflow_y
  if root_x == Visible && root_y == Visible {
    for child in root.children {
      if child.id == "body" ||
        child.id.has_prefix("body.") ||
        child.id.has_prefix("body#") {
        root_x = child.style.overflow_x
        root_y = child.style.overflow_y
      }
    }
  }
  let ends_x : Map[Int32, Double] = Map([])
  let ends_y : Map[Int32, Double] = Map([])
  let max_x = (layout.x +
  layout.width.max(flow_end(root, layout, true)).max(overflow_end(root, layout, true, cache=ends_x)) -
  viewport_w).max(0.0)
  // Crater expands a viewport-height body to cover *all* descendants,
  // even the ones in clipped flex panes. Start at the declared minimum
  // instead, then add only overflow which reaches the viewport.
  let body_min = scroll_length(root.style.min_height, viewport_h).unwrap_or(0.0)
  let declared = scroll_length(root.style.height, viewport_h)
    .unwrap_or(0.0)
    .max(body_min)
  let end_y = flow_end(root, layout, false).max(overflow_end(root, layout, false, cache=ends_y)) +
    layout.padding.bottom +
    layout.border.bottom
  let max_y = (layout.y +
  declared.max(end_y) +
  layout.margin.bottom -
  viewport_h).max(0.0)
  let (scroll_x, scroll_y) = if self.requested.contains(-1) || self.native_page {
    self.native_page = true
    let (sx, sy) = self.requested.get(-1).unwrap_or((scroll_x, scroll_y))
    (sx.max(0.0).min(max_x), sy.max(0.0).min(max_y))
  } else {
    (scroll_x, scroll_y)
  }
  let page : ScrollPort = {
    uid: -1,
    parent: None,
    rect: viewport,
    max_x,
    max_y,
    wheel_x: root_x != Hidden && root_x != Clip,
    wheel_y: root_y != Hidden && root_y != Clip,
    stop_x: false,
    stop_y: false,
    x: scroll_x,
    y: scroll_y,
  }
  self.ports[-1] = page
  let mut serial = -2
  fn visit(
    src : @node.Node,
    b : @core_layout.Layout,
    n : @model.PaintNode,
    ox : Double,
    oy : Double,
    delta_x : Double,
    delta_y : Double,
    port : ScrollPort,
    clip : LayoutBox,
    ancestors : CornerClip?,
    right : Double,
    bottom : Double,
    no_marker : Bool,
    active : Bool,
  ) -> @model.PaintNode {
    let s = src.style
    let uid = src.dom_id.unwrap_or(serial)
    serial -= 1
    let info = effects.get(uid)
    let fixed = s.position == Fixed
    let mut x = ox + n.x - delta_x
    let mut y = oy + n.y - delta_y
    if fixed {
      x = n.x
      y = n.y
    }
    if info is Some(effect) {
      if effect.sticky {
        x = place_sticky(
          x,
          n.width,
          port.rect.x,
          port.rect.width,
          right,
          s.inset.left,
          s.inset.right,
        )
        y = place_sticky(
          y,
          n.height,
          port.rect.y,
          port.rect.height,
          bottom,
          s.inset.top,
          s.inset.bottom,
        )
      }
      if effect.translate != "" {
        let parts = effect.translate
          .split(" ")
          .filter(fn(v) { !v.is_empty() })
          .to_array()
        if parts.length() >= 1 {
          x += scroll_length(
            @computed.parse_dimension(parts[0].to_owned()),
            n.width,
          ).unwrap_or(0.0)
        }
        if parts.length() >= 2 {
          y += scroll_length(
            @computed.parse_dimension(parts[1].to_owned()),
            n.height,
          ).unwrap_or(0.0)
        }
      }
    }
    let outer : LayoutBox = {
      id: "",
      tag: n.tag,
      x,
      y,
      width: n.width,
      height: n.height,
    }
    let bar = gutters.get(uid)
    let gutter = if bar is Some(g) && g.vertical { g.width } else { 0.0 }
    let lower = if bar is Some(g) && g.horizontal { g.height } else { 0.0 }
    let both = bar is Some({ both: true, .. })
    let left_gutter = if both || s.direction == Rtl { gutter } else { 0.0 }
    // A rotated rectangle can swap the painted dimensions. Its local
    // viewport, scroll extent and observed sizes still use the layout axes.
    let inner_w = b.width - b.border.left - b.border.right
    let inner_h = b.height - b.border.top - b.border.bottom
    let client_width = (inner_w - (if both { 2.0 } else { 1.0 }) * gutter).max(0.0)
    let client_height = (inner_h - lower).max(0.0)
    if src.dom_id is Some(id) && n.tag != "#text" {
      // The layout engine reserves scrollbars as extra padding. Subtract
      // that padding once for content and exclude it from the CSS offset.
      self.bounds[id] = {
        border: outer,
        layout_width: b.width,
        layout_height: b.height,
        client_left: b.border.left + left_gutter,
        client_top: b.border.top,
        client_width,
        client_height,
        content_x: (b.padding.left - left_gutter).max(0.0),
        content_y: b.padding.top,
        content_width: (inner_w - b.padding.left - b.padding.right).max(0.0),
        content_height: (inner_h - b.padding.top - b.padding.bottom).max(0.0),
        vertical: s.writing_mode != HorizontalTb,
      }
    }
    let rect = match info {
      Some(e) => inset_rect(e.clip, n.width, n.height).unwrap_or(n.clip)
      None => n.clip
    }
    let input_clip = clipped_to(if fixed { viewport } else { clip }, rect, x, y)
    let layer = ancestors is Some({ shaped: true, .. }) &&
      (s.position != Static || n.paint.opacity < 1 || !s.transform.is_none())
    let inherited = if fixed { None } else if layer { layer_hit_clip(ancestors) } else { ancestors }
    let visible = intersect_clip(outer, input_clip)
    let drawn = active && n.paint.should_render() && n.paint.opacity > 0.001
    let mut nested = if fixed { page } else { port }
    let mut dx = 0.0
    let mut dy = 0.0
    let mut child_clip = input_clip
    let mut limit_x = x + n.width
    let mut limit_y = y + n.height
    if n.clips_content() {
      let client : LayoutBox = {
        ..outer,
        x: x + b.border.left + left_gutter,
        y: y + b.border.top,
        width: client_width,
        height: client_height,
      }
      child_clip = intersect_clip(client, input_clip)
      if n.tag != "html" &&
        n.tag != "body" &&
        (
          s.overflow_x is (Auto | Scroll | Hidden) ||
          s.overflow_y is (Auto | Scroll | Hidden)
        ) {
        let mx = if s.overflow_x == Clip {
          0.0
        } else {
          scroll_limit(src, b, true, client.width, client.x - x, cache=ends_x)
        }
        let my = if s.overflow_y == Clip {
          0.0
        } else {
          scroll_limit(src, b, false, client.height, client.y - y, cache=ends_y)
        }
        let (prev_x, prev_y) = match self.requested.get(uid) {
          Some(req) => req
          None =>
            match old.get(uid) {
              Some(p) => (p.x, p.y)
              None => (0.0, 0.0)
            }
        }
        dx = prev_x.max(0.0).min(mx)
        dy = prev_y.max(0.0).min(my)
        nested = {
          uid,
          parent: Some(nested),
          rect: client,
          max_x: mx,
          max_y: my,
          x: dx,
          y: dy,
          wheel_x: s.overflow_x is (Scroll | Auto | Visible),
          wheel_y: s.overflow_y is (Scroll | Auto | Visible),
          stop_x: info is Some({ stop_x: true, .. }),
          stop_y: info is Some({ stop_y: true, .. }),
        }
        self.ports[uid] = nested
        if n.id.contains("#") {
          self.by_id[n.id] = nested
        }
        limit_x = client.x + client.width + mx - dx
        limit_y = client.y + client.height + my - dy
      }
    }
    let wrapped = if hints.wrapped.is_empty() { None } else { hints.wrapped.get(src.uid) }
    // The line boxes belong to the enclosing block. A plain inline
    // wrapper does not have a scroll area for its own half-leading.
    let inline_lines = wrapped is Some({ inline_box: true, .. })
    // Visible and clipped boxes can have scrollWidth > clientWidth even
    // though scrollTop/Left must remain zero. Publish their extent without
    // linking them into the wheel chain or translating any descendants.
    if n.tag != "html" && n.tag != "body" && n.tag != "#text" &&
      s.overflow_x is (Visible | Clip) && s.overflow_y is (Visible | Clip) &&
      !inline_lines && !b.children.is_empty() {
      let w = overflow_end(src, b, true, cache=ends_x) - b.border.left
      let h = overflow_end(src, b, false, cache=ends_y) - b.border.top
      if (w + 0.5).floor() > (client_width + 0.5).floor() ||
        (h + 0.5).floor() > (client_height + 0.5).floor() {
        let passive : ScrollPort = {
          uid,
          parent: None,
          rect: {
            ..outer,
            x: x + b.border.left,
            y: y + b.border.top,
            width: client_width,
            height: client_height,
          },
          x: 0,
          y: 0,
          max_x: (w - client_width).max(0.0),
          max_y: (h - client_height).max(0.0),
          wheel_x: false,
          wheel_y: false,
          stop_x: false,
          stop_y: false,
        }
        self.ports[uid] = passive
        if n.id.contains("#") {
          self.by_id[n.id] = passive
        }
      }
    }
    let power = if !hints.corner_shapes.is_empty() && hints.corner_shapes.get(uid) is Some(p) &&
      effective_radius(n.paint, outer.width, outer.height) > 0 {
      effective_corner_power(p, effective_radius(n.paint, outer.width, outer.height))
    } else { 2.0 }
    if drawn &&
      n.tag != "#text" &&
      s.pointer_events != None &&
      visible.width > 0 &&
      visible.height > 0 {
      self.hits.push((visible, uid, nested, rounded_clip(inherited, outer, n.paint, power)))
    }
    let child_corners = if n.clips_content() && !n.children.is_empty() {
      rounded_clip(inherited, outer, n.paint, power, padding=true)
    } else {
      inherited
    }
    let children = n.children.copy()
    let mut j = 0
    let eliminate = no_marker || info is Some({ no_marker: true, .. })
    // Keep children in DOM order for probe indices. Record wheel hits in
    // the same stacking order used by the display list and pointer clicks.
    fn place_child(i : Int32, source : @node.Node) -> Unit {
      children[i] = visit(
        source,
        b.children[i],
        n.children[i],
        x,
        y,
        dx,
        dy,
        nested,
        child_clip,
        child_corners,
        limit_x,
        limit_y,
        eliminate,
        drawn,
      )
      if drawn &&
        source.dom_id is Some(k) &&
        effects.get(k) is Some({ focus: true, .. }) {
        append_focus_ring(children, children[i])
      }
    }
    let sort = needs_stacking(n.children)
    let positions : Array[(Int32, @node.Node)] = []
    for i, child in n.children {
      // The painter appends a synthetic text leaf containing a copy of
      // the entire item style. It has no layout slot or DOM identity.
      // Suppressing just the glyph would leave the background and border
      // as an extra box in the margin. Visible markers inherit text only.
      if child.id == "#list-marker" {
        let omit = eliminate || s.display is (None | Contents)
        let p = child.paint
        let ink = {
          ..@model.PaintProperties::default(),
          visibility: if omit { Hidden } else { p.visibility },
          color: p.color,
          font_size: p.font_size,
          line_height: p.line_height,
          letter_spacing: p.letter_spacing,
          word_spacing: p.word_spacing,
          font_weight: p.font_weight,
          is_bold: p.is_bold,
          font_family: p.font_family,
        }
        let marker = { ..child, paint: ink }
        children[i] = if omit {
          marker
        } else {
          decimal_marker(
            marker, uid, hints.markers, s.writing_mode == HorizontalTb && s.direction == Ltr,
          )
        }
        continue
      }
      j = matching_child(src, j)
      if j >= src.children.length() || i >= b.children.length() {
        continue
      }
      let source = src.children[j]
      j += 1
      if sort {
        positions.push((i, source))
      } else {
        place_child(i, source)
      }
    }
    if sort {
      positions.sort_by(fn(a, b) {
        let order = compare_layers(n.children[a.0], n.children[b.0])
        if order == 0 {
          a.0.compare(b.0)
        } else {
          order
        }
      })
      for (index, source) in positions {
        place_child(index, source)
      }
    }
    // Split the private paint leaf only after walking the original DOM
    // children. Do not create more scroll targets or duplicate text.
    if wrapped is Some({ lines, .. }) &&
      children is [run] && run.id == "#text" && run.text is Some(_) {
      children.clear()
      for line in lines {
        children.push({ ..run, x: run.x + line.x, y: run.y + line.y,
          width: line.width, height: line.height, text: Some(line.text) })
      }
    }
    // Crater's fixed half-em estimate can discard arbitrary characters
    // before shaping. Preserve the full DOM text and scroll extent. Only
    // the draw command for a single unscrolled label should elide ink.
    let mut ellipsis = false
    if s.text_overflow == Ellipsis && s.white_space == Nowrap &&
      s.overflow_x is (Hidden | Clip | Auto | Scroll) &&
      s.writing_mode == HorizontalTb && s.direction == Ltr &&
      src.children is [leaf] && leaf.id == "#text" && leaf.text is Some(full) &&
      children is [run] && run.id == "#text" &&
      run.paint.letter_spacing.abs() <= 128 && run.paint.word_spacing == 0 &&
      @linux_text.require_grayscale_raster() is Ok(_) {
      let room = n.width - b.border.right - b.padding.right - run.x
      children[0] = if dx > 0 {
        { ..run, text: Some(full) }
      } else {
        ellipsis = true
        { ..run, width: room.max(0.0), text: Some(full) }
      }
    }
    // Only the original single line can reuse the measured baseline.
    // Wrapped fragments and inline boxes resized during layout have
    // their own metrics. A scrolled or elided label keeps its line box.
    let baseline = if wrapped is None && src.dom_id is Some(uid) &&
      hints.normal_lines.get(uid) is Some((height, above)) &&
      children is [run] && run.height == height && run.paint.line_height == height {
      Some(above)
    } else { None }
    let autospace = s.writing_mode == HorizontalTb && hints.spaces_text(src.dom_id)
    if autospace || ellipsis || baseline is Some(_) {
      for i, run in children {
        if run.id == "#text" && run.text is Some(_) {
          let id = "#text:\{hints.placed_text.length()}"
          hints.placed_text[id] = { autospace, ellipsis, baseline }
          children[i] = { ..run, id }
        }
      }
    }
    // Paint and hit test the same client area used by the wheel chain.
    // The normal overflow clip reaches the inner border, so a sticky or
    // full-bleed child could otherwise cover the track. Keep all content
    // (including positive z-index layers) inside a boxless clip. Append
    // scrollbar parts outside it, still under the element's own clip.
    let children = if n.clips_content() && (gutter > 0 || lower > 0) &&
      !children.is_empty() {
      let left = b.border.left + left_gutter
      let top = b.border.top
      [
        @model.PaintNode::new(
          "", "#scroll-clip", 0, 0, 0, 0, @model.PaintProperties::default(), children,
          clip=Rect(
            left~,
            top~,
            right=left + client_width,
            bottom=top + client_height,
          ),
        ),
      ]
    } else {
      children
    }
    if nested.uid == uid && bar is Some(g) {
      if g.vertical &&
        nested.wheel_y &&
        (nested.max_y > 0 || s.overflow_y == Scroll) {
        append_bar(children, nested, g, x, y, s.direction == Rtl, false)
      }
      if g.horizontal &&
        nested.wheel_x &&
        (nested.max_x > 0 || s.overflow_x == Scroll) {
        append_bar(children, nested, g, x, y, false, true)
      }
    }
    let placed = {
      ..n,
      x: x - ox,
      y: y - oy,
      children,
      clip: rect,
      visual_polygon: image_corners(src, n),
    }
    let result = if n.tag == "input" && n.text is Some(value) && s.writing_mode == HorizontalTb {
      place_input_text(placed, b, value)
    } else {
      placed
    }
    if power != 2 || layer {
      let key = (result.id, result.x, result.y)
      match hints.placed_corners.get(key) {
        Some(items) => items.push((result, power, layer))
        None => hints.placed_corners[key] = [(result, power, layer)]
      }
    }
    result
  }
  let result = visit(
    root,
    layout,
    paint,
    -scroll_x,
    -scroll_y,
    0,
    0,
    page,
    viewport,
    None,
    viewport_w + max_x - scroll_x,
    viewport_h + max_y - scroll_y,
    false,
    true,
  )
  self.requested.clear()
  result
}
