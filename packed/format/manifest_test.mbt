///|
fn single_store_manifest_bytes() -> Bytes {
  must_manifest_bytes(base_single_store_manifest())
}

///|
test "manifest single store entry encode/decode roundtrip and exact layout" {
  let manifest = base_single_store_manifest()
  let bytes = single_store_manifest_bytes()
  assert_eq(bytes.length(), 189)
  // 32-byte header.
  assert_eq(bytes[0:8].to_owned(), b"EMANIF02")
  assert_eq(bytes[8:10].to_owned(), b"\x02\x00") // manifest_version 2
  assert_eq(bytes[10:12].to_owned(), b"\x20\x00") // header_len 32
  assert_eq(bytes[12:16].to_owned(), b"\x00\x00\x00\x00") // flags
  assert_eq(bytes[16:24].to_owned(), b"\x01\x00\x00\x00\x00\x00\x00\x00")
  assert_eq(bytes[24:32].to_owned(), b"\x01\x00\x00\x00\x00\x00\x00\x00")
  // Entry: u32 path_len=1, path "a", type=1, flags=0, reserved=0.
  assert_eq(bytes[32:36].to_owned(), b"\x01\x00\x00\x00")
  assert_eq(bytes[36].to_int(), 0x61)
  assert_eq(bytes[37].to_int(), 1) // regular file
  assert_eq(bytes[38].to_int(), 0) // not executable
  assert_eq(bytes[39:41].to_owned(), b"\x00\x00")
  assert_eq(bytes[41:49].to_owned(), b"\x03\x00\x00\x00\x00\x00\x00\x00")
  assert_true(bytes[49:81].to_owned() == digest_of(b"abc"))
  assert_eq(bytes[81:89].to_owned(), Bytes::make(8, b'\x00')) // first_chunk
  assert_eq(bytes[89:97].to_owned(), b"\x01\x00\x00\x00\x00\x00\x00\x00")
  // Chunk record at offset 97.
  assert_eq(bytes[97].to_int(), 1) // store
  assert_eq(bytes[98].to_int(), 0) // codec_flags
  assert_eq(bytes[99:101].to_owned(), b"\x00\x00") // reserved
  assert_eq(bytes[101:109].to_owned(), Bytes::make(8, b'\x00')) // stored_offset
  assert_eq(bytes[109:117].to_owned(), b"\x03\x00\x00\x00\x00\x00\x00\x00")
  assert_eq(bytes[117:121].to_owned(), b"\x03\x00\x00\x00")
  assert_eq(bytes[121:125].to_owned(), Bytes::make(4, b'\x00')) // reserved2
  assert_true(bytes[125:157].to_owned() == digest_of(b"abc"))
  assert_true(bytes[157:189].to_owned() == digest_of(b"abc"))
  // Decode roundtrip and re-encode identity.
  let decoded = @format.decode_manifest(bytes)
  assert_eq(decoded, manifest)
  assert_true(must_manifest_bytes(decoded) == bytes)
  assert_eq(@format.manifest_payload_size(decoded), 3UL)
  // The encoder and decoder share validation; encode validates too.
  assert_eq(catch_validate_manifest(manifest), None)
}

///|
test "empty distribution manifest and metadata are valid" {
  let empty = @format.Manifest::new()
  assert_eq(empty.entries.length(), 0)
  assert_eq(empty.chunks.length(), 0)
  let bytes = must_manifest_bytes(empty)
  assert_eq(bytes.length(), 32)
  assert_eq(bytes[0:8].to_owned(), b"EMANIF02")
  assert_eq(bytes[8:10].to_owned(), b"\x02\x00")
  assert_eq(bytes[10:12].to_owned(), b"\x20\x00")
  assert_eq(bytes[12:16].to_owned(), b"\x00\x00\x00\x00")
  assert_eq(bytes[16:32].to_owned(), Bytes::make(16, b'\x00'))
  let decoded = @format.decode_manifest(bytes)
  assert_eq(decoded, empty)
  assert_eq(@format.manifest_payload_size(decoded), 0UL)
  // Empty metadata: payload_size=0, manifest_size=32, image_size=288.
  let metadata = @format.encode_metadata(empty, @format.sha256_empty)
  assert_true(metadata.manifest_bytes == bytes)
  assert_eq(metadata.footer_bytes.length(), 256)
  let footer = @format.decode_footer(metadata.footer_bytes)
  assert_eq(footer.payload_offset, 0UL)
  assert_eq(footer.payload_size, 0UL)
  assert_eq(footer.manifest_offset, 0UL)
  assert_eq(footer.manifest_size, 32UL)
  assert_eq(footer.entry_count, 0UL)
  assert_eq(footer.chunk_count, 0UL)
  assert_eq(footer.image_size, 288UL)
  assert_true(footer.payload_sha256 == @format.sha256_empty)
  assert_true(footer.manifest_sha256 == digest_of(bytes))
  let roundtrip = @format.decode_metadata(metadata.footer_bytes, metadata.manifest_bytes)
  assert_eq(roundtrip.footer, footer)
  assert_eq(roundtrip.manifest, empty)
  assert_eq(catch_payload(footer, b""), None)
  // Empty metadata at EOF: image starts at 0 with length 288.
  assert_eq(catch_validate_extent(footer, 0UL, 288UL), None)
}

