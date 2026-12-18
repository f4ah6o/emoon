///|
fn ascii_string(bytes : Bytes) -> String {
  @utf8.decode(bytes, ignore_bom=false) catch { _ => "" }
}

///|
/// Lowercase hex encoding used for the random128 portion and diagnostics.
pub fn hex_lower(bytes : Bytes) -> String {
  let digits = @utf8.encode("0123456789abcdef")
  let out : Array[Byte] = []
  for byte in bytes {
    let value = byte.to_int() & 0xFF
    out.push(digits[(value >> 4) & 0x0F])
    out.push(digits[value & 0x0F])
  }
  ascii_string(Bytes::from_array(out))
}

///|
fn name_is_lower_hex(byte : Byte) -> Bool {
  let value = byte.to_int()
  (value >= 0x30 && value <= 0x39) || (value >= 0x61 && value <= 0x66)
}

///|
/// True for exactly 64 lowercase hex characters, the only valid cache key.
pub fn is_cache_key(key : String) -> Bool {
  let bytes = @utf8.encode(key)
  if bytes.length() != 64 {
    return false
  }
  let mut index = 0
  while index < 64 {
    if !name_is_lower_hex(bytes[index]) {
      return false
    }
    index += 1
  }
  true
}

///|
/// Construct the staging directory name
/// `.tmp-<key>-<pid>-<random128>` with lowercase hex for the 128 random bits.
pub fn make_staging_name(key : String, pid : Int, random16 : Bytes) -> String {
  ".tmp-" + key + "-" + pid.to_string() + "-" + hex_lower(random16)
}

///|
/// Strict grammar check for stale staging cleanup:
/// `.tmp-<key>-<pid>-<random128>` where `<key>` is this exact 64-hex key,
/// `<pid>` is 1-10 decimal digits without a leading zero, and `<random128>`
/// is exactly 32 lowercase hex characters. Unrelated names never match.
pub fn is_staging_name_for_key(name : String, key : String) -> Bool {
  if !is_cache_key(key) {
    return false
  }
  let bytes = @utf8.encode(name)
  let key_bytes = @utf8.encode(key)
  let prefix_length = 5 + 64 + 1
  if bytes.length() < prefix_length + 1 + 1 + 32 {
    return false
  }
  let prefix = @utf8.encode(".tmp-")
  let mut index = 0
  while index < 5 {
    if bytes[index] != prefix[index] {
      return false
    }
    index += 1
  }
  index = 0
  while index < 64 {
    if bytes[5 + index] != key_bytes[index] {
      return false
    }
    index += 1
  }
  if bytes[69].to_int() != 0x2D {
    return false
  }
  let pid_start = 70
  if pid_start >= bytes.length() || bytes[pid_start].to_int() == 0x30 {
    return false
  }
  let mut position = pid_start
  let mut pid_length = 0
  while position < bytes.length() {
    let value = bytes[position].to_int()
    if value < 0x30 || value > 0x39 {
      break
    }
    pid_length += 1
    position += 1
  }
  if pid_length == 0 || pid_length > 10 {
    return false
  }
  if position >= bytes.length() || bytes[position].to_int() != 0x2D {
    return false
  }
  position += 1
  if bytes.length() - position != 32 {
    return false
  }
  while position < bytes.length() {
    if !name_is_lower_hex(bytes[position]) {
      return false
    }
    position += 1
  }
  true
}
