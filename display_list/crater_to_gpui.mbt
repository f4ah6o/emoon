///|
/// A laid-out element bounding box for hit-testing & synchronous DOM `getBoundingClientRect()`.
#derive(Eq)
pub(all) struct LayoutBox {
  id : String
  tag : String
  x : Double
  y : Double
  width : Double
  height : Double
}

///|
/// Backend-agnostic display command matching 48-byte C struct `EmoonDrawCmd`.
#derive(Eq)
pub(all) struct DrawCmd {
  op : Int
  x : Double
  y : Double
  w : Double
  h : Double
  rgba : UInt
  radius : Double
  border_width : Double
  text_offset : UInt
  text_len : UInt
  font_size : Double
  image_id : UInt
}

///|
pub struct DisplayList {
  cmds : Array[DrawCmd]
  boxes : Array[LayoutBox]
  priv hit_boxes : Array[LayoutBox]
  priv client_insets : Map[String,Double]
  text_pool : Bytes
}

///|
pub fn DisplayList::commands(self : DisplayList) -> ArrayView[DrawCmd] {
  self.cmds[:]
}

///|
/// Copy the bounded op payload: UTF-8 for text, straight-alpha RGBA for images.
pub fn DisplayList::command_payload(self : DisplayList, cmd : DrawCmd) -> Bytes {
  let start = cmd.text_offset.to_int()
  let length = cmd.text_len.to_int()
  if start < 0 || length < 0 || start > self.text_pool.length() ||
    length > self.text_pool.length() - start {
    return b""
  }
  self.text_pool[start:start + length].to_owned()
}

///|
pub fn DisplayList::command_text(self : DisplayList, cmd : DrawCmd) -> String {
  @utf8.decode_lossy(self.command_payload(cmd)[:])
}

///|
/// Text commands encode the CSS font-family stack immediately before the run.
pub fn DisplayList::command_font_family(self : DisplayList, cmd : DrawCmd) -> String {
  let start = cmd.text_offset.to_int()
  let length = cmd.image_id.to_int()
  if cmd.op != 5 || start < 0 || length < 0 || length > start ||
    start > self.text_pool.length() {
    return ""
  }
  @utf8.decode_lossy(self.text_pool[start - length:start])
}

///|
/// Dirty-flag synchronous layout controller bridging V8 DOM mutations to Crater.
/// Re-runs Crater layout synchronously ONLY when `dirty` is true (e.g. when
/// React's `useLayoutEffect` calls `element.getBoundingClientRect()`).
pub struct LiveDomLayout {
  mut html : String
  mut css : Array[String]
  mut viewport_w : Double
  mut viewport_h : Double
  mut scroll_x : Double
  mut scroll_y : Double
  mut dirty : Bool
  mut layout_count : Int
  mut cached : DisplayList?
  mut icon_reader : (String) -> String?
}

///|
pub fn LiveDomLayout::new(
  viewport_w : Double,
  viewport_h : Double,
) -> LiveDomLayout {
  {
    html: "",
    css: [],
    viewport_w,
    viewport_h,
    scroll_x: 0.0,
    scroll_y: 0.0,
    dirty: true,
    layout_count: 0,
    cached: None,
    icon_reader: _ => None,
  }
}

///|
pub fn LiveDomLayout::set_icon_reader(self : LiveDomLayout, reader : (String) -> String?) -> Unit {
  self.icon_reader = reader
  self.dirty = true
}

///|
pub fn LiveDomLayout::set_document(
  self : LiveDomLayout,
  html : String,
  css? : Array[String] = [],
) -> Unit {
  if self.html == html && self.css == css { return }
  self.html = html
  self.css = css
  self.dirty = true
}

///|
pub fn LiveDomLayout::set_scroll(
  self : LiveDomLayout,
  scroll_x : Double,
  scroll_y : Double,
) -> Unit {
  let sx = if scroll_x < 0.0 { 0.0 } else { scroll_x }
  let sy = if scroll_y < 0.0 { 0.0 } else { scroll_y }
  if self.scroll_x != sx || self.scroll_y != sy {
    self.scroll_x = sx
    self.scroll_y = sy
    self.dirty = true
  }
}

///|
pub fn LiveDomLayout::set_viewport(
  self : LiveDomLayout,
  width : Double,
  height : Double,
) -> Unit {
  if self.viewport_w != width || self.viewport_h != height {
    self.viewport_w = width
    self.viewport_h = height
    self.dirty = true
  }
}

///|
pub fn LiveDomLayout::ensure_layout(self : LiveDomLayout) -> DisplayList {
  if !self.dirty {
    match self.cached {
      Some(dl) => return dl
      None => ()
    }
  }
  let dl = render_html_to_display_list_scrolled(
    self.html,
    self.css,
    self.viewport_w,
    self.viewport_h,
    self.scroll_x,
    self.scroll_y,
    icon_reader=self.icon_reader,
  )
  self.layout_count = self.layout_count + 1
  self.dirty = false
  self.cached = Some(dl)
  dl
}

