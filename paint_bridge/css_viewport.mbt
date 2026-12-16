///|
/// Extract a `<progress value="..." max="...">` fill ratio in `[0.0, 1.0]`
/// from the serialized HTML document, defaulting to `0.0` when absent.
fn extract_progress_ratio(html : String) -> Double {
  match html.find("<progress") {
    Some(start) => {
      let rest = html[start:].to_owned()
      let tag = match rest.find(">") {
        Some(end) => rest[:end].to_owned()
        None => rest
      }
      let val = parse_attr_double(tag, "value")
      let max = parse_attr_double(tag, "max")
      match (val, max) {
        (Some(v), Some(m)) =>
          if m > 0.0 {
            let r = v / m
            if r < 0.0 {
              0.0
            } else if r > 1.0 {
              1.0
            } else {
              r
            }
          } else {
            0.0
          }
        (Some(v), None) =>
          if v < 0.0 {
            0.0
          } else if v > 1.0 {
            1.0
          } else {
            v
          }
        _ => 0.0
      }
    }
    None => 0.0
  }
}

///|
fn parse_attr_double(tag : String, attr : String) -> Double? {
  let needle = attr + "=\""
  match tag.find(needle) {
    Some(idx) => {
      let rest = tag[idx + needle.length():].to_owned()
      let raw = match rest.find("\"") {
        Some(end) => rest[:end].to_owned()
        None => rest
      }
      let mut val = 0.0
      let mut has_dot = false
      let mut frac = 0.1
      let mut any = false
      for ch in raw {
        if ch >= '0' && ch <= '9' {
          let d = (ch.to_int() - '0'.to_int()).to_double()
          if !has_dot {
            val = val * 10.0 + d
          } else {
            val = val + d * frac
            frac = frac * 0.1
          }
          any = true
        } else if ch == '.' && !has_dot {
          has_dot = true
        } else {
          break
        }
      }
      if any {
        Some(val)
      } else {
        None
      }
    }
    None => None
  }
}

///|
pub fn resolve_viewport_units(
  css : String,
  viewport_width : Double,
  viewport_height : Double,
) -> String {
  @css_prepare.resolve_viewport_units(css, viewport_width, viewport_height)
}

///|
pub fn resolve_css_variables(
  css : String,
  vars : Map[String, String],
) -> String {
  @css_prepare.resolve_css_variables(css, vars)
}

///|
fn prepare_external_css(
  external_css : Array[String],
  viewport_width : Double,
  viewport_height : Double,
) -> Array[String] {
  @css_prepare.prepare_external_css(external_css, viewport_width, viewport_height)
}
