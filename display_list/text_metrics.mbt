///|
priv enum MacosLineMeasure {
  Measured(Double, Double)
  UnsupportedPlatform
  Failed
}

///|
fn measure_single_line_macos(
  line : String,
  family : String,
  size : Double,
) -> MacosLineMeasure {
  let sample = if line == "" { " " } else { line }
  let doc = match @text.TextDocument::new(sample) {
    Ok(d) => d
    Err(_) => return Failed
  }
  match @macos_text.measure(doc, family, size) {
    Ok(m) => {
      let rect = m.logical_rect()
      let w = if line == "" { 0.0 } else { rect.size.width }
      Measured(w, rect.size.height)
    }
    Err(UnsupportedPlatform) => UnsupportedPlatform
    Err(_) => Failed
  }
}

///|
fn measure_run_macos(
  text_str : String,
  family : String,
  size : Double,
  width : Double,
) -> Int32? {
  let clamped_size = if size > @macos_text.max_font_size_px {
    @macos_text.max_font_size_px
  } else {
    size
  }
  let lines : Array[String] = []
  for part in text_str.split("\n") {
    let s = part.to_owned()
    let clean = if s.has_suffix("\r") {
      s[:s.length() - 1].to_owned()
    } else {
      s
    }
    lines.push(clean)
  }
  if lines.length() == 0 {
    lines.push("")
  }
  let mut max_w = 0.0
  let mut max_h = 0.0
  let mut total_lines = 0
  for line in lines {
    match measure_single_line_macos(line, family, clamped_size) {
      UnsupportedPlatform => return None
      Failed => return Some(-1)
      Measured(w, h) => {
        if w > max_w {
          max_w = w
        }
        if h > max_h {
          max_h = h
        }
        if width > 0.0 {
          let wrapped = if w <= width { 1 } else { (w / width).ceil().to_int() }
          total_lines = total_lines + (if wrapped > 0 { wrapped } else { 1 })
        }
      }
    }
  }
  if width == -2.0 {
    Some(max_h.ceil().to_int())
  } else if width < 0.0 {
    Some(max_w.ceil().to_int())
  } else if width == 0.0 {
    let mut min_w = 0.0
    for line in lines {
      for word in line.split(" ") {
        let w_str = word.to_owned()
        if w_str == "" {
          continue
        }
        match measure_single_line_macos(w_str, family, clamped_size) {
          UnsupportedPlatform => return None
          Failed => return Some(-1)
          Measured(w, _) => if w > min_w { min_w = w }
        }
      }
    }
    Some(min_w.ceil().to_int())
  } else {
    Some(total_lines)
  }
}

///|
/// Measure a UTF-8 text run using `f4ah6o/gpui/platform/linux_text::measure_styled_run`:
/// - `width == -2.0`: returns natural single-line height in px
/// - `width < 0.0`: returns unwrapped logical width in px
/// - `width == 0.0`: returns min-content logical width in px
/// - `width > 0.0`: returns wrapped line count at `width`
fn measure_run(
  text : Bytes,
  len : Int,
  family : Bytes,
  family_len : Int,
  size : Double,
  weight : Double,
  width : Double,
) -> Int {
  if len <= 0 ||
    len > text.length() ||
    size.is_nan() ||
    size.is_inf() ||
    size <= 0.0 {
    return -1
  }
  let text_str = try {
    @utf8.decode(text[:len])
  } catch {
    _ => return -1
  }
  let doc = match @text.TextDocument::new(text_str) {
    Ok(d) => d
    Err(_) => return -1
  }
  let family_str = if family_len > 0 && family_len <= family.length() {
    let raw = try {
      @utf8.decode(family[:family_len]).trim().to_owned()
    } catch {
      _ => ""
    }
    if raw.length() > 0 && raw.length() <= 256 {
      raw
    } else {
      "sans-serif"
    }
  } else {
    "sans-serif"
  }
  match measure_run_macos(text_str, family_str, size, width) {
    Some(v) => return v
    None => ()
  }
  let family_str = web_family(family_str,text_str)
  let clamped_size = if size > @linux_text.max_font_size_px {
    @linux_text.max_font_size_px
  } else {
    size
  }
  let clamped_weight = if weight.is_nan() ||
    weight.is_inf() ||
    weight < 1.0 ||
    weight > 1000.0 {
    400
  } else {
    weight.to_int()
  }
  let wrap = if width < 0.0 { -1.0 } else { width }
  match styled_metrics(doc, family_str, clamped_size, clamped_weight, wrap) {
    Err(_) => -1
    Ok(m) =>
      if width == -2.0 {
        m.natural_line_height.ceil().to_int()
      } else if width <= 0.0 {
        m.logical_width.ceil().to_int()
      } else {
        m.line_count
      }
  }
}