///|
/// Synchronous `element.getBoundingClientRect()` backed by Crater dirty-flag layout.
pub fn LiveDomLayout::get_bounding_client_rect(
  self : LiveDomLayout,
  id : String,
) -> LayoutBox? {
  self.ensure_layout().bounding_rect_by_id(id)
}

///|
pub fn LiveDomLayout::client_width(self : LiveDomLayout, box : LayoutBox) -> Double {
  let inset = self.ensure_layout().client_insets.get(box.id).unwrap_or(0.0)
  if box.width > inset { box.width - inset } else { 0.0 }
}

///|
pub fn LiveDomLayout::layout_pass_count(self : LiveDomLayout) -> Int {
  self.layout_count
}

///|
/// Render HTML + external CSS via Crater into a backend-agnostic DisplayList + hit boxes + UTF-8 text pool.
/// Does NOT depend on `f4ah6o/gpui` (`gpui.mbt`).
pub fn render_html_to_display_list(
  html : String,
  external_css : Array[String],
  viewport_width : Double,
  viewport_height : Double,
) -> DisplayList {
  render_html_to_display_list_scrolled(
    html, external_css, viewport_width, viewport_height, 0.0, 0.0,
  )
}

///|
pub fn render_html_to_display_list_scrolled(
  html : String,
  external_css : Array[String],
  viewport_width : Double,
  viewport_height : Double,
  scroll_x : Double,
  scroll_y : Double,
  icon_reader? : (String) -> String? = fn(_) { None },
) -> DisplayList {
  let dark = @gpui_rs.native_theme_is_dark()
  let prepared = @css_prepare.prepare_external_css(
    external_css, viewport_width, viewport_height, scoped=true, dark~, document_html=html,
  )
  let ctx = { ..@renderer.RenderContext::default(), viewport_width, viewport_height, color_scheme: if dark { Dark } else { Light } }
  let masks = {}
  let insets = Map::new()
  let inert = Map::new()
  let root = paint_document(parse_layout_document(html), ctx, prepared, scroll_x, scroll_y, masks, insets, inert)
  display_list_from_paint(root, viewport_width, viewport_height, scroll_x, scroll_y, icon_reader, masks, insets, inert)
}

