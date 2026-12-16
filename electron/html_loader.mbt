///|
/// A `<script>` reference parsed from an HTML document.
priv struct ScriptRef {
  path : String
  is_module : Bool
  inline_code : String
}

///|
/// Parsed asset references and body markup extracted from a renderer HTML file.
priv struct ParsedHtmlAssets {
  stylesheets : Array[String]
  scripts : Array[ScriptRef]
  body_html : String
}

///|
/// `js_engine` HostHooks implementation that resolves relative ES module
/// imports (`./...`, `../...`) directly from an in-memory `@assets.Bundle`.
priv struct BundleModuleHooks {
  bundle : @assets.Bundle
}

///|
impl @js_engine.HostHooks for BundleModuleHooks with load_imported_module(
  self,
  referrer,
  specifier,
) raise {
  match virtual_module_source(specifier) {
    Some(source) =>
      return @js_engine.ModuleSource::ModuleSource(specifier~, source~)
    None => ()
  }
  let base_dir = match referrer {
    Some(r) => dir_of_path(r)
    None => ""
  }
  let resolved = resolve_module_specifier(base_dir, specifier)
  let candidates = [
    resolved,
    resolved + ".js",
    resolved + ".mjs",
    "src/" + resolved,
    "src/" + resolved + ".js",
    "src/" + resolved + ".mjs",
  ]
  for cand in candidates {
    match self.bundle.get(cand) {
      Some(source) =>
        return @js_engine.ModuleSource::ModuleSource(specifier=cand, source~)
      None => ()
    }
  }
  // Fallback: match unique relative suffix in bundle when transitive referrer is omitted
  let suffixes = [
    "/" + resolved,
    "/" + resolved + ".js",
    "/" + resolved + ".mjs",
  ]
  for path in self.bundle.list_paths() {
    for suf in suffixes {
      if path.has_suffix(suf) {
        match self.bundle.get(path) {
          Some(source) =>
            return @js_engine.ModuleSource::ModuleSource(specifier=path, source~)
          None => ()
        }
      }
    }
  }
  fail(
    "module not found in bundle: " +
    specifier +
    " (resolved: " +
    resolved +
    ")",
  )
}

///|
fn dir_of_path(path : String) -> String {
  let mut last_slash = -1
  let chars = path.to_array()
  for i = 0; i < chars.length(); i = i + 1 {
    if chars[i] == '/' {
      last_slash = i
    }
  }
  if last_slash <= 0 {
    ""
  } else {
    let buf = StringBuilder()
    for i = 0; i < last_slash; i = i + 1 {
      buf.write_char(chars[i])
    }
    buf.to_string()
  }
}

///|
fn resolve_module_specifier(base_dir : String, raw_spec : String) -> String {
  let s = raw_spec.trim().to_owned()
  let combined = if s.has_prefix("/") {
    s.exact_view(start=1).to_owned()
  } else if base_dir == "" {
    s
  } else {
    base_dir + "/" + s
  }
  let parts : Array[String] = []
  for seg_view in combined.split("/") {
    let seg = seg_view.to_owned()
    if seg == "" || seg == "." {
      continue
    } else if seg == ".." {
      if parts.length() > 0 {
        let _ = parts.pop()
      }
    } else {
      parts.push(seg)
    }
  }
  let buf = StringBuilder()
  for i = 0; i < parts.length(); i = i + 1 {
    if i > 0 {
      buf.write_char('/')
    }
    buf.write_string(parts[i])
  }
  buf.to_string()
}

///|
fn resolve_relative_asset(base_dir : String, raw_href : String) -> String {
  resolve_module_specifier(base_dir, raw_href)
}