///|
/// A line with only one atomic inline still has a strut from its parent.
/// Crater sizes the line to the flex box alone. For a single unwrapped
/// text item, reserve the missing ascent and descent before the second
/// layout, so siblings and scroll extents account for the same line.
fn align_single_flex_label(
  parent : @node.Node,
  child : @node.Node,
  box : @core_layout.Layout,
) -> Bool {
  let s = parent.style
  let c = child.style
  guard s.display == Block && parent.children.length() == 1 &&
    s.writing_mode == HorizontalTb && c.display == InlineFlex &&
    c.vertical_align == Baseline && c.margin.top is Length(0.0) &&
    c.margin.bottom is Length(0.0) && box.height > 0 &&
    s.line_height > 0 && @linux_text.require_grayscale_raster() is Ok(_) else {
    return false
  }
  let mut node = child
  let mut item = box
  while node.id != "#text" {
    let a = node.style
    guard a.display == InlineFlex && a.flex_direction == Row &&
      a.writing_mode == HorizontalTb && a.position == Static &&
      a.height is Auto && node.children is [next] && item.children is [nested] &&
      next.id == nested.id && nested.y == 0 && nested.height == box.height else {
      return false
    }
    node = next
    item = nested
  }
  let label = node.style
  guard node.text is Some(text) && !text.contains("\n") &&
    label.line_height == item.height &&
    (s.line_height != item.height || s.font_size != label.font_size ||
      s.font_family != label.font_family) else { return false }
  fn baseline(n : @node.Node) -> Double? {
    let a = n.style
    guard ink_measure("Hg", web_family(a.font_family, "Hg"), a.font_size, a.font_weight)
      is Some(m) else { return None }
    let (ascent, descent) = font_edges(m)
    Some(ascent + ((a.line_height - ascent - descent) * 0.5).floor())
  }
  guard baseline(parent) is Some(outer) && baseline(node) is Some(inner) else {
    return false
  }
  let top = (outer - inner).max(0.0)
  let bottom = (s.line_height - outer - (box.height - inner)).max(0.0)
  if top == 0 && bottom == 0 { return false }
  c.margin = { ..c.margin, top: Length(top), bottom: Length(bottom) }
  true
}

///|
// In the absence of text a replaced inline still sits on the baseline
// of its containing line. Don't apply this to flex/grid items, positioned
// children, or runs where other inline content determines the baseline.
fn single_image_line(parent : @node.Node, child : @node.Node) -> Bool {
  let p = parent.style
  let s = child.style
  parent.children.length() == 1 && p.display is (Block | FlowRoot | InlineBlock) &&
  p.writing_mode == HorizontalTb && s.display is (Inline | InlineBlock) &&
  s.position == Static && s.vertical_align == Baseline &&
  (child.id == "img" || child.id.has_prefix("img#") || child.id.has_prefix("img.") ||
    svg_viewport(child))
}

