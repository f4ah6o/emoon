///|
#borrow(text, family, out)
extern "C" fn web_line_boxes(
  text : Bytes,
  len : Int,
  family : Bytes,
  family_len : Int,
  size : Double,
  weight : Int,
  room : Double,
  out : FixedArray[Int],
  capacity : Int,
) -> Int = "emoon_web_line_boxes"

///|
priv struct WrappedText {
  inline_box : Bool
  lines : Array[WrappedLine]
}

///|
priv struct WrappedLine {
  text : String
  x : Double
  y : Double
  width : Double
  height : Double
}

///|
// The inline pass reserves the block height but keeps a single text leaf.
// Refine only already wrapped, ordinary horizontal lines. The source and
// paint trees must stay paired for probes, scroll bounds and hit testing.
fn shape_wrapped_inline(
  node : @node.Node,
  box : @core_layout.Layout,
  button : Bool,
  hints : TextLayoutHints,
) -> Bool {
  let p = node.style
  guard node.children is [child] && box.children is [line] &&
    line.height > p.line_height && p.line_height > 0 && line.id == child.id &&
    p.writing_mode == HorizontalTb && p.direction == Ltr &&
    p.text_align is (Start | Left | Center | End | Right) &&
    p.white_space == Normal && child.style.position == Static &&
    child.style.display == Inline && child.style.vertical_align == Baseline &&
    child.style.line_height == p.line_height && child.style.direction == Ltr &&
    child.style.writing_mode == HorizontalTb && child.style.white_space == Normal &&
    line.margin.top == 0 && line.margin.bottom == 0 &&
    line.margin.left == 0 && line.margin.right == 0 &&
    @linux_text.require_grayscale_raster() is Ok(_) else { return false }
  let wrapped = child.id != "#text"
  let (owner, leaf) = if wrapped {
    guard child.style.width is Auto && child.style.height is Auto &&
      line.padding.left + line.padding.right + line.padding.top + line.padding.bottom == 0 &&
      line.border.left + line.border.right + line.border.top + line.border.bottom == 0 &&
      child.children is [leaf] && line.children is [run] &&
      run.id == "#text" && run.height == line.height &&
      run.x == 0 && run.y == 0 else { return false }
    (child, leaf)
  } else {
    (node, child)
  }
  let s = leaf.style
  guard leaf.id == "#text" && leaf.measure is Some(_) && leaf.text is Some(text) &&
    s.white_space == Normal && s.line_height == p.line_height &&
    s.writing_mode == HorizontalTb && s.direction == Ltr &&
    s.font_family != "system-ui" && s.word_spacing == 0 && s.letter_spacing == 0 &&
    !hints.spaces_text(owner.dom_id) && !text.contains("\n") && !text.contains("\r") &&
    !text.contains("\t") && !text.contains("\u{ad}") else { return false }
  let left = box.border.left + box.padding.left
  let room = box.width - left - box.border.right - box.padding.right
  let family = web_family(s.font_family, text)
  let bytes = @utf8.encode(text)
  let face = @utf8.encode(family)
  let out = FixedArray::make(128, 0)
  let count = web_line_boxes(
    bytes, bytes.length(), face, face.length(), s.font_size, s.font_weight.to_int(),
    room, out, out.length(),
  )
  let lh = s.line_height
  guard count > 1 && count <= out.length() / 2 && (line.height - lh * count.to_double()).abs() < 0.001 else {
    return false
  }
  let mut longest = 0.0
  for i in 0..<count {
    longest = longest.max(out[2 * i + 1].to_double() / 64)
  }
  guard longest <= room else { return false }
  fn align(space : Double) -> Double {
    match p.text_align {
      Center => space / 2
      End | Right => space
      _ => 0.0
    }
  }
  // An inline wrapper's bounding rect excludes the half-leading of the
  // first and last line. Keep the original line height for each baseline.
  let (leading, height) = if wrapped {
    guard ink_measure("Hg", family, s.font_size, s.font_weight) is Some(font) else {
      return false
    }
    let (a, d) = font_edges(font)
    let h = a + d
    guard h > 0 && h <= lh else { return false }
    (((lh - h) / 2).floor(), line.height - lh + h)
  } else {
    (0.0, line.height)
  }
  let lines : Array[WrappedLine] = []
  let mut start = 0
  for i in 0..<count {
    let end = out[i * 2]
    guard end > start && end <= bytes.length() && out[i * 2 + 1] > 0 else {
      return false
    }
    let part = @utf8.decode(bytes[start:end]) catch { _ => return false }
    let width = out[i * 2 + 1].to_double() / 64
    lines.push({ text: part, x: align(longest - width), y: i.to_double() * lh,
      width, height: lh })
    start = end
  }
  guard start == bytes.length() else { return false }
  let top = box.border.top + box.padding.top
  let free = box.height - top - box.border.bottom - box.padding.bottom - line.height
  let offset = if button && free > 0 && line.y == top { free / 2 } else { 0.0 }
  let children = if wrapped {
    // Preserve the anonymous line boxes, including their leading, in
    // overflow calculations even though the inline rect is shorter.
    [{ ..line.children[0], y: -leading, width: longest }]
  } else {
    line.children
  }
  // The final half-leading precedes any bottom padding on the parent.
  // Keep it in the flow extent without expanding the inline border box.
  let margin = { ..line.margin, bottom: line.height - height - leading }
  box.children[0] = { ..line, x: left + align(room - longest), y: line.y + offset + leading,
    width: longest, height, children, margin }
  hints.wrapped[owner.uid] = { inline_box: wrapped, lines }
  true
}