///|
test "empty file convention accepts canonical entry and rejects violations" {
  let manifest = manifest_of_paths(["empty.txt"])
  let bytes = must_manifest_bytes(manifest)
  let decoded = @format.decode_manifest(bytes)
  assert_eq(decoded, manifest)
  assert_eq(decoded.entries[0].plaintext_size, 0UL)
  assert_eq(decoded.entries[0].first_chunk, 0UL)
  assert_eq(decoded.entries[0].chunk_count, 0UL)
  assert_true(decoded.entries[0].plaintext_sha256 == @format.sha256_empty)
  // Entry layout for path "empty.txt" (9 bytes): header 32, path_len 4,
  // path 9 -> fixed part begins at 45; hash begins at 45 + 1+1+2+8 = 57.
  assert_eq(decoded.entries[0].path, "empty.txt")
  // Wrong empty-file hash at decode.
  assert_eq(
    catch_manifest_decode(flip_byte(bytes, 57)),
    Some(@format.FormatError::EmptyFileHashMismatch),
  )

  // first_chunk != 0 for an empty file.
  let bad_first = @format.Manifest::new(
    entries=[empty_entry("a", 1UL, 0UL)],
    chunks=[],
  )
  assert_eq(
    catch_manifest_encode(bad_first),
    Some(@format.FormatError::EmptyFileFirstChunkNonZero),
  )
  // chunk_count != 0 for an empty file.
  let bad_count = @format.Manifest::new(
    entries=[empty_entry("a", 0UL, 1UL)],
    chunks=[store_chunk_at(0UL, b"a")],
  )
  assert_eq(
    catch_manifest_encode(bad_count),
    Some(@format.FormatError::EmptyFileHasChunks),
  )
  // Wrong digest for an empty file (not SHA256(empty)).
  let bad_hash = @format.Manifest::new(
    entries=[
      @format.Entry::new(
        path="a",
        plaintext_size=0UL,
        plaintext_sha256=digest_of(b"x"),
        first_chunk=0UL,
        chunk_count=0UL,
      ),
    ],
    chunks=[],
  )
  assert_eq(
    catch_manifest_encode(bad_hash),
    Some(@format.FormatError::EmptyFileHashMismatch),
  )
  let zero_hash = @format.Manifest::new(
    entries=[
      @format.Entry::new(
        path="a",
        plaintext_size=0UL,
        plaintext_sha256=Bytes::make(32, b'\x00'),
        first_chunk=0UL,
        chunk_count=0UL,
      ),
    ],
    chunks=[],
  )
  assert_eq(
    catch_manifest_encode(zero_hash),
    Some(@format.FormatError::EmptyFileHashMismatch),
  )
}

