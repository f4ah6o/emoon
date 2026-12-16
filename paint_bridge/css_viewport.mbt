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
fn parse_px_track(tok : String) -> Double? {
  let t = tok.trim().to_owned().to_lower()
  if !t.has_suffix("px") {
    return None
  }
  let num_str = t[:t.length() - 2].to_owned()
  let mut val = 0.0
  let mut has_dot = false
  let mut frac = 0.1
  let mut any = false
  for ch in num_str {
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
      return None
    }
  }
  if any { Some(val) } else { None }
}

///|
fn resolve_grid_auto_column_track(line : String, viewport_width : Double) -> String {
  match line.find("/") {
    Some(slash_idx) => {
      let prefix = line[:slash_idx + 1].to_owned()
      let rest = line[slash_idx + 1:].to_owned()
      let (cols_raw, suffix) = match rest.find(";") {
        Some(semi) => (rest[:semi].to_owned(), rest[semi:].to_owned())
        None => (rest, "")
      }
      let tokens : Array[String] = []
      for tok_view in cols_raw.split(" ") {
        let tok = tok_view.to_owned().trim().to_owned()
        if tok != "" {
          tokens.push(tok)
        }
      }
      let mut auto_count = 0
      let mut fixed_sum = 0.0
      let mut all_px_or_auto = true
      for tok in tokens {
        if tok == "auto" {
          auto_count = auto_count + 1
        } else {
          match parse_px_track(tok) {
            Some(px) => fixed_sum = fixed_sum + px
            None => all_px_or_auto = false
          }
        }
      }
      if auto_count == 1 && all_px_or_auto && viewport_width > fixed_sum + 20.0 {
        let rem = fmt_num(viewport_width - fixed_sum) + "px"
        let out = StringBuilder()
        out.write_string(prefix)
        for tok in tokens {
          out.write_char(' ')
          if tok == "auto" {
            out.write_string(rem)
          } else {
            out.write_string(tok)
          }
        }
        out.write_string(suffix)
        return out.to_string()
      }
      line.replace(old=" auto ", new=" 1fr ")
    }
    None => line
  }
}

///|
fn normalize_grid_auto_tracks(css : String, viewport_width : Double) -> String {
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
      buf.write_string(resolve_grid_auto_column_track(line, viewport_width))
    } else {
      buf.write_string(line)
    }
  }
  buf.to_string()
}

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
/// Collect CSS custom properties (`--name: value`, including chained `var(--...)`
/// indirections used by Primer / Tailwind / Gitify) across stylesheets and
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
          Some(v) => buf.write_string(v)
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
fn collect_css_variables(css : String, vars : Map[String, String]) -> Unit {
  let chars = css.to_array()
  let n = chars.length()
  let mut i = 0
  while i < n {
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
/// Prepare external stylesheets for Crater: resolve chained CSS `var(--...)`
/// custom properties, resolve `vh`/`vw` units against the active viewport
/// dimensions, constrain `grid-template` `auto` columns to `1fr`, and prepend
/// minimal UA rules for `<progress>`, `<a>`, and `<img>`.
///|
/// Expand CSS Grid `repeat(N, <track>)` (e.g. `repeat(3, 1fr)` -> `1fr 1fr 1fr`)
/// and normalize `border-radius: 50%` to `border-radius: 999px` for Crater.
pub fn expand_grid_repeat_and_radii(css : String) -> String {
  let step1 = css.replace(old="border-radius:50%", new="border-radius:999px")
    .replace(old="border-radius: 50%", new="border-radius: 999px")
  if !step1.contains("repeat(") {
    return step1
  }
  let buf = StringBuilder()
  let mut pos = 0
  let n = step1.length()
  while pos < n {
    let rem = step1[pos:].to_owned()
    match rem.find("repeat(") {
      None => {
        buf.write_string(rem)
        break
      }
      Some(rel) => {
        buf.write_string(rem[:rel].to_owned())
        let after = rem[rel + 7:].to_owned()
        match after.find(")") {
          None => {
            buf.write_string("repeat(")
            buf.write_string(after)
            break
          }
          Some(rp) => {
            let inner = after[:rp].to_owned()
            let expanded = match inner.find(",") {
              Some(comma) => {
                let count_str = inner[:comma].to_owned().trim().to_owned()
                let track = inner[comma + 1:].to_owned().trim().to_owned()
                let mut count = 0
                let mut ok = count_str.length() > 0
                for ch in count_str {
                  if ch >= '0' && ch <= '9' {
                    count = count * 10 + (ch.to_int() - '0'.to_int())
                  } else {
                    ok = false
                    break
                  }
                }
                if ok && count >= 1 && count <= 24 && track != "" {
                  let tb = StringBuilder()
                  for k = 0; k < count; k = k + 1 {
                    if k > 0 {
                      tb.write_char(' ')
                    }
                    tb.write_string(track)
                  }
                  tb.to_string()
                } else {
                  "repeat(" + inner + ")"
                }
              }
              None => "repeat(" + inner + ")"
            }
            buf.write_string(expanded)
            pos = pos + rel + 7 + rp + 1
          }
        }
      }
    }
  }
  buf.to_string()
}

fn prepare_external_css(
  external_css : Array[String],
  viewport_width : Double,
  viewport_height : Double,
) -> Array[String] {
  let vars : Map[String, String] = Map([])
  for sheet in external_css {
    collect_css_variables(sheet, vars)
  }
  finalize_css_variables(vars)
  let out : Array[String] = [
    "a { color: inherit; text-decoration: none; } img { background-color: transparent; } progress { display: inline-block; width: 200px; height: 6px; background-color: rgba(255,255,255,0.28); border-radius: 3px; }",
  ]
  for sheet in external_css {
    let with_vars = if vars.length() > 0 {
      resolve_css_variables(sheet, vars)
    } else {
      sheet
    }
    let resolved = resolve_viewport_units(
      with_vars,
      viewport_width,
      viewport_height,
    )
    out.push(expand_grid_repeat_and_radii(normalize_grid_auto_tracks(resolved, viewport_width)))
  }
  out
}
