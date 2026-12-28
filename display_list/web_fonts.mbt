///|
#borrow(text, family)
extern "C" fn web_measure(
  text : Bytes,
  len : Int32,
  family : Bytes,
  family_len : Int32,
  size : Double,
  weight : Int32,
  width : Double,
) -> Double = "emoon_web_measure"

///|
/// Pango expects literal family names. A browser's generic families
/// have different defaults from Fontconfig's generic aliases. Set a
/// metric-compatible first choice and an explicit CJK fallback so that
/// punctuation and ideographs share a baseline even with a Latin locale.
fn web_family(raw : String, text : String) -> String {
  if @linux_text.require_grayscale_raster() is Err(_) {
    return raw
  }
  let f = raw.trim().to_owned()
  let name = match f.to_lower() {
    "serif" => "Times New Roman,Liberation Serif"
    "sans-serif" | "inherit" | "" | "initial" => "Arial,Liberation Sans"
    "monospace" => "DejaVu Sans Mono,monospace"
    "system-ui" => "system-ui"
    _ if f.has_prefix("var(") ||
      f == "-apple-system" ||
      f == "BlinkMacSystemFont" => "Arial,Liberation Sans"
    _ => f
  }
  if name.length() > 185 {
    return name
  }
  let mut east = false
  let mut kana = false
  for c in text {
    if c
      is ('\u{3000}'..<='\u{9fff}'
      | '\u{ac00}'..<='\u{d7af}'
      | '\u{ff01}'..<='\u{ffef}') {
      east = true
    }
    if c is ('\u{3040}'..<='\u{30ff}') {
      kana = true
      break
    }
  }
  if !east {
    return name
  }
  let lang = @env.get_env_var("LC_ALL").unwrap_or(
    @env.get_env_var("LANG").unwrap_or(""),
  )
  let suffix = if kana || lang.has_prefix("ja") {
    "JP"
  } else if lang.has_prefix("ko") {
    "KR"
  } else if lang.has_prefix("zh_TW") || lang.has_prefix("zh_HK") {
    "TC"
  } else if lang.has_prefix("zh") {
    "SC"
  } else {
    "JP"
  }
  name +
  (if f == "serif" { ",Noto Serif CJK " } else { ",Noto Sans CJK " }) +
  suffix
}

///|
/// CSS line boxes have a strut from the first available font. The glyph
/// fallback may have a very different ascent (e.g. Japanese punctuation).
/// Align the actual run to the strut's baseline, snap that baseline to a
/// device pixel at scale 1, and keep ink separate from the layout bounds.
fn text_ink(
  x : Double,
  y : Double,
  w : Double,
  h : Double,
  line : Double,
  family : String,
  text : String,
  size : Double,
  weight : Double,
) -> (Double, Double, Double, Double) {
  guard line > 0 &&
    size > 0 &&
    size <= @linux_text.max_font_size_px &&
    @text.TextDocument::new(text) is Ok(doc) &&
    @linux_text.measure_styled_run(
      doc,
      family,
      size,
      weight.to_int(),
      wrap_width_px=-1,
    )
    is Ok(m) else {
    return (x, y, w, h)
  }
  let primary = if family.contains("CJK") &&
    @text.TextDocument::new("Hg") is Ok(strut) &&
    @linux_text.measure_styled_run(
      strut,
      family,
      size,
      weight.to_int(),
      wrap_width_px=-1,
    )
    is Ok(v) {
    v
  } else {
    m
  }
  let ascent = (primary.baseline + 0.5).floor()
  let descent = (primary.natural_line_height - primary.baseline + 0.5).floor()
  let leading = if (line - size * 1.2).abs() < 0.001 {
    0.0
  } else {
    (line - ascent - descent) * 0.5
  }
  // Blink rounds the line origin independently of the integral leading
  // before the text. Combining those fractions moves half-pixel lines up
  // or down when consecutive rows have fractional heights.
  let top = (y + 0.5).floor() + leading.floor() + ascent - (m.baseline + 0.5).floor()
  (x, top, w.max(m.logical_width + 1.0), h.max(m.logical_height + 1.0))
}

///|
#borrow(text, family)
extern "C" fn web_ellipsis(
  text : Bytes,
  len : Int32,
  family : Bytes,
  family_len : Int32,
  size : Double,
  weight : Int32,
  room : Double,
) -> Int32 = "emoon_web_ellipsis"

///|
fn elide_label(text : String, p : @model.PaintProperties, room : Double) -> String {
  let family = @utf8.encode(web_family(p.font_family, text))
  let bytes = @utf8.encode(text)
  let weight = if p.is_bold && p.font_weight < 600 { 700 } else { p.font_weight.to_int() }
  let cut = web_ellipsis(bytes, bytes.length(), family, family.length(), p.font_size, weight, room)
  if cut < 0 || cut >= bytes.length() { return text }
  let prefix = @utf8.decode(bytes[:cut]) catch { _ => return text }
  prefix + "…"
}