///|
test "manifest header fields and truncation are rejected with specific errors" {
  let bytes = single_store_manifest_bytes()
  assert_eq(
    catch_manifest_decode(patch_byte(bytes, 0, 0x00)),
    Some(@format.FormatError::ManifestMagicMismatch),
  )
  assert_eq(
    catch_manifest_decode(patch_byte(bytes, 7, 0x33)),
    Some(@format.FormatError::ManifestMagicMismatch),
  )
  assert_eq(
    catch_manifest_decode(patch_u16_le(bytes, 8, 1U)),
    Some(@format.FormatError::UnsupportedManifestVersion),
  )
  assert_eq(
    catch_manifest_decode(patch_u16_le(bytes, 8, 3U)),
    Some(@format.FormatError::UnsupportedManifestVersion),
  )
  assert_eq(
    catch_manifest_decode(patch_u16_le(bytes, 10, 31U)),
    Some(@format.FormatError::ManifestHeaderLengthInvalid),
  )
  assert_eq(
    catch_manifest_decode(patch_u16_le(bytes, 10, 33U)),
    Some(@format.FormatError::ManifestHeaderLengthInvalid),
  )
  assert_eq(
    catch_manifest_decode(patch_u32_le(bytes, 12, 1U)),
    Some(@format.FormatError::ManifestFlagsNonZero),
  )
  assert_eq(
    catch_manifest_decode(patch_u32_le(bytes, 12, 0x80000000U)),
    Some(@format.FormatError::ManifestFlagsNonZero),
  )
  // Count limits in the manifest header (not just the footer).
  assert_eq(
    catch_manifest_decode(patch_u64_le(bytes, 16, 1000001UL)),
    Some(@format.FormatError::EntryCountExceedsLimit),
  )
  assert_eq(
    catch_manifest_decode(patch_u64_le(bytes, 16, UInt64::lnot(0UL))),
    Some(@format.FormatError::EntryCountExceedsLimit),
  )
  assert_eq(
    catch_manifest_decode(patch_u64_le(bytes, 24, 1048577UL)),
    Some(@format.FormatError::ChunkCountExceedsLimit),
  )
  assert_eq(
    catch_manifest_decode(patch_u64_le(bytes, 24, UInt64::lnot(0UL))),
    Some(@format.FormatError::ChunkCountExceedsLimit),
  )
  // Too short: empty and anything below the 32-byte header.
  assert_eq(
    catch_manifest_decode(b""),
    Some(@format.FormatError::ManifestTooShort),
  )
  assert_eq(
    catch_manifest_decode(truncate_bytes(bytes, 31)),
    Some(@format.FormatError::ManifestTooShort),
  )
  assert_eq(
    catch_manifest_decode(Bytes::make(32, b'\x00')),
    Some(@format.FormatError::ManifestMagicMismatch),
  )
  // Entry truncation at every structural boundary.
  for cut in [32, 35, 36, 40, 96] {
    assert_eq(
      catch_manifest_decode(truncate_bytes(bytes, cut)),
      Some(@format.FormatError::EntryTruncated),
    )
  }
  // Chunk truncation at start, middle, and final byte.
  for cut in [97, 100, 150, 188] {
    assert_eq(
      catch_manifest_decode(truncate_bytes(bytes, cut)),
      Some(@format.FormatError::ChunkTruncated),
    )
  }
  // No padding or trailing bytes are allowed.
  assert_eq(
    catch_manifest_decode(concat_bytes(bytes, b"\x00")),
    Some(@format.FormatError::ManifestTrailingBytes),
  )
  assert_eq(
    catch_manifest_decode(concat_bytes(bytes, b"\x00\x00\x00\x00")),
    Some(@format.FormatError::ManifestTrailingBytes),
  )
  // path_len zero / above 4096 are checked before slicing the path.
  assert_eq(
    catch_manifest_decode(patch_u32_le(bytes, 32, 0U)),
    Some(@format.FormatError::PathEmpty),
  )
  assert_eq(
    catch_manifest_decode(patch_u32_le(bytes, 32, 4097U)),
    Some(@format.FormatError::PathTooLong),
  )
  assert_eq(
    catch_manifest_decode(patch_u32_le(bytes, 32, 0xFFFFFFFFU)),
    Some(@format.FormatError::PathTooLong),
  )
}

///|
test "manifest entry wire fields reject invalid type, flags, reserved, and path bytes" {
  let bytes = single_store_manifest_bytes()
  for bad_type in [0, 2, 3, 255] {
    assert_eq(
      catch_manifest_decode(patch_byte(bytes, 37, bad_type)),
      Some(@format.FormatError::InvalidEntryType),
    )
  }
  for bad_flags in [2, 3, 4, 0x80, 0xFF] {
    assert_eq(
      catch_manifest_decode(patch_byte(bytes, 38, bad_flags)),
      Some(@format.FormatError::InvalidEntryFlags),
    )
  }
  // Executable bit 0 alone is valid.
  let executable_bytes = patch_byte(bytes, 38, 1)
  let executable_manifest = @format.decode_manifest(executable_bytes)
  assert_true(executable_manifest.entries[0].executable)
  assert_true(must_manifest_bytes(executable_manifest) == executable_bytes)
  // Reserved u16 must be zero.
  assert_eq(
    catch_manifest_decode(patch_u16_le(bytes, 39, 1U)),
    Some(@format.FormatError::EntryReservedNonZero),
  )
  assert_eq(
    catch_manifest_decode(patch_u16_le(bytes, 39, 0x8000U)),
    Some(@format.FormatError::EntryReservedNonZero),
  )
  // Raw path byte policy checks through the decoder.
  assert_eq(
    catch_manifest_decode(patch_byte(bytes, 36, 0)),
    Some(@format.FormatError::PathNulByte),
  )
  assert_eq(
    catch_manifest_decode(patch_byte(bytes, 36, 0x1F)),
    Some(@format.FormatError::PathAsciiControl),
  )
  assert_eq(
    catch_manifest_decode(patch_byte(bytes, 36, 0x5C)),
    Some(@format.FormatError::PathBackslash),
  )
  assert_eq(
    catch_manifest_decode(patch_byte(bytes, 36, 0x2F)),
    Some(@format.FormatError::PathAbsolute),
  )
}

