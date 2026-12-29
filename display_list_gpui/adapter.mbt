///|
/// An RGBA8 image payload extracted from `DisplayList` for upload to a
/// `gpui.mbt` host (`Host::upload_image`).
pub struct UploadedImage {
  resource_id : UInt64
  frame_index : Int
  width : Int
  height : Int
  rgba : Bytes
}

///|
/// A 1:1 `gpui.mbt` `SceneSnapshot` converted from a Crater `DisplayList`,
/// paired with any RGBA8 image payloads referenced by `ImageItem` entries.
pub struct ConvertedScene {
  snapshot : @scene.SceneSnapshot
  images : Array[UploadedImage]
}

///|
fn unpack_color(rgba : UInt) -> Result[@primitives.Color, String] {
  let r = ((rgba >> 24) & 0xFFU).reinterpret_as_int()
  let g = ((rgba >> 16) & 0xFFU).reinterpret_as_int()
  let b = ((rgba >> 8) & 0xFFU).reinterpret_as_int()
  let a = (rgba & 0xFFU).reinterpret_as_int()
  match @primitives.Color::rgba(r, g, b, a) {
    Ok(c) => Ok(c)
    Err(_) => Err("invalid color channel")
  }
}

///|
fn unpack_float_color(rgba : UInt) -> Result[@primitives.FloatColor, String] {
  let r = ((rgba >> 24) & 0xFFU).reinterpret_as_int().to_double() / 255.0
  let g = ((rgba >> 16) & 0xFFU).reinterpret_as_int().to_double() / 255.0
  let b = ((rgba >> 8) & 0xFFU).reinterpret_as_int().to_double() / 255.0
  let a = (rgba & 0xFFU).reinterpret_as_int().to_double() / 255.0
  match @primitives.FloatColor::rgba(r, g, b, a) {
    Ok(c) => Ok(c)
    Err(_) => Err("invalid float color channel")
  }
}

///|
// Snap both edges, not the width in isolation. Adjacent boxes retain their
// shared edge, and the layout, clipping, and hit-test coordinates stay exact.
fn snap_web_box(c : @display_list.DrawCmd) -> @display_list.DrawCmd {
  if !(c.op is (1 | 2)) || c.w < 1 || c.h < 1 {
    return c
  }
  let x = (c.x + 0.5).floor()
  let y = (c.y + 0.5).floor()
  {
    ..c,
    x,
    y,
    w: (c.x + c.w + 0.5).floor() - x,
    h: (c.y + c.h + 0.5).floor() - y,
  }
}

///|
fn clamp_half_min(value : Double, w : Double, h : Double) -> Double {
  let limit = (if w < h { w } else { h }) / 2.0
  if value < 0.0 {
    0.0
  } else if value > limit {
    limit
  } else {
    value
  }
}

///|
fn extract_bytes(pool : Bytes, offset : Int, len : Int) -> Bytes? {
  if offset < 0 || len < 0 || offset + len > pool.length() {
    None
  } else {
    Some(Bytes::makei(len, fn(i) { pool[offset + i] }))
  }
}

///|
fn decode_utf8_slice(pool : Bytes, offset : Int, len : Int) -> String? {
  match extract_bytes(pool, offset, len) {
    None => None
    Some(slice) =>
      try {
        Some(@utf8.decode(slice[:]))
      } catch {
        _ => None
      }
  }
}

///|
fn has_nul_unit(s : String) -> Bool {
  for i = 0; i < s.length(); i = i + 1 {
    if s[i].to_int() == 0 {
      return true
    }
  }
  false
}

///|
fn sanitize_font_family(raw : String) -> String? {
  let trimmed = raw.trim().to_owned()
  if trimmed.length() == 0 || trimmed.length() > 256 || has_nul_unit(trimmed) {
    return None
  }
  let encoded = @utf8.encode(trimmed)
  if encoded.length() == 0 || encoded.length() > 256 {
    return None
  }
  Some(trimmed)
}

///|
fn sanitize_font_weight(raw : Double) -> Int {
  if raw.is_nan() || raw.is_inf() || raw < 1.0 || raw > 1000.0 {
    400
  } else {
    raw.to_int()
  }
}

///|
fn hex_nibble(n : UInt64) -> Char {
  let v = (n & 0xFUL).to_int()
  if v < 10 {
    Int::unsafe_to_char(48 + v)
  } else {
    Int::unsafe_to_char(97 + (v - 10))
  }
}

///|
fn push_u64_hex(buf : StringBuilder, value : UInt64) -> Unit {
  for i = 15; i >= 0; i = i - 1 {
    buf.write_char(hex_nibble(value >> (i * 4)))
  }
}

