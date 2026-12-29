///|
test "out-of-viewport SVG supersamples are transparent, not neighboring pixels" {
  let img = @svg.Image::new(3, 2)
  img.set_pixel(0, 1, @svg.Color::black())
  img.set_pixel(2, 0, @svg.Color::black())
  assert_eq(img.get_pixel(3, 0).a, 0)
  assert_eq(img.get_pixel(0, 2).a, 0)
  assert_eq(img.get_pixel(-1, 1).a, 0)
  assert_eq(img.get_pixel(0, 1).a, 255)
}

///|
test "singular SVG viewport does not enter gradient inverse or mutate the paint server" {
  let raw =
    #|<svg viewBox="0 0 20 20" preserveAspectRatio="none"><defs>
    #|<linearGradient id="g" gradientUnits="userSpaceOnUse" x1="0" y1="0" x2="20" y2="0"><stop stop-color="red"/><stop offset="1" stop-color="blue"/></linearGradient>
    #|</defs><path d="M0 0H20V20H0Z" fill="url(#g)"/></svg>
  let doc = @svg.parse_svg_document(raw).unwrap()
  let shapes = doc.root.children.filter(fn(child) { !(child.shape is Group && child.children.is_empty()) })
  guard shapes is [path] && path.fill is PaintServerRef(_, _) else { fail("gradient fixture missing") }
  // A collapsed root is unsupported by the special inverse path.
  let singular = { ..doc, root: { ..doc.root, transform: @svg.Transform::scale(0, 1) } }
  let img = render_paths(singular, shapes, 40, 20, @svg.Transform::identity())
  assert_true(path.fill is PaintServerRef(_, _))
  assert_eq(img.get_pixel(20, 10).a, 0)
}
