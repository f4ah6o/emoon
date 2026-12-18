///|
fn catch_encode_metadata(
  manifest : @format.Manifest,
  payload_sha256 : Bytes,
) -> @format.FormatError? {
  try {
    ignore(@format.encode_metadata(manifest, payload_sha256))
    None
  } catch {
    e => Some(e)
  }
}

///|
test "encode_metadata generates manifest and footer hashes; decode_metadata verifies" {
  let manifest = base_single_store_manifest()
  let payload = b"abc"
  let metadata = @format.encode_metadata(manifest, digest_of(payload))
  assert_eq(metadata.manifest_bytes.length(), 189)
  assert_eq(metadata.footer_bytes.length(), 256)
  let footer = @format.decode_footer(metadata.footer_bytes)
  assert_eq(footer.payload_offset, 0UL)
  assert_eq(footer.payload_size, 3UL)
  assert_eq(footer.manifest_offset, 3UL)
  assert_eq(footer.manifest_size, 189UL)
  assert_eq(footer.entry_count, 1UL)
  assert_eq(footer.chunk_count, 1UL)
  assert_eq(footer.image_size, 448UL)
  assert_true(footer.payload_sha256 == digest_of(payload))
  assert_true(footer.manifest_sha256 == digest_of(metadata.manifest_bytes))
  assert_true(footer.footer_sha256 == digest_of(metadata.footer_bytes[0:216]))
  let decoded = @format.decode_metadata(
    metadata.footer_bytes,
    metadata.manifest_bytes,
  )
  assert_eq(decoded.footer, footer)
  assert_eq(decoded.manifest, manifest)
  // encode_metadata rejects malformed hashes and invalid manifests.
  assert_eq(
    catch_encode_metadata(manifest, Bytes::make(31, b'\x00')),
    Some(@format.FormatError::DigestLengthInvalid),
  )
  let invalid_manifest = @format.Manifest::new(
    entries=[entry_for("a", b"abcd", 0UL, 1UL, false)],
    chunks=[store_chunk_at(0UL, b"abc")],
  )
  assert_eq(
    catch_encode_metadata(invalid_manifest, digest_of(payload)),
    Some(@format.FormatError::EntryPlaintextSizeMismatch),
  )
}

///|
test "decode_metadata rejects footer hash, size, count, and payload-size mismatches" {
  let manifest = base_single_store_manifest()
  let metadata = @format.encode_metadata(manifest, digest_of(b"abc"))
  let footer_bytes = metadata.footer_bytes
  let manifest_bytes = metadata.manifest_bytes
  // Corrupt footer_sha256 / body.
  assert_eq(
    catch_metadata_decode(flip_byte(footer_bytes, 216), manifest_bytes),
    Some(@format.FormatError::FooterHashMismatch),
  )
  assert_eq(
    catch_metadata_decode(flip_byte(footer_bytes, 72), manifest_bytes),
    Some(@format.FormatError::FooterHashMismatch),
  )
  // Footer size field inconsistent with supplied manifest bytes.
  assert_eq(
    catch_metadata_decode(footer_bytes, concat_bytes(manifest_bytes, b"\x00")),
    Some(@format.FormatError::ManifestSizeMismatch),
  )
  assert_eq(
    catch_metadata_decode(footer_bytes, truncate_bytes(manifest_bytes, 188)),
    Some(@format.FormatError::ManifestSizeMismatch),
  )
  // Same-length manifest bytes with changed content fail the manifest hash
  // before manifest field parsing.
  assert_eq(
    catch_metadata_decode(footer_bytes, flip_byte(manifest_bytes, 36)),
    Some(@format.FormatError::ManifestHashMismatch),
  )
  // Wrong footer size is FooterSizeInvalid.
  assert_eq(
    catch_metadata_decode(truncate_bytes(footer_bytes, 255), manifest_bytes),
    Some(@format.FormatError::FooterSizeInvalid),
  )
  // Counts / payload size in footer disagree with a validly hashed manifest.
  let manifest_sha = digest_of(manifest_bytes)
  let bad_entry_count = must_footer_bytes(
    must_footer(
      3UL,
      189UL,
      2UL,
      1UL,
      digest_of(b"abc"),
      manifest_sha,
    ),
  )
  assert_eq(
    catch_metadata_decode(bad_entry_count, manifest_bytes),
    Some(@format.FormatError::EntryCountMismatch),
  )
  let bad_chunk_count = must_footer_bytes(
    must_footer(
      3UL,
      189UL,
      1UL,
      2UL,
      digest_of(b"abc"),
      manifest_sha,
    ),
  )
  assert_eq(
    catch_metadata_decode(bad_chunk_count, manifest_bytes),
    Some(@format.FormatError::ChunkCountMismatch),
  )
  let bad_payload_size = must_footer_bytes(
    must_footer(
      4UL,
      189UL,
      1UL,
      1UL,
      digest_of(b"abcd"),
      manifest_sha,
    ),
  )
  assert_eq(
    catch_metadata_decode(bad_payload_size, manifest_bytes),
    Some(@format.FormatError::PayloadSizeMismatch),
  )
}

