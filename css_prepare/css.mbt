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
/// Constrain `auto` tracks inside `grid-template` column lists (`... / ... auto ...`)
/// to `1fr` so Crater wraps long inline text within the remaining viewport track
/// instead of expanding the grid column to unbounded `max-content`.
fn normalize_grid_auto_tracks(css : String) -> String {
  let lines = css.split("\n")
  let buf = StringBuilder()
  let mut first = true
  for line_view in lines {
    if !first {
      buf.write_char('\n')
    }
    first = false
    let line = line_view.to_owned()
    if line.contains("grid-template") && line.contains("/") && line.contains(" auto ") {
      buf.write_string(line.replace(old=" auto ", new=" 1fr "))
    } else {
      buf.write_string(line)
    }
  }
  buf.to_string()
}

///|
fn is_hex_digit(c : Char) -> Bool {
  (c >= '0' && c <= '9') ||
  (c >= 'a' && c <= 'f') ||
  (c >= 'A' && c <= 'F')
}

///|
fn hex_val(c : Char) -> Int {
  if c >= '0' && c <= '9' {
    c.to_int() - '0'.to_int()
  } else if c >= 'a' && c <= 'f' {
    c.to_int() - 'a'.to_int() + 10
  } else if c >= 'A' && c <= 'F' {
    c.to_int() - 'A'.to_int() + 10
  } else {
    0
  }
}

///|
fn is_ident_char(c : Char) -> Bool {
  (c >= 'a' && c <= 'z') ||
  (c >= 'A' && c <= 'Z') ||
  (c >= '0' && c <= '9') ||
  c == '_' ||
  c == '-'
}

///|
fn fmt_alpha(a : Double) -> String {
  let clamped = if a < 0.0 { 0.0 } else if a > 1.0 { 1.0 } else { a }
  let scaled = (clamped * 1000.0 + 0.5).to_int()
  if scaled <= 0 {
    return "0"
  }
  if scaled >= 1000 {
    return "1"
  }
  let frac = scaled % 1000
  let s = if frac < 10 {
    "0.00" + frac.to_string()
  } else if frac < 100 {
    "0.0" + frac.to_string()
  } else {
    "0." + frac.to_string()
  }
  // Trim trailing zeros
  let arr = s.to_array()
  let mut end = arr.length()
  while end > 2 && arr[end - 1] == '0' {
    end = end - 1
  }
  let out = StringBuilder()
  for k = 0; k < end; k = k + 1 {
    out.write_char(arr[k])
  }
  out.to_string()
}

///|
fn parse_double_prefix(s : String) -> Double? {
  let trimmed = s.trim().to_owned()
  let chars = trimmed.to_array()
  if chars.is_empty() {
    return None
  }
  let mut i = 0
  let mut neg = false
  if chars[0] == '-' {
    neg = true
    i = 1
  } else if chars[0] == '+' {
    i = 1
  }
  let mut val = 0.0
  let mut frac_scale = 0.1
  let mut has_dot = false
  let mut has_digit = false
  while i < chars.length() {
    let c = chars[i]
    if c >= '0' && c <= '9' {
      has_digit = true
      let d = (c.to_int() - '0'.to_int()).to_double()
      if !has_dot {
        val = val * 10.0 + d
      } else {
        val = val + d * frac_scale
        frac_scale = frac_scale * 0.1
      }
    } else if c == '.' && !has_dot {
      has_dot = true
    } else {
      break
    }
    i = i + 1
  }
  if !has_digit {
    None
  } else {
    Some(if neg { -val } else { val })
  }
}

///|
fn parse_rgb_triplet(expr : String) -> (Int, Int, Int)? {
  let trimmed = expr.trim().to_owned()
  if trimmed.has_prefix("#") {
    let hex = trimmed.to_array()
    if hex.length() == 4 &&
      is_hex_digit(hex[1]) &&
      is_hex_digit(hex[2]) &&
      is_hex_digit(hex[3]) {
      let r = hex_val(hex[1]) * 17
      let g = hex_val(hex[2]) * 17
      let b = hex_val(hex[3]) * 17
      return Some((r, g, b))
    }
    if hex.length() == 7 &&
      is_hex_digit(hex[1]) &&
      is_hex_digit(hex[2]) &&
      is_hex_digit(hex[3]) &&
      is_hex_digit(hex[4]) &&
      is_hex_digit(hex[5]) &&
      is_hex_digit(hex[6]) {
      let r = hex_val(hex[1]) * 16 + hex_val(hex[2])
      let g = hex_val(hex[3]) * 16 + hex_val(hex[4])
      let b = hex_val(hex[5]) * 16 + hex_val(hex[6])
      return Some((r, g, b))
    }
    return None
  }
  if trimmed.has_prefix("rgb(") && trimmed.has_suffix(")") {
    let inner = trimmed[4:trimmed.length() - 1].trim().to_owned()
    // Both commas separate channels, even without adjacent spaces.
    // This shortcut represents three absolute channels, without alpha.
    if inner.contains("/") || inner.contains("%") { return None }
    let norm = inner.replace_all(old=",", new=" ")
    let nums : Array[Int] = []
    for part in norm.split(" ") {
      let tok = part.trim().to_owned()
      if tok == "" {
        continue
      }
      match parse_double_prefix(tok) {
        Some(v) => nums.push(v.to_int())
        None => return None
      }
    }
    if nums.length() == 3 {
      return Some((nums[0], nums[1], nums[2]))
    }
  }
  if trimmed == "white" {
    return Some((255, 255, 255))
  }
  if trimmed == "black" {
    return Some((0, 0, 0))
  }
  None
}