///|
// Preserve the DOM through selector matching and inheritance. Flex layout and
// painting must then see the same child order, including out-of-flow siblings.
fn expand_flex_contents(node : @node.Node, intrinsic_parent? : Bool = false) -> Unit {
  let s = node.style
  // A fixed flex container stretched between zero block insets has a
  // definite cross size before alignment, not just at paint time.
  if s.position == Fixed && s.display == Flex && s.height is Auto &&
     s.inset.top is Length(0.0) && s.inset.bottom is Length(0.0) &&
     s.margin.top is Length(0.0) && s.margin.bottom is Length(0.0) &&
     (s.box_sizing == BorderBox || (s.padding.top is Length(0.0) && s.padding.bottom is Length(0.0) &&
       s.border.top is Length(0.0) && s.border.bottom is Length(0.0))) {
    s.height = Percent(1.0)
  }
  // Crater substitutes an opaque placeholder for exactly transparent img
  // backgrounds. Keep SVG transparency below one 8-bit alpha step instead,
  // without suppressing explicit author backgrounds (even placeholder gray).
  if node.src is Some(src) && (src.has_prefix("data:image/svg+xml") || is_svg_path(src)) && s.background_color.is_transparent() {
    s.background_color = @values.Color::rgba(0, 0, 0, 0.0001)
  }
  // A 0% basis (unlike 0px) needs a definite main size. A scrollable
  // descendant must still contribute to its ancestor's intrinsic height.
  // Propagate through content-sized blocks, not fixed-height flex slots.
  let intrinsic = s.height is Auto && s.position != Absolute && s.position != Fixed &&
    (intrinsic_parent || (s.flex_grow == 0 && s.flex_basis is Auto))
  // In the flex cross axis MathFn is measured against zero during the
  // intrinsic pass. Keep the percentage live and apply the cap afterwards.
  if s.max_width is Auto && s.width is MathFn(Min, terms) {
    match terms {
      [(px, 0.0), (0.0, frac)] | [(0.0, frac), (px, 0.0)] if px > 0 && frac > 0 => {
        s.width = Percent(frac)
        s.max_width = Length(px)
      }
      _ => ()
    }
  }
  for i in 0..<node.children.length() {
    let child = node.children[i]
    if child.id == "#text" {
      node.children[i] = measure_system_text(child)
    } else {
      let c = child.style
      // A growing row gets its width after intrinsic measurement. A lone
      // zero-basis item must take all that space, not keep the first pass's
      // zero width. Leave fractional growth, siblings and margins alone.
      if s.display == Flex && s.flex_direction == Row && s.flex_grow > 0 &&
         s.width is Auto && node.children.length() == 1 && c.flex_grow >= 1 &&
         c.flex_basis is Percent(0.0) && c.min_width is Length(0.0) &&
         c.width is Auto && c.max_width is Auto && c.position != Absolute && c.position != Fixed &&
         c.margin.left is Length(0.0) && c.margin.right is Length(0.0) &&
         (c.box_sizing == BorderBox || (c.padding.left is Length(0.0) && c.padding.right is Length(0.0) &&
           c.border.left is Length(0.0) && c.border.right is Length(0.0))) {
        c.flex_basis = Percent(1.0)
      }
      // In a block formatting context an auto-width button shrink-wraps
      // its contents even when the author chooses an inner flex layout.
      if s.display == Block && c.display == Flex && c.width is Auto &&
         c.max_width is Percent(1.0) && (child.id == "button" || child.id.has_prefix("button#")) {
        c.width = MaxContent
      }
      // A single implicit track sized to max-content takes its in-flow
      // child's intrinsic width. Avoid the grid's zero-width first pass.
      if c.display == InlineGrid && c.width is MaxContent &&
         c.grid_template_columns.is_empty() && c.grid_template_rows.is_empty() &&
         child.children is [only] && only.style.display == Flex &&
         only.style.position != Absolute && only.style.position != Fixed {
        c.display = InlineFlex
      }
      // A lone zero-fraction track with a zero minimum contributes no
      // intrinsic width to a flex row. Do not collapse fixed-size grids.
      if (s.display == Flex || s.display == InlineFlex) && c.display == Grid &&
         c.grid_template_columns is [Fr(0.0)] && c.width is Auto && c.flex_grow == 0 &&
         child.children.all(fn(ch) { ch.style.position == Absolute || ch.style.position == Fixed || ch.style.min_width is Length(0.0) }) {
        c.width = Length(0.0)
      }
      let column = (s.display == Flex || s.display == InlineFlex) && s.flex_direction == Column
      // A full-width border box bleeding into both margins has exactly the
      // stretch size. Avoid losing the additive term of calc in the flex pass.
      if column && c.box_sizing == BorderBox && c.width is Calc(extra, 1.0) && extra > 0 &&
         c.margin.left is Length(l) && c.margin.right is Length(r) && l < 0 && r < 0 &&
         (extra + l + r == 0 || c.align_self == Start) && c.min_width is Auto && c.max_width is Auto &&
         (c.position == Static || c.position == Relative) {
        // Start alignment fixes the leading edge; put any residual calc
        // length on the trailing side so stretch yields 100% + extra.
        if extra + l + r != 0 { c.margin = { ..c.margin, right: Length(-extra - l) } }
        c.width = Auto
        c.align_self = Stretch
      }
      // Stretch must be definite before the row distributes free space,
      // not only when the column sizes its final child border boxes.
      if column && c.display == Flex && c.flex_direction == Row && c.width is Auto &&
         c.position != Absolute && c.position != Fixed && c.box_sizing == BorderBox &&
         (c.align_self == Stretch || (c.align_self == Auto && s.align_items == Stretch)) &&
         c.margin.left is Length(0.0) && c.margin.right is Length(0.0) &&
         c.justify_content == SpaceBetween && child.children.any(fn(n) { n.style.margin.left is Auto }) {
        c.width = Percent(1.0)
      }
      if intrinsic && column && c.height is Auto && c.flex_basis is Percent(0.0) &&
         c.position != Absolute && c.position != Fixed {
        c.flex_basis = Auto
      }
      // flex-basis does not participate in block formatting contexts.
      expand_flex_contents(child, intrinsic_parent=intrinsic && (s.display == Block || (column && c.flex_basis is Auto)))
    }
  }
  match node.style.display {
    Flex | InlineFlex | Contents | Block | Grid => {
      if node.children.any(fn(c) { c.style.display == Contents }) {
        let children = node.children.copy()
        node.children.clear()
        for child in children {
          if child.style.display == Contents {
            node.children.append(child.children)
          } else {
            node.children.push(child)
          }
        }
      }
      // The block pass collapses the painted gap but the intrinsic height
      // still counts both positive adjoining margins. Keep the larger one.
      if s.display == Block {
        for i in 1..<node.children.length() {
          let a = node.children[i-1].style
          let b = node.children[i].style
          if a.display == Block && b.display == Block &&
             (a.position == Static || a.position == Relative) && (b.position == Static || b.position == Relative) &&
             a.margin.bottom is Length(x) && x > 0 && b.margin.top is Length(y) && y > 0 {
            if x <= y { a.margin = { ..a.margin, bottom: Length(0.0) } } else { b.margin = { ..b.margin, top: Length(0.0) } }
          }
        }
      }
      if s.display == Grid {
        // Grid otherwise stretches auto-height flex columns to the entire
        // row even when alignment calls for their intrinsic block size.
        for child in node.children {
          let c = child.style
          if c.display == Flex && c.flex_direction == Column && c.height is Auto &&
             c.width is Length(w) && w > 0 && c.position != Absolute && c.position != Fixed &&
             (c.align_self == Center || (c.align_self == Auto && s.align_items == Center)) &&
             (c.box_sizing == BorderBox || (c.padding.top is Length(0.0) && c.padding.bottom is Length(0.0) &&
               c.border.top is Length(0.0) && c.border.bottom is Length(0.0))) {
            bound_centered_columns(child, w)
            let size = @layout.compute_layout_in_context(child, {
              available_width: w, available_height: None, sizing_mode: Definite,
              viewport_width: w, viewport_height: 0.0, stretch_width: false, stretch_height: false,
            })
            if size.height > 0 { c.height = Length(size.height) }
          }
        }
        // The intrinsic auto column otherwise consumes the fractional
        // track's entire share when minmax has an explicit zero floor.
        if s.grid_template_columns is [Auto, MinMax(Length(0.0), Fr(fr))] && fr > 0.0 {
          s.grid_template_columns = [Auto, Fr(fr)]
        }
        if !(s.height is Auto) && s.grid_template_rows is [Auto, MinMax(Length(0.0), Fr(fr))] && fr > 0.0 {
          s.grid_template_rows = [Auto, Fr(fr)]
        }
      }
      if s.display != Flex && s.display != InlineFlex { return }
      // A percentage cannot resolve against a content-sized column. Doing so
      // after the intrinsic pass makes the child consume its siblings' space.
      if s.display != Contents && s.flex_direction == Column &&
         s.height is Auto && s.max_height is Auto && s.flex_grow == 0 &&
         s.flex_basis is Auto && s.position != Absolute && s.position != Fixed {
        for child in node.children {
          let c = child.style
          if c.height is Percent(_) && c.flex_basis is Auto && c.position != Absolute && c.position != Fixed {
            c.height = Auto
          }
        }
      }
      // A capped scroller in an intrinsically sized column can otherwise
      // shrink to zero even with room for its contents. Preserve its intrinsic
      // size only when an in-flow block has an explicit minimum.
      if s.display != Contents && s.flex_direction == Column && s.height is Auto && s.max_height is Auto {
        for child in node.children {
          let c = child.style
          if c.overflow_y == Auto && c.height is Auto && c.flex_basis is Auto && c.max_height is Length(cap) && cap > 0 {
            let floor = block_minimum(child)
            if floor > 0 {
              c.flex_shrink = 0.0
            }
          }
        }
      }
    }
    _ => ()
  }
}

