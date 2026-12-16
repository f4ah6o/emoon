///|
/// A single decoded SVG vector primitive extracted from an `<img>` SVG file
/// or CSS `url(data:image/svg+xml,...)` icon.
pub enum SvgPrimitive {
  Path(
    d~ : String,
    fill~ : String,
    stroke~ : String,
    stroke_width~ : String,
    stroke_linecap~ : String,
    stroke_linejoin~ : String
  )
  Circle(
    cx~ : Double,
    cy~ : Double,
    r~ : Double,
    fill~ : String,
    stroke~ : String,
    stroke_width~ : String
  )
  Rect(
    x~ : Double,
    y~ : Double,
    w~ : Double,
    h~ : Double,
    rx~ : Double,
    fill~ : String,
    stroke~ : String,
    stroke_width~ : String
  )
  Line(
    x1~ : Double,
    y1~ : Double,
    x2~ : Double,
    y2~ : Double,
    stroke~ : String,
    stroke_width~ : String
  )
  Polyline(
    points~ : String,
    fill~ : String,
    stroke~ : String,
    stroke_width~ : String
  )
  Polygon(
    points~ : String,
    fill~ : String,
    stroke~ : String,
    stroke_width~ : String
  )
}

///|
/// Parsed SVG icon geometry and viewBox metadata.
pub struct SvgIcon {
  view_x : Double
  view_y : Double
  view_w : Double
  view_h : Double
  elements : Array[SvgPrimitive]
}

///|
/// Resolved SVG icon lookup tables extracted from HTML `<img>` tags,
/// bundled `.svg` assets, and CSS `url(data:image/svg+xml,...)` declarations.
pub struct SvgIconContext {
  by_parent_id : Map[String, String]
  ordered_srcs : Array[String]
  id_to_classes : Map[String, Array[String]]
  assets : Map[String, String]
  css_icons : Map[String, SvgIcon]
  invert_img : Bool
  img_cursor : Ref[Int]
}

///|
fn hex_val(ch : Char) -> Int {
  if ch >= '0' && ch <= '9' {
    ch.to_int() - '0'.to_int()
  } else if ch >= 'a' && ch <= 'f' {
    ch.to_int() - 'a'.to_int() + 10
  } else if ch >= 'A' && ch <= 'F' {
    ch.to_int() - 'A'.to_int() + 10
  } else {
    -1
  }
}

///|
fn b64_val(ch : Char) -> Int {
  if ch >= 'A' && ch <= 'Z' {
    ch.to_int() - 'A'.to_int()
  } else if ch >= 'a' && ch <= 'z' {
    ch.to_int() - 'a'.to_int() + 26
  } else if ch >= '0' && ch <= '9' {
    ch.to_int() - '0'.to_int() + 52
  } else if ch == '+' || ch == '-' {
    62
  } else if ch == '/' || ch == '_' {
    63
  } else {
    -1
  }
}

///|
fn bytes_to_utf8_string(bytes : Array[Int]) -> String {
  let buf = StringBuilder()
  let n = bytes.length()
  let mut i = 0
  while i < n {
    let b0 = bytes[i]
    if b0 < 0x80 {
      buf.write_char(Int::unsafe_to_char(b0))
      i = i + 1
    } else if (b0 & 0xE0) == 0xC0 && i + 1 < n {
      let b1 = bytes[i + 1]
      let cp = ((b0 & 0x1F) << 6) | (b1 & 0x3F)
      buf.write_char(Int::unsafe_to_char(cp))
      i = i + 2
    } else if (b0 & 0xF0) == 0xE0 && i + 2 < n {
      let b1 = bytes[i + 1]
      let b2 = bytes[i + 2]
      let cp = ((b0 & 0x0F) << 12) | ((b1 & 0x3F) << 6) | (b2 & 0x3F)
      buf.write_char(Int::unsafe_to_char(cp))
      i = i + 3
    } else if (b0 & 0xF8) == 0xF0 && i + 3 < n {
      let b1 = bytes[i + 1]
      let b2 = bytes[i + 2]
      let b3 = bytes[i + 3]
      let cp = ((b0 & 0x07) << 18) |
        ((b1 & 0x3F) << 12) |
        ((b2 & 0x3F) << 6) |
        (b3 & 0x3F)
      buf.write_char(Int::unsafe_to_char(cp))
      i = i + 4
    } else {
      i = i + 1
    }
  }
  buf.to_string()
}

