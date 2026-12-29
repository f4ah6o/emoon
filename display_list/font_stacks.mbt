///|
#borrow(name, out)
extern "C" fn web_local_family(
  name : Bytes,
  len : Int32,
  out : FixedArray[Byte],
  capacity : Int32,
) -> Int32 = "emoon_web_local_family"

///|
// Cache lookups only for this layout. A missing family and the generic
// system face may both load the same default font in Pango.
fn mapped_family(value : String, cache : Map[String, String]) -> String {
  let key = value.to_lower()
  if cache.get(key) is Some(family) {
    return family
  }
  let name = @utf8.encode(value)
  let out : FixedArray[Byte] = FixedArray::make(160, 0)
  let len = web_local_family(name, name.length(), out, out.length())
  let family = if len > 0 && len <= out.length() {
    @utf8.decode(Bytes::from_array(out[:len])[:]) catch {
      _ => ""
    }
  } else {
    ""
  }
  if cache.length() < 256 {
    cache[key] = family
  }
  family
}

///|
fn local_family(value : String, cache : Map[String, String]) -> String? {
  let lower = value.to_lower()
  let family = mapped_family(value, cache)
  if family.is_empty() {
    return None
  }
  if family.to_lower() == lower {
    return Some(family)
  }
  // Fontconfig substitutes metric-compatible fonts for the standard
  // web families. Other missing names must let the next candidate win.
  match lower {
    "arial"
    | "times new roman"
    | "courier new"
    | "system-ui"
    | "monospace"
    | "serif"
    | "sans-serif" => Some(family)
    "helvetica" => Some(mapped_family("Arial", cache))
    "courier" => Some(mapped_family("Courier New", cache))
    "times" => Some(mapped_family("Times New Roman", cache))
    _ => None
  }
}

///|
// Locate the family after an absolute CSS font size and optional line
// height. A slash and the following value may be separated by whitespace.
fn shorthand_families(value : String) -> String? {
  let mut rest = value[:].trim()
  while !rest.is_empty() {
    let word = font_leading_token(rest)
    if word.is_empty() {
      break
    }
    let size = word.split("/").next().unwrap_or("").to_owned()
    if font_px(size, 0) is Some(px) && px > 0 {
      rest = rest[size.length():].trim()
      if rest.has_prefix("/") {
        rest = rest[1:].trim()
        let leading = font_leading_token(rest)
        if leading.is_empty() {
          return None
        }
        rest = rest[leading.length():].trim()
      }
      if rest.is_empty() {
        return None
      }
      return Some(rest.to_owned())
    }
    rest = rest[word.length():].trim()
  }
  None
}

///|
// The underlying style parser retains only the first family, even when
// it is not installed. Keep CSS order and quoted commas. Do not turn
// unsupported syntax into an arbitrary font choice.
fn web_family_stack(
  value : String,
  available : Map[String, String],
  reset~ : Bool = false,
) -> String? {
  guard value.length() <= 2048 &&
    (reset || value.contains(",")) &&
    !value.contains("\\") &&
    !value.contains("var(") &&
    @linux_text.require_grayscale_raster() is Ok(_) else {
    return None
  }
  let mut rest = value[:].trim()
  let families : Array[String] = []
  let mut bytes = 0
  while !rest.is_empty() {
    let quoted = rest[0] == '"' || rest[0] == '\''
    let family = if quoted {
      let quote = if rest[0] == '"' { "\"" } else { "'" }
      guard rest[1:].find(quote) is Some(end) else { return None }
      let name = rest[1:end + 1].to_owned()
      rest = rest[end + 2:].trim()
      name
    } else {
      let end = rest.find(",").unwrap_or(rest.length())
      let name = rest[:end].trim().to_owned()
      rest = rest[end:]
      guard !name.contains("'") && !name.contains("\"") else { return None }
      name
      .replace_all(old="\t", new=" ")
      .replace_all(old="\n", new=" ")
      .split(" ")
      .filter(word => !word.is_empty())
      .map(word => word.to_owned())
      .to_array()
      .join(" ")
    }
    if family.is_empty() || (!rest.is_empty() && rest[0] != ',') {
      return None
    }
    let lower = family.to_lower()
    let generic = !quoted && lower is ("sans-serif" | "serif" | "monospace")
    let candidate = if generic {
      // Use the same generic defaults as single-family declarations.
      if families.is_empty() && rest.is_empty() {
        return Some(lower)
      }
      Some(web_family(lower, ""))
    } else if !family.contains(",") && family.length() <= 160 {
      // Quoted generic names use the literal Fontconfig lookup. On
      // Linux, "serif" can resolve to a different face than CSS serif.
      local_family(family, available)
    } else {
      None
    }
    if candidate is Some(name) && !name.is_empty() && !families.contains(name) {
      // Bound the list for web_layout and leave room for CJK fallback.
      bytes += @utf8.encode(name).length() + 1
      if bytes > 185 {
        break
      }
      families.push(name)
    }
    if rest.is_empty() {
      break
    }
    rest = rest[1:].trim()
    if rest.is_empty() {
      return None
    }
  }
  if !families.is_empty() {
    return Some(families.join(","))
  }
  if !value.trim().is_empty() && !mapped_family("serif", available).is_empty() {
    Some("serif")
  } else {
    None
  }
}
