///|
fn color(rgba : UInt) -> @primitives.Color {
  @primitives.Color::rgba(
    ((rgba >> 24) & 255U).to_int(),
    ((rgba >> 16) & 255U).to_int(),
    ((rgba >> 8) & 255U).to_int(),
    (rgba & 255U).to_int(),
  ).unwrap()
}

///|
fn push_quad(
  items : Array[@scene.SceneItem],
  x : Double,
  y : Double,
  width : Double,
  height : Double,
  color : @primitives.Color,
  clip : Int?,
) -> Unit {
  if width <= 0.0 || height <= 0.0 { return }
  if @primitives.Rect::new(x, y, width, height) is Ok(rect) &&
    @scene.SceneItem::quad(
      (items.length() + 1).to_uint64(), rect, color,
      @scene.AffineTransform::identity(), 1.0, clip,
    ) is Ok(item) {
    items.push(item)
  }
}

///|
/// The pinned macOS Scene v1 renderer consumes quads, text and rect clips.
/// Round corners and image resources are outside this first presenter.
fn convert_scene(
  source : @display_list.DisplayList,
  width : Double,
  height : Double,
  scale : Double,
) -> Result[@scene.SceneSnapshot, String] {
  let viewport = match @primitives.Rect::new(0.0, 0.0, width, height) {
    Ok(value) => value
    Err(_) => return Err("gpui-mbt: invalid viewport")
  }
  let clips : Array[@primitives.Rect] = []
  let chains : Array[@scene.ClipChain] = []
  let items : Array[@scene.SceneItem] = []
  let mut clip : Int? = None
  for cmd in source.commands() {
    let x = cmd.x
    let y = cmd.y
    let w = cmd.w
    let h = cmd.h
    match cmd.op {
      1 => push_quad(items, x, y, w, h, color(cmd.rgba), clip)
      2 => if w > 0.0 && h > 0.0 {
        let thickness = cmd.border_width.max(0.0).min(w / 2.0).min(h / 2.0)
        let fill = color(cmd.rgba)
        push_quad(items, x, y, w, thickness, fill, clip)
        push_quad(items, x, y + h - thickness, w, thickness, fill, clip)
        push_quad(items, x, y + thickness, thickness, h - 2.0 * thickness, fill, clip)
        push_quad(items, x + w - thickness, y + thickness, thickness, h - 2.0 * thickness, fill, clip)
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
        if clips.pop() is None { return Err("gpui-mbt: unmatched clip pop") }
        if clips.is_empty() {
          clip = None
        } else {
          let id = chains.length()
          chains.push(@scene.ClipChain::new(id, clips.copy()))
          clip = Some(id)
        }
      }
      5 => if @primitives.Rect::new(x, y, w, h) is Ok(rect) {
        let text = source.command_text(cmd)
        if text != "" && @scene.SceneItem::text(
          (items.length() + 1).to_uint64(), rect, text, cmd.font_size,
          color(cmd.rgba), @scene.AffineTransform::identity(), 1.0, clip,
        ) is Ok(item) {
          items.push(item)
        }
      }
      _ => ()
    }
  }
  if !clips.is_empty() { return Err("gpui-mbt: unclosed clip") }
  match @scene.SceneSnapshot::new(viewport, scale, [], chains, items) {
    Ok(frame) => Ok(frame)
    Err(_) => Err("gpui-mbt: invalid Scene v1 frame")
  }
}