///|
fn align_single_image(
  parent : @node.Node,
  child : @node.Node,
  box : @core_layout.Layout,
) -> Bool {
  let p = parent.style
  let s = child.style
  guard single_image_line(parent, child) && box.height > 0 &&
    s.margin.top is Length(top) && s.margin.bottom is Length(bottom) &&
    p.font_size > 0 && p.line_height > 0 && @linux_text.require_grayscale_raster() is Ok(_) &&
    ink_measure("Hg", web_family(p.font_family, "Hg"), p.font_size, p.font_weight)
      is Some(metrics) else { return false }
  let (ascent, descent) = font_edges(metrics)
  let line = if (p.line_height - p.font_size * 1.2).abs() < 0.001 {
    metrics.natural_line_height.ceil()
  } else { p.line_height }
  let baseline = ascent + ((line - ascent - descent) * 0.5).floor()
  let before = (baseline - top - box.height - bottom).max(0.0)
  let after = (line - baseline).max(0.0)
  if before == 0 && after == 0 { return false }
  // Reserve the strut on the line, leaving the painted border box intact.
  s.margin = { ..s.margin, top: Length(top + before), bottom: Length(bottom + after) }
  true
}

///|
// A line of mixed text gets its strut from surrounding text. A single-line
// non-replaced inline paints its font box, excluding half-leading. Wait for
// the first layout so wrapped runs keep their authored baseline spacing.
fn fit_text_inline(parent : @node.Node, child : @node.Node, box : @core_layout.Layout, hints : TextLayoutHints) -> Bool {
  if align_single_image(parent, child, box) { return true }
  if align_single_flex_label(parent, child, box) { return true }
  let s = child.style
  guard parent.style.display == Block && (s.display == Inline || s.display == InlineFlex) &&
    (s.position == Static || s.position == Relative) && s.width is Auto && s.height is Auto &&
    s.writing_mode == HorizontalTb && parent.children.any(fn(n) { n.id == "#text" &&
      (s.display == InlineFlex || n.style.line_height == s.line_height) }) else { return false }
  // A single auto-sized text item supplies its first line baseline, not
  // the bottom border edge Crater uses for atomic inline flex boxes.
  if s.display == InlineFlex {
    guard s.flex_direction == Row && child.children is [item] &&
      item.style.position != Absolute && item.style.position != Fixed &&
      (item.id == "#text" || (item.style.height is Auto && item.children.any(fn(n){ n.id == "#text" }))) else { return false }
    if item.style.display == InlineBlock && item.style.width is Auto {
      item.style.display = Inline
      // Inline layout clamps the outer box to its own leading, even when
      // the single flex item has a taller border box on the cross axis.
      if box.children is [content] {
        let inner = content.height - box.border.top - box.border.bottom - box.padding.top - box.padding.bottom
        if inner > s.line_height { s.line_height = inner }
      }
    }
    s.display = Inline
    return true
  }
  guard child.children is [leaf] && leaf.id == "#text" && leaf.text is Some(text) &&
    !text.contains("\n") && box.children is [run] && run.height == s.line_height else { return false }
  let bytes = @utf8.encode(text)
  let family = @utf8.encode(s.font_family)
  let natural = measure_run(bytes, bytes.length(), family, family.length(), s.font_size, s.font_weight, -2.0).to_double()
  guard natural > 0 && natural < s.line_height else { return false }
  s.line_height = natural
  // Crater applies a fixed character-width wrap estimate even after native
  // shaping. The first layout already established a single physical line.
  leaf.style.white_space = Nowrap
  leaf.style.line_height = natural
  child.children[0] = measure_system_text(leaf, single_height=natural, autospace=hints.spaces_text(child.dom_id))
  true
}