///|
test "manifest chunk fields reject unknown codec, flags, reserved, and invalid lengths" {
  let bytes = single_store_manifest_bytes()
  for bad_codec in [0, 4, 5, 255] {
    assert_eq(
      catch_manifest_decode(patch_byte(bytes, 97, bad_codec)),
      Some(@format.FormatError::InvalidCodec),
    )
  }
  assert_eq(
    catch_manifest_decode(patch_byte(bytes, 98, 1)),
    Some(@format.FormatError::CodecFlagsNonZero),
  )
  assert_eq(
    catch_manifest_decode(patch_byte(bytes, 98, 0xFF)),
    Some(@format.FormatError::CodecFlagsNonZero),
  )
  assert_eq(
    catch_manifest_decode(patch_u16_le(bytes, 99, 1U)),
    Some(@format.FormatError::ChunkReservedNonZero),
  )
  assert_eq(
    catch_manifest_decode(patch_u32_le(bytes, 121, 1U)),
    Some(@format.FormatError::ChunkReserved2NonZero),
  )
  // stored_length must be 1..=8 MiB.
  assert_eq(
    catch_manifest_decode(patch_u64_le(bytes, 109, 0UL)),
    Some(@format.FormatError::ChunkStoredLengthZero),
  )
  assert_eq(
    catch_manifest_decode(patch_u64_le(bytes, 109, 8388609UL)),
    Some(@format.FormatError::ChunkStoredLengthExceedsLimit),
  )
  assert_eq(
    catch_manifest_decode(patch_u64_le(bytes, 109, UInt64::lnot(0UL))),
    Some(@format.FormatError::ChunkStoredLengthExceedsLimit),
  )
  // plaintext_length must be 1..=4 MiB.
  assert_eq(
    catch_manifest_decode(patch_u32_le(bytes, 117, 0U)),
    Some(@format.FormatError::ChunkPlaintextLengthZero),
  )
  assert_eq(
    catch_manifest_decode(patch_u32_le(bytes, 117, 4194305U)),
    Some(@format.FormatError::ChunkPlaintextLengthExceedsLimit),
  )
  assert_eq(
    catch_manifest_decode(patch_u32_le(bytes, 117, 0xFFFFFFFFU)),
    Some(@format.FormatError::ChunkPlaintextLengthExceedsLimit),
  )
}

///|
test "store codec requires equal lengths and equal stored/plaintext hashes" {
  let bytes = single_store_manifest_bytes()
  // Store with stored_length != plaintext_length.
  assert_eq(
    catch_manifest_decode(patch_u64_le(bytes, 109, 4UL)),
    Some(@format.FormatError::StoreLengthMismatch),
  )
  assert_eq(
    catch_manifest_decode(patch_u64_le(bytes, 109, 2UL)),
    Some(@format.FormatError::StoreLengthMismatch),
  )
  // Stored hash differs from plaintext hash.
  assert_eq(
    catch_manifest_decode(flip_byte(bytes, 157)),
    Some(@format.FormatError::StoreHashMismatch),
  )
  // Plaintext hash differs from stored hash.
  assert_eq(
    catch_manifest_decode(flip_byte(bytes, 125)),
    Some(@format.FormatError::StoreHashMismatch),
  )
  // Same violation through the encoder.
  let base = base_single_store_manifest()
  let bad_hash_chunk = @format.Chunk::new(
    codec=@format.Codec::Store,
    stored_offset=0UL,
    stored_length=3UL,
    plaintext_length=3U,
    plaintext_sha256=digest_of(b"abc"),
    stored_sha256=digest_of(b"abd"),
  )
  let bad_hash_manifest = @format.Manifest::new(
    entries=base.entries,
    chunks=[bad_hash_chunk],
  )
  assert_eq(
    catch_manifest_encode(bad_hash_manifest),
    Some(@format.FormatError::StoreHashMismatch),
  )
  let bad_len_chunk = @format.Chunk::new(
    codec=@format.Codec::Store,
    stored_offset=0UL,
    stored_length=4UL,
    plaintext_length=3U,
    plaintext_sha256=digest_of(b"abc"),
    stored_sha256=digest_of(b"abc"),
  )
  let bad_len_manifest = @format.Manifest::new(
    entries=base.entries,
    chunks=[bad_len_chunk],
  )
  assert_eq(
    catch_manifest_encode(bad_len_manifest),
    Some(@format.FormatError::StoreLengthMismatch),
  )
}

