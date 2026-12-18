///|
fn legacy_hex_nibble(c : Char) -> Int {
  let cp = c.to_int()
  if cp >= 0x30 && cp <= 0x39 {
    cp - 0x30
  } else if cp >= 0x61 && cp <= 0x66 {
    cp - 0x57
  } else if cp >= 0x41 && cp <= 0x46 {
    cp - 0x37
  } else {
    abort("bad hex digit")
  }
}

///|
fn legacy_hex(hex : String) -> Bytes {
  let chars = hex.to_array()
  if chars.length() % 2 != 0 {
    abort("odd-length hex")
  }
  let out : Array[Byte] = []
  let mut i = 0
  while i < chars.length() {
    let hi = legacy_hex_nibble(chars[i])
    let lo = legacy_hex_nibble(chars[i + 1])
    out.push((hi * 16 + lo).to_byte())
    i += 2
  }
  Bytes::from_array(out)
}

///|
fn legacy_to_hex(data : Bytes) -> String {
  @format.digest_to_hex(data)
}

///|
fn legacy_patch_u32(data : Bytes, offset : Int, value : UInt32) -> Bytes {
  let arr = data.to_array()
  let mut i = 0
  while i < 4 {
    arr[offset + i] = ((value >> (i * 8)) & 0xFFU).to_byte()
    i += 1
  }
  Bytes::from_array(arr)
}

///|
fn legacy_patch_u64(data : Bytes, offset : Int, value : UInt64) -> Bytes {
  let arr = data.to_array()
  let mut i = 0
  while i < 8 {
    arr[offset + i] = ((value >> (i * 8)) & 0xFFUL).to_byte()
    i += 1
  }
  Bytes::from_array(arr)
}

///|
fn legacy_patch_byte(data : Bytes, offset : Int, value : Int) -> Bytes {
  let arr = data.to_array()
  arr[offset] = value.to_byte()
  Bytes::from_array(arr)
}

///|
fn legacy_concat(parts : Array[Bytes]) -> Bytes {
  let out : Array[Byte] = []
  for part in parts {
    for byte in part {
      out.push(byte)
    }
  }
  Bytes::from_array(out)
}

///|
/// Recompute only the trailing footer checksum for mutation tests so later
/// semantic checks (version/length/flags/geometry) are reached.
fn legacy_seal_footer(raw : Bytes) -> Bytes {
  let checksum = @format.sha256_bytes(raw[:128])
  let arr = raw.to_array()
  let mut i = 0
  while i < 32 {
    arr[128 + i] = checksum[i]
    i += 1
  }
  Bytes::from_array(arr)
}

///|
fn legacy_put_u32(arr : Array[Byte], offset : Int, value : UInt64) -> Unit {
  let mut i = 0
  while i < 4 {
    arr[offset + i] = ((value >> (i * 8)) & 0xFFUL).to_byte()
    i += 1
  }
}

///|
fn legacy_put_u64(arr : Array[Byte], offset : Int, value : UInt64) -> Unit {
  let mut i = 0
  while i < 8 {
    arr[offset + i] = ((value >> (i * 8)) & 0xFFUL).to_byte()
    i += 1
  }
}

///|
/// Test-only manifest encoder used to construct invalid metadata cases.
fn legacy_build_manifest_for_test(
  paths : Array[Bytes],
  lengths : Array[UInt64],
  payload_length : UInt64,
  executable_value : UInt32,
) -> Bytes {
  let out : Array[Byte] = []
  let magic = b"EMOONMF1"
  for byte in magic {
    out.push(byte)
  }
  let header = Bytes::make(16, b'\x00')
  let harr = header.to_array()
  legacy_put_u32(harr, 0, 1UL)
  legacy_put_u32(harr, 4, 0UL)
  legacy_put_u64(harr, 8, paths.length().to_uint64())
  for byte in harr {
    out.push(byte)
  }
  let mut offset = 0UL
  let mut index = 0
  while index < paths.length() {
    let path = paths[index]
    let fixed = Bytes::make(64, b'\x00')
    let farr = fixed.to_array()
    legacy_put_u32(farr, 0, path.length().to_uint64())
    legacy_put_u32(farr, 4, executable_value.to_uint64())
    legacy_put_u64(farr, 8, 1UL)
    legacy_put_u64(farr, 16, offset)
    legacy_put_u64(farr, 24, lengths[index])
    let mut d = 0
    while d < 32 {
      farr[32 + d] = 0xABU.to_byte()
      d += 1
    }
    for byte in farr {
      out.push(byte)
    }
    for byte in path {
      out.push(byte)
    }
    offset = offset + lengths[index]
    index += 1
  }
  ignore(payload_length)
  Bytes::from_array(out)
}

