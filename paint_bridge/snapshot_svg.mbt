///|
/// Visual snapshot output (SVG vector render + structured layout/hit JSON)
/// generated directly from the Crater PaintNode tree using the exact same
/// traversal and color/typography rules as `paint_tree_to_scene`.
/// Designed for visual regression testing and `mizchi/vlmkit` comparisons.
pub struct VisualSnapshot {
  svg : String
  layout_json : String
  quad_count : Int
  text_count : Int
  hit_count : Int
}

///|
fn xml_escape(s : String) -> String {
  let buf = StringBuilder()
  for ch in s {
    match ch {
      '&' => buf.write_string("&amp;")
      '<' => buf.write_string("&lt;")
      '>' => buf.write_string("&gt;")
      '"' => buf.write_string("&quot;")
      '\'' => buf.write_string("&#39;")
      _ => buf.write_char(ch)
    }
  }
  buf.to_string()
}

///|
fn json_escape(s : String) -> String {
  let buf = StringBuilder()
  for ch in s {
    match ch {
      '\\' => buf.write_string("\\\\")
      '"' => buf.write_string("\\\"")
      '\n' => buf.write_string("\\n")
      '\r' => buf.write_string("\\r")
      '\t' => buf.write_string("\\t")
      _ => buf.write_char(ch)
    }
  }
  buf.to_string()
}

///|
fn rgba_css(c : @values.Color, opacity : Double) -> String? {
  let eff_a = c.a * opacity
  if eff_a <= 0.001 {
    return None
  }
  let r = clamp_u8(c.r)
  let g = clamp_u8(c.g)
  let b = clamp_u8(c.b)
  if eff_a >= 0.999 {
    Some(
      "rgb(" +
      r.to_string() +
      "," +
      g.to_string() +
      "," +
      b.to_string() +
      ")",
    )
  } else {
    let a_pct = (eff_a * 1000.0 + 0.5).to_int()
    let whole = a_pct / 1000
    let frac = a_pct % 1000
    let frac_str = if frac < 10 {
      "00" + frac.to_string()
    } else if frac < 100 {
      "0" + frac.to_string()
    } else {
      frac.to_string()
    }
    Some(
      "rgba(" +
      r.to_string() +
      "," +
      g.to_string() +
      "," +
      b.to_string() +
      "," +
      whole.to_string() +
      "." +
      frac_str +
      ")",
    )
  }
}

///|
fn fmt_num(v : Double) -> String {
  let scaled = (v * 10.0 + (if v >= 0.0 { 0.5 } else { -0.5 })).to_int()
  let neg = scaled < 0
  let abs_s = if neg { -scaled } else { scaled }
  let whole = abs_s / 10
  let frac = abs_s % 10
  let prefix = if neg { "-" } else { "" }
  if frac == 0 {
    prefix + whole.to_string()
  } else {
    prefix + whole.to_string() + "." + frac.to_string()
  }
}

///|
fn emit_svg_side_border(
  svg_buf : StringBuilder,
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
  match rgba_css(color, opacity) {
    Some(bc) => {
      svg_buf.write_string("  <rect x=\"")
      svg_buf.write_string(fmt_num(x))
      svg_buf.write_string("\" y=\"")
      svg_buf.write_string(fmt_num(y))
      svg_buf.write_string("\" width=\"")
      svg_buf.write_string(fmt_num(w))
      svg_buf.write_string("\" height=\"")
      svg_buf.write_string(fmt_num(h))
      svg_buf.write_string("\" fill=\"")
      svg_buf.write_string(bc)
      svg_buf.write_string("\" />\n")
      quad_count.val = quad_count.val + 1
    }
    None => ()
  }
}