///|
test "deflate and zstd codec enums roundtrip; store/deflate/zstd accepted" {
  let plain = b"hello codec world"
  let stored_deflate = b"compressed-bytes-differ"
  let stored_zstd = b"zstd-frame-bytes"
  let deflate_chunk = @format.Chunk::new(
    codec=@format.Codec::Deflate,
    stored_offset=0UL,
    stored_length=stored_deflate.length().to_uint64(),
    plaintext_length=plain.length().reinterpret_as_uint(),
    plaintext_sha256=digest_of(plain),
    stored_sha256=digest_of(stored_deflate),
  )
  let zstd_chunk = @format.Chunk::new(
    codec=@format.Codec::Zstd,
    stored_offset=stored_deflate.length().to_uint64(),
    stored_length=stored_zstd.length().to_uint64(),
    plaintext_length=plain.length().reinterpret_as_uint(),
    plaintext_sha256=digest_of(plain),
    stored_sha256=digest_of(stored_zstd),
  )
  let store_chunk = store_chunk_at(
    stored_deflate.length().to_uint64() + stored_zstd.length().to_uint64(),
    plain,
  )
  let manifest = @format.Manifest::new(
    entries=[
      @format.Entry::new(
        path="a",
        plaintext_size=(plain.length() * 3).to_uint64(),
        plaintext_sha256=digest_of(plain),
        first_chunk=0UL,
        chunk_count=3UL,
      ),
    ],
    chunks=[deflate_chunk, zstd_chunk, store_chunk],
  )
  let bytes = must_manifest_bytes(manifest)
  let decoded = @format.decode_manifest(bytes)
  assert_eq(decoded, manifest)
  assert_eq(decoded.chunks[0].codec, @format.Codec::Deflate)
  assert_eq(decoded.chunks[1].codec, @format.Codec::Zstd)
  assert_eq(decoded.chunks[2].codec, @format.Codec::Store)
  assert_eq(bytes[97].to_int(), 2) // first chunk codec deflate
  assert_eq(bytes[97 + 92].to_int(), 3) // second chunk codec zstd
  assert_eq(bytes[97 + 184].to_int(), 1) // third chunk codec store
  // Codec byte conversion helpers.
  assert_eq(@format.Codec::Store.to_byte().to_int(), 1)
  assert_eq(@format.Codec::Deflate.to_byte().to_int(), 2)
  assert_eq(@format.Codec::Zstd.to_byte().to_int(), 3)
  assert_eq(@format.Codec::from_byte(1U.to_byte()), Some(@format.Codec::Store))
  assert_eq(@format.Codec::from_byte(2U.to_byte()), Some(@format.Codec::Deflate))
  assert_eq(@format.Codec::from_byte(3U.to_byte()), Some(@format.Codec::Zstd))
  assert_eq(@format.Codec::from_byte(0U.to_byte()), None)
  assert_eq(@format.Codec::from_byte(4U.to_byte()), None)
  assert_eq(@format.Codec::from_byte(255U.to_byte()), None)
}

///|
test "chunk plaintext and stored maximum boundary values are accepted" {
  // 4 MiB plaintext / 4 MiB stored for store codec (lengths only; no payload
  // bytes need to be allocated by the format layer).
  let max_plain : UInt32 = 4194304U
  let max_stored : UInt64 = 8388608UL
  let marker = Bytes::make(32, b'\x42')
  let at_max_store = @format.Manifest::new(
    entries=[
      @format.Entry::new(
        path="a",
        plaintext_size=max_plain.to_uint64(),
        plaintext_sha256=marker,
        first_chunk=0UL,
        chunk_count=1UL,
      ),
    ],
    chunks=[
      @format.Chunk::new(
        codec=@format.Codec::Store,
        stored_offset=0UL,
        stored_length=4194304UL,
        plaintext_length=max_plain,
        plaintext_sha256=marker,
        stored_sha256=marker,
      ),
    ],
  )
  let bytes = must_manifest_bytes(at_max_store)
  let decoded = @format.decode_manifest(bytes)
  assert_eq(decoded, at_max_store)
  assert_eq(decoded.chunks[0].plaintext_length, 4194304U)
  assert_eq(decoded.chunks[0].stored_length, 4194304UL)
  assert_eq(@format.manifest_payload_size(decoded), 4194304UL)
  // 8 MiB stored is the maximum and is allowed for deflate/zstd.
  let at_max_deflate = @format.Manifest::new(
    entries=[
      @format.Entry::new(
        path="a",
        plaintext_size=max_plain.to_uint64(),
        plaintext_sha256=marker,
        first_chunk=0UL,
        chunk_count=1UL,
      ),
    ],
    chunks=[
      @format.Chunk::new(
        codec=@format.Codec::Deflate,
        stored_offset=0UL,
        stored_length=max_stored,
        plaintext_length=max_plain,
        plaintext_sha256=marker,
        stored_sha256=Bytes::make(32, b'\x43'),
      ),
    ],
  )
  let deflate_bytes = must_manifest_bytes(at_max_deflate)
  let deflate_decoded = @format.decode_manifest(deflate_bytes)
  assert_eq(deflate_decoded, at_max_deflate)
  assert_eq(deflate_decoded.chunks[0].stored_length, 8388608UL)
  assert_eq(@format.manifest_payload_size(deflate_decoded), 8388608UL)
  // 8 MiB stored for zstd also accepted; one-byte stored and 4 MiB plaintext
  // are within bounds for zstd (compression semantics are Phase 2).
  let zstd_min_stored = @format.Manifest::new(
    entries=[
      @format.Entry::new(
        path="a",
        plaintext_size=max_plain.to_uint64(),
        plaintext_sha256=marker,
        first_chunk=0UL,
        chunk_count=1UL,
      ),
    ],
    chunks=[
      @format.Chunk::new(
        codec=@format.Codec::Zstd,
        stored_offset=0UL,
        stored_length=1UL,
        plaintext_length=max_plain,
        plaintext_sha256=marker,
        stored_sha256=Bytes::make(32, b'\x44'),
      ),
    ],
  )
  assert_eq(@format.decode_manifest(must_manifest_bytes(zstd_min_stored)), zstd_min_stored)
  // One above either limit is rejected via the encoder and decoder.
  let too_big_plaintext = @format.Manifest::new(
    entries=[
      @format.Entry::new(
        path="a",
        plaintext_size=4194305UL,
        plaintext_sha256=marker,
        first_chunk=0UL,
        chunk_count=1UL,
      ),
    ],
    chunks=[synthetic_chunk(@format.Codec::Deflate, 0UL, 8388608UL, 4194305U, b'\x42', b'\x43')],
  )
  assert_eq(
    catch_manifest_encode(too_big_plaintext),
    Some(@format.FormatError::ChunkPlaintextLengthExceedsLimit),
  )
  let too_big_stored = @format.Manifest::new(
    entries=[entry_for("a", b"abc", 0UL, 1UL, false)],
    chunks=[synthetic_chunk(@format.Codec::Deflate, 0UL, 8388609UL, 3U, b'\x42', b'\x43')],
  )
  assert_eq(
    catch_manifest_encode(too_big_stored),
    Some(@format.FormatError::ChunkStoredLengthExceedsLimit),
  )
  let zero_plain = @format.Manifest::new(
    entries=[entry_for("a", b"abc", 0UL, 1UL, false)],
    chunks=[synthetic_chunk(@format.Codec::Deflate, 0UL, 3UL, 0U, b'\x42', b'\x43')],
  )
  assert_eq(
    catch_manifest_encode(zero_plain),
    Some(@format.FormatError::ChunkPlaintextLengthZero),
  )
  let zero_stored = @format.Manifest::new(
    entries=[entry_for("a", b"abc", 0UL, 1UL, false)],
    chunks=[synthetic_chunk(@format.Codec::Deflate, 0UL, 0UL, 3U, b'\x42', b'\x43')],
  )
  assert_eq(
    catch_manifest_encode(zero_stored),
    Some(@format.FormatError::ChunkStoredLengthZero),
  )
}

