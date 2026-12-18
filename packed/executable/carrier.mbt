///|
/// Read-only random-access byte source shared by the carrier parsers and the
/// extractor. Implementations return `None` for any read error or short read;
/// callers never rely on a partial result. The trait intentionally has no
/// `close`: the owner of a file descriptor or mapping remains responsible for
/// its lifetime.
pub(open) trait ByteSource {
  fn byte_size(Self) -> UInt64
  fn read_bytes_at(Self, offset : UInt64, length : Int) -> Bytes?
}

///|
/// Executable container that carries (or can carry) a v2 image.
#derive(Eq, Debug)
pub(all) enum CarrierKind {
  /// ELF64 little-endian executable/shared-object (PIE) runtime.
  Elf64
  /// Thin 64-bit little-endian arm64 Mach-O executable.
  MachOArm64
}

///|
/// Located v2 image window inside an executable.
///
/// * ELF64: `logical_eof` is the largest file extent claimed by the ELF
///   header, program/section header tables, program headers, and file-backed
///   sections. A packed ELF has `image_start == logical_eof` and
///   `image_start + image_size == physical file size` (the image is an
///   overlay after the runtime).
/// * Mach-O arm64: `logical_eof` is the structurally covered file end (equal
///   to the physical file size); the image is exactly the `__EMOON,__packed`
///   section, so `image_start` is the section file offset and
///   `image_start + image_size` is the section end, not necessarily EOF.
#derive(Eq, Debug)
pub(all) struct ImageExtent {
  kind : CarrierKind
  image_start : UInt64
  image_size : UInt64
  logical_eof : UInt64
}

///|
/// Strict carrier classification.
///
/// `Bare` is returned only for a structurally valid ELF64 or thin arm64
/// Mach-O executable with no v2 carrier and no unexplained trailing bytes.
/// `Valid(extent)` is returned by `locate_carrier` once the footer, image
/// position, and geometry are exact, and by `probe_carrier` only after the
/// footer hash, manifest hash, manifest invariants, and streaming payload
/// hash all verify. Every malformed, truncated, unsupported, overlayed, or
/// corrupted carrier is `Invalid`.
#derive(Eq, Debug)
pub(all) enum CarrierProbe {
  Bare
  Invalid(String)
  Valid(ImageExtent)
}

///|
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
fn checked_mul_u64(a : UInt64, b : UInt64) -> UInt64? {
  if a == 0UL || b == 0UL {
    Some(0UL)
  } else if a > max_u64 / b {
    None
  } else {
    Some(a * b)
  }
}

///|
priv suberror CarrierParseError {
  CarrierParseError(String)
}

///|
fn format_error_text(error : @format.FormatError) -> String {
  @debug.to_string(error)
}

///|
fn compression_error_text(error : @compression.CompressionError) -> String {
  @debug.to_string(error)
}

///|
fn read_source_exact(
  source : &ByteSource,
  offset : UInt64,
  length : Int,
) -> Bytes raise CarrierParseError {
  if length < 0 {
    raise CarrierParseError("negative bounded read length")
  }
  let size = source.byte_size()
  if offset > size || length.to_uint64() > size - offset {
    raise CarrierParseError("bounded read lies outside the source")
  }
  match source.read_bytes_at(offset, length) {
    Some(data) =>
      if data.length() != length {
        raise CarrierParseError("source returned a short read")
      } else {
        data
      }
    None => raise CarrierParseError("source read failed")
  }
}

///|
fn ensure_readable_u16(data : BytesView, offset : Int) -> Unit raise CarrierParseError {
  if offset < 0 || offset + 2 > data.length() {
    raise CarrierParseError("truncated 16-bit field")
  }
}

///|
fn ensure_readable_u32(data : BytesView, offset : Int) -> Unit raise CarrierParseError {
  if offset < 0 || offset + 4 > data.length() {
    raise CarrierParseError("truncated 32-bit field")
  }
}

///|
fn ensure_readable_u64(data : BytesView, offset : Int) -> Unit raise CarrierParseError {
  if offset < 0 || offset + 8 > data.length() {
    raise CarrierParseError("truncated 64-bit field")
  }
}