///|
fn emit_svg_node(
  node : @model.PaintNode,
  offset_x : Double,
  offset_y : Double,
  parent_opacity : Double,
  parent_dom_id : String,
  parent_box_x : Double,
  parent_box_w : Double,
  inherited_align : TextAlignment,
  inherited_weight : Int,
  inherited_lh : Double,
  child_index_1based : Int,
  progress_ratio : Double,
  icon_ctx : SvgIconContext,
  text_ctx : TextLayoutContext,
  svg_buf : StringBuilder,
  nodes_json : Array[String],
  quad_count : Ref[Int],
  text_count : Ref[Int],
  hit_count : Ref[Int],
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
  let effective_weight = text_ctx.resolve_font_weight(
    node.tag,
    node.id,
    dom_id,
    child_index_1based,
    inherited_weight,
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
    hit_count.val = hit_count.val + 1
    let mut text_field = ""
    let raw_rx = props.border_top_left_radius
    let max_rx = (if node.width < node.height { node.width } else { node.height }) / 2.0
    let rx = if raw_rx > max_rx { max_rx } else { raw_rx }
    let rx_attr = if rx > 0.0 {
      " rx=\"" + fmt_num(rx) + "\""
    } else {
      ""
    }

    if node.tag == "img" {
      match icon_ctx.resolve_img_icon(dom_id, parent_dom_id) {
        Some(icon) => {
          let default_color = if icon_ctx.invert_img {
            "rgba(255,255,255,0.92)"
          } else {
            match rgba_css(props.color, opacity) {
              Some(c) => c
              None => "rgba(255,255,255,0.92)"
            }
          }
          let emitted = emit_svg_icon_markup(
            svg_buf,
            icon,
            abs_x,
            abs_y,
            node.width,
            node.height,
            default_color,
            opacity,
          )
          if emitted > 0 {
            quad_count.val = quad_count.val + 1
          }
        }
        None => {
          // Fallback circular icon indicator when no SVG asset is available
          let cx = abs_x + node.width / 2.0
          let cy = abs_y + node.height / 2.0
          let r = if node.height < node.width {
            node.height * 0.42
          } else {
            node.width * 0.42
          }
          svg_buf.write_string("  <circle cx=\"")
          svg_buf.write_string(fmt_num(cx))
          svg_buf.write_string("\" cy=\"")
          svg_buf.write_string(fmt_num(cy))
          svg_buf.write_string("\" r=\"")
          svg_buf.write_string(fmt_num(r))
          svg_buf.write_string(
            "\" fill=\"none\" stroke=\"rgba(255,255,255,0.85)\" stroke-width=\"1.2\" />\n",
          )
          quad_count.val = quad_count.val + 1
        }
      }
    } else {
      match rgba_css(props.background_color, opacity) {
        Some(bg) => {
          svg_buf.write_string("  <rect x=\"")
          svg_buf.write_string(fmt_num(abs_x))
          svg_buf.write_string("\" y=\"")
          svg_buf.write_string(fmt_num(abs_y))
          svg_buf.write_string("\" width=\"")
          svg_buf.write_string(fmt_num(node.width))
          svg_buf.write_string("\" height=\"")
          svg_buf.write_string(fmt_num(node.height))
          svg_buf.write_string("\"")
          svg_buf.write_string(rx_attr)
          svg_buf.write_string(" fill=\"")
          svg_buf.write_string(bg)
          svg_buf.write_string("\" />\n")
          quad_count.val = quad_count.val + 1
        }
        None => ()
      }
      match icon_ctx.resolve_css_icon(node.id) {
        Some(icon) => {
          let default_color = match rgba_css(props.color, opacity) {
            Some(c) => c
            None => "rgba(255,255,255,0.92)"
          }
          let emitted = emit_svg_icon_markup(
            svg_buf,
            icon,
            abs_x,
            abs_y,
            node.width,
            node.height,
            default_color,
            opacity,
          )
          if emitted > 0 {
            quad_count.val = quad_count.val + 1
          }
        }
        None => ()
      }
      if node.tag == "progress" && progress_ratio > 0.0 {
        let fill_w = node.width * progress_ratio
        svg_buf.write_string("  <rect x=\"")
        svg_buf.write_string(fmt_num(abs_x))
        svg_buf.write_string("\" y=\"")
        svg_buf.write_string(fmt_num(abs_y))
        svg_buf.write_string("\" width=\"")
        svg_buf.write_string(fmt_num(fill_w))
        svg_buf.write_string("\" height=\"")
        svg_buf.write_string(fmt_num(node.height))
        svg_buf.write_string("\"")
        svg_buf.write_string(rx_attr)
        svg_buf.write_string(" fill=\"rgb(235,235,235)\" />\n")
        quad_count.val = quad_count.val + 1
      }
    }

    let bt = props.border_top_width
    let br = props.border_right_width
    let bb = props.border_bottom_width
    let bl = props.border_left_width
    if bt > 0.0 && bt == br && bt == bb && bt == bl {
      match rgba_css(props.border_top_color, opacity) {
        Some(bc) => {
          svg_buf.write_string("  <rect x=\"")
          svg_buf.write_string(fmt_num(abs_x))
          svg_buf.write_string("\" y=\"")
          svg_buf.write_string(fmt_num(abs_y))
          svg_buf.write_string("\" width=\"")
          svg_buf.write_string(fmt_num(node.width))
          svg_buf.write_string("\" height=\"")
          svg_buf.write_string(fmt_num(node.height))
          svg_buf.write_string("\"")
          svg_buf.write_string(rx_attr)
          svg_buf.write_string(" fill=\"none\" stroke=\"")
          svg_buf.write_string(bc)
          svg_buf.write_string("\" stroke-width=\"")
          svg_buf.write_string(fmt_num(bt))
          svg_buf.write_string("\" />\n")
          quad_count.val = quad_count.val + 1
        }
        None => ()
      }
    } else {
      if bt > 0.0 {
        emit_svg_side_border(
          svg_buf,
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
        emit_svg_side_border(
          svg_buf,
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
        emit_svg_side_border(
          svg_buf,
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
        emit_svg_side_border(
          svg_buf,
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
          text_field = trimmed
          let fg = match rgba_css(props.color, opacity) {
            Some(c) => c
            None => "rgb(240,240,240)"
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
          let should_wrap = (parent_box_w > 0.0 && node.width > parent_box_w + 2.0) ||
            (avail_w > 0.0 && estimate_text_width(trimmed, font_size) > avail_w * 1.15)
          let lines = if should_wrap {
            wrap_text_lines(trimmed, avail_w, font_size)
          } else {
            [trimmed]
          }
          let line_height = font_size * effective_lh
          let weight_attr = if effective_weight != 400 {
            " font-weight=\"" + effective_weight.to_string() + "\""
          } else {
            ""
          }
          let (text_x, anchor_attr) = match effective_align {
            TextAlignment::Center => (box_x + avail_w / 2.0, " text-anchor=\"middle\"")
            TextAlignment::Right => (box_x + avail_w, " text-anchor=\"end\"")
            TextAlignment::Left => (box_x, "")
          }
          if lines.length() <= 1 {
            svg_buf.write_string("  <text x=\"")
            svg_buf.write_string(fmt_num(text_x))
            svg_buf.write_string("\" y=\"")
            svg_buf.write_string(fmt_num(abs_y + font_size * 0.85))
            svg_buf.write_string("\" fill=\"")
            svg_buf.write_string(fg)
            svg_buf.write_string("\" font-family=\"sans-serif\" font-size=\"")
            svg_buf.write_string(fmt_num(font_size))
            svg_buf.write_string("\"")
            svg_buf.write_string(weight_attr)
            svg_buf.write_string(anchor_attr)
            svg_buf.write_string(">")
            svg_buf.write_string(xml_escape(trimmed))
            svg_buf.write_string("</text>\n")
          } else {
            svg_buf.write_string("  <text x=\"")
            svg_buf.write_string(fmt_num(text_x))
            svg_buf.write_string("\" y=\"")
            svg_buf.write_string(fmt_num(abs_y + font_size * 0.85))
            svg_buf.write_string("\" fill=\"")
            svg_buf.write_string(fg)
            svg_buf.write_string("\" font-family=\"sans-serif\" font-size=\"")
            svg_buf.write_string(fmt_num(font_size))
            svg_buf.write_string("\"")
            svg_buf.write_string(weight_attr)
            svg_buf.write_string(anchor_attr)
            svg_buf.write_string(">")
            for idx = 0; idx < lines.length(); idx = idx + 1 {
              svg_buf.write_string("<tspan x=\"")
              svg_buf.write_string(fmt_num(text_x))
              svg_buf.write_string("\" dy=\"")
              svg_buf.write_string(if idx == 0 { "0" } else { fmt_num(line_height) })
              svg_buf.write_string("\">")
              svg_buf.write_string(xml_escape(lines[idx]))
              svg_buf.write_string("</tspan>")
            }
            svg_buf.write_string("</text>\n")
          }
          text_count.val = text_count.val + 1
        }
      }
      None => ()
    }

    let bg_json = match rgba_css(props.background_color, opacity) {
      Some(c) => "\"" + json_escape(c) + "\""
      None => "null"
    }
    let node_json = "{\"tag\":\"" +
      json_escape(node.tag) +
      "\",\"id\":\"" +
      json_escape(dom_id) +
      "\",\"x\":" +
      fmt_num(abs_x) +
      ",\"y\":" +
      fmt_num(abs_y) +
      ",\"width\":" +
      fmt_num(node.width) +
      ",\"height\":" +
      fmt_num(node.height) +
      ",\"background\":" +
      bg_json +
      ",\"text\":\"" +
      json_escape(text_field) +
      "\"}"
    nodes_json.push(node_json)
  }

  let mut elem_idx = 0
  for child in node.children {
    if child.tag != "#text" {
      elem_idx = elem_idx + 1
    }
    emit_svg_node(
      child,
      abs_x,
      abs_y,
      opacity,
      next_parent_id,
      next_box_x,
      next_box_w,
      effective_align,
      effective_weight,
      effective_lh,
      if child.tag != "#text" { elem_idx } else { 0 },
      progress_ratio,
      icon_ctx,
      text_ctx,
      svg_buf,
      nodes_json,
      quad_count,
      text_count,
      hit_count,
    )
  }
}

///|
/// Render an HTML document + external CSS stylesheets through Crater into a
/// standalone SVG and structured layout JSON snapshot for VRT / `mizchi/vlmkit`.
/// Optionally resolves bundled `.svg` `<img>` assets and CSS `url(data:image/svg+xml,...)` icons.
pub fn render_html_to_visual_snapshot(
  html : String,
  external_css : Array[String],
  viewport_width : Double,
  viewport_height : Double,
  svg_assets? : Map[String, String] = {},
) -> VisualSnapshot {
  let size = @values.Size::new(viewport_width, viewport_height)
  let prepared = prepare_external_css(
    external_css,
    viewport_width,
    viewport_height,
  )
  let root = @crater_renderer.render_html_to_paint_tree_with_external_css(
    html, size, prepared,
  )
  let icon_ctx = build_svg_icon_context(html, external_css, svg_assets)
  let text_ctx = build_text_layout_context(prepared, icon_ctx.id_to_classes)
  let svg_buf = StringBuilder()
  svg_buf.write_string("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"")
  svg_buf.write_string(fmt_num(viewport_width))
  svg_buf.write_string("\" height=\"")
  svg_buf.write_string(fmt_num(viewport_height))
  svg_buf.write_string("\" viewBox=\"0 0 ")
  svg_buf.write_string(fmt_num(viewport_width))
  svg_buf.write_string(" ")
  svg_buf.write_string(fmt_num(viewport_height))
  svg_buf.write_string("\">\n")
  let nodes_json : Array[String] = []
  let quad_count = Ref(0)
  let text_count = Ref(0)
  let hit_count = Ref(0)
  let progress_ratio = extract_progress_ratio(html)
  emit_svg_node(
    root,
    0.0,
    0.0,
    1.0,
    "",
    0.0,
    viewport_width,
    TextAlignment::Left,
    400,
    1.24,
    1,
    progress_ratio,
    icon_ctx,
    text_ctx,
    svg_buf,
    nodes_json,
    quad_count,
    text_count,
    hit_count,
  )
  svg_buf.write_string("</svg>\n")

  let jbuf = StringBuilder()
  jbuf.write_string("{\"viewport\":{\"width\":")
  jbuf.write_string(fmt_num(viewport_width))
  jbuf.write_string(",\"height\":")
  jbuf.write_string(fmt_num(viewport_height))
  jbuf.write_string("},\"quads\":")
  jbuf.write_string(quad_count.val.to_string())
  jbuf.write_string(",\"texts\":")
  jbuf.write_string(text_count.val.to_string())
  jbuf.write_string(",\"hits\":")
  jbuf.write_string(hit_count.val.to_string())
  jbuf.write_string(",\"nodes\":[")
  for i = 0; i < nodes_json.length(); i = i + 1 {
    if i > 0 {
      jbuf.write_string(",")
    }
    jbuf.write_string(nodes_json[i])
  }
  jbuf.write_string("]}\n")
  {
    svg: svg_buf.to_string(),
    layout_json: jbuf.to_string(),
    quad_count: quad_count.val,
    text_count: text_count.val,
    hit_count: hit_count.val,
  }
}
