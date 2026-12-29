///|
test "prepare_external_css preserves light theme vars against dark media and data-ds-dark-theme" {
  let window_material =
    #|:root {
    #|  --dsw-desktop-window-tint: color-mix(in srgb, rgb(255 255 255) 40%, transparent);
    #|}
    #|@media (prefers-color-scheme: dark) {
    #|  :root:not([data-ds-theme-source]) { --dsw-desktop-window-tint: color-mix(in srgb, rgb(24 25 28) 50%, transparent); }
    #|}
    #|body[data-ds-dark-theme] { --dsw-desktop-window-tint: color-mix(in srgb, rgb(24 25 28) 50%, transparent); }
  let welcome =
    #|body {
    #|  --dsw-alias-label-primary: #0f1115;
    #|  --dsw-alias-border-l2: #0000001a;
    #|  --welcome-tint: var(--dsw-desktop-window-tint);
    #|}
    #|@media (prefers-color-scheme: dark) {
    #|  body {
    #|    --dsw-alias-label-primary: #f9fafb;
    #|    --dsw-alias-border-l2: #ffffff1f;
    #|  }
    #|}
    #|#root {
    #|  background: var(--welcome-tint);
    #|  color: var(--dsw-alias-label-primary);
    #|  border-color: var(--dsw-alias-border-l2);
    #|}
    #|body:has([data-window-controls]) {
    #|  background-color: light-dark(#fff, #18191c);
    #|}
  let out = prepare_external_css([window_material, welcome], 600.0, 700.0)
  assert_eq(out.length(), 3)
  let prepared_welcome = out[2]
  // Must resolve to light-mode colors, NOT dark-mode overrides
  assert_true(prepared_welcome.contains("color: #0f1115;"))
  assert_true(!prepared_welcome.contains("#f9fafb"))
  // Must resolve color-mix(in srgb, rgb(255 255 255) 40%, transparent) -> rgba(255, 255, 255, 0.4)
  assert_true(prepared_welcome.contains("background: rgba(255, 255, 255, 0.4);"))
  // Must convert 8-digit hex #0000001a -> rgba(0, 0, 0, 0.102)
  assert_true(prepared_welcome.contains("border-color: rgba(0, 0, 0, 0.102);"))
  // Must resolve light-dark(#fff, #18191c) -> #fff
  assert_true(prepared_welcome.contains("background-color: #fff;"))
  // Must NOT mangle ID selectors like #root
  assert_true(prepared_welcome.contains("#root {"))
}

///|
test "normalize_css_colors converts space-separated rgb and 4-digit hex" {
  let css = "#box { color: rgb(15 17 21); background: rgb(255 255 255 / 50%); border-color: #0008; }"
  let out = normalize_css_colors(css)
  assert_true(out.contains("color: rgb(15, 17, 21);"))
  assert_true(out.contains("background: rgba(255, 255, 255, 0.5);"))
  assert_true(out.contains("border-color: rgba(0, 0, 0, 0.533);"))
  assert_true(out.has_prefix("#box {"))
}

///|
test "transparent color mixes keep all comma-separated RGB channels" {
  for rgb in ["rgb(221,40,60)", "rgb(221, 40, 60)", "rgb(221 40 60)"] {
    assert_eq(
      resolve_color_mix("color-mix(in srgb, " + rgb + " 75%, transparent)"),
      "rgba(221, 40, 60, 0.75)",
    )
    assert_eq(
      resolve_color_mix("color-mix(in srgb, transparent, " + rgb + " 75%)"),
      "rgba(221, 40, 60, 0.75)",
    )
  }
}

///|
test "color mix triplet shortcut does not discard alpha or percentage units" {
  for color in ["rgb(20,30,40,.5)", "rgb(20 30 40 / .5)", "rgb(10%, 20%, 30%)"] {
    let value = "color-mix(in srgb, " + color + " 75%, transparent)"
    assert_eq(resolve_color_mix(value), value)
  }
}