///|
// Centered auto-width items use fit-content, not unbounded max-content.
// Propagate the available width only through undecorated flex columns.
fn bound_centered_columns(node : @node.Node, width : Double) -> Unit {
  let s = node.style
  guard s.display == Flex && s.flex_direction == Column && s.align_items == Center &&
    s.padding.left is Length(0.0) && s.padding.right is Length(0.0) &&
    s.border.left is Length(0.0) && s.border.right is Length(0.0) else { return }
  for child in node.children {
    let c = child.style
    if child.id != "#text" && c.width is Auto && c.max_width is Auto &&
       (c.align_self == Auto || c.align_self == Center) &&
       (c.position == Static || c.position == Relative) {
      c.max_width = Length(width)
      bound_centered_columns(child, width)
    }
  }
}

///|
fn block_minimum(node : @node.Node) -> Double {
  let s = node.style
  if s.display != Block || s.position == Absolute || s.position == Fixed { return 0.0 }
  if s.min_height is Length(px) && px > 0 { return px }
  for child in node.children {
    let floor = block_minimum(child)
    if floor > 0 { return floor }
  }
  0.0
}

///|
// Crater's selector element lacks text children. Preserve :empty semantics
// before layout strips whitespace and expands display:contents wrappers.
fn mark_css_states(el : @html.Element) -> Unit {
  if el.tag is ("input" | "button" | "textarea" | "select" | "fieldset" | "optgroup" | "option") && el.attributes.contains("disabled") {
    el.attributes["data-emoon-css-disabled"] = ""
  } else {
    el.attributes.remove("data-emoon-css-disabled")
  }
  if el.children.is_empty() {
    el.attributes["data-emoon-css-empty"] = ""
  } else {
    el.attributes.remove("data-emoon-css-empty")
    for child in el.children {
      if child is Element(item) { mark_css_states(item) }
    }
  }
}

