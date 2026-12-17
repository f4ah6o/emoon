///|
priv struct ScrollbarGutter {
  width : Double
  stable : Bool
  both : Bool
  mut reserved : Bool
}

///|
fn reserve_scrollbar(node : @node.Node, gutter : ScrollbarGutter) -> Unit {
  gutter.reserved = true
  let s = node.style
  let px = gutter.width
  let both = gutter.both
  fn add(d : @values.Dimension) -> @values.Dimension {
    match d {
      Length(v) => Length(v + px)
      Percent(p) => Calc(px,p)
      Calc(v,p) => Calc(v + px,p)
      _ => d
    }
  }
  let padding = s.padding
  let rtl = s.direction == Rtl
  s.padding = {
    ..padding,
    left: if both || rtl { add(padding.left) } else { padding.left },
    right: if both || !rtl { add(padding.right) } else { padding.right },
  }
}

///|
// Reserve stable and forced gutters before layout; defer auto to the
// measured content extent. Hidden only reserves space with stable.
fn apply_scrollbar_gutters(node : @node.Node, gutters : Map[Int,ScrollbarGutter]) -> Unit {
  let s = node.style
  if node.dom_id is Some(id) && gutters.get(id) is Some(g) &&
     s.writing_mode == HorizontalTb && (s.overflow_y == Scroll ||
     (g.stable && s.overflow_y is (Auto | Hidden))) {
    reserve_scrollbar(node, g)
  }
  for child in node.children { apply_scrollbar_gutters(child, gutters) }
}

///|
// Layout positions are relative to the border box. Crater scroll_height
// also propagates clipped descendants, so measure visible overflow only.
fn exceeds_scrollport(box : @core_layout.Layout, limit : Double) -> Bool {
  for child in box.children {
    if child.y + child.height + child.margin.bottom > limit { return true }
    if child.overflow_y == Visible && exceeds_scrollport(child, limit - child.y) { return true }
  }
  false
}

///|
fn apply_auto_gutters(node : @node.Node, box : @core_layout.Layout, gutters : Map[Int,ScrollbarGutter], insets : Map[String,Double]) -> (@node.Node, Bool) {
  let mut changed = false
  let mut result = node
  if node.dom_id is Some(id) && gutters.get(id) is Some(g) && !g.stable &&
     node.style.writing_mode == HorizontalTb && node.style.overflow_y == Auto &&
     exceeds_scrollport(box, box.height - box.padding.bottom - box.border.bottom) {
    reserve_scrollbar(node, g)
    // Crater memoizes resolved padding on each node. Keep identity and
    // measurements but invalidate that memo before the second layout.
    result = @node.Node::with_uid_and_measure(node.id, node.uid, node.style, node.children, node.measure, node.text, src=node.src)
    result.set_dom_id(node.dom_id)
    changed = true
  }
  let key = extract_dom_id(node.id)
  if key != "" {
    let bars = if node.dom_id is Some(id) && gutters.get(id) is Some(g) && g.reserved {
      if g.both { 2.0 * g.width } else { g.width }
    } else { 0.0 }
    let inset = box.border.left + box.border.right + bars
    if inset > 0 { insets[key] = inset }
  }
  for i, child in node.children {
    if i < box.children.length() && child.id == box.children[i].id {
      let (updated, reflow) = apply_auto_gutters(child, box.children[i], gutters, insets)
      if reflow { node.children[i] = updated; changed = true }
    }
  }
  (result, changed)
}
