///|
priv enum ButtonEdge {
  Native
  Outset(Bool)
}

///|
// The Linux theme reserves a two-pixel layout border but draws only one
// pixel at the outer edge. CSS outset borders keep both pixels.
fn button_paint(
  paint : @model.PaintProperties,
  edge : ButtonEdge,
) -> @model.PaintProperties {
  match edge {
    Native => {
      ..paint,
      border_top_width: 1, border_bottom_width: 1,
      border_left_width: 1, border_right_width: 1,
    }
    Outset(dark) => {
      let hi = if dark { @values.Color::rgb(255, 255, 255) } else {
        @values.Color::rgb(168, 168, 168)
      }
      let lo = if dark { @values.Color::rgb(171, 171, 171) } else {
        @values.Color::rgb(84, 84, 84)
      }
      {
        ..paint,
        border_top_color: hi, border_bottom_color: lo,
        border_left_color: hi, border_right_color: lo,
      }
    }
  }
}

///|
// Keep UA values below every author declaration, including shorthands,
// logical edges, media queries and inline styles.
fn button_property(name : String) -> Bool {
  name is ("all" | "color" | "appearance" | "-webkit-appearance" |
    "background" | "background-color" | "background-image" | "font" |
    "font-family" | "font-size" | "font-weight" | "line-height" | "width" |
    "height" | "box-sizing" | "text-align") ||
  name.has_prefix("border") || name.has_prefix("padding")
}

///|
fn button_defaults(
  el : @html.Element,
  props : @css.CascadedValues,
  rules : @css.CascadedValues,
  dark : Bool,
  disabled : Bool,
) -> (String, ButtonEdge?) {
  let keys = props.properties()
  let zero_padding = props.get_value("padding") is Some("0" | "0px" | "0 0" | "0 0 0" | "0 0 0 0") &&
    !keys.any(k => k.has_prefix("padding-"))
  if props.get("all") is Some(reset) {
    // An all:unset reset also removes the control's UA dimensions. Apply
    // only the fallback values still won by the reset in this cascade.
    guard props.get_value("all") is Some("unset") else { return ("", None) }
    fn wins(key : String) -> Bool {
      props.get(key) is Some(d) && d.compare_precedence(reset) >= 0
    }
    let mut style = ""
    if !wins("width") { style += ";width:auto" }
    if !wins("height") { style += ";height:auto" }
    if !wins("box-sizing") { style += ";box-sizing:content-box" }
    if zero_padding || !keys.any(k => k.has_prefix("padding") && wins(k)) { style += ";padding:0%" }
    if !keys.any(k => k.has_prefix("border") && wins(k)) { style += ";border:none" }
    if !keys.any(k => k.has_prefix("background") && wins(k)) { style += ";background:transparent" }
    if !wins("color") { style += ";color:inherit" }
    if !wins("text-align") { style += ";text-align:inherit" }
    if !keys.any(k => k.has_prefix("font") && wins(k)) {
      style += ";font:inherit"
    }
    return (style, None)
  }
  let border = keys.any(fn(k) {
    k == "border" || (k.has_prefix("border-") &&
      !k.has_suffix("radius") && k != "border-spacing" && k != "border-collapse")
  })
  let radius = keys.any(k => k.has_suffix("radius"))
  let bg = props.has("background") || props.has("background-color")
  let appearance = props.get_value("appearance").unwrap_or(
    props.get_value("-webkit-appearance").unwrap_or("auto"),
  )
  let native = !border && !radius && !bg && !props.has("background-image") &&
    appearance != "none"
  let hover = !disabled && el.attributes.contains("data-emoon-hover")
  let mut style = ""
  if !props.has("color") {
    style += if disabled {
      if dark { ";color:rgba(255,255,255,0.3)" } else { ";color:rgba(16,16,16,0.3)" }
    } else if dark { ";color:white" } else { ";color:black" }
  }
  if !rules.has("font") {
    if !rules.has("font-family") { style += ";font-family:Arial" }
    if !rules.has("font-size") {
      style += ";font-size:13.3333px"
      // The size fallback must not rescale a winning absolute line height.
      match rules.get_value("line-height") {
        Some(h) if h.has_suffix("px") && font_px(h, 0) is Some(n) && n >= 0 =>
          style += ";line-height:\{n}px"
        _ => ()
      }
    }
  }
  if !keys.any(k => k.has_prefix("padding")) {
    style += ";padding:1px 6px"
  } else if zero_padding {
    // An inline zero needs the same protection as a reset in a sheet.
    style += ";padding:0%"
  }
  if !bg || props.get_value("background-color").unwrap_or("").to_lower() == "buttonface" {
    let color = if dark {
      if disabled { "#363636" } else if native && hover { "#7b7b7b" } else { "#6b6b6b" }
    } else if disabled {
      if native { "rgba(216,216,216,0.44)" } else { "rgba(239,239,239,0.3)" }
    } else if native && hover { "#e5e5e5" } else { "#efefef" }
    style += ";background-color:" + color
  }
  let mut edge = None
  if !border {
    let color = if dark {
      if disabled { "#363636" } else if hover { "#7b7b7b" } else { "#6b6b6b" }
    } else if disabled { "rgba(118,118,118,0.3)" } else if hover {
      "#4f4f4f"
    } else { "#767676" }
    style += ";border:2px solid " + color
    if native {
      style += ";border-radius:2px"
      edge = Some(Native)
    } else if !disabled {
      edge = Some(Outset(dark))
    }
  } else if !props.has("border") && !keys.any(fn(k) {
    k.has_prefix("border-") && !k.has_suffix("radius") &&
    k != "border-color" && k != "border-style" && k != "border-width"
  }) {
    // Width, color and style longhands only reset their own component.
    if !props.has("border-width") && !(props.get_value("border-style") is Some("none" | "hidden")) {
      style += ";border-width:2px"
    }
    if !props.has("border-color") && !props.has("border-style") && !disabled {
      edge = Some(Outset(dark))
    }
  }
  (style, edge)
}