///|
fn legacy_expect_error(action : () -> Unit raise @legacy.LegacyError) -> String {
  try {
    action()
    "NO_ERROR"
  } catch {
    @legacy.LegacyError::FooterSizeInvalid => "FooterSizeInvalid"
    @legacy.LegacyError::FooterMagicMismatch => "FooterMagicMismatch"
    @legacy.LegacyError::FooterChecksumMismatch => "FooterChecksumMismatch"
    @legacy.LegacyError::FooterVersionMismatch => "FooterVersionMismatch"
    @legacy.LegacyError::FooterLengthMismatch => "FooterLengthMismatch"
    @legacy.LegacyError::FooterFlagsNonZero => "FooterFlagsNonZero"
    @legacy.LegacyError::FooterEntryCountExceedsLimit => "FooterEntryCountExceedsLimit"
    @legacy.LegacyError::FileShorterThanFooter => "FileShorterThanFooter"
    @legacy.LegacyError::PayloadOffsetZero => "PayloadOffsetZero"
    @legacy.LegacyError::ManifestLengthInvalid => "ManifestLengthInvalid"
    @legacy.LegacyError::IntegerOverflow => "IntegerOverflow"
    @legacy.LegacyError::ManifestDoesNotFollowPayload => "ManifestDoesNotFollowPayload"
    @legacy.LegacyError::FooterNotAtEndOfFile => "FooterNotAtEndOfFile"
    @legacy.LegacyError::PayloadBoundsInvalid => "PayloadBoundsInvalid"
    @legacy.LegacyError::ManifestHashMismatch => "ManifestHashMismatch"
    @legacy.LegacyError::ManifestTooShort => "ManifestTooShort"
    @legacy.LegacyError::ManifestTooLong => "ManifestTooLong"
    @legacy.LegacyError::ManifestMagicMismatch => "ManifestMagicMismatch"
    @legacy.LegacyError::ManifestVersionMismatch => "ManifestVersionMismatch"
    @legacy.LegacyError::ManifestFlagsNonZero => "ManifestFlagsNonZero"
    @legacy.LegacyError::ManifestCountMismatch => "ManifestCountMismatch"
    @legacy.LegacyError::ManifestEntryCountExceedsLimit => "ManifestEntryCountExceedsLimit"
    @legacy.LegacyError::ManifestEntryTruncated => "ManifestEntryTruncated"
    @legacy.LegacyError::ManifestPathLengthInvalid => "ManifestPathLengthInvalid"
    @legacy.LegacyError::ManifestExecutableNotBoolean => "ManifestExecutableNotBoolean"
    @legacy.LegacyError::ManifestPathTruncated => "ManifestPathTruncated"
    @legacy.LegacyError::ManifestTrailingBytes => "ManifestTrailingBytes"
    @legacy.LegacyError::ManifestDuplicatePath => "ManifestDuplicatePath"
    @legacy.LegacyError::ManifestEntriesNotSorted => "ManifestEntriesNotSorted"
    @legacy.LegacyError::PathEmpty => "PathEmpty"
    @legacy.LegacyError::PathTooLong => "PathTooLong"
    @legacy.LegacyError::PathAbsolute => "PathAbsolute"
    @legacy.LegacyError::PathTrailingSlash => "PathTrailingSlash"
    @legacy.LegacyError::PathNulByte => "PathNulByte"
    @legacy.LegacyError::PathEmptyComponent => "PathEmptyComponent"
    @legacy.LegacyError::PathTooLongComponent => "PathTooLongComponent"
    @legacy.LegacyError::PathTraversalComponent => "PathTraversalComponent"
    @legacy.LegacyError::PathTooDeep => "PathTooDeep"
    @legacy.LegacyError::EntryCompressedLengthTooShort => "EntryCompressedLengthTooShort"
    @legacy.LegacyError::EntryExtentsNotContiguous => "EntryExtentsNotContiguous"
    @legacy.LegacyError::EntryExtentOverflow => "EntryExtentOverflow"
    @legacy.LegacyError::PayloadNotExactlyCovered => "PayloadNotExactlyCovered"
  }
}