///|
// For a capped calc(100% - gap) block, Crater applies the subtraction
// again to the already capped width when laying out descendants. Only
// freeze the width if the cap actually won at this viewport size.
fn fix_capped_widths(node : @node.Node, box : @core_layout.Layout) -> Bool {
  let s = node.style
  let mut changed = false
  if s.display == Block && s.box_sizing == BorderBox &&
     s.width is Calc(offset, 1.0) && offset < 0 && s.max_width is Length(cap) &&
     box.width == cap && s.margin.left is Auto && s.margin.right is Auto {
    s.width = Length(cap)
    changed = true
  }
  if node.children.length() == box.children.length() {
    for i in 0..<node.children.length() {
      if node.children[i].id != box.children[i].id { continue }
      let c = node.children[i].style
      // A min() cap can size the outer flex item correctly but leave the
      // space distributed to its children at zero. Once the containing
      // block is known, keep only the active branch of the cap.
      if s.display == Flex && (c.display == Flex || c.display == InlineFlex) &&
         c.position != Absolute && c.position != Fixed && c.max_width is MathFn(Min, terms) {
        match terms {
          [(px, 0.0), (0.0, frac)] | [(0.0, frac), (px, 0.0)] if px > 0 && frac > 0 => {
            let available = box.width - box.padding.left - box.padding.right - box.border.left - box.border.right
            if available > 0 {
              c.max_width = if available * frac >= px { Length(px) } else { Percent(frac) }
              changed = true
            }
          }
          _ => ()
        }
      }
      if fit_text_inline(node, node.children[i], box.children[i]) { changed = true }
      if fix_capped_widths(node.children[i], box.children[i]) {
        changed = true
      }
    }
  }
  wrap_ideographic_tail(node, box) || changed
}

///|
fn paint_document(doc : @html.Document, ctx : @renderer.RenderContext, css : Array[String], scroll_x : Double, scroll_y : Double, masks : Map[String,(String,Bool)], insets : Map[String,Double], inert : Map[String,Bool]) -> @model.PaintNode {
  if css.any(fn(sheet) { sheet.contains("[data-emoon-css-empty]") || sheet.contains("[data-emoon-css-disabled]") }) {
    mark_css_states(doc.root)
  }
  let sheets = mark_descendant_lists(doc.root, css)
  let prepared = @renderer.prepare_render_document(doc, ctx, sheets)
  let doc = { ..doc, root: resolve_cyclic_vars(doc.root, prepared, ctx) }
  normalize_box_edges(prepared)
  expand_box_rules(prepared)
  let gutters = Map::new()
  resolve_display_vars(doc.root, prepared, ctx, masks, gutters, inert)
  resolve_pre_fonts(doc.root, prepared, ctx)
  resolve_sprite_icons(doc.root)
  let node = @renderer.build_render_root_node(doc, ctx, prepared)
  if !gutters.is_empty() { apply_scrollbar_gutters(node, gutters) }
  expand_flex_contents(node)
  let first = @renderer.compute_layout_from_render_root(node, prepared, ctx)
  let (node, auto) = apply_auto_gutters(node, first, gutters, insets)
  let layout = if fix_capped_widths(node, first) || auto {
    @renderer.compute_layout_from_render_root(node, prepared, ctx)
  } else { first }
  match @paint_render.from_node_and_layout_with_viewport_rect(node, layout, scroll_x, scroll_y, scroll_x + ctx.viewport_width, scroll_y + ctx.viewport_height, 0.0, 0.0) {
    Some(tree) => tree
    None => @paint_render.from_node_and_layout(node, layout)
  }
}

