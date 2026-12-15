///|
/// A laid-out element bounding box for hit-testing & DOM getBoundingClientRect.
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
/// Backend-agnostic display command matching C struct `EmoonDrawCmd` (32 bytes).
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
}

///|
pub struct DisplayList {
  cmds : Array[DrawCmd]
  boxes : Array[LayoutBox]
}

///|
/// Render HTML + external CSS via Crater into a backend-agnostic DisplayList + hit boxes.
/// Does NOT depend on `f4ah6o/gpui` (`gpui.mbt`).
pub fn render_html_to_display_list(
  html : String,
  external_css : Array[String],
  viewport_width : Double,
  viewport_height : Double,
) -> DisplayList {
  let size = @values.Size::new(viewport_width, viewport_height)
  let root = @crater_renderer.render_html_to_paint_tree_with_external_css(
    html, size, external_css,
  )
  let cmds : Array[DrawCmd] = []
  let boxes : Array[LayoutBox] = []
  collect_node(root, 0.0, 0.0, cmds, boxes)
  { cmds, boxes }
}

///|
fn pack_rgba(c : @values.Color) -> UInt {
  let r = c.r.reinterpret_as_uint() & 0xFFU
  let g = c.g.reinterpret_as_uint() & 0xFFU
  let b = c.b.reinterpret_as_uint() & 0xFFU
  let a = (c.a * 255.0).to_int().reinterpret_as_uint() & 0xFFU
  (r << 24) | (g << 16) | (b << 8) | a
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
  cmds : Array[DrawCmd],
  boxes : Array[LayoutBox],
) -> Unit {
  let x = ox + node.x
  let y = oy + node.y
  let w = node.width
  let h = node.height
  if w > 0.0 && h > 0.0 {
    boxes.push({ id: extract_dom_id(node.id), tag: node.tag, x, y, width: w, height: h })
    if !node.paint.background_color.is_transparent() {
      cmds.push({
        op: 1, // EMOON_DRAW_FILL_RECT
        x,
        y,
        w,
        h,
        rgba: pack_rgba(node.paint.background_color),
        radius: 0.0,
        border_width: 0.0,
      })
    }
    match node.text {
      Some(t) =>
        if t.length() > 0 {
          cmds.push({
            op: 5, // EMOON_DRAW_TEXT
            x,
            y,
            w,
            h,
            rgba: pack_rgba(node.paint.color),
            radius: 0.0,
            border_width: 0.0,
          })
        }
      None => ()
    }
  }
  for child in node.children {
    collect_node(child, x, y, cmds, boxes)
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
/// Submit the DisplayList command count to a native Rust GPUI window.
pub fn DisplayList::submit_to_gpui(
  self : DisplayList,
  win : @gpui_rs.GpuiWindow,
) -> Result[Int, String] {
  // Each EmoonDrawCmd is 32 bytes; allocate zero-initialized C buffer of matching size.
  let count = self.cmds.length()
  let buf = Bytes::make(count * 32, b'\x00')
  match win.submit_display_list_bytes(buf, count) {
    Ok(_) => Ok(count)
    Err(e) => Err(e)
  }
}