///|
fn legacy_footer_decode_error(raw : Bytes) -> String {
  legacy_expect_error(fn() {
    ignore(@legacy.decode_legacy_footer(raw))
  })
}

///|
fn legacy_geometry_error(footer : @legacy.LegacyFooter, file_size : UInt64) -> String {
  legacy_expect_error(fn() {
    @legacy.validate_legacy_footer_geometry(footer, file_size)
  })
}

///|
fn legacy_manifest_error(
  raw : Bytes,
  payload_length : UInt64,
  count : UInt64,
) -> String {
  legacy_expect_error(fn() {
    ignore(@legacy.decode_legacy_manifest(raw, payload_length, count))
  })
}

///|
fn legacy_path_error(path : Bytes) -> String {
  legacy_expect_error(fn() {
    ignore(@legacy.split_legacy_path(path))
  })
}

///|
test "legacy golden footer, manifest, and metadata decode strictly" {
  let footer_raw = legacy_hex(legacy_golden_footer_hex())
  let manifest_raw = legacy_hex(legacy_golden_manifest_hex())
  let footer = @legacy.decode_legacy_footer(footer_raw)
  assert_eq(footer.payload_offset, 128UL)
  assert_eq(footer.payload_length, 86UL)
  assert_eq(footer.manifest_offset, 214UL)
  assert_eq(footer.manifest_length, 314UL)
  assert_eq(footer.entry_count, 4UL)
  assert_eq(
    legacy_to_hex(footer.payload_sha256),
    "4927c935b87c88de85a0b809682d358f82ac4822fe413dd0906be5b709c0a581",
  )
  assert_eq(
    legacy_to_hex(footer.manifest_sha256),
    "53498da714675abb0d0c8fb43cf581ad26d7bc1091a3aa63109348599b7784ae",
  )
  @legacy.validate_legacy_footer_geometry(footer, 688UL)
  let metadata = @legacy.decode_legacy_metadata(footer_raw, manifest_raw)
  assert_eq(metadata.manifest.entries.length(), 4)
  let e0 = metadata.manifest.entries[0]
  assert_eq(e0.path, b"bin/run")
  assert_true(e0.executable)
  assert_eq(e0.size, 8UL)
  assert_eq(e0.compressed_offset, 0UL)
  assert_eq(e0.compressed_length, 21UL)
  let e1 = metadata.manifest.entries[1]
  assert_eq(e1.path, b"empty.txt")
  assert_false(e1.executable)
  assert_eq(e1.size, 0UL)
  assert_eq(e1.compressed_offset, 21UL)
  assert_eq(e1.compressed_length, 13UL)
  let e2 = metadata.manifest.entries[2]
  assert_eq(e2.path, b"hello.txt")
  assert_eq(e2.size, 16UL)
  assert_eq(e2.compressed_offset, 34UL)
  assert_eq(e2.compressed_length, 29UL)
  let e3 = metadata.manifest.entries[3]
  // Raw non-UTF-8 byte 0x80 is preserved exactly (v1 does no UTF-8 policy).
  assert_eq(e3.path, legacy_hex("7261772d802e62696e"))
  assert_eq(e3.size, 10UL)
  assert_eq(e3.compressed_offset, 63UL)
  assert_eq(e3.compressed_length, 23UL)
  assert_eq(
    legacy_to_hex(e3.plaintext_sha256),
    @format.sha256_hex(b"raw bytes\n"),
  )
  // The complete golden container has the expected size and footer at EOF.
  let container = legacy_hex(legacy_golden_container_hex())
  assert_eq(container.length(), 688)
  assert_eq(
    @format.sha256_hex(container),
    "8aadebde7e0a6c1c01bfea9e22acc8fbc3797637875480c5b3339fae6794194f",
  )
  let golden_footer = container[528:688].to_owned()
  assert_eq(golden_footer, footer_raw)
  let golden_manifest = container[214:528].to_owned()
  assert_eq(golden_manifest, manifest_raw)
  let golden_payload = container[128:214].to_owned()
  assert_eq(golden_payload, legacy_hex(legacy_golden_payload_hex()))
  // Every golden extent starts with regular zstd magic and hashes match.
  let mut extent_offset = 0
  for entry in metadata.manifest.entries {
    let start = entry.compressed_offset.to_int()
    let len = entry.compressed_length.to_int()
    assert_true(
      @legacy.legacy_extent_has_zstd_magic(
        golden_payload[start:start + len],
      ),
    )
    extent_offset += len
  }
  assert_eq(extent_offset, golden_payload.length())
  assert_eq(
    @format.sha256_hex(golden_payload),
    legacy_to_hex(footer.payload_sha256),
  )
}

