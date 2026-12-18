///|
fn catch_footer_build(
  payload_size : UInt64,
  manifest_size : UInt64,
  entry_count : UInt64,
  chunk_count : UInt64,
  payload_sha256 : Bytes,
  manifest_sha256 : Bytes,
) -> @format.FormatError? {
  try {
    ignore(
      @format.Footer::build(
        payload_size~,
        manifest_size~,
        entry_count~,
        chunk_count~,
        payload_sha256~,
        manifest_sha256~,
      ),
    )
    None
  } catch {
    e => Some(e)
  }
}

///|
fn sample_footer() -> @format.Footer {
  must_footer(
    82UL,
    768UL,
    5UL,
    4UL,
    digest_of(b"payload-sample"),
    digest_of(b"manifest-sample"),
  )
}

///|
fn sample_footer_bytes() -> Bytes {
  must_footer_bytes(sample_footer())
}

///|
test "footer build/encode/decode roundtrip and canonical fields" {
  let footer = sample_footer()
  let bytes = must_footer_bytes(footer)
  assert_eq(bytes.length(), 256)
  assert_eq(bytes[0:8].to_owned(), b"EMOONPK2")
  assert_eq(bytes[8:10].to_owned(), b"\x00\x01") // footer_len = 256 LE
  assert_eq(bytes[10:12].to_owned(), b"\x02\x00") // version = 2 LE
  assert_eq(bytes[12:16].to_owned(), b"\x00\x00\x00\x00") // flags
  assert_eq(bytes[16:24].to_owned(), b"\x00\x00\x00\x00\x00\x00\x00\x00")
  // manifest_offset == payload_offset + payload_size == 82
  assert_eq(bytes[32:40].to_owned(), b"\x52\x00\x00\x00\x00\x00\x00\x00")
  // entry_count = 5, chunk_count = 4
  assert_eq(bytes[48:56].to_owned(), b"\x05\x00\x00\x00\x00\x00\x00\x00")
  assert_eq(bytes[56:64].to_owned(), b"\x04\x00\x00\x00\x00\x00\x00\x00")
  // image_size = 82 + 768 + 256 = 1106 = 0x452
  assert_eq(bytes[64:72].to_owned(), b"\x52\x04\x00\x00\x00\x00\x00\x00")
  assert_true(
    bytes[72:104].to_owned() == digest_of(b"payload-sample"),
  )
  assert_true(
    bytes[104:136].to_owned() == digest_of(b"manifest-sample"),
  )
  assert_eq(bytes[136:216].to_owned(), Bytes::make(80, b'\x00'))
  assert_true(bytes[216:248].to_owned() == digest_of(bytes[0:216]))
  assert_eq(bytes[248:256].to_owned(), b"2KPNOOME")

  let decoded = @format.decode_footer(bytes)
  assert_eq(decoded, footer)
  assert_true(decoded.footer_sha256 == digest_of(bytes[0:216]))
  assert_eq(decoded.payload_offset, 0UL)
  assert_eq(decoded.payload_size, 82UL)
  assert_eq(decoded.manifest_offset, 82UL)
  assert_eq(decoded.manifest_size, 768UL)
  assert_eq(decoded.entry_count, 5UL)
  assert_eq(decoded.chunk_count, 4UL)
  assert_eq(decoded.image_size, 1106UL)
  // Re-encoding a decoded footer is byte-identical.
  assert_true(must_footer_bytes(decoded) == bytes)
}

///|
test "footer encode always regenerates footer_sha256 and ignores stale value" {
  let footer = sample_footer()
  let canonical = must_footer_bytes(footer)
  let stale_sha : @format.Footer = {
    ..footer,
    footer_sha256: Bytes::make(32, b'\x00'),
  }
  let encoded = must_footer_bytes(stale_sha)
  assert_true(encoded == canonical)
  // The re-encoded footer decodes with the regenerated digest.
  let decoded = @format.decode_footer(encoded)
  assert_true(decoded.footer_sha256 == digest_of(encoded[0:216]))
}

