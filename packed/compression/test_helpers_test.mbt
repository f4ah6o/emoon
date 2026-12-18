///|
/// Shared helpers for the packed/compression tests. All payloads are
/// deterministic and mirrored by `tools/gen_golden.py` (Python hashlib/zlib).
fn nibble(ch : Char) -> Int32 {
  let cp = ch.to_int()
  if cp >= 0x30 && cp <= 0x39 {
    cp - 0x30
  } else if cp >= 0x61 && cp <= 0x66 {
    cp - 0x57
  } else if cp >= 0x41 && cp <= 0x46 {
    cp - 0x37
  } else {
    abort("invalid hex digit")
  }
}

///|
fn from_hex(hex : String) -> Bytes {
  let chars = hex.to_array()
  if chars.length() % 2 != 0 {
    abort("odd-length hex string")
  }
  let out : Array[Byte] = []
  let mut i = 0
  while i < chars.length() {
    let hi = nibble(chars[i])
    let lo = nibble(chars[i + 1])
    out.push((hi * 16 + lo).to_byte())
    i = i + 2
  }
  Bytes::from_array(out)
}

///|
fn hex_of(data : BytesView) -> String {
  @compression.digest_to_hex(data)
}

///|
fn patch_byte(data : Bytes, index : Int32, value : Int32) -> Bytes {
  let arr = data.to_array()
  arr[index] = value.to_byte()
  Bytes::from_array(arr)
}

///|
fn flip_byte(data : Bytes, index : Int32) -> Bytes {
  let arr = data.to_array()
  arr[index] = (arr[index].to_int() ^ 0xFF).to_byte()
  Bytes::from_array(arr)
}

///|
fn concat_bytes(a : Bytes, b : Bytes) -> Bytes {
  let out : Array[Byte] = []
  for x in a {
    out.push(x)
  }
  for x in b {
    out.push(x)
  }
  Bytes::from_array(out)
}

///|
/// Deterministic pattern shared with tools/gen_golden.py: (i*37+11) & 0xFF.
fn pattern_bytes(length : Int32) -> Bytes {
  let out : Array[Byte] = []
  let mut i = 0
  while i < length {
    out.push(((i * 37 + 11) & 0xFF).to_byte())
    i = i + 1
  }
  Bytes::from_array(out)
}

///|
fn repeat_bytes(pattern : Bytes, count : Int32) -> Bytes {
  let out : Array[Byte] = []
  let mut i = 0
  while i < count {
    for b in pattern {
      out.push(b)
    }
    i = i + 1
  }
  Bytes::from_array(out)
}

///|
/// 37-byte line repeated 128 times = 4736 bytes (Python oracle: level-6 raw
/// DEFLATE is 69 bytes).
fn interop_text() -> Bytes {
  repeat_bytes(b"emoon packed v2 raw deflate interop\r\n", 128)
}

///|
/// Bytes 0..255 repeated 16 times = 4096 bytes (Python oracle: level-9 raw
/// DEFLATE is 309 bytes).
fn interop_binary() -> Bytes {
  let out : Array[Byte] = []
  let mut i = 0
  while i < 4096 {
    out.push((i & 0xFF).to_byte())
    i = i + 1
  }
  Bytes::from_array(out)
}

///|
fn interop_zeros(length : Int32) -> Bytes {
  Bytes::make(length, b'\x00')
}

///|
fn catch_compress_chunk(
  codec : @format.Codec,
  plaintext : BytesView,
  level : Int32,
) -> @compression.CompressionError? {
  try {
    ignore(@compression.compress_chunk(codec, plaintext, level~))
    None
  } catch {
    e => Some(e)
  }
}

///|
fn catch_compress_chunk_default(
  codec : @format.Codec,
  plaintext : BytesView,
) -> @compression.CompressionError? {
  try {
    ignore(@compression.compress_chunk(codec, plaintext))
    None
  } catch {
    e => Some(e)
  }
}

///|
fn catch_compress_chunk_best(
  plaintext : BytesView,
  level : Int32,
) -> @compression.CompressionError? {
  try {
    ignore(@compression.compress_chunk_best(plaintext, level~))
    None
  } catch {
    e => Some(e)
  }
}

