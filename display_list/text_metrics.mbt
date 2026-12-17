///|
#borrow(text, family)
extern "C" fn measure_run(text : Bytes, len : Int, family : Bytes, family_len : Int, size : Double, weight : Double, width : Double) -> Int = "emoon_measure_run"

///|
// Override only horizontal text leaves. Avoid global renderer hooks so that
// vertical text and unsupported platforms keep the original measure closure.
fn measure_system_text(node : @node.Node) -> @node.Node {
  let s = node.style
  guard node.text is Some(text) && node.measure is Some(original) else { return node }
  if s.writing_mode != HorizontalTb || text.trim().is_empty() || s.line_height <= 0 ||
      s.letter_spacing != 0 || s.word_spacing != 0 { return node }
  let bytes = @utf8.encode(text)
  let family = @utf8.encode(s.font_family)
  fn metric(width : Double) -> Double {
    measure_run(bytes, bytes.length(), family, family.length(), s.font_size, s.font_weight, width).to_double()
  }
  let advance = metric(-1.0)
  if advance < 0 { return node }
  let nowrap = s.white_space == Nowrap || s.white_space == Pre
  let longest = if nowrap { advance } else { metric(0.0) }
  let minimum = (original.func)(0.0, 0.0).min_height
  let cache : Map[Double, Double] = {}
  let measured = @node.Node::with_uid_and_measure(node.id, node.uid, s, node.children, Some({
    func: fn(width, _) {
      let height = if nowrap || width <= 0 || width >= advance { minimum } else {
        match cache.get(width) {
          Some(h) => h
          None => {
            let h = metric(width) * s.line_height
            cache[width] = h
            h
          }
        }
      }
      { min_width: longest, max_width: advance, min_height: minimum, max_height: height }
    },
  }), node.text, src=node.src)
  measured.set_dom_id(node.dom_id)
  measured
}