///|
/// v2 and v1 magics are distinct; a v2 footer must not be accepted as v1.
test "legacy footer magic is distinct from v2 magics" {
  assert_true(@legacy.has_legacy_footer_magic(legacy_hex(legacy_golden_footer_hex())))
  assert_false(@legacy.has_legacy_footer_magic(b"EMOONPK2"))
  assert_false(@legacy.has_legacy_footer_magic(b"2KPNOOME"))
  assert_false(@legacy.has_legacy_footer_magic(b"EMOONPC"))
  // A v2-like 160-byte input with v2 magic is not a v1 footer.
  let v2ish = legacy_patch_byte(
    legacy_hex(legacy_golden_footer_hex()),
    0,
    0x45,
  )
  let v2magic = legacy_patch_byte(
    legacy_patch_byte(
      legacy_patch_byte(v2ish, 0, 0x45),
      7,
      0x32,
    ),
    0,
    0x45,
  )
  // Build literal EMOONPK2 magic at offset 0; checksum is irrelevant because
  // magic is checked before checksum in decode_footer.
  let magic2 = legacy_concat([b"EMOONPK2", legacy_hex(legacy_golden_footer_hex())[8:160].to_owned()])
  assert_false(@legacy.has_legacy_footer_magic(magic2))
  assert_eq(legacy_footer_decode_error(magic2), "FooterMagicMismatch")
  ignore(v2magic)
}

///|
test "legacy footer decode rejects size, magic, checksum, version, length, flags, and count" {
  let golden = legacy_hex(legacy_golden_footer_hex())
  assert_eq(legacy_footer_decode_error(golden[:159].to_owned()), "FooterSizeInvalid")
  assert_eq(
    legacy_footer_decode_error(legacy_concat([golden, b"\x00"])),
    "FooterSizeInvalid",
  )
  assert_eq(
    legacy_footer_decode_error(legacy_patch_byte(golden, 0, 0x00)),
    "FooterMagicMismatch",
  )
  assert_eq(
    legacy_footer_decode_error(legacy_patch_byte(golden, 127, golden[127].to_int() ^ 1)),
    "FooterChecksumMismatch",
  )
  assert_eq(
    legacy_footer_decode_error(legacy_patch_byte(golden, 159, golden[159].to_int() ^ 1)),
    "FooterChecksumMismatch",
  )
  let version2 = legacy_seal_footer(legacy_patch_u32(golden, 8, 2U))
  assert_eq(legacy_footer_decode_error(version2), "FooterVersionMismatch")
  let length161 = legacy_seal_footer(legacy_patch_u32(golden, 12, 161U))
  assert_eq(legacy_footer_decode_error(length161), "FooterLengthMismatch")
  let flags = legacy_seal_footer(legacy_patch_u64(golden, 120, 1UL))
  assert_eq(legacy_footer_decode_error(flags), "FooterFlagsNonZero")
  let too_many = legacy_seal_footer(
    legacy_patch_u64(golden, 112, 1000001UL),
  )
  assert_eq(
    legacy_footer_decode_error(too_many),
    "FooterEntryCountExceedsLimit",
  )
  // Exactly the limit is accepted by footer decode.
  let max_count = legacy_seal_footer(
    legacy_patch_u64(golden, 112, 1000000UL),
  )
  assert_eq(@legacy.decode_legacy_footer(max_count).entry_count, 1000000UL)
}