///|
/// Strip `@media (prefers-color-scheme: dark) { ... }` blocks when rendering in
/// the default light color scheme so dark-mode overrides do not clobber light
/// custom properties or element styles.
pub fn strip_inactive_dark_media(css : String, dark? : Bool = false) -> String {
  let chars = css.to_array()
  let n = chars.length()
  let buf = StringBuilder()
  let mut i = 0
  while i < n {
    // Preserve comments verbatim
    if i + 1 < n && chars[i] == '/' && chars[i + 1] == '*' {
      buf.write_char(chars[i])
      buf.write_char(chars[i + 1])
      i = i + 2
      while i < n {
        buf.write_char(chars[i])
        if i + 1 < n && chars[i] == '*' && chars[i + 1] == '/' {
          buf.write_char(chars[i + 1])
          i = i + 2
          break
        }
        i = i + 1
      }
      continue
    }
    if i + 6 <= n &&
      chars[i] == '@' &&
      chars[i + 1] == 'm' &&
      chars[i + 2] == 'e' &&
      chars[i + 3] == 'd' &&
      chars[i + 4] == 'i' &&
      chars[i + 5] == 'a' {
      let mut j = i
      let prelude = StringBuilder()
      while j < n && chars[j] != '{' && chars[j] != ';' {
        prelude.write_char(chars[j])
        j = j + 1
      }
      let prelude_str = prelude.to_string().to_lower()
      if j < n && chars[j] == '{' && prelude_str.contains("prefers-color-scheme") {
        let compact = prelude_str.replace_all(old=" ", new="").replace_all(old="\n",new="").replace_all(old="\t",new="")
        let inactive = if dark { "light" } else { "dark" }
        let query = "(prefers-color-scheme:\{inactive})"
        if compact != "@media" + query && compact != "@mediascreenand" + query && compact != "@mediaalland" + query {
          let active = if dark { "dark" } else { "light" }
          let match_query = "(prefers-color-scheme:\{active})"
          if compact == "@media" + match_query || compact == "@mediascreenand" + match_query || compact == "@mediaalland" + match_query {
            buf.write_string("@media screen")
          } else {
            buf.write_string(prelude.to_string())
          }
          i = j
          continue
        }
        // Skip balanced `{ ... }` block
        let mut depth = 1
        j = j + 1
        while j < n && depth > 0 {
          if chars[j] == '{' {
            depth = depth + 1
          } else if chars[j] == '}' {
            depth = depth - 1
          }
          j = j + 1
        }
        i = j
        continue
      }
    }
    buf.write_char(chars[i])
    i = i + 1
  }
  buf.to_string()
}

///|
/// Select the preferred branch of CSS light-dark().
pub fn resolve_light_dark(css : String, dark? : Bool = false) -> String {
  if !css.contains("light-dark(") {
    return css
  }
  let chars = css.to_array()
  let n = chars.length()
  let buf = StringBuilder()
  let mut i = 0
  while i < n {
    if i + 11 <= n &&
      chars[i] == 'l' &&
      chars[i + 1] == 'i' &&
      chars[i + 2] == 'g' &&
      chars[i + 3] == 'h' &&
      chars[i + 4] == 't' &&
      chars[i + 5] == '-' &&
      chars[i + 6] == 'd' &&
      chars[i + 7] == 'a' &&
      chars[i + 8] == 'r' &&
      chars[i + 9] == 'k' &&
      chars[i + 10] == '(' {
      let mut j = i + 11
      let mut depth = 1
      let first_arg = StringBuilder()
      let mut second_start = j
      let mut in_first = true
      while j < n && depth > 0 {
        let c = chars[j]
        if c == '(' {
          depth = depth + 1
          if in_first {
            first_arg.write_char(c)
          }
        } else if c == ')' {
          depth = depth - 1
          if depth > 0 && in_first {
            first_arg.write_char(c)
          }
        } else if c == ',' && depth == 1 && in_first {
          in_first = false
          second_start = j + 1
        } else if in_first {
          first_arg.write_char(c)
        }
        j = j + 1
      }
      if depth == 0 && !in_first {
        if dark {
          for k in second_start..<(j - 1) { buf.write_char(chars[k]) }
        } else {
          buf.write_string(first_arg.to_string().trim().to_owned())
        }
        i = j
        continue
      }
    }
    buf.write_char(chars[i])
    i = i + 1
  }
  buf.to_string()
}

