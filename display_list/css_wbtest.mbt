///|
test "shared CSS resolves cross-sheet variables against the live viewport" {
  let layout = LiveDomLayout::new(400.0, 300.0)
  layout.set_document("<div id='probe'></div>", css=[
    ":root { --half: 50vw; --size: var(--half); }",
    "#probe { width: var(--size); height: 20vh; }",
  ])
  guard layout.get_bounding_client_rect("probe") is Some(box) else {
    fail("missing probe")
  }
  assert_eq(box.width, 200.0)
  assert_eq(box.height, 60.0)
}
