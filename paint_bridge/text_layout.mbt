///|
/// Horizontal text alignment resolved from CSS `text-align` rules.
#derive(Eq)
pub(all) enum TextAlignment {
  Left
  Center
  Right
}

///|
/// Parsed CSS `text-align` selector rule.
pub struct TextAlignRule {
  selector : String
  align : TextAlignment
}

///|
/// Context carrying parsed `text-align` rules and HTML `id -> classes` map
/// for accurate `text-align: center|right|left` inheritance across Crater PaintNodes.
pub struct TextLayoutContext {
  rules : Array[TextAlignRule]
  id_to_classes : Map[String, Array[String]]
}

///|
/// Parse a CSS `text-align` value into `TextAlignment`.
pub fn parse_text_align_value(raw : String) -> TextAlignment? {
  let v = raw.trim().to_owned().to_lower()
  if v.has_prefix("center") {
    Some(TextAlignment::Center)
  } else if v.has_prefix("right") || v.has_prefix("end") {
    Some(TextAlignment::Right)
  } else if v.has_prefix("left") || v.has_prefix("start") {
    Some(TextAlignment::Left)
  } else {
    None
  }
}

///|
/// Extract CSS rules declaring `text-align: ...` from external stylesheets.
pub fn extract_text_align_rules(
  external_css : Array[String],
) -> Array[TextAlignRule] {
  let out : Array[TextAlignRule] = []
  for css in external_css {
    let chars = css.to_array()
    let n = chars.length()
    let mut i = 0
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
      let sel_start = i
      while i < n && chars[i] != '{' && chars[i] != '}' {
        i = i + 1
      }
      if i >= n {
        break
      }
      if chars[i] == '}' {
        i = i + 1
        continue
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
      // Skip @media / @keyframes wrapper bodies that contain nested blocks
      if selector_raw.has_prefix("@") {
        continue
      }
      let mut found_align : TextAlignment? = None
      for decl_view in body.split(";") {
        let decl = decl_view.to_owned().trim().to_owned()
        match decl.find(":") {
          Some(colon) => {
            let prop = decl[:colon].to_owned().trim().to_owned().to_lower()
            if prop == "text-align" {
              let val = decl[colon + 1:].to_owned()
              match parse_text_align_value(val) {
                Some(a) => found_align = Some(a)
                None => ()
              }
            }
          }
          None => ()
        }
      }
      match found_align {
        Some(align) =>
          for part_view in selector_raw.split(",") {
            let part = part_view.to_owned().trim().to_owned()
            if part != "" {
              out.push({ selector: part, align })
            }
          }
        None => ()
      }
    }
  }
  out
}

///|
/// Build a `TextLayoutContext` from external CSS and the HTML `id -> classes` map.
pub fn build_text_layout_context(
  external_css : Array[String],
  id_to_classes : Map[String, Array[String]],
) -> TextLayoutContext {
  { rules: extract_text_align_rules(external_css), id_to_classes }
}

///|
fn extract_leaf_selector(sel : String) -> String {
  let mut leaf = sel.trim().to_owned()
  for tok_view in sel.split(" ") {
    let tok = tok_view.to_owned().trim().to_owned()
    if tok != "" && tok != ">" && tok != "+" && tok != "~" {
      leaf = tok
    }
  }
  leaf
}

///|
fn parse_nth_child_index(leaf : String) -> Int? {
  match leaf.find(":nth-child(") {
    Some(idx) => {
      let rest = leaf[idx + 11:].to_owned()
      match rest.find(")") {
        Some(end) => {
          let raw = rest[:end].to_owned().trim().to_owned()
          let mut acc = 0
          let mut any = false
          for ch in raw {
            if ch >= '0' && ch <= '9' {
              acc = acc * 10 + (ch.to_int() - '0'.to_int())
              any = true
            } else {
              return None
            }
          }
          if any {
            Some(acc)
          } else {
            None
          }
        }
        None => None
      }
    }
    None => None
  }
}

///|
fn node_has_class(
  raw_node_id : String,
  dom_id : String,
  id_to_classes : Map[String, Array[String]],
  cls_name : String,
) -> Bool {
  let parts = raw_node_id.split(".").to_array()
  for i = 1; i < parts.length(); i = i + 1 {
    if parts[i].to_owned() == cls_name {
      return true
    }
  }
  if dom_id != "" {
    match id_to_classes.get(dom_id) {
      Some(classes) =>
        for c in classes {
          if c == cls_name {
            return true
          }
        }
      None => ()
    }
  }
  false
}

