///|
/// A laid-out element bounding box recorded during PaintNode traversal for hit testing.
#derive(Eq)
pub struct HitEntry {
  id : String
  tag : String
  x : Double
  y : Double
  width : Double
  height : Double
}

///|
/// Output of converting a Crater PaintNode tree into a gpui.mbt SceneSnapshot.
pub struct RenderedFrame {
  snapshot : @scene.SceneSnapshot
  hits : Array[HitEntry]
  quad_count : Int
  text_count : Int
}

///|
/// Render an HTML document (with optional external CSS strings and SVG assets) through Crater
/// and convert the resulting PaintNode tree into a gpui.mbt SceneSnapshot + HitTable.
pub fn render_html_to_scene(
  html : String,
  external_css : Array[String],
  viewport_width : Double,
  viewport_height : Double,
  scale : Double,
  svg_assets? : Map[String, String] = {},
) -> Result[RenderedFrame, String] {
  let size = @values.Size::new(viewport_width, viewport_height)
  let prepared = prepare_external_css(
    external_css,
    viewport_width,
    viewport_height,
  )
  let root = @crater_renderer.render_html_to_paint_tree_with_external_css(
    html, size, prepared,
  )
  let progress_ratio = extract_progress_ratio(html)
  let icon_ctx = build_svg_icon_context(html, external_css, svg_assets)
  let text_ctx = build_text_layout_context(prepared, icon_ctx.id_to_classes)
  paint_tree_to_scene_with_context(
    root, viewport_width, viewport_height, scale, progress_ratio, icon_ctx, text_ctx,
  )
}

///|
/// Convert a Crater PaintNode tree into a gpui.mbt SceneSnapshot and hit table.
pub fn paint_tree_to_scene(
  root : @model.PaintNode,
  viewport_width : Double,
  viewport_height : Double,
  scale : Double,
) -> Result[RenderedFrame, String] {
  let empty_ctx = build_svg_icon_context("", [], {})
  let empty_text_ctx = build_text_layout_context([], {})
  paint_tree_to_scene_with_context(
    root, viewport_width, viewport_height, scale, 0.0, empty_ctx, empty_text_ctx,
  )
}

///|
fn paint_tree_to_scene_with_context(
  root : @model.PaintNode,
  viewport_width : Double,
  viewport_height : Double,
  scale : Double,
  progress_ratio : Double,
  icon_ctx : SvgIconContext,
  text_ctx : TextLayoutContext,
) -> Result[RenderedFrame, String] {
  let viewport = match
    @primitives.Rect::new(0.0, 0.0, viewport_width, viewport_height) {
    Ok(r) => r
    Err(_) => return Err("invalid viewport rect")
  }
  let builder = match @scene.SceneBuilder::new(viewport, scale) {
    Ok(b) => b
    Err(_) => return Err("failed to create SceneBuilder")
  }
  let hits : Array[HitEntry] = []
  let quad_count = Ref(0)
  let text_count = Ref(0)
  emit_node(
    root,
    0.0,
    0.0,
    1.0,
    "",
    0.0,
    viewport_width,
    TextAlignment::Left,
    1.24,
    1,
    progress_ratio,
    icon_ctx,
    text_ctx,
    builder,
    hits,
    quad_count,
    text_count,
  )
  let snapshot = match builder.snapshot() {
    Ok(s) => s
    Err(_) => return Err("failed to build SceneSnapshot")
  }
  Ok({
    snapshot,
    hits,
    quad_count: quad_count.val,
    text_count: text_count.val,
  })
}

///|
/// Hit-test a logical point (x, y) against recorded paint boxes (topmost first).
/// Prefers elements with a non-empty `id` attribute.
pub fn RenderedFrame::hit_test_id(
  self : RenderedFrame,
  x : Double,
  y : Double,
) -> String? {
  let mut i = self.hits.length() - 1
  while i >= 0 {
    let h = self.hits[i]
    if h.id != "" &&
      x >= h.x &&
      x <= h.x + h.width &&
      y >= h.y &&
      y <= h.y + h.height {
      return Some(h.id)
    }
    i = i - 1
  }
  None
}