///|
fn read_u16_le(data : BytesView, offset : Int) -> UInt16 raise CarrierParseError {
  ensure_readable_u16(data, offset)
  (data[offset].to_uint() | (data[offset + 1].to_uint() << 8)).to_uint16()
}

///|
fn read_u32_le(data : BytesView, offset : Int) -> UInt32 raise CarrierParseError {
  ensure_readable_u32(data, offset)
  data[offset].to_uint() |
  (data[offset + 1].to_uint() << 8) |
  (data[offset + 2].to_uint() << 16) |
  (data[offset + 3].to_uint() << 24)
}

///|
fn read_u64_le(data : BytesView, offset : Int) -> UInt64 raise CarrierParseError {
  ensure_readable_u64(data, offset)
  let low : UInt64 = read_u32_le(data, offset).to_uint64()
  let high : UInt64 = read_u32_le(data, offset + 4).to_uint64()
  low | (high << 32)
}

///|
fn bytes_equal(a : BytesView, b : BytesView) -> Bool {
  if a.length() != b.length() {
    return false
  }
  let mut index = 0
  while index < a.length() {
    if a[index] != b[index] {
      return false
    }
    index += 1
  }
  true
}

///|
fn digest_matches(actual : Bytes, expected : Bytes) -> Bool {
  if actual.length() != 32 || expected.length() != 32 {
    return false
  }
  let mut diff = 0
  let mut index = 0
  while index < 32 {
    diff = diff | (actual[index].to_int() ^ expected[index].to_int())
    index += 1
  }
  diff == 0
}

///|
/// Structural carrier location followed by footer/image-position checks.
///
/// This function reads only headers, tables, load commands, a bounded
/// manifest, and the 256-byte footer; it never loads the payload. ELF64 with
/// physical bytes beyond its logical EOF is classified from the footer at
/// physical EOF and accepted only when `image_start == logical_eof`. Mach-O
/// arm64 is classified only from a valid `__EMOON,__packed` section.
pub fn locate_carrier(source : &ByteSource) -> CarrierProbe {
  if source.byte_size() < 4UL {
    return Invalid("executable file is shorter than its 4-byte magic")
  }
  let magic = match source.read_bytes_at(0UL, 4) {
    Some(data) =>
      if data.length() == 4 {
        data
      } else {
        return Invalid("cannot read executable magic bytes")
      }
    None => return Invalid("cannot read executable magic bytes")
  }
  let b0 = magic[0].to_int()
  let b1 = magic[1].to_int()
  let b2 = magic[2].to_int()
  let b3 = magic[3].to_int()
  if b0 == 0x7f && b1 == 0x45 && b2 == 0x4c && b3 == 0x46 {
    return probe_elf64(source)
  }
  // Thin little-endian 64-bit Mach-O: 0xfeedfacf on disk is cf fa ed fe.
  if b0 == 0xcf && b1 == 0xfa && b2 == 0xed && b3 == 0xfe {
    return probe_macho_arm64(source)
  }
  // Recognise other Mach-O/fat magics so they are rejected as unsupported
  // rather than treated as some other container.
  let is_macho_family = (b0 == 0xca && b1 == 0xfe && b2 == 0xba && (b3 == 0xbe || b3 == 0xbf)) ||
    (b0 == 0xbe && b1 == 0xba && b2 == 0xfe && (b3 == 0xca || b3 == 0xba)) ||
    (b0 == 0xfe && b1 == 0xed && b2 == 0xfa && (b3 == 0xce || b3 == 0xcf)) ||
    (b0 == 0xce && b1 == 0xfa && b2 == 0xed && b3 == 0xfe)
  if is_macho_family {
    return Invalid(
      "Mach-O: unsupported container (only thin little-endian 64-bit arm64 is supported; fat and 32-bit are rejected)",
    )
  }
  Invalid("unsupported executable format (expected ELF64 or thin arm64 Mach-O)")
}