///|
test "decode_metadata propagates manifest validation errors after hash verification" {
  // Raw manifest with duplicate paths, sealed by a footer whose manifest hash
  // matches those exact (invalid) manifest bytes.
  let raw = raw_two_empty_entries_manifest("a", "a")
  let raw_sha = digest_of(raw)
  let footer_bytes = must_footer_bytes(
    must_footer(
      0UL,
      raw.length().to_uint64(),
      2UL,
      0UL,
      @format.sha256_empty,
      raw_sha,
    ),
  )
  assert_eq(
    catch_metadata_decode(footer_bytes, raw),
    Some(@format.FormatError::PathDuplicate),
  )
  let raw_unsorted = raw_two_empty_entries_manifest("b", "a")
  let footer_unsorted = must_footer_bytes(
    must_footer(
      0UL,
      raw_unsorted.length().to_uint64(),
      2UL,
      0UL,
      @format.sha256_empty,
      digest_of(raw_unsorted),
    ),
  )
  assert_eq(
    catch_metadata_decode(footer_unsorted, raw_unsorted),
    Some(@format.FormatError::PathUnsorted),
  )
  let raw_conflict = raw_two_empty_entries_manifest("a", "a/b")
  let footer_conflict = must_footer_bytes(
    must_footer(
      0UL,
      raw_conflict.length().to_uint64(),
      2UL,
      0UL,
      @format.sha256_empty,
      digest_of(raw_conflict),
    ),
  )
  assert_eq(
    catch_metadata_decode(footer_conflict, raw_conflict),
    Some(@format.FormatError::PathDirectoryFileConflict),
  )
}

///|
test "validate_footer_manifest cross-checks counts and payload coverage" {
  let manifest = base_single_store_manifest()
  let manifest_bytes = must_manifest_bytes(manifest)
  let manifest_sha = digest_of(manifest_bytes)
  let good = must_footer(3UL, 189UL, 1UL, 1UL, digest_of(b"abc"), manifest_sha)
  assert_eq(catch_footer_manifest(good, manifest), None)
  let bad_entries = must_footer(3UL, 189UL, 2UL, 1UL, digest_of(b"abc"), manifest_sha)
  assert_eq(
    catch_footer_manifest(bad_entries, manifest),
    Some(@format.FormatError::EntryCountMismatch),
  )
  let bad_chunks = must_footer(3UL, 189UL, 1UL, 2UL, digest_of(b"abc"), manifest_sha)
  assert_eq(
    catch_footer_manifest(bad_chunks, manifest),
    Some(@format.FormatError::ChunkCountMismatch),
  )
  let bad_payload = must_footer(4UL, 189UL, 1UL, 1UL, digest_of(b"abcd"), manifest_sha)
  assert_eq(
    catch_footer_manifest(bad_payload, manifest),
    Some(@format.FormatError::PayloadSizeMismatch),
  )
  // Manifest size in footer is allowed to differ here; decode_metadata checks
  // the exact manifest byte length separately.
  let different_manifest_size = must_footer(
    3UL,
    190UL,
    1UL,
    1UL,
    digest_of(b"abc"),
    manifest_sha,
  )
  assert_eq(catch_footer_manifest(different_manifest_size, manifest), None)
  // An invalid manifest is rejected by the cross-check too.
  let bad_manifest = @format.Manifest::new(
    entries=[entry_for("a", b"abcd", 0UL, 1UL, false)],
    chunks=[store_chunk_at(0UL, b"abc")],
  )
  assert_eq(
    catch_footer_manifest(good, bad_manifest),
    Some(@format.FormatError::EntryPlaintextSizeMismatch),
  )
}