///|
fn percent_decode(s : String) -> String {
  let chars = s.to_array()
  let n = chars.length()
  let bytes : Array[Int] = []
  let mut i = 0
  while i < n {
    let ch = chars[i]
    if ch == '%' && i + 2 < n {
      let hi = hex_val(chars[i + 1])
      let lo = hex_val(chars[i + 2])
      if hi >= 0 && lo >= 0 {
        bytes.push((hi << 4) | lo)
        i = i + 3
        continue
      }
    }
    let cp = ch.to_int()
    if cp < 0x80 {
      bytes.push(cp)
    } else if cp < 0x800 {
      bytes.push(0xC0 | (cp >> 6))
      bytes.push(0x80 | (cp & 0x3F))
    } else {
      bytes.push(0xE0 | (cp >> 12))
      bytes.push(0x80 | ((cp >> 6) & 0x3F))
      bytes.push(0x80 | (cp & 0x3F))
    }
    i = i + 1
  }
  bytes_to_utf8_string(bytes)
}

///|
fn base64_decode(s : String) -> String {
  let vals : Array[Int] = []
  for ch in s {
    let v = b64_val(ch)
    if v >= 0 {
      vals.push(v)
    }
  }
  let bytes : Array[Int] = []
  let n = vals.length()
  let mut i = 0
  while i + 1 < n {
    let v0 = vals[i]
    let v1 = vals[i + 1]
    bytes.push((v0 << 2) | (v1 >> 4))
    if i + 2 < n {
      let v2 = vals[i + 2]
      bytes.push(((v1 & 0x0F) << 4) | (v2 >> 2))
      if i + 3 < n {
        let v3 = vals[i + 3]
        bytes.push(((v2 & 0x03) << 6) | v3)
      }
    }
    i = i + 4
  }
  bytes_to_utf8_string(bytes)
}

///|
/// Decode a `data:image/svg+xml,...` or `data:image/svg+xml;base64,...` URI into raw SVG XML.
pub fn decode_svg_data_uri(uri : String) -> String? {
  let trimmed = uri.trim().to_owned()
  let lower = trimmed.to_lower()
  if !lower.has_prefix("data:image/svg+xml") {
    return None
  }
  match trimmed.find(",") {
    Some(comma) => {
      let header = lower[:comma].to_owned()
      let payload = trimmed[comma + 1:].to_owned()
      if header.contains(";base64") {
        Some(base64_decode(payload))
      } else {
        Some(percent_decode(payload))
      }
    }
    None => None
  }
}

///|
fn parse_double_simple(s : String, fallback : Double) -> Double {
  let trimmed = s.trim().to_owned()
  if trimmed == "" {
    return fallback
  }
  let chars = trimmed.to_array()
  let n = chars.length()
  let mut i = 0
  let mut sign = 1.0
  if i < n && chars[i] == '-' {
    sign = -1.0
    i = i + 1
  } else if i < n && chars[i] == '+' {
    i = i + 1
  }
  let mut int_part = 0.0
  let mut any = false
  while i < n && chars[i] >= '0' && chars[i] <= '9' {
    int_part = int_part * 10.0 + (chars[i].to_int() - '0'.to_int()).to_double()
    any = true
    i = i + 1
  }
  let mut frac_part = 0.0
  let mut frac_scale = 0.1
  if i < n && chars[i] == '.' {
    i = i + 1
    while i < n && chars[i] >= '0' && chars[i] <= '9' {
      frac_part = frac_part +
        (chars[i].to_int() - '0'.to_int()).to_double() * frac_scale
      frac_scale = frac_scale * 0.1
      any = true
      i = i + 1
    }
  }
  if any {
    sign * (int_part + frac_part)
  } else {
    fallback
  }
}

///|
fn extract_xml_attr(tag_body : String, attr_name : String) -> String {
  let chars = tag_body.to_array()
  let n = chars.length()
  let target = attr_name.to_lower()
  let mut i = 0
  while i < n {
    while i < n &&
          (
            chars[i] == ' ' ||
            chars[i] == '\t' ||
            chars[i] == '\n' ||
            chars[i] == '\r' ||
            chars[i] == '/'
          ) {
      i = i + 1
    }
    if i >= n {
      break
    }
    let name_start = i
    while i < n &&
          chars[i] != '=' &&
          chars[i] != ' ' &&
          chars[i] != '\t' &&
          chars[i] != '\n' &&
          chars[i] != '\r' &&
          chars[i] != '/' &&
          chars[i] != '>' {
      i = i + 1
    }
    let name = tag_body[name_start:i].to_owned().to_lower()
    while i < n && (chars[i] == ' ' || chars[i] == '\t' || chars[i] == '\n' || chars[i] == '\r') {
      i = i + 1
    }
    if i < n && chars[i] == '=' {
      i = i + 1
      while i < n && (chars[i] == ' ' || chars[i] == '\t' || chars[i] == '\n' || chars[i] == '\r') {
        i = i + 1
      }
      if i < n && (chars[i] == '"' || chars[i] == '\'') {
        let quote = chars[i]
        i = i + 1
        let val_start = i
        while i < n && chars[i] != quote {
          i = i + 1
        }
        let val = tag_body[val_start:i].to_owned()
        if i < n {
          i = i + 1
        }
        if name == target {
          return val
        }
      } else {
        let val_start = i
        while i < n &&
              chars[i] != ' ' &&
              chars[i] != '\t' &&
              chars[i] != '\n' &&
              chars[i] != '\r' &&
              chars[i] != '>' {
          i = i + 1
        }
        let val = tag_body[val_start:i].to_owned()
        if name == target {
          return val
        }
      }
    }
  }
  ""
}

