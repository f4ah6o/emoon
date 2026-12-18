///|
/// Shared helpers for the black-box format tests.
fn nibble(ch : Char) -> Int {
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
fn patch_byte(data : Bytes, index : Int, value : Int) -> Bytes {
  let arr = data.to_array()
  arr[index] = value.to_byte()
  Bytes::from_array(arr)
}

///|
fn flip_byte(data : Bytes, index : Int) -> Bytes {
  let arr = data.to_array()
  arr[index] = (arr[index].to_int() ^ 0xFF).to_byte()
  Bytes::from_array(arr)
}

///|
fn reseal_footer(bytes : Bytes) -> Bytes {
  let digest = @format.sha256_bytes(bytes[0:216])
  let arr = bytes.to_array()
  let mut i = 0
  while i < 32 {
    arr[216 + i] = digest[i]
    i = i + 1
  }
  Bytes::from_array(arr)
}

///|
fn patch_u16_le(data : Bytes, index : Int, value : UInt32) -> Bytes {
  let arr = data.to_array()
  let mut i = 0
  while i < 2 {
    arr[index + i] = ((value >> (i * 8)) & 0xFFU).to_byte()
    i = i + 1
  }
  Bytes::from_array(arr)
}

///|
fn patch_u32_le(data : Bytes, index : Int, value : UInt32) -> Bytes {
  let arr = data.to_array()
  let mut i = 0
  while i < 4 {
    arr[index + i] = ((value >> (i * 8)) & 0xFFU).to_byte()
    i = i + 1
  }
  Bytes::from_array(arr)
}

///|
fn patch_u64_le(data : Bytes, index : Int, value : UInt64) -> Bytes {
  let arr = data.to_array()
  let mut i = 0
  while i < 8 {
    arr[index + i] = ((value >> (i * 8)) & 0xFFUL).to_byte()
    i = i + 1
  }
  Bytes::from_array(arr)
}

///|
fn truncate_bytes(data : Bytes, len : Int) -> Bytes {
  let arr = data.to_array()
  let out : Array[Byte] = []
  let mut i = 0
  while i < len {
    out.push(arr[i])
    i = i + 1
  }
  Bytes::from_array(out)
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
fn digest_of(data : BytesView) -> Bytes {
  @format.sha256_bytes(data)
}

///|
fn catch_footer_decode(bytes : Bytes) -> @format.FormatError? {
  try {
    ignore(@format.decode_footer(bytes))
    None
  } catch {
    e => Some(e)
  }
}

///|
fn catch_manifest_decode(bytes : Bytes) -> @format.FormatError? {
  try {
    ignore(@format.decode_manifest(bytes))
    None
  } catch {
    e => Some(e)
  }
}

///|
fn catch_manifest_encode(manifest : @format.Manifest) -> @format.FormatError? {
  try {
    ignore(@format.encode_manifest(manifest))
    None
  } catch {
    e => Some(e)
  }
}

///|
fn catch_validate_manifest(
  manifest : @format.Manifest,
) -> @format.FormatError? {
  try {
    @format.validate_manifest(manifest)
    None
  } catch {
    e => Some(e)
  }
}

///|
fn catch_footer_encode(footer : @format.Footer) -> @format.FormatError? {
  try {
    ignore(@format.encode_footer(footer))
    None
  } catch {
    e => Some(e)
  }
}

///|
fn catch_metadata_decode(
  footer_bytes : Bytes,
  manifest_bytes : Bytes,
) -> @format.FormatError? {
  try {
    ignore(@format.decode_metadata(footer_bytes, manifest_bytes))
    None
  } catch {
    e => Some(e)
  }
}

///|
fn catch_footer_manifest(
  footer : @format.Footer,
  manifest : @format.Manifest,
) -> @format.FormatError? {
  try {
    @format.validate_footer_manifest(footer, manifest)
    None
  } catch {
    e => Some(e)
  }
}

///|
fn catch_validate_path_bytes(bytes : Bytes) -> @format.FormatError? {
  try {
    ignore(@format.validate_path_bytes(bytes))
    None
  } catch {
    e => Some(e)
  }
}

///|
fn catch_validate_path(path : String) -> @format.FormatError? {
  try {
    @format.validate_path(path)
    None
  } catch {
    e => Some(e)
  }
}

///|
fn catch_validate_extent(
  footer : @format.Footer,
  image_start : UInt64,
  carrier_size : UInt64,
) -> @format.FormatError? {
  try {
    @format.validate_image_extent(footer, image_start, carrier_size)
    None
  } catch {
    e => Some(e)
  }
}

///|
fn catch_chunk_stored(
  chunk : @format.Chunk,
  stored : Bytes,
) -> @format.FormatError? {
  try {
    @format.verify_chunk_stored(chunk, stored)
    None
  } catch {
    e => Some(e)
  }
}

///|
fn catch_chunk_plaintext(
  chunk : @format.Chunk,
  plaintext : Bytes,
) -> @format.FormatError? {
  try {
    @format.verify_chunk_plaintext(chunk, plaintext)
    None
  } catch {
    e => Some(e)
  }
}

///|
fn catch_entry_plaintext(
  entry : @format.Entry,
  plaintext : Bytes,
) -> @format.FormatError? {
  try {
    @format.verify_entry_plaintext(entry, plaintext)
    None
  } catch {
    e => Some(e)
  }
}

///|
fn catch_payload(
  footer : @format.Footer,
  payload : Bytes,
) -> @format.FormatError? {
  try {
    @format.verify_payload_sha256(footer, payload)
    None
  } catch {
    e => Some(e)
  }
}

///|
fn must_manifest_bytes(manifest : @format.Manifest) -> Bytes {
  try {
    @format.encode_manifest(manifest)
  } catch {
    _ => abort("manifest unexpectedly rejected")
  }
}

///|
fn must_footer_bytes(footer : @format.Footer) -> Bytes {
  try {
    @format.encode_footer(footer)
  } catch {
    _ => abort("footer unexpectedly rejected")
  }
}

///|
fn must_footer(
  payload_size : UInt64,
  manifest_size : UInt64,
  entry_count : UInt64,
  chunk_count : UInt64,
  payload_sha256 : Bytes,
  manifest_sha256 : Bytes,
) -> @format.Footer {
  try {
    @format.Footer::build(
      payload_size~,
      manifest_size~,
      entry_count~,
      chunk_count~,
      payload_sha256~,
      manifest_sha256~,
    )
  } catch {
    _ => abort("footer build unexpectedly rejected")
  }
}

///|
fn store_chunk_at(offset : UInt64, plaintext : Bytes) -> @format.Chunk {
  let h = digest_of(plaintext)
  @format.Chunk::new(
    codec=@format.Codec::Store,
    stored_offset=offset,
    stored_length=plaintext.length().to_uint64(),
    plaintext_length=plaintext.length().reinterpret_as_uint(),
    plaintext_sha256=h,
    stored_sha256=h,
  )
}

///|
fn synthetic_chunk(
  codec : @format.Codec,
  offset : UInt64,
  stored_length : UInt64,
  plaintext_length : UInt32,
  plain_marker : Byte,
  stored_marker : Byte,
) -> @format.Chunk {
  @format.Chunk::new(
    codec~,
    stored_offset=offset,
    stored_length~,
    plaintext_length~,
    plaintext_sha256=Bytes::make(32, plain_marker),
    stored_sha256=Bytes::make(32, stored_marker),
  )
}

///|
fn entry_for(
  path : String,
  plaintext : Bytes,
  first_chunk : UInt64,
  chunk_count : UInt64,
  executable : Bool,
) -> @format.Entry {
  @format.Entry::new(
    path~,
    executable~,
    plaintext_size=plaintext.length().to_uint64(),
    plaintext_sha256=digest_of(plaintext),
    first_chunk~,
    chunk_count~,
  )
}

///|
fn empty_entry(
  path : String,
  first_chunk : UInt64,
  chunk_count : UInt64,
) -> @format.Entry {
  @format.Entry::new(
    path~,
    plaintext_size=0UL,
    plaintext_sha256=@format.sha256_empty,
    first_chunk~,
    chunk_count~,
  )
}

///|
fn manifest_of_paths(paths : Array[String]) -> @format.Manifest {
  let entries : Array[@format.Entry] = []
  for path in paths {
    entries.push(empty_entry(path, 0UL, 0UL))
  }
  @format.Manifest::new(entries~, chunks=[])
}

///|
fn paths_encode_error(paths : Array[String]) -> @format.FormatError? {
  catch_manifest_encode(manifest_of_paths(paths))
}

///|
fn path_encode_error(path : String) -> @format.FormatError? {
  paths_encode_error([path])
}

///|
fn join_slash(parts : Array[String]) -> String {
  let out = StringBuilder()
  let mut i = 0
  while i < parts.length() {
    if i > 0 {
      out.write_char('/')
    }
    out.write_string(parts[i])
    i = i + 1
  }
  out.to_string()
}

///|
fn base_single_store_manifest() -> @format.Manifest {
  @format.Manifest::new(
    entries=[
      @format.Entry::new(
        path="a",
        plaintext_size=3UL,
        plaintext_sha256=digest_of(b"abc"),
        first_chunk=0UL,
        chunk_count=1UL,
      ),
    ],
    chunks=[store_chunk_at(0UL, b"abc")],
  )
}