///|
test "footer decode rejects wrong lengths" {
  let bytes = sample_footer_bytes()
  assert_eq(
    catch_footer_decode(b""),
    Some(@format.FormatError::FooterSizeInvalid),
  )
  assert_eq(
    catch_footer_decode(truncate_bytes(bytes, 255)),
    Some(@format.FormatError::FooterSizeInvalid),
  )
  assert_eq(
    catch_footer_decode(concat_bytes(bytes, b"\x00")),
    Some(@format.FormatError::FooterSizeInvalid),
  )
}

///|
test "footer decode rejects bad magic, length, version, flags, reserved" {
  let bytes = sample_footer_bytes()
  assert_eq(
    catch_footer_decode(patch_byte(bytes, 0, 0x45 ^ 0xFF)),
    Some(@format.FormatError::FooterMagicStartMismatch),
  )
  assert_eq(
    catch_footer_decode(patch_byte(bytes, 7, 0x00)),
    Some(@format.FormatError::FooterMagicStartMismatch),
  )
  assert_eq(
    catch_footer_decode(patch_byte(bytes, 248, 0x00)),
    Some(@format.FormatError::FooterMagicEndMismatch),
  )
  assert_eq(
    catch_footer_decode(patch_byte(bytes, 255, 0x00)),
    Some(@format.FormatError::FooterMagicEndMismatch),
  )
  assert_eq(
    catch_footer_decode(patch_u16_le(bytes, 8, 255U)),
    Some(@format.FormatError::FooterLengthInvalid),
  )
  assert_eq(
    catch_footer_decode(patch_u16_le(bytes, 8, 257U)),
    Some(@format.FormatError::FooterLengthInvalid),
  )
  assert_eq(
    catch_footer_decode(patch_u16_le(bytes, 10, 1U)),
    Some(@format.FormatError::UnsupportedFormatVersion),
  )
  assert_eq(
    catch_footer_decode(patch_u16_le(bytes, 10, 3U)),
    Some(@format.FormatError::UnsupportedFormatVersion),
  )
  assert_eq(
    catch_footer_decode(patch_u32_le(bytes, 12, 1U)),
    Some(@format.FormatError::ReservedFlagsNonZero),
  )
  assert_eq(
    catch_footer_decode(patch_u32_le(bytes, 12, 0x80000000U)),
    Some(@format.FormatError::ReservedFlagsNonZero),
  )
  assert_eq(
    catch_footer_decode(patch_byte(bytes, 136, 1)),
    Some(@format.FormatError::ReservedBytesNonZero),
  )
  assert_eq(
    catch_footer_decode(patch_byte(bytes, 215, 0x80)),
    Some(@format.FormatError::ReservedBytesNonZero),
  )
}

///|
test "footer decode rejects inconsistent offsets, sizes, and overflow" {
  let bytes = sample_footer_bytes()
  // payload_offset must be zero.
  let bad_payload_offset = patch_u64_le(bytes, 16, 1UL)
  assert_eq(
    catch_footer_decode(bad_payload_offset),
    Some(@format.FormatError::PayloadOffsetNonZero),
  )
  // manifest_offset must equal payload_offset + payload_size (= 82).
  let bad_manifest_offset = patch_u64_le(bytes, 32, 83UL)
  assert_eq(
    catch_footer_decode(bad_manifest_offset),
    Some(@format.FormatError::ManifestOffsetInconsistent),
  )
  // payload_size must be reflected by manifest_offset.
  let bad_payload_size = patch_u64_le(bytes, 24, 81UL)
  assert_eq(
    catch_footer_decode(bad_payload_size),
    Some(@format.FormatError::ManifestOffsetInconsistent),
  )
  // image_size must be manifest_offset + manifest_size + 256 (= 1106).
  let bad_image_size = patch_u64_le(bytes, 64, 1107UL)
  assert_eq(
    catch_footer_decode(bad_image_size),
    Some(@format.FormatError::ImageSizeInconsistent),
  )
  let short_image_size = patch_u64_le(bytes, 64, 1105UL)
  assert_eq(
    catch_footer_decode(short_image_size),
    Some(@format.FormatError::ImageSizeInconsistent),
  )
  // UInt64 overflow in payload_offset + payload_size.
  let max_u64 = UInt64::lnot(0UL)
  let overflow_payload = patch_u64_le(bytes, 16, max_u64)
  let overflow_payload = patch_u64_le(overflow_payload, 24, 2UL)
  assert_eq(
    catch_footer_decode(overflow_payload),
    Some(@format.FormatError::IntegerOverflow),
  )
  // UInt64 overflow in manifest_offset + manifest_size.
  let overflow_manifest = patch_u64_le(bytes, 32, max_u64)
  let overflow_manifest = patch_u64_le(overflow_manifest, 40, 2UL)
  assert_eq(
    catch_footer_decode(overflow_manifest),
    Some(@format.FormatError::IntegerOverflow),
  )
  // image_end = manifest_end + 256 overflow.
  let overflow_image = patch_u64_le(bytes, 32, max_u64 - 100UL)
  let overflow_image = patch_u64_le(overflow_image, 40, 200UL)
  assert_eq(
    catch_footer_decode(overflow_image),
    Some(@format.FormatError::IntegerOverflow),
  )
}

