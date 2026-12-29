///|
// Native implementation shares the fractional layout in display_list/web_fonts.c.
#borrow(text, family, dest)
extern "C" fn web_raster(
  text : Bytes,
  len : Int32,
  family : Bytes,
  family_len : Int32,
  size : Double,
  weight : Int32,
  autospace : Int32,
  spacing : Double,
  origin_x : Double,
  origin_y : Int32,
  width : Int32,
  height : Int32,
  color : UInt32,
  dest : Bytes,
  capacity : Int32,
) -> Int32 = "emoon_web_raster"

///|
/// At scale 1, preserve fractional CSS advances and snap the ink of each
/// glyph separately. Leave terminal cells, platform UI fonts, multi-line
/// runs, and unsupported fonts to the standard styled text renderer.
fn raster_text(
  c : @display_list.DrawCmd,
  text : String,
  family : String,
  weight : Int32,
  budget : Int32,
  autospace? : Bool = false,
  spacing? : Double = 0.0,
) -> (Int32, Int32, @primitives.Rect, Bytes)? {
  guard c.w > 0 &&
    c.w <= 4096 &&
    c.h > 0 &&
    c.h <= 256 &&
    c.font_size >= 1 &&
    c.font_size <= 128 &&
    c.text_len <= 8192U &&
    c.y == c.y.floor() &&
    // A monospace fallback must not change the ink of proportional
    // labels. Keep the primary generic (also expanded by web_family)
    // on the native path for terminal cells.
    family != "monospace" &&
    !family.has_prefix("monospace,") &&
    family != "DejaVu Sans Mono,monospace" &&
    !family.has_prefix("DejaVu Sans Mono,monospace,") &&
    !family.has_prefix("system-ui") &&
    !text.contains("\n") &&
    !text.contains("\r") &&
    !text.contains("\t") else {
    return None
  }
  // Allow overhang on either side and a fractional start. FreeType
  // falls back for the whole run if any ink escapes this allocation.
  let pad = 4
  let width = c.w.ceil().to_int() + pad * 2 + 1
  let height = c.h.ceil().to_int() + pad * 2
  let area = width * height
  guard width <= 4096 && height <= 256 && area <= 131072 && area * 4 <= budget else {
    return None
  }
  let left = c.x.floor() - pad.to_double()
  let top = c.y - pad.to_double()
  guard @primitives.Rect::new(left, top, width.to_double(), height.to_double())
    is Ok(bounds) else {
    return None
  }
  let rgba = Bytes::make(area * 4, b'\x00')
  let t = @utf8.encode(text)
  let f = @utf8.encode(family)
  if web_raster(
      t,
      t.length(),
      f,
      f.length(),
      c.font_size,
      weight,
      if autospace { 1 } else { 0 },
      spacing,
      c.x - left,
      pad,
      width,
      height,
      c.rgba,
      rgba,
      rgba.length(),
    ) ==
    1 {
    Some((width, height, bounds, rgba))
  } else {
    None
  }
}
