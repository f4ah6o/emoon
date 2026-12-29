///|
// Outside decimal markers have no DOM node of their own. Preserve the
// attributes on the source elements and number the rendered children
// once. Each document revision gets its own map and width cache.
priv enum DecimalMarker {
  Counter(Int32?, Bool)
  Item(Int32?)
  Label(String, Double?)
}

///|
// HTML integer attributes use a signed decimal prefix. In particular,
// leading zeroes do not mean octal and a missing value is not zero.
fn list_integer(raw : String?) -> Int32? {
  guard raw is Some(value) else { return None }
  let mut i = 0
  while i < value.length() && value[i] is (' ' | '\t' | '\n' | '\r' | '\u{c}') {
    i += 1
  }
  let start = i
  if i < value.length() && value[i] is ('+' | '-') {
    i += 1
  }
  let digits = i
  while i < value.length() && value[i] >= '0' && value[i] <= '9' {
    i += 1
  }
  guard i > digits else { return None }
  let number = @string.parse_int(value[start:i], radix=10) catch {
    _ => return None
  }
  Some(number)
}

///|
fn collect_ordered_items(
  list : @html.Element,
  uid : (@html.Element) -> Int32,
  markers : Map[Int32, DecimalMarker],
) -> Unit {
  markers[uid(list)] = Counter(
    list_integer(list.attributes.get("start")),
    list.attributes.contains("reversed"),
  )
  for child in list.children {
    if child is Element(item) && item.tag == "li" {
      markers[uid(item)] = Item(list_integer(item.attributes.get("value")))
    }
  }
}

///|
fn number_ordered_items(
  node : @node.Node,
  markers : Map[Int32, DecimalMarker],
) -> Unit {
  guard node.dom_id is Some(uid) &&
    markers.get(uid) is Some(Counter(start, reversed)) else {
    return
  }
  let items = []
  for child in node.children {
    // A display:none element survives as an empty leaf, with its UID.
    // Neither it nor a display:contents wrapper creates an item box.
    if child.style.display is (None | Contents) {
      continue
    }
    if child.dom_id is Some(id) && markers.get(id) is Some(Item(value)) {
      items.push((id, value))
    }
  }
  let mut next = start.unwrap_or(if reversed { items.length() } else { 1 })
  for (id, value) in items {
    let number = value.unwrap_or(next)
    markers[id] = Label(number.to_string() + ".", None)
    next = if reversed {
      if number > -2147483648 {
        number - 1
      } else {
        number
      }
    } else if number < 2147483647 {
      number + 1
    } else {
      number
    }
  }
}

///|
// Reserve one trailing space between the number and content. Measure it
// with the marker itself so that the gap follows the selected font.
fn decimal_marker(
  leaf : @model.PaintNode,
  uid : Int32,
  markers : Map[Int32, DecimalMarker],
  horizontal_ltr : Bool,
) -> @model.PaintNode {
  guard markers.get(uid) is Some(Label(text, cached)) else { return leaf }
  if !horizontal_ltr {
    return { ..leaf, text: Some(text), }
  }
  let width = match cached {
    Some(n) => n
    None => {
      let p = leaf.paint
      let run = @utf8.encode(text + " ")
      let face = @utf8.encode(web_family(p.font_family, text))
      let weight = if p.is_bold && p.font_weight < 600 {
        700
      } else {
        p.font_weight.to_int()
      }
      let size = if p.font_size > 1.0 { p.font_size } else { 16.0 }
      let measured = web_measure(
        run,
        run.length(),
        face,
        face.length(),
        size,
        weight,
        -1,
        0,
        p.letter_spacing,
      )
      let n = if measured > 0 { measured } else { leaf.width }
      markers[uid] = Label(text, Some(n))
      n
    }
  }
  { ..leaf, x: -width, width, text: Some(text), }
}