///|
fn extract_style_prop(style_val : String, prop_name : String) -> String {
  if style_val == "" {
    return ""
  }
  let target = prop_name.to_lower()
  for decl_view in style_val.split(";") {
    let decl = decl_view.to_owned().trim().to_owned()
    match decl.find(":") {
      Some(colon) => {
        let k = decl[:colon].to_owned().trim().to_owned().to_lower()
        if k == target {
          return decl[colon + 1:].to_owned().trim().to_owned()
        }
      }
      None => ()
    }
  }
  ""
}

///|
fn attr_or_style(tag_body : String, attr_name : String) -> String {
  let direct = extract_xml_attr(tag_body, attr_name)
  if direct != "" {
    direct
  } else {
    extract_style_prop(extract_xml_attr(tag_body, "style"), attr_name)
  }
}

///|
fn strip_between(s : String, open_tok : String, close_tok : String) -> String {
  let mut cur = s
  let mut guard_count = 0
  while guard_count < 32 {
    guard_count = guard_count + 1
    match cur.find(open_tok) {
      Some(start) => {
        let after = cur[start + open_tok.length():].to_owned()
        match after.find(close_tok) {
          Some(rel_end) => {
            let tail = after[rel_end + close_tok.length():].to_owned()
            cur = cur[:start].to_owned() + tail
          }
          None => break
        }
      }
      None => break
    }
  }
  cur
}

///|
fn parse_viewbox(vb : String) -> (Double, Double, Double, Double)? {
  if vb == "" {
    return None
  }
  let nums : Array[Double] = []
  let chars = vb.to_array()
  let n = chars.length()
  let mut i = 0
  while i < n {
    while i < n &&
          (chars[i] == ' ' || chars[i] == ',' || chars[i] == '\t' || chars[i] == '\n') {
      i = i + 1
    }
    if i >= n {
      break
    }
    let start = i
    while i < n &&
          chars[i] != ' ' &&
          chars[i] != ',' &&
          chars[i] != '\t' &&
          chars[i] != '\n' {
      i = i + 1
    }
    let tok = vb[start:i].to_owned()
    nums.push(parse_double_simple(tok, 0.0))
  }
  if nums.length() >= 4 && nums[2] > 0.0 && nums[3] > 0.0 {
    Some((nums[0], nums[1], nums[2], nums[3]))
  } else {
    None
  }
}

