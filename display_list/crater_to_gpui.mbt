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
  priv hit_corners : Map[Int, CornerClip]
  priv client_insets : Map[String,Double]
  priv text_spacing : Map[UInt, (Bool, Double)]
  text_pool : Bytes
}

///|
/// Extra text shaping metadata lives outside the fixed native draw command.
pub fn DisplayList::text_autospace(self : DisplayList, cmd : DrawCmd) -> Bool {
  cmd.op == 5 && self.text_spacing.get(cmd.text_offset) is Some((true, _))
}

///|
pub fn DisplayList::letter_spacing(self : DisplayList, cmd : DrawCmd) -> Double {
  if cmd.op == 5 && self.text_spacing.get(cmd.text_offset) is Some((_, gap)) {
    gap
  } else {
    0.0
  }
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
  priv scroll : ScrollState
  priv mut source : LayoutSource?
  priv mut sheets : ExternalSheets?
  priv mut recent_icons : IconRasterCache?
  priv mut reflows : Int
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
    scroll: ScrollState::new(),
    source: None,
    sheets: None,
    recent_icons: None,
    reflows: 0,
    dirty: true,
    layout_count: 0,
    cached: None,
    icon_reader: _ => None,
  }
}

///|
pub fn LiveDomLayout::set_icon_reader(self : LiveDomLayout, reader : (String) -> String?) -> Unit {
  self.icon_reader = reader
  if self.source is Some(source) {
    source.icons.images.clear()
    source.icons.bytes = 0
  }
  self.recent_icons = None
  self.dirty = true
}

///|
pub fn LiveDomLayout::set_document(
  self : LiveDomLayout,
  html : String,
  css? : Array[String] = [],
) -> Unit {
  if self.html == html && self.css == css { return }
  self.source = None
  self.html = html
  // Keep the comparison input independent of edits to the caller's array.
  self.css = css.copy()
  self.dirty = true
}

///|
pub fn LiveDomLayout::set_scroll(
  self : LiveDomLayout,
  scroll_x : Double,
  scroll_y : Double,
) -> Unit {
  self.scroll.native_page = false
  self.scroll.resize_y = None
  let x = match self.source {
    Some({ viewport: { rtl: true, max_x, origin_x, .. }, .. }) =>
      scroll_x.min(max_x - origin_x)
    _ => scroll_x.max(0.0)
  }
  self.set_page_position(x, scroll_y.max(0.0))
}

///|
fn LiveDomLayout::set_page_position(self : LiveDomLayout, sx : Double, sy : Double) -> Unit {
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
    // Only a real page scroll can be restored. Horizontal offsets, nested
    // ports and explicit render-only offsets retain ordinary clamp behavior.
    if height > self.viewport_h && self.scroll.native_page && self.scroll.can_anchor &&
      self.scroll.resize_y is None &&
      self.scroll.ports.get(-1) is Some(page) && page.y > 0 {
      let width = if page.max_x > 0 { Some(page.rect.width + page.max_x) } else { None }
      self.scroll.resize_y = Some((width, page.rect.height + page.max_y, page.y))
    }
    self.source = None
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
  let (_,dl,_) = self.render_layout(None)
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
/// Layout engine runs, excluding display-list updates after scrolling.
pub fn LiveDomLayout::reflow_count(self : LiveDomLayout) -> Int {
  self.reflows
}

///|
pub fn native_theme_is_dark() -> Bool {
  match @env.get_env_var("EMOON_COLOR_SCHEME") {
    Some("light") => false
    Some("dark") => true
    _ => true
  }
}

///|
/// Render HTML + external CSS via Crater into a backend-agnostic DisplayList + hit boxes + UTF-8 text pool.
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
  let view = LiveDomLayout::new(viewport_width, viewport_height)
  view.set_document(html,css=external_css)
  view.set_icon_reader(icon_reader)
  view.set_scroll(scroll_x,scroll_y)
  view.ensure_layout()
}

///|
/// Keep the unscrolled document for wheel-only frames. The DOM, CSS,
/// viewport or requested probes invalidate it. Offset changes need a new
/// display list and hit map but do not require another CSS cascade.
priv struct LayoutSource {
  viewport : PageViewport
  root : @node.Node
  icons : IconRasterCache
  ink : InkCache
  layout : @core_layout.Layout
  paint : @model.PaintNode
  effects : Map[Int, ScrollStyle]
  hints : TextLayoutHints
  gutters : Map[Int, ScrollbarGutter]
  masks : Map[String,(String,Bool)]
  insets : Map[String,Double]
  inert : Map[String,Bool]
  probes : (Bool,Array[String],Map[String,Bool]?)?
  ids : Map[String,Array[String]]
  prefix : String
}

///|
// A single external sheet bundle per page. Never reuse selectors' matches,
// computed values or a previous DOM. Inline declarations can change which
// length fallbacks are safe to simplify even when the sheets are identical.
priv struct ExternalSheets {
  inputs : Array[String]
  width : Double
  height : Double
  dark : Bool
  hints : Map[String, String]
  normalized : Array[String]
  rewritten : Array[String]
  has_probes : Array[RelativeProbe]
  bundle : @renderer.PreparedExternalCss
}

///|
fn LiveDomLayout::prepare_styles(
  self : LiveDomLayout,
  doc : @html.Document,
  ctx : @renderer.RenderContext,
  dark : Bool,
) -> @renderer.PreparedRenderDocument {
  let hints = @css_prepare.inline_property_hints(self.html)
  let css = match self.sheets {
    Some(old) if old.width == self.viewport_w && old.height == self.viewport_h &&
      old.dark == dark && old.inputs == self.css && old.hints == hints => old.normalized
    _ => @css_prepare.prepare_external_css(
      self.css, self.viewport_w, self.viewport_h, scoped=true, dark~, document_html=self.html)
  }
  if css.any(fn(sheet) { sheet.contains("[data-emoon-css-empty]") || sheet.contains("[data-emoon-css-disabled]") }) {
    mark_css_states(doc.root)
  }
  let (rewritten, has_probes) = match self.sheets {
    Some(old) if old.normalized == css => (old.rewritten, old.has_probes)
    _ => prepare_descendant_lists(css)
  }
  // Evaluate against the current DOM, before adding any private markers.
  apply_descendant_lists(doc.root, has_probes)
  let bundle = match self.sheets {
    Some(old) if old.rewritten == rewritten => old.bundle
    _ => @renderer.prepare_external_css(rewritten)
  }
  self.sheets = Some({
    inputs: self.css, width: self.viewport_w, height: self.viewport_h,
    dark, hints, normalized: css, rewritten, has_probes, bundle,
  })
  @renderer.prepare_render_document_with_prepared_external_css(doc, ctx, bundle)
}

///|
/// A synchronous DOM query needs placement and computed scroll ranges.
/// Skip the display list and all icon I/O. A later paint can still reuse
/// the layout, but never an old list from before this measurement.
pub fn LiveDomLayout::ensure_geometry(self : LiveDomLayout) -> Unit {
  self.measure_geometry(None)
}

///|
fn LiveDomLayout::measure_geometry(self : LiveDomLayout, reveal : ScrollReveal?) -> Unit {
  if reveal is None && !self.dirty && self.source is Some(source) && source.probes is None { return }
  ignore(self.place_layout(None, reveal~))
  self.layout_count += 1
  self.cached = None
  self.dirty = false
}

///|
fn LiveDomLayout::place_layout(
  self : LiveDomLayout,
  probes : (Bool,Array[String],Map[String,Bool]?)?,
  reveal? : ScrollReveal? = None,
) -> (@model.PaintNode,LayoutSource) {
  let source = match self.source {
    Some(source) if source.probes == probes => source
    _ => {
      let doc = parse_layout_document(self.html)
      let ids = Map([])
      let mut prefix = "__emoon_vrt_"
      let doc = match probes {
        None => doc
        Some((live,suffixes,requested)) => {
          while self.html.contains(prefix) { prefix += "_" }
          { ..doc, root:diagnostic_element(doc.root,ids,prefix,live,suffixes,requested) }
        }
      }
      let dark = native_theme_is_dark()
      let ctx = { ..@renderer.RenderContext::default(),
        viewport_width:self.viewport_w, viewport_height:self.viewport_h,
        color_scheme:if dark {Dark} else {Light} }
      let styles = self.prepare_styles(doc, ctx, dark)
      let prepared = layout_document(doc,ctx,styles,probes,ids,prefix)
      prepared.icons.previous = self.recent_icons
      self.source = Some(prepared)
      self.reflows += 1
      prepared
    }
  }
  let root = self.scroll.place(source.root, source.layout, source.paint,
    source.viewport,self.scroll_x,self.scroll_y,source.effects,source.gutters,source.hints,reveal)
  self.sync_page_offset()
  (root,source)
}

///|
fn LiveDomLayout::render_layout(
  self : LiveDomLayout,
  probes : (Bool,Array[String],Map[String,Bool]?)?,
) -> (@model.PaintNode,DisplayList,LayoutSource) {
  let (root,source) = self.place_layout(probes)
  let dl = display_list_from_paint(root,self.viewport_w,self.viewport_h,self.scroll_x,
    self.scroll_y,self.icon_reader,source,self.scroll.ports.get(-1))
  // Keep only the rasters used by the current layout after its first paint.
  source.icons.previous = None
  self.recent_icons = Some(source.icons)
  self.layout_count += 1
  self.dirty = false
  self.cached = Some(dl)
  (root,dl,source)
}