///|
/// Build a deterministic 64-character lowercase hex content identity required
/// by `@scene.ImageData::new`.
fn image_content_identity(
  resource_id : UInt64,
  width : Int,
  height : Int,
  rgba : Bytes,
) -> String {
  let mut h0 : UInt64 = 0xcbf29ce484222325UL ^ resource_id
  let mut h1 : UInt64 = 0x84222325cbf29ce4UL ^ width.to_uint64()
  let mut h2 : UInt64 = 0x100000001b3UL ^ height.to_uint64()
  let mut h3 : UInt64 = 0x9e3779b97f4a7c15UL ^ rgba.length().to_uint64()
  let prime : UInt64 = 0x100000001b3UL
  for i = 0; i < rgba.length(); i = i + 1 {
    let b = rgba[i].to_uint64()
    h0 = (h0 ^ b) * prime
    h1 = (h1 ^ (b + i.to_uint64())) * prime
    h2 = (h2 ^ ((b << 8) | (i.to_uint64() & 0xFFUL))) * prime
    h3 = (h3 ^ (b * 31UL + 17UL)) * prime
  }
  let buf = StringBuilder()
  push_u64_hex(buf, h0)
  push_u64_hex(buf, h1)
  push_u64_hex(buf, h2)
  push_u64_hex(buf, h3)
  buf.to_string()
}

///|
fn rect_arrays_equal(
  left : Array[@primitives.Rect],
  right : Array[@primitives.Rect],
) -> Bool {
  if left.length() != right.length() {
    return false
  }
  for i = 0; i < left.length(); i = i + 1 {
    if left[i] != right[i] {
      return false
    }
  }
  true
}

///|
fn clip_chain_id_for(
  chains : Array[@scene.ClipChain],
  stack : Array[@primitives.Rect],
) -> Int? {
  if stack.is_empty() {
    return None
  }
  for chain in chains {
    if rect_arrays_equal(chain.rects(), stack) {
      return Some(chain.id())
    }
  }
  let id = chains.length()
  chains.push(@scene.ClipChain::new(id, stack))
  Some(id)
}

