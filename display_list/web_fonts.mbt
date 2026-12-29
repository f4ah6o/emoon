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
  autospace : Int32,
  spacing : Double,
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
#borrow(text, family, out)
extern "C" fn web_natural_metrics(
  text : Bytes,
  len : Int,
  family : Bytes,
  family_len : Int,
  size : Double,
  weight : Int,
  out : FixedArray[Double],
  capacity : Int,
) -> Int = "emoon_web_natural_metrics"

///|
#borrow(text, family, out)
extern "C" fn web_normal_line(
  text : Bytes,
  len : Int,
  family : Bytes,
  family_len : Int,
  size : Double,
  weight : Int,
  out : FixedArray[Double],
  capacity : Int,
) -> Int = "emoon_web_normal_line"

///| Match the native ink metrics without rebuilding a Pango font map on
/// every run. Keep the platform path for wrapping and unsupported inputs.
fn natural_metrics(
  doc : @text.TextDocument,
  family : String,
  size : Double,
  weight : Int,
) -> @linux_text.RunMeasurement? {
  guard doc.utf16_length() <= @linux_text.max_text_bytes &&
    family.length() <= @linux_text.max_font_family_bytes &&
    !family.trim().is_empty() &&
    @text.TextDocument::new(family) is Ok(_) else { return None }
  let text = @utf8.encode(doc.text())
  let font = @utf8.encode(family)
  let out = FixedArray::make(6, 0.0)
  guard web_natural_metrics(
    text, text.length(), font, font.length(), size, weight, out, out.length(),
  ) == 1 else { return None }
  Some({
    logical_width: out[0],
    logical_height: out[1],
    baseline: out[2],
    natural_line_height: out[3],
    line_count: out[4].to_int(),
    unknown_glyph_count: out[5].to_int(),
  })
}

///|
fn styled_metrics(
  doc : @text.TextDocument,
  family : String,
  size : Double,
  weight : Int,
  width : Double,
) -> Result[@linux_text.RunMeasurement, @linux_text.LinuxTextError] {
  if width < 0 && natural_metrics(doc, family, size, weight) is Some(m) {
    return Ok(m)
  }
  @linux_text.measure_styled_run(doc, family, size, weight, wrap_width_px=width)
}

///| The same runs are painted at new offsets on every scroll. Cache
/// natural metrics only, never the rounded origin or the line box. The
/// owning layout limits both lifetime and exposure to changes of style.
priv struct InkCache {
  runs : Map[(String, String, Double, Int), @linux_text.RunMeasurement]
  mut units : Int
}

///|
fn InkCache::new() -> InkCache {
  { runs: {}, units: 0 }
}

///|
fn ink_measure(
  text : String,
  family : String,
  size : Double,
  weight : Double,
  cache? : InkCache,
) -> @linux_text.RunMeasurement? {
  guard size > 0 && size <= @linux_text.max_font_size_px else { return None }
  let key = (text, family, size, weight.to_int())
  if cache is Some(c) && c.runs.get(key) is Some(hit) {
    return Some(hit)
  }
  guard @text.TextDocument::new(text) is Ok(doc) &&
    styled_metrics(doc, family, size, weight.to_int(), -1) is Ok(m) else { return None }
  let units = text.length() + family.length()
  if cache is Some(c) && c.runs.length() < 512 && c.units + units <= 65536 {
    c.runs[key] = m
    c.units += units
  }
  Some(m)
}

///|
fn font_edges(metrics : @linux_text.RunMeasurement) -> (Double, Double) {
  let ascent = (metrics.baseline + 0.5).floor()
  let descent = (metrics.natural_line_height - metrics.baseline + 0.5).floor()
  (ascent, descent)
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
  cache? : InkCache,
  baseline? : Double,
) -> (Double, Double, Double, Double) {
  guard line > 0 && ink_measure(text, family, size, weight, cache?) is Some(m) else {
    return (x, y, w, h)
  }
  let origin = if baseline is Some(used) {
    used
  } else {
    let primary = if family.contains("CJK") &&
      ink_measure("Hg", family, size, weight, cache?) is Some(v) {
      v
    } else {
      m
    }
    let (ascent, descent) = font_edges(primary)
    let leading = if (line - size * 1.2).abs() < 0.001 {
      0.0
    } else {
      (line - ascent - descent) * 0.5
    }
    leading.floor() + ascent
  }
  // Blink rounds the line origin independently of the integral leading
  // before the text. Combining those fractions moves half-pixel lines up
  // or down when consecutive rows have fractional heights.
  let leading = origin - (m.baseline + 0.5).floor()
  let top = (y + 0.5).floor() + leading
  // Moving the ink origin down consumes part of the line box. Counting
  // that space again below the run can make an opacity group appear to
  // cross a different backdrop. Always keep the full measured glyph run.
  let remaining = if m.line_count == 1 { h - leading.max(0.0) } else { h }
  (x, top, w.max(m.logical_width + 1.0), remaining.max(m.logical_height + 1.0))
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
  autospace : Int32,
  spacing : Double,
) -> Int32 = "emoon_web_ellipsis"

///|
fn elide_label(text : String, p : @model.PaintProperties, room : Double, autospace : Bool) -> String {
  let family = @utf8.encode(web_family(p.font_family, text))
  let bytes = @utf8.encode(text)
  let weight = if p.is_bold && p.font_weight < 600 { 700 } else { p.font_weight.to_int() }
  let cut = web_ellipsis(bytes, bytes.length(), family, family.length(), p.font_size, weight, room, if autospace { 1 } else { 0 }, p.letter_spacing)
  if cut < 0 || cut >= bytes.length() { return text }
  let prefix = @utf8.decode(bytes[:cut]) catch { _ => return text }
  prefix + "…"
}
