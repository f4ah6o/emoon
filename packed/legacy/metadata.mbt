///|
/// Fixed footer size of Packed Format v1 in bytes.
pub let legacy_footer_size : Int32 = 160

///|
/// Size of the footer prefix covered by its trailing SHA-256 checksum.
pub let legacy_footer_hashed_size : Int32 = 128

///|
/// Fixed manifest header size of Packed Format v1 in bytes.
pub let legacy_manifest_header_size : Int32 = 24

///|
/// Fixed per-entry record size (the path bytes follow) of v1 manifests.
pub let legacy_entry_fixed_size : Int32 = 64

///|
/// v1 manifest byte limit (128 MiB).
pub let legacy_max_manifest_length : UInt64 = 134217728UL

///|
/// v1 entry count limit.
pub let legacy_max_entry_count : UInt64 = 1000000UL

///|
/// v1 raw path length limit in bytes.
pub let legacy_max_path_length : Int32 = 4096

///|
/// v1 maximum number of `/`-separated path components.
pub let legacy_max_path_depth : Int32 = 128

///|
/// v1 maximum component length in bytes.
pub let legacy_max_component_length : Int32 = 255

///|
/// Regular zstd frame magic required at every v1 compressed extent start.
pub let legacy_zstd_frame_magic : Bytes = b"\x28\xb5\x2f\xfd"

///|
/// v1 footer magic.
pub let legacy_footer_magic : Bytes = b"EMOONPCK"

///|
/// v1 manifest magic.
pub let legacy_manifest_magic : Bytes = b"EMOONMF1"

///|
/// Decoded and checksum-verified v1 footer. All offsets are absolute file
/// offsets, matching the stored footer fields.
#derive(Eq, Debug)
pub(all) struct LegacyFooter {
  payload_offset : UInt64
  payload_length : UInt64
  manifest_offset : UInt64
  manifest_length : UInt64
  payload_sha256 : Bytes
  manifest_sha256 : Bytes
  entry_count : UInt64
}

///|
/// One v1 manifest entry. `path` holds the raw relative path bytes with no
/// UTF-8 validation, normalization, or case folding, exactly as v1 stores it.
#derive(Eq, Debug)
pub(all) struct LegacyEntry {
  path : Bytes
  executable : Bool
  size : UInt64
  compressed_offset : UInt64
  compressed_length : UInt64
  plaintext_sha256 : Bytes
}

///|
/// Decoded v1 manifest in original (already validated bytewise-sorted) order.
#derive(Eq, Debug)
pub(all) struct LegacyManifest {
  entries : Array[LegacyEntry]
}

///|
/// Verified v1 footer + manifest metadata and the exact raw byte ranges.
#derive(Eq, Debug)
pub(all) struct LegacyMetadata {
  footer : LegacyFooter
  manifest : LegacyManifest
  footer_bytes : Bytes
  manifest_bytes : Bytes
}

///|
fn legacy_read_u32_le(data : BytesView, offset : Int) -> UInt32 {
  data[offset].to_uint() |
  (data[offset + 1].to_uint() << 8) |
  (data[offset + 2].to_uint() << 16) |
  (data[offset + 3].to_uint() << 24)
}

///|
fn legacy_read_u64_le(data : BytesView, offset : Int) -> UInt64 {
  let low : UInt64 = legacy_read_u32_le(data, offset).to_uint64()
  let high : UInt64 = legacy_read_u32_le(data, offset + 4).to_uint64()
  low | (high << 32)
}

///|
fn legacy_checked_add(a : UInt64, b : UInt64) -> UInt64 raise LegacyError {
  if a > UInt64::lnot(0UL) - b {
    raise IntegerOverflow
  }
  a + b
}

