///|
// An indexed rule such as ".panel > *" or "[data-size]" still goes
// through the full selector matcher at every element. Skip it only when
// a required class or attribute name is missing from the entire input.
// Do not infer anything from the arguments of :not(), :is(), :has(), etc.
fn narrow_style_candidates(
  root : @html.Element,
  sheets : Array[@css.IndexedStylesheet],
  scrollbars? : Bool = false,
  classes_only? : Bool = false,
  sources? : Array[@css.Stylesheet] = [],
) -> Unit {
  let classes : Map[String, Bool] = Map([])
  let attrs : Map[String, Bool] = Map([])
  if scrollbars { attrs["data-emoon-scrollbar"] = true }
  let mut scanned = false
  fn collect(el : @html.Element) -> Unit {
    for cls in el.classes { classes[cls] = true }
    if !classes_only {
      for key, _ in el.attributes { attrs[key] = true }
    }
    for child in el.children {
      if child is Element(e) { collect(e) }
    }
  }
  fn missing(part : @css.CompoundSelector) -> Bool {
    for sub in part.subclasses {
      if !scanned && (sub is Class(_) || (!classes_only && sub is Attribute(_))) {
        collect(root)
        scanned = true
      }
      match sub {
        Class(name) if !classes.contains(name) => return true
        Attribute(attr) if !classes_only && !attrs.contains(attr.name) => return true
        _ => ()
      }
    }
    false
  }
  fn impossible(sel : @css.ComplexSelector) -> Bool {
    missing(sel.head) || sel.tail.any(fn(step) { missing(step.selector) })
  }
  for i, sheet in sheets {
    let rules = sheet.stylesheet.rules
    // Class buckets are cheap at match time, but several earlier passes
    // inspect every declaration. Limit those passes to rules that could
    // apply. Later on only a universal candidate warrants reindexing.
    if classes_only {
      if !rules.any(fn(rule) { impossible(rule.selector) }) { continue }
    } else if !sheet.index.universal.any(fn(key) { impossible(rules[key].selector) }) {
      continue
    }
    // Each cascade owns its list of indexes. The entries (including the
    // original buckets) can be shared with a later DOM via ExternalSheets.
    // Preserve original rule objects, media constraints and source order.
    let subset = @css.Stylesheet::new(sheet.stylesheet.origin)
    for rule in rules {
      if !impossible(rule.selector) { subset.rules.push(rule) }
    }
    sheets[i] = @css.IndexedStylesheet::new(subset)
    // Inline flow and CSS counters query the source sheets separately.
    // Replace only the matching slot of this prepared document. The
    // external bundle and its lazy rule index still serve future DOMs.
    if i < sources.length() && physical_equal(sources[i], sheet.stylesheet) {
      sources[i] = subset
    }
  }
}