///|
/// Parse raw SVG XML into a lightweight `SvgIcon` with viewBox and vector primitives.
pub fn parse_svg_icon(svg_xml : String) -> SvgIcon? {
  let cleaned0 = strip_between(svg_xml, "<!--", "-->")
  let cleaned1 = strip_between(cleaned0, "<foreignObject", "</foreignObject>")
  let cleaned = strip_between(cleaned1, "<i:aipgf", "</i:aipgf>")

  let mut view_x = 0.0
  let mut view_y = 0.0
  let mut view_w = 24.0
  let mut view_h = 24.0
  let elements : Array[SvgPrimitive] = []

  let chars = cleaned.to_array()
  let n = chars.length()
  let mut i = 0
  while i < n {
    if chars[i] != '<' {
      i = i + 1
      continue
    }
    if i + 1 < n && (chars[i + 1] == '/' || chars[i + 1] == '!' || chars[i + 1] == '?') {
      while i < n && chars[i] != '>' {
        i = i + 1
      }
      i = i + 1
      continue
    }
    let tag_start = i + 1
    let mut j = tag_start
    while j < n &&
          chars[j] != ' ' &&
          chars[j] != '\t' &&
          chars[j] != '\n' &&
          chars[j] != '\r' &&
          chars[j] != '/' &&
          chars[j] != '>' {
      j = j + 1
    }
    let tag_name = cleaned[tag_start:j].to_owned().to_lower()
    let mut k = j
    let mut in_quote = false
    let mut quote_ch = '"'
    while k < n {
      let c = chars[k]
      if in_quote {
        if c == quote_ch {
          in_quote = false
        }
      } else if c == '"' || c == '\'' {
        in_quote = true
        quote_ch = c
      } else if c == '>' {
        break
      }
      k = k + 1
    }
    let body = cleaned[j:k].to_owned()
    i = k + 1

    match tag_name {
      "svg" =>
        match parse_viewbox(extract_xml_attr(body, "viewBox")) {
          Some((vx, vy, vw, vh)) => {
            view_x = vx
            view_y = vy
            view_w = vw
            view_h = vh
          }
          None => {
            let w = parse_double_simple(extract_xml_attr(body, "width"), 0.0)
            let h = parse_double_simple(extract_xml_attr(body, "height"), 0.0)
            if w > 0.0 && h > 0.0 {
              view_w = w
              view_h = h
            }
          }
        }
      "path" => {
        let d = extract_xml_attr(body, "d")
        if d != "" {
          elements.push(
            Path(
              d~,
              fill=attr_or_style(body, "fill"),
              stroke=attr_or_style(body, "stroke"),
              stroke_width=attr_or_style(body, "stroke-width"),
              stroke_linecap=attr_or_style(body, "stroke-linecap"),
              stroke_linejoin=attr_or_style(body, "stroke-linejoin"),
            ),
          )
        }
      }
      "circle" => {
        let r = parse_double_simple(extract_xml_attr(body, "r"), 0.0)
        if r > 0.0 {
          elements.push(
            Circle(
              cx=parse_double_simple(extract_xml_attr(body, "cx"), 0.0),
              cy=parse_double_simple(extract_xml_attr(body, "cy"), 0.0),
              r~,
              fill=attr_or_style(body, "fill"),
              stroke=attr_or_style(body, "stroke"),
              stroke_width=attr_or_style(body, "stroke-width"),
            ),
          )
        }
      }
      "rect" => {
        let w = parse_double_simple(extract_xml_attr(body, "width"), 0.0)
        let h = parse_double_simple(extract_xml_attr(body, "height"), 0.0)
        if w > 0.0 && h > 0.0 {
          elements.push(
            Rect(
              x=parse_double_simple(extract_xml_attr(body, "x"), 0.0),
              y=parse_double_simple(extract_xml_attr(body, "y"), 0.0),
              w~,
              h~,
              rx=parse_double_simple(extract_xml_attr(body, "rx"), 0.0),
              fill=attr_or_style(body, "fill"),
              stroke=attr_or_style(body, "stroke"),
              stroke_width=attr_or_style(body, "stroke-width"),
            ),
          )
        }
      }
      "line" =>
        elements.push(
          Line(
            x1=parse_double_simple(extract_xml_attr(body, "x1"), 0.0),
            y1=parse_double_simple(extract_xml_attr(body, "y1"), 0.0),
            x2=parse_double_simple(extract_xml_attr(body, "x2"), 0.0),
            y2=parse_double_simple(extract_xml_attr(body, "y2"), 0.0),
            stroke=attr_or_style(body, "stroke"),
            stroke_width=attr_or_style(body, "stroke-width"),
          ),
        )
      "polyline" => {
        let pts = extract_xml_attr(body, "points")
        if pts != "" {
          elements.push(
            Polyline(
              points=pts,
              fill=attr_or_style(body, "fill"),
              stroke=attr_or_style(body, "stroke"),
              stroke_width=attr_or_style(body, "stroke-width"),
            ),
          )
        }
      }
      "polygon" => {
        let pts = extract_xml_attr(body, "points")
        if pts != "" {
          elements.push(
            Polygon(
              points=pts,
              fill=attr_or_style(body, "fill"),
              stroke=attr_or_style(body, "stroke"),
              stroke_width=attr_or_style(body, "stroke-width"),
            ),
          )
        }
      }
      _ => ()
    }
  }

  if elements.is_empty() {
    None
  } else {
    Some({ view_x, view_y, view_w, view_h, elements })
  }
}

///|
fn normalize_asset_path(src : String) -> String {
  let mut s = src.trim().to_owned()
  if s.has_prefix("./") {
    s = s[2:].to_owned()
  }
  if s.has_prefix("/") {
    s = s[1:].to_owned()
  }
  s
}

