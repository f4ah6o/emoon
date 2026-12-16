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
  text_pool : Bytes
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
  }
}

///|
pub fn LiveDomLayout::set_document(
  self : LiveDomLayout,
  html : String,
  css? : Array[String] = [],
) -> Unit {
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
) -> DisplayList {
  let size = @values.Size::new(viewport_width, viewport_height)
  let prepared = @css_prepare.prepare_external_css(
    external_css, viewport_width, viewport_height,
  )
  let root = @crater_renderer.render_html_to_paint_tree_with_external_css(
    html, size, prepared,
  )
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
  collect_node(root, -scroll_x, -scroll_y, 1.0, cmds, boxes, text_bytes)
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
  { cmds, boxes, text_pool: Bytes::from_array(text_bytes) }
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
fn collect_node(
  node : @model.PaintNode,
  ox : Double,
  oy : Double,
  parent_opacity : Double,
  cmds : Array[DrawCmd],
  boxes : Array[LayoutBox],
  text_bytes : Array[Byte],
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
  if w > 0.0 && h > 0.0 {
    boxes.push({
      id: extract_dom_id(node.id),
      tag: node.tag,
      x,
      y,
      width: w,
      height: h,
    })
    if !node.paint.background_color.is_transparent() {
      let bg = pack_rgba_with_opacity(node.paint.background_color, opacity)
      if (bg & 0xFFU) > 0U {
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
    if bt > 0.0 && bt == br && bt == bb && bt == bl && !node.paint.border_top_color.is_transparent() {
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
    match node.text {
      Some(t) =>
        if t.length() > 0 {
          let fg = pack_rgba_with_opacity(node.paint.color, opacity)
          if (fg & 0xFFU) > 0U {
            let encoded = @utf8.encode(t)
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
              radius: 0.0,
              border_width: 0.0,
              text_offset: offset,
              text_len: len,
              font_size,
              image_id: 0U,
            })
          }
        }
      None => ()
    }
  }
  let clips = w > 0.0 && h > 0.0 && node.clips_content()
  if clips {
    cmds.push({
      op: 3, // EMOON_DRAW_PUSH_CLIP
      x,
      y,
      w,
      h,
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
    collect_node(child, x, y, opacity, cmds, boxes, text_bytes)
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
  let mut i = self.boxes.length() - 1
  while i >= 0 {
    let b = self.boxes[i]
    if b.id != "" &&
      x >= b.x &&
      x <= b.x + b.width &&
      y >= b.y &&
      y <= b.y + b.height {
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