///|
// Crater wraps an entire trailing text node after an atomic inline. Where
// an ideographic run allows a break within the text, use the remaining
// width on the current line before continuing at the next line origin.
fn wrap_ideographic_tail(node : @node.Node, box : @core_layout.Layout, hints : TextLayoutHints) -> Bool {
  let i = node.children.length() - 1
  guard node.style.display == Block && i > 0 && box.children.length() == i + 1 else { return false }
  let leaf = node.children[i]
  let s = leaf.style
  let prev = box.children[i-1]
  let line = box.children[i]
  guard leaf.id == "#text" && leaf.text is Some(text) && leaf.measure is Some(measure) &&
    text.length() > 1 && !text.contains("\n") && s.line_height > 0 &&
    s.direction == Ltr && node.style.text_align is (Start | Left) &&
    s.writing_mode == HorizontalTb && s.white_space == Normal &&
    s.letter_spacing == 0 && s.word_spacing == 0 && ((line.y > prev.y && line.x < prev.x) ||
      line.x + line.width > box.width - box.padding.right - box.border.right) &&
    node.children[i-1].style.display == Inline else { return false }
  let room = box.width - box.padding.right - box.border.right - prev.x - prev.width - prev.margin.right
  guard room >= s.font_size && room < line.width else { return false }
  fn ideograph(c : UInt16) -> Bool {
    (c >= 0x4E00 && c <= 0x9FFF) || (c >= 0x3400 && c <= 0x4DBF)
  }
  let breaks = []
  for k in 1..<text.length() {
    if ideograph(text[k-1]) && ideograph(text[k]) { breaks.push(k) }
  }
  let autospace = hints.spaces_text(node.dom_id)
  let family = @utf8.encode(if autospace { web_family(s.font_family, text) } else { s.font_family })
  let mut lo = 0
  let mut hi = breaks.length()
  while lo < hi {
    let mid = (lo + hi) / 2
    let bytes = @utf8.encode(text[:breaks[mid]].to_owned())
    let width = if autospace {
      web_measure(bytes, bytes.length(), family, family.length(), s.font_size, s.font_weight.to_int(), -1.0, 1, 0.0)
    } else {
      measure_run(bytes, bytes.length(), family, family.length(), s.font_size, s.font_weight, -1.0).to_double()
    }
    if width < 0 { return false }
    if width <= room { lo = mid + 1 } else { hi = mid }
  }
  guard lo > 0 else { return false }
  let split = breaks[lo-1]
  fn fragment(content : String) -> @node.Node {
    measure_system_text(@node.Node::text("#text", s, measure, content), single_height=s.line_height, autospace~)
  }
  node.children[i] = fragment(text[:split].to_owned())
  node.children.push(@node.Node::new("br", s, []))
  node.children.push(fragment(text[split:].to_owned()))
  true
}

///|
// Override only horizontal text leaves. Avoid global renderer hooks so that
// vertical text and unsupported platforms keep the original measure closure.
fn measure_system_text(node : @node.Node, single_height? : Double, autospace? : Bool = false) -> @node.Node {
  let s = node.style
  guard node.text is Some(text) && node.measure is Some(original) else { return node }
  if s.writing_mode != HorizontalTb || text.trim().is_empty() || s.line_height <= 0 ||
      s.letter_spacing.abs() > 128 || s.word_spacing != 0 ||
      (s.letter_spacing < 0 && (s.font_family == "system-ui" ||
        @linux_text.require_grayscale_raster() is Err(_))) { return node }
  let bytes = @utf8.encode(text)
  let family = @utf8.encode(s.font_family)
  // Preserve platform-native metrics for system UI runs. For document
  // fonts use fractional advances for intrinsic sizing and line breaking.
  let resolved = @utf8.encode(web_family(s.font_family,text))
  fn metric(width : Double) -> Double {
    if s.font_family != "system-ui" {
      let result = web_measure(bytes,bytes.length(),resolved,resolved.length(),s.font_size,s.font_weight.to_int(),width, if autospace { 1 } else { 0 }, s.letter_spacing)
      if result >= 0 { return result }
    }
    let natural = measure_run(bytes, bytes.length(), family, family.length(), s.font_size, s.font_weight, width).to_double()
    if width < 0 && natural >= 0 && s.letter_spacing != 0 {
      natural + s.letter_spacing * text.to_array().length().to_double()
    } else {
      natural
    }
  }
  let advance = metric(-1.0)
  if advance < 0 { return node }
  let nowrap = s.white_space == Nowrap || s.white_space == Pre
  let longest = if nowrap { advance } else { metric(0.0) }
  let minimum = single_height.unwrap_or((original.func)(0.0, 0.0).min_height)
  let cache : Map[Double, Double] = Map([])
  let measured = @node.Node::with_uid_and_measure(node.id, node.uid, s, node.children, Some({
    func: fn(width, _) {
      let height = if nowrap || width <= 0 || width >= advance { minimum } else {
        match cache.get(width) {
          Some(h) => h
          None => {
            let h = metric(width) * s.line_height
            cache[width] = h
            h
          }
        }
      }
      { min_width: longest, max_width: advance, min_height: minimum, max_height: height }
    },
  }), node.text, src=node.src)
  measured.set_dom_id(node.dom_id)
  measured
}

