///| Single SVG alpha masks scaled to an empty icon's background box.
/// Decode URL bytes once, before the same validation as other SVG sources.
fn mask_source(value : String) -> String? {
  guard value.length() <= 45000 && value.has_prefix("url(") && value.find(")") is Some(end) else { return None }
  let suffix = value[end+1:].trim().to_owned()
  if !(suffix is ("" | "no-repeat" | "center / 100% 100% no-repeat" | "center/100% 100% no-repeat" | "50%/100% 100% no-repeat alpha")) { return None }
  let mut src = value[4:end].trim().to_owned()
  if src.length() >= 2 && (src[0] == '\'' || src[0] == '"') && src[0] == src[src.length()-1] {
    src = src[1:src.length()-1].to_owned()
  }
  if is_svg_path(src) || src.has_prefix("data:image/svg+xml;base64,") { return Some(src) }
  guard src.has_prefix("data:image/svg+xml,") else { return None }
  let bytes = @utf8.encode(src)
  let buf : Array[Byte] = []
  fn digit(b : Byte) -> Int {
    let n = b.to_int()
    if n >= 48 && n <= 57 { n - 48 } else if n >= 65 && n <= 70 { n - 55 } else if n >= 97 && n <= 102 { n - 87 } else { -1 }
  }
  let mut i = 0
  while i < bytes.length() {
    if bytes[i] == 37 {
      guard i+2 < bytes.length() else { return None }
      let high = digit(bytes[i+1])
      let low = digit(bytes[i+2])
      guard high >= 0 && low >= 0 else { return None }
      buf.push((high*16+low).to_byte())
      i += 3
    } else {
      buf.push(bytes[i])
      i += 1
    }
  }
  let decoded = @utf8.decode(Bytes::from_array(buf)[:]) catch { _ => return None }
  Some(decoded)
}