///|
/// Recursively expand CSS `@import "..."` / `@import '...'` directives from the
/// bundle relative to `css_path`, returning the combined stylesheet list in order.
fn load_css_with_imports(
  bundle : @assets.Bundle,
  css_path : String,
  seen : Map[String, Bool],
  depth : Int,
  out : Array[String],
) -> Unit {
  if depth > 4 || seen.contains(css_path) {
    return
  }
  seen.set(css_path, true)
  match bundle.get(css_path) {
    None => ()
    Some(css) => {
      let base_dir = dir_of_path(css_path)
      let own_buf = StringBuilder()
      let mut first = true
      for line_view in css.split("\n") {
        let line = line_view.to_owned()
        let trimmed = line.trim().to_owned()
        if trimmed.to_lower().has_prefix("@import ") {
          let rest = trimmed[8:].to_owned().trim().to_owned()
          let quoted = if rest.has_prefix("url(") {
            let inner = rest[4:].to_owned()
            match inner.find(")") {
              Some(rp) => inner[:rp].to_owned().trim().to_owned()
              None => rest
            }
          } else {
            rest
          }
          let imported_opt : String? = if quoted.has_prefix("\"") {
            let after = quoted[1:].to_owned()
            match after.find("\"") {
              Some(end_q) => Some(after[:end_q].to_owned())
              None => None
            }
          } else if quoted.has_prefix("'") {
            let after = quoted[1:].to_owned()
            match after.find("'") {
              Some(end_q) => Some(after[:end_q].to_owned())
              None => None
            }
          } else {
            None
          }
          match imported_opt {
            Some(href) => {
              let resolved = resolve_relative_asset(base_dir, href)
              load_css_with_imports(bundle, resolved, seen, depth + 1, out)
              continue
            }
            None => ()
          }
        }
        if !first {
          own_buf.write_char('\n')
        }
        first = false
        own_buf.write_string(line)
      }
      let own_css = own_buf.to_string()
      if own_css.trim().length() > 0 {
        out.push(own_css)
      }
    }
  }
}

///|
fn extract_attr_value(tag_text : String, attr_name : String) -> String? {
  let lower = tag_text.to_lower()
  let needle = attr_name.to_lower() + "="
  let mut search_from = 0
  while search_from < lower.length() {
    let slice = lower.exact_view(start=search_from).to_owned()
    match slice.find(needle) {
      None => return None
      Some(rel_idx) => {
        let idx = search_from + rel_idx
        let prev_ok = if idx == 0 {
          true
        } else {
          let prev = lower.exact_view(start=idx - 1, end=idx).to_owned()
          prev == " " || prev == "\t" || prev == "\n" || prev == "\r"
        }
        let val_start = idx + needle.length()
        if prev_ok && val_start < tag_text.length() {
          let rest = tag_text.exact_view(start=val_start).to_owned()
          if rest.has_prefix("\"") {
            let after_q = rest.exact_view(start=1).to_owned()
            match after_q.find("\"") {
              Some(end_q) =>
                return Some(after_q.exact_view(start=0, end=end_q).to_owned())
              None => return None
            }
          } else if rest.has_prefix("'") {
            let after_q = rest.exact_view(start=1).to_owned()
            match after_q.find("'") {
              Some(end_q) =>
                return Some(after_q.exact_view(start=0, end=end_q).to_owned())
              None => return None
            }
          } else {
            let buf = StringBuilder()
            for ch in rest {
              if ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r' || ch == '>' ||
                ch == '/' {
                break
              }
              buf.write_char(ch)
            }
            return Some(buf.to_string())
          }
        }
        search_from = val_start
      }
    }
  }
  None
}

///|
/// Strip `<script ...>...</script>` elements from body HTML so inline JS source
/// is never rendered as visible text nodes by Crater.
fn strip_script_elements(html : String) -> String {
  let lower = html.to_lower()
  let buf = StringBuilder()
  let mut pos = 0
  while pos < html.length() {
    let rem_lower = lower.exact_view(start=pos).to_owned()
    match rem_lower.find("<script") {
      None => {
        buf.write_string(html.exact_view(start=pos).to_owned())
        break
      }
      Some(rel_start) => {
        buf.write_string(html.exact_view(start=pos, end=pos + rel_start).to_owned())
        let tag_start = pos + rel_start
        let after_start = lower.exact_view(start=tag_start).to_owned()
        match after_start.find("</script>") {
          Some(rel_end) => pos = tag_start + rel_end + 9
          None => break
        }
      }
    }
  }
  buf.to_string()
}

