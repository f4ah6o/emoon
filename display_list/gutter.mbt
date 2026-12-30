///|
priv struct ScrollbarGutter {
  width : Double
  height : Double
  stable : Bool
  custom : Bool
  both : Bool
  mut vertical : Bool
  mut horizontal : Bool
}

///|
fn ScrollbarGutter::inline_size(self : ScrollbarGutter) -> Double {
  if !self.vertical {
    0.0
  } else if self.both {
    2.0 * self.width
  } else {
    self.width
  }
}

///|
fn reserve_scrollbar(
  node : @node.Node,
  gutter : ScrollbarGutter,
  vertical : Bool,
) -> Unit {
  let s = node.style
  let px = if vertical { gutter.width } else { gutter.height }
  fn add(d : @values.Dimension) -> @values.Dimension {
    match d {
      Length(v) => Length(v + px)
      Percent(p) => Calc(px, p)
      Calc(v, p) => Calc(v + px, p)
      _ => d
    }
  }
  let padding = s.padding
  if vertical {
    gutter.vertical = true
    let rtl = s.direction == Rtl
    s.padding = {
      ..padding,
      left: if gutter.both || rtl {
        add(padding.left)
      } else {
        padding.left
      },
      right: if gutter.both || !rtl {
        add(padding.right)
      } else {
        padding.right
      },
    }
  } else {
    gutter.horizontal = true
    s.padding = { ..padding, bottom: add(padding.bottom), }
  }
}

///|
// Reserve stable and forced gutters before layout. Defer auto until
// content has been measured. Stable gutters only affect inline edges.
fn apply_scrollbar_gutters(
  node : @node.Node,
  gutters : Map[Int32, ScrollbarGutter],
) -> Unit {
  let s = node.style
  if node.dom_id is Some(id) &&
    gutters.get(id) is Some(g) &&
    s.writing_mode == HorizontalTb {
    if g.width > 0 &&
      (s.overflow_y == Scroll || (g.stable && s.overflow_y is (Auto | Hidden))) {
      reserve_scrollbar(node, g, true)
    }
    if g.height > 0 && s.overflow_x == Scroll {
      reserve_scrollbar(node, g, false)
    }
  }
  for child in node.children {
    apply_scrollbar_gutters(child, gutters)
  }
}

///|
// Adding a bar on one axis can make the other axis overflow. Reserve each
// edge at most once, using only overflow that reaches this scrollport.
fn apply_auto_gutters(
  node : @node.Node,
  box : @core_layout.Layout,
  gutters : Map[Int32, ScrollbarGutter],
  insets : Map[String, Double],
  positioned : PositionedOverflow,
) -> (@node.Node, Bool) {
  let mut changed = false
  let mut result = node
  let s = node.style
  let gutter = match node.dom_id {
    Some(id) => gutters.get(id)
    None => None
  }
  if gutter is Some(g) && s.writing_mode == HorizontalTb {
    let before = g.inline_size()
    let below = if g.horizontal { g.height } else { 0.0 }
    let vw = box.width - box.border.left - box.border.right - before
    let vh = box.height - box.border.top - box.border.bottom - below
    let left = box.border.left +
      (if s.direction == Rtl || g.both { before.min(g.width) } else { 0.0 })
    if !g.vertical &&
      g.width > 0 &&
      s.overflow_y == Auto &&
      scroll_limit(node, box, false, vh, box.border.top, positioned).0 > 0 {
      reserve_scrollbar(node, g, true)
      changed = true
    }
    if !g.horizontal &&
      g.height > 0 &&
      s.overflow_x == Auto &&
      scroll_limit(node, box, true, vw, left, positioned).0 > 0 {
      reserve_scrollbar(node, g, false)
      changed = true
    }
    if changed {
      // Crater memoizes resolved padding on each node. Keep identity and
      // measurements but invalidate that memo before the second layout.
      result = @node.Node::with_uid_and_measure(
        node.id,
        node.uid,
        node.style,
        node.children,
        node.measure,
        node.text,
        src=node.src,
      )
      result.set_dom_id(node.dom_id)
    }
  }
  let key = extract_dom_id(node.id)
  if key != "" {
    let bars = match gutter {
      Some(g) => g.inline_size()
      None => 0.0
    }
    let inset = box.border.left + box.border.right + bars
    if inset > 0 {
      insets[key] = inset
    }
  }
  let mut j = 0
  for child in box.children {
    j = matching_child(node, j)
    if j >= node.children.length() {
      break
    }
    let (updated, reflow) = apply_auto_gutters(
      node.children[j],
      child,
      gutters,
      insets,
      positioned,
    )
    if reflow {
      node.children[j] = updated
      changed = true
    }
    j += 1
  }
  (result, changed)
}

///|
// Keep the scroll range and overflow caches from the last layout pass.
// The page gutter decision and subsequent wheel/JS placement must agree.
fn page_limits(
  root : @node.Node,
  layout : @core_layout.Layout,
  hints : TextLayoutHints,
  html : Bool,
  rtl : Bool,
  viewport_w : Double,
  viewport_h : Double,
) -> ((Double, Double), Double, Map[Int, Double], Map[Int, Double], Map[Int, Double]) {
  let out_of_flow = hints.positioned_overflow
  let ends_x : Map[Int32, Double] = Map([])
  let ends_y : Map[Int32, Double] = Map([])
  let starts_x : Map[Int32, Double] = Map([])
  let extent = if rtl {
    let edge = overflow_end(root, layout, true, out_of_flow, cache=starts_x, reverse=true)
    viewport_w - layout.x - layout.width + edge.max(layout.width)
  } else {
    let end_x = layout.width.max(flow_end(root, layout, true))
      .max(overflow_end(root, layout, true, out_of_flow, cache=ends_x))
    layout.x + end_x
  }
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
  let height = if root.style.height is Auto || html {
    layout.height.max(body_min)
  } else { declared }
  let flow_y = layout.y.max(layout.margin.top) + height + layout.margin.bottom.max(0.0)
  let max_y = scroll_range(viewport_h, flow_y.max(overflow_y))
  (scroll_axis_limits(viewport_w, extent, rtl), max_y, ends_x, ends_y, starts_x)
}

