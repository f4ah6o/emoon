///|
fn color(rgba : UInt32) -> @primitives.Color {
  @primitives.Color::rgba(
    ((rgba >> 24) & 255U).to_int(),
    ((rgba >> 16) & 255U).to_int(),
    ((rgba >> 8) & 255U).to_int(),
    (rgba & 255U).to_int(),
  ).unwrap()
}

///|
fn color_float(rgba : UInt32) -> @primitives.FloatColor {
  @primitives.FloatColor::rgba(
    ((rgba >> 24) & 255U).to_double() / 255.0,
    ((rgba >> 16) & 255U).to_double() / 255.0,
    ((rgba >> 8) & 255U).to_double() / 255.0,
    (rgba & 255U).to_double() / 255.0,
  ).unwrap()
}

///|
fn preferred_font(css : String) -> String {
  let first = css.split(",").head().unwrap_or_default().trim().to_owned()
  let length = first.length()
  let family = if length >= 2 &&
    (
      (first[0] == '"' && first[length - 1] == '"') ||
      (first[0] == '\'' && first[length - 1] == '\'')
    ) {
    first[1:length - 1].to_owned()
  } else {
    first
  }
  match family.to_lower() {
    ""
    | "system-ui"
    | "-apple-system"
    | "blinkmacsystemfont"
    | "sans-serif"
    | "ui-sans-serif" => "sans"
    "monospace" | "ui-monospace" => "Menlo"
    "serif" | "ui-serif" => "Times New Roman"
    _ => family
  }
}

///|
priv struct PreparedImage {
  id : UInt64
  width : Int32
  height : Int32
  rgba : Bytes
}

///|
priv struct PreparedScene {
  snapshot : @scene.SceneSnapshot
  images : Array[PreparedImage]
}

///|
fn convert_scene(
  source : @display_list.DisplayList,
  width : Double,
  height : Double,
  scale : Double,
) -> Result[PreparedScene, String] {
  let viewport = match @primitives.Rect::new(0.0, 0.0, width, height) {
    Ok(value) => value
    Err(_) => return Err("gpui-mbt: invalid viewport")
  }
  let clips : Array[@primitives.Rect] = []
  let chains : Array[@scene.ClipChain] = []
  let items : Array[@scene.SceneItem] = []
  let resources : Array[@scene.SceneResource] = []
  let images : Array[PreparedImage] = []
  let image_keys : Map[(String, Int32, Int32), UInt64] = Map([])
  let identity = @scene.AffineTransform::identity()
  let mut clip : Int32? = None
  for cmd in source.commands() {
    let x = cmd.x
    let y = cmd.y
    let w = cmd.w
    let h = cmd.h
    match cmd.op {
      1 | 2 => {
        if w <= 0.0 || h <= 0.0 {
          continue
        }
        guard @primitives.Rect::new(x, y, w, h) is Ok(rect) else { continue }
        let item_id = (items.length() + 1).to_uint64()
        if cmd.op == 1 && cmd.radius <= 0.0 {
          if @scene.SceneItem::quad(
              item_id,
              rect,
              color(cmd.rgba),
              identity,
              1.0,
              clip,
            )
            is Ok(item) {
            items.push(item)
          }
        } else {
          let r = cmd.radius.max(0.0).min(w / 2.0).min(h / 2.0)
          let border = cmd.border_width.max(0.0).min(w / 2.0).min(h / 2.0)
          if cmd.op == 2 && border == 0.0 {
            continue
          }
          let shape = if cmd.op == 1 {
            @scene.PaintShape::rounded_quad(rect, r)
          } else {
            @scene.PaintShape::rounded_border(rect, r, border)
          }
          if shape is Ok(shape) &&
            @scene.SceneItem::paint(
              item_id,
              shape,
              @scene.FloatSolid(color_float(cmd.rgba)),
              identity,
              1.0,
              clip,
            )
            is Ok(item) {
            items.push(item)
          }
        }
      }
      3 => {
        let rect = match @primitives.Rect::new(x, y, w.max(0.0), h.max(0.0)) {
          Ok(rect) => rect
          Err(_) => return Err("gpui-mbt: invalid clip")
        }
        clips.push(rect)
        let id = chains.length()
        chains.push(@scene.ClipChain::new(id, clips.copy()))
        clip = Some(id)
      }
      4 => {
        if clips.pop() is None {
          return Err("gpui-mbt: unmatched clip pop")
        }
        if clips.is_empty() {
          clip = None
        } else {
          let id = chains.length()
          chains.push(@scene.ClipChain::new(id, clips.copy()))
          clip = Some(id)
        }
      }
      5 =>
        if @primitives.Rect::new(x, y, w, h) is Ok(rect) {
          let text = source.command_text(cmd)
          let font_size = cmd.font_size
          let weight = if cmd.border_width > 0.0 {
            cmd.border_width.to_int().max(1).min(1000)
          } else {
            400
          }
          let family = preferred_font(source.command_font_family(cmd))
          let origin_y = y + (cmd.radius - font_size).max(0.0) / 2.0
          let item_id = (items.length() + 1).to_uint64()
          if text != "" &&
            @primitives.Point::new(x, origin_y) is Ok(origin) &&
            @scene.SceneItem::styled_text_run(
              item_id,
              rect,
              origin,
              text,
              family,
              font_size,
              weight,
              color(cmd.rgba),
              identity,
              1.0,
              clip,
            )
            is Ok(item) {
            items.push(item)
          }
        }
      6 => {
        if w < 1.0 || h < 1.0 || w > 256.0 || h > 256.0 {
          continue
        }
        let iw = w.to_int()
        let ih = h.to_int()
        let rgba = source.command_payload(cmd)
        if rgba.length() != iw * ih * 4 {
          continue
        }
        guard @primitives.Rect::new(x, y, w, h) is Ok(rect) else { continue }
        let digest = @crypto.bytes_to_hex_string(
          Bytes::from_array(@crypto.sha256(rgba[:])[:])[:],
        )
        let image_id = match image_keys.get((digest, iw, ih)) {
          Some(id) => id
          None => {
            guard @scene.ImageData::new(digest, iw, ih, 1) is Ok(data) else {
              continue
            }
            let id = (images.length() + 1).to_uint64()
            images.push({ id, width: iw, height: ih, rgba, })
            resources.push(@scene.SceneResource::image(id, data))
            image_keys.set((digest, iw, ih), id)
            id
          }
        }
        if @scene.SceneItem::image(
            (items.length() + 1).to_uint64(),
            image_id,
            0,
            rect,
            rect,
            identity,
            1.0,
            clip,
          )
          is Ok(item) {
          items.push(item)
        }
      }
      _ => ()
    }
  }
  if !clips.is_empty() {
    return Err("gpui-mbt: unclosed clip")
  }
  match @scene.SceneSnapshot::new(viewport, scale, resources, chains, items) {
    Ok(snapshot) => Ok({ snapshot, images, })
    Err(_) => Err("gpui-mbt: invalid scene frame")
  }
}