///|
fn css_color_to_gpui(
  c : @values.Color,
  opacity : Double,
) -> @primitives.Color? {
  let eff_a = c.a * opacity
  if eff_a <= 0.001 {
    return None
  }
  let r = clamp_u8(c.r)
  let g = clamp_u8(c.g)
  let b = clamp_u8(c.b)
  let a = clamp_u8((eff_a * 255.0).to_int())
  match @primitives.Color::rgba(r, g, b, a) {
    Ok(col) => Some(col)
    Err(_) => None
  }
}

///|
fn clamp_u8(v : Int) -> Int {
  if v < 0 {
    0
  } else if v > 255 {
    255
  } else {
    v
  }
}

///|
fn emit_side_border(
  builder : @scene.SceneBuilder,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
  color : @values.Color,
  opacity : Double,
  quad_count : Ref[Int],
) -> Unit {
  if w <= 0.0 || h <= 0.0 {
    return
  }
  match css_color_to_gpui(color, opacity) {
    Some(bc) =>
      match @primitives.Rect::new(x, y, w, h) {
        Ok(r) =>
          match builder.quad(r, bc) {
            Ok(_) => quad_count.val = quad_count.val + 1
            Err(_) => ()
          }
        Err(_) => ()
      }
    None => ()
  }
}

///|
fn emit_gpui_svg_icon(
  builder : @scene.SceneBuilder,
  icon : SvgIcon,
  x : Double,
  y : Double,
  width : Double,
  height : Double,
  color : @primitives.Color,
  quad_count : Ref[Int],
) -> Unit {
  if icon.view_w <= 0.0 || icon.view_h <= 0.0 || width <= 0.0 || height <= 0.0 {
    return
  }
  let sx = width / icon.view_w
  let sy = height / icon.view_h
  let scale = if sx < sy { sx } else { sy }
  let draw_w = icon.view_w * scale
  let draw_h = icon.view_h * scale
  let ox = x + (width - draw_w) / 2.0 - icon.view_x * scale
  let oy = y + (height - draw_h) / 2.0 - icon.view_y * scale
  let mut emitted = false
  for prim in icon.elements {
    match prim {
      Rect(x=rx0, y=ry0, w=rw, h=rh, ..) =>
        match
          @primitives.Rect::new(
            ox + rx0 * scale,
            oy + ry0 * scale,
            rw * scale,
            rh * scale,
          ) {
          Ok(r) =>
            match builder.quad(r, color) {
              Ok(_) => {
                quad_count.val = quad_count.val + 1
                emitted = true
              }
              Err(_) => ()
            }
          Err(_) => ()
        }
      Circle(cx~, cy~, r=rad, ..) =>
        match
          @primitives.Rect::new(
            ox + (cx - rad) * scale,
            oy + (cy - rad) * scale,
            rad * 2.0 * scale,
            rad * 2.0 * scale,
          ) {
          Ok(r) =>
            match builder.border(r, 1.2, color) {
              Ok(_) => {
                quad_count.val = quad_count.val + 1
                emitted = true
              }
              Err(_) => ()
            }
          Err(_) => ()
        }
      _ => ()
    }
  }
  if !emitted {
    match @primitives.Rect::new(x, y, width, height) {
      Ok(r) =>
        match builder.border(r, 1.2, color) {
          Ok(_) => quad_count.val = quad_count.val + 1
          Err(_) => ()
        }
      Err(_) => ()
    }
  }
}

