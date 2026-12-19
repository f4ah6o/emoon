///|
test "gpui.mbt adapter preserves Crater corners, images, and styled text" {
  let html =
    #|<div style="width:120px;height:65px;background:#112233;border:2px solid white;border-radius:8px">
    #|<button style="font-family:Helvetica;font-weight:700;">表示</button>
    #|<svg width="12" height="12" viewBox="0 0 12 12"><rect width="12" height="12" fill="red"/></svg>
    #|<svg width="12" height="12" viewBox="0 0 12 12"><rect width="12" height="12" fill="red"/></svg>
    #|</div>
  let layout = @display_list.LiveDomLayout::new(180.0, 85.0)
  layout.set_document(html)
  let prepared = convert_scene(layout.ensure_layout(), 180.0, 85.0, 1.0).unwrap()
  let items = prepared.snapshot.items()
  assert_true(
    items.any(fn(item) {
      item is @scene.PaintItem(shape=@scene.RoundedQuad(radius=8.0, ..), ..)
    }),
  )
  assert_true(
    items.any(fn(item) {
      item is @scene.PaintItem(shape=@scene.RoundedBorder(radius=8.0, ..), ..)
    }),
  )
  assert_true(
    items.any(fn(item) {
      item
      is @scene.StyledTextRunItem(
        text="表示",
        font_family="helvetica",
        font_weight=700,
        ..
      )
    }),
  )
  assert_eq(items.filter(fn(item) { item is @scene.ImageItem(..) }).length(), 2)
  assert_true(prepared.images.length() >= 1 && prepared.images.length() <= 2)
  for image in prepared.images {
    assert_eq(image.rgba.length(), image.width * image.height * 4)
    assert_true(image.rgba.length() > 0)
  }
}

///|
test "gpui.mbt normalizes common macOS CSS aliases and quoted first font" {
  assert_eq(preferred_font("\"Helvetica Neue\", sans-serif"), "Helvetica Neue")
  assert_eq(preferred_font("-apple-system, sans-serif"), "sans")
  assert_eq(preferred_font("ui-monospace, monospace"), "Menlo")
}
