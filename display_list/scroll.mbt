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
  self.set_scroll(live.scroll_x, live.scroll_y)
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
  positioned : PositionedOverflow,
  cache? : Map[Int32, Double],
) -> Double {
  if svg_viewport(node) { return 0.0 }
  // Ancestors and descendants can both ask for their scroll dimensions.
  // Share each axis within a placement, never across reflows.
  if cache is Some(values) && values.get(node.uid) is Some(value) {
    return value
  }
  let mut end = match positioned.edges.get(node.uid) {
    Some((right, bottom)) => if x_axis { right } else { bottom }
    None => 0.0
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
    let a = if x_axis { child.x + dx } else { child.y + dy }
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
      end = end.max(a + overflow_end(src, child, x_axis, positioned, cache?))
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
    // Crater has already applied transform:translate() to the visual
    // coordinates. An in-flow box still occupies its pre-transform area
    // when it moves toward the start of the scrollport.
    let delta = if idx < src.children.length() {
      let transform = src.children[idx].style.transform
      if horizontal { transform.compute_translate_x(child.width) } else {
        transform.compute_translate_y(child.height)
      }
    } else { 0.0 }
    let edge = if horizontal {
      child.x - delta + child.width + child.margin.right
    } else {
      child.y - delta + child.height + child.margin.bottom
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
) -> Double {
  if svg_viewport(src) { return 0.0 }
  let flow = flow_end(src, b, horizontal)
  let padded = if horizontal {
    flow + b.padding.right + b.border.right - b.width
  } else {
    flow + b.padding.bottom + b.border.bottom - b.height
  }
  let visible = overflow_end(src, b, horizontal, positioned, cache?) - origin
  scroll_range(client, (client + padded).max(visible))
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
    levels: [], next: 0, first: false, body_in_flow: false, hits: [] }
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
  viewport_w : Double,
  viewport_h : Double,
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
  // If both axes of html are visible, body overflow applies to the
  // viewport. Clipping the body again hides its overflowing descendants
  // and incorrectly shortens the document's scroll range.
  let body_overflow = paint.tag == "html" && root_x == Visible && root_y == Visible
  if body_overflow {
    for child in root.children {
      if child.id == "body" ||
        child.id.has_prefix("body.") ||
        child.id.has_prefix("body#") {
        root_x = child.style.overflow_x
        root_y = child.style.overflow_y
      }
    }
  }
  let layout = if body_overflow && layout.children is [b] &&
    paint.children is [child] && child.tag == "body" &&
    (b.overflow_x != Visible || b.overflow_y != Visible) {
    { ..layout, children: [{ ..b, overflow_x: Visible, overflow_y: Visible }] }
  } else { layout }
  let out_of_flow = hints.positioned_overflow
  let ends_x : Map[Int32, Double] = Map([])
  let ends_y : Map[Int32, Double] = Map([])
  let end_x = layout.width.max(flow_end(root, layout, true))
    .max(overflow_end(root, layout, true, out_of_flow, cache=ends_x))
  let max_x = scroll_range(viewport_w, layout.x + end_x)
  // Crater expands a viewport-height body to cover *all* descendants,
  // even the ones in clipped flex panes. Start at the declared minimum
  // instead, then add only overflow which reaches the viewport.
  let body_min = scroll_length(root.style.min_height, viewport_h).unwrap_or(0.0)
  let declared = scroll_length(root.style.height, viewport_h)
    .unwrap_or(0.0)
    .max(body_min)
  // A descendant that overflows a shorter document contributes its
  // border edge. Trailing root padding and margin follow normal flow
  // only, not the furthest overflowing descendant.
  let overflow_y = layout.y + overflow_end(root, layout, false, out_of_flow, cache=ends_y)
  let height = if root.style.height is Auto || paint.tag == "html" {
    layout.height.max(body_min)
  } else { declared }
  let flow_y = layout.y.max(layout.margin.top) + height + layout.margin.bottom.max(0.0)
  let max_y = scroll_range(viewport_h, flow_y.max(overflow_y))
  let (scroll_x, scroll_y) = if self.requested.contains(-1) || self.native_page {
    self.native_page = true
    let (sx, sy) = self.requested.get(-1).unwrap_or((scroll_x, scroll_y))
    let x = sx.max(0.0).min(max_x)
    let mut y = sy.max(0.0).min(max_y)
    if self.resize_y is Some((width, height, previous)) {
      // A synchronous resize listener may publish the clamped scratch
      // result. Keep the anchor for that result only. Compare widths
      // only when overflow exposes the content extent on both layouts.
      let restored = previous.min(max_y)
      let same_width = width is None || max_x == 0 || width == Some(viewport_w + max_x)
      if hints.page_anchor && max_y > 0 && viewport_h + max_y == height && same_width &&
        (!self.requested.contains(-1) || (x == scroll_x.min(max_x) && y == restored)) {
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
    wheel_x: root_x != Hidden && root_x != Clip,
    wheel_y: root_y != Hidden && root_y != Clip,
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
    query.place(document, page, false, hints)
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
      x = n.x
      y = n.y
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
      query.place(outer, port, in_fixed, hints)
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
    let parent_clip = if fixed || absolute { space.clip } else { clip }
    let input_clip = clipped_to(parent_clip, rect, x, y)
    let layer = ancestors is Some({ shaped: true, .. }) &&
      (s.position != Static || n.paint.opacity < 1 || !s.transform.is_none())
    let inherited = if fixed { None } else if layer { layer_hit_clip(ancestors) } else { ancestors }
    let visible = intersect_clip(outer, input_clip)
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
      contains_fixed || hints.stacking_contexts.contains(uid)
    let raised = src.uid != root.uid && n.tag != "#text" &&
      (positioned || isolated)
    let group = if raised {
      let level = PaintLevel::new(
        n, ox, oy, parent_clip, if fixed { None } else { ancestors },
        if fixed { None } else { paint_corners },
        if indexed { n.paint.z_index_value() } else { 0 },
        scope.levels.length(), info is Some({ focus: true, .. }),
      )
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
          scroll_limit(src, b, true, client.width, client.x - x, out_of_flow, cache=ends_x)
        }
        let my = if s.overflow_y == Clip {
          0.0
        } else {
          scroll_limit(src, b, false, client.height, client.y - y, out_of_flow, cache=ends_y)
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
          sticky_view: content,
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
        child_limits = {
          ..content,
          x: content.x - dx, y: content.y - dy,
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
      let w = overflow_end(src, b, true, out_of_flow, cache=ends_x) - b.border.left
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
      clip: rect,
      visual_polygon: image_corners(src, n),
    }
    let result = if box_visible && n.tag == "input" &&
      n.text is Some(value) && s.writing_mode == HorizontalTb {
      place_input_text(placed, b, value)
    } else {
      placed
    }
    if raised { group.node = result }
    if power != 2 || layer || fixed || raised || origin is Some(_) {
      let placement : PlacedBox = {
        power, layer, fixed, raised, pseudo_host: origin.map(host => host.0),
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
    initial,
    initial,
    None,
    { ..viewport, x: -scroll_x, y: -scroll_y,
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