///|
test "chunk records must start at zero and be contiguous with no gaps or overlaps" {
  let two_valid = @format.Manifest::new(
    entries=[entry_for("a", b"abcdef", 0UL, 2UL, false)],
    chunks=[store_chunk_at(0UL, b"abc"), store_chunk_at(3UL, b"def")],
  )
  let bytes = must_manifest_bytes(two_valid)
  assert_eq(@format.decode_manifest(bytes), two_valid)
  assert_eq(@format.manifest_payload_size(two_valid), 6UL)
  // Second chunk starts at 32 + (4+1+60) + 92 = 189. Its stored_offset is at
  // chunk start + 4 = 193.
  // First chunk offset nonzero.
  assert_eq(
    catch_manifest_decode(patch_u64_le(bytes, 101, 1UL)),
    Some(@format.FormatError::ChunkOffsetStartNonZero),
  )
  // Gap before second chunk.
  assert_eq(
    catch_manifest_decode(patch_u64_le(bytes, 193, 4UL)),
    Some(@format.FormatError::ChunkOffsetGapOrOverlap),
  )
  // Overlap with first chunk.
  assert_eq(
    catch_manifest_decode(patch_u64_le(bytes, 193, 2UL)),
    Some(@format.FormatError::ChunkOffsetGapOrOverlap),
  )
  // Same violations through the encoder.
  let gap = @format.Manifest::new(
    entries=two_valid.entries,
    chunks=[store_chunk_at(0UL, b"abc"), store_chunk_at(4UL, b"def")],
  )
  assert_eq(
    catch_manifest_encode(gap),
    Some(@format.FormatError::ChunkOffsetGapOrOverlap),
  )
  let overlap = @format.Manifest::new(
    entries=two_valid.entries,
    chunks=[store_chunk_at(0UL, b"abc"), store_chunk_at(2UL, b"def")],
  )
  assert_eq(
    catch_manifest_encode(overlap),
    Some(@format.FormatError::ChunkOffsetGapOrOverlap),
  )
  let start_nonzero = @format.Manifest::new(
    entries=[entry_for("a", b"abc", 0UL, 1UL, false)],
    chunks=[store_chunk_at(1UL, b"abc")],
  )
  assert_eq(
    catch_manifest_encode(start_nonzero),
    Some(@format.FormatError::ChunkOffsetStartNonZero),
  )
}

