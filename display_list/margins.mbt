///|
// Crater's button UA fallback treats four Length(0) sides as an absent
// declaration. Preserve an explicit author reset as the equivalent 0% so
// it survives that check, without changing specificity or rule order.
fn normalize_box_edges(
  prepared : @renderer.PreparedRenderDocument,
  restore : Array[() -> Unit],
) -> Unit {
  for sheet in prepared.stylesheets {
    for rule in sheet.rules {
      for i, d in rule.declarations {
        // Snap CSS border widths at DPR 1 before Crater folds them into
        // content-box dimensions. Preserve color variables and style tokens.
        if d.property is ("border" | "border-width" | "border-top" | "border-bottom" |
          "border-left" | "border-right" | "border-top-width" | "border-bottom-width" |
          "border-left-width" | "border-right-width") && d.value is Value(raw) && raw.contains(".") {
          let parts = raw.split(" ").map(fn(p) {
            if p.has_suffix("px") && p.contains(".") {
              let px = @string.parse_double(p[:p.length()-2]) catch { _ => return p.to_owned() }
              if px > 0 { return (if px < 1 { 1 } else { px.to_int() }).to_string() + "px" }
            }
            p.to_owned()
          }).collect()
          restore.push(fn() { rule.declarations[i] = d })
          rule.declarations[i] = { ..d, value: Value(parts.join(" ")) }
        }
        if d.property is ("padding" | "padding-left" | "padding-right" | "padding-top" | "padding-bottom") &&
           d.value is Value(raw) && raw.trim() is ("0" | "0px" | "0 0" | "0 0 0" | "0 0 0 0") {
          restore.push(fn() { rule.declarations[i] = d })
          rule.declarations[i] = { ..d, value: Value("0%") }
        }
      }
    }
  }
}

///|
// Whitespace inside calc() is part of a single side. Do not split a
// top-level var(): it can expand to multiple components at computed time.
fn margin_components(raw : String) -> Array[String] {
  css_components(raw, calc_only=true)
}

///|
// Keep a complete CSS function together when splitting a shorthand.
fn css_components(raw : String, calc_only? : Bool = false) -> Array[String] {
  let parts = []
  let mut depth = 0
  let mut start = 0
  for i in 0..<raw.length() {
    match raw.get_char(i) {
      Some('(') => {
        if calc_only && depth == 0 && raw[start:i] != "calc" { return [] }
        depth += 1
      }
      Some(')') => {
        if depth == 0 { return [] }
        depth -= 1
      }
      Some(' ' | '\t' | '\n' | '\r') if depth == 0 => {
        if i > start { parts.push(raw[start:i].to_owned()) }
        start = i + 1
      }
      _ => ()
    }
  }
  if depth != 0 { return [] }
  if start < raw.length() { parts.push(raw[start:].to_owned()) }
  parts
}

///|
// Cascade each side before computing styles. Crater otherwise applies the
// winning shorthand after the longhands regardless of selector specificity.
fn expand_box_rules(
  prepared : @renderer.PreparedRenderDocument,
  restore : Array[() -> Unit],
) -> Unit {
  for sheet in prepared.stylesheets {
    for rule in sheet.rules {
      // The physical shorthands, both inline borders and the top/bottom
      // block pair do not depend on which horizontal edge is inline-start.
      // A direction hint anywhere in a sheet must not disable this cascade.
      if rule.declarations.any(fn(d) { d.property == "writing-mode" }) { return }
    }
  }
  for sheet in prepared.stylesheets {
    for rule in sheet.rules {
      let declarations = rule.declarations
      if !declarations.any(fn(d) { d.property is ("margin" | "margin-block" | "padding" | "border-inline") }) { continue }
      let orig = declarations.copy()
      restore.push(fn() {
        declarations.clear()
        declarations.append(orig)
      })
      declarations.clear()
      for d in orig {
        // Logical borders otherwise preserve the thickness but lose the
        // color (including transparent) when building the paint tree.
        if d.property == "border-inline" {
          declarations.push({ ..d, property: "border-left" })
          declarations.push({ ..d, property: "border-right" })
          continue
        }
        if d.property is ("margin" | "margin-block" | "padding") && d.value is Value(raw) {
          let parts = margin_components(raw)
          let block = d.property == "margin-block"
          let base = if block { "margin" } else { d.property }
          if parts.length() > 0 && parts.length() <= (if block { 2 } else { 4 }) {
            let top = parts[0]
            let right = parts.get(1).unwrap_or(top)
            let bottom = if block { right } else { parts.get(2).unwrap_or(top) }
            declarations.push({ ..d, property: base + "-top", value: Value(top) })
            declarations.push({ ..d, property: base + "-bottom", value: Value(bottom) })
            if !block {
              declarations.push({ ..d, property: base + "-left", value: Value(parts.get(3).unwrap_or(right)) })
              declarations.push({ ..d, property: base + "-right", value: Value(right) })
            }
            continue
          }
        }
        declarations.push(d)
      }
    }
  }
}
