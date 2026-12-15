///|
/// Resolve CSS viewport-percentage units (`vh`, `vw`) into concrete `px` values
/// for a given `(viewport_width, viewport_height)` before passing external CSS
/// to Crater. Works around Crater's fixed reference height for `vh` inside
/// `grid-template` shorthands (e.g. Stretchly's `85vh 10vh / 100px auto 100px`).
pub fn resolve_viewport_units(
  css : String,
  viewport_width : Double,
  viewport_height : Double,
) -> String {
  let chars = css.to_array()
  let n = chars.length()
  let buf = StringBuilder()
  let mut i = 0
  while i < n {
    let ch = chars[i]
    let is_num_start = (ch >= '0' && ch <= '9') ||
      (
        ch == '.' &&
        i + 1 < n &&
        chars[i + 1] >= '0' &&
        chars[i + 1] <= '9'
      )
    let prev_ok = if i == 0 {
      true
    } else {
      let prev = chars[i - 1]
      !(
        (prev >= 'a' && prev <= 'z') ||
        (prev >= 'A' && prev <= 'Z') ||
        (prev >= '0' && prev <= '9') ||
        prev == '_' ||
        prev == '-'
      )
    }
    if is_num_start && prev_ok {
      let start = i
      let mut has_dot = false
      let mut val = 0.0
      let mut frac_scale = 0.1
      while i < n {
        let c = chars[i]
        if c >= '0' && c <= '9' {
          let d = (c.to_int() - '0'.to_int()).to_double()
          if !has_dot {
            val = val * 10.0 + d
          } else {
            val = val + d * frac_scale
            frac_scale = frac_scale * 0.1
          }
          i = i + 1
        } else if c == '.' && !has_dot {
          has_dot = true
          i = i + 1
        } else {
          break
        }
      }
      // Check if immediately followed by `vh` or `vw` (and not a longer ident)
      if i + 1 < n && (chars[i] == 'v' || chars[i] == 'V') {
        let u2 = chars[i + 1]
        let next_is_ident = if i + 2 < n {
          let nx = chars[i + 2]
          (nx >= 'a' && nx <= 'z') ||
          (nx >= 'A' && nx <= 'Z') ||
          (nx >= '0' && nx <= '9') ||
          nx == '_' ||
          nx == '-'
        } else {
          false
        }
        if !next_is_ident && (u2 == 'h' || u2 == 'H') {
          let px = val * viewport_height / 100.0
          buf.write_string(fmt_num(px))
          buf.write_string("px")
          i = i + 2
          continue
        } else if !next_is_ident && (u2 == 'w' || u2 == 'W') {
          let px = val * viewport_width / 100.0
          buf.write_string(fmt_num(px))
          buf.write_string("px")
          i = i + 2
          continue
        }
      }
      // Not vh/vw — emit original slice verbatim
      for k = start; k < i; k = k + 1 {
        buf.write_char(chars[k])
      }
    } else {
      buf.write_char(ch)
      i = i + 1
    }
  }
  buf.to_string()
}

///|
/// Prepare external stylesheets for Crater: resolve `vh`/`vw` units against the
/// active viewport dimensions and prepend a minimal UA rule for `<progress>`.
fn prepare_external_css(
  external_css : Array[String],
  viewport_width : Double,
  viewport_height : Double,
) -> Array[String] {
  let out : Array[String] = [
    "progress { display: inline-block; width: 200px; height: 6px; background-color: rgba(255,255,255,0.35); border-radius: 3px; }",
  ]
  for sheet in external_css {
    out.push(resolve_viewport_units(sheet, viewport_width, viewport_height))
  }
  out
}
