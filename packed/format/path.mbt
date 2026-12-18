///|
/// Path policy limits from the v2 design.
pub let max_path_len : Int = 4096

///|
pub let max_path_components : Int = 128

///|
pub let max_component_len : Int = 255

///|
/// Validate one v2 relative path from its exact wire bytes and return the
/// strict UTF-8 decoded String.
///
/// Rejects, in order: empty/oversized path, invalid UTF-8, absolute path,
/// trailing slash, empty/`.`/`..` components, component count/length limits,
/// NUL, ASCII controls (0x00..0x1F, 0x7F), backslash, and non-NFC spelling.
pub fn validate_path_bytes(path_utf8 : BytesView) -> String raise FormatError {
  let len = path_utf8.length()
  if len == 0 {
    raise PathEmpty
  }
  if len > max_path_len {
    raise PathTooLong
  }
  let decoded = @utf8.decode(path_utf8) catch {
    _ => raise PathInvalidUtf8
  }
  if path_utf8[0].to_int() == 0x2F {
    raise PathAbsolute
  }
  if path_utf8[len - 1].to_int() == 0x2F {
    raise PathTrailingSlash
  }
  let mut components = 0
  let mut component_start = 0
  let mut i = 0
  while i <= len {
    let at_end = i == len
    let is_separator = !at_end && path_utf8[i].to_int() == 0x2F
    if at_end || is_separator {
      let clen = i - component_start
      if clen == 0 {
        raise PathEmptyComponent
      }
      if clen > max_component_len {
        raise PathComponentTooLong
      }
      components = components + 1
      if components > max_path_components {
        raise PathTooManyComponents
      }
      if clen == 1 && path_utf8[component_start].to_int() == 0x2E {
        raise PathDotComponent
      }
      if clen == 2 &&
        path_utf8[component_start].to_int() == 0x2E &&
        path_utf8[component_start + 1].to_int() == 0x2E {
        raise PathDotComponent
      }
      let mut j = component_start
      while j < i {
        let b = path_utf8[j].to_int()
        if b == 0 {
          raise PathNulByte
        }
        if b < 0x20 || b == 0x7F {
          raise PathAsciiControl
        }
        if b == 0x5C {
          raise PathBackslash
        }
        j = j + 1
      }
      component_start = i + 1
    }
    i = i + 1
  }
  if !is_nfc(decoded) {
    raise PathNotNfc
  }
  decoded
}

///|
/// Validate a MoonBit String path using its UTF-8 encoding.
pub fn validate_path(path : String) -> Unit raise FormatError {
  let bytes = @utf8.encode(path)
  ignore(validate_path_bytes(bytes))
}