///|
/// Resolve `color-mix(in srgb, <color> <pct>%, transparent)` into `rgba(r, g, b, a)`.
pub fn resolve_color_mix(css : String) -> String {
  if !css.contains("color-mix(") {
    return css
  }
  let chars = css.to_array()
  let n = chars.length()
  let buf = StringBuilder()
  let mut i = 0
  while i < n {
    if i + 10 <= n &&
      chars[i] == 'c' &&
      chars[i + 1] == 'o' &&
      chars[i + 2] == 'l' &&
      chars[i + 3] == 'o' &&
      chars[i + 4] == 'r' &&
      chars[i + 5] == '-' &&
      chars[i + 6] == 'm' &&
      chars[i + 7] == 'i' &&
      chars[i + 8] == 'x' &&
      chars[i + 9] == '(' {
      let mut j = i + 10
      let mut depth = 1
      let inner = StringBuilder()
      while j < n && depth > 0 {
        let c = chars[j]
        if c == '(' {
          depth = depth + 1
          inner.write_char(c)
        } else if c == ')' {
          depth = depth - 1
          if depth > 0 {
            inner.write_char(c)
          }
        } else {
          inner.write_char(c)
        }
        j = j + 1
      }
      if depth == 0 {
        // Split top-level commas
        let parts : Array[String] = []
        let cur = StringBuilder()
        let mut pdepth = 0
        for c in inner.to_string() {
          if c == '(' {
            pdepth = pdepth + 1
            cur.write_char(c)
          } else if c == ')' {
            pdepth = pdepth - 1
            cur.write_char(c)
          } else if c == ',' && pdepth == 0 {
            parts.push(cur.to_string().trim().to_owned())
            cur.reset()
          } else {
            cur.write_char(c)
          }
        }
        parts.push(cur.to_string().trim().to_owned())
        if parts.length() == 3 {
          let a = parts[1]
          let b = parts[2]
          let target = if b == "transparent" {
            Some(a)
          } else if a == "transparent" {
            Some(b)
          } else {
            None
          }
          match target {
            Some(spec) => {
              // Expect `<color> <pct>%`
              match spec.rev_find(" ") {
                Some(sp) => {
                  let color_part = spec[:sp].trim().to_owned()
                  let pct_part = spec[sp + 1:].trim().to_owned()
                  if pct_part.has_suffix("%") {
                    match
                      (
                        parse_rgb_triplet(color_part),
                        parse_double_prefix(pct_part[:pct_part.length() - 1].to_owned()),
                      ) {
                      (Some((r, g, bl)), Some(pct)) => {
                        buf.write_string("rgba(")
                        buf.write_string(r.to_string())
                        buf.write_string(", ")
                        buf.write_string(g.to_string())
                        buf.write_string(", ")
                        buf.write_string(bl.to_string())
                        buf.write_string(", ")
                        buf.write_string(fmt_alpha(pct / 100.0))
                        buf.write_string(")")
                        i = j
                        continue
                      }
                      _ => ()
                    }
                  }
                }
                None => ()
              }
            }
            None => ()
          }
        }
        // Fallback: keep original text
        for k = i; k < j; k = k + 1 {
          buf.write_char(chars[k])
        }
        i = j
        continue
      }
    }
    buf.write_char(chars[i])
    i = i + 1
  }
  buf.to_string()
}