///|
test "verify_chunk_stored and verify_chunk_plaintext enforce length and hash" {
  let plaintext = b"hello plaintext"
  let stored = b"opaque compressed bytes"
  let chunk = @format.Chunk::new(
    codec=@format.Codec::Deflate,
    stored_offset=0UL,
    stored_length=stored.length().to_uint64(),
    plaintext_length=plaintext.length().reinterpret_as_uint(),
    plaintext_sha256=digest_of(plaintext),
    stored_sha256=digest_of(stored),
  )
  assert_eq(catch_chunk_stored(chunk, stored), None)
  assert_eq(
    catch_chunk_stored(chunk, truncate_bytes(stored, stored.length() - 1)),
    Some(@format.FormatError::ChunkStoredLengthMismatch),
  )
  assert_eq(
    catch_chunk_stored(chunk, concat_bytes(stored, b"x")),
    Some(@format.FormatError::ChunkStoredLengthMismatch),
  )
  let damaged_stored = flip_byte(stored, 0)
  assert_eq(
    catch_chunk_stored(chunk, damaged_stored),
    Some(@format.FormatError::ChunkStoredHashMismatch),
  )
  assert_eq(catch_chunk_plaintext(chunk, plaintext), None)
  assert_eq(
    catch_chunk_plaintext(chunk, truncate_bytes(plaintext, plaintext.length() - 1)),
    Some(@format.FormatError::ChunkPlaintextLengthMismatch),
  )
  assert_eq(
    catch_chunk_plaintext(chunk, concat_bytes(plaintext, b"x")),
    Some(@format.FormatError::ChunkPlaintextLengthMismatch),
  )
  assert_eq(
    catch_chunk_plaintext(chunk, flip_byte(plaintext, 0)),
    Some(@format.FormatError::ChunkPlaintextHashMismatch),
  )
  // Store chunk: stored bytes are plaintext bytes and must satisfy both.
  let store = store_chunk_at(0UL, b"abc")
  assert_eq(catch_chunk_stored(store, b"abc"), None)
  assert_eq(catch_chunk_plaintext(store, b"abc"), None)
  assert_eq(
    catch_chunk_stored(store, b"abd"),
    Some(@format.FormatError::ChunkStoredHashMismatch),
  )
  assert_eq(
    catch_chunk_plaintext(store, b"abd"),
    Some(@format.FormatError::ChunkPlaintextHashMismatch),
  )
}

///|
test "verify_entry_plaintext and verify_payload_sha256 enforce length and hash" {
  let entry = entry_for("a", b"abc", 0UL, 1UL, false)
  assert_eq(catch_entry_plaintext(entry, b"abc"), None)
  assert_eq(
    catch_entry_plaintext(entry, b"ab"),
    Some(@format.FormatError::EntryPlaintextLengthMismatch),
  )
  assert_eq(
    catch_entry_plaintext(entry, b"abcd"),
    Some(@format.FormatError::EntryPlaintextLengthMismatch),
  )
  assert_eq(
    catch_entry_plaintext(entry, b"abd"),
    Some(@format.FormatError::EntryPlaintextHashMismatch),
  )
  let empty = empty_entry("empty", 0UL, 0UL)
  assert_eq(catch_entry_plaintext(empty, b""), None)
  assert_eq(
    catch_entry_plaintext(empty, b"x"),
    Some(@format.FormatError::EntryPlaintextLengthMismatch),
  )
  let payload = b"the exact stored payload"
  let footer = must_footer(
    payload.length().to_uint64(),
    189UL,
    1UL,
    1UL,
    digest_of(payload),
    @format.sha256_empty,
  )
  assert_eq(catch_payload(footer, payload), None)
  assert_eq(
    catch_payload(footer, truncate_bytes(payload, payload.length() - 1)),
    Some(@format.FormatError::PayloadSizeMismatch),
  )
  assert_eq(
    catch_payload(footer, concat_bytes(payload, b"x")),
    Some(@format.FormatError::PayloadSizeMismatch),
  )
  assert_eq(
    catch_payload(footer, flip_byte(payload, 0)),
    Some(@format.FormatError::PayloadHashMismatch),
  )
  // Empty payload uses SHA256(empty).
  let zero_payload_footer = must_footer(
    0UL,
    0UL,
    0UL,
    0UL,
    @format.sha256_empty,
    @format.sha256_empty,
  )
  assert_eq(catch_payload(zero_payload_footer, b""), None)
  assert_eq(
    catch_payload(zero_payload_footer, b"x"),
    Some(@format.FormatError::PayloadSizeMismatch),
  )
}
