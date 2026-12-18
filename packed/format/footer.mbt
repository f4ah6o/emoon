///|
/// Fixed footer size and the prefix of the footer covered by footer_sha256.
pub let footer_size : Int = 256

///|
pub let footer_hashed_size : Int = 216

///|
pub let format_version : UInt16 = 2

///|
/// Implementation limits from the v2 design.
pub let manifest_size_limit : UInt64 = 268435456UL

///|
pub let max_entry_count : UInt64 = 1000000UL

///|
pub let max_chunk_count : UInt64 = 1048576UL

///|
/// Fixed magic strings.
pub let footer_magic_start : Bytes = b"EMOONPK2"

///|
pub let footer_magic_end : Bytes = b"2KPNOOME"

///|
pub let manifest_magic : Bytes = b"EMANIF02"

///|
/// Decoded v2 footer. All fixed magic/version/length/flag/reserved fields were
/// checked during decoding and are emitted canonically by `encode_footer`.
///
/// `footer_sha256` is the digest found in / produced for footer bytes
/// `[0,216)`. `encode_footer` always regenerates it from the other fields.
#derive(Eq, Debug)
pub(all) struct Footer {
  payload_offset : UInt64
  payload_size : UInt64
  manifest_offset : UInt64
  manifest_size : UInt64
  entry_count : UInt64
  chunk_count : UInt64
  image_size : UInt64
  payload_sha256 : Bytes
  manifest_sha256 : Bytes
  footer_sha256 : Bytes
}

///|
/// Validate every footer field that is not already fixed by the wire layout,
/// including checked offset/size arithmetic, limits, and digest lengths.
/// Does not inspect or compare `footer_sha256`.
pub fn validate_footer_layout(footer : Footer) -> Unit raise FormatError {
  // Checked additions first so overflowing untrusted fields cannot wrap into
  // apparently consistent offsets.
  let payload_end = add_u64_or_overflow(footer.payload_offset, footer.payload_size)
  let manifest_end = add_u64_or_overflow(
    footer.manifest_offset,
    footer.manifest_size,
  )
  let image_end = add_u64_or_overflow(manifest_end, 256UL)
  if footer.payload_offset != 0UL {
    raise PayloadOffsetNonZero
  }
  if footer.manifest_offset != payload_end {
    raise ManifestOffsetInconsistent
  }
  if footer.manifest_size > manifest_size_limit {
    raise ManifestSizeExceedsLimit
  }
  if footer.entry_count > max_entry_count {
    raise EntryCountExceedsLimit
  }
  if footer.chunk_count > max_chunk_count {
    raise ChunkCountExceedsLimit
  }
  check_digest(footer.payload_sha256)
  check_digest(footer.manifest_sha256)
  if footer.image_size != image_end {
    raise ImageSizeInconsistent
  }
}

///|
/// Serialize footer bytes `[0,216)` (everything covered by footer_sha256).
fn encode_footer_body(footer : Footer) -> Bytes {
  let out = @buffer.Buffer(capacity=footer_hashed_size)
  out.write_bytesview(footer_magic_start)
  out.write_uint16_le(256U.to_uint16())
  out.write_uint16_le(format_version)
  out.write_uint_le(0U)
  out.write_uint64_le(footer.payload_offset)
  out.write_uint64_le(footer.payload_size)
  out.write_uint64_le(footer.manifest_offset)
  out.write_uint64_le(footer.manifest_size)
  out.write_uint64_le(footer.entry_count)
  out.write_uint64_le(footer.chunk_count)
  out.write_uint64_le(footer.image_size)
  out.write_bytesview(footer.payload_sha256)
  out.write_bytesview(footer.manifest_sha256)
  let reserved = Bytes::make(80, b'\x00')
  out.write_bytesview(reserved)
  out.to_bytes()
}

