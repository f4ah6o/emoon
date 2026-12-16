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
/// Parsed CSS `font-weight` selector rule (numeric 100..900).
pub struct FontWeightRule {
  selector : String
  weight : Int
}

///|
/// Parsed CSS `line-height` selector rule (unitless multiplier relative to font-size).
pub struct LineHeightRule {
  selector : String
  factor : Double
}

///|
/// Context carrying parsed `text-align`, `font-weight`, and `line-height` rules
/// plus the HTML `id -> classes` map for accurate inheritance across Crater PaintNodes.
pub struct TextLayoutContext {
  rules : Array[TextAlignRule]
  weight_rules : Array[FontWeightRule]
  line_height_rules : Array[LineHeightRule]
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
/// Parse a CSS `font-weight` value into a numeric weight (100..900).
pub fn parse_font_weight_value(raw : String) -> Int? {
  let v = raw.trim().to_owned().to_lower()
  if v.has_prefix("lighter") || v.has_prefix("light") {
    return Some(300)
  }
  if v.has_prefix("normal") {
    return Some(400)
  }
  if v.has_prefix("bold") {
    return Some(700)
  }
  let mut acc = 0
  let mut any = false
  for ch in v {
    if ch >= '0' && ch <= '9' {
      acc = acc * 10 + (ch.to_int() - '0'.to_int())
      any = true
    } else if any {
      break
    } else {
      return None
    }
  }
  if any && acc >= 100 && acc <= 900 {
    Some(acc)
  } else {
    None
  }
}

///|
/// Parse a CSS `line-height` value into a unitless multiplier (e.g. `1.4` or `1.4em`).
pub fn parse_line_height_value(raw : String) -> Double? {
  let v = raw.trim().to_owned().to_lower()
  if v == "" || v == "normal" {
    return None
  }
  // Ignore px/rem/% values here; only accept unitless numbers or `em`
  if v.has_suffix("px") || v.has_suffix("rem") || v.has_suffix("%") {
    return None
  }
  let clean = if v.has_suffix("em") {
    v[:v.length() - 2].to_owned().trim().to_owned()
  } else {
    v
  }
  let mut val = 0.0
  let mut has_dot = false
  let mut frac = 0.1
  let mut any = false
  for ch in clean {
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
  if any && val >= 0.8 && val <= 3.0 {
    Some(val)
  } else {
    None
  }
}

///|
/// Extract CSS rules declaring `text-align: ...` from external stylesheets.
pub fn extract_text_align_rules(
  external_css : Array[String],
) -> Array[TextAlignRule] {
  let ctx = build_text_layout_context(external_css, Map([]))
  ctx.rules
}

///|
/// Build a `TextLayoutContext` from external CSS and the HTML `id -> classes` map,
/// extracting `text-align`, `font-weight`, and `line-height` rules in a single pass.
pub fn build_text_layout_context(
  external_css : Array[String],
  id_to_classes : Map[String, Array[String]],
) -> TextLayoutContext {
  let rules : Array[TextAlignRule] = []
  let weight_rules : Array[FontWeightRule] = []
  let line_height_rules : Array[LineHeightRule] = []
  for css in external_css {
    let chars = css.to_array()
    let n = chars.length()
    let mut i = 0
    while i < n {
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
      if selector_raw.has_prefix("@") {
        continue
      }
      let mut found_align : TextAlignment? = None
      let mut found_weight : Int? = None
      let mut found_lh : Double? = None
      for decl_view in body.split(";") {
        let decl = decl_view.to_owned().trim().to_owned()
        match decl.find(":") {
          Some(colon) => {
            let prop = decl[:colon].to_owned().trim().to_owned().to_lower()
            let val = decl[colon + 1:].to_owned()
            if prop == "text-align" {
              match parse_text_align_value(val) {
                Some(a) => found_align = Some(a)
                None => ()
              }
            } else if prop == "font-weight" {
              match parse_font_weight_value(val) {
                Some(w) => found_weight = Some(w)
                None => ()
              }
            } else if prop == "line-height" {
              match parse_line_height_value(val) {
                Some(lh) => found_lh = Some(lh)
                None => ()
              }
            }
          }
          None => ()
        }
      }
      if found_align is Some(_) || found_weight is Some(_) || found_lh is Some(_) {
        for part_view in selector_raw.split(",") {
          let part = part_view.to_owned().trim().to_owned()
          if part == "" {
            continue
          }
          match found_align {
            Some(align) => rules.push({ selector: part, align })
            None => ()
          }
          match found_weight {
            Some(weight) => weight_rules.push({ selector: part, weight })
            None => ()
          }
          match found_lh {
            Some(factor) => line_height_rules.push({ selector: part, factor })
            None => ()
          }
        }
      }
    }
  }
  { rules, weight_rules, line_height_rules, id_to_classes }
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
  // Handle Svelte-style compound class selectors `.foo.svelte-xxx.svelte-xxx`
  if base.has_prefix(".") {
    let classes = base[1:].to_owned().split(".").to_array()
    for c_view in classes {
      let c = c_view.to_owned()
      if c != "" && !node_has_class(raw_node_id, dom_id, id_to_classes, c) {
        return false
      }
    }
    return classes.length() > 0
  }
  if base.has_prefix("#") {
    match base.find(".") {
      Some(dot) => {
        let id = base[1:dot].to_owned()
        if dom_id != id {
          return false
        }
        let classes = base[dot + 1:].to_owned().split(".").to_array()
        for c_view in classes {
          let c = c_view.to_owned()
          if c != "" && !node_has_class(raw_node_id, dom_id, id_to_classes, c) {
            return false
          }
        }
        return true
      }
      None => return dom_id != "" && dom_id == base[1:].to_owned()
    }
  }
  // `tag.class1.class2` or `tag#id`
  match base.find(".") {
    Some(dot) => {
      let t = base[:dot].to_owned()
      if t.to_lower() != tag.to_lower() {
        return false
      }
      let classes = base[dot + 1:].to_owned().split(".").to_array()
      for c_view in classes {
        let c = c_view.to_owned()
        if c != "" && !node_has_class(raw_node_id, dom_id, id_to_classes, c) {
          return false
        }
      }
      return true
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
/// Resolve the effective numeric CSS `font-weight` (100..900) for a node,
/// inheriting from its parent unless an explicit rule or heading tag applies.
pub fn TextLayoutContext::resolve_font_weight(
  self : TextLayoutContext,
  tag : String,
  raw_node_id : String,
  dom_id : String,
  child_index_1based : Int,
  inherited : Int,
) -> Int {
  let lower_tag = tag.to_lower()
  let mut result = if lower_tag == "h1" ||
                      lower_tag == "h2" ||
                      lower_tag == "h3" ||
                      lower_tag == "h4" ||
                      lower_tag == "strong" ||
                      lower_tag == "b" {
    700
  } else {
    inherited
  }
  for rule in self.weight_rules {
    if rule_matches_node(
      rule.selector,
      tag,
      raw_node_id,
      dom_id,
      child_index_1based,
      self.id_to_classes,
    ) {
      result = rule.weight
    }
  }
  result
}

///|
/// Resolve the effective unitless `line-height` multiplier for a node.
pub fn TextLayoutContext::resolve_line_height(
  self : TextLayoutContext,
  tag : String,
  raw_node_id : String,
  dom_id : String,
  child_index_1based : Int,
  inherited : Double,
) -> Double {
  let mut result = inherited
  for rule in self.line_height_rules {
    if rule_matches_node(
      rule.selector,
      tag,
      raw_node_id,
      dom_id,
      child_index_1based,
      self.id_to_classes,
    ) {
      result = rule.factor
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