///|
fn catch_compress_chunk_best_default(
  plaintext : BytesView,
) -> @compression.CompressionError? {
  try {
    ignore(@compression.compress_chunk_best(plaintext))
    None
  } catch {
    e => Some(e)
  }
}

///|
fn catch_decode_stored(
  codec : @format.Codec,
  stored : BytesView,
  expected_plaintext_length : Int32,
  max_output_bytes : Int32,
) -> @compression.CompressionError? {
  try {
    ignore(
      @compression.decode_stored(
        codec,
        stored,
        expected_plaintext_length,
        max_output_bytes~,
      ),
    )
    None
  } catch {
    e => Some(e)
  }
}

///|
fn catch_decode_stored_default(
  codec : @format.Codec,
  stored : BytesView,
  expected_plaintext_length : Int32,
) -> @compression.CompressionError? {
  try {
    ignore(@compression.decode_stored(codec, stored, expected_plaintext_length))
    None
  } catch {
    e => Some(e)
  }
}

///|
fn catch_decode_stored_byte(
  codec_byte : Byte,
  stored : BytesView,
  expected_plaintext_length : Int32,
) -> @compression.CompressionError? {
  try {
    ignore(
      @compression.decode_stored_byte(
        codec_byte, stored, expected_plaintext_length,
      ),
    )
    None
  } catch {
    e => Some(e)
  }
}

///|
fn catch_codec_from_byte(value : Byte) -> @compression.CompressionError? {
  try {
    ignore(@compression.codec_from_byte(value))
    None
  } catch {
    e => Some(e)
  }
}

///|
fn catch_encode_chunk(
  codec : @format.Codec,
  plaintext : BytesView,
  stored_offset : UInt64,
  level : Int32,
) -> @compression.CompressionError? {
  try {
    ignore(@compression.encode_chunk(codec, plaintext, stored_offset, level~))
    None
  } catch {
    e => Some(e)
  }
}

///|
fn catch_encode_chunk_default(
  codec : @format.Codec,
  plaintext : BytesView,
  stored_offset : UInt64,
) -> @compression.CompressionError? {
  try {
    ignore(@compression.encode_chunk(codec, plaintext, stored_offset))
    None
  } catch {
    e => Some(e)
  }
}

///|
fn catch_encode_chunk_best(
  plaintext : BytesView,
  stored_offset : UInt64,
  level : Int32,
) -> @compression.CompressionError? {
  try {
    ignore(@compression.encode_chunk_best(plaintext, stored_offset, level~))
    None
  } catch {
    e => Some(e)
  }
}

///|
fn catch_decode_chunk_verified(
  chunk : @format.Chunk,
  stored_bytes : BytesView,
  max_output_bytes : Int32,
) -> @compression.CompressionError? {
  try {
    ignore(
      @compression.decode_chunk_verified(chunk, stored_bytes, max_output_bytes~),
    )
    None
  } catch {
    e => Some(e)
  }
}

///|
fn catch_decode_chunk_verified_default(
  chunk : @format.Chunk,
  stored_bytes : BytesView,
) -> @compression.CompressionError? {
  try {
    ignore(@compression.decode_chunk_verified(chunk, stored_bytes))
    None
  } catch {
    e => Some(e)
  }
}

///|
fn catch_sha_update(
  hasher : @compression.Sha256,
  data : BytesView,
) -> @compression.CompressionError? {
  try {
    hasher.update(data)
    None
  } catch {
    e => Some(e)
  }
}

///|
fn catch_sha_finalize(
  hasher : @compression.Sha256,
) -> @compression.CompressionError? {
  try {
    ignore(hasher.finalize())
    None
  } catch {
    e => Some(e)
  }
}

///|
fn catch_sha_finalize_hex(
  hasher : @compression.Sha256,
) -> @compression.CompressionError? {
  try {
    ignore(hasher.finalize_hex())
    None
  } catch {
    e => Some(e)
  }
}

///|
fn catch_validate_manifest(manifest : @format.Manifest) -> @format.FormatError? {
  try {
    @format.validate_manifest(manifest)
    None
  } catch {
    e => Some(e)
  }
}