///|
/// Convert 8-digit (`#RRGGBBAA`) and 4-digit (`#RGBA`) hex colors and CSS Color 4
/// space-separated `rgb(r g b)` / `rgb(r g b / a)` into classic `rgba(r, g, b, a)`
/// / `rgb(r, g, b)` syntax that Crater parses reliably.
pub fn normalize_css_colors(css : String) -> String {
  let chars = css.to_array()
  let n = chars.length()
  let buf = StringBuilder()
  let mut i = 0
  let mut brace_depth = 0
  while i < n {
    let ch = chars[i]
    if ch == '{' {
      brace_depth = brace_depth + 1
      buf.write_char(ch)
      i = i + 1
      continue
    }
    if ch == '}' {
      if brace_depth > 0 {
        brace_depth = brace_depth - 1
      }
      buf.write_char(ch)
      i = i + 1
      continue
    }
    // Only rewrite hex colors inside declaration blocks (`brace_depth > 0`) so
    // ID selectors like `#root` or `#auth-page` are never touched.
    if ch == '#' && brace_depth > 0 {
      let mut j = i + 1
      while j < n && is_hex_digit(chars[j]) {
        j = j + 1
      }
      let hex_len = j - (i + 1)
      let next_is_ident = j < n && is_ident_char(chars[j])
      if !next_is_ident && hex_len == 8 {
        let r = hex_val(chars[i + 1]) * 16 + hex_val(chars[i + 2])
        let g = hex_val(chars[i + 3]) * 16 + hex_val(chars[i + 4])
        let b = hex_val(chars[i + 5]) * 16 + hex_val(chars[i + 6])
        let a = hex_val(chars[i + 7]) * 16 + hex_val(chars[i + 8])
        buf.write_string("rgba(")
        buf.write_string(r.to_string())
        buf.write_string(", ")
        buf.write_string(g.to_string())
        buf.write_string(", ")
        buf.write_string(b.to_string())
        buf.write_string(", ")
        buf.write_string(fmt_alpha(a.to_double() / 255.0))
        buf.write_string(")")
        i = j
        continue
      } else if !next_is_ident && hex_len == 4 {
        let r = hex_val(chars[i + 1]) * 17
        let g = hex_val(chars[i + 2]) * 17
        let b = hex_val(chars[i + 3]) * 17
        let a = hex_val(chars[i + 4]) * 17
        buf.write_string("rgba(")
        buf.write_string(r.to_string())
        buf.write_string(", ")
        buf.write_string(g.to_string())
        buf.write_string(", ")
        buf.write_string(b.to_string())
        buf.write_string(", ")
        buf.write_string(fmt_alpha(a.to_double() / 255.0))
        buf.write_string(")")
        i = j
        continue
      }
    }
    // Space-separated `rgb(r g b)` or `rgb(r g b / a)`
    if brace_depth > 0 &&
      i + 4 <= n &&
      chars[i] == 'r' &&
      chars[i + 1] == 'g' &&
      chars[i + 2] == 'b' &&
      chars[i + 3] == '(' {
      let mut j = i + 4
      let inner = StringBuilder()
      while j < n && chars[j] != ')' && chars[j] != '(' {
        inner.write_char(chars[j])
        j = j + 1
      }
      if j < n && chars[j] == ')' {
        let content = inner.to_string().trim().to_owned()
        if !content.contains(",") {
          let tokens : Array[String] = []
          for part in content.split(" ") {
            let t = part.trim().to_owned()
            if t != "" {
              tokens.push(t)
            }
          }
          if tokens.length() == 3 {
            match
              (
                parse_double_prefix(tokens[0]),
                parse_double_prefix(tokens[1]),
                parse_double_prefix(tokens[2]),
              ) {
              (Some(r), Some(g), Some(b)) => {
                buf.write_string("rgb(")
                buf.write_string(r.to_int().to_string())
                buf.write_string(", ")
                buf.write_string(g.to_int().to_string())
                buf.write_string(", ")
                buf.write_string(b.to_int().to_string())
                buf.write_string(")")
                i = j + 1
                continue
              }
              _ => ()
            }
          } else if tokens.length() == 5 && tokens[3] == "/" {
            match
              (
                parse_double_prefix(tokens[0]),
                parse_double_prefix(tokens[1]),
                parse_double_prefix(tokens[2]),
                parse_double_prefix(tokens[4]),
              ) {
              (Some(r), Some(g), Some(b), Some(a_raw)) => {
                let a = if tokens[4].has_suffix("%") {
                  a_raw / 100.0
                } else {
                  a_raw
                }
                buf.write_string("rgba(")
                buf.write_string(r.to_int().to_string())
                buf.write_string(", ")
                buf.write_string(g.to_int().to_string())
                buf.write_string(", ")
                buf.write_string(b.to_int().to_string())
                buf.write_string(", ")
                buf.write_string(fmt_alpha(a))
                buf.write_string(")")
                i = j + 1
                continue
              }
              _ => ()
            }
          }
        }
      }
    }
    buf.write_char(ch)
    i = i + 1
  }
  buf.to_string()
}

///|
/// Collect CSS custom properties (`--name: value`, including chained `var(--...)`
/// indirections used by Primer / Tailwind / Gitify / DSH) across stylesheets and
/// substitute `var(--name)` / `var(--name, fallback)` references in multiple passes.
pub fn resolve_css_variables(
  css : String,
  vars : Map[String, String],
) -> String {
  let mut cur = css
  for _pass = 0; _pass < 4; _pass = _pass + 1 {
    if !cur.contains("var(") {
      break
    }
    let next = resolve_css_variables_once(cur, vars)
    if next == cur {
      break
    }
    cur = next
  }
  cur
}

///|
fn resolve_css_variables_once(
  css : String,
  vars : Map[String, String],
) -> String {
  // Limit substitution growth before appending. A pass count alone does not
  // bound repeated references in cyclic definitions.
  let mut budget = css.length() / 2 + 256
  let chars = css.to_array()
  let n = chars.length()
  let buf = StringBuilder()
  let mut i = 0
  while i < n {
    if i + 4 <= n &&
      chars[i] == 'v' &&
      chars[i + 1] == 'a' &&
      chars[i + 2] == 'r' &&
      chars[i + 3] == '(' {
      let mut j = i + 4
      let mut depth = 1
      let inner_buf = StringBuilder()
      while j < n && depth > 0 {
        if chars[j] == '(' {
          depth = depth + 1
          inner_buf.write_char(chars[j])
        } else if chars[j] == ')' {
          depth = depth - 1
          if depth > 0 {
            inner_buf.write_char(chars[j])
          }
        } else {
          inner_buf.write_char(chars[j])
        }
        j = j + 1
      }
      if depth == 0 {
        let inner = inner_buf.to_string().trim().to_owned()
        let (name, fallback) = match inner.find(",") {
          Some(ci) =>
            (
              inner[:ci].trim().to_owned(),
              Some(inner[ci + 1:].trim().to_owned()),
            )
          None => (inner, None)
        }
        match vars.get(name) {
          Some(v) => {
            let growth = v.length() - (j - i)
            if growth > budget {
              return css
            }
            if growth > 0 {
              budget = budget - growth
            }
            buf.write_string(v)
          }
          None =>
            match fallback {
              Some(fb) => buf.write_string(fb)
              None => {
                for k = i; k < j; k = k + 1 {
                  buf.write_char(chars[k])
                }
              }
            }
        }
        i = j
        continue
      }
    }
    buf.write_char(chars[i])
    i = i + 1
  }
  buf.to_string()
}