///|
// The visible page area can differ from innerWidth/innerHeight and
// from the root's CSSOM client size. A stable slot takes layout space
// even if it has no scrollbar. Only a real bar reduces the client size.
priv struct PageViewport {
  rect : LayoutBox
  client_width : Double
  client_height : Double
  max_x : Double
  max_y : Double
  wheel_x : Bool
  wheel_y : Bool
  propagate : Bool
  rtl : Bool
  origin_x : Double
  ends_x : Map[Int, Double]
  ends_y : Map[Int, Double]
  starts_x : Map[Int, Double]
}

///|
fn viewport_scrollbar(doc : @html.Document) -> ScrollbarGutter? {
  // Live DOM snapshots always declare standards mode. Keep the legacy
  // fragment renderer's externally supplied viewport dimensions.
  if doc.quirks_mode || @env.get_env_var("EMOON_HIDE_SCROLLBARS") == Some("1") {
    return None
  }
  Some({
    width: 15, height: 15, stable: false, custom: false, both: false,
    vertical: false, horizontal: false,
  })
}

///|
// A document's root scrolls in the viewport, not in an extra padded
// element. When both root overflow axes are visible the body supplies
// the overflow policy. Its scrollbar-width and stable slots stay local.
fn layout_viewport(
  root : @node.Node,
  body : @node.Node,
  doc_style : @style.Style,
  hints : TextLayoutHints,
  gutters : Map[Int, ScrollbarGutter],
  ctx : @renderer.RenderContext,
  reflow : (@node.Node, @renderer.RenderContext) -> (@node.Node, @core_layout.Layout),
) -> (@node.Node, @core_layout.Layout, PageViewport) {
  let html = root.uid != body.uid
  let rtl = scrolls_left(body.style)
  let from_body = doc_style.overflow_x == Visible && doc_style.overflow_y == Visible
  let style = if from_body { body.style } else { doc_style }
  let wheel_x = style.overflow_x != Hidden && style.overflow_x != Clip
  let wheel_y = style.overflow_y != Hidden && style.overflow_y != Clip
  if root.dom_id is Some(id) { gutters.remove(id) }
  if from_body && body.dom_id is Some(id) { gutters.remove(id) }
  if !gutters.is_empty() { apply_scrollbar_gutters(root, gutters) }
  let bar = hints.viewport_bar
  if bar is Some(g) {
    g.vertical = g.width > 0 && style.overflow_y == Scroll
    g.horizontal = g.height > 0 && style.overflow_x == Scroll
  }
  // Reserving either bar may expose overflow on the other axis. Only
  // add missing slots; fit runs at most three layout passes.
  fn fit(node : @node.Node) -> (@node.Node, @core_layout.Layout, PageViewport) {
    let right = if bar is Some(g) && (g.vertical || g.stable) { g.width } else { 0.0 }
    let left = if bar is Some({ both: true, .. }) { right } else { 0.0 }
    let bottom = if bar is Some({ horizontal: true, height, .. }) { height } else { 0.0 }
    let viewport_w = (ctx.viewport_width - left - right).max(0.0)
    let viewport_h = (ctx.viewport_height - bottom).max(0.0)
    let (node, box) = reflow(node, {
      ..ctx, viewport_width: viewport_w, viewport_height: viewport_h,
    })
    let layout = if html && from_body && box.children is [b] &&
      (b.overflow_x != Visible || b.overflow_y != Visible) {
      { ..box, children: [{ ..b, overflow_x: Visible, overflow_y: Visible }] }
    } else { box }
    let ((max_x, origin_x), max_y, ends_x, ends_y, starts_x) = page_limits(
      node, layout, hints, html, rtl, viewport_w, viewport_h,
    )
    let mut changed = false
    if bar is Some(g) {
      if !g.vertical && g.width > 0 && wheel_y && max_y > 0 {
        g.vertical = true
        if !g.stable { changed = true }
      }
      if !g.horizontal && g.height > 0 && wheel_x &&
        max_x > (if g.stable { left + right } else { 0.0 }) {
        g.horizontal = true
        changed = true
      }
    }
    if changed { return fit(node) }
    let client_width = if bar is Some({ vertical: true, .. }) {
      (ctx.viewport_width - right).max(0.0)
    } else { ctx.viewport_width }
    let rect : LayoutBox = {
      id: "", tag: "", x: left, y: 0, width: viewport_w, height: viewport_h,
    }
    let viewport : PageViewport = {
      rect, client_width, client_height: viewport_h,
      max_x, max_y, wheel_x, wheel_y, propagate: html && from_body,
      rtl, origin_x, ends_x, ends_y, starts_x,
    }
    let placed = if left > 0 { { ..layout, x: layout.x + left } } else { layout }
    (node, placed, viewport)
  }
  fit(root)
}
