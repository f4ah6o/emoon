///|
test "stable scrollbar centers children inside the reserved scrollport" {
  let layout = LiveDomLayout::new(1000.0, 200.0)
  layout.set_document(
    "<main><div id='seat'></div></main>",
    css=[
      "body{margin:0;--track:5px}::-webkit-scrollbar{width:var(--track);height:9px}",
      "main{display:flex;flex-direction:column;align-items:center;overflow-y:auto;scrollbar-gutter:stable;margin-right:2px}#seat{width:744px;height:24px}",
    ],
  )
  guard layout.get_bounding_client_rect("seat") is Some(seat) else { fail("missing seat") }
  assert_eq(seat.x, 124.5)
  assert_eq(seat.width, 744.0)
}

///|
test "gutter respects padding, both edges, scoped overrides and opt outs" {
  for (extra, x, width) in [
    ("", 3.0, 183.0),
    ("scrollbar-gutter:stable both-edges", 10.0, 176.0),
    ("scrollbar-gutter:auto", 3.0, 190.0),
    ("scrollbar-width:none", 3.0, 190.0),
    ("overflow:visible", 3.0, 190.0),
  ] {
    let layout = LiveDomLayout::new(200.0, 200.0)
    layout.set_document(
      "<main style='" + extra + "'><div id='inner'></div></main>",
      css=["body{margin:0}main{overflow:hidden;scrollbar-gutter:stable;padding:0 7px 0 3px;--size:7px}main::-webkit-scrollbar{width:var(--size)}::-webkit-scrollbar{width:4px}#inner{height:16px}"],
    )
    guard layout.get_bounding_client_rect("inner") is Some(inner) else { fail("missing child") }
    assert_eq(inner.x, x)
    assert_eq(inner.width, width)
  }
}

///|
test "scrollbar selector support excludes non-WebKit fallback" {
  let layout = LiveDomLayout::new(200.0, 200.0)
  layout.set_document(
    "<main><div id='inner'></div></main>",
    css=["body{margin:0;--size:5px}@supports not selector(::-webkit-scrollbar){body,body *{scrollbar-width:thin}}::-webkit-scrollbar{width:var(--size)}main{overflow:hidden auto;scrollbar-gutter:stable}#inner{height:16px}"],
  )
  guard layout.get_bounding_client_rect("inner") is Some(inner) else { fail("missing child") }
  assert_eq(inner.width, 195.0)
}

///|
test "auto reserves only for vertical overflow, scroll always reserves" {
  for (overflow, child, expected) in [
    ("auto", "height:40px", 200.0),
    ("auto", "height:41px", 195.0),
    ("auto", "height:30px;overflow:hidden", 200.0),
    ("auto", "height:30px;overflow:visible", 195.0),
    ("scroll", "height:16px", 195.0),
    ("hidden", "height:60px", 200.0),
  ] {
    let layout = LiveDomLayout::new(200.0, 200.0)
    layout.set_document(
      "<main><div id='inner' style='" + child + "'><div></div></div></main>",
      css=["body{margin:0}::-webkit-scrollbar{width:5px}main{height:40px;padding:3px 0;overflow-y:" + overflow + "}#inner[style*=overflow] div{height:80px}"],
    )
    guard layout.get_bounding_client_rect("inner") is Some(inner) else { fail("missing child") }
    assert_eq(inner.width, expected)
  }
}

///|
test "column flex auto gutter respects padding and scoped scrollbar visibility" {
  for (height, pseudo, expected) in [
    (40, "", 200.0),
    (41, "", 195.0),
    (41, "main::-webkit-scrollbar{display:none}", 200.0),
  ] {
    let layout = LiveDomLayout::new(200.0, 200.0)
    layout.set_document(
      "<main><div id='inner'></div></main>",
      css=["body{margin:0}::-webkit-scrollbar{width:5px}main{display:flex;flex-direction:column;height:40px;padding:3px 0;overflow:hidden auto}#inner{flex:none;height:\{height}px}" + pseudo],
    )
    guard layout.get_bounding_client_rect("inner") is Some(inner) else { fail("missing child") }
    assert_eq(inner.width, expected)
  }
}

///|
test "overflowing flex child with percentage descendants reflows once" {
  let layout = LiveDomLayout::new(320.0, 200.0)
  layout.set_document(
    "<main><section><div id='inner'></div></section></main>",
    css=[
      "body{margin:0}::-webkit-scrollbar{width:6px}main{display:flex;flex-direction:column;height:200px}",
      "section{display:flex;flex-direction:column;align-items:center;flex:1;min-height:0;padding:0 10px 20px;overflow:hidden auto}",
      "#inner{flex:none;height:190px;width:100%}",
    ],
  )
  guard layout.get_bounding_client_rect("inner") is Some(inner) else { fail("missing child") }
  assert_eq(inner.width, 294.0)
}

///|
test "clientWidth excludes border and reserved gutter but includes padding" {
  for (mode, height, expected) in [
    ("auto", 40, 196.0),
    ("auto", 41, 190.0),
    ("stable both-edges", 40, 184.0),
  ] {
    let layout = LiveDomLayout::new(200.0, 200.0)
    layout.set_document(
      "<main id='view'><div></div></main>",
      css=["body{margin:0}::-webkit-scrollbar{width:6px}main{border:2px solid;padding:0 8px;height:40px;overflow:auto;scrollbar-gutter:" + mode + "}div{height:\{height}px}"],
    )
    guard layout.get_bounding_client_rect("view") is Some(box) else { fail("missing scrollport") }
    assert_eq(box.width, 200.0)
    assert_eq(layout.client_width(box), expected)
  }
}

///|
test "dynamic custom property contributes to full-bleed width" {
  for (style, expected) in [("", 200.0), ("--extra:5px", 205.0)] {
    let layout = LiveDomLayout::new(200.0, 200.0)
    layout.set_document(
      "<main style='" + style + "'><div id='inner'></div></main>",
      css=["body{margin:0;--pad:20px}main{display:flex;flex-direction:column;align-items:center;padding:0 var(--pad)}#inner{align-self:flex-start;margin-inline:calc(-1 * var(--pad));box-sizing:border-box;max-width:none;width:calc(100% + 2 * var(--pad) + var(--extra,0px));height:20px}"],
    )
    guard layout.get_bounding_client_rect("inner") is Some(inner) else { fail("missing child") }
    assert_eq(inner.width, expected)
  }
}