///|
fn is_dark_theme_selector(selector : String) -> Bool {
  let s = selector.to_lower()
  s.contains("data-ds-dark-theme") ||
  s.contains("data-theme=\"dark\"") ||
  s.contains("data-theme='dark'") ||
  s.contains("data-color-mode=\"dark\"") ||
  s.contains("data-color-mode='dark'")
}

///|
fn collect_css_variables(css : String, vars : Map[String, String]) -> Unit {
  let chars = css.to_array()
  let n = chars.length()
  let mut i = 0
  let mut brace_depth = 0
  let mut skip_depth = -1
  let selector_buf = StringBuilder()
  while i < n {
    // Skip comments
    if i + 1 < n && chars[i] == '/' && chars[i + 1] == '*' {
      i = i + 2
      while i + 1 < n && !(chars[i] == '*' && chars[i + 1] == '/') {
        i = i + 1
      }
      i = i + 2
      continue
    }
    let ch = chars[i]
    if ch == '{' {
      let sel = selector_buf.to_string().trim().to_owned()
      selector_buf.reset()
      if skip_depth < 0 && is_dark_theme_selector(sel) {
        skip_depth = brace_depth
      }
      brace_depth = brace_depth + 1
      i = i + 1
      continue
    }
    if ch == '}' {
      if brace_depth > 0 {
        brace_depth = brace_depth - 1
      }
      if skip_depth >= 0 && brace_depth <= skip_depth {
        skip_depth = -1
      }
      selector_buf.reset()
      i = i + 1
      continue
    }
    if brace_depth == 0 {
      if ch == ';' {
        selector_buf.reset()
      } else {
        selector_buf.write_char(ch)
      }
      i = i + 1
      continue
    }
    if skip_depth >= 0 {
      i = i + 1
      continue
    }
    if i + 2 < n && chars[i] == '-' && chars[i + 1] == '-' {
      let name_buf = StringBuilder()
      let mut j = i
      while j < n &&
        chars[j] != ':' &&
        chars[j] != ';' &&
        chars[j] != '}' &&
        chars[j] != '{' &&
        chars[j] != ')' &&
        chars[j] != ',' {
        name_buf.write_char(chars[j])
        j = j + 1
      }
      if j < n && chars[j] == ':' {
        let name = name_buf.to_string().trim().to_owned()
        j = j + 1
        let val_buf = StringBuilder()
        let mut pdepth = 0
        while j < n {
          let c = chars[j]
          if c == '(' {
            pdepth = pdepth + 1
            val_buf.write_char(c)
          } else if c == ')' {
            if pdepth > 0 {
              pdepth = pdepth - 1
            }
            val_buf.write_char(c)
          } else if (c == ';' || c == '}') && pdepth == 0 {
            break
          } else {
            val_buf.write_char(c)
          }
          j = j + 1
        }
        let val = val_buf.to_string().trim().to_owned()
        if name.has_prefix("--") && val != "" {
          vars.set(name, val)
        }
        i = j
        continue
      }
    }
    i = i + 1
  }
}

///|
fn finalize_css_variables(vars : Map[String, String]) -> Unit {
  for _pass = 0; _pass < 4; _pass = _pass + 1 {
    let updates : Array[(String, String)] = []
    vars.each(fn(k, v) {
      if v.contains("var(") {
        let next = resolve_css_variables_once(v, vars)
        if next != v {
          updates.push((k, next))
        }
      }
    })
    if updates.is_empty() {
      break
    }
    for pair in updates {
      let (k, v) = pair
      vars.set(k, v)
    }
  }
}

///|
// Only commit pseudo-class substitutions upon seeing a rule's opening
// brace. Strings, comments, escaped characters and values stay intact.
pub fn resolve_has_lists(css : String, resolve : (String) -> String?) -> String {
  if !css.contains(":has(") { return css }
  normalize_selectors(css, false, has_list=Some(resolve))
}

///|
// The desktop host has a fine pointer with hover. Crater treats unknown
// discrete values as true, even for "(hover: none)". Resolve false terms in
// simple desktop media queries while retaining other branches and conditions.
fn desktop_pointer_media(query : String) -> String? {
  let lower = query.to_lower()
  if !(lower.contains("hover") || lower.contains("pointer")) ||
     lower.contains("/*") || lower.contains("\"") || lower.contains("'") ||
     lower.contains("\\") {
    return None
  }
  let branches : Array[String] = []
  let mut changed = false
  for part in query.split(",") {
    let branch = part.trim().to_owned()
    if branch.is_empty() { return None }
    let text = branch.to_lower()
    let mut start = 0
    let mut mismatch = false
    while text[start:].find("(") is Some(i) {
      let prefix = text[start:start+i].trim().to_owned()
      // Preserve grouped conditions, disjunctions, and nested negations.
      if (start > 0 && prefix != "and") ||
         (start == 0 && !prefix.is_empty() && prefix != "not" && !prefix.has_suffix(" and")) {
        return None
      }
      let left = start + i + 1
      guard text[left:].find(")") is Some(j) else { return None }
      let term = text[left:left+j]
      if term.contains("(") { return None }
      if term.find(":") is Some(colon) {
        let feature = term[:colon].trim().to_owned()
        let value = term[colon+1:].trim().to_owned()
        if (feature is ("hover" | "any-hover") && value == "none") ||
           (feature is ("pointer" | "any-pointer") && value is ("none" | "coarse")) {
          mismatch = true
        }
      }
      start = left + j + 1
    }
    if start > 0 && !text[start:].trim().is_empty() { return None }
    if mismatch {
      changed = true
      branches.push(if text.has_prefix("not ") { "all" } else { "not all" })
    } else {
      branches.push(branch)
    }
  }
  if changed { Some(" " + branches.join(", ")) } else { None }
}