///|
test "legacy footer geometry enforces exact EOF, nonzero offsets, bounds, and overflow" {
  let golden = legacy_hex(legacy_golden_footer_hex())
  let footer = @legacy.decode_legacy_footer(golden)
  @legacy.validate_legacy_footer_geometry(footer, 688UL)
  assert_eq(legacy_geometry_error(footer, 687UL), "FooterNotAtEndOfFile")
  assert_eq(legacy_geometry_error(footer, 689UL), "FooterNotAtEndOfFile")
  assert_eq(legacy_geometry_error(footer, 127UL), "FileShorterThanFooter")
  let zero_offset = legacy_seal_footer(legacy_patch_u64(golden, 16, 0UL))
  assert_eq(
    legacy_geometry_error(@legacy.decode_legacy_footer(zero_offset), 560UL),
    "PayloadOffsetZero",
  )
  let zero_manifest_len = legacy_seal_footer(legacy_patch_u64(golden, 40, 0UL))
  assert_eq(
    legacy_geometry_error(@legacy.decode_legacy_footer(zero_manifest_len), 374UL),
    "ManifestLengthInvalid",
  )
  let huge_manifest = legacy_seal_footer(
    legacy_patch_u64(golden, 40, 134217729UL),
  )
  assert_eq(
    legacy_geometry_error(@legacy.decode_legacy_footer(huge_manifest), 0xFFFFFFFFUL),
    "ManifestLengthInvalid",
  )
  // Exactly 128 MiB manifest length is in bounds (fails later only at EOF mismatch).
  let max_manifest = legacy_seal_footer(
    legacy_patch_u64(golden, 40, 134217728UL),
  )
  assert_eq(
    legacy_geometry_error(@legacy.decode_legacy_footer(max_manifest), 214UL + 134217728UL + 160UL),
    "NO_ERROR",
  )
  let gap = legacy_seal_footer(legacy_patch_u64(golden, 32, 215UL))
  assert_eq(
    legacy_geometry_error(@legacy.decode_legacy_footer(gap), 689UL),
    "ManifestDoesNotFollowPayload",
  )
  // Overflowing payload extent: payload_offset=max, payload_length=1.
  let overflow = legacy_seal_footer(
    legacy_patch_u64(
      legacy_patch_u64(golden, 16, UInt64::lnot(0UL)),
      24,
      1UL,
    ),
  )
  assert_eq(
    legacy_geometry_error(@legacy.decode_legacy_footer(overflow), 1000UL),
    "IntegerOverflow",
  )
  // Overflowing manifest+footer extent.
  let overflow_manifest = legacy_seal_footer(
    legacy_patch_u64(
      legacy_patch_u64(
        legacy_patch_u64(
          legacy_patch_u64(
            golden,
            16,
            UInt64::lnot(0UL) - 150UL,
          ),
          24,
          50UL,
        ),
        32,
        UInt64::lnot(0UL) - 100UL,
      ),
      40,
      200UL,
    ),
  )
  assert_eq(
    legacy_geometry_error(@legacy.decode_legacy_footer(overflow_manifest), 1000UL),
    "IntegerOverflow",
  )
  // Empty payload (zero entries, header-only manifest) is valid geometry.
  let empty_manifest = legacy_concat([
    b"EMOONMF1",
    legacy_hex("01000000000000000000000000000000"),
  ])
  // 24-byte manifest header: magic + version + flags + count 0.
  assert_eq(empty_manifest.length(), 24)
  let empty_footer = legacy_seal_footer(
    legacy_patch_u64(
      legacy_patch_u64(
        legacy_patch_u64(
          legacy_patch_u64(
            legacy_patch_u64(golden, 24, 0UL),
            32,
            192UL,
          ),
          40,
          24UL,
        ),
        112,
        0UL,
      ),
      48,
      0UL,
    ),
  )
  // payload_offset=128, payload_length=0, manifest_offset must equal 128;
  // correct it: manifest_offset=128, manifest_length=24, file_size=128+24+160.
  let empty_footer2 = legacy_seal_footer(
    legacy_patch_u64(empty_footer, 32, 128UL),
  )
  let empty = @legacy.decode_legacy_footer(empty_footer2)
  @legacy.validate_legacy_footer_geometry(empty, 312UL)
  let empty_parsed = @legacy.decode_legacy_manifest(empty_manifest, 0UL, 0UL)
  assert_eq(empty_parsed.entries.length(), 0)
  // The golden payload checksum bytes do not affect geometry.
  assert_true(empty.payload_sha256.length() == 32)
}