///|
fn display_list_from_paint(
  root : @model.PaintNode,
  viewport_width : Double,
  viewport_height : Double,
  scroll_x : Double,
  scroll_y : Double,
  icon_reader : (String) -> String?,
  masks : Map[String,(String,Bool)],
  client_insets : Map[String,Double],
  inert : Map[String,Bool],
) -> DisplayList {
  let cmds : Array[DrawCmd] = []
  let boxes : Array[LayoutBox] = []
  let text_bytes : Array[Byte] = []
  // Push viewport clip rect so scrolled content clips cleanly to viewport bounds
  cmds.push({
    op: 3, // EMOON_DRAW_PUSH_CLIP
    x: 0.0,
    y: 0.0,
    w: viewport_width,
    h: viewport_height,
    rgba: 0U,
    radius: 0.0,
    border_width: 0.0,
    text_offset: 0U,
    text_len: 0U,
    font_size: 0.0,
    image_id: 0U,
  })
  let hit_boxes = []
  let viewport : LayoutBox = { id: "", tag: "", x: 0, y: 0, width: viewport_width, height: viewport_height }
  let cache : Map[String, String] = {}
  fn local_icon(src : String) -> String {
    if cache.get(src) is Some(hit) { return hit }
    if cache.length() >= 64 { return "" }
    let data = match icon_reader(src) {
      Some(xml) if xml.length() <= 32768 => "data:image/svg+xml," + xml
      _ => ""
    }
    cache[src] = data
    data
  }
  collect_node(root, -scroll_x, -scroll_y, 1.0, cmds, boxes, text_bytes, hit_boxes, viewport, local_icon, masks)
  cmds.push({
    op: 4, // EMOON_DRAW_POP_CLIP
    x: 0.0,
    y: 0.0,
    w: 0.0,
    h: 0.0,
    rgba: 0U,
    radius: 0.0,
    border_width: 0.0,
    text_offset: 0U,
    text_len: 0U,
    font_size: 0.0,
    image_id: 0U,
  })
  { cmds, boxes, hit_boxes: hit_boxes.filter(fn(b) { !inert.contains(b.id) }), client_insets, text_pool: Bytes::from_array(text_bytes) }
}

///|
fn clamp_byte(v : Int) -> UInt {
  if v < 0 {
    0U
  } else if v > 255 {
    255U
  } else {
    v.reinterpret_as_uint()
  }
}

///|
fn pack_rgba_with_opacity(c : @values.Color, opacity : Double) -> UInt {
  let r = clamp_byte(c.r)
  let g = clamp_byte(c.g)
  let b = clamp_byte(c.b)
  let a = clamp_byte((c.a * opacity * 255.0 + 0.5).to_int())
  (r << 24) | (g << 16) | (b << 8) | a
}

///|
fn effective_radius(props : @model.PaintProperties, w : Double, h : Double) -> Double {
  let mut r = props.border_top_left_radius
  if props.border_top_right_radius > r {
    r = props.border_top_right_radius
  }
  if props.border_bottom_right_radius > r {
    r = props.border_bottom_right_radius
  }
  if props.border_bottom_left_radius > r {
    r = props.border_bottom_left_radius
  }
  if r <= 0.0 {
    return 0.0
  }
  let max_r = (if w < h { w } else { h }) / 2.0
  if r > max_r { max_r } else { r }
}

///|
fn extract_dom_id(raw : String) -> String {
  if raw == "#text" {
    return ""
  }
  match raw.find("#") {
    Some(idx) => {
      let rest = raw.exact_view(start=idx + 1).to_owned()
      match rest.find(".") {
        Some(dot) => rest.exact_view(end=dot).to_owned()
        None => rest
      }
    }
    None => ""
  }
}

///|
// Keep DOM geometry intact. Only hit testing uses the intersection with
// the same viewport and ancestor clips pushed onto the draw stack.
fn intersect_clip(box : LayoutBox, clip : LayoutBox) -> LayoutBox {
  let x = if box.x > clip.x { box.x } else { clip.x }
  let y = if box.y > clip.y { box.y } else { clip.y }
  let r = if box.x + box.width < clip.x + clip.width { box.x + box.width } else { clip.x + clip.width }
  let b = if box.y + box.height < clip.y + clip.height { box.y + box.height } else { clip.y + clip.height }
  { ..box, x, y, width: r - x, height: b - y }
}

