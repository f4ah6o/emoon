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
      scroll_limit(node, box, false, vh, box.border.top, positioned) > 0 {
      reserve_scrollbar(node, g, true)
      changed = true
    }
    if !g.horizontal &&
      g.height > 0 &&
      s.overflow_x == Auto &&
      scroll_limit(node, box, true, vw, left, positioned) > 0 {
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
