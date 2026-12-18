///|
/// Maximum representable UInt64 without importing another package.
let max_u64 : UInt64 = UInt64::lnot(0UL)

///|
fn checked_add_u64(a : UInt64, b : UInt64) -> UInt64? {
  if a > max_u64 - b {
    None
  } else {
    Some(a + b)
  }
}

///|
fn add_u64_or_overflow(a : UInt64, b : UInt64) -> UInt64 raise FormatError {
  match checked_add_u64(a, b) {
    Some(value) => value
    None => raise IntegerOverflow
  }
}

///|
fn read_u16_le(data : BytesView, offset : Int) -> UInt16 {
  (data[offset].to_uint() | (data[offset + 1].to_uint() << 8)).to_uint16()
}

///|
fn read_u32_le(data : BytesView, offset : Int) -> UInt32 {
  data[offset].to_uint() |
  (data[offset + 1].to_uint() << 8) |
  (data[offset + 2].to_uint() << 16) |
  (data[offset + 3].to_uint() << 24)
}

///|
fn read_u64_le(data : BytesView, offset : Int) -> UInt64 {
  let lo : UInt64 = read_u32_le(data, offset).to_uint64()
  let hi : UInt64 = read_u32_le(data, offset + 4).to_uint64()
  lo | (hi << 32)
}

///|
/// SHA-256 of exactly the bytes in `data`, using moonbitlang/x/crypto.
pub fn sha256_bytes(data : BytesView) -> Bytes {
  let digest = @crypto.sha256(data)
  Bytes::from_array(digest[:])
}

///|
/// Lowercase hex encoding of a SHA-256 digest (also the v2 cache-key form).
pub fn digest_to_hex(digest : BytesView) -> String {
  @crypto.bytes_to_hex_string(digest)
}

///|
/// SHA-256 of `data` as lowercase hex.
pub fn sha256_hex(data : BytesView) -> String {
  digest_to_hex(sha256_bytes(data))
}

///|
/// SHA-256 of the empty byte string. Also the required plaintext hash of an
/// empty regular file.
pub let sha256_empty : Bytes = b"\xe3\xb0\xc4\x42\x98\xfc\x1c\x14\x9a\xfb\xf4\xc8\x99\x6f\xb9\x24\x27\xae\x41\xe4\x64\x9b\x93\x4c\xa4\x95\x99\x1b\x78\x52\xb8\x55"

///|
fn check_digest(digest : Bytes) -> Unit raise FormatError {
  if digest.length() != 32 {
    raise DigestLengthInvalid
  }
}

///|
/// Unsigned bytewise lexicographic comparison.
fn compare_bytes(a : BytesView, b : BytesView) -> Int {
  let alen = a.length()
  let blen = b.length()
  let n = if alen < blen {
    alen
  } else {
    blen
  }
  let mut i = 0
  while i < n {
    let x = a[i].to_int()
    let y = b[i].to_int()
    if x < y {
      return -1
    }
    if x > y {
      return 1
    }
    i = i + 1
  }
  if alen < blen {
    -1
  } else if alen > blen {
    1
  } else {
    0
  }
}

///|
fn is_all_zero(data : BytesView, start : Int, end : Int) -> Bool {
  let mut i = start
  while i < end {
    if data[i].to_int() != 0 {
      return false
    }
    i = i + 1
  }
  true
}