///|
fn legacy_bytes_equal(a : BytesView, b : BytesView) -> Bool {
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
fn legacy_digest_matches(actual : Bytes, expected : Bytes) -> Bool {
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
/// True only when the first eight bytes are the exact v1 footer magic
/// `EMOONPCK`. Used to distinguish a v1 tail footer from a v2 footer.
pub fn has_legacy_footer_magic(bytes : BytesView) -> Bool {
  bytes.length() >= 8 &&
  legacy_bytes_equal(bytes[:8], legacy_footer_magic[:])
}

///|
/// Decode and validate the fixed 160-byte v1 footer. The SHA-256 checksum over
/// bytes 0..128 is verified before version, length, flags, fields, and entry
/// count are trusted, mirroring `decode_footer` in `native/packed`.
pub fn decode_legacy_footer(bytes : BytesView) -> LegacyFooter raise LegacyError {
  if bytes.length() != legacy_footer_size {
    raise FooterSizeInvalid
  }
  if !has_legacy_footer_magic(bytes) {
    raise FooterMagicMismatch
  }
  let checksum = @format.sha256_bytes(bytes[:legacy_footer_hashed_size])
  if !legacy_digest_matches(checksum, bytes[128:160].to_owned()) {
    raise FooterChecksumMismatch
  }
  if legacy_read_u32_le(bytes, 8) != 1U {
    raise FooterVersionMismatch
  }
  if legacy_read_u32_le(bytes, 12) != 160U {
    raise FooterLengthMismatch
  }
  if legacy_read_u64_le(bytes, 120) != 0UL {
    raise FooterFlagsNonZero
  }
  let entry_count = legacy_read_u64_le(bytes, 112)
  if entry_count > legacy_max_entry_count {
    raise FooterEntryCountExceedsLimit
  }
  {
    payload_offset: legacy_read_u64_le(bytes, 16),
    payload_length: legacy_read_u64_le(bytes, 24),
    manifest_offset: legacy_read_u64_le(bytes, 32),
    manifest_length: legacy_read_u64_le(bytes, 40),
    payload_sha256: bytes[48:80].to_owned(),
    manifest_sha256: bytes[80:112].to_owned(),
    entry_count,
  }
}

///|
/// Strict v1 container geometry: nonzero payload offset, nonzero manifest
/// length at most 128 MiB, 64-bit overflow checks, manifest immediately after
/// payload, and footer ending exactly at physical EOF.
pub fn validate_legacy_footer_geometry(
  footer : LegacyFooter,
  file_size : UInt64,
) -> Unit raise LegacyError {
  if file_size < legacy_footer_size.to_uint64() {
    raise FileShorterThanFooter
  }
  if footer.payload_offset == 0UL {
    raise PayloadOffsetZero
  }
  if footer.manifest_length == 0UL ||
    footer.manifest_length > legacy_max_manifest_length {
    raise ManifestLengthInvalid
  }
  let payload_end = legacy_checked_add(
    footer.payload_offset,
    footer.payload_length,
  )
  let manifest_end = legacy_checked_add(
    footer.manifest_offset,
    footer.manifest_length,
  )
  let footer_end = legacy_checked_add(
    manifest_end,
    legacy_footer_size.to_uint64(),
  )
  if footer.manifest_offset != payload_end {
    raise ManifestDoesNotFollowPayload
  }
  if footer_end != file_size {
    raise FooterNotAtEndOfFile
  }
  if footer.payload_offset >= footer.manifest_offset &&
    footer.payload_length != 0UL {
    raise PayloadBoundsInvalid
  }
}

///|
/// Unsigned bytewise lexicographic comparison of raw path bytes.
pub fn legacy_path_less_bytewise(a : BytesView, b : BytesView) -> Bool {
  let common = if a.length() < b.length() {
    a.length()
  } else {
    b.length()
  }
  let mut index = 0
  while index < common {
    let left = a[index].to_uint()
    let right = b[index].to_uint()
    if left != right {
      return left < right
    }
    index += 1
  }
  a.length() < b.length()
}

///|
/// Validate one raw v1 relative path with the exact rules of the v1 C++
/// `valid_relative_path`: 1..=4096 bytes, not absolute, no trailing slash, no
/// NUL, no empty component, component <=255 bytes, no `.` or `..` component,
/// at most 128 components. No UTF-8 validation, normalization, backslash
/// rejection, or ASCII control rejection (v1 accepts those raw bytes).
pub fn validate_legacy_relative_path(path : BytesView) -> Unit raise LegacyError {
  let length = path.length()
  if length == 0 {
    raise PathEmpty
  }
  if length > legacy_max_path_length {
    raise PathTooLong
  }
  if path[0].to_uint() == 0x2FU {
    raise PathAbsolute
  }
  if path[length - 1].to_uint() == 0x2FU {
    raise PathTrailingSlash
  }
  let mut depth = 0
  let mut component_start = 0
  let mut index = 0
  while index <= length {
    let at_end = index == length
    if !at_end && path[index].to_uint() == 0x00U {
      raise PathNulByte
    }
    if !at_end && path[index].to_uint() != 0x2FU {
      index += 1
      continue
    }
    let component_length = index - component_start
    depth += 1
    if component_length == 0 {
      raise PathEmptyComponent
    }
    if component_length > legacy_max_component_length {
      raise PathTooLongComponent
    }
    let is_dot = component_length == 1 && path[component_start].to_uint() == 0x2EU
    let is_dotdot = component_length == 2 &&
      path[component_start].to_uint() == 0x2EU &&
      path[component_start + 1].to_uint() == 0x2EU
    if is_dot || is_dotdot {
      raise PathTraversalComponent
    }
    component_start = index + 1
    index += 1
  }
  if depth > legacy_max_path_depth {
    raise PathTooDeep
  }
}

///|
/// Validate the entry list against a payload length: entry limit, each path,
/// strict unsigned bytewise order and duplicate rejection, compressed length
/// at least four bytes (zstd frame magic), ordered/contiguous/non-overlapping
/// payload-relative extents with 64-bit overflow checks, and exact coverage
/// of the payload length. Every extent must start with regular zstd magic.
pub fn validate_legacy_manifest_entries(
  entries : Array[LegacyEntry],
  payload_length : UInt64,
) -> Unit raise LegacyError {
  if entries.length().to_uint64() > legacy_max_entry_count {
    raise ManifestEntryCountExceedsLimit
  }
  let mut expected_offset = 0UL
  let mut index = 0
  while index < entries.length() {
    let entry = entries[index]
    validate_legacy_relative_path(entry.path)
    if index > 0 {
      let previous = entries[index - 1]
      if legacy_bytes_equal(previous.path, entry.path) {
        raise ManifestDuplicatePath
      }
      if !legacy_path_less_bytewise(previous.path, entry.path) {
        raise ManifestEntriesNotSorted
      }
    }
    if entry.compressed_length < 4UL {
      raise EntryCompressedLengthTooShort
    }
    if entry.compressed_offset != expected_offset {
      raise EntryExtentsNotContiguous
    }
    expected_offset = legacy_checked_add(
      expected_offset,
      entry.compressed_length,
    )
    index += 1
  }
  if expected_offset != payload_length {
    raise PayloadNotExactlyCovered
  }
}

///|
/// Decode and validate the uncompressed v1 manifest. Rejects short/oversized
/// manifests, magic/version/flags mismatch, footer count mismatch, excessive
/// counts, truncated fixed records or paths, non-boolean executable fields,
/// invalid paths, duplicate/unsorted entries, bad zstd extent coverage, and
/// trailing bytes.
pub fn decode_legacy_manifest(
  bytes : BytesView,
  payload_length : UInt64,
  expected_entry_count : UInt64,
) -> LegacyManifest raise LegacyError {
  let length = bytes.length()
  if length < legacy_manifest_header_size {
    raise ManifestTooShort
  }
  if length.to_uint64() > legacy_max_manifest_length {
    raise ManifestTooLong
  }
  if !legacy_bytes_equal(bytes[:8], legacy_manifest_magic[:]) {
    raise ManifestMagicMismatch
  }
  if legacy_read_u32_le(bytes, 8) != 1U {
    raise ManifestVersionMismatch
  }
  if legacy_read_u32_le(bytes, 12) != 0U {
    raise ManifestFlagsNonZero
  }
  let count = legacy_read_u64_le(bytes, 16)
  if count != expected_entry_count {
    raise ManifestCountMismatch
  }
  if count > legacy_max_entry_count {
    raise ManifestEntryCountExceedsLimit
  }
  let entries : Array[LegacyEntry] = []
  let mut position = legacy_manifest_header_size
  let mut index = 0UL
  while index < count {
    if length - position < legacy_entry_fixed_size {
      raise ManifestEntryTruncated
    }
    let fixed = bytes[position:position + legacy_entry_fixed_size]
    let path_length = legacy_read_u32_le(fixed, 0)
    let executable = legacy_read_u32_le(fixed, 4)
    if executable > 1U {
      raise ManifestExecutableNotBoolean
    }
    let size = legacy_read_u64_le(fixed, 8)
    let compressed_offset = legacy_read_u64_le(fixed, 16)
    let compressed_length = legacy_read_u64_le(fixed, 24)
    let plaintext_sha256 = fixed[32:64].to_owned()
    position += legacy_entry_fixed_size
    if path_length == 0U || path_length > 4096U {
      raise ManifestPathLengthInvalid
    }
    let path_len_int = path_length.reinterpret_as_int()
    if length - position < path_len_int {
      raise ManifestPathTruncated
    }
    let path = bytes[position:position + path_len_int].to_owned()
    position += path_len_int
    entries.push({
      path,
      executable: executable != 0U,
      size,
      compressed_offset,
      compressed_length,
      plaintext_sha256,
    })
    index += 1UL
  }
  if position != length {
    raise ManifestTrailingBytes
  }
  validate_legacy_manifest_entries(entries, payload_length)
  { entries, }
}

///|
/// Decode v1 footer and manifest bytes and verify the footer's manifest
/// SHA-256 before returning trusted metadata. Container geometry against the
/// physical file size is checked separately by
/// `validate_legacy_footer_geometry`.
pub fn decode_legacy_metadata(
  footer_bytes : BytesView,
  manifest_bytes : BytesView,
) -> LegacyMetadata raise LegacyError {
  let footer = decode_legacy_footer(footer_bytes)
  let manifest_hash = @format.sha256_bytes(manifest_bytes)
  if !legacy_digest_matches(manifest_hash, footer.manifest_sha256) {
    raise ManifestHashMismatch
  }
  let manifest = decode_legacy_manifest(
    manifest_bytes,
    footer.payload_length,
    footer.entry_count,
  )
  {
    footer,
    manifest,
    footer_bytes: footer_bytes.to_owned(),
    manifest_bytes: manifest_bytes.to_owned(),
  }
}

///|
/// Split an already validated raw v1 path into owned raw component byte
/// strings for descriptor-relative extraction. Revalidates as defense in
/// depth so a hand-constructed manifest cannot bypass path policy.
pub fn split_legacy_path(path : Bytes) -> Array[Bytes] raise LegacyError {
  validate_legacy_relative_path(path)
  let components : Array[Bytes] = []
  let mut start = 0
  let mut index = 0
  while index <= path.length() {
    if index == path.length() || path[index].to_uint() == 0x2FU {
      components.push(path[start:index].to_owned())
      start = index + 1
    }
    index += 1
  }
  components
}

///|
/// True when an extent begins with the regular zstd frame magic
/// `28 b5 2f fd`; skippable frames do not match.
pub fn legacy_extent_has_zstd_magic(extent_prefix : BytesView) -> Bool {
  extent_prefix.length() >= 4 &&
  legacy_bytes_equal(extent_prefix[:4], legacy_zstd_frame_magic[:])
}