///|
/// Use the same selector parser for CSS extracted from a style element
/// and CSS submitted as a separate live sheet. The HTML parser keeps
/// author text for scripts and the DOM separate from these style inputs.
pub fn prepare_embedded_selectors(css : String) -> String {
  if css.contains("::-webkit-scrollbar") { normalize_selectors(css, true) } else { css }
}

///|
fn normalize_selectors(css : String, scoped : Bool, has_list? : ((String) -> String?)? = None) -> String {
  let lower_css = if scoped { css.to_lower() } else { css }
  if has_list is None && !css.contains(":empty") && !css.contains(":where(:scope,*)") &&
     !(scoped && (css.contains("::-webkit-scrollbar") || css.contains(":disabled") || css.contains(":focus") || lower_css.contains(":hover") ||
         lower_css.contains(":before") || lower_css.contains(":after") ||
         (lower_css.contains("@media") && (lower_css.contains("hover") || lower_css.contains("pointer"))))) { return css }
  let chars = css.to_array()
  let n = chars.length()
  let output = StringBuilder()
  let pending : Array[(Int, Int, String)] = []
  let mut inactive_depth = 0
  let mut at_rule = false
  // Crater removes the pseudo-element suffix to match its originating
  // element. Leaving a trailing combinator makes that selector invalid
  // and can leak generated content onto unrelated elements. Preserve the
  // implied universal selector, including across comments.
  let mut new_subject = true
  fn generated(at : Int) -> (Int, String)? {
    let double = at + 1 < n && chars[at + 1] == ':'
    let k = at + (if double { 2 } else { 1 })
    let name = if k + 6 <= n && chars[k:k+6] is [
      ('b' | 'B'), ('e' | 'E'), ('f' | 'F'), ('o' | 'O'), ('r' | 'R'), ('e' | 'E'),
    ] {
      "before"
    } else if k + 5 <= n && chars[k:k+5] is [
      ('a' | 'A'), ('f' | 'F'), ('t' | 'T'), ('e' | 'E'), ('r' | 'R'),
    ] {
      "after"
    } else {
      return None
    }
    let end = k + name.length()
    if end < n && (is_ident_char(chars[end]) || chars[end] == '\\' || chars[end] >= '\u{80}') {
      return None
    }
    Some((end - at, (if double { "::" } else { ":" }) + name))
  }
  let mut start = 0
  let mut i = 0
  while i < n {
    let ch = chars[i]
    if ch == '\\' {
      // A CSS hexadecimal escape consumes up to six digits and one
      // optional whitespace terminator. That whitespace is part of the
      // identifier token, not a descendant combinator.
      new_subject = false
      i += 1
      if i < n && is_hex_digit(chars[i]) {
        let limit = i + 6
        while i < n && i < limit && is_hex_digit(chars[i]) { i += 1 }
        if i < n && chars[i] is (' ' | '\n' | '\t' | '\r' | '\u{c}') {
          if chars[i] == '\r' && i + 1 < n && chars[i+1] == '\n' { i += 1 }
          i += 1
        }
      } else { i += 1 }
      continue
    }
    if ch == '/' && i+1 < n && chars[i+1] == '*' {
      i += 2
      while i+1 < n && !(chars[i] == '*' && chars[i+1] == '/') { i += 1 }
      i += 2
      continue
    }
    let implicit = new_subject
    new_subject = ch is (' ' | '\n' | '\t' | '\r' | '\u{c}' | ',' | '>' | '+' | '~' | '{' | '}' | ';')
    if ch == '"' || ch == '\'' {
      i += 1
      while i < n && chars[i] != ch { i += if chars[i] == '\\' { 2 } else { 1 } }
    } else if inactive_depth > 0 {
      if ch == '{' { inactive_depth += 1 }
      if ch == '}' {
        inactive_depth -= 1
        if inactive_depth == 0 { start = i + 1; at_rule = false }
      }
    } else if scoped && ch == '@' && i+9 <= n && chars[i:i+9] is ['@','s','u','p','p','o','r','t','s'] {
      at_rule = true
      // Crater flattens @supports. Exclude the fallback for the scrollbar
      // selector we support, including nested rules but not quoted braces.
      let query = StringBuilder()
      let mut j = i + 9
      while j < n && !(chars[j] is ('{' | '}' | ';')) {
        if !(chars[j] is (' ' | '\t' | '\r' | '\n')) { query.write_char(chars[j]) }
        j += 1
      }
      if j < n && chars[j] == '{' && query.to_string() == "notselector(::-webkit-scrollbar)" {
        for k in start..<i { output.write_char(chars[k]) }
        pending.clear()
        inactive_depth = 1
        i = j
      }
    } else if scoped && ch == '@' && i+6 < n &&
      chars[i:i+6] is ['@',('m' | 'M'),('e' | 'E'),('d' | 'D'),('i' | 'I'),('a' | 'A')] &&
      chars[i+6] is (' ' | '\t' | '\n' | '\r' | '(') {
      at_rule = true
      let mut j = i + 6
      let query = StringBuilder()
      while j < n && j-i < 1024 && !(chars[j] is ('{' | '}' | ';' | '"' | '\'' | '\\' | '/')) {
        query.write_char(chars[j])
        j += 1
      }
      if j < n && chars[j] == '{' &&
         desktop_pointer_media(query.to_string()) is Some(replacement) {
        pending.push((i+6, j-i-6, replacement))
        i = j - 1
      }
    } else if ch == '@' {
      at_rule = true
    } else if ch == '{' {
      at_rule = false
      for entry in pending {
        let (at, count, replacement) = entry
        for j in start..<at { output.write_char(chars[j]) }
        output.write_string(replacement)
        start = at + count
      }
      pending.clear()
    } else if ch == '}' || ch == ';' {
      at_rule = false
      pending.clear()
    } else if ch == ':' {
      if scoped && !at_rule && generated(i) is Some((count, suffix)) {
        pending.push((i, count, if implicit { "*" + suffix } else { suffix }))
        i += count - 1
      } else if has_list is Some(resolve) && i+5 <= n && chars[i:i+5] is [':','h','a','s','('] {
        let mut j = i+5
        let mut depth = 1
        let args = StringBuilder()
        while j < n && j-i < 512 && !(chars[j] is ('{' | '}' | ';' | '\'' | '"' | '\\')) {
          if chars[j] == '(' { depth += 1 }
          if chars[j] == ')' { depth -= 1 }
          if depth == 0 { break }
          args.write_char(chars[j])
          j += 1
        }
        if depth == 0 && resolve(args.to_string()) is Some(replacement) {
          pending.push((i,j-i+1,replacement))
          i = j
        }
      } else if scoped && !at_rule && i+6 <= n && chars[i:i+6] is [':',('h' | 'H'),('o' | 'O'),('v' | 'V'),('e' | 'E'),('r' | 'R')] && (i+6 == n || !is_ident_char(chars[i+6])) {
        pending.push((i, 6, "[data-emoon-hover]"))
      } else if scoped && i+6 <= n && chars[i:i+6] is [':','f','o','c','u','s'] && (i+6 == n || !is_ident_char(chars[i+6])) {
        pending.push((i, 6, "[data-emoon-focus]"))
      } else if scoped && i+9 <= n && chars[i:i+9] is [':','d','i','s','a','b','l','e','d'] && (i+9 == n || !is_ident_char(chars[i+9])) {
        pending.push((i, 9, "[data-emoon-css-disabled]"))
      } else if scoped && i+6 <= n && chars[i:i+6] is [':','e','m','p','t','y'] && (i+6 == n || !is_ident_char(chars[i+6])) {
        pending.push((i, 6, "[data-emoon-css-empty]"))
      } else if scoped && i+19 <= n && chars[i:i+19] is [':',':','-','w','e','b','k','i','t','-','s','c','r','o','l','l','b','a','r'] &&
                (i+19 == n || chars[i+19] is (' ' | '\t' | '\n' | '\r' | ',' | '{')) {
        // Preserve the unsupported pseudo-element for the separate gutter
        // cascade without applying its dimensions to the host itself.
        pending.push((i, 19, "[data-emoon-scrollbar]"))
        i += 18
      } else if i+16 <= n && chars[i:i+16] is [':','w','h','e','r','e','(',':','s','c','o','p','e',',','*',')'] {
        let standalone = i == 0 || chars[i-1] is (' ' | '\n' | '\t' | '\r' | ',' | '>' | '+' | '~' | '(' | '}' | '{')
        pending.push((i, 16, if standalone { "*" } else { "" }))
      }
    }
    i += 1
  }
  for j in start..<n { output.write_char(chars[j]) }
  output.to_string()
}