///|
test "legacy manifest decode rejects header, count, entry, boolean, truncation, and trailing failures" {
  let golden = legacy_hex(legacy_golden_manifest_hex())
  let footer = @legacy.decode_legacy_footer(legacy_hex(legacy_golden_footer_hex()))
  assert_eq(
    legacy_manifest_error(golden[:23].to_owned(), 86UL, 4UL),
    "ManifestTooShort",
  )
  assert_eq(
    legacy_manifest_error(legacy_patch_byte(golden, 0, 0x00), 86UL, 4UL),
    "ManifestMagicMismatch",
  )
  assert_eq(
    legacy_manifest_error(legacy_patch_u32(golden, 8, 2U), 86UL, 4UL),
    "ManifestVersionMismatch",
  )
  assert_eq(
    legacy_manifest_error(legacy_patch_u32(golden, 12, 1U), 86UL, 4UL),
    "ManifestFlagsNonZero",
  )
  assert_eq(
    legacy_manifest_error(golden, 86UL, 3UL),
    "ManifestCountMismatch",
  )
  let header = golden[:24].to_owned()
  // Header count 1,000,001 with matching expected count is rejected by the
  // entry limit before any per-entry read.
  let huge_count = legacy_concat([
    legacy_patch_u64(header, 16, 1000001UL),
    golden[24:].to_owned(),
  ])
  assert_eq(
    legacy_manifest_error(huge_count, 86UL, 1000001UL),
    "ManifestEntryCountExceedsLimit",
  )
  assert_eq(
    legacy_manifest_error(
      legacy_patch_u32(golden, 24, 0U),
      86UL,
      4UL,
    ),
    "ManifestPathLengthInvalid",
  )
  assert_eq(
    legacy_manifest_error(
      legacy_patch_u32(golden, 24, 4097U),
      86UL,
      4UL,
    ),
    "ManifestPathLengthInvalid",
  )
  // Path length claims more bytes than remain in the manifest.
  let overlong_path = legacy_concat([
    golden[:24].to_owned(),
    legacy_patch_u32(golden[24:88].to_owned(), 0, 4080U),
    golden[88:].to_owned(),
  ])
  assert_eq(
    legacy_manifest_error(overlong_path, 86UL, 4UL),
    "ManifestPathTruncated",
  )
  // Executable field must be exactly 0 or 1.
  let bad_exec = legacy_patch_u32(golden, 24 + 4, 2U)
  assert_eq(
    legacy_manifest_error(bad_exec, 86UL, 4UL),
    "ManifestExecutableNotBoolean",
  )
  // Trailing byte after all entries.
  assert_eq(
    legacy_manifest_error(legacy_concat([golden, b"\x00"]), 86UL, 4UL),
    "ManifestTrailingBytes",
  )
  // Fixed record truncated inside the first entry.
  assert_eq(
    legacy_manifest_error(golden[:24 + 63].to_owned(), 86UL, 4UL),
    "ManifestEntryTruncated",
  )
  // Footer hash covers the complete manifest bytes.
  assert_eq(
    legacy_expect_error(fn() {
      ignore(
        @legacy.decode_legacy_metadata(
          legacy_hex(legacy_golden_footer_hex()),
          legacy_patch_byte(golden, 30, 1),
        ),
      )
    }),
    "ManifestHashMismatch",
  )
  ignore(footer)
}