///|
test "entry chunk ranges partition all chunks exactly once in ascending order" {
  let abc = store_chunk_at(0UL, b"abc")
  let def = store_chunk_at(3UL, b"def")
  let ghi = store_chunk_at(6UL, b"ghi")
  // Valid partition into two entries and overlapping ranges are distinguished.
  let good_two_entries = @format.Manifest::new(
    entries=[
      entry_for("a", b"abc", 0UL, 1UL, false),
      entry_for("b", b"def", 1UL, 1UL, false),
    ],
    chunks=[abc, def],
  )
  assert_eq(@format.decode_manifest(must_manifest_bytes(good_two_entries)), good_two_entries)
  // Missing leading range.
  let leading_gap = @format.Manifest::new(
    entries=[entry_for("a", b"def", 1UL, 1UL, false)],
    chunks=[abc, def],
  )
  assert_eq(
    catch_manifest_encode(leading_gap),
    Some(@format.FormatError::ChunkRangeNotContiguous),
  )
  // Gap between two entries (chunk 1 unowned).
  let middle_gap = @format.Manifest::new(
    entries=[
      entry_for("a", b"abc", 0UL, 1UL, false),
      entry_for("b", b"ghi", 2UL, 1UL, false),
    ],
    chunks=[abc, def, ghi],
  )
  assert_eq(
    catch_manifest_encode(middle_gap),
    Some(@format.FormatError::ChunkRangeNotContiguous),
  )
  // Overlap: second entry starts at chunk 1 already owned by first.
  let overlap = @format.Manifest::new(
    entries=[
      entry_for("a", b"abcdef", 0UL, 2UL, false),
      entry_for("b", b"def", 1UL, 1UL, false),
    ],
    chunks=[abc, def],
  )
  assert_eq(
    catch_manifest_encode(overlap),
    Some(@format.FormatError::ChunkRangeNotContiguous),
  )
  // Reordered entries: first entry claims later chunk.
  let reorder = @format.Manifest::new(
    entries=[
      entry_for("a", b"def", 1UL, 1UL, false),
      entry_for("b", b"abc", 0UL, 1UL, false),
    ],
    chunks=[abc, def],
  )
  assert_eq(
    catch_manifest_encode(reorder),
    Some(@format.FormatError::ChunkRangeNotContiguous),
  )
  // Range extends beyond total chunks.
  let out_of_bounds = @format.Manifest::new(
    entries=[entry_for("a", b"abcdef", 0UL, 2UL, false)],
    chunks=[abc],
  )
  assert_eq(
    catch_manifest_encode(out_of_bounds),
    Some(@format.FormatError::ChunkRangeOutOfBounds),
  )
  // first_chunk + chunk_count UInt64 overflow.
  let max_u64 = UInt64::lnot(0UL)
  let overflow_range = @format.Manifest::new(
    entries=[entry_for("a", b"abc", max_u64, 1UL, false)],
    chunks=[abc],
  )
  assert_eq(
    catch_manifest_encode(overflow_range),
    Some(@format.FormatError::ChunkRangeOverflow),
  )
  let overflow_range2 = @format.Manifest::new(
    entries=[entry_for("a", b"abc", max_u64 - 1UL, 2UL, false)],
    chunks=[abc],
  )
  assert_eq(
    catch_manifest_encode(overflow_range2),
    Some(@format.FormatError::ChunkRangeOverflow),
  )
  // Trailing unowned chunk.
  let trailing_gap = @format.Manifest::new(
    entries=[entry_for("a", b"abc", 0UL, 1UL, false)],
    chunks=[abc, def],
  )
  assert_eq(
    catch_manifest_encode(trailing_gap),
    Some(@format.FormatError::EntryChunksNotExhausted),
  )
  // Chunks with no entries at all.
  let chunks_without_entries = @format.Manifest::new(
    entries=[],
    chunks=[abc],
  )
  assert_eq(
    catch_manifest_encode(chunks_without_entries),
    Some(@format.FormatError::EntryChunksNotExhausted),
  )
  // Nonempty entry with zero chunks.
  let no_chunks = @format.Manifest::new(
    entries=[entry_for("a", b"abc", 0UL, 0UL, false)],
    chunks=[],
  )
  assert_eq(
    catch_manifest_encode(no_chunks),
    Some(@format.FormatError::NonEmptyFileNoChunks),
  )
  // Entry size must equal the sum of its chunk plaintext lengths.
  let wrong_size = @format.Manifest::new(
    entries=[entry_for("a", b"abcd", 0UL, 1UL, false)],
    chunks=[abc],
  )
  assert_eq(
    catch_manifest_encode(wrong_size),
    Some(@format.FormatError::EntryPlaintextSizeMismatch),
  )
  let wrong_size_multi = @format.Manifest::new(
    entries=[
      @format.Entry::new(
        path="a",
        plaintext_size=5UL,
        plaintext_sha256=Bytes::make(32, b'\x11'),
        first_chunk=0UL,
        chunk_count=2UL,
      ),
    ],
    chunks=[abc, def],
  )
  assert_eq(
    catch_manifest_encode(wrong_size_multi),
    Some(@format.FormatError::EntryPlaintextSizeMismatch),
  )
  // Decoder also rejects entry size mismatch on raw bytes.
  let raw = single_store_manifest_bytes()
  assert_eq(
    catch_manifest_decode(patch_u64_le(raw, 41, 4UL)),
    Some(@format.FormatError::EntryPlaintextSizeMismatch),
  )
}