///|
// The painter and the flex layout omit indentation. Retaining the
// extra nodes would break the node/box pairing in the text pass.
// Keep a whole flex text sequence when it includes real text, even
// across display:contents. Grids discard each empty item separately.
fn strip_container_whitespace(children : Array[@node.Node], flex : Bool) -> Unit {
  if !children.any(fn(c) { c.id == "#text" }) { return }
  let items = []
  let mut i = 0
  while i < children.length() {
    let first = i
    let child = children[i]
    i += 1
    if child.id != "#text" {
      items.push(child)
      continue
    }
    while flex && i < children.length() && children[i].id == "#text" {
      i += 1
    }
    let run = children[first:i]
    // A measure-only node, non-breaking space or other content
    // still occupies a slot.
    if !run.all(fn(c) {
      c.text is Some(text) &&
        text.iter().all(ch => ch is (' ' | '\t' | '\n' | '\r' | '\u{c}'))
    }) {
      for item in run { items.push(item) }
    }
  }
  if items.length() != children.length() {
    children.clear()
    children.append(items)
  }
}

///|
// Preserve the DOM through selector matching and inheritance. Flex layout and
// painting must then see the same child order, including out-of-flow siblings.
fn expand_flex_contents(
  node : @node.Node,
  hints : TextLayoutHints,
  grids : Array[(@node.Node, @values.Overflow, @values.Overflow, Bool)],
  wrapping : Array[@node.Node],
  block_parent? : Bool = true,
  intrinsic_parent? : Bool = false,
  definite_parent_height? : Bool = true,
) -> Unit {
  let s = node.style
  // Paint containment clips descendants to the padding box. Keep
  // explicit scroll containers and do not create an extra scroller.
  if s.display != Contents && s.overflow_x is (Visible | Clip) &&
    s.overflow_y is (Visible | Clip) &&
    node.dom_id is Some(id) &&
    hints.layers.get(id) is Some({ paint_clip: true, .. }) {
    s.overflow_x = Clip
    s.overflow_y = Clip
  }
  if reverse_scroll_y(s) { hints.positioned_overflow.bottom_origin = true }
  // The block pass hands a definite outer size to the wrapping flex
  // algorithm. Flex and grid parents already size their items directly.
  if block_parent && s.display is (Flex | InlineFlex) && s.writing_mode == HorizontalTb &&
    s.flex_wrap is (Wrap | WrapReverse) && !(s.position is (Absolute | Fixed)) &&
    (s.width is Length(_) || s.height is Length(_)) {
    wrapping.push(node)
  }
  if scrolls_left(s) ||
    (s.position == Relative && !(s.inset.left is Auto && s.inset.right is Auto)) {
    hints.needs_inline_alignment = true
  }
  let family = match node.dom_id {
    Some(uid) => hints.families.get(uid)
    None => None
  }
  if family is Some(f) { s.font_family = f }
  if node.dom_id is Some(uid) && hints.borders.get(uid) is Some(colors) {
    let base = s.border_color
    s.border_color = {
      top: colors.top.unwrap_or(base.top),
      right: colors.right.unwrap_or(base.right),
      bottom: colors.bottom.unwrap_or(base.bottom),
      left: colors.left.unwrap_or(base.left),
    }
  }
  if s.display is (Grid | InlineGrid) && s.writing_mode == HorizontalTb &&
     s.direction == Ltr &&
     (s.overflow_x is (Auto | Scroll | Hidden) || s.overflow_y is (Auto | Scroll | Hidden)) {
    // A grid item can overflow its own track toward the start even if
    // the tracks themselves use the default alignment.
    let inline_shift = s.justify_content is (Center | End | FlexEnd | Right) ||
      s.justify_items is (Center | End | FlexEnd | Right) ||
      node.children.any(fn(child) {
        let item = child.style
        item.justify_self is (Center | End) ||
          (item.position == Relative && !(item.inset.left is Auto && item.inset.right is Auto))
      })
    if inline_shift || s.align_content is (Center | End | FlexEnd) {
      grids.push((node, s.overflow_x, s.overflow_y, inline_shift))
    }
  }
  // A fixed flex container stretched between zero block insets has a
  // definite cross size before alignment, not just at paint time.
  if s.position == Fixed && s.display == Flex && s.height is Auto &&
     s.inset.top is Length(0.0) && s.inset.bottom is Length(0.0) &&
     s.margin.top is Length(0.0) && s.margin.bottom is Length(0.0) &&
     (s.box_sizing == BorderBox || (s.padding.top is Length(0.0) && s.padding.bottom is Length(0.0) &&
       s.border.top is Length(0.0) && s.border.bottom is Length(0.0))) {
    s.height = Percent(1.0)
  }
  if (node.id == "textarea" || node.id.has_prefix("textarea#") || node.id.has_prefix("textarea.")) &&
     s.font_family == "serif" { s.font_family = "monospace" }
  if node.dom_id is Some(uid) && hints.input_styles.get(uid) is Some(input) {
    s.pointer_events = if input.disabled { None } else { Auto }
    if !input.hidden { s.visibility = Visible } else if s.visibility is Visible {
      s.visibility = Hidden
    }
  }
  if node.dom_id is Some(uid) && hints.clip_svg.contains(uid) {
    s.overflow_x = Hidden
    s.overflow_y = Hidden
  }
  // Crater substitutes an opaque placeholder for exactly transparent img
  // backgrounds. Keep SVG transparency below one 8-bit alpha step instead,
  // without suppressing explicit author backgrounds (even placeholder gray).
  if node.src is Some(src) && (src.has_prefix("data:image/svg+xml") || is_svg_path(src)) && s.background_color.is_transparent() {
    s.background_color = @values.Color::rgba(0, 0, 0, 0.0001)
  }
  let block = if s.display == Contents { block_parent }
    else { s.display is (Block | FlowRoot | InlineBlock) }
  let definite_height = if s.display == Contents {
    definite_parent_height
  } else {
    s.height is Length(_) || (s.height is Percent(_) && definite_parent_height)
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
      if s.visibility != Visible { child.style.visibility = s.visibility }
      if (node.id == "textarea" || node.id.has_prefix("textarea#") || node.id.has_prefix("textarea.")) &&
         child.style.font_family == "serif" {
        child.style.font_family = "monospace"
      }
      if family is Some(f) { child.style.font_family = f }
      let autospace = hints.spaces_text(node.dom_id)
      if node.dom_id is Some(uid) && hints.normal_text.contains(uid) &&
         child.text is Some(text) && child.style.writing_mode == HorizontalTb &&
         normal_text_metrics(child.style.font_family, text, child.style.font_size, child.style.font_weight) is Some((height, baseline)) {
        if node.children.length() == 1 && baseline is Some(above) {
          hints.normal_lines[uid] = (height, above)
        }
        s.line_height = height
        child.style.line_height = height
        node.children[i] = measure_system_text(child, single_height=height, autospace~)
      } else {
        node.children[i] = measure_system_text(child, autospace~)
      }
    } else {
      let c = child.style
      // Generated boxes have a layout identity, but input belongs to
      // the originating element. Save it before flattening display:contents.
      if child.id is ("#pseudo::before" | "#pseudo::after") {
        // These declarations are absent from the DOM style walk.
        if c.position == Absolute { hints.has_absolute = true }
        if c.position == Fixed { hints.has_fixed = true }
        if node.dom_id is Some(uid) &&
          hints.pseudo_styles.get((uid, child.id)) is Some(input) {
          c.pointer_events = if input.disabled { None } else { Auto }
          c.visibility = if input.hidden { Hidden } else { Visible }
        } else {
          c.pointer_events = s.pointer_events
          c.visibility = s.visibility
        }
        if c.pointer_events != None {
          // Root and body may have synthetic style IDs but never a
          // renderer UID. A generated box must still retarget to its host.
          let host = if node.id == "body" || node.id.has_prefix("body#") || node.id.has_prefix("body.") {
            -2
          } else if node.id == "html" || node.id.has_prefix("html#") || node.id.has_prefix("html.") {
            -1
          } else { node.dom_id.unwrap_or(-1) }
          hints.pseudo_hosts[child.uid] = (extract_dom_id(node.id), host)
        }
      }
      // Crater retains an image's intrinsic ratio for percentage sizes.
      // A preferred ratio only sizes an automatic axis. With two definite
      // sizes the CSS box must be independent of the intrinsic dimensions.
      if s.display is (Block | FlowRoot | InlineBlock | Contents) &&
         c.aspect_ratio is Some(_) && c.width is (Length(_) | Percent(_)) &&
         (c.height is Length(_) || (c.height is Percent(_) && definite_height)) &&
         c.position is (Static | Relative) && html_image(child) {
        c.aspect_ratio = None
      }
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
      // The renderer turns an auto-sized replaced control into a fixed
      // intrinsic width. Restore auto where the flex cross axis stretches it.
      if column && child.dom_id is Some(uid) && hints.auto_inputs.contains(uid) &&
         (c.align_self == Stretch || (c.align_self == Auto && s.align_items == Stretch)) &&
         c.position != Absolute && c.position != Fixed &&
         !(c.margin.left is Auto) && !(c.margin.right is Auto) {
        c.width = Auto
      }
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
      expand_flex_contents(
        child, hints, grids, wrapping,
        block_parent=block, definite_parent_height=definite_height,
        intrinsic_parent=intrinsic && (s.display == Block || (column && c.flex_basis is Auto)),
      )
    }
  }
  // Count rendered items before display:contents changes their parent.
  if !hints.markers.is_empty() { number_ordered_items(node, hints.markers) }
  match node.style.display {
    Flex | InlineFlex | Contents | Block | Grid | InlineGrid => {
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
      if s.display is (Grid | InlineGrid | Flex | InlineFlex) {
        strip_container_whitespace(node.children, s.display is (Flex | InlineFlex))
        // Distributed alignment falls back to flex-start with a single item.
        // This is the physical end when the main axis runs in reverse.
        if s.display is (Flex | InlineFlex) && s.justify_content == SpaceBetween &&
          s.flex_direction is (RowReverse | ColumnReverse) && node.children is [only] &&
          !(only.style.position is (Absolute | Fixed)) {
          s.justify_content = FlexStart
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
        // Absolutely positioned blocks establish an independent formatting
        // context. Keep child margins inside their intrinsic height.
        if s.position is (Absolute | Fixed) && s.overflow_x == Visible &&
           s.overflow_y == Visible && node.children.any(fn(c) {
             !(c.style.position is (Absolute | Fixed)) &&
             (!(c.style.margin.top is Length(0.0)) || !(c.style.margin.bottom is Length(0.0)))
           }) {
          s.display = FlowRoot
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
fn fix_capped_widths(node : @node.Node, box : @core_layout.Layout, hints : TextLayoutHints) -> Bool {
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
      if s.display is (Grid | InlineGrid) && fix_grid_image_size(node.children[i], box.children[i]) {
        changed = true
      }
      // A single auto track cannot shrink its item below the minimum
      // imposed by in-flow fixed-width blocks. Honor explicit zero minima,
      // scrollable items and minmax(0, ...) tracks.
      if s.display == Grid && s.writing_mode == HorizontalTb &&
        s.grid_template_columns is ([] | [Auto]) && s.grid_auto_columns is ([] | [Auto]) &&
        node.children.length() == 1 && c.display == Block && c.overflow_x == Visible &&
        c.width is Auto && c.min_width is Auto && c.max_width is Auto &&
        c.position is (Static | Relative) && c.writing_mode == HorizontalTb {
        let item = box.children[i]
        let children = node.children[i].children
        if children.length() == item.children.length() {
          for j, block in children {
            let b = item.children[j]
            if block.id == b.id && block.style.position is (Static | Relative) &&
              block.style.display == Block && block.style.width is Length(_) &&
              block.style.max_width is Auto {
              let floor = b.width + b.margin.left + b.margin.right +
                item.padding.left + item.padding.right + item.border.left + item.border.right
              if floor > item.width && floor > scroll_length(c.min_width, item.width).unwrap_or(0.0) {
                c.min_width = Length(floor)
                changed = true
              }
            }
          }
        }
      }
      // The grid pass may give an auto-width block the full containing
      // width despite also placing it after its leading margin. Restore
      // the stretch width before sizing its tracks, respecting box sizing.
      if s.display is (Block | FlowRoot | InlineBlock) && s.writing_mode == HorizontalTb &&
        c.display == Grid && c.width is Auto && c.position is (Static | Relative) &&
        c.writing_mode == HorizontalTb {
        let item = box.children[i]
        let content = box.width - box.padding.left - box.padding.right - box.border.left - box.border.right
        let leading = scroll_length(c.margin.left, content).unwrap_or(0.0)
        let trailing = scroll_length(c.margin.right, content).unwrap_or(0.0)
        let margins = leading + trailing
        if margins != 0 && content > 0 {
          let edges = if c.box_sizing == BorderBox { 0.0 } else {
            item.padding.left + item.padding.right + item.border.left + item.border.right
          }
          let low = scroll_length(c.min_width, content).unwrap_or(0.0)
          let high = scroll_length(c.max_width, content)
          fn constrain(value : Double) -> Double {
            value.min(high.unwrap_or(value)).max(low)
          }
          let preferred = content - margins - edges
          let width = constrain(preferred)
          // A min/max constraint can already cap the border box while
          // track sizes still reflect the entire first-pass width.
          if item.width == constrain(content - edges) + edges {
            // Grid percentages otherwise resolve again against the reduced
            // track area instead of the containing block.
            if c.margin.left is (Percent(_) | Calc(_, _)) {
              c.margin = { ..c.margin, left: Length(leading) }
            }
            if c.margin.right is (Percent(_) | Calc(_, _)) {
              c.margin = { ..c.margin, right: Length(trailing) }
            }
            c.width = if width == preferred { Calc(-margins - edges, 1.0) } else { Length(width) }
            changed = true
          }
        }
      }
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
      // The row's intrinsic cross size can be a single line even when
      // its fixed-width text item has already wrapped. Feed that content
      // height into the existing second pass before positioning siblings.
      if s.display is (Flex | InlineFlex) && s.flex_direction == Row &&
        s.writing_mode == HorizontalTb && c.writing_mode == HorizontalTb &&
        c.display == Inline && c.position == Static && c.width is Length(w) && w > 0 &&
        c.height is Auto && c.min_height is Auto && c.max_height is Auto &&
        c.align_self != Stretch && (c.align_self != Auto || s.align_items != Stretch) &&
        node.children[i].children is [leaf] && leaf.id == "#text" &&
        leaf.style.white_space == Normal && c.line_height > 0 &&
        box.children[i].children is [run] && run.id == leaf.id &&
        run.height > c.line_height && box.children[i].height == c.line_height &&
        run.y == 0 && @linux_text.require_grayscale_raster() is Ok(_) {
        c.min_height = Length(run.height)
        changed = true
      }
      if fit_text_inline(node, node.children[i], box.children[i], hints) { changed = true }
      if fix_capped_widths(node.children[i], box.children[i], hints) {
        changed = true
      }
    }
  }
  wrap_ideographic_tail(node, box, hints) || changed
}

///|
// Usually the body can be laid out directly against the viewport. Preserve
// the html box when its edges affect the body's origin or available width,
// or a relative offset needs an in-flow parent to position the body.
fn document_box(
  body : @node.Node,
  prepared : @renderer.PreparedRenderDocument,
  doc : @html.Document,
  ctx : @renderer.RenderContext,
) -> @node.Node {
  let root = doc.root
  guard prepared.body_uses_document_root_style else { return body }
  let width = ctx.viewport_width
  let style = prepared.doc_root_style
  fn has_edges(edges : @values.Rect[@values.Dimension]) -> Bool {
    for d in [edges.top, edges.right, edges.bottom, edges.left] {
      if scroll_length(d, width) is Some(px) && px != 0 { return true }
    }
    false
  }
  let explicit_height = scroll_length(style.height, ctx.viewport_height)
  fn cascade(el : @html.Element, selector : @css.Element) {
    let inline = if el.style is Some(css) &&
      @css.parse_stylesheet("*{" + css + "}").rules is [rule] {
      rule.declarations
    } else { [] }
    let media = @css.MediaEnvironment::with_color_scheme(
      width, ctx.viewport_height, ctx.color_scheme,
    )
    @css.cascade_element_indexed(
      selector, prepared.indexed_stylesheets, inline, Some(media),
    )
  }
  // For an in-flow percentage height the containing block must have
  // a definite height. A legacy quirks fragment can use the viewport.
  let body = if !doc.quirks_mode && explicit_height is None &&
    body.style.height is Percent(_) && !(body.style.position is (Fixed | Absolute)) {
    let copy = @node.Node::with_uid_and_measure(
      body.id, body.uid, { ..body.style, height: Auto }, body.children,
      body.measure, body.text, src=body.src,
    )
    copy.set_dom_id(body.dom_id)
    copy
  } else { body }
  // Crater has already included the edges in length dimensions. For
  // content-box percentages keep the percentage live and add just the
  // fixed edges. Only consult the authored box sizing when necessary.
  let bs = body.style
  let body = if (bs.width is (Percent(_) | Calc(_, _)) ||
    bs.height is (Percent(_) | Calc(_, _))) &&
    (has_edges(bs.padding) || has_edges(bs.border)) {
    let el = prepared.render_root
    let mut selector = @css.Element::with_classes(el.tag, el.classes)
      .set_parent(prepared.doc_root_selector)
    if el.id is Some(id) { selector = selector.set_id(id) }
    el.attributes.each(fn(k,v) {
      if k != @renderer.crater_dom_id_attr { selector = selector.set_attribute(k,v) }
    })
    let rules = cascade(el, selector)
    if rules.get_value("box-sizing") == Some("border-box") { body } else {
      fn expand(value : @values.Dimension, edges : Array[@values.Dimension]) -> @values.Dimension {
        let mut extra = 0.0
        for edge in edges {
          guard edge is Length(px) else { return value }
          extra += px
        }
        if extra == 0 { return value }
        match value {
          Percent(p) => Calc(extra, p)
          Calc(px, p) => Calc(px + extra, p)
          _ => value
        }
      }
      let b = bs.border
      let p = bs.padding
      let copy = @node.Node::with_uid_and_measure(
        body.id, body.uid, { ..bs,
          width: expand(bs.width, [p.left, p.right, b.left, b.right]),
          height: expand(bs.height, [p.top, p.bottom, b.top, b.bottom]),
        }, body.children, body.measure, body.text, src=body.src,
      )
      copy.set_dom_id(body.dom_id)
      copy
    }
  } else { body }
  // CSS Backgrounds 3: only a transparent document root without an
  // image can take the body's background. Otherwise the body must paint
  // as an ordinary box, in front of unscoped negative descendants.
  let propagate = style.display != None && style.background_color.is_transparent() &&
    style.background_image is None && bs.display != None &&
    style.contain == @style.Contain::none() && bs.contain == @style.Contain::none()
  if !propagate || style.opacity < 1.0 ||
    has_edges(style.margin) || has_edges(style.padding) || has_edges(style.border) ||
    style.margin.left is Auto || style.margin.right is Auto ||
    style.position == Relative || body.style.position is (Absolute | Fixed) ||
    !body.style.transform.is_none() || !style.transform.is_none() ||
    style.display is (Grid | Flex | InlineGrid | InlineFlex) ||
    scroll_length(style.min_height, ctx.viewport_height).unwrap_or(0.0) > 0 ||
    scroll_length(style.max_height, ctx.viewport_height) is Some(_) ||
    (body.style.height is (Percent(_) | Calc(_, _)) && explicit_height is Some(_)) ||
    scroll_length(style.width, width).unwrap_or(width) != width ||
    scroll_length(style.min_width, width).unwrap_or(0.0) > width ||
    (body.style.position == Relative && has_edges(body.style.inset)) {
    // The document style normally has an auto width substituted with
    // the viewport before root selection. As a real box, auto must leave
    // space for both margins, borders and padding; an explicit width must not.
    let rules = cascade(root, prepared.doc_root_selector)
    let box = match rules.get_value("width") {
      None | Some("auto" | "initial" | "unset") => { ..style, width: Auto }
      _ => { ..style, width: style.width }
    }
    // A percentage on the root resolves against the initial containing
    // block. Resolve it once, before intrinsic layout can expand it to fit
    // overflowing children. The engine expects border-box dimensions.
    let content = rules.get_value("box-sizing") != Some("border-box")
    fn outer(
      property : String,
      value : @values.Dimension,
      basis : Double,
      a : @values.Dimension, b : @values.Dimension,
      c : @values.Dimension, d : @values.Dimension,
    ) -> @values.Dimension {
      let size = if value is (Percent(_) | Calc(_, _)) {
        scroll_length(value, basis).unwrap_or(0.0)
      } else if value is Length(_) && content &&
        (a is (Percent(_) | Calc(_, _)) || b is (Percent(_) | Calc(_, _))) &&
        rules.get_value(property) is Some(raw) &&
        @computed.parse_dimension(raw) is Length(px) {
        // The early border-box conversion used the element's width as
        // the padding basis. Return to the declared content dimension.
        px
      } else { return value }
      let extra = if content {
        scroll_length(a, width).unwrap_or(0.0) + scroll_length(b, width).unwrap_or(0.0) +
        scroll_length(c, width).unwrap_or(0.0) + scroll_length(d, width).unwrap_or(0.0)
      } else { 0.0 }
      Length(size.max(0.0) + extra)
    }
    let p = box.padding
    let b = box.border
    fn horizontal(property, value) {
      outer(property, value, width, p.left, p.right, b.left, b.right)
    }
    fn vertical(property, value) {
      outer(property, value, ctx.viewport_height, p.top, p.bottom, b.top, b.bottom)
    }
    box.width = horizontal("width", box.width)
    box.min_width = horizontal("min-width", box.min_width)
    box.max_width = horizontal("max-width", box.max_width)
    box.height = vertical("height", box.height)
    box.min_height = vertical("min-height", box.min_height)
    box.max_height = vertical("max-height", box.max_height)
    if propagate {
      // Transfer the color once. The body keeps its input region and
      // stacking order even though its background now covers the canvas.
      box.background_color = bs.background_color
      bs.background_color = @values.Color::transparent()
    }
    @node.Node::new("html", box, [body])
  } else {
    body
  }
}

///|
fn positioned_with_style(node : @node.Node, style : @style.Style) -> @node.Node {
  let copy = @node.Node::with_uid_and_measure(
    node.id, node.uid, style, node.children, node.measure, node.text, src=node.src,
  )
  copy.set_dom_id(node.dom_id)
  copy
}

///|
// Chromium stores a resolved percentage in 1/64 CSS pixel layout units.
// Quantize insets and dimensions separately, before subtracting the two
// from a trailing edge. Rounding the final position would lose that carry.
fn positioned_unit(d : @values.Dimension, size : Double) -> @values.Dimension {
  if d is Percent(p) {
    let n = size * p * 64.0
    Length((if n < 0 { n.ceil() } else { n.floor() }) / 64.0)
  } else { d }
}

///|
fn positioned_dimensions(node : @node.Node, port : LayoutBox) -> @node.Node {
  let s = node.style
  let edges = s.inset
  positioned_with_style(node, {
    ..s,
    inset: {
      left: positioned_unit(edges.left, port.width), right: positioned_unit(edges.right, port.width),
      top: positioned_unit(edges.top, port.height), bottom: positioned_unit(edges.bottom, port.height),
    },
    width: positioned_unit(s.width, port.width), height: positioned_unit(s.height, port.height),
  })
}

///|
fn establishes_fixed_box(node : @node.Node, hints : TextLayoutHints) -> Bool {
  let s = node.style
  s.display != Contents && (s.contain.layout || s.contain.paint ||
    s.has_filter || !s.transform.is_none() ||
    (node.dom_id is Some(id) && hints.fixed_containers.contains(id)))
}

///|
// A descendant fixed to a transformed or containing box moves and
// scrolls like an absolute child. Use a private style so viewport-fixed
// peers with the same declarations keep their original positioning.
fn prepare_positioned_boxes(
  root : @node.Node,
  hints : TextLayoutHints,
  effects : Map[Int, ScrollStyle],
) -> Unit {
  let boxes = hints.local_fixed
  fn walk(parent : @node.Node, contained : Bool) -> Unit {
    if parent.style.display == None { return }
    let contained = contained || establishes_fixed_box(parent, hints)
    for i, node in parent.children {
      if contained && node.style.position == Fixed {
        let copy = positioned_with_style(node, { ..node.style, position: Absolute })
        boxes[node.uid] = true
        parent.children[i] = copy
      } else if node.dom_id is Some(id) && effects.get(id) is Some({ sticky: true, .. }) {
        // Crater otherwise applies sticky insets as relative offsets
        // during layout. Measure the normal-flow box, then constrain its
        // placement once the scrollport and containing box are known.
        hints.sticky_insets[id] = node.style.inset
        parent.children[i] = positioned_with_style(node, {
          ..node.style,
          inset: { left: Auto, right: Auto, top: Auto, bottom: Auto },
        })
      }
      if !node.children.is_empty() { walk(parent.children[i], contained) }
    }
  }
  if hints.has_fixed || hints.has_sticky { walk(root, false) }
}

///|
// Track the containing block in unscrolled layout coordinates. The
// padding edge positions children; scroll overflow uses the border origin.
priv struct PositionedBlock {
  uid : Int
  x : Double
  y : Double
  padding_box : LayoutBox
  rtl : Bool
}

///|
// Absolute children belong to the overflow of their containing block.
// Intervening static boxes do not gain a scroll range, even when visible.
// Collect only the bypasses. Direct children use the normal flow walk.
priv struct PositionedOverflow {
  bypass : Map[Int, Bool]
  edges : Map[Int, (Double, Double)]
  starts : Map[Int, (Double, Double)]
  mut bottom_origin : Bool
  translations : Map[Int, (@values.Dimension, @values.Dimension)]
}

///|
// The individual translate property is not included in Crater's x/y.
// Use the same border-box reference for scroll bounds and placement.
fn PositionedOverflow::translation(
  self : PositionedOverflow,
  node : @node.Node,
  box : @core_layout.Layout,
) -> (Double, Double) {
  guard !self.translations.is_empty() && node.dom_id is Some(id) &&
    self.translations.get(id) is Some((dx, dy)) else { return (0.0, 0.0) }
  (scroll_length(dx, box.width).unwrap_or(0.0),
   scroll_length(dy, box.height).unwrap_or(0.0))
}

///|
fn PositionedOverflow::add_box(
  self : PositionedOverflow,
  block : PositionedBlock,
  child : @node.Node,
  box : @core_layout.Layout,
  x : Double,
  y : Double,
) -> Unit {
  self.bypass[child.uid] = true
  let (right, bottom) = self.edges.get(block.uid).unwrap_or((0.0, 0.0))
  let w = if box.overflow_x == Visible {
    box.width.max(overflow_end(child, box, true, self))
  } else { box.width }
  let h = if box.overflow_y == Visible {
    box.height.max(overflow_end(child, box, false, self))
  } else { box.height }
  let (dx, dy) = self.translation(child, box)
  self.edges[block.uid] = (right.max(x + dx - block.x + w), bottom.max(y + dy - block.y + h))
  let left = x + dx - block.x - (if box.overflow_x == Visible {
    (overflow_end(child, box, true, self, reverse=true) - box.width).max(0.0)
  } else { 0.0 })
  let top = y + dy - block.y - (if self.bottom_origin && box.overflow_y == Visible {
    (overflow_end(child, box, false, self, reverse=true) - box.height).max(0.0)
  } else { 0.0 })
  let (prev_left, prev_top) = self.starts.get(block.uid).unwrap_or((left, top))
  self.starts[block.uid] = (prev_left.min(left), prev_top.min(top))
}

///|
// A static position is the margin box where the child would appear in
// normal flow. This parent can differ from the positioning containing
// block, which still supplies the percentage basis and explicit insets.
fn block_position(
  parent : @style.Style,
  box : @core_layout.Layout,
  style : @style.Style,
  placed : @core_layout.Layout,
  x : Double,
  y : Double,
  owner : PositionedBlock,
  flow_y : Double?,
) -> @core_layout.Layout {
  let edges = style.inset
  let port = owner.padding_box
  let fixed = style.position == Fixed
  fn length(d : @values.Dimension) -> Double {
    scroll_length(positioned_unit(d, port.width), port.width).unwrap_or(0.0)
  }
  let mut px = placed.x
  let mut py = placed.y
  if edges.left is Auto && edges.right is Auto {
    let start = box.border.left + box.padding.left + length(style.margin.left)
    let end = box.width - box.border.right - box.padding.right -
      length(style.margin.right) - placed.width
    let rtl = scrolls_left(parent)
    let origin = match style.justify_self {
      Center => (start + end) / 2
      End => if rtl { start } else { end }
      _ => if rtl { end } else { start }
    }
    px = origin + style.transform.compute_translate_x(placed.width)
    if fixed { px += x }
  } else if owner.rtl && !(edges.left is Auto || edges.right is Auto) &&
    !(style.margin.left is Auto || style.margin.right is Auto) &&
    style.width is (Auto | Length(_) | Percent(_)) {
    // With both insets, anchor the used width to inline start. This also
    // covers a stretched auto width that ends up clamped by min/max.
    px = port.x + port.width - length(edges.right) - length(style.margin.right) -
      placed.width + style.transform.compute_translate_x(placed.width)
    if !fixed { px -= x }
  }
  if edges.top is Auto && edges.bottom is Auto && flow_y is Some(top) {
    py = top + length(style.margin.top) + style.transform.compute_translate_y(placed.height)
    if fixed { py += y }
  }
  if px == placed.x && py == placed.y { placed } else { { ..placed, x: px, y: py } }
}

///|
/// Resolve fixed and absolute descendants against their own containing
/// blocks. Preserve the real parent, static positions on auto axes and
/// original identities for scroll, geometry queries, hit testing and paint.
fn place_positioned_boxes(
  root : @node.Node,
  layout : @core_layout.Layout,
  prepared : @renderer.PreparedRenderDocument,
  ctx : @renderer.RenderContext,
  hints : TextLayoutHints,
  gutters : Map[Int, ScrollbarGutter],
) -> Unit {
  let overflow = hints.positioned_overflow
  overflow.bypass.clear()
  overflow.edges.clear()
  overflow.starts.clear()
  fn walk(
    parent : @node.Node,
    box : @core_layout.Layout,
    x : Double,
    y : Double,
    nested : Bool,
    absolute : PositionedBlock,
    fixed : PositionedBlock,
  ) -> Unit {
    let s = parent.style
    if s.display == None { return }
    let contains_fixed = establishes_fixed_box(parent, hints)
    let positioned = s.position != Static ||
      (parent.dom_id is Some(id) && hints.sticky_insets.contains(id))
    // SVG graphic offsets use absolute layout internally. The SVG
    // viewport owns those coordinates even when it is statically positioned.
    let absolute = if (positioned || contains_fixed || svg_viewport(parent)) &&
      s.display != Contents {
      let bar = parent.dom_id.bind(id => gutters.get(id))
      let width = if bar is Some(g) { g.inline_size() } else { 0.0 }
      let height = if bar is Some(g) && g.horizontal { g.height } else { 0.0 }
      let left = if bar is Some(g) && (s.direction == Rtl || g.both) {
        width.min(g.width)
      } else { 0.0 }
      PositionedBlock::{
        uid: parent.uid, x, y, rtl: scrolls_left(s),
        padding_box: {
          id: "", tag: "", x: x + box.border.left + left, y: y + box.border.top,
          width: (box.width - box.border.left - box.border.right - width).max(0.0),
          height: (box.height - box.border.top - box.border.bottom - height).max(0.0),
        },
      }
    } else { absolute }
    let fixed = if contains_fixed { absolute } else { fixed }
    let rebase = nested || s.position is (Absolute | Fixed) ||
      s.display is (Grid | InlineGrid)
    let columns = rtl_grid_columns(parent, box)
    let mut auto_item = 0
    let block = s.display is (Block | FlowRoot) && s.writing_mode == HorizontalTb &&
      !svg_viewport(parent)
    let mut flow_y = if block { Some(box.border.top + box.padding.top) } else { None }
    let mut j = 0
    for i, child in box.children {
      j = matching_child(parent, j)
      if j >= parent.children.length() { break }
      let node = parent.children[j]
      j += 1
      if node.id != child.id || node.style.display == None { continue }
      if columns is Some(tracks) && !(node.style.position is (Absolute | Fixed)) {
        box.children[i] = align_rtl_grid_item(s, node.style, child, tracks, auto_item)
        auto_item += 1
      } else if s.display is (Block | FlowRoot) && s.writing_mode == HorizontalTb &&
         (scrolls_left(s) || (node.style.position == Relative && s.overflow_x is (Hidden | Auto | Scroll))) {
        box.children[i] = align_horizontal_block(box, node, child, scrolls_left(s))
      }
      let fixed_child = hints.local_fixed.contains(node.uid)
      let viewport_fixed = node.style.position == Fixed
      let owner = if fixed_child || viewport_fixed { fixed } else { absolute }
      let indirect = node.style.position == Absolute && owner.uid != parent.uid
      let edges = node.style.inset
      let static_x = edges.left is Auto && edges.right is Auto
      let static_y = edges.top is Auto && edges.bottom is Auto
      // The layout engine models reserved scrollbars as extra padding.
      // Resolve lengths against the remaining padding box, even for
      // directly positioned children of a scroller.
      let reserved = node.style.position == Absolute && !indirect &&
        (parent.dom_id is Some(id) && gutters.get(id) is Some(g) &&
          (g.inline_size() > 0 || g.horizontal))
      if fixed_child || reserved || (node.style.position == Absolute &&
        (indirect || (contains_fixed && !positioned)) && !(static_x && static_y)) {
        let port = owner.padding_box
        let style = @style.Style::default()
        style.position = Relative
        style.width = Length(port.width)
        style.height = Length(port.height)
        let wrapper = @node.Node::new("", style, [positioned_dimensions(node, port)])
        let measured = @renderer.compute_layout_from_render_root(wrapper, prepared, ctx)
        if measured.children is [placed] && placed.id == child.id {
          box.children[i] = {
            ..placed,
            x: if static_x && !fixed_child { child.x } else { placed.x + port.x - x },
            y: if static_y && !fixed_child { child.y } else { placed.y + port.y - y },
          }
        }
      } else if rebase && node.style.position == Fixed {
        let viewport = @node.Node::new("", @style.Style::default(), [node])
        let measured = @renderer.compute_layout_from_render_root(viewport, prepared, ctx)
        if measured.children is [placed] && placed.id == child.id {
          box.children[i] = placed
        }
      }
      if block && node.style.position is (Absolute | Fixed) {
        box.children[i] = block_position(
          s, box, node.style, box.children[i], x, y, owner, flow_y,
        )
      } else if flow_y is Some(_) && !(node.style.position is (Absolute | Fixed)) {
        let placed = box.children[i]
        let item = node.style
        // Ignore visual offsets when finding the end of normal flow.
        // Mixed inline runs and floats need the engine's own line boxes.
        flow_y = if item.display is (Block | FlowRoot | Flex | Grid) && item.float == None &&
          node.id != "#text" {
          let height = box.height - box.border.top - box.border.bottom -
            box.padding.top - box.padding.bottom
          Some(placed.y + placed.height + placed.margin.bottom -
            relative_block_delta(item, height.max(0)) - item.transform.compute_translate_y(placed.height))
        } else { None }
      }
      let actual = box.children[i]
      let ax = x + actual.x
      let ay = y + actual.y
      if !node.children.is_empty() {
        walk(node, actual, ax, ay, rebase, absolute, fixed)
      }
      // Postorder includes visible overflow from nested positioned boxes.
      if indirect { overflow.add_box(owner, node, actual, ax, ay) }
    }
  }
  let initial : PositionedBlock = {
    uid: root.uid, x: layout.x, y: layout.y, rtl: scrolls_left(prepared.doc_root_style),
    padding_box: {
      id: "", tag: "", x: 0, y: 0,
      width: ctx.viewport_width, height: ctx.viewport_height,
    },
  }
  walk(root, layout, layout.x, layout.y, false, initial, initial)
}

///|
fn layout_document(
  doc : @html.Document, ctx : @renderer.RenderContext, prepared : @renderer.PreparedRenderDocument,
  probes : (Bool,Array[String],Map[String,Bool]?)?,
  ids : Map[String,Array[String]], prefix : String,
) -> LayoutSource {
  let masks = Map([])
  let insets = Map([])
  let inert = Map([])
  // Only rule out required classes at this point. The style passes
  // below can synthesize attributes for scrollbars, SVG and controls,
  // but never introduce a class absent from the whole document.
  narrow_style_candidates(
    doc.root, prepared.indexed_stylesheets, sources=prepared.stylesheets,
    classes_only=true,
  )
  let doc = { ..doc, root: resolve_cyclic_vars(doc.root, prepared, ctx) }
  // Crater shares declaration arrays between the stylesheet, selector
  // indexes and other pages using this external CSS. Restore the original
  // cascade after layout, including when the next DOM changes direction.
  let restore : Array[() -> Unit] = []
  normalize_box_edges(prepared, restore)
  expand_box_rules(prepared, restore)
  let gutters = Map([])
  let effects = Map([])
  let hints : TextLayoutHints = {
    scroll_margins: Map([]), scroll_padding: Map([]),
    document_height: scroll_length(prepared.doc_root_style.height, ctx.viewport_height),
    viewport_bar: viewport_scrollbar(doc),
    has_fixed: false, has_sticky: false, has_absolute: false, needs_inline_alignment: false,
    sticky_insets: Map([]), fixed_containers: Map([]),
    positioned_overflow: {
      bypass: Map([]), edges: Map([]), starts: Map([]), bottom_origin: false, translations: Map([]),
    },
    paint_order: None, layers: Map([]), local_fixed: Map([]),
    page_anchor: true,
    flow_anchor: true,
    anchor_order: [],
    live_anchors: Map([]),
    families: Map([]), normal_text: Map([]), normal_lines: Map([]), placed_text: Map([]),
    auto_inputs: Map([]), button_edges: Map([]),
    autospace: Map([]), clip_svg: Map([]),
    input_styles: Map([]), pseudo_styles: Map([]),
    wrapped: Map([]),
    markers: Map([]),
    corner_shapes: Map([]), placed_corners: Map([]), pseudo_hosts: Map([]),
    borders: Map([]),
  }
  resolve_display_vars(doc.root, prepared, ctx, masks, gutters, inert, effects, hints)
  resolve_pre_fonts(doc.root, prepared, ctx)
  resolve_sprite_icons(doc.root)
  narrow_style_candidates(
    doc.root, prepared.indexed_stylesheets, sources=prepared.stylesheets,
  )
  // Crater may copy the body to propagate document styles without
  // retaining its DOM id. Restore that identity for per-element effects.
  fn identify(node : @node.Node, element : @html.Element) -> Unit {
    if node.dom_id is None &&
      element.attributes.get(@renderer.crater_dom_id_attr) is Some(value) {
      let uid = @string.parse_int(value) catch { _ => -1 }
      if uid >= 0 { node.set_dom_id(Some(uid)) }
    }
  }
  let body = @renderer.build_render_root_node(doc, ctx, prepared)
  identify(body, prepared.render_root)
  let node = document_box(body, prepared, doc, ctx)
  let wrapped = body.uid != node.uid
  if wrapped { identify(node, doc.root) }
  let grids = []
  let wrapping = []
  expand_flex_contents(node, hints, grids, wrapping)
  prepare_positioned_boxes(node, hints, effects)
  fn compute(root : @node.Node, ctx : @renderer.RenderContext) -> @core_layout.Layout {
    // Crater first aligns the tracks, then applies alignment again to the
    // union of the items of a scroll container. Suppress only the second
    // shift. Restore actual scrollability before reserving bars and paint.
    for (grid, x, y, inline_shift) in grids {
      let style = grid.style
      if x is (Auto | Scroll | Hidden) && inline_shift {
        style.overflow_x = Clip
      }
      if y is (Auto | Scroll | Hidden) && style.align_content is (Center | End | FlexEnd) {
        style.overflow_y = Clip
      }
    }
    // When the HTML box is in the tree, the layout engine resolves its
    // own width. Do not also constrain its containing block to that width.
    let doc_style = prepared.doc_root_style
    let width = doc_style.width
    let limit = doc_style.max_width
    if wrapped {
      doc_style.width = Auto
      doc_style.max_width = Auto
    }
    // The render tree stores definite outer dimensions. The flex wrap
    // pass adds padding and borders to length values again. Account for
    // the current scrollbar reservations on each layout pass.
    fn inner(d : @values.Dimension, padding_start, padding_end, border_start, border_end) {
      guard d is Length(px) else { return d }
      fn fixed(v) { scroll_length(v, 0.0).unwrap_or(0.0) }
      let padding = fixed(padding_start) + fixed(padding_end)
      let border = fixed(border_start) + fixed(border_end)
      Length((px - padding - border).max(0.0))
    }
    let outer = wrapping.map(fn(node) {
      let s = node.style
      let size = (s.width, s.height)
      s.width = inner(s.width, s.padding.left, s.padding.right, s.border.left, s.border.right)
      s.height = inner(s.height, s.padding.top, s.padding.bottom, s.border.top, s.border.bottom)
      size
    })
    let box = @renderer.compute_layout_from_render_root(root, prepared, ctx)
    for i, node in wrapping {
      node.style.width = outer[i].0
      node.style.height = outer[i].1
    }
    if hints.has_fixed || hints.has_absolute || hints.needs_inline_alignment {
      place_positioned_boxes(root, box, prepared, ctx, hints, gutters)
    }
    if wrapped {
      doc_style.width = width
      doc_style.max_width = limit
    }
    // An explicit root height cannot grow when its child's margins or
    // descendants overflow. Keep that overflow in the scroll calculation.
    let box = if wrapped && root.style.height is Length(h) {
      let top = box.padding.top + box.border.top
      let bottom = box.padding.bottom + box.border.bottom
      let min = scroll_length(root.style.min_height, ctx.viewport_height).unwrap_or(0.0)
      let max = scroll_length(root.style.max_height, ctx.viewport_height).unwrap_or(h)
      { ..box, height: h.min(max).max(min).max(top + bottom) }
    } else { box }
    // A static HTML element is not a containing block for an absolutely
    // positioned body. Resolve that body's origin against the viewport.
    let box = if wrapped && root.style.position == Static && box.children is [child] &&
      body.style.position == Absolute && root.style.transform.is_none() {
      let inset = body.style.inset
      fn place(before, after, viewport, size, lead, tail, fallback) {
        if scroll_length(before, viewport) is Some(start) {
          start + lead
        } else if scroll_length(after, viewport) is Some(end) {
          viewport - end - size - tail
        } else { fallback }
      }
      let x = place(inset.left, inset.right, ctx.viewport_width, child.width,
        child.margin.left, child.margin.right, child.x + box.x)
      let y = place(inset.top, inset.bottom, ctx.viewport_height, child.height,
        child.margin.top, child.margin.bottom, child.y + box.y)
      { ..box, children: [{ ..child, x: x - box.x, y: y - box.y }] }
    } else { box }
    let box = if wrapped && root.style.position == Relative {
      let inset = root.style.inset
      fn delta(a, b, size) {
        scroll_length(a, size).unwrap_or(-scroll_length(b, size).unwrap_or(0.0))
      }
      { ..box,
        x: box.x + delta(inset.left, inset.right, ctx.viewport_width),
        y: box.y + delta(inset.top, inset.bottom, ctx.viewport_height),
      }
    } else { box }
    for (grid, x, y, _) in grids {
      grid.style.overflow_x = x
      grid.style.overflow_y = y
    }
    box
  }
  let (node,layout,viewport) = layout_viewport(
    node, body, prepared.doc_root_style, hints, gutters, ctx, fn(node, area) {
      let first = compute(node, area)
      let (node, auto) = apply_auto_gutters(node, first, gutters, insets, hints.positioned_overflow)
      if fix_capped_widths(node, first, hints) || auto {
        let second = compute(node, area)
        let (node,coupled) = apply_auto_gutters(node, second, gutters, insets, hints.positioned_overflow)
        (node, if coupled { compute(node, area) } else { second })
      } else { (node,first) }
    },
  )
  fn refine(n : @node.Node, box : @core_layout.Layout, item : Bool) -> Unit {
    if n.children.length() != box.children.length() { return }
    shape_single_inline(n, box, item, hints)
    let items = n.style.display is (Grid | InlineGrid | Flex | InlineFlex)
    for i, child in n.children {
      if child.id == box.children[i].id { refine(child, box.children[i], items) }
    }
  }
  refine(node, layout, false)
  for i = restore.length() - 1; i >= 0; i = i - 1 {
    restore[i]()
  }
  { root:node,layout,viewport,paint:@paint_render.from_node_and_layout(node,layout),
    effects,hints,gutters,masks,insets,inert,probes,ids,prefix,
    icons:IconRasterCache::new(), ink:InkCache::new() }
}

///|
fn display_list_from_paint(
  root : @model.PaintNode,
  viewport_width : Double,
  viewport_height : Double,
  scroll_x : Double,
  scroll_y : Double,
  icon_reader : (String) -> String?,
  source : LayoutSource,
  page : ScrollPort?,
) -> DisplayList {
  let cmds : Array[DrawCmd] = []
  let boxes : Array[LayoutBox] = []
  let text_bytes : Array[Byte] = []
  // Clip scrolling content independently of the scrollbars.
  let viewport = source.viewport.rect
  cmds.push({
    op: 3, // EMOON_DRAW_PUSH_CLIP
    x: viewport.x,
    y: viewport.y,
    w: viewport.width,
    h: viewport.height,
    rgba: 0U,
    radius: 0.0,
    border_width: 0.0,
    text_offset: 0U,
    text_len: 0U,
    font_size: 0.0,
    image_id: 0U,
  })
  let hit_boxes = []
  let hit_corners = Map([])
  let text_spacing = Map([])
  let window : LayoutBox = { id: "", tag: "", x: 0, y: 0, width: viewport_width, height: viewport_height }
  let cache : Map[String, String] = Map([])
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
  // The canvas is independent of body visibility and opacity. Only an
  // actual HTML root can apply its opacity to the whole document.
  let root = if root.tag is ("body" | "html") &&
    !root.paint.background_color.is_transparent() {
    let alpha = if root.tag == "html" { root.paint.opacity } else { 1.0 }
    if alpha > 0.001 {
      let fill = clip_cmd(viewport, 1)
      let rgba = pack_rgba_with_opacity(root.paint.background_color, alpha)
      cmds.push({ ..fill, rgba })
    }
    { ..root, paint: { ..root.paint, background_color: @values.Color::transparent() } }
  } else { root }
  collect_node(root, -scroll_x, -scroll_y, 1.0, cmds, boxes, text_bytes, hit_boxes, hit_corners, None, None, viewport, viewport, [], local_icon, source, text_spacing, { runs: Map([]) }, source.hints.paint_order)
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
  if page is Some(port) && source.hints.viewport_bar is Some(bar) &&
    (bar.vertical || bar.horizontal) {
    let parts = []
    if bar.vertical { append_bar(parts, port, bar, 0, 0, false, false) }
    if bar.horizontal { append_bar(parts, port, bar, 0, 0, false, true) }
    for part in parts {
      collect_node(
        part, 0, 0, 1.0, cmds, boxes, text_bytes, hit_boxes, hit_corners,
        None, None, window, window, [], local_icon, source, text_spacing, { runs: Map([]) }, None,
      )
    }
  }
  { cmds, boxes, hit_boxes, hit_corners, client_insets:source.insets, text_spacing, text_pool: Bytes::from_array(text_bytes) }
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
/// Percentages are stored as negative fractions. The draw command has
/// one circular radius, so constrain each corner to the shorter half-edge.
fn corner_radii(
  props : @model.PaintProperties,
  w : Double,
  h : Double,
) -> (Double, Double, Double, Double) {
  let side = w.min(h)
  fn resolve(value : Double) -> Double {
    (if value < 0 { -value * side } else { value }).min(side / 2.0)
  }
  (
    resolve(props.border_top_left_radius),
    resolve(props.border_top_right_radius),
    resolve(props.border_bottom_right_radius),
    resolve(props.border_bottom_left_radius),
  )
}

///|
fn effective_radius(props : @model.PaintProperties, w : Double, h : Double) -> Double {
  let (tl, tr, br, bl) = corner_radii(props, w, h)
  tl.max(tr).max(br).max(bl)
}

///|
/// A rounded quad has a single radius. Clip full-size draws to disjoint
/// parts of the box to preserve asymmetric corners without stretching a
/// border, blending translucent fills twice, or changing the native ABI.
fn paint_box(
  cmds : Array[DrawCmd],
  box : LayoutBox,
  props : @model.PaintProperties,
  rgba : UInt,
  stroke : Double,
  power : Double,
) -> Unit {
  let power = effective_corner_power(power, effective_radius(props, box.width, box.height))
  let (tl, tr, br, bl) = if power == 0 { (0.0, 0.0, 0.0, 0.0) } else {
    corner_radii(props, box.width, box.height)
  }
  paint_contour(cmds, box, rgba, stroke, power, (tl, tr, br, bl))
}

///|
fn paint_contour(
  cmds : Array[DrawCmd],
  box : LayoutBox,
  rgba : UInt,
  stroke : Double,
  power : Double,
  radii : (Double, Double, Double, Double),
) -> Unit {
  let (tl,tr,br,bl) = radii
  let cmd : DrawCmd = {
    op: if stroke > 0 { 2 } else { 1 },
    x: box.x,
    y: box.y,
    w: box.width,
    h: box.height,
    rgba,
    radius: tl,
    border_width: stroke,
    text_offset: 0U,
    text_len: 0U,
    font_size: 0,
    image_id: 0U,
  }
  let radius = tl.max(tr).max(br).max(bl)
  // Bound the extra scene commands per edge. Large or fractional
  // strokes retain the existing native rounded quad.
  if power != 2 && radius > 0 && radius <= 96 && stroke <= 96 && stroke == stroke.floor() {
    paint_superellipse(cmds, cmd, (tl, tr, br, bl), power)
    return
  }
  if tl == tr && tl == br && tl == bl {
    cmds.push(cmd)
    return
  }
  // Cover both the original and pixel-snapped outer edges. Integer
  // partitions keep both sides of a shared clip edge on the same pixel.
  let l = cmd.x.floor()
  let t = cmd.y.floor()
  let r = (cmd.x + cmd.w).ceil()
  let b = (cmd.y + cmd.h).ceil()
  let mx = (cmd.x + cmd.w / 2.0 + 0.5).floor()
  let my = (cmd.y + cmd.h / 2.0 + 0.5).floor()
  fn part(x : Double, y : Double, right : Double, bottom : Double, radius : Double) -> Unit {
    if right <= x || bottom <= y { return }
    let area = { ..box, x, y, width: right - x, height: bottom - y }
    cmds.push(clip_cmd(area, 3))
    cmds.push({ ..cmd, radius })
    cmds.push(clip_cmd(area, 4))
  }
  if tl == bl && tr == br {
    part(l, t, mx, b, tl)
    part(mx, t, r, b, tr)
  } else if tl == tr && bl == br {
    part(l, t, r, my, tl)
    part(l, my, r, b, bl)
  } else {
    part(l, t, mx, my, tl)
    part(mx, t, r, my, tr)
    part(mx, my, r, b, br)
    part(l, my, mx, b, bl)
  }
}

///|
fn extract_dom_id(raw : String) -> String {
  if raw is ("#text" | "#list-marker" | "#pseudo::before" | "#pseudo::after") || raw.has_prefix("#text:") {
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
// A zero-offset, zero-blur inset shadow with positive spread is a ring on
// the padding edge. It sits above the background, below borders and content,
// and does not participate in layout, scrolling or pointer hit testing.
fn paint_inset_rings(
  cmds : Array[DrawCmd],
  box : LayoutBox,
  props : @model.PaintProperties,
  opacity : Double,
  power : Double,
) -> Unit {
  if props.box_shadows.is_empty() { return }
  let l = props.border_left_width
  let t = props.border_top_width
  let r = props.border_right_width
  let b = props.border_bottom_width
  let width = box.width - l - r
  let height = box.height - t - b
  if width <= 0 || height <= 0 { return }
  let inner = { ..box, x: box.x + l, y: box.y + t, width, height }
  let (tl, tr, br, bl) = corner_radii(props, box.width, box.height)
  // DrawCmd has one circular radius per corner. Use the smaller inner
  // radius when unequal borders would otherwise require an ellipse.
  let corners = { ..props,
    border_top_left_radius: inner_corner(tl, t.max(l), power),
    border_top_right_radius: inner_corner(tr, t.max(r), power),
    border_bottom_right_radius: inner_corner(br, b.max(r), power),
    border_bottom_left_radius: inner_corner(bl, b.max(l), power),
  }
  for i = props.box_shadows.length() - 1; i >= 0; i = i - 1 {
    let shadow = props.box_shadows[i]
    guard shadow.inset && shadow.blur_radius == 0 && shadow.offset_x == 0 &&
      shadow.offset_y == 0 && shadow.spread_radius > 0 else { continue }
    let color = pack_rgba_with_opacity(shadow.color, opacity)
    if (color & 255U) == 0U { continue }
    let spread = shadow.spread_radius
    paint_box(cmds, inner, corners, color, if spread * 2 >= width.min(height) { 0.0 } else { spread }, power)
  }
}

///|
// A viewport-fixed subtree escapes overflow clips but still obeys
// authored clips. Replay each clip-path as it was established, including
// overflow inherited by its owner, before that owner's own overflow.
fn swap_clips(
  cmds : Array[DrawCmd],
  before : Array[(LayoutBox, Bool)],
  after : Array[(LayoutBox, Bool)],
) -> Unit {
  for (box, _) in before { cmds.push(clip_cmd(box, 4)) }
  for (box, _) in after { cmds.push(clip_cmd(box, 3)) }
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
  hit_corners : Map[Int, CornerClip],
  ancestors : CornerClip?,
  paint_corners : CornerClip?,
  clip : LayoutBox,
  viewport : LayoutBox,
  stack : Array[(LayoutBox, Bool)],
  local_icon : (String) -> String,
  source : LayoutSource,
  text_spacing : Map[UInt, (Bool, Double)],
  backdrop_index : BackdropIndex,
  level : PaintLevel?,
  tail? : PaintLevel? = None,
) -> Unit {
  // Even when no ink is visible, retain the clip and stacking order
  // for hit testing. A visibility:hidden parent can contain visible
  // children, while the opacity of an entire group multiplies down.
  let opacity = parent_opacity * node.paint.opacity
  let visible_box = node.paint.visibility is Visible
  let draw_ink = visible_box && opacity > 0.001
  let x = ox + node.x
  let y = oy + node.y
  let w = node.width
  let h = node.height
  let { power, layer, fixed, raised, pseudo_host, hit_area } = source.hints.placed_corner(node)
  // The layout and diagnostic tree retains these children. Only paint
  // them on their scheduled visit in the enclosing stacking context.
  if raised && level is None { return }
  let outside = fixed && stack.any(fn(item) { item.1 })
  let active = if outside {
    let keep = stack.filter(fn(item) { !item.1 })
    swap_clips(cmds, stack, keep)
    keep
  } else { stack }
  let clip = if outside {
    let mut visible = viewport
    for (area, _) in active { visible = intersect_clip(visible, area) }
    visible
  } else { clip }
  let ancestors = if outside { None } else { ancestors }
  let paint_corners = if outside { None } else { paint_corners }
  let clip = clipped_to(clip,node.clip,x,y)
  let has_inset = node.clip is Rect(..)
  if has_inset {
    active.push((clip, node.tag == "#scroll-clip"))
    cmds.push(clip_cmd(clip, 3))
  }
  let group_start = cmds.length()
  let clips = w > 0.0 && h > 0.0 && (node.overflow_x != Visible || node.overflow_y != Visible)
  let mut child_clip = clip
  let inherited = if layer { layer_hit_clip(ancestors) } else { ancestors }
  let mut child_corners = inherited
  // Positioned layers can have different input and paint clipping.
  // Carry the original overflow contour through every descendant.
  let mut child_paint = paint_corners
  let mut image_painted = false
  let body_surface = node.tag == "body" &&
    source.hints.paint_order is Some({ body_in_flow: true, levels: [{ z, .. }, ..], .. }) &&
    z < 0
  let mut body_hit : (LayoutBox, CornerClip?)? = None
  fn record_hit(visible : LayoutBox, corners : CornerClip?) -> Unit {
    if corners is Some(c) { hit_corners[hit_boxes.length()] = c }
    hit_boxes.push(visible)
  }
  if w > 0.0 && h > 0.0 {
    let mask = source.masks.get(node.id)
    let box : LayoutBox = {
      id: if mask is Some((_,true)) { "" } else { extract_dom_id(node.id) },
      tag: node.tag,
      x,
      y,
      width: w,
      height: h,
    }
    boxes.push(box)
    // Keep diagnostics and the host rectangle unchanged. Only the
    // input region extends into the generated box, respecting its clip.
    let input_id = pseudo_host.unwrap_or(box.id)
    // The wheel map uses the same per-node policy. An author id can be
    // repeated, or belong to a disabled host with an enabled pseudo box.
    let can_hit = visible_box && node.paint.pointer_events != None &&
      (pseudo_host is Some(_) ||
        ((box.id != "" || body_surface) && !source.inert.contains(box.id)))
    if clips || can_hit {
      let visible = intersect_clip(box, clip)
      if clips {
        child_clip = visible
        if !node.children.is_empty() {
          child_corners = rounded_clip(inherited, box, node.paint, power, padding=true)
          child_paint = if physical_equal(inherited, paint_corners) {
            child_corners
          } else {
            rounded_clip(paint_corners, box, node.paint, power, padding=true)
          }
        }
      }
      let visible = if hit_area is Some(a) {
        { ..a, id: box.id, tag: box.tag }
      } else { visible }
      // Filter before recording the index. Multiple nodes can share an
      // author ID and a synthetic probe must not intercept an ancestor.
      if can_hit && visible.width > 0 && visible.height > 0 &&
        !(source.probes is Some((true,_,_)) && input_id.has_prefix(source.prefix)) {
        let visible = if pseudo_host is Some(_) { { ..visible, id: input_id } } else { visible }
        let corners = rounded_clip(inherited, box, node.paint, power)
        if body_surface && level is Some({ body_in_flow: true, .. }) {
          body_hit = Some((visible, corners))
        } else {
          record_hit(visible, corners)
        }
      }
    }
    if draw_ink && !node.paint.background_color.is_transparent() {
      let bg = pack_rgba_with_opacity(node.paint.background_color, opacity)
      if mask is Some((src,_)) {
        source.icons.emit_svg(if is_svg_path(src) { local_icon(src) } else { src }, x, y, w, h, (bg & 255U).to_double() / 255.0, cmds, text_bytes, tint=Some(bg), turns=image_turns(node))
      } else if (bg & 0xFFU) > 0U {
        if paint_corners is None ||
          (power != 0 && effective_radius(node.paint,w,h) > 0) ||
          !paint_clipped_fill(cmds,box,clip,paint_corners,bg) {
          paint_box(cmds, box, node.paint, bg, 0.0, power)
        }
      }
    }
    if draw_ink && mask is None { paint_inset_rings(cmds, box, node.paint, opacity, power) }
    let bt = node.paint.border_top_width
    let br = node.paint.border_right_width
    let bb = node.paint.border_bottom_width
    let bl = node.paint.border_left_width
    if draw_ink && bt > 0.0 && bt == br && bt == bb && bt == bl && !node.paint.border_top_color.is_transparent() &&
       node.paint.border_top_color == node.paint.border_bottom_color &&
       node.paint.border_top_color == node.paint.border_left_color &&
       node.paint.border_top_color == node.paint.border_right_color {
      let bc = pack_rgba_with_opacity(node.paint.border_top_color, opacity)
      if (bc & 0xFFU) > 0U {
        paint_box(cmds, box, node.paint, bc, bt, power)
      }
    } else if draw_ink && (bt > 0 || bb > 0 || bl > 0 || br > 0) {
      paint_border_edges(cmds, box, node.paint, opacity)
    }
    if draw_ink && node.src is Some(src) {
      let before = cmds.length()
      let image = if node.tag == "svg" {
        inline_svg_source(src)
      } else if is_svg_path(src) {
        local_icon(src)
      } else {
        src
      }
      source.icons.emit_svg(image, x, y, w, h, opacity, cmds, text_bytes, turns=image_turns(node), inline_svg=node.tag == "svg")
      image_painted = cmds.length() > before
    }
    match node.text {
      Some(full) =>
        if draw_ink && !image_painted && full.length() > 0 {
          let fg = pack_rgba_with_opacity(node.paint.color, opacity)
          if (fg & 0xFFU) > 0U {
            let hint = source.hints.placed_text.get(node.id)
            let autospace = hint is Some({ autospace: true, .. })
            let baseline = match hint {
              Some(item) => item.baseline
              None => None
            }
            let t = if hint is Some({ ellipsis: true, .. }) {
              elide_label(full, node.paint, w, autospace)
            } else { full }
            let encoded = @utf8.encode(t)
            // TEXT reuses three otherwise unused command fields: radius is
            // line height, border_width is weight, image_id counts UTF-8
            // family bytes immediately before the run. Zero preserves defaults.
            let resolved_family = web_family(node.paint.font_family,t)
            let family = @utf8.encode(resolved_family)
            let family_len = if family.length() <= 1024 { family.length() } else { 0 }
            for i in 0..<family_len { text_bytes.push(family[i]) }
            let offset = text_bytes.length().reinterpret_as_uint()
            if autospace || node.paint.letter_spacing != 0 {
              text_spacing[offset] = (autospace, node.paint.letter_spacing)
            }
            let len = encoded.length().reinterpret_as_uint()
            for i = 0; i < encoded.length(); i = i + 1 {
              text_bytes.push(encoded[i])
            }
            let font_size = if node.paint.font_size > 1.0 {
              node.paint.font_size
            } else {
              16.0
            }
            let weight = if node.paint.is_bold && node.paint.font_weight < 600 { 700.0 } else { node.paint.font_weight }
            let (tx,ty,tw,th) = text_ink(x,y,w,h,node.paint.line_height,resolved_family,t,font_size,weight,cache=source.ink,baseline?)
            cmds.push({
              op: 5, // EMOON_DRAW_TEXT
              x: tx,
              y: ty,
              w: tw,
              h: th,
              rgba: fg,
              radius: node.paint.line_height,
              border_width: weight,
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
    active.push((inner, true))
    cmds.push(clip_cmd(inner, 3))
  }
  let pending = if level is Some(_) { level } else { tail }
  fn paint_levels(negative : Bool) -> Unit {
    guard pending is Some(owner) else { return }
    if level is None && (negative || node.tag != "#scroll-clip") { return }
    while owner.next < owner.levels.length() {
      let item = owner.levels[owner.next]
      if (item.z < 0) != negative { break }
      // Replay any intervening overflow as a single intersection in
      // viewport coordinates. A clip-path has its own context, so the
      // stack still contains every authored clip a fixed box must obey.
      let area = item.clip
      let extra = area.x != child_clip.x || area.y != child_clip.y ||
        area.width != child_clip.width || area.height != child_clip.height
      // At the end of normal flow we can finish consecutive levels
      // under the existing scrollport clip, before its native bars.
      // Never skip over a level that needs a different clip.
      if level is None && extra { break }
      owner.next += 1
      // An intervening opacity or isolation context can have a
      // narrower overflow clip than its absolute descendant. Pushing
      // another clip would only intersect it. Temporarily replace the
      // stack with the descendant's already resolved viewport clip.
      let escapes = extra && (
        area.x < child_clip.x || area.y < child_clip.y ||
        area.x + area.width > child_clip.x + child_clip.width ||
        area.y + area.height > child_clip.y + child_clip.height
      )
      let current = if escapes {
        let keep = [(area, false)]
        swap_clips(cmds, active, keep)
        keep
      } else {
        if extra {
          active.push((area, true))
          cmds.push(clip_cmd(area, 3))
        }
        active
      }
      collect_node(
        item.node, item.ox, item.oy, opacity, cmds, boxes, text_bytes,
        hit_boxes, hit_corners, item.corners, item.paint_corners, area,
        viewport, current, local_icon, source, text_spacing, backdrop_index,
        Some(item),
      )
      if item.focus {
        let rings = []
        append_focus_ring(rings, item.node)
        for ring in rings {
          collect_node(
            ring, item.ox, item.oy, opacity, cmds, boxes, text_bytes,
            hit_boxes, hit_corners, item.corners, item.paint_corners, area,
            viewport, current, local_icon, source, text_spacing, backdrop_index,
            None,
          )
        }
      }
      if escapes {
        swap_clips(cmds, current, active)
      } else if extra {
        ignore(active.pop())
        cmds.push(clip_cmd(area, 4))
      }
    }
  }
  paint_levels(true)
  if body_hit is Some((visible, corners)) { record_hit(visible, corners) }
  for i, child in node.children {
    if image_painted && node.tag == "img" && child.tag == "#text" { continue }
    // The synthetic scroll clip is followed only by its own scrollbars.
    let tail = if i + 1 == node.children.length() || child.tag == "#scroll-clip" {
      pending
    } else { None }
    collect_node(
      child, x, y, opacity, cmds, boxes, text_bytes, hit_boxes, hit_corners,
      child_corners, child_paint, child_clip, viewport, active, local_icon,
      source, text_spacing, backdrop_index, None, tail~,
    )
  }
  paint_levels(false)
  if clips {
    ignore(active.pop())
    cmds.push(clip_cmd(child_clip, 4))
  }
  if draw_ink && parent_opacity == 1.0 && opacity < 1.0 &&
     !node.children.is_empty() && !node.paint.background_color.is_transparent() {
    flatten_opacity(cmds, group_start, clip, opacity, backdrop_index)
  }
  if has_inset {
    ignore(active.pop())
    cmds.push(clip_cmd(clip, 4))
  }
  if outside { swap_clips(cmds, active, stack) }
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
    if x >= b.x &&
      x < b.x + b.width &&
      y >= b.y &&
      y < b.y + b.height &&
      inside_corners(self.hit_corners.get(i), x, y) {
      // A body without an author ID still occludes controls behind it.
      return if b.id == "" { None } else { Some(b.id) }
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