///|
test "footer decode enforces manifest size, entry count, and chunk count limits" {
  let bytes = sample_footer_bytes()
  // manifest_size = limit + 1 (268435457) still fits arithmetic, then fails limit.
  let too_big_manifest = patch_u64_le(bytes, 40, 268435457UL)
  assert_eq(
    catch_footer_decode(too_big_manifest),
    Some(@format.FormatError::ManifestSizeExceedsLimit),
  )
  // Exactly the manifest size limit is allowed if consistent.
  let at_limit = must_footer(
    0UL,
    268435456UL,
    0UL,
    0UL,
    @format.sha256_empty,
    @format.sha256_empty,
  )
  let at_limit_bytes = must_footer_bytes(at_limit)
  assert_true(@format.decode_footer(at_limit_bytes) == at_limit)
  // Entry count limit 1_000_000 allowed, +1 rejected.
  let too_many_entries = patch_u64_le(bytes, 48, 1000001UL)
  assert_eq(
    catch_footer_decode(too_many_entries),
    Some(@format.FormatError::EntryCountExceedsLimit),
  )
  let max_entries = patch_u64_le(bytes, 48, 1000000UL)
  assert_true(catch_footer_decode(reseal_footer(max_entries)) == None)
  // Chunk count limit 1_048_576 allowed, +1 rejected.
  let too_many_chunks = patch_u64_le(bytes, 56, 1048577UL)
  assert_eq(
    catch_footer_decode(too_many_chunks),
    Some(@format.FormatError::ChunkCountExceedsLimit),
  )
  let max_chunks = patch_u64_le(bytes, 56, 1048576UL)
  assert_true(catch_footer_decode(reseal_footer(max_chunks)) == None)
  // Huge counts above the limit are rejected without Int truncation.
  let huge_entries = patch_u64_le(bytes, 48, UInt64::lnot(0UL))
  assert_eq(
    catch_footer_decode(huge_entries),
    Some(@format.FormatError::EntryCountExceedsLimit),
  )
}

///|
test "footer decode rejects footer hash mismatch" {
  let bytes = sample_footer_bytes()
  // Flip a byte of payload_sha256 without updating footer_sha256.
  assert_eq(
    catch_footer_decode(flip_byte(bytes, 72)),
    Some(@format.FormatError::FooterHashMismatch),
  )
  // Flip a byte of manifest_sha256.
  assert_eq(
    catch_footer_decode(flip_byte(bytes, 135)),
    Some(@format.FormatError::FooterHashMismatch),
  )
  // Flip a byte of footer_sha256 itself.
  assert_eq(
    catch_footer_decode(flip_byte(bytes, 216)),
    Some(@format.FormatError::FooterHashMismatch),
  )
  assert_eq(
    catch_footer_decode(flip_byte(bytes, 247)),
    Some(@format.FormatError::FooterHashMismatch),
  )
}