///|
// Include inline declarations and every theme. Only retain a literal when
// all declarations agree; conflicting definitions require the cascade.
fn index_custom_names(source : String, names : Map[String, String]) -> Unit {
  if !source.contains("--") { return }
  let chars = source.to_array()
  let mut i = 0
  while i+2 < chars.length() {
    if chars[i] == '-' && chars[i+1] == '-' {
      let start = i
      i += 2
      while i < chars.length() && is_ident_char(chars[i]) { i += 1 }
      let end = i
      while i < chars.length() && chars[i] is (' ' | '\t' | '\n' | '\r') { i += 1 }
      if i < chars.length() && chars[i] == ':' {
        let key = StringBuilder()
        for j in start..<end { key.write_char(chars[j]) }
        let name = key.to_string()
        let value = StringBuilder()
        let mut j = i+1
        while j < chars.length() && j-i < 48 && !(chars[j] is (';' | '}' | '"' | '\'')) {
          value.write_char(chars[j])
          j += 1
        }
        let literal = value.to_string().trim().to_owned()
        names[name] = match names.get(name) {
          Some(previous) if previous != literal => ""
          _ => literal
        }
      }
    } else { i += 1 }
  }
}

///|
/// A layout may reuse processed external CSS when this index is unchanged.
/// Include conflicting declarations and their literal values, not just names.
pub fn inline_property_hints(html : String) -> Map[String, String] {
  let hints = Map([])
  index_custom_names(html, hints)
  hints
}