///|
/// Locate a carrier, then perform the full fail-closed verification of the
/// v2 image: footer hash, manifest hash and invariants, and the streaming
/// global payload SHA-256. `Valid` is returned only when every check passes.
pub fn probe_carrier(source : &ByteSource) -> CarrierProbe {
  match locate_carrier(source) {
    CarrierProbe::Bare => CarrierProbe::Bare
    CarrierProbe::Invalid(message) => CarrierProbe::Invalid(message)
    CarrierProbe::Valid(extent) => {
      verify_image_window(source, extent) catch {
        CarrierParseError(message) =>
          return CarrierProbe::Invalid("image verification failed: \{message}")
      }
      CarrierProbe::Valid(extent)
    }
  }
}

///|
/// Verify footer, manifest, and streaming payload hash for an already
/// located image window. Kept separate from structural location so cold
/// extraction can locate metadata once and verify stored chunks while
/// streaming them out.
fn verify_image_window(
  source : &ByteSource,
  extent : ImageExtent,
) -> Unit raise CarrierParseError {
  if extent.image_size < @format.footer_size.to_uint64() {
    raise CarrierParseError("image is shorter than the v2 footer")
  }
  let image_end = match checked_add_u64(extent.image_start, extent.image_size) {
    Some(value) => value
    None => raise CarrierParseError("image extent overflows")
  }
  if image_end > source.byte_size() {
    raise CarrierParseError("image extent exceeds the source size")
  }
  let footer_offset = image_end - @format.footer_size.to_uint64()
  let footer_bytes = read_source_exact(source, footer_offset, @format.footer_size)
  let footer = @format.decode_footer(footer_bytes) catch {
    error => raise CarrierParseError("invalid footer: \{format_error_text(error)}")
  }
  if footer.image_size != extent.image_size {
    raise CarrierParseError(
      "footer image_size does not match the carrier image window",
    )
  }
  @format.validate_image_extent(footer, extent.image_start, image_end) catch {
    error =>
      raise CarrierParseError(
        "invalid image extent: \{format_error_text(error)}",
      )
  }
  if footer.manifest_size > @format.manifest_size_limit {
    raise CarrierParseError("manifest exceeds the format size limit")
  }
  let manifest_position = match
    checked_add_u64(extent.image_start, footer.manifest_offset) {
    Some(value) => value
    None => raise CarrierParseError("manifest position overflows")
  }
  let manifest_end = match
    checked_add_u64(manifest_position, footer.manifest_size) {
    Some(value) => value
    None => raise CarrierParseError("manifest extent overflows")
  }
  if manifest_end > footer_offset || manifest_position < extent.image_start {
    raise CarrierParseError("manifest lies outside the image window")
  }
  let manifest_size = footer.manifest_size.to_int()
  if manifest_size < @format.manifest_header_size {
    raise CarrierParseError("manifest is shorter than its header")
  }
  let manifest_bytes = read_source_exact(source, manifest_position, manifest_size)
  let _ = @format.decode_metadata(footer_bytes, manifest_bytes) catch {
    error =>
      raise CarrierParseError("invalid metadata: \{format_error_text(error)}")
  }
  let payload_position = match
    checked_add_u64(extent.image_start, footer.payload_offset) {
    Some(value) => value
    None => raise CarrierParseError("payload position overflows")
  }
  let payload_end = match
    checked_add_u64(payload_position, footer.payload_size) {
    Some(value) => value
    None => raise CarrierParseError("payload extent overflows")
  }
  if payload_position < extent.image_start || payload_end > footer_offset {
    raise CarrierParseError("payload lies outside the image window")
  }
  let hasher = @compression.Sha256::new()
  let block_size = 1048576
  let mut completed : UInt64 = 0UL
  while completed < footer.payload_size {
    let remaining = footer.payload_size - completed
    let want = if remaining < block_size.to_uint64() {
      remaining.to_int()
    } else {
      block_size
    }
    let block = read_source_exact(source, payload_position + completed, want)
    hasher.update(block) catch {
      error =>
        raise CarrierParseError(
          "payload hash update failed: \{compression_error_text(error)}",
        )
    }
    completed = completed + want.to_uint64()
  }
  let digest = hasher.finalize() catch {
    error =>
      raise CarrierParseError(
        "payload hash finalization failed: \{compression_error_text(error)}",
      )
  }
  if !digest_matches(digest, footer.payload_sha256) {
    raise CarrierParseError("payload SHA-256 mismatch")
  }
}