///|
/// Extract `<img src="...">` mappings from HTML (both by nearest ancestor `id`
/// and in visible document order).
fn extract_html_img_srcs(
  html : String,
) -> (Map[String, String], Array[String], Map[String, Array[String]]) {
  let by_parent_id : Map[String, String] = Map([])
  let ordered : Array[String] = []
  let id_to_classes : Map[String, Array[String]] = Map([])
  let id_stack : Array[String] = []
  let chars = html.to_array()
  let n = chars.length()
  let mut i = 0
  while i < n {
    if chars[i] != '<' {
      i = i + 1
      continue
    }
    if i + 1 < n && chars[i + 1] == '/' {
      let close_start = i + 2
      while i < n && chars[i] != '>' {
        i = i + 1
      }
      let close_name = html[close_start:i].to_owned().trim().to_owned().to_lower()
      i = i + 1
      if close_name != "img" &&
         close_name != "br" &&
         close_name != "hr" &&
         close_name != "meta" &&
         close_name != "link" &&
         close_name != "input" &&
         !id_stack.is_empty() {
        let _ = id_stack.pop()
      }
      continue
    }
    if i + 1 < n && (chars[i + 1] == '!' || chars[i + 1] == '?') {
      while i < n && chars[i] != '>' {
        i = i + 1
      }
      i = i + 1
      continue
    }
    let tag_start = i + 1
    let mut j = tag_start
    while j < n &&
          chars[j] != ' ' &&
          chars[j] != '\t' &&
          chars[j] != '\n' &&
          chars[j] != '\r' &&
          chars[j] != '/' &&
          chars[j] != '>' {
      j = j + 1
    }
    let tag_name = html[tag_start:j].to_owned().to_lower()
    let mut k = j
    let mut in_quote = false
    let mut quote_ch = '"'
    while k < n {
      let c = chars[k]
      if in_quote {
        if c == quote_ch {
          in_quote = false
        }
      } else if c == '"' || c == '\'' {
        in_quote = true
        quote_ch = c
      } else if c == '>' {
        break
      }
      k = k + 1
    }
    let body = html[j:k].to_owned()
    let self_closing = k > 0 && chars[k - 1] == '/'
    i = k + 1

    let elem_id = extract_xml_attr(body, "id")
    let elem_cls = extract_xml_attr(body, "class")
    if elem_id != "" && elem_cls != "" {
      let cls_arr : Array[String] = []
      for tok_view in elem_cls.split(" ") {
        let tok = tok_view.to_owned().trim().to_owned()
        if tok != "" {
          cls_arr.push(tok)
        }
      }
      if !cls_arr.is_empty() {
        id_to_classes.set(elem_id, cls_arr)
      }
    }
    if tag_name == "img" {
      let src = extract_xml_attr(body, "src")
      if src != "" {
        let img_id = extract_xml_attr(body, "id")
        if img_id != "" {
          by_parent_id.set(img_id, src)
        }
        let mut p = id_stack.length() - 1
        while p >= 0 {
          if id_stack[p] != "" {
            if !by_parent_id.contains(id_stack[p]) {
              by_parent_id.set(id_stack[p], src)
            }
            break
          }
          p = p - 1
        }
        ordered.push(src)
      }
    } else if !self_closing &&
              tag_name != "br" &&
              tag_name != "hr" &&
              tag_name != "meta" &&
              tag_name != "link" &&
              tag_name != "input" {
      id_stack.push(extract_xml_attr(body, "id"))
    }
  }
  (by_parent_id, ordered, id_to_classes)
}

///|
/// Extract CSS rules containing `url(data:image/svg+xml...)` and map their
/// leaf selector token (`.class` or `#id`) to the decoded `SvgIcon`.
pub fn extract_css_svg_icons(
  external_css : Array[String],
) -> Map[String, SvgIcon] {
  let out : Map[String, SvgIcon] = Map([])
  for css in external_css {
    let chars = css.to_array()
    let n = chars.length()
    let mut i = 0
    while i < n {
      let sel_start = i
      while i < n && chars[i] != '{' {
        i = i + 1
      }
      if i >= n {
        break
      }
      let selector_raw = css[sel_start:i].to_owned().trim().to_owned()
      i = i + 1
      let body_start = i
      let mut depth = 1
      while i < n && depth > 0 {
        if chars[i] == '{' {
          depth = depth + 1
        } else if chars[i] == '}' {
          depth = depth - 1
        }
        i = i + 1
      }
      let body = css[body_start:i - 1].to_owned()
      let lower_body = body.to_lower()
      match lower_body.find("data:image/svg+xml") {
        Some(pos) => {
          let rest = body[pos:].to_owned()
          let rest_chars = rest.to_array()
          let mut end = 0
          while end < rest_chars.length() &&
                rest_chars[end] != ')' &&
                rest_chars[end] != '"' &&
                rest_chars[end] != '\'' {
            end = end + 1
          }
          let uri = rest[:end].to_owned()
          match decode_svg_data_uri(uri) {
            Some(svg_xml) =>
              match parse_svg_icon(svg_xml) {
                Some(icon) =>
                  for part_view in selector_raw.split(",") {
                    let part = part_view.to_owned().trim().to_owned()
                    let mut leaf = part
                    for tok_view in part.split(" ") {
                      let tok = tok_view.to_owned().trim().to_owned()
                      if tok != "" && tok != ">" && tok != "+" && tok != "~" {
                        leaf = tok
                      }
                    }
                    match leaf.find(":") {
                      Some(colon) => leaf = leaf[:colon].to_owned()
                      None => ()
                    }
                    if leaf != "" {
                      out.set(leaf, icon)
                    }
                  }
                None => ()
              }
            None => ()
          }
        }
        None => ()
      }
    }
  }
  out
}

