///|
fn border_color_property(key : String) -> Bool {
  key
  is ("border"
  | "border-color"
  | "border-top"
  | "border-bottom"
  | "border-left"
  | "border-right"
  | "border-top-color"
  | "border-bottom-color"
  | "border-left-color"
  | "border-right-color")
}

///|
// The CSS parser maps unknown names to clear. Don't mistake a list of
// colors, a malformed hex value or a CSS-wide keyword for transparent.
fn simple_border_color(token : String) -> @values.Color? {
  let hex = token.has_prefix("#")
  if hex {
    guard token.length() is (4 | 5 | 7 | 9) &&
      token[1:].to_owned().to_array().all(c => c is ('0'..<='9' | 'a'..<='f')) else {
      return None
    }
  }
  guard @computed.parse_color(token).get_color() is Some(c) else { return None }
  if c.is_transparent() && token != "transparent" && !hex {
    return None
  }
  Some(c)
}

///|
// The shorthand parser splits on whitespace, including the spaces in
// rgba(1, 2, 3, .5). A scoped color-mix() can also survive until after
// the cascade. Resolve only the color component. Leave all widths, styles
// and unaffected colors to the layout engine.
fn border_value_color(
  value : String,
  vars : Map[String, String],
  standalone : Bool,
) -> @values.Color? {
  let resolved = @css_prepare.resolve_css_variables(value, vars)
    .trim()
    .to_owned()
  if resolved.contains("var(") {
    return None
  }
  let text = if resolved.contains("color-mix(") {
    guard resolved.contains("color-mix(in srgb,") else { return None }
    @css_prepare.resolve_color_mix(resolved)
  } else {
    resolved
  }
  if !text.contains("(") {
    if standalone {
      return simple_border_color(text.to_lower())
    }
    // A winning !important shorthand must also reset a lower-priority
    // side color. Leave unresolved and compound values to the engine.
    let mut found = None
    for
      raw in text
      .replace_all(old="\t", new=" ")
      .replace_all(old="\n", new=" ")
      .split(" ") {
      let name = raw.trim().to_owned().to_lower()
      if name.is_empty() || name is ("solid" | "none" | "hidden") {
        continue
      }
      if simple_border_color(name) is Some(c) {
        if found is Some(_) {
          return None
        }
        found = Some(c)
      }
    }
    return found
  }
  let start = match text.find("rgba(") {
    Some(i) => i
    None => {
      guard text.find("rgb(") is Some(i) else { return None }
      i
    }
  }
  guard text[start:].find(")") is Some(end) else { return None }
  let stop = start + end + 1
  // Do not extract a nested color from an unsupported function or
  // interpret a list of several side colors as a single color.
  if standalone && (start != 0 || stop != text.length()) {
    return None
  }
  if text[:start].contains("(") ||
    text[stop:].contains(")") ||
    text[:start].contains("#") ||
    text[stop:].contains("#") {
    return None
  }
  let token = text[start:stop].to_owned()
  @computed.parse_color(token).get_color()
}

///|
fn border_color_hints(
  rules : @css.CascadedValues,
  vars : Map[String, String],
) -> @values.Rect[@values.Color?]? {
  let cache : Map[(String, Bool), @values.Color?] = Map([])
  fn side(shorthand : String, longhand : String) -> @values.Color? {
    let mut winner = rules.get("border")
    for key in ["border-color", shorthand, longhand] {
      if rules.get(key) is Some(spec) &&
        !(winner is Some(prior) && prior.compare_precedence(spec) > 0) {
        winner = Some(spec)
      }
    }
    guard winner is Some({ property, value: Value(raw), .. }) else {
      return None
    }
    let key = (raw, property.has_suffix("-color"))
    if cache.get(key) is Some(color) {
      return color
    }
    let color = border_value_color(raw, vars, key.1)
    cache[key] = color
    color
  }
  let left = side("border-left", "border-left-color")
  let right = side("border-right", "border-right-color")
  let top = side("border-top", "border-top-color")
  let bottom = side("border-bottom", "border-bottom-color")
  if left is None && right is None && top is None && bottom is None {
    None
  } else {
    Some({ left, right, top, bottom, })
  }
}