///|
/// Convert a Crater `DisplayList` 1:1 into a `gpui.mbt` `SceneSnapshot` using
/// native SDF `RoundedQuad`/`RoundedBorder`, GPU `ImageItem`, `ClipChain`, and
/// `StyledTextRunItem` (introduced in `f4ah6o/gpui@0.10.8`). A Linux host that
/// uploads and releases the returned images for each frame can opt in to
/// web painting at scale one. The optional web_text override can enable
/// fractional text alone or disable uploads while retaining snapped boxes.
pub fn display_list_to_scene(
  dl : @display_list.DisplayList,
  viewport_width : Double,
  viewport_height : Double,
  scale? : Double = 1.0,
  background? : UInt,
  web_paint? : Bool = false,
  web_text? : Bool,
) -> Result[ConvertedScene, String] {
  let vw = if viewport_width > 0.0 { viewport_width } else { 1.0 }
  let vh = if viewport_height > 0.0 { viewport_height } else { 1.0 }
  let viewport = match @primitives.Rect::new(0.0, 0.0, vw, vh) {
    Ok(r) => r
    Err(_) => return Err("invalid viewport bounds")
  }
  let effective_scale = if scale.is_nan() || scale.is_inf() || scale <= 0.0 {
    1.0
  } else {
    scale
  }
  let identity = @scene.AffineTransform::identity()
  let clip_stack : Array[@primitives.Rect] = []
  let clip_chains : Array[@scene.ClipChain] = []
  // Resolve lazily after a push or pop. Paint spans, images and text
  // between two changes share the same clip. A sibling at the same
  // depth can have a different rectangle.
  let mut clips_changed = false
  let mut resolved : Int? = None
  fn current_clip_id() -> Int? {
    if clips_changed {
      resolved = clip_chain_id_for(clip_chains, clip_stack)
      clips_changed = false
    }
    resolved
  }
  let resources : Array[@scene.SceneResource] = []
  let images : Array[UploadedImage] = []
  let items : Array[@scene.SceneItem] = []
  let mut next_item_id : UInt64 = 1UL
  let mut next_resource_id : UInt64 = 1UL
  if background is Some(rgba) {
    let color = match unpack_color(rgba) { Ok(c) => c; Err(e) => return Err(e) }
    match @scene.SceneItem::quad(next_item_id, viewport, color, identity, 1.0, None) {
      Ok(item) => { items.push(item); next_item_id += 1UL }
      Err(_) => return Err("failed to initialize window canvas")
    }
  }
  fn emit_image(
    iw : Int,
    ih : Int,
    bounds : @primitives.Rect,
    rgba : Bytes,
  ) -> Result[Unit, String] {
    let mut resource_id = next_resource_id
    for existing in images {
      if existing.width == iw && existing.height == ih && existing.rgba == rgba {
        resource_id = existing.resource_id
        break
      }
    }
    if resource_id == next_resource_id {
      let content_id = image_content_identity(resource_id, iw, ih, rgba)
      let img_data = match @scene.ImageData::new(content_id, iw, ih, 1) {
        Ok(d) => d
        Err(_) => return Err("failed to construct ImageData")
      }
      resources.push(@scene.SceneResource::image(resource_id, img_data))
      images.push({ resource_id, frame_index: 0, width: iw, height: ih, rgba, })
      next_resource_id += 1UL
    }
    let clip_id = current_clip_id()
    match
      @scene.SceneItem::image(
        next_item_id, resource_id, 0, bounds, bounds, identity, 1.0, clip_id,
      ) {
      Ok(item) => {
        items.push(item)
        next_item_id += 1UL
        Ok(())
      }
      Err(_) => Err("failed to build ImageItem")
    }
  }
  // Reserve the document's image slots first. GPUI Linux hosts bound
  // image storage to 256 uploads and 64 MiB.
  let mut slots = 0
  let mut budget = 0
  if web_text.unwrap_or(web_paint) && effective_scale == 1.0 {
    slots = 256
    budget = 64 * 1024 * 1024
    for c in dl.cmds {
      if c.op == 6 {
        slots -= 1
        budget -= c.text_len.min(budget.reinterpret_as_uint()).reinterpret_as_int()
      }
    }
    slots = slots.min(128)
    budget = budget.min(8 * 1024 * 1024)
  }
  for source in dl.cmds {
    let c = if web_paint && effective_scale == 1.0 {
      snap_web_box(source)
    } else {
      source
    }
    match c.op {
      // EMOON_DRAW_FILL_RECT
      1 => {
        if c.w <= 0.0 || c.h <= 0.0 || (c.rgba & 0xFFU) == 0U {
          continue
        }
        let bounds = match @primitives.Rect::new(c.x, c.y, c.w, c.h) {
          Ok(r) => r
          Err(_) => continue
        }
        let clip_id = current_clip_id()
        if c.radius > 0.0 {
          let r = clamp_half_min(c.radius, c.w, c.h)
          let shape = match @scene.PaintShape::rounded_quad(bounds, r) {
            Ok(s) => s
            Err(_) => continue
          }
          let fc = match unpack_float_color(c.rgba) {
            Ok(col) => col
            Err(e) => return Err(e)
          }
          match
            @scene.SceneItem::paint(
              next_item_id,
              shape,
              @scene.PaintFill::FloatSolid(fc),
              identity,
              1.0,
              clip_id,
            ) {
            Ok(item) => {
              items.push(item)
              next_item_id = next_item_id + 1UL
            }
            Err(_) => return Err("failed to build RoundedQuad item")
          }
        } else {
          let col = match unpack_color(c.rgba) {
            Ok(v) => v
            Err(e) => return Err(e)
          }
          match
            @scene.SceneItem::quad(
              next_item_id,
              bounds,
              col,
              identity,
              1.0,
              clip_id,
            ) {
            Ok(item) => {
              items.push(item)
              next_item_id = next_item_id + 1UL
            }
            Err(_) => return Err("failed to build QuadItem")
          }
        }
      }
      // EMOON_DRAW_BORDER_RECT
      2 => {
        if c.w <= 0.0 ||
          c.h <= 0.0 ||
          c.border_width <= 0.0 ||
          (c.rgba & 0xFFU) == 0U {
          continue
        }
        let bounds = match @primitives.Rect::new(c.x, c.y, c.w, c.h) {
          Ok(r) => r
          Err(_) => continue
        }
        let r = clamp_half_min(c.radius, c.w, c.h)
        let bw = clamp_half_min(c.border_width, c.w, c.h)
        if bw <= 0.0 {
          continue
        }
        let shape = match @scene.PaintShape::rounded_border(bounds, r, bw) {
          Ok(s) => s
          Err(_) => continue
        }
        let fc = match unpack_float_color(c.rgba) {
          Ok(col) => col
          Err(e) => return Err(e)
        }
        let clip_id = current_clip_id()
        match
          @scene.SceneItem::paint(
            next_item_id,
            shape,
            @scene.PaintFill::FloatSolid(fc),
            identity,
            1.0,
            clip_id,
          ) {
          Ok(item) => {
            items.push(item)
            next_item_id = next_item_id + 1UL
          }
          Err(_) => return Err("failed to build RoundedBorder item")
        }
      }
      // EMOON_DRAW_PUSH_CLIP
      3 => {
        let cw = if c.w < 0.0 { 0.0 } else { c.w }
        let ch = if c.h < 0.0 { 0.0 } else { c.h }
        match @primitives.Rect::new(c.x, c.y, cw, ch) {
          Ok(r) => {
            clip_stack.push(r)
            clips_changed = true
          }
          Err(_) => ()
        }
      }
      // EMOON_DRAW_POP_CLIP
      4 => {
        ignore(clip_stack.pop())
        clips_changed = true
      }
      // EMOON_DRAW_TEXT
      5 => {
        if c.text_len == 0U || (c.rgba & 0xFFU) == 0U {
          continue
        }
        let text_off = c.text_offset.reinterpret_as_int()
        let text_len = c.text_len.reinterpret_as_int()
        let text = match decode_utf8_slice(dl.text_pool, text_off, text_len) {
          Some(t) if t.length() > 0 && !has_nul_unit(t) => t
          _ => continue
        }
        let font_size = if c.font_size.is_nan() ||
          c.font_size.is_inf() ||
          c.font_size <= 0.0 {
          16.0
        } else if c.font_size > 512.0 {
          512.0
        } else {
          c.font_size
        }
        let bw = if c.w > 0.0 { c.w } else { 0.0 }
        let bh = if c.h > 0.0 { c.h } else { font_size }
        let bounds = match @primitives.Rect::new(c.x, c.y, bw, bh) {
          Ok(r) => r
          Err(_) => continue
        }
        let origin = match @primitives.Point::new(c.x, c.y) {
          Ok(p) => p
          Err(_) => continue
        }
        let col = match unpack_color(c.rgba) {
          Ok(v) => v
          Err(e) => return Err(e)
        }
        let weight = sanitize_font_weight(c.border_width)
        let family_len = c.image_id.reinterpret_as_int()
        let family_opt = if family_len > 0 && family_len <= text_off {
          match
            decode_utf8_slice(dl.text_pool, text_off - family_len, family_len) {
            Some(raw_family) => sanitize_font_family(raw_family)
            None => None
          }
        } else {
          None
        }
        if slots > 0 &&
          budget > 0 &&
          c.x < vw &&
          c.y < vh &&
          c.x + bw > 0 &&
          c.y + bh > 0 &&
          family_opt is Some(family) &&
          raster_text(c, text, family, weight, budget, autospace=dl.text_autospace(c), spacing=dl.letter_spacing(c))
          is Some((iw, ih, rect, rgba)) {
          if emit_image(iw, ih, rect, rgba) is Err(e) {
            return Err(e)
          }
          slots -= 1
          budget -= rgba.length()
          continue
        }
        let clip_id = current_clip_id()
        let built = match family_opt {
          Some(family) =>
            @scene.SceneItem::styled_text_run(
              next_item_id,
              bounds,
              origin,
              text,
              family,
              font_size,
              weight,
              col,
              identity,
              1.0,
              clip_id,
            )
          None =>
            if weight != 400 {
              @scene.SceneItem::styled_text_run(
                next_item_id,
                bounds,
                origin,
                text,
                "sans-serif",
                font_size,
                weight,
                col,
                identity,
                1.0,
                clip_id,
              )
            } else {
              @scene.SceneItem::text_run(
                next_item_id,
                bounds,
                origin,
                text,
                font_size,
                col,
                identity,
                1.0,
                clip_id,
              )
            }
        }
        match built {
          Ok(item) => {
            items.push(item)
            next_item_id = next_item_id + 1UL
          }
          Err(_) => return Err("failed to build text run item")
        }
      }
      // EMOON_DRAW_IMAGE (RGBA8 straight-alpha pixels in text_pool)
      6 => {
        let iw = c.w.to_int()
        let ih = c.h.to_int()
        if iw < 1 || ih < 1 || iw > 16384 || ih > 16384 {
          continue
        }
        let expected_len = iw * ih * 4
        let off = c.text_offset.reinterpret_as_int()
        let len = c.text_len.reinterpret_as_int()
        if len != expected_len {
          continue
        }
        let rgba = match extract_bytes(dl.text_pool, off, len) {
          Some(b) => b
          None => continue
        }
        let bounds = match @primitives.Rect::new(c.x, c.y, c.w, c.h) {
          Ok(r) => r
          Err(_) => continue
        }
        if emit_image(iw, ih, bounds, rgba) is Err(e) {
          return Err(e)
        }
      }
      _ => ()
    }
  }
  match
    @scene.SceneSnapshot::new(
      viewport, effective_scale, resources, clip_chains, items,
    ) {
    Ok(snapshot) => Ok({ snapshot, images })
    Err(_) => Err("failed to construct SceneSnapshot")
  }
}