///|
// The used value of normal comes from the fonts shaping this run, including
// fallback glyphs that can exceed the primary Latin font's line box.
fn normal_text_metrics(
  font : String, text : String, size : Double, weight : Double,
) -> (Double, Double?)? {
  guard @linux_text.require_grayscale_raster() is Ok(_) && !text.trim().is_empty() else { return None }
  let bytes = @utf8.encode(text)
  let resolved = @utf8.encode(web_family(font, text))
  let out = FixedArray::make(2, 0.0)
  if weight >= 1 && weight <= 1000 && web_normal_line(
    bytes, bytes.length(), resolved, resolved.length(), size, weight.to_int(), out, out.length(),
  ) == 1 {
    return Some((out[0], Some(out[1])))
  }
  let family = @utf8.encode(font)
  let height = measure_run(bytes, bytes.length(), family, family.length(), size, weight, -2.0)
  if height > 0 { Some((height.to_double(), None)) } else { None }
}

///|
// A lone inline does not supply the enclosing block's strut. Keep the line
// box and the following flow at their authored height, but give the inline
// the primary font's bounds. A taller fallback glyph may paint outside
// that box. Only refine a verified single-line run.
// A single auto grid track grows to the full content width only under
// normal/stretch alignment. Preserve explicit tracks, margins and wrapping.
// The layout engine represents normal alignment with its FlexStart default.
fn fit_auto_text_column(node : @node.Node, box : @core_layout.Layout) -> Unit {
  let s = node.style
  guard s.display is (Grid | InlineGrid) && s.writing_mode == HorizontalTb &&
    s.justify_content is (Start | End | FlexEnd | Left | Right | Center) &&
    (s.grid_template_columns is [Auto] ||
     (s.grid_template_columns.is_empty() && s.grid_auto_columns is ([] | [Auto]))) &&
    node.children is [item] && box.children is [b] && item.id == b.id &&
    item.style.display == Inline && item.style.position == Static &&
    item.style.grid_column == @values.GridLine::auto() &&
    item.style.writing_mode == HorizontalTb && item.style.width is Auto &&
    item.style.min_width is Auto && item.style.max_width is Auto &&
    item.style.margin.left is Length(0.0) && item.style.margin.right is Length(0.0) &&
    b.padding.left + b.padding.right + b.border.left + b.border.right == 0 &&
    item.children is [leaf] && leaf.id == "#text" && leaf.measure is Some(measure) &&
    leaf.text is Some(text) && !text.contains("\n") &&
    b.children is [line] && line.height == leaf.style.line_height &&
    @linux_text.require_grayscale_raster() is Ok(_) else { return }
  let left = box.border.left + box.padding.left
  let room = box.width - left - box.border.right - box.padding.right
  guard b.width == room && b.x == left else { return }
  let width = (measure.func)(0.0, 0.0).max_width
  guard width > 0 && width < room else { return }
  let space = room - width
  let shift = match s.justify_content {
    Center => space / 2
    Right => space
    Start if s.direction == Rtl => space
    End | FlexEnd if s.direction == Ltr => space
    _ => 0.0
  }
  box.children[0] = { ..b, x: left + shift, width,
    children: [{ ..line, x: 0, width }] }
}