///|
fn emit_node(
  node : @model.PaintNode,
  offset_x : Double,
  offset_y : Double,
  parent_opacity : Double,
  parent_dom_id : String,
  parent_box_x : Double,
  parent_box_w : Double,
  inherited_align : TextAlignment,
  inherited_lh : Double,
  child_index_1based : Int,
  progress_ratio : Double,
  icon_ctx : SvgIconContext,
  text_ctx : TextLayoutContext,
  builder : @scene.SceneBuilder,
  hits : Array[HitEntry],
  quad_count : Ref[Int],
  text_count : Ref[Int],
) -> Unit {
  let props = node.paint
  if !props.should_render() {
    return
  }
  let opacity = parent_opacity * props.opacity
  if opacity <= 0.001 {
    return
  }
  let abs_x = offset_x + node.x
  let abs_y = offset_y + node.y
  let dom_id = extract_dom_id(node.id)
  let next_parent_id = if dom_id != "" { dom_id } else { parent_dom_id }
  let effective_align = text_ctx.resolve_align(
    node.tag,
    node.id,
    dom_id,
    child_index_1based,
    inherited_align,
  )
  let effective_lh = text_ctx.resolve_line_height(
    node.tag,
    node.id,
    dom_id,
    child_index_1based,
    inherited_lh,
  )
  let next_box_x = if node.tag != "#text" && node.width > 0.0 {
    abs_x
  } else {
    parent_box_x
  }
  let next_box_w = if node.tag != "#text" && node.width > 0.0 {
    node.width
  } else {
    parent_box_w
  }

  if node.width > 0.0 && node.height > 0.0 {
    hits.push({
      id: dom_id,
      tag: node.tag,
      x: abs_x,
      y: abs_y,
      width: node.width,
      height: node.height,
    })

    match @primitives.Rect::new(abs_x, abs_y, node.width, node.height) {
      Ok(rect) => {
        if node.tag == "img" {
          match icon_ctx.resolve_img_icon(dom_id, parent_dom_id) {
            Some(icon) => {
              let icon_col = if icon_ctx.invert_img {
                @primitives.Color::rgba(255, 255, 255, 235).unwrap()
              } else {
                match css_color_to_gpui(props.color, opacity) {
                  Some(c) => c
                  None => @primitives.Color::rgba(255, 255, 255, 235).unwrap()
                }
              }
              emit_gpui_svg_icon(
                builder,
                icon,
                abs_x,
                abs_y,
                node.width,
                node.height,
                icon_col,
                quad_count,
              )
            }
            None => ()
          }
        } else {
          match css_color_to_gpui(props.background_color, opacity) {
            Some(bg) =>
              match builder.quad(rect, bg) {
                Ok(_) => quad_count.val = quad_count.val + 1
                Err(_) => ()
              }
            None => ()
          }
          match icon_ctx.resolve_css_icon(node.id) {
            Some(icon) => {
              let icon_col = match css_color_to_gpui(props.color, opacity) {
                Some(c) => c
                None => @primitives.Color::rgba(255, 255, 255, 235).unwrap()
              }
              emit_gpui_svg_icon(
                builder,
                icon,
                abs_x,
                abs_y,
                node.width,
                node.height,
                icon_col,
                quad_count,
              )
            }
            None => ()
          }
          if node.tag == "progress" && progress_ratio > 0.0 {
            let fill_w = node.width * progress_ratio
            match @primitives.Rect::new(abs_x, abs_y, fill_w, node.height) {
              Ok(fill_rect) =>
                match @primitives.Color::rgba(235, 235, 235, 255) {
                  Ok(fc) =>
                    match builder.quad(fill_rect, fc) {
                      Ok(_) => quad_count.val = quad_count.val + 1
                      Err(_) => ()
                    }
                  Err(_) => ()
                }
              Err(_) => ()
            }
          }
        }
        let bt = props.border_top_width
        let br = props.border_right_width
        let bb = props.border_bottom_width
        let bl = props.border_left_width
        if bt > 0.0 && bt == br && bt == bb && bt == bl {
          match css_color_to_gpui(props.border_top_color, opacity) {
            Some(bc) =>
              match builder.border(rect, bt, bc) {
                Ok(_) => quad_count.val = quad_count.val + 1
                Err(_) => ()
              }
            None => ()
          }
        } else {
          if bt > 0.0 {
            emit_side_border(
              builder,
              abs_x,
              abs_y,
              node.width,
              bt,
              props.border_top_color,
              opacity,
              quad_count,
            )
          }
          if bb > 0.0 {
            emit_side_border(
              builder,
              abs_x,
              abs_y + node.height - bb,
              node.width,
              bb,
              props.border_bottom_color,
              opacity,
              quad_count,
            )
          }
          if bl > 0.0 {
            emit_side_border(
              builder,
              abs_x,
              abs_y,
              bl,
              node.height,
              props.border_left_color,
              opacity,
              quad_count,
            )
          }
          if br > 0.0 {
            emit_side_border(
              builder,
              abs_x + node.width - br,
              abs_y,
              br,
              node.height,
              props.border_right_color,
              opacity,
              quad_count,
            )
          }
        }
        match node.text {
          Some(raw_text) => {
            let trimmed = raw_text.trim().to_owned()
            if trimmed != "" {
              let fg = match css_color_to_gpui(props.color, opacity) {
                Some(c) => c
                None => @primitives.Color::rgba(240, 240, 240, 255).unwrap()
              }
              let font_size = if props.font_size > 1.0 {
                props.font_size
              } else {
                14.0
              }
              let avail_w = if parent_box_w > 0.0 && (node.width > parent_box_w || effective_align != TextAlignment::Left) {
                parent_box_w
              } else {
                node.width
              }
              let box_x = if parent_box_w > 0.0 && (node.width > parent_box_w || effective_align != TextAlignment::Left) {
                parent_box_x
              } else {
                abs_x
              }
              let gpui_align = match effective_align {
                TextAlignment::Center => @scene.TextAlign::Center
                TextAlignment::Right => @scene.TextAlign::Right
                TextAlignment::Left => @scene.TextAlign::Left
              }
              let should_wrap = (parent_box_w > 0.0 && node.width > parent_box_w + 2.0) ||
                (avail_w > 0.0 && estimate_text_width(trimmed, font_size) > avail_w * 1.15)
              let lines = if should_wrap {
                wrap_text_lines(trimmed, avail_w, font_size)
              } else {
                [trimmed]
              }
              let line_height = font_size * effective_lh
              let mut any_emitted = false
              for idx = 0; idx < lines.length(); idx = idx + 1 {
                let line = lines[idx]
                let est_w = estimate_text_width(line, font_size)
                let draw_w = if est_w < avail_w { est_w } else { avail_w }
                let line_y = abs_y + idx.to_double() * line_height
                match @primitives.Rect::new(box_x, line_y, avail_w, line_height) {
                  Ok(line_rect) =>
                    match
                      builder.text(
                        line_rect,
                        line,
                        font_size,
                        fg,
                        gpui_align,
                        @scene.TextVerticalAlign::Top,
                        draw_w,
                        line_height,
                        None,
                      ) {
                      Ok(_) => any_emitted = true
                      Err(_) => ()
                    }
                  Err(_) => ()
                }
              }
              if any_emitted {
                text_count.val = text_count.val + 1
              }
            }
          }
          None => ()
        }
      }
      Err(_) => ()
    }
  }

  let mut elem_idx = 0
  for child in node.children {
    if child.tag != "#text" {
      elem_idx = elem_idx + 1
    }
    emit_node(
      child,
      abs_x,
      abs_y,
      opacity,
      next_parent_id,
      next_box_x,
      next_box_w,
      effective_align,
      effective_lh,
      if child.tag != "#text" { elem_idx } else { 0 },
      progress_ratio,
      icon_ctx,
      text_ctx,
      builder,
      hits,
      quad_count,
      text_count,
    )
  }
}

///|
/// Extract the HTML `id` attribute from Crater's `PaintNode.id` format
/// (e.g. `"button#skip-btn"` or `"div#card.active"` -> `"skip-btn"`, `"card"`).
/// Returns `""` for text nodes (`"#text"`) and elements without an `id`.
fn extract_dom_id(raw : String) -> String {
  if raw == "" || raw.has_prefix("#") {
    return ""
  }
  match raw.find("#") {
    Some(idx) => {
      let rest = raw[idx + 1:].to_owned()
      match rest.find(".") {
        Some(dot) => rest[:dot].to_owned()
        None => rest
      }
    }
    None => ""
  }
}