///|
/// Construct a canonical footer from the writer's semantic inputs. Computes
/// `manifest_offset`, `image_size`, and `footer_sha256`.
pub fn Footer::build(
  payload_size~ : UInt64,
  manifest_size~ : UInt64,
  entry_count~ : UInt64,
  chunk_count~ : UInt64,
  payload_sha256~ : Bytes,
  manifest_sha256~ : Bytes,
) -> Footer raise FormatError {
  let manifest_offset = add_u64_or_overflow(0UL, payload_size)
  let manifest_end = add_u64_or_overflow(manifest_offset, manifest_size)
  let image_size = add_u64_or_overflow(manifest_end, 256UL)
  let draft : Footer = {
    payload_offset: 0UL,
    payload_size,
    manifest_offset,
    manifest_size,
    entry_count,
    chunk_count,
    image_size,
    payload_sha256,
    manifest_sha256,
    footer_sha256: Bytes::make(0, b'\x00'),
  }
  validate_footer_layout(draft)
  let digest = sha256_bytes(encode_footer_body(draft))
  { ..draft, footer_sha256: digest }
}

///|
/// Encode a 256-byte v2 footer. Always regenerates `footer_sha256` over
/// footer bytes `[0,216)` and emits canonical fixed fields/reserved zeros.
pub fn encode_footer(footer : Footer) -> Bytes raise FormatError {
  validate_footer_layout(footer)
  let body = encode_footer_body(footer)
  let digest = sha256_bytes(body)
  let out = @buffer.Buffer(capacity=footer_size)
  out.write_bytesview(body)
  out.write_bytesview(digest)
  out.write_bytesview(footer_magic_end)
  out.to_bytes()
}

///|
/// Decode and verify one exact 256-byte footer.
///
/// Rejects wrong length, magic, footer_len, version, flags, reserved bytes,
/// inconsistent/overflowing offsets and sizes, limits, bad digest lengths,
/// and a footer_sha256 mismatch before returning.
pub fn decode_footer(footer_bytes : BytesView) -> Footer raise FormatError {
  if footer_bytes.length() != footer_size {
    raise FooterSizeInvalid
  }
  if compare_bytes(footer_bytes[0:8], footer_magic_start) != 0 {
    raise FooterMagicStartMismatch
  }
  if read_u16_le(footer_bytes, 8).to_int() != 256 {
    raise FooterLengthInvalid
  }
  if read_u16_le(footer_bytes, 10) != format_version {
    raise UnsupportedFormatVersion
  }
  if read_u32_le(footer_bytes, 12) != 0U {
    raise ReservedFlagsNonZero
  }
  if !is_all_zero(footer_bytes, 136, 216) {
    raise ReservedBytesNonZero
  }
  if compare_bytes(footer_bytes[248:256], footer_magic_end) != 0 {
    raise FooterMagicEndMismatch
  }
  let payload_offset = read_u64_le(footer_bytes, 16)
  let payload_size = read_u64_le(footer_bytes, 24)
  let manifest_offset = read_u64_le(footer_bytes, 32)
  let manifest_size = read_u64_le(footer_bytes, 40)
  let entry_count = read_u64_le(footer_bytes, 48)
  let chunk_count = read_u64_le(footer_bytes, 56)
  let image_size = read_u64_le(footer_bytes, 64)
  let payload_sha256 = footer_bytes[72:104].to_owned()
  let manifest_sha256 = footer_bytes[104:136].to_owned()
  let footer_sha256 = footer_bytes[216:248].to_owned()
  let footer : Footer = {
    payload_offset,
    payload_size,
    manifest_offset,
    manifest_size,
    entry_count,
    chunk_count,
    image_size,
    payload_sha256,
    manifest_sha256,
    footer_sha256,
  }
  validate_footer_layout(footer)
  let computed = sha256_bytes(footer_bytes[0:216])
  if computed != footer_sha256 {
    raise FooterHashMismatch
  }
  footer
}

///|
/// Reader-side extent check: an image of `footer.image_size` bytes placed at
/// `image_start` in a carrier must end exactly at `carrier_size`. This rejects
/// trailing bytes, truncation, and a footer that is not at the physical end.
pub fn validate_image_extent(
  footer : Footer,
  image_start : UInt64,
  carrier_size : UInt64,
) -> Unit raise FormatError {
  validate_footer_layout(footer)
  let image_end = add_u64_or_overflow(image_start, footer.image_size)
  if image_end != carrier_size {
    raise ImageExtentMismatch
  }
}