///|
test "legacy manifest extents must be ordered, contiguous, non-overlapping, >=4, and cover payload" {
  let footer = @legacy.decode_legacy_footer(
    legacy_hex(legacy_golden_footer_hex()),
  )
  ignore(footer)
  let paths : Array[Bytes] = [b"a", b"b"]
  let valid = legacy_build_manifest_for_test(paths, [10UL, 20UL], 30UL, 0U)
  let parsed = @legacy.decode_legacy_manifest(valid, 30UL, 2UL)
  assert_eq(parsed.entries.length(), 2)
  assert_eq(parsed.entries[1].compressed_offset, 10UL)
  assert_eq(parsed.entries[1].compressed_length, 20UL)
  // Last extent too short (<4 bytes).
  let too_short = legacy_build_manifest_for_test(paths, [10UL, 3UL], 13UL, 0U)
  assert_eq(legacy_manifest_error(too_short, 13UL, 2UL), "EntryCompressedLengthTooShort")
  // Payload coverage mismatch.
  assert_eq(legacy_manifest_error(valid, 31UL, 2UL), "PayloadNotExactlyCovered")
  assert_eq(legacy_manifest_error(valid, 29UL, 2UL), "PayloadNotExactlyCovered")
  // Build a gap/overlap by patching the second entry's compressed_offset.
  // Entry layout: header 24, first fixed 64 + path1(1) = 89, second fixed at
  // 24+65=89; compressed_offset field at +16.
  let second_fixed = 24 + 65
  let gap = legacy_patch_u64(valid, second_fixed + 16, 11UL)
  assert_eq(legacy_manifest_error(gap, 30UL, 2UL), "EntryExtentsNotContiguous")
  let overlap = legacy_patch_u64(valid, second_fixed + 16, 9UL)
  assert_eq(legacy_manifest_error(overlap, 30UL, 2UL), "EntryExtentsNotContiguous")
  let nonzero_start = legacy_patch_u64(valid, 24 + 16, 1UL)
  assert_eq(legacy_manifest_error(nonzero_start, 30UL, 2UL), "EntryExtentsNotContiguous")
  // Extent sum overflow: first length max_u64, second offset = max (wrap).
  let overflow = legacy_build_manifest_for_test(paths, [UInt64::lnot(0UL), 10UL], 9UL, 0U)
  assert_eq(legacy_manifest_error(overflow, 9UL, 2UL), "IntegerOverflow")
  // Duplicate and unsorted paths.
  let duplicates = legacy_build_manifest_for_test([b"a", b"a"], [10UL, 10UL], 20UL, 0U)
  assert_eq(legacy_manifest_error(duplicates, 20UL, 2UL), "ManifestDuplicatePath")
  let unsorted = legacy_build_manifest_for_test([b"b", b"a"], [10UL, 10UL], 20UL, 0U)
  assert_eq(legacy_manifest_error(unsorted, 20UL, 2UL), "ManifestEntriesNotSorted")
  // Bytewise unsigned ordering: 0x7f < 0x80, and shorter prefix sorts first.
  let unsigned_order = legacy_build_manifest_for_test(
    [legacy_hex("61"), legacy_hex("61ff"), legacy_hex("62")],
    [4UL, 4UL, 4UL],
    12UL,
    0U,
  )
  assert_eq(@legacy.decode_legacy_manifest(unsigned_order, 12UL, 3UL).entries.length(), 3)
  assert_true(@legacy.legacy_path_less_bytewise(b"a", b"a/b"))
  assert_true(@legacy.legacy_path_less_bytewise(legacy_hex("7f"), legacy_hex("80")))
  assert_false(@legacy.legacy_path_less_bytewise(legacy_hex("80"), legacy_hex("7f")))
  // Extent magic helper: regular frame accepted, skippable rejected.
  let golden_payload = legacy_hex(legacy_golden_payload_hex())
  assert_true(@legacy.legacy_extent_has_zstd_magic(golden_payload[:4]))
  assert_false(@legacy.legacy_extent_has_zstd_magic(legacy_hex("502a4d1800000000")))
  assert_false(@legacy.legacy_extent_has_zstd_magic(b"\x28\xb5\x2f"))
}

