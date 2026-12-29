///|
fn html_image(node : @node.Node) -> Bool {
  node.id == "img" || node.id.has_prefix("img#") || node.id.has_prefix("img.")
}

///|
/// Grid resolves the percentage in its track, then re-enters block layout
/// with the resolved size as the available space. For an automatic opposite
/// axis that applies the percentage twice. Reuse the measured definite axis
/// during the existing second pass. The other axis still uses the image
/// ratio and the normal alignment rules.
fn fix_grid_image_size(node : @node.Node, box : @core_layout.Layout) -> Bool {
  let s = node.style
  guard s.aspect_ratio is Some(ratio) && ratio > 0 && html_image(node) &&
    s.position is (Static | Relative) && s.writing_mode == HorizontalTb &&
    s.min_width is Auto && s.max_width is Auto && s.min_height is Auto &&
    s.max_height is Auto && box.width > 0 && box.height > 0 &&
    box.padding.left + box.padding.right + box.padding.top + box.padding.bottom +
    box.border.left + box.border.right + box.border.top + box.border.bottom == 0 else { return false }
  match (s.width, s.height) {
    (Percent(f), Auto) if f != 1 && box.height == box.width * f / ratio =>
      s.width = Length(box.width)
    (Auto, Percent(f)) if f != 1 && box.width == box.height * f * ratio =>
      s.height = Length(box.height)
    _ => return false
  }
  true
}
