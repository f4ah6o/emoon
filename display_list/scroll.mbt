///|
/// Properties missing from the layout engine's style model.
priv struct ScrollStyle {
  focus : Bool
  sticky : Bool
  stop_x : Bool
  stop_y : Bool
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
  sticky_view : LayoutBox
  max_x : Double
  max_y : Double
  // Distance from each minimum to CSSOM zero. A reversed scrollport
  // can have an extra positive pixel after edge rounding.
  origin_x : Double
  origin_y : Double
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
/// Compare CSS inputs, not screen coordinates: normal page scrolling
/// and a viewport resize also move an element's visible rectangle.
#derive(Eq)
priv struct AnchorBox {
  inset : @values.Rect[@values.Dimension]
  transform : @style.Transform
  individual : @style.Transform
  operation : String
  position : @values.Position
  margin : @values.Rect[@values.Dimension]
  width : @values.Dimension
  height : @values.Dimension
  moved : Bool
}

///|
priv struct ScrollState {
  mut ports : Map[Int32, ScrollPort]
  by_id : Map[String, ScrollPort]
  mut native_page : Bool
  mut can_anchor : Bool
  mut anchor_boxes : Map[Int, AnchorBox]
  mut flow_anchor : Bool
  // Overflowing width (when known), height and applied vertical offset
  // before a temporary viewport clamp. Never retain a raw JS request.
  mut resize_y : (Double?, Double, Double)?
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
    can_anchor: false,
    anchor_boxes: Map([]),
    flow_anchor: true,
    resize_y: None,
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
/// Read the already placed tree in front-to-back order. The renderer
/// assigns positive identities to ordinary elements. Reserve -2 for
/// body and -1 for the document element, which have no serialized UID.
pub fn LiveDomLayout::committed_point_targets(
  self : LiveDomLayout,
  x : Double,
  y : Double,
  all : Bool,
) -> Array[Int32] {
  let result = []
  guard x > -0.5 && y > -0.5 &&
    x < self.viewport_w - 0.5 && y < self.viewport_h - 0.5 else { return result }
  guard self.source is Some(source) else { return result }
  let viewport = source.viewport.rect
  // Blink bounds the query by the usable layout width, even when a
  // matching gutter shifts the document origin away from the left edge.
  if x >= viewport.width - 0.5 || y >= viewport.height - 0.5 { return result }
  if source.paint.tag == "html" && source.root.style.display == None {
    return if all { [-1] } else { [] }
  }
  // Blink checks the rounded viewport position, then intersects a CSS
  // pixel at the subpixel query location with the clipped border boxes.
  let left = (x * 64).floor() / 64
  let top = (y * 64).floor() / 64
  let hits = self.scroll.hits
  for i = hits.length() - 1; i >= 0; i = i - 1 {
    let (b, uid, _, corners) = hits[i]
    if left + 1 <= b.x || top + 1 <= b.y ||
      left >= b.x + b.width || top >= b.y + b.height ||
      !inside_corners(corners, left.max(b.x), top.max(b.y)) {
      continue
    }
    // A generated box targets its origin. Do not expose the layout's
    // anonymous nodes or repeat an element already hit through a pseudo.
    if b.tag == "html" { continue }
    let id = if b.tag == "body" { -2 } else if uid == -2 || uid >= 0 {
      uid
    } else { continue }
    if !all { return [id] }
    if !result.contains(id) { result.push(id) }
  }
  result.push(-1)
  result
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
  if self.scroll.resize_y != live.scroll.resize_y { self.dirty = true }
  // The scratch tree can still have the old direction. Preserve the
  // live signed coordinates until the new document clamps them.
  self.set_page_position(live.scroll_x, live.scroll_y)
  self.scroll.resize_y = live.scroll.resize_y
  // Each placement replaces this map. A private layout may read the
  // last frame but must not publish a style change to the live page.
  self.scroll.anchor_boxes = live.scroll.anchor_boxes
  self.scroll.flow_anchor = live.scroll.flow_anchor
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
    let sx = if p.wheel_x { clamp_scroll_axis(p.x + step_x, p.max_x, p.origin_x) } else { p.x }
    let sy = if p.wheel_y { clamp_scroll_axis(p.y + step_y, p.max_y, p.origin_y) } else { p.y }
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
/// The page's client excludes visible bars. Reserved empty gutters
/// affect the layout width but not the root clientWidth.
pub fn LiveDomLayout::committed_viewport_client(
  self : LiveDomLayout,
) -> (Double, Double) {
  if self.source is Some(source) {
    (source.viewport.client_width, source.viewport.client_height)
  } else {
    (self.viewport_w, self.viewport_h)
  }
}

///|
/// Numeric tuples for the renderer. A negative id denotes the viewport.
/// Include hidden ports for JS scrolling and passive overflow for CSSOM
/// measurements. No element names or text cross the boundary.
pub fn LiveDomLayout::scroll_metrics(self : LiveDomLayout) -> Json {
  let rows = []
  self.scroll.ports.each(fn(_, p) {
    let (cw, ch) = if p.uid == -1 {
      self.committed_viewport_client()
    } else {
      (p.rect.width, p.rect.height)
    }
    rows.push(
      Json::array(
        [
          p.uid.to_double(),
          p.x,
          p.y,
          cw,
          ch,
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
  positioned : PositionedOverflow,
  cache? : Map[Int32, Double],
  reverse? : Bool = false,
) -> Double {
  if svg_viewport(node) { return 0.0 }
  // Ancestors and descendants can both ask for their scroll dimensions.
  // Share each axis within a placement, never across reflows.
  if cache is Some(values) && values.get(node.uid) is Some(value) {
    return value
  }
  // Measure all descendants from the same physical side, including
  // embedded boxes whose own inline direction differs from this port.
  let mut end = if reverse {
    match positioned.starts.get(node.uid) {
      Some((left, top)) => if x_axis { b.width - left } else { b.height - top }
      None => 0.0
    }
  } else {
    match positioned.edges.get(node.uid) {
      Some((right, bottom)) => if x_axis { right } else { bottom }
      None => 0.0
    }
  }
  let mut j = 0
  for child in b.children {
    j = matching_child(node, j)
    if j >= node.children.length() {
      break
    }
    let src = node.children[j]
    j += 1
    if src.style.position == Fixed || positioned.bypass.contains(src.uid) {
      continue
    }
    let (dx, dy) = positioned.translation(src, child)
    let a = if x_axis {
      if reverse { b.width - child.x - dx - child.width } else { child.x + dx }
    } else {
      if reverse { b.height - child.y - dy - child.height } else { child.y + dy }
    }
    // Visible overflow propagates border edges. Margins participate only
    // in the containing flow, never in a passive element's own extent.
    end = end.max(a + (if x_axis { child.width } else { child.height }))
    // The line box (including the font descent) may overflow a fixed-height
    // parent even when the only image fits. Ordinary trailing block margins
    // still do not extend passive scroll bounds.
    if !x_axis && !reverse && single_image_line(node, src) {
      end = end.max(a + child.height + child.margin.bottom)
    }
    if (if x_axis { child.overflow_x } else { child.overflow_y }) == Visible &&
      !child.children.is_empty() {
      end = end.max(a + overflow_end(src, child, x_axis, positioned, cache?, reverse~))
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
  guard s.display is (Grid | InlineGrid) && s.writing_mode == HorizontalTb else { return None }
  let tracks = if horizontal { s.grid_template_columns } else { s.grid_template_rows }
  let align = if horizontal { s.justify_content } else { s.align_content }
  guard !tracks.is_empty() && align is (Start | FlexStart | Stretch | Left | Right | Center | End | FlexEnd) else {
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
  let reversed = horizontal && scrolls_left(s)
  let start = if reversed { b.border.right + b.padding.right }
    else if horizontal { b.border.left + b.padding.left } else { b.border.top + b.padding.top }
  let available = if horizontal {
    b.width - b.border.left - b.padding.left - b.border.right - b.padding.right
  } else {
    b.height - start - b.border.bottom - b.padding.bottom
  }
  let offset = match align {
    Center => (available - size) / 2.0
    End | FlexEnd => available - size
    Left if reversed => available - size
    Right if horizontal && !reversed => available - size
    _ => 0.0
  }
  Some(start + offset + size)
}

///|
fn flow_end(
  src : @node.Node,
  b : @core_layout.Layout,
  horizontal : Bool,
  reverse? : Bool = false,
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
    // Crater has already applied transform:translate() to the visual
    // coordinates. An in-flow box still occupies its pre-transform area
    // when it moves toward the start of the scrollport.
    let delta = if idx < src.children.length() {
      let style = src.children[idx].style
      let transform = style.transform
      if horizontal {
        let width = (b.width - b.border.left - b.border.right - b.padding.left - b.padding.right).max(0.0)
        transform.compute_translate_x(child.width) +
          relative_inline_delta(style, width, scrolls_left(src.style))
      } else {
        let height = (b.height - b.border.top - b.border.bottom - b.padding.top - b.padding.bottom).max(0.0)
        transform.compute_translate_y(child.height) + relative_block_delta(style, height)
      }
    } else { 0.0 }
    let edge = if horizontal {
      if reverse { b.width - child.x + delta + child.margin.left }
      else { child.x - delta + child.width + child.margin.right }
    } else {
      if reverse { b.height - child.y + delta + child.margin.top }
      else { child.y - delta + child.height + child.margin.bottom }
    }
    flow = flow.max(edge)
  }
  flow
}

///|
// At scale one Chromium exposes pixel scroll ranges. A fractional
// difference can cross a rounding boundary, or both edges can round
// to the same pixel. Keep the underlying client and paint boxes intact.
fn scroll_range(client : Double, extent : Double) -> Double {
  ((extent + 0.5).floor() - (client + 0.5).floor()).max(0.0)
}

///|
// CSSOM sizes round the two edges independently. The origin of a
// reversed axis only advances by complete pixels of overflow. For
// example, 68.5px of overflow in a 149px port gives [-68, 1].
fn scroll_axis_limits(client : Double, extent : Double, reverse : Bool) -> (Double, Double) {
  let span = scroll_range(client, extent)
  let origin = if reverse { (extent - client).floor().max(0.0).min(span) } else { 0.0 }
  (span, origin)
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
  positioned : PositionedOverflow,
  cache? : Map[Int32, Double],
) -> (Double, Double) {
  if svg_viewport(src) { return (0.0, 0.0) }
  let reverse = if horizontal { reverse_scroll_x(src.style) } else { reverse_scroll_y(src.style) }
  let flow = flow_end(src, b, horizontal, reverse~)
  let size = if horizontal { b.width } else { b.height }
  let trailing = if horizontal {
    if reverse { b.padding.left + b.border.left } else { b.padding.right + b.border.right }
  } else {
    if reverse { b.padding.top + b.border.top } else { b.padding.bottom + b.border.bottom }
  }
  let padded = flow + trailing - size
  let start = if reverse { size - origin - client } else { origin }
  let visible = overflow_end(src, b, horizontal, positioned, cache?, reverse~) - start
  scroll_axis_limits(client, (client + padded).max(visible), reverse)
}

///|
fn place_sticky(
  start : Double,
  size : Double,
  lower : Double,
  client : Double,
  begin : Double,
  end : Double,
  before : @values.Dimension,
  after : @values.Dimension,
) -> Double {
  // A constraint can only move the box toward the requested edge.
  // If the containing block is smaller than the sticky box, keep its
  // normal position rather than snapping past the other edge.
  let mut out = start
  if scroll_length(after, client) is Some(px) {
    out = out.min((lower + client - size - px).max(begin))
  }
  if scroll_length(before, client) is Some(px) {
    out = out.max((lower + px).min(end - size))
  }
  out
}

///|
// Overflow between a positioned descendant and its containing block
// neither clips nor scrolls the descendant. Remember the input chain
// at that block and undo only the intervening scroll translations.
// A clip-path is independent of overflow: its established clip survives.
priv struct PositionSpace {
  port : ScrollPort
  clip : LayoutBox
  corners : CornerClip?
  paint_corners : CornerClip?
  dx : Double
  dy : Double
}

///|
fn PositionSpace::through(
  self : PositionSpace,
  dx : Double,
  dy : Double,
  path : LayoutBox?,
) -> PositionSpace {
  if dx == 0 && dy == 0 && path is None { return self }
  {
    ..self,
    dx: self.dx + dx,
    dy: self.dy + dy,
    clip: path.unwrap_or(self.clip),
  }
}

///|
// Each positioned subtree is painted as a unit. Auto-positioned
// ancestors keep their normal children but let deeper levels join
// the surrounding context. Do not move the underlying DOM or layout.
priv struct PaintLevel {
  z : Int
  order : Int
  mut node : @model.PaintNode
  ox : Double
  oy : Double
  clip : LayoutBox
  corners : CornerClip?
  paint_corners : CornerClip?
  focus : Bool
  levels : Array[PaintLevel]
  mut next : Int
  mut first : Bool
  mut body_in_flow : Bool
  // Viewport area of the mask on the nearest enclosing context.
  mut mask_paint : LayoutBox?
  hits : Array[(LayoutBox, Int32, ScrollPort, CornerClip?)]
}

///|
fn PaintLevel::new(
  node : @model.PaintNode,
  ox : Double,
  oy : Double,
  clip : LayoutBox,
  corners : CornerClip?,
  paint_corners : CornerClip?,
  z : Int,
  order : Int,
  focus : Bool,
) -> PaintLevel {
  { node, ox, oy, clip, corners, paint_corners, z, order, focus,
    levels: [], next: 0, first: false, body_in_flow: false, mask_paint: None, hits: [] }
}

///|
// The owner's own background is behind negative levels. In-flow
// descendants lie between those and auto, zero and positive levels.
// Draw and click traversal consume exactly this same ordered list.
fn PaintLevel::order_hits(self : PaintLevel, scroll : ScrollState) -> Unit {
  if self.levels.length() > 1 {
    self.levels.sort_by(fn(a, b) {
      if a.z == b.z { a.order.compare(b.order) } else { a.z.compare(b.z) }
    })
  }
  if self.first { scroll.hits.push(self.hits[0]) }
  for child in self.levels {
    if child.z >= 0 { break }
    child.order_hits(scroll)
  }
  for i, hit in self.hits {
    if i != 0 || !self.first { scroll.hits.push(hit) }
  }
  for child in self.levels {
    if child.z >= 0 { child.order_hits(scroll) }
  }
  self.hits.clear()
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
  view : PageViewport,
  scroll_x : Double,
  scroll_y : Double,
  effects : Map[Int32, ScrollStyle],
  gutters : Map[Int32, ScrollbarGutter],
  hints : TextLayoutHints,
  reveal : ScrollReveal?,
) -> @model.PaintNode {
  hints.placed_corners.clear()
  hints.placed_text.clear()
  let old = self.ports
  let previous = self.anchor_boxes
  self.anchor_boxes = Map([])
  self.ports = Map([])
  self.by_id.clear()
  self.hits.clear()
  self.bounds.clear()
  let viewport = view.rect
  let viewport_w = viewport.width
  let viewport_h = viewport.height
  let body_overflow = view.propagate
  let out_of_flow = hints.positioned_overflow
  let ends_x = view.ends_x
  let starts_x = view.starts_x
  let ends_y = view.ends_y
  let starts_y : Map[Int, Double] = Map([])
  let max_x = view.max_x
  let origin_x = view.origin_x
  let max_y = view.max_y
  let (scroll_x, scroll_y) = if self.requested.contains(-1) || self.native_page {
    self.native_page = true
    let (sx, sy) = self.requested.get(-1).unwrap_or((scroll_x, scroll_y))
    let x = clamp_scroll_axis(sx, max_x, origin_x)
    let mut y = sy.max(0.0).min(max_y)
    if self.resize_y is Some((width, height, previous)) {
      // A synchronous resize listener may publish the clamped scratch
      // result. Keep the anchor for that result only. Compare widths
      // only when overflow exposes the content extent on both layouts.
      let restored = previous.min(max_y)
      let same_width = width is None || max_x == 0 || width == Some(viewport_w + max_x)
      if hints.page_anchor && max_y > 0 && viewport_h + max_y == height && same_width &&
        (!self.requested.contains(-1) || (x == clamp_scroll_axis(scroll_x, max_x, origin_x) && y == restored)) {
        y = restored
        if y == previous { self.resize_y = None }
      } else {
        self.resize_y = None
      }
    }
    (x, y)
  } else {
    (scroll_x, scroll_y)
  }
  let page : ScrollPort = {
    uid: -1,
    parent: None,
    rect: viewport,
    sticky_view: viewport,
    max_x,
    max_y,
    origin_x,
    origin_y: 0.0,
    wheel_x: view.wheel_x,
    wheel_y: view.wheel_y,
    stop_x: false,
    stop_y: false,
    x: scroll_x,
    y: scroll_y,
  }
  self.ports[-1] = page
  // Crater normally starts the paint tree at the body. The missing HTML
  // border box spans the viewport width and the body's flow, not all of
  // the overflowing content that contributes to scrollWidth/scrollHeight.
  if reveal is Some(query) && query.uid == -1 && paint.tag == "body" {
    let document = {
      ..viewport,
      x: -scroll_x,
      y: -scroll_y,
      height: hints.document_height.unwrap_or(
        layout.y + layout.height + layout.margin.bottom,
      ),
    }
    query.place(document, scrolls_left(root.style), page, false, hints)
  }
  let mut serial = -2
  let base = PaintLevel::new(paint, -scroll_x, -scroll_y, viewport, None, None, 0, 0, false)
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
    flow_hit : LayoutBox?,
    absolute_space : PositionSpace,
    fixed_space : PositionSpace,
    ancestors : CornerClip?,
    limits : LayoutBox,
    no_marker : Bool,
    in_fixed : Bool,
    paint_corners : CornerClip?,
    group : PaintLevel,
    scope : PaintLevel,
    item : Bool,
  ) -> @model.PaintNode {
    let s = src.style
    let n = if src.uid == root.uid || (body_overflow && n.tag == "body") {
      { ..n, overflow_x: Visible, overflow_y: Visible }
    } else { n }
    let uid = src.dom_id.unwrap_or(serial)
    serial -= 1
    let info = effects.get(uid)
    let fixed = s.position == Fixed
    let absolute = s.position == Absolute
    let space = if fixed || (absolute && hints.local_fixed.contains(src.uid)) {
      fixed_space
    } else { absolute_space }
    let port = if absolute || fixed { space.port } else { port }
    let ancestors = if absolute || fixed { space.corners } else { ancestors }
    let paint_corners = if absolute || fixed { space.paint_corners } else { paint_corners }
    let inset = if info is Some({ sticky: true, .. }) {
      hints.sticky_insets.get(uid).unwrap_or(s.inset)
    } else { s.inset }
    if hints.live_anchors.get(uid) is Some(operation) &&
      !(s.display is (None | Contents)) {
      // An inset or transform edit on an existing positioned box
      // suppresses restoration. Keep it across paint-only changes.
      // A fresh box, a size change or removal starts a new history.
      let moved = if previous.get(uid) is Some(last) &&
        last.position == s.position && last.margin == s.margin &&
        last.width == s.width && last.height == s.height &&
        last.operation.is_empty() == operation.is_empty() {
        last.moved || last.inset != inset || last.transform != s.transform ||
          last.individual != s.individual_transform || last.operation != operation
      } else { false }
      self.anchor_boxes[uid] = {
        inset, transform: s.transform, individual: s.individual_transform,
        operation, position: s.position, margin: s.margin,
        width: s.width, height: s.height, moved,
      }
    }
    let mut x = ox + n.x - delta_x
    let mut y = oy + n.y - delta_y
    if fixed {
      // Fixed boxes use the viewport origin, including a mirrored stable
      // scrollbar slot, and ignore the document's scroll displacement.
      x = viewport.x + n.x
      y = viewport.y + n.y
    } else if absolute {
      x += space.dx
      y += space.dy
    }
    if info is Some(effect) {
      if effect.sticky {
        x = place_sticky(
          x,
          n.width,
          port.sticky_view.x,
          port.sticky_view.width,
          limits.x + b.margin.left,
          limits.x + limits.width - b.margin.right,
          inset.left,
          inset.right,
        )
        y = place_sticky(
          y,
          n.height,
          port.sticky_view.y,
          port.sticky_view.height,
          limits.y + b.margin.top,
          limits.y + limits.height - b.margin.bottom,
          inset.top,
          inset.bottom,
        )
      }
    }
    let (tx, ty) = hints.positioned_overflow.translation(src, b)
    x += tx
    y += ty
    let outer : LayoutBox = {
      id: "",
      tag: n.tag,
      x,
      y,
      width: n.width,
      height: n.height,
    }
    if reveal is Some(query) && query.targets(uid, n.tag) && n.tag != "#text" &&
      !fixed && !(s.display is (None | Contents)) {
      query.place(outer, scrolls_left(s), port, in_fixed, hints)
    }
    let bar = gutters.get(uid)
    let gutter = if bar is Some(g) && g.vertical { g.width } else { 0.0 }
    let lower = if bar is Some(g) && g.horizontal { g.height } else { 0.0 }
    let both = bar is Some({ both: true, .. })
    let left_gutter = if both || s.direction == Rtl { gutter } else { 0.0 }
    let reverse_x = reverse_scroll_x(s)
    let reverse_y = reverse_scroll_y(s)
    let horizontal_ends = if reverse_x { starts_x } else { ends_x }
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
    let effect = if s.display == Contents { None } else { hints.layers.get(uid) }
    let rect = match info {
      Some(e) => inset_rect(e.clip, n.width, n.height).unwrap_or(n.clip)
      None => n.clip
    }
    // For masked elements Blink bounds hit tests by the border box.
    // A smaller padding/content mask changes paint only.
    let mask = match effect {
      Some(h) => h.mask_area
      None => None
    }
    let rect : @values.ClipRect = if mask is Some({ bounded: true, .. }) {
      match rect {
        Auto => Rect(top=0, right=n.width, bottom=n.height, left=0)
        Rect(top~, right~, bottom~, left~) =>
          Rect(top=top.max(0), right=right.min(n.width),
               bottom=bottom.min(n.height), left=left.max(0))
      }
    } else { rect }
    let parent_clip = if fixed || absolute { space.clip } else { clip }
    let input_clip = clipped_to(parent_clip, rect, x, y)
    let layer = ancestors is Some({ shaped: true, .. }) &&
      (s.position != Static || n.paint.opacity < 1 || !s.transform.is_none())
    let inherited = if fixed { None } else if layer { layer_hit_clip(ancestors) } else { ancestors }
    // Opacity changes compositing, not pointer targeting. Visibility is
    // inherited in the computed style and a child can override it.
    let box_visible = n.paint.visibility is Visible
    // A positioned element with z-index:auto moves in front of later
    // normal flow but does not trap its own positioned descendants.
    // Layout, scroll chaining, clip ancestry and probe order stay local.
    let positioned = s.position != Static || info is Some({ sticky: true, .. })
    let indexed = (positioned || item) && n.paint.z_index is Value(_)
    let contains_fixed = establishes_fixed_box(src, hints)
    let isolated = indexed || fixed || info is Some({ sticky: true, .. }) ||
      rect is Rect(..) || n.paint.opacity < 1 ||
      contains_fixed || effect is Some({ isolated: true, .. }) ||
      ((positioned || item) && effect is Some({ z_change: true, .. }))
    let raised = src.uid != root.uid && n.tag != "#text" &&
      (positioned || isolated || effect is Some({ promoted: true, .. }))
    let flow_hit = if raised { None } else { flow_hit }
    let hit_clip = match flow_hit {
      Some(area) => clipped_to(area, rect, x, y)
      None => input_clip
    }
    let visible = intersect_clip(outer, hit_clip)
    let group = if raised {
      let paint_area = match scope.mask_paint {
        Some(area) => intersect_clip(parent_clip, area)
        None => parent_clip
      }
      let level = PaintLevel::new(
        n, ox, oy, paint_area, if fixed { None } else { ancestors },
        if fixed { None } else { paint_corners },
        if indexed { n.paint.z_index_value() } else { 0 },
        scope.levels.length(), info is Some({ focus: true, .. }),
      )
      level.mask_paint = scope.mask_paint
      scope.levels.push(level)
      level
    } else { group }
    let scope = if raised && isolated { group } else { scope }
    let mut nested = if fixed { page } else { port }
    let mut dx = 0.0
    let mut dy = 0.0
    let mut child_clip = input_clip
    // A sticky child is bounded by the content edges of its containing
    // block. The scrollport itself remains fixed as its content moves.
    let content : LayoutBox = {
      ..outer,
      x: x + b.border.left + b.padding.left,
      y: y + b.border.top + b.padding.top,
      width: (inner_w - b.padding.left - b.padding.right).max(0.0),
      height: (inner_h - b.padding.top - b.padding.bottom).max(0.0),
    }
    let mut child_limits = content
    let mut mask_rect = rect
    // The border clip is already in the input path. Keep tighter
    // image bounds separate so a hit can still reach an unpainted edge.
    if mask is Some({ horizontal, vertical, .. }) &&
      (horizontal is Some(_) || vertical is Some(_)) {
      fn bounds(box : MaskBox?) -> LayoutBox {
        match box {
          Some(Content) => content
          Some(Padding) => { ..outer, x: x + b.border.left, y: y + b.border.top,
            width: inner_w.max(0.0), height: inner_h.max(0.0) }
          Some(Border) => outer
          None => input_clip
        }
      }
      let across = bounds(horizontal)
      let down = bounds(vertical)
      let painted = intersect_clip({ ..across, y: down.y, height: down.height }, input_clip)
      let area = match group.mask_paint {
        Some(parent) => intersect_clip(painted, parent)
        None => painted
      }
      group.mask_paint = Some(area)
      mask_rect = Rect(
        left=area.x - x, top=area.y - y,
        right=area.x + area.width - x, bottom=area.y + area.height - y,
      )
    }
    let mut child_hit = flow_hit.map(_ => hit_clip)
    if n.clips_content() {
      let client : LayoutBox = {
        ..outer,
        x: x + b.border.left + left_gutter,
        y: y + b.border.top,
        width: client_width,
        height: client_height,
      }
      child_clip = intersect_clip(client, input_clip)
      child_hit = if effect is Some({ paint_clip: true, .. }) &&
        s.overflow_x == Clip && s.overflow_y == Clip {
        Some(visible)
      } else {
        child_hit.map(area => intersect_clip(client, area))
      }
      if n.tag != "html" &&
        n.tag != "body" &&
        (
          s.overflow_x is (Auto | Scroll | Hidden) ||
          s.overflow_y is (Auto | Scroll | Hidden)
        ) {
        let (mx, ox) = if s.overflow_x == Clip {
          (0.0, 0.0)
        } else {
          scroll_limit(src, b, true, client.width, client.x - x, out_of_flow, cache=horizontal_ends)
        }
        let (my, oy) = if s.overflow_y == Clip {
          (0.0, 0.0)
        } else {
          let vertical_ends = if reverse_y { starts_y } else { ends_y }
          scroll_limit(src, b, false, client.height, client.y - y, out_of_flow, cache=vertical_ends)
        }
        let (prev_x, prev_y) = match self.requested.get(uid) {
          Some(req) => req
          None =>
            match old.get(uid) {
              Some(p) => (p.x, p.y)
              None => (0.0, 0.0)
            }
        }
        dx = clamp_scroll_axis(prev_x, mx, ox)
        dy = clamp_scroll_axis(prev_y, my, oy)
        nested = {
          uid,
          parent: Some(nested),
          rect: client,
          sticky_view: content,
          max_x: mx,
          max_y: my,
          origin_x: ox,
          origin_y: oy,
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
        child_limits = {
          ..content,
          x: content.x - dx - ox,
          y: content.y - dy - oy,
          width: content.width + mx, height: content.height + my,
        }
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
      let w = overflow_end(src, b, true, out_of_flow, cache=horizontal_ends, reverse=reverse_x) -
        (if reverse_x { b.border.right } else { b.border.left })
      let h = overflow_end(src, b, false, out_of_flow, cache=ends_y) - b.border.top
      if (w + 0.5).floor() > (client_width + 0.5).floor() ||
        (h + 0.5).floor() > (client_height + 0.5).floor() {
        let passive : ScrollPort = {
          uid,
          sticky_view: content,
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
          origin_x: 0.0,
          origin_y: 0.0,
          max_x: scroll_range(client_width, w),
          max_y: scroll_range(client_height, h),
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
    let origin = if hints.pseudo_hosts.is_empty() { None } else { hints.pseudo_hosts.get(src.uid) }
    if box_visible &&
      n.tag != "#text" &&
      s.pointer_events != None &&
      visible.width > 0 &&
      visible.height > 0 {
      // The paint tree can start at BODY without an HTML node. Keep
      // the ordinary body's input surface above negative levels, even
      // when its background was propagated to the document canvas.
      if n.tag == "body" && !isolated { base.body_in_flow = true }
      if raised || (src.uid == root.uid && !base.body_in_flow) {
        group.first = true
      }
      let target = if origin is Some((_, id)) { id } else { uid }
      group.hits.push((visible, target, nested, rounded_clip(inherited, outer, n.paint, power)))
    }
    let child_corners = if n.clips_content() && !n.children.is_empty() {
      rounded_clip(inherited, outer, n.paint, power, padding=true)
    } else {
      inherited
    }
    let paint_corners = if fixed { None } else { paint_corners }
    let child_paint = if physical_equal(inherited, paint_corners) {
      child_corners
    } else if n.clips_content() && !n.children.is_empty() {
      rounded_clip(paint_corners, outer, n.paint, power, padding=true)
    } else { paint_corners }
    // A transform establishes both containing blocks. A relative
    // intermediary owns absolute descendants but not local fixed ones.
    let path = if rect is Rect(..) { Some(input_clip) } else { None }
    // Preserve the SVG's local viewport for offset shapes. They must
    // not jump across the scroller just because the layout is absolute.
    let absolute_space = if (positioned || contains_fixed || svg_viewport(src)) &&
      s.display != Contents {
      PositionSpace::{
        port: nested, clip: child_clip, corners: child_corners,
        paint_corners: child_paint, dx: 0, dy: 0,
      }
    } else {
      absolute_space.through(dx, dy, path)
    }
    let fixed_space = if contains_fixed { absolute_space } else {
      fixed_space.through(dx, dy, path)
    }
    // A no-clip mask bounds ordinary in-flow contents, while promoted
    // descendants paint in their own layer outside this box.
    if mask is Some({ bounded: false, .. }) {
      child_hit = Some(intersect_clip(visible, child_clip))
    }
    let children = n.children.copy()
    let mut j = 0
    let eliminate = no_marker || info is Some({ no_marker: true, .. })
    // Visit in document order, including equal-level tie breakers.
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
        child_hit,
        absolute_space,
        fixed_space,
        child_corners,
        child_limits,
        eliminate,
        in_fixed || fixed,
        child_paint,
        group,
        scope,
        s.display is (Flex | InlineFlex | Grid | InlineGrid),
      )
      if source.dom_id is Some(k) &&
        effects.get(k) is Some({ focus: true, .. }) &&
        !hints.placed_corner(children[i]).raised {
        append_focus_ring(children, children[i])
      }
    }
    for i, child in n.children {
      // The painter appends a synthetic text leaf containing a copy of
      // the entire item style. It has no layout slot or DOM identity.
      // Suppressing just the glyph would leave the background and border
      // as an extra box in the margin. Visible markers inherit text only.
      if child.id == "#list-marker" {
        let omit = eliminate || !box_visible || s.display is (None | Contents)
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
      place_child(i, source)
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
    let children = if mask is Some({ bounded: false, .. }) && !children.is_empty() {
      [
        @model.PaintNode::new(
          "", "#mask-flow", 0, 0, 0, 0, @model.PaintProperties::default(), children,
          clip=Rect(left=0, top=0, right=n.width, bottom=n.height),
        ),
      ]
    } else { children }
    if box_visible && nested.uid == uid && bar is Some(g) {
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
    let paint = if n.tag == "button" && hints.button_edges.get(uid) is Some(edge) {
      button_paint(n.paint, edge)
    } else { n.paint }
    let placed = {
      ..n,
      paint,
      x: x - ox,
      y: y - oy,
      children,
      clip: mask_rect,
      visual_polygon: image_corners(src, n),
    }
    let result = if box_visible && n.tag == "input" &&
      n.text is Some(value) && s.writing_mode == HorizontalTb {
      place_input_text(placed, b, value)
    } else {
      placed
    }
    if raised { group.node = result }
    let hit_area = if flow_hit is Some(_) || group.mask_paint is Some(_) {
      Some(visible)
    } else { None }
    if power != 2 || layer || fixed || raised || origin is Some(_) || hit_area is Some(_) {
      let placement : PlacedBox = {
        power, layer, fixed, raised, hit_area, pseudo_host: origin.map(host => host.0),
      }
      let key = (result.id, result.x, result.y)
      match hints.placed_corners.get(key) {
        Some(items) => items.push((result, placement))
        None => hints.placed_corners[key] = [(result, placement)]
      }
    }
    result
  }
  let initial : PositionSpace = {
    port: page, clip: viewport, corners: None, paint_corners: None, dx: 0, dy: 0,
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
    initial,
    initial,
    None,
    { ..viewport, x: viewport.x - scroll_x - origin_x, y: -scroll_y,
      width: viewport_w + max_x, height: viewport_h + max_y },
    false,
    false,
    None,
    base,
    base,
    false,
  )
  base.order_hits(self)
  hints.paint_order = Some(base)
  // Choose on the original viewport. A clamp can expose other boxes,
  // but they must not take over an active restoration. An edit to the
  // anchor configuration while clamped invalidates that restoration.
  let mut eligible = hints.flow_anchor
  if self.resize_y is Some(_) {
    eligible = self.flow_anchor == hints.flow_anchor && previous == self.anchor_boxes
  } else {
    let mut end = hints.anchor_order.length()
    for i, (id, limit) in hints.anchor_order {
      if i >= end { break }
      guard self.bounds.get(id) is Some(b) else { continue }
      let box = intersect_clip(b.border, viewport)
      if box.width <= 0 || box.height <= 0 { continue }
      eligible = !(self.anchor_boxes.get(id) is Some({ moved: true, .. }))
      if !eligible || (box.width == b.border.width && box.height == b.border.height) {
        break
      }
      // A partially visible ancestor may have a better anchor inside it.
      end = limit
    }
  }
  self.flow_anchor = hints.flow_anchor
  self.can_anchor = hints.page_anchor && eligible
  if !self.can_anchor { self.resize_y = None }
  self.requested.clear()
  result
}

///|
fn scrolls_left(style : @style.Style) -> Bool {
  style.writing_mode == HorizontalTb && style.direction == Rtl
}

///|
// CSSOM offsets are signed. The span exposed by scrollWidth or
// scrollHeight remains positive on both normal and reversed axes.
fn clamp_scroll_axis(value : Double, span : Double, origin : Double) -> Double {
  value.max(-origin).min(span - origin)
}

///|
// A reversed main axis moves the flex origin to the opposite edge.
// wrap-reverse does the same for the cross axis. These origins only
// affect actual scrollers, not the overflow exposed by passive boxes.
fn reverse_scroll_x(s : @style.Style) -> Bool {
  let flipped = s.writing_mode == HorizontalTb && s.display is (Flex | InlineFlex) &&
    s.overflow_x is (Hidden | Auto | Scroll) &&
    (s.flex_direction == RowReverse ||
      (s.flex_direction is (Column | ColumnReverse) && s.flex_wrap == WrapReverse))
  scrolls_left(s) != flipped
}

///|
fn reverse_scroll_y(s : @style.Style) -> Bool {
  s.writing_mode == HorizontalTb && s.display is (Flex | InlineFlex) &&
  s.overflow_y is (Hidden | Auto | Scroll) &&
  (s.flex_direction == ColumnReverse ||
    (s.flex_direction is (Row | RowReverse) && s.flex_wrap == WrapReverse))
}

///|
fn relative_block_delta(s : @style.Style, height : Double) -> Double {
  if s.position != Relative { return 0.0 }
  scroll_length(s.inset.top, height).unwrap_or(-scroll_length(s.inset.bottom, height).unwrap_or(0.0))
}

///|
fn relative_inline_delta(s : @style.Style, width : Double, rtl : Bool) -> Double {
  if s.position != Relative { return 0.0 }
  let left = scroll_length(s.inset.left, width)
  let right = scroll_length(s.inset.right, width)
  if rtl && right is Some(px) { -px } else { left.unwrap_or(-right.unwrap_or(0.0)) }
}

///|
// In normal horizontal block flow the inline end absorbs an
// over-constrained margin. Restore the inline start after Crater's
// scrollable-overflow alignment, including negative relative offsets.
fn align_horizontal_block(
  parent : @core_layout.Layout,
  child : @node.Node,
  box : @core_layout.Layout,
  rtl : Bool,
) -> @core_layout.Layout {
  let s = child.style
  guard s.position is (Static | Relative) &&
    s.display is (Block | Flex | Grid | FlowRoot) && s.float == None &&
    s.writing_mode == HorizontalTb else { return box }
  let left = parent.border.left + parent.padding.left
  let right = parent.width - parent.border.right - parent.padding.right
  let width = (right - left).max(0.0)
  if (s.margin.left is Auto || s.margin.right is Auto) &&
     box.width + box.margin.left + box.margin.right <= width {
    return box
  }
  let relative = relative_inline_delta(s, width, rtl)
  if !rtl && relative >= 0 { return box }
  let start = if rtl { right - box.margin.right - box.width } else { left + box.margin.left }
  let x = start + relative + s.transform.compute_translate_x(box.width)
  if x == box.x { box } else { { ..box, x, } }
}

///|
// Fixed RTL tracks are numbered from the right. Compute their physical
// left edges from the same track extent used for overflow. Leave intrinsic
// tracks, mixed placement and spans to the original grid layout.
fn rtl_grid_columns(
  src : @node.Node,
  box : @core_layout.Layout,
) -> Array[(Double, Double)]? {
  let s = src.style
  guard scrolls_left(s) && s.display is (Grid | InlineGrid) &&
    grid_flow_end(src, box, true) is Some(end) &&
    !src.children.any(fn(n) { n.style.order != 0 }) else { return None }
  let columns = s.grid_template_columns
  let gap = scroll_length(s.column_gap, 0.0).unwrap_or(0.0)
  let mut left = box.width - end
  let result = Array::make(columns.length(), (0.0, 0.0))
  for i in 0..<columns.length() {
    guard columns[columns.length()-1-i] is Length(size) else { return None }
    result[columns.length()-1-i] = (left, size)
    left = left + size + gap
  }
  Some(result)
}

///|
fn align_rtl_grid_item(
  parent : @style.Style,
  s : @style.Style,
  box : @core_layout.Layout,
  columns : Array[(Double, Double)],
  index : Int,
) -> @core_layout.Layout {
  guard s.position is (Static | Relative) && s.writing_mode == HorizontalTb else { return box }
  let column = match s.grid_column.start {
    Line(i) => i - 1
    Auto if parent.grid_auto_flow is (Row | RowDense) => index % columns.length()
    Auto => index / parent.grid_template_rows.length().max(1)
    _ => return box
  }
  guard columns.get(column) is Some((left, width)) else { return box }
  let ml = scroll_length(s.margin.left, width).unwrap_or(0.0)
  let mr = scroll_length(s.margin.right, width).unwrap_or(0.0)
  let room = width - box.width - ml - mr
  let align = match s.justify_self {
    Start | Stretch => @values.Alignment::Start
    Center => Center
    End => End
    Auto => parent.justify_items
    _ => return box
  }
  let offset = if s.margin.left is Auto || s.margin.right is Auto {
    if room < 0 || !(s.margin.right is Auto) { room }
    else if s.margin.left is Auto { room / 2 } else { 0.0 }
  } else {
    match align {
      End | FlexEnd | Left => 0.0
      Center => room / 2
      _ => room
    }
  }
  let x = left + ml + offset + relative_inline_delta(s, width, true) +
    s.transform.compute_translate_x(box.width)
  if x == box.x { box } else { { ..box, x, } }
}