///|
fn rule_matches_node(
  selector : String,
  tag : String,
  raw_node_id : String,
  dom_id : String,
  child_index_1based : Int,
  id_to_classes : Map[String, Array[String]],
) -> Bool {
  let leaf = extract_leaf_selector(selector)
  if leaf == "" {
    return false
  }
  // Handle `:nth-child(N)` (e.g., `.breaks > :nth-child(1)`)
  match parse_nth_child_index(leaf) {
    Some(n) => {
      if child_index_1based != n {
        return false
      }
      // If selector has a tag prefix before `:nth-child`, verify it too.
      match leaf.find(":nth-child(") {
        Some(pos) => {
          let prefix = leaf[:pos].to_owned().trim().to_owned()
          if prefix == "" || prefix == "*" {
            return tag == "div" || tag == "section" || tag == "main" || tag == "p"
          }
          if prefix.has_prefix(".") {
            return node_has_class(
              raw_node_id,
              dom_id,
              id_to_classes,
              prefix[1:].to_owned(),
            )
          }
          return prefix.to_lower() == tag.to_lower()
        }
        None => return false
      }
    }
    None => ()
  }
  // Strip pseudo-classes like `:hover`, `:first-child`
  let base = match leaf.find(":") {
    Some(colon) => leaf[:colon].to_owned()
    None => leaf
  }
  if base == "" || base == "*" {
    return false
  }
  if base.has_prefix("#") {
    return dom_id != "" && dom_id == base[1:].to_owned()
  }
  if base.has_prefix(".") {
    return node_has_class(
      raw_node_id,
      dom_id,
      id_to_classes,
      base[1:].to_owned(),
    )
  }
  // `tag.class` or `tag#id`
  match base.find(".") {
    Some(dot) => {
      let t = base[:dot].to_owned()
      let c = base[dot + 1:].to_owned()
      return t.to_lower() == tag.to_lower() &&
        node_has_class(raw_node_id, dom_id, id_to_classes, c)
    }
    None => ()
  }
  match base.find("#") {
    Some(hash) => {
      let t = base[:hash].to_owned()
      let id = base[hash + 1:].to_owned()
      return t.to_lower() == tag.to_lower() && dom_id == id
    }
    None => ()
  }
  base.to_lower() == tag.to_lower()
}

///|
/// Resolve the effective `TextAlignment` for a node, inheriting from its parent
/// unless an explicit CSS `text-align` rule matches the node.
pub fn TextLayoutContext::resolve_align(
  self : TextLayoutContext,
  tag : String,
  raw_node_id : String,
  dom_id : String,
  child_index_1based : Int,
  inherited : TextAlignment,
) -> TextAlignment {
  let mut result = inherited
  for rule in self.rules {
    if rule_matches_node(
      rule.selector,
      tag,
      raw_node_id,
      dom_id,
      child_index_1based,
      self.id_to_classes,
    ) {
      result = rule.align
    }
  }
  result
}

///|
/// Estimate the rendered pixel width of a single Unicode character at `font_size`.
fn approx_char_width(ch : Char, font_size : Double) -> Double {
  let cp = ch.to_int()
  if cp >= 0x1100 {
    // CJK / full-width characters
    font_size * 0.96
  } else if ch == ' ' {
    font_size * 0.28
  } else if ch == 'i' ||
            ch == 'l' ||
            ch == 'I' ||
            ch == '!' ||
            ch == '.' ||
            ch == ',' ||
            ch == ':' ||
            ch == ';' ||
            ch == '\'' ||
            ch == '|' {
    font_size * 0.28
  } else if ch == 'f' || ch == 'j' || ch == 'r' || ch == 't' {
    font_size * 0.36
  } else if ch == 'm' || ch == 'w' || ch == 'M' || ch == 'W' {
    font_size * 0.82
  } else if ch >= 'A' && ch <= 'Z' {
    font_size * 0.66
  } else {
    font_size * 0.54
  }
}

///|
/// Estimate the rendered pixel width of a string at `font_size`.
pub fn estimate_text_width(text : String, font_size : Double) -> Double {
  let mut total = 0.0
  for ch in text {
    total = total + approx_char_width(ch, font_size)
  }
  total
}

///|
/// Wrap a text string into multiple lines so each line fits within `max_width`
/// at `font_size`, breaking on whitespace boundaries and preserving explicit newlines.
pub fn wrap_text_lines(
  text : String,
  max_width : Double,
  font_size : Double,
) -> Array[String] {
  let trimmed = text.trim().to_owned()
  if trimmed == "" {
    return []
  }
  if max_width <= 0.0 || estimate_text_width(trimmed, font_size) <= max_width {
    return [trimmed]
  }
  let lines : Array[String] = []
  let space_w = approx_char_width(' ', font_size)
  for para_view in trimmed.split("\n") {
    let para = para_view.to_owned().trim().to_owned()
    if para == "" {
      continue
    }
    let mut current = ""
    let mut current_w = 0.0
    for word_view in para.split(" ") {
      let word = word_view.to_owned().trim().to_owned()
      if word == "" {
        continue
      }
      let word_w = estimate_text_width(word, font_size)
      if current == "" {
        current = word
        current_w = word_w
      } else if current_w + space_w + word_w <= max_width {
        current = current + " " + word
        current_w = current_w + space_w + word_w
      } else {
        lines.push(current)
        current = word
        current_w = word_w
      }
    }
    if current != "" {
      lines.push(current)
    }
  }
  if lines.is_empty() {
    [trimmed]
  } else {
    lines
  }
}
