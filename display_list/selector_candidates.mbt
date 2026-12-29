///|
// These names describe one DOM at one stage of style resolution. Do not
// retain them with the parsed sheets, or across synthetic attribute changes.
priv struct SelectorNames {
  root : @html.Element
  classes : Map[String, Bool]
  attributes : Map[String, Bool]
  classes_only : Bool
  mut scanned : Bool
}

///|
fn SelectorNames::new(
  root : @html.Element,
  scrollbars? : Bool = false,
  classes_only? : Bool = false,
) -> SelectorNames {
  let attributes = Map([])
  if scrollbars { attributes["data-emoon-scrollbar"] = true }
  { root, classes: Map([]), attributes, classes_only, scanned: false }
}

///|
fn SelectorNames::scan(self : SelectorNames) -> Unit {
  if self.scanned { return }
  fn collect(el : @html.Element) -> Unit {
    for cls in el.classes { self.classes[cls] = true }
    if !self.classes_only {
      for key, _ in el.attributes { self.attributes[key] = true }
    }
    for child in el.children {
      if child is Element(e) { collect(e) }
    }
  }
  collect(self.root)
  self.scanned = true
}

///|
// Only required names can exclude an entire rule. A name inside a
// pseudo-class such as :not() or :is() need not occur in the document.
fn SelectorNames::excludes(
  self : SelectorNames,
  sel : @css.ComplexSelector,
) -> Bool {
  fn missing(part : @css.CompoundSelector) -> Bool {
    for sub in part.subclasses {
      match sub {
        Class(name) => {
          self.scan()
          if !self.classes.contains(name) { return true }
        }
        Attribute(attr) if !self.classes_only => {
          self.scan()
          if !self.attributes.contains(attr.name) { return true }
        }
        _ => ()
      }
    }
    false
  }
  missing(sel.head) || sel.tail.any(fn(step) { missing(step.selector) })
}

///|
// An indexed rule such as ".panel > *" or "[data-size]" still goes
// through the full selector matcher at every element. Skip it only when
// a required class or attribute name is missing from the entire input.
fn narrow_style_candidates(
  root : @html.Element,
  sheets : Array[@css.IndexedStylesheet],
  scrollbars? : Bool = false,
  classes_only? : Bool = false,
  sources? : Array[@css.Stylesheet] = [],
) -> Unit {
  let names = SelectorNames::new(root, scrollbars~, classes_only~)
  for i, sheet in sheets {
    let rules = sheet.stylesheet.rules
    // Class buckets are cheap at match time, but several earlier passes
    // inspect every declaration. Limit those passes to rules that could
    // apply. Later on only a universal candidate warrants reindexing.
    if classes_only {
      if !rules.any(fn(rule) { names.excludes(rule.selector) }) { continue }
    } else if !sheet.index.universal.any(fn(key) { names.excludes(rules[key].selector) }) {
      continue
    }
    // Each cascade owns its list of indexes. The entries (including the
    // original buckets) can be shared with a later DOM via ExternalSheets.
    // Preserve original rule objects, media constraints and source order.
    let subset = @css.Stylesheet::new(sheet.stylesheet.origin)
    for rule in rules {
      if !names.excludes(rule.selector) { subset.rules.push(rule) }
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