///|
fn collect_node(
  node : @model.PaintNode,
  ox : Double,
  oy : Double,
  parent_opacity : Double,
  cmds : Array[DrawCmd],
  boxes : Array[LayoutBox],
  text_bytes : Array[Byte],
  hit_boxes : Array[LayoutBox],
  clip : LayoutBox,
  local_icon : (String) -> String,
  masks : Map[String,(String,Bool)],
) -> Unit {
  if !node.paint.should_render() {
    return
  }
  let opacity = parent_opacity * node.paint.opacity
  if opacity <= 0.001 {
    return
  }
  let x = ox + node.x
  let y = oy + node.y
  let w = node.width
  let h = node.height
  let radius = if w > 0.0 && h > 0.0 {
    effective_radius(node.paint, w, h)
  } else {
    0.0
  }
  let clips = w > 0.0 && h > 0.0 && node.clips_content()
  let mut child_clip = clip
  if w > 0.0 && h > 0.0 {
    let mask = masks.get(node.id)
    let box : LayoutBox = {
      id: if mask is Some((_,true)) { "" } else { extract_dom_id(node.id) },
      tag: node.tag,
      x,
      y,
      width: w,
      height: h,
    }
    boxes.push(box)
    if clips || box.id != "" {
      let visible = intersect_clip(box, clip)
      if clips { child_clip = visible }
      if box.id != "" && visible.width > 0 && visible.height > 0 { hit_boxes.push(visible) }
    }
    if !node.paint.background_color.is_transparent() {
      let bg = pack_rgba_with_opacity(node.paint.background_color, opacity)
      if mask is Some((src,_)) {
        emit_svg(if is_svg_path(src) { local_icon(src) } else { src }, x, y, w, h, (bg & 255U).to_double() / 255.0, cmds, text_bytes, tint=Some(bg))
      } else if (bg & 0xFFU) > 0U {
        cmds.push({
          op: 1, // EMOON_DRAW_FILL_RECT
          x,
          y,
          w,
          h,
          rgba: bg,
          radius,
          border_width: 0.0,
          text_offset: 0U,
          text_len: 0U,
          font_size: 0.0,
          image_id: 0U,
        })
      }
    }
    let bt = node.paint.border_top_width
    let br = node.paint.border_right_width
    let bb = node.paint.border_bottom_width
    let bl = node.paint.border_left_width
    if bt > 0.0 && bt == br && bt == bb && bt == bl && !node.paint.border_top_color.is_transparent() &&
       node.paint.border_top_color == node.paint.border_bottom_color &&
       node.paint.border_top_color == node.paint.border_left_color &&
       node.paint.border_top_color == node.paint.border_right_color {
      let bc = pack_rgba_with_opacity(node.paint.border_top_color, opacity)
      if (bc & 0xFFU) > 0U {
        cmds.push({
          op: 2, // EMOON_DRAW_BORDER_RECT
          x,
          y,
          w,
          h,
          rgba: bc,
          radius,
          border_width: bt,
          text_offset: 0U,
          text_len: 0U,
          font_size: 0.0,
          image_id: 0U,
        })
      }
    } else {
      if bt > 0.0 && !node.paint.border_top_color.is_transparent() {
        let bc = pack_rgba_with_opacity(node.paint.border_top_color, opacity)
        if (bc & 0xFFU) > 0U {
          cmds.push({
            op: 1, x, y, w, h: bt, rgba: bc,
            radius: 0.0, border_width: 0.0, text_offset: 0U, text_len: 0U, font_size: 0.0, image_id: 0U,
          })
        }
      }
      if bb > 0.0 && !node.paint.border_bottom_color.is_transparent() {
        let bc = pack_rgba_with_opacity(node.paint.border_bottom_color, opacity)
        if (bc & 0xFFU) > 0U {
          cmds.push({
            op: 1, x, y: y + h - bb, w, h: bb, rgba: bc,
            radius: 0.0, border_width: 0.0, text_offset: 0U, text_len: 0U, font_size: 0.0, image_id: 0U,
          })
        }
      }
      if bl > 0.0 && !node.paint.border_left_color.is_transparent() {
        let bc = pack_rgba_with_opacity(node.paint.border_left_color, opacity)
        if (bc & 0xFFU) > 0U {
          cmds.push({
            op: 1, x, y, w: bl, h, rgba: bc,
            radius: 0.0, border_width: 0.0, text_offset: 0U, text_len: 0U, font_size: 0.0, image_id: 0U,
          })
        }
      }
      if br > 0.0 && !node.paint.border_right_color.is_transparent() {
        let bc = pack_rgba_with_opacity(node.paint.border_right_color, opacity)
        if (bc & 0xFFU) > 0U {
          cmds.push({
            op: 1, x: x + w - br, y, w: br, h, rgba: bc,
            radius: 0.0, border_width: 0.0, text_offset: 0U, text_len: 0U, font_size: 0.0, image_id: 0U,
          })
        }
      }
    }
    if node.src is Some(src) {
      emit_svg(if is_svg_path(src) { local_icon(src) } else { src }, x, y, w, h, opacity, cmds, text_bytes)
    }
    match node.text {
      Some(t) =>
        if t.length() > 0 {
          let fg = pack_rgba_with_opacity(node.paint.color, opacity)
          if (fg & 0xFFU) > 0U {
            let encoded = @utf8.encode(t)
            // TEXT reuses three otherwise unused command fields: radius is
            // line height, border_width is weight, image_id counts UTF-8
            // family bytes immediately before the run. Zero preserves defaults.
            let family = @utf8.encode(node.paint.font_family)
            let family_len = if family.length() <= 1024 { family.length() } else { 0 }
            for i in 0..<family_len { text_bytes.push(family[i]) }
            let offset = text_bytes.length().reinterpret_as_uint()
            let len = encoded.length().reinterpret_as_uint()
            for i = 0; i < encoded.length(); i = i + 1 {
              text_bytes.push(encoded[i])
            }
            let font_size = if node.paint.font_size > 1.0 {
              node.paint.font_size
            } else {
              16.0
            }
            cmds.push({
              op: 5, // EMOON_DRAW_TEXT
              x,
              y,
              w,
              h,
              rgba: fg,
              radius: node.paint.line_height,
              border_width: if node.paint.is_bold && node.paint.font_weight < 600 { 700.0 } else { node.paint.font_weight },
              text_offset: offset,
              text_len: len,
              font_size,
              image_id: family_len.reinterpret_as_uint(),
            })
          }
        }
      None => ()
    }
  }
  if clips {
    // Overflow clips descendants to the padding box, not the border box.
    let left = node.paint.border_left_width
    let top = node.paint.border_top_width
    let iw = w - left - node.paint.border_right_width
    let ih = h - top - node.paint.border_bottom_width
    let inner : LayoutBox = { ..child_clip, x: x + left, y: y + top,
      width: if iw > 0 { iw } else { 0.0 },
      height: if ih > 0 { ih } else { 0.0 } }
    child_clip = intersect_clip(inner, clip)
    cmds.push({
      op: 3, // EMOON_DRAW_PUSH_CLIP
      x: inner.x,
      y: inner.y,
      w: inner.width,
      h: inner.height,
      rgba: 0U,
      radius: 0.0,
      border_width: 0.0,
      text_offset: 0U,
      text_len: 0U,
      font_size: 0.0,
      image_id: 0U,
    })
  }
  for child in node.children {
    collect_node(child, x, y, opacity, cmds, boxes, text_bytes, hit_boxes, child_clip, local_icon, masks)
  }
  if clips {
    cmds.push({
      op: 4, // EMOON_DRAW_POP_CLIP
      x: 0.0,
      y: 0.0,
      w: 0.0,
      h: 0.0,
      rgba: 0U,
      radius: 0.0,
      border_width: 0.0,
      text_offset: 0U,
      text_len: 0U,
      font_size: 0.0,
      image_id: 0U,
    })
  }
}