///|
test "legacy relative path policy matches v1 raw byte rules and boundaries" {
  // Valid: ordinary, nested, raw non-UTF-8, backslash/control bytes, dot
  // prefixes that are not exactly "."/"..", leading dash, trailing spaces.
  let valid_paths : Array[Bytes] = [
    b"a",
    b"a/b/c.txt",
    legacy_hex("7261772d802e62696e"),
    legacy_hex("615c62"),
    legacy_hex("610162"),
    b".hidden",
    b"..hidden",
    b"a/.../b",
    b"-leading",
  ]
  for path in valid_paths {
    let components = @legacy.split_legacy_path(path)
    assert_true(components.length() > 0)
  }
  assert_eq(legacy_path_error(b""), "PathEmpty")
  assert_eq(legacy_path_error(b"/absolute"), "PathAbsolute")
  assert_eq(legacy_path_error(b"a/"), "PathTrailingSlash")
  assert_eq(legacy_path_error(b"a\x00b"), "PathNulByte")
  assert_eq(legacy_path_error(b"a//b"), "PathEmptyComponent")
  assert_eq(legacy_path_error(b"."), "PathTraversalComponent")
  assert_eq(legacy_path_error(b".."), "PathTraversalComponent")
  assert_eq(legacy_path_error(b"a/./b"), "PathTraversalComponent")
  assert_eq(legacy_path_error(b"a/../b"), "PathTraversalComponent")
  assert_eq(legacy_path_error(b"a/..hidden/b"), "NO_ERROR")
  // Component length boundary 255 accepted, 256 rejected.
  let comp255 = Bytes::make(255, b'a')
  assert_eq(legacy_path_error(comp255), "NO_ERROR")
  let comp256 = Bytes::make(256, b'a')
  assert_eq(legacy_path_error(comp256), "PathTooLongComponent")
  // Depth boundary 128 accepted, 129 rejected.
  let depth : Array[Byte] = []
  let mut i = 0
  while i < 128 {
    if i > 0 {
      depth.push(b'/')
    }
    depth.push(b'a')
    i += 1
  }
  let path128 = Bytes::from_array(depth)
  assert_eq(legacy_path_error(path128), "NO_ERROR")
  let deeper : Array[Byte] = []
  for byte in depth {
    deeper.push(byte)
  }
  deeper.push(b'/')
  deeper.push(b'a')
  let path129 = Bytes::from_array(deeper)
  assert_eq(legacy_path_error(path129), "PathTooDeep")
  // Total length boundary 4096 accepted; 4097 rejected before component scan.
  let big_components : Array[Byte] = []
  let comp240 = Bytes::make(240, b'b')
  let mut c = 0
  while c < 17 {
    if c > 0 {
      big_components.push(b'/')
    }
    for byte in comp240 {
      big_components.push(byte)
    }
    c += 1
  }
  let path4096 = Bytes::from_array(big_components)
  assert_eq(path4096.length(), 4096)
  assert_eq(legacy_path_error(path4096), "NO_ERROR")
  let too_long : Array[Byte] = []
  for byte in big_components {
    too_long.push(byte)
  }
  too_long.push(b'c')
  let path4097 = Bytes::from_array(too_long)
  assert_eq(legacy_path_error(path4097), "PathTooLong")
}