///|
fn css_has_img_invert(external_css : Array[String]) -> Bool {
  for css in external_css {
    let lower = css.to_lower()
    if lower.contains("invert(100%)") || lower.contains("invert(1)") {
      return true
    }
  }
  false
}

///|
/// Build an `SvgIconContext` for a single render pass.
pub fn build_svg_icon_context(
  html : String,
  external_css : Array[String],
  svg_assets : Map[String, String],
) -> SvgIconContext {
  let (by_parent_id, ordered_srcs, id_to_classes) = extract_html_img_srcs(html)
  let norm_assets : Map[String, String] = Map([])
  svg_assets.each(fn(k, v) { norm_assets.set(normalize_asset_path(k), v) })
  {
    by_parent_id,
    ordered_srcs,
    id_to_classes,
    assets: norm_assets,
    css_icons: extract_css_svg_icons(external_css),
    invert_img: css_has_img_invert(external_css),
    img_cursor: Ref(0),
  }
}

///|
fn resolve_svg_from_src(
  ctx : SvgIconContext,
  src : String,
) -> SvgIcon? {
  if src.to_lower().has_prefix("data:image/svg+xml") {
    match decode_svg_data_uri(src) {
      Some(xml) => return parse_svg_icon(xml)
      None => return None
    }
  }
  let norm = normalize_asset_path(src)
  match ctx.assets.get(norm) {
    Some(xml) => parse_svg_icon(xml)
    None => None
  }
}

///|
/// Resolve the decoded `SvgIcon` for an `<img>` paint node.
pub fn SvgIconContext::resolve_img_icon(
  self : SvgIconContext,
  dom_id : String,
  parent_dom_id : String,
) -> SvgIcon? {
  if dom_id != "" {
    match self.by_parent_id.get(dom_id) {
      Some(src) => {
        self.img_cursor.val = self.img_cursor.val + 1
        return resolve_svg_from_src(self, src)
      }
      None => ()
    }
  }
  if parent_dom_id != "" {
    match self.by_parent_id.get(parent_dom_id) {
      Some(src) => {
        self.img_cursor.val = self.img_cursor.val + 1
        return resolve_svg_from_src(self, src)
      }
      None => ()
    }
  }
  let idx = self.img_cursor.val
  self.img_cursor.val = idx + 1
  if idx >= 0 && idx < self.ordered_srcs.length() {
    resolve_svg_from_src(self, self.ordered_srcs[idx])
  } else {
    None
  }
}

///|
/// Resolve a CSS `url(data:image/svg+xml,...)` icon for a PaintNode by matching
/// its Crater `node.id` (`"tag#id.class1.class2"`).
pub fn SvgIconContext::resolve_css_icon(
  self : SvgIconContext,
  raw_node_id : String,
) -> SvgIcon? {
  if self.css_icons.is_empty() || raw_node_id == "" || raw_node_id.has_prefix("#") {
    return None
  }
  let dom_id = extract_dom_id(raw_node_id)
  if dom_id != "" {
    match self.css_icons.get("#" + dom_id) {
      Some(icon) => return Some(icon)
      None => ()
    }
    match self.id_to_classes.get(dom_id) {
      Some(classes) =>
        for cls in classes {
          match self.css_icons.get("." + cls) {
            Some(icon) => return Some(icon)
            None => ()
          }
        }
      None => ()
    }
  }
  let parts = raw_node_id.split(".").to_array()
  for i = 1; i < parts.length(); i = i + 1 {
    let cls = parts[i].to_owned()
    if cls != "" {
      match self.css_icons.get("." + cls) {
        Some(icon) => return Some(icon)
        None => ()
      }
      let tag_prefix = parts[0].to_owned()
      match self.css_icons.get(tag_prefix + "." + cls) {
        Some(icon) => return Some(icon)
        None => ()
      }
    }
  }
  None
}

///|
fn resolve_paint_color(
  raw : String,
  default_color : String,
  is_fill : Bool,
  has_stroke : Bool,
) -> String {
  let trimmed = raw.trim().to_owned()
  let lower = trimmed.to_lower()
  if lower == "none" || lower == "transparent" {
    return "none"
  }
  if lower == "currentcolor" {
    return default_color
  }
  if trimmed == "" {
    if is_fill {
      if has_stroke {
        return "none"
      } else {
        return default_color
      }
    } else {
      return "none"
    }
  }
  if (lower == "#000" || lower == "#000000" || lower == "black") &&
    default_color == "rgba(255,255,255,0.92)" {
    return default_color
  }
  trimmed
}

