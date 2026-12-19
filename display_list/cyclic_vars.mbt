///|
// Dependency edges include var() calls inside fallbacks, even when the
// fallback is not taken. Quoted strings are not dependencies.
fn variable_edges(value : String) -> Array[String] {
  let refs = []
  let mut i = 0
  while i < value.length() {
    if value[i] == '"' || value[i] == '\'' {
      let quote = value[i]
      i += 1
      while i < value.length() && value[i] != quote {
        if value[i] == '\\' { i += 1 }
        i += 1
      }
    } else if value[i:].has_prefix("var(") {
      i += 4
      let start = i
      while i < value.length() && value[i] != ',' && value[i] != ')' { i += 1 }
      let key = value[start:i].trim().to_owned()
      if key.has_prefix("--") { refs.push(key) }
    }
    i += 1
  }
  refs
}

///|
fn cyclic_names(graph : Map[String, Array[String]]) -> Map[String, Bool] {
  let invalid : Map[String, Bool] = Map([])
  let seen : Map[String, Int] = Map([])
  let low : Map[String, Int] = Map([])
  let active : Map[String, Bool] = Map([])
  let path : Array[String] = []
  // A strongly connected component can include multiple overlapping loops.
  fn walk(key : String, depth : Int) -> Unit {
    guard depth < 128 && graph.get(key) is Some(edges) else { return }
    let index = seen.length()
    seen[key] = index
    low[key] = index
    active[key] = true
    path.push(key)
    for next in edges {
      if !seen.contains(next) {
        walk(next, depth+1)
        if low.get(next) is Some(n) && n < low[key] { low[key] = n }
      } else if active.contains(next) && seen[next] < low[key] {
        low[key] = seen[next]
      }
    }
    if low[key] == index {
      let cycle = path.last() != Some(key) || edges.contains(key)
      while path.pop() is Some(name) {
        active.remove(name)
        if cycle { invalid[name] = true }
        if name == key { break }
      }
    }
  }
  graph.each(fn(key, _) { if !seen.contains(key) { walk(key, 0) } })
  invalid
}

///|
// Replace only whole var() expressions. Never splice quoted content,
// unbalanced functions or a list of several expressions into inline CSS.
fn cycle_fallback(raw : String, invalid : Map[String,Bool]) -> String? {
  if !raw.contains("var(") || raw.contains(";") || raw.contains("}") ||
     raw.contains("\"") || raw.contains("'") || raw.contains("\\") { return None }
  let original = raw.trim().to_owned()
  let mut value = original
  for _ in 0..<32 {
    guard value.has_prefix("var(") && value.has_suffix(")") && value.find(",") is Some(comma) &&
      invalid.contains(value[4:comma].trim().to_owned()) else { break }
    let mut depth = 0
    for i in (comma+1)..<(value.length()-1) {
      if value[i] == '(' { depth += 1 }
      if value[i] == ')' { depth -= 1 }
      if depth < 0 { return None }
    }
    if depth != 0 { return None }
    value = value[comma+1:value.length()-1].trim().to_owned()
  }
  if value == original || value == "" { None } else { Some(value) }
}

///|
// Only the winning declarations on the same element can form a cycle.
// Inherited values are already computed; overriding a name on a child
// must not revive an invalid variable inherited from its parent.
fn resolve_cyclic_vars(root : @html.Element, prepared : @renderer.PreparedRenderDocument, ctx : @renderer.RenderContext) -> @html.Element {
  let graph : Map[String, Array[String]] = Map([])
  fn collect(sheet : @css.Stylesheet) -> Unit {
    for rule in sheet.rules {
      for d in rule.declarations {
        if d.property.has_prefix("--") && d.value is Value(v) && v.contains("var(") {
          let edges = graph.get(d.property).unwrap_or([])
          edges.append(variable_edges(v))
          graph[d.property] = edges
        }
      }
    }
  }
  for sheet in prepared.stylesheets { collect(sheet) }
  fn scan(el : @html.Element) -> Unit {
    if el.style is Some(s) && s.contains("--") && s.contains("var(") {
      collect(@css.parse_stylesheet("*{" + s + "}"))
    }
    for child in el.children { if child is Element(e) { scan(e) } }
  }
  scan(root)
  if cyclic_names(graph).is_empty() { return root }
  let media = Some(@css.MediaEnvironment::with_color_scheme(ctx.viewport_width, ctx.viewport_height, ctx.color_scheme))
  fn visit(el : @html.Element, parent : @css.Element?, inherited : Map[String,Bool]) -> @html.Element {
    let mut sel = @css.Element::with_classes(el.tag, el.classes)
    if el.id is Some(id) { sel = sel.set_id(id) }
    if parent is Some(p) { sel = sel.set_parent(p) }
    el.attributes.each(fn(k,v) { sel = sel.set_attribute(k,v) })
    let mut style = el.style.unwrap_or("")
    let inline = if style == "" { [] } else {
      let sheet = @css.parse_stylesheet("*{" + style + "}")
      if sheet.rules is [rule] { rule.declarations } else { [] }
    }
    let rules = @css.cascade_element_indexed(sel, prepared.indexed_stylesheets, inline, media)
    let local_graph : Map[String, Array[String]] = Map([])
    let invalid = inherited.copy()
    for key in rules.properties() {
      if key.has_prefix("--") && rules.get_value(key) is Some(v) && v != "inherit" && v != "unset" {
        invalid.remove(key)
        if v.contains("var(") { local_graph[key] = variable_edges(v) }
      }
    }
    cyclic_names(local_graph).each(fn(k,_) { invalid[k] = true })
    if !invalid.is_empty() {
      for key in rules.properties() {
        if !invalid.contains(key) && rules.get_value(key) is Some(raw) && cycle_fallback(raw, invalid) is Some(value) {
          style += ";" + key + ":" + value
        }
      }
    }
    for i, child in el.children {
      if child is Element(e) { el.children[i] = Element(visit(e, Some(sel), invalid)) }
    }
    if style == el.style.unwrap_or("") { el } else { { ..el, style: Some(style) } }
  }
  visit(root, None, Map([]))
}