///|
/// Extract `<link rel="stylesheet" href="...">`, `<script [type="module"] [src="..."]>`,
/// and `<body>...</body>` inner HTML (with `<script>` blocks stripped) from an HTML document.
fn parse_html_assets(html : String, html_path : String) -> ParsedHtmlAssets {
  let base_dir = dir_of_path(html_path)
  let stylesheets : Array[String] = []
  let scripts : Array[ScriptRef] = []
  let lower = html.to_lower()
  let mut pos = 0
  let mut inline_idx = 0
  while pos < html.length() {
    let rem = html.exact_view(start=pos).to_owned()
    match rem.find("<") {
      None => break
      Some(rel_lt) => {
        let lt = pos + rel_lt
        let after_lt = html.exact_view(start=lt).to_owned()
        match after_lt.find(">") {
          None => break
          Some(rel_gt) => {
            let tag_text = after_lt.exact_view(start=1, end=rel_gt).to_owned()
            let tag_lower = tag_text.trim().to_lower()
            let next_pos = lt + rel_gt + 1
            if tag_lower.has_prefix("link ") || tag_lower.has_prefix("link\t") ||
              tag_lower.has_prefix("link\n") {
              match extract_attr_value(tag_text, "rel") {
                Some(rel_val) =>
                  if rel_val.to_lower().contains("stylesheet") {
                    match extract_attr_value(tag_text, "href") {
                      Some(href) =>
                        stylesheets.push(resolve_relative_asset(base_dir, href))
                      None => ()
                    }
                  }
                None => ()
              }
              pos = next_pos
            } else if tag_lower == "script" ||
              tag_lower.has_prefix("script ") ||
              tag_lower.has_prefix("script\t") ||
              tag_lower.has_prefix("script\n") {
              let is_module = match extract_attr_value(tag_text, "type") {
                Some(t) => t.trim().to_lower() == "module"
                None => false
              }
              match extract_attr_value(tag_text, "src") {
                Some(src) => {
                  scripts.push({
                    path: resolve_relative_asset(base_dir, src),
                    is_module,
                    inline_code: "",
                  })
                  pos = next_pos
                }
                None => {
                  let rest_lower = lower.exact_view(start=next_pos).to_owned()
                  match rest_lower.find("</script>") {
                    Some(close_rel) => {
                      let code = html
                        .exact_view(start=next_pos, end=next_pos + close_rel)
                        .to_owned()
                        .trim()
                        .to_owned()
                      if code != "" {
                        inline_idx = inline_idx + 1
                        scripts.push({
                          path: html_path + "#inline-" + inline_idx.to_string(),
                          is_module,
                          inline_code: code,
                        })
                      }
                      pos = next_pos + close_rel + 9
                    }
                    None => pos = next_pos
                  }
                }
              }
            } else {
              pos = next_pos
            }
          }
        }
      }
    }
  }

  let raw_body_html = match lower.find("<body") {
    None => ""
    Some(body_open) => {
      let from_open = html.exact_view(start=body_open).to_owned()
      match from_open.find(">") {
        None => ""
        Some(open_end) => {
          let inner_start = body_open + open_end + 1
          let rest_lower = lower.exact_view(start=inner_start).to_owned()
          match rest_lower.find("</body>") {
            None => html.exact_view(start=inner_start).to_owned()
            Some(close_rel) =>
              html
                .exact_view(start=inner_start, end=inner_start + close_rel)
                .to_owned()
          }
        }
      }
    }
  }
  let body_html = strip_script_elements(raw_body_html)
  { stylesheets, scripts, body_html }
}