///|
// The shorthand parser splits on spaces inside calc(), and the font parser
// consumes var() before applying a missing length's fallback. Leave every
// possibly scoped property to the cascade; substitute only absent px values.
fn normalize_lengths(css : String, defined : Map[String, String]) -> String {
  let chars = css.to_array()
  let n = chars.length()
  let buf = StringBuilder()
  let mut start = 0
  let mut i = 0
  let mut calc_depth = 0
  while i < n {
    let ch = chars[i]
    if ch == '\\' { i += 2; continue }
    if ch == '/' && i+1 < n && chars[i+1] == '*' {
      i += 2
      while i+1 < n && !(chars[i] == '*' && chars[i+1] == '/') { i += 1 }
      i += 2
      continue
    }
    if ch == '"' || ch == '\'' {
      i += 1
      while i < n && chars[i] != ch { i += if chars[i] == '\\' { 2 } else { 1 } }
    } else if ch == '(' && (calc_depth > 0 || (i >= 4 && chars[i-4:i] is ['c','a','l','c'])) {
      calc_depth += 1
    } else if ch == ')' && calc_depth > 0 {
      calc_depth -= 1
    } else if ch == '*' && calc_depth > 0 && i > start && i+1 < n && chars[i-1] == ' ' && chars[i+1] == ' ' {
      for k in start..<(i-1) { buf.write_char(chars[k]) }
      buf.write_char('*')
      start = i+2
      i += 1
    } else if ch == 'v' && i+6 <= n && chars[i:i+6] is ['v','a','r','(','-','-'] {
      let mut j = i+6
      while j < n && is_ident_char(chars[j]) { j += 1 }
      if j < n && chars[j] == ',' {
        let name = StringBuilder()
        for k in (i+4)..<j { name.write_char(chars[k]) }
        j += 1
        while j < n && chars[j] == ' ' { j += 1 }
        let value = j
        while j < n && ((chars[j] >= '0' && chars[j] <= '9') || chars[j] == '.') { j += 1 }
        if j > value && j+3 <= n && chars[j:j+3] is ['p','x',')'] {
          let fallback = StringBuilder()
          for k in value..<(j+2) { fallback.write_char(chars[k]) }
          if defined.get(name.to_string()) is Some(literal) && literal != fallback.to_string() {
            i += 1
            continue
          }
          for k in start..<i { buf.write_char(chars[k]) }
          for k in value..<(j+2) { buf.write_char(chars[k]) }
          start = j+3
          i = j+2
        }
      }
    }
    i += 1
  }
  if start == 0 { return css }
  for k in start..<n { buf.write_char(chars[k]) }
  buf.to_string()
}

///|
/// Keep media conditions and custom properties for Crater's scoped cascade.
/// Only legacy unscoped callers need media filtering and variable flattening.
/// Both paths resolve modern
/// CSS colors (`light-dark()`, `color-mix()`, `#RRGGBBAA`, `rgb(r g b)`),
/// resolve `vh`/`vw` units against the active viewport dimensions, constrain
/// `grid-template` `auto` columns to `1fr`, and prepend minimal UA rules for
/// `<progress>`, `<a>`, and `<img>`.
pub fn prepare_external_css(
  external_css : Array[String],
  viewport_width : Double,
  viewport_height : Double,
  scoped? : Bool = false,
  dark? : Bool = false,
  document_html? : String = "",
) -> Array[String] {
  let active_sheets : Array[String] = []
  for sheet in external_css {
    let normalized = normalize_selectors(sheet, scoped)
    active_sheets.push(if scoped { normalized } else { strip_inactive_dark_media(normalized, dark~) })
  }
  let vars : Map[String, String] = Map([])
  let defined : Map[String, String] = Map([])
  if scoped {
    for sheet in active_sheets { index_custom_names(sheet, defined) }
    index_custom_names(document_html, defined)
  }
  // Crater's cascade handles scoped overrides and inline custom properties.
  // Flattening unrelated selectors into one map changes containing sizes.
  if !scoped {
    for sheet in active_sheets {
      collect_css_variables(sheet, vars)
    }
  }
  finalize_css_variables(vars)
  let out : Array[String] = [
    // Direction hints have zero specificity and precede all author rules.
    ":where([dir=rtl i]){direction:rtl}:where([dir=ltr i]){direction:ltr}" +
    "a { color: inherit; text-decoration: none; } img { background-color: transparent; } progress { display: inline-block; width: 200px; height: 6px; background-color: rgba(255,255,255,0.28); border-radius: 3px; }",
  ]
  for sheet in active_sheets {
    let with_vars = if scoped {
      normalize_lengths(sheet, defined)
    } else if vars.length() > 0 {
      resolve_css_variables(sheet, vars)
    } else {
      sheet
    }
    let with_ld = resolve_light_dark(with_vars, dark~)
    let with_mix = resolve_color_mix(with_ld)
    let with_colors = normalize_css_colors(with_mix)
    let resolved = resolve_viewport_units(
      with_colors,
      viewport_width,
      viewport_height,
    )
    out.push(normalize_grid_auto_tracks(resolved))
  }
  out
}