///|
fn shape_single_inline(
  node : @node.Node, box : @core_layout.Layout, item : Bool, hints : TextLayoutHints,
) -> Unit {
  fit_auto_text_column(node, box)
  // A button's ordinary flow content is centered in the available
  // content height. Respect author flex/grid alignment and leave extra
  // lines, positioned children and authored insets alone.
  let button = (node.id == "button" || node.id.has_prefix("button#") ||
    node.id.has_prefix("button.")) && node.style.display is (Block | InlineBlock | FlowRoot) &&
    node.style.writing_mode == HorizontalTb
  if (node.style.display == Block || button || (item && node.style.display == Inline)) &&
    shape_wrapped_inline(node, box, button, hints) { return }
  if button && node.children is [child] && box.children is [line] &&
    child.id == line.id && child.style.position == Static &&
    child.style.display == Inline && child.style.writing_mode == HorizontalTb &&
    (child.id == "#text" || child.children is [{ id: "#text", .. }]) &&
    line.margin.top == 0 && line.margin.bottom == 0 &&
    line.height > 0 && line.height <= child.style.line_height {
    let top = box.border.top + box.padding.top
    let free = box.height - top - box.border.bottom - box.padding.bottom - line.height
    if free > 0 && line.y == top {
      box.children[0] = { ..line, y: top + free / 2 }
    }
  }
  // Direct children of flex and grid containers are blockified. Keep the
  // item box, including its height, and center the run within that box.
  let centered_item = item && node.style.display == Inline &&
    node.style.text_align == Center && node.children is [{ id: "#text", .. }]
  guard node.style.display == Block || button || centered_item else { return }
  let room = box.width - box.padding.left - box.padding.right - box.border.left - box.border.right
  // The inline pass can align a multi-word anonymous line on the longest
  // word even when the entire run fits. Preserve the aligned edge and
  // use the same unwrapped advance as a single inline wrapper.
  if node.children is [leaf] && leaf.id == "#text" && leaf.measure is Some(measure) &&
    box.children is [line] && line.id == leaf.id && leaf.style.display == Inline &&
    leaf.style.position == Static && leaf.style.writing_mode == HorizontalTb &&
    (node.style.text_align == Center ||
     (leaf.style.direction == Ltr && node.style.text_align is (End | Right))) &&
    line.height == leaf.style.line_height && leaf.text is Some(text) &&
    !text.contains("\n") && @linux_text.require_grayscale_raster() is Ok(_) {
    let w = (measure.func)(0.0, 0.0).max_width
    if w > line.width && w <= room {
      let dx = if node.style.text_align == Center { (line.width - w) / 2 } else { line.width - w }
      box.children[0] = { ..line, x: line.x + dx, width: w }
    }
    return
  }
  guard node.children is [span] &&
    box.children is [item] && span.id == item.id && span.id != "#text" &&
    span.style.display == Inline && span.style.position == Static &&
    span.style.writing_mode == HorizontalTb &&
    (span.style.direction == Ltr || node.style.text_align == Center) &&
    span.style.width is Auto && span.style.height is Auto &&
    item.padding.left + item.padding.right + item.padding.top + item.padding.bottom == 0 &&
    item.border.left + item.border.right + item.border.top + item.border.bottom == 0 &&
    item.margin.left == 0 && item.margin.right == 0 &&
    span.children is [leaf] && leaf.id == "#text" && leaf.measure is Some(measure) &&
    leaf.text is Some(text) && !text.contains("\n") && item.children is [run] &&
    span.style.line_height == node.style.line_height && run.height == node.style.line_height &&
    item.height == run.height else { return }
  let s = leaf.style
  let w = (measure.func)(0.0,0.0).max_width
  guard w > 0 && w <= room && @linux_text.require_grayscale_raster() is Ok(_) &&
    ink_measure("Hg", web_family(s.font_family, text), s.font_size, s.font_weight)
    is Some(font) else { return }
  let (ascent, descent) = font_edges(font)
  let h = ascent + descent
  guard h > 0 && h <= item.height else { return }
  let x = match node.style.text_align {
    Center => item.x + (item.width - w) / 2
    End | Right => item.x + item.width - w
    _ => item.x
  }
  let y = item.y + ((item.height - h) / 2).floor()
  s.line_height = h
  span.style.line_height = h
  box.children[0] = { ..item, x, y, width:w, height:h,
    children:[{ ..run, width:w, height:h }] }
}