///|
/// Hit-test a logical point (x, y) topmost-first, returning the element `id`.
pub fn DisplayList::hit_test_id(
  self : DisplayList,
  x : Double,
  y : Double,
) -> String? {
  let mut i = self.hit_boxes.length() - 1
  while i >= 0 {
    let b = self.hit_boxes[i]
    if b.id != "" &&
      x >= b.x &&
      x < b.x + b.width &&
      y >= b.y &&
      y < b.y + b.height {
      return Some(b.id)
    }
    i = i - 1
  }
  None
}

///|
/// Look up the bounding box for `element.getBoundingClientRect()` by `id`.
pub fn DisplayList::bounding_rect_by_id(
  self : DisplayList,
  id : String,
) -> LayoutBox? {
  for b in self.boxes {
    if b.id == id {
      return Some(b)
    }
  }
  None
}

///|
fn write_u32_le(out : FixedArray[Byte], off : Int, v : UInt) -> Unit {
  out[off] = (v & 0xFFU).to_byte()
  out[off + 1] = ((v >> 8) & 0xFFU).to_byte()
  out[off + 2] = ((v >> 16) & 0xFFU).to_byte()
  out[off + 3] = ((v >> 24) & 0xFFU).to_byte()
}

///|
fn write_f32_le(out : FixedArray[Byte], off : Int, v : Double) -> Unit {
  let f = Float::from_double(v)
  write_u32_le(out, off, f.reinterpret_as_uint())
}

///|
/// Serialize DisplayList into packed 48-byte little-endian `EmoonDrawCmd` records
/// and submit along with the UTF-8 text pool to the native Rust GPUI window.
pub fn DisplayList::submit_to_gpui(
  self : DisplayList,
  win : @gpui_rs.GpuiWindow,
) -> Result[Int, String] {
  let count = self.cmds.length()
  let raw = FixedArray::make(count * 48, b'\x00')
  for i = 0; i < count; i = i + 1 {
    let c = self.cmds[i]
    let base = i * 48
    write_u32_le(raw, base + 0, c.op.reinterpret_as_uint())
    write_f32_le(raw, base + 4, c.x)
    write_f32_le(raw, base + 8, c.y)
    write_f32_le(raw, base + 12, c.w)
    write_f32_le(raw, base + 16, c.h)
    write_u32_le(raw, base + 20, c.rgba)
    write_f32_le(raw, base + 24, c.radius)
    write_f32_le(raw, base + 28, c.border_width)
    write_u32_le(raw, base + 32, c.text_offset)
    write_u32_le(raw, base + 36, c.text_len)
    write_f32_le(raw, base + 40, c.font_size)
    write_u32_le(raw, base + 44, c.image_id)
  }
  let buf = Bytes::from_array(raw)
  match win.submit_display_list_bytes(buf, count, self.text_pool) {
    Ok(_) => Ok(count)
    Err(e) => Err(e)
  }
}