///|
test "footer build validates digests, limits, and overflow" {
  let digest = @format.sha256_empty
  assert_eq(
    catch_footer_build(0UL, 0UL, 0UL, 0UL, Bytes::make(31, b'\x00'), digest),
    Some(@format.FormatError::DigestLengthInvalid),
  )
  assert_eq(
    catch_footer_build(0UL, 0UL, 0UL, 0UL, Bytes::make(33, b'\x00'), digest),
    Some(@format.FormatError::DigestLengthInvalid),
  )
  assert_eq(
    catch_footer_build(0UL, 0UL, 0UL, 0UL, digest, Bytes::make(0, b'\x00')),
    Some(@format.FormatError::DigestLengthInvalid),
  )
  assert_eq(
    catch_footer_build(0UL, 268435457UL, 0UL, 0UL, digest, digest),
    Some(@format.FormatError::ManifestSizeExceedsLimit),
  )
  assert_eq(
    catch_footer_build(0UL, 0UL, 1000001UL, 0UL, digest, digest),
    Some(@format.FormatError::EntryCountExceedsLimit),
  )
  assert_eq(
    catch_footer_build(0UL, 0UL, 0UL, 1048577UL, digest, digest),
    Some(@format.FormatError::ChunkCountExceedsLimit),
  )
  let max_u64 = UInt64::lnot(0UL)
  assert_eq(
    catch_footer_build(max_u64, 0UL, 0UL, 0UL, digest, digest),
    Some(@format.FormatError::IntegerOverflow),
  )
  assert_eq(
    catch_footer_build(0UL, max_u64, 0UL, 0UL, digest, digest),
    Some(@format.FormatError::IntegerOverflow),
  )
  assert_eq(
    catch_footer_build(100UL, max_u64 - 100UL, 0UL, 10UL, digest, digest),
    Some(@format.FormatError::IntegerOverflow),
  )
}

///|
test "footer encode validates layout and digests of manually built structs" {
  let footer = sample_footer()
  let bad_offset : @format.Footer = { ..footer, payload_offset: 1UL }
  assert_eq(
    catch_footer_encode(bad_offset),
    Some(@format.FormatError::PayloadOffsetNonZero),
  )
  let bad_manifest_offset : @format.Footer = {
    ..footer,
    manifest_offset: 83UL,
  }
  assert_eq(
    catch_footer_encode(bad_manifest_offset),
    Some(@format.FormatError::ManifestOffsetInconsistent),
  )
  let bad_image : @format.Footer = { ..footer, image_size: 1UL }
  assert_eq(
    catch_footer_encode(bad_image),
    Some(@format.FormatError::ImageSizeInconsistent),
  )
  let bad_digest : @format.Footer = {
    ..footer,
    payload_sha256: Bytes::make(31, b'\x00'),
  }
  assert_eq(
    catch_footer_encode(bad_digest),
    Some(@format.FormatError::DigestLengthInvalid),
  )
  let bad_digest2 : @format.Footer = {
    ..footer,
    manifest_sha256: Bytes::make(33, b'\x00'),
  }
  assert_eq(
    catch_footer_encode(bad_digest2),
    Some(@format.FormatError::DigestLengthInvalid),
  )
  let bad_limit : @format.Footer = {
    ..footer,
    entry_count: 1000001UL,
  }
  assert_eq(
    catch_footer_encode(bad_limit),
    Some(@format.FormatError::EntryCountExceedsLimit),
  )
}

///|
test "image extent check rejects trailing bytes, truncation, and overflow" {
  let footer = must_footer(
    0UL,
    0UL,
    0UL,
    0UL,
    @format.sha256_empty,
    @format.sha256_empty,
  )
  assert_eq(footer.image_size, 256UL)
  assert_true(catch_validate_extent(footer, 0UL, 256UL) == None)
  assert_true(catch_validate_extent(footer, 10UL, 266UL) == None)
  // Trailing byte / file larger than image at offset 0.
  assert_eq(
    catch_validate_extent(footer, 0UL, 257UL),
    Some(@format.FormatError::ImageExtentMismatch),
  )
  // Truncated image / footer not ending at EOF.
  assert_eq(
    catch_validate_extent(footer, 0UL, 255UL),
    Some(@format.FormatError::ImageExtentMismatch),
  )
  assert_eq(
    catch_validate_extent(footer, 1UL, 256UL),
    Some(@format.FormatError::ImageExtentMismatch),
  )
  // Overflow image_start + image_size.
  assert_eq(
    catch_validate_extent(footer, UInt64::lnot(0UL), 256UL),
    Some(@format.FormatError::IntegerOverflow),
  )
}