///|
test "digest lengths inside entries and chunks must be exactly 32 bytes" {
  let abc = store_chunk_at(0UL, b"abc")
  // Chunk plaintext digest too short / too long.
  let short_chunk_digest = @format.Manifest::new(
    entries=[entry_for("a", b"abc", 0UL, 1UL, false)],
    chunks=[
      @format.Chunk::new(
        codec=@format.Codec::Deflate,
        stored_offset=0UL,
        stored_length=3UL,
        plaintext_length=3U,
        plaintext_sha256=Bytes::make(31, b'\x01'),
        stored_sha256=Bytes::make(32, b'\x02'),
      ),
    ],
  )
  assert_eq(
    catch_manifest_encode(short_chunk_digest),
    Some(@format.FormatError::DigestLengthInvalid),
  )
  let long_stored_digest = @format.Manifest::new(
    entries=[entry_for("a", b"abc", 0UL, 1UL, false)],
    chunks=[
      @format.Chunk::new(
        codec=@format.Codec::Deflate,
        stored_offset=0UL,
        stored_length=3UL,
        plaintext_length=3U,
        plaintext_sha256=Bytes::make(32, b'\x01'),
        stored_sha256=Bytes::make(33, b'\x02'),
      ),
    ],
  )
  assert_eq(
    catch_manifest_encode(long_stored_digest),
    Some(@format.FormatError::DigestLengthInvalid),
  )
  // Entry digest wrong length.
  let bad_entry_digest = @format.Manifest::new(
    entries=[
      @format.Entry::new(
        path="a",
        plaintext_size=3UL,
        plaintext_sha256=Bytes::make(31, b'\x01'),
        first_chunk=0UL,
        chunk_count=1UL,
      ),
    ],
    chunks=[abc],
  )
  assert_eq(
    catch_manifest_encode(bad_entry_digest),
    Some(@format.FormatError::DigestLengthInvalid),
  )
  // Empty entry digest wrong length is rejected as digest length, not content.
  let bad_empty_digest = @format.Manifest::new(
    entries=[
      @format.Entry::new(
        path="a",
        plaintext_size=0UL,
        plaintext_sha256=Bytes::make(31, b'\x01'),
        first_chunk=0UL,
        chunk_count=0UL,
      ),
    ],
    chunks=[],
  )
  assert_eq(
    catch_manifest_encode(bad_empty_digest),
    Some(@format.FormatError::DigestLengthInvalid),
  )
}

///|
test "multi-entry metadata roundtrip with zero and nonzero chunks" {
  let m1 = b"first file"
  let m2 = b"second chunk one"
  let m3 = b"second chunk two!"
  let c1 = store_chunk_at(0UL, m1)
  let c2 = synthetic_chunk(
    @format.Codec::Deflate,
    m1.length().to_uint64(),
    m2.length().to_uint64(),
    m2.length().reinterpret_as_uint(),
    b'\x21',
    b'\x22',
  )
  let c3 = synthetic_chunk(
    @format.Codec::Zstd,
    m1.length().to_uint64() + m2.length().to_uint64(),
    m3.length().to_uint64(),
    m3.length().reinterpret_as_uint(),
    b'\x23',
    b'\x24',
  )
  let manifest = @format.Manifest::new(
    entries=[
      entry_for("a.txt", m1, 0UL, 1UL, false),
      @format.Entry::new(
        path="b.txt",
        executable=true,
        plaintext_size=(m2.length() + m3.length()).to_uint64(),
        plaintext_sha256=digest_of(concat_bytes(m2, m3)),
        first_chunk=1UL,
        chunk_count=2UL,
      ),
      empty_entry("c.txt", 0UL, 0UL),
    ],
    chunks=[c1, c2, c3],
  )
  let metadata = @format.encode_metadata(manifest, digest_of(b"payload bytes"))
  let roundtrip = @format.decode_metadata(
    metadata.footer_bytes,
    metadata.manifest_bytes,
  )
  assert_eq(roundtrip.manifest, manifest)
  assert_eq(roundtrip.footer.entry_count, 3UL)
  assert_eq(roundtrip.footer.chunk_count, 3UL)
  assert_eq(
    roundtrip.footer.payload_size,
    (m1.length() + m2.length() + m3.length()).to_uint64(),
  )
  assert_eq(roundtrip.footer.manifest_size, metadata.manifest_bytes.length().to_uint64())
  assert_true(roundtrip.footer.manifest_sha256 == digest_of(metadata.manifest_bytes))
  assert_true(roundtrip.footer.payload_sha256 == digest_of(b"payload bytes"))
  assert_true(roundtrip.footer.footer_sha256 == digest_of(metadata.footer_bytes[0:216]))
  assert_eq(roundtrip.manifest.chunks[1].stored_offset, 10UL)
  assert_eq(roundtrip.manifest.chunks[2].stored_offset, 26UL)
}