///|
/// Emit a decoded `SvgIcon` as a scaled `<g transform="...">` vector group
/// inside the target bounding box `(x, y, width, height)`.
pub fn emit_svg_icon_markup(
  svg_buf : StringBuilder,
  icon : SvgIcon,
  x : Double,
  y : Double,
  width : Double,
  height : Double,
  default_color : String,
  opacity : Double,
) -> Int {
  if icon.view_w <= 0.0 || icon.view_h <= 0.0 || width <= 0.0 || height <= 0.0 {
    return 0
  }
  let sx = width / icon.view_w
  let sy = height / icon.view_h
  let scale = if sx < sy { sx } else { sy }
  let draw_w = icon.view_w * scale
  let draw_h = icon.view_h * scale
  let ox = x + (width - draw_w) / 2.0 - icon.view_x * scale
  let oy = y + (height - draw_h) / 2.0 - icon.view_y * scale

  svg_buf.write_string("  <g transform=\"translate(")
  svg_buf.write_string(fmt_num(ox))
  svg_buf.write_string(",")
  svg_buf.write_string(fmt_num(oy))
  svg_buf.write_string(") scale(")
  svg_buf.write_string(fmt_num(scale))
  svg_buf.write_string(")\"")
  if opacity < 0.999 {
    svg_buf.write_string(" opacity=\"")
    svg_buf.write_string(fmt_num(opacity))
    svg_buf.write_string("\"")
  }
  svg_buf.write_string(">\n")

  let mut emitted = 0
  for prim in icon.elements {
    match prim {
      Path(d~, fill~, stroke~, stroke_width~, stroke_linecap~, stroke_linejoin~) => {
        let has_stroke = stroke != "" && stroke.to_lower() != "none"
        let resolved_fill = resolve_paint_color(
          fill, default_color, true, has_stroke,
        )
        let resolved_stroke = resolve_paint_color(
          stroke, default_color, false, has_stroke,
        )
        svg_buf.write_string("    <path d=\"")
        svg_buf.write_string(xml_escape(d))
        svg_buf.write_string("\" fill=\"")
        svg_buf.write_string(xml_escape(resolved_fill))
        svg_buf.write_string("\"")
        if resolved_stroke != "none" {
          svg_buf.write_string(" stroke=\"")
          svg_buf.write_string(xml_escape(resolved_stroke))
          svg_buf.write_string("\"")
          if stroke_width != "" {
            svg_buf.write_string(" stroke-width=\"")
            svg_buf.write_string(xml_escape(stroke_width))
            svg_buf.write_string("\"")
          }
          if stroke_linecap != "" {
            svg_buf.write_string(" stroke-linecap=\"")
            svg_buf.write_string(xml_escape(stroke_linecap))
            svg_buf.write_string("\"")
          }
          if stroke_linejoin != "" {
            svg_buf.write_string(" stroke-linejoin=\"")
            svg_buf.write_string(xml_escape(stroke_linejoin))
            svg_buf.write_string("\"")
          }
        }
        svg_buf.write_string(" />\n")
        emitted = emitted + 1
      }
      Circle(cx~, cy~, r~, fill~, stroke~, stroke_width~) => {
        let has_stroke = stroke != "" && stroke.to_lower() != "none"
        let resolved_fill = resolve_paint_color(
          fill, default_color, true, has_stroke,
        )
        let resolved_stroke = resolve_paint_color(
          stroke, default_color, false, has_stroke,
        )
        svg_buf.write_string("    <circle cx=\"")
        svg_buf.write_string(fmt_num(cx))
        svg_buf.write_string("\" cy=\"")
        svg_buf.write_string(fmt_num(cy))
        svg_buf.write_string("\" r=\"")
        svg_buf.write_string(fmt_num(r))
        svg_buf.write_string("\" fill=\"")
        svg_buf.write_string(xml_escape(resolved_fill))
        svg_buf.write_string("\"")
        if resolved_stroke != "none" {
          svg_buf.write_string(" stroke=\"")
          svg_buf.write_string(xml_escape(resolved_stroke))
          svg_buf.write_string("\"")
          if stroke_width != "" {
            svg_buf.write_string(" stroke-width=\"")
            svg_buf.write_string(xml_escape(stroke_width))
            svg_buf.write_string("\"")
          }
        }
        svg_buf.write_string(" />\n")
        emitted = emitted + 1
      }
      Rect(x=rx0, y=ry0, w=rw, h=rh, rx=rad, fill~, stroke~, stroke_width~) => {
        let has_stroke = stroke != "" && stroke.to_lower() != "none"
        let resolved_fill = resolve_paint_color(
          fill, default_color, true, has_stroke,
        )
        let resolved_stroke = resolve_paint_color(
          stroke, default_color, false, has_stroke,
        )
        svg_buf.write_string("    <rect x=\"")
        svg_buf.write_string(fmt_num(rx0))
        svg_buf.write_string("\" y=\"")
        svg_buf.write_string(fmt_num(ry0))
        svg_buf.write_string("\" width=\"")
        svg_buf.write_string(fmt_num(rw))
        svg_buf.write_string("\" height=\"")
        svg_buf.write_string(fmt_num(rh))
        svg_buf.write_string("\"")
        if rad > 0.0 {
          svg_buf.write_string(" rx=\"")
          svg_buf.write_string(fmt_num(rad))
          svg_buf.write_string("\"")
        }
        svg_buf.write_string(" fill=\"")
        svg_buf.write_string(xml_escape(resolved_fill))
        svg_buf.write_string("\"")
        if resolved_stroke != "none" {
          svg_buf.write_string(" stroke=\"")
          svg_buf.write_string(xml_escape(resolved_stroke))
          svg_buf.write_string("\"")
          if stroke_width != "" {
            svg_buf.write_string(" stroke-width=\"")
            svg_buf.write_string(xml_escape(stroke_width))
            svg_buf.write_string("\"")
          }
        }
        svg_buf.write_string(" />\n")
        emitted = emitted + 1
      }
      Line(x1~, y1~, x2~, y2~, stroke~, stroke_width~) => {
        let resolved_stroke = resolve_paint_color(
          if stroke == "" { "currentColor" } else { stroke },
          default_color,
          false,
          true,
        )
        svg_buf.write_string("    <line x1=\"")
        svg_buf.write_string(fmt_num(x1))
        svg_buf.write_string("\" y1=\"")
        svg_buf.write_string(fmt_num(y1))
        svg_buf.write_string("\" x2=\"")
        svg_buf.write_string(fmt_num(x2))
        svg_buf.write_string("\" y2=\"")
        svg_buf.write_string(fmt_num(y2))
        svg_buf.write_string("\" stroke=\"")
        svg_buf.write_string(xml_escape(resolved_stroke))
        svg_buf.write_string("\"")
        if stroke_width != "" {
          svg_buf.write_string(" stroke-width=\"")
          svg_buf.write_string(xml_escape(stroke_width))
          svg_buf.write_string("\"")
        }
        svg_buf.write_string(" />\n")
        emitted = emitted + 1
      }
      Polyline(points~, fill~, stroke~, stroke_width~) => {
        let has_stroke = stroke != "" && stroke.to_lower() != "none"
        let resolved_fill = resolve_paint_color(
          fill, default_color, true, has_stroke,
        )
        let resolved_stroke = resolve_paint_color(
          if stroke == "" { "currentColor" } else { stroke },
          default_color,
          false,
          true,
        )
        svg_buf.write_string("    <polyline points=\"")
        svg_buf.write_string(xml_escape(points))
        svg_buf.write_string("\" fill=\"")
        svg_buf.write_string(xml_escape(resolved_fill))
        svg_buf.write_string("\" stroke=\"")
        svg_buf.write_string(xml_escape(resolved_stroke))
        svg_buf.write_string("\"")
        if stroke_width != "" {
          svg_buf.write_string(" stroke-width=\"")
          svg_buf.write_string(xml_escape(stroke_width))
          svg_buf.write_string("\"")
        }
        svg_buf.write_string(" />\n")
        emitted = emitted + 1
      }
      Polygon(points~, fill~, stroke~, stroke_width~) => {
        let has_stroke = stroke != "" && stroke.to_lower() != "none"
        let resolved_fill = resolve_paint_color(
          fill, default_color, true, has_stroke,
        )
        let resolved_stroke = resolve_paint_color(
          stroke, default_color, false, has_stroke,
        )
        svg_buf.write_string("    <polygon points=\"")
        svg_buf.write_string(xml_escape(points))
        svg_buf.write_string("\" fill=\"")
        svg_buf.write_string(xml_escape(resolved_fill))
        svg_buf.write_string("\"")
        if resolved_stroke != "none" {
          svg_buf.write_string(" stroke=\"")
          svg_buf.write_string(xml_escape(resolved_stroke))
          svg_buf.write_string("\"")
          if stroke_width != "" {
            svg_buf.write_string(" stroke-width=\"")
            svg_buf.write_string(xml_escape(stroke_width))
            svg_buf.write_string("\"")
          }
        }
        svg_buf.write_string(" />\n")
        emitted = emitted + 1
      }
    }
  }
  svg_buf.write_string("  </g>\n")
  emitted
}
