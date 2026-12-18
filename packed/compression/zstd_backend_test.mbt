///|
/// Independent Zstandard vectors: regular zstd frames produced by Node
/// v26.15.1 builtin zlib (`zlib.zstdCompressSync`, bundled libzstd 1.6.0) with
/// `ZSTD_c_checksumFlag=1`, plus one frame produced by the reference
/// libzstd 1.5.7 `ZSTD_compress_usingDict` API (dictionary not permitted in
/// packed v1/v2 and therefore never vendored into the format).
fn node_zstd_vector_abc_l6() -> Bytes {
  from_hex("28b52ffd2403190000616263990977ad")
}

///|
fn node_zstd_vector_text_l6() -> Bytes {
  from_hex(
    "28b52ffd6480117501005402656d6f6f6e207061636b656420763220726177206465666c61746520696e7465726f700d0a0100c512d4ab27d6f835df",
  )
}

///|
fn node_zstd_vector_binary_l9() -> Bytes {
  from_hex(
    "28b52ffd64000f5508000410000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f303132333435363738393a3b3c3d3e3f404142434445464748494a4b4c4d4e4f505152535455565758595a5b5c5d5e5f606162636465666768696a6b6c6d6e6f707172737475767778797a7b7c7d7e7f808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9fa0a1a2a3a4a5a6a7a8a9aaabacadaeafb0b1b2b3b4b5b6b7b8b9babbbcbdbebfc0c1c2c3c4c5c6c7c8c9cacbcccdcecfd0d1d2d3d4d5d6d7d8d9dadbdcdddedfe0e1e2e3e4e5e6e7e8e9eaebecedeeeff0f1f2f3f4f5f6f7f8f9fafbfcfdfeff010000fd1ef0d714a4f66a18",
  )
}

///|
fn node_zstd_vector_zeros_l6() -> Bytes {
  from_hex("28b52ffd6400ff4d000008000100fc7f742704a41557f1")
}

///|
fn node_zstd_vector_empty() -> Bytes {
  from_hex("28b52ffd240001000099e9d851")
}

///|
fn node_zstd_vector_abc_nocheck() -> Bytes {
  from_hex("28b52ffd2003190000616263")
}

///|
fn catch_zstd_decode(
  stored : Bytes,
  expected : Int32,
) -> @compression.CompressionError? {
  try {
    ignore(@compression.decode_stored(@format.Codec::Zstd, stored, expected))
    None
  } catch {
    error => Some(error)
  }
}

///|
test "zstd decodes independent libzstd 1.6 regular frames and rejects malformed inputs" {
  if !@compression.zstd_backend_available() {
    assert_eq(
      catch_zstd_decode(node_zstd_vector_abc_l6(), 3),
      Some(@compression.CompressionError::ZstdBackendUnavailable),
    )
    return
  }
  let abc = b"abc"
  let text = interop_text()
  let binary = interop_binary()
  let zeros = interop_zeros(65536)
  // Node vectors: every frame records content size and carries a checksum.
  let vectors : Array[(Bytes, Bytes, Int32)] = [
    (node_zstd_vector_abc_l6(), abc, 16),
    (node_zstd_vector_text_l6(), text, 0),
    (node_zstd_vector_binary_l9(), binary, 0),
    (node_zstd_vector_zeros_l6(), zeros, 0),
  ]
  for vector in vectors {
    let (stored, expected, expected_stored_length) = vector
    if expected_stored_length != 0 {
      assert_eq(stored.length(), expected_stored_length)
    }
    assert_eq(
      @compression.decode_stored(
        @format.Codec::Zstd,
        stored,
        expected.length(),
      ),
      expected,
    )
    assert_eq(
      @compression.decode_stored_byte(
        3U.to_byte(),
        stored,
        expected.length(),
      ),
      expected,
    )
  }
  // A frame without a frame checksum is still decoded strictly (the v2
  // reader does not require a checksum; the v1/v2 writers emit one).
  assert_eq(
    @compression.decode_stored(
      @format.Codec::Zstd,
      node_zstd_vector_abc_nocheck(),
      3,
    ),
    abc,
  )
  // Empty plaintext frame is valid zstd, but v2 chunks are always nonempty,
  // so the v2 chunk decoder rejects a declared plaintext length of zero.
  assert_eq(
    catch_zstd_decode(node_zstd_vector_empty(), 0),
    Some(@compression.CompressionError::InvalidPlaintextLength(0)),
  )
  // Strict decode rejects truncation, trailing bytes, concatenated frames,
  // skippable frames, checksum corruption, dictionary frames, wrong magic,
  // and frame content-size mismatch.
  let stored = node_zstd_vector_abc_l6()
  assert_eq(
    catch_zstd_decode(stored[:stored.length() - 1].to_owned(), 3),
    Some(@compression.CompressionError::ZstdTruncated),
  )
  assert_eq(
    catch_zstd_decode(concat_bytes(stored, b"x"), 3),
    Some(@compression.CompressionError::ZstdTrailingData),
  )
  assert_eq(
    catch_zstd_decode(concat_bytes(stored, stored), 3),
    Some(@compression.CompressionError::ZstdTrailingData),
  )
  assert_eq(
    catch_zstd_decode(from_hex("502a4d1800000000"), 3),
    Some(@compression.CompressionError::ZstdFrameMalformed),
  )
  let corrupted_checksum = patch_byte(
    stored,
    stored.length() - 1,
    stored[stored.length() - 1].to_int() ^ 0x01,
  )
  assert_eq(
    catch_zstd_decode(corrupted_checksum, 3),
    Some(@compression.CompressionError::ZstdChecksumMismatch),
  )
  // A frame compressed by libzstd's ZSTD_compress_usingDict with a raw
  // content dictionary: no dictionary is permitted or supplied to the
  // packed backend, so decoding must fail (a formatted dictionary with an ID
  // reports ZstdDictionaryRequired; a raw-content dictionary reports a
  // decompression failure because the reference decoder cannot know a
  // dictionary was used).
  let dictionary_frame = from_hex(
    "28b52ffd20668d000040616e64206d6f7265020069e0bc400a41",
  )
  let dictionary_rejected = match catch_zstd_decode(dictionary_frame, 102) {
    Some(@compression.CompressionError::ZstdDictionaryRequired) => true
    Some(@compression.CompressionError::ZstdDecompressionFailed(_)) => true
    _ => false
  }
  assert_true(dictionary_rejected)
  assert_eq(
    catch_zstd_decode(b"not-a-zstd-frame", 3),
    Some(@compression.CompressionError::ZstdFrameMalformed),
  )
  // A frame that omits its content size cannot satisfy the v2 rule that
  // frame content size equals the declared plaintext length.
  let unknown_content_size = from_hex("28b52ffd0400190000616263990977ad")
  assert_eq(
    catch_zstd_decode(unknown_content_size, 3),
    Some(@compression.CompressionError::ZstdFrameMalformed),
  )
  assert_eq(
    catch_zstd_decode(stored, 4),
    Some(@compression.CompressionError::ZstdFrameMalformed),
  )
  assert_eq(
    catch_zstd_decode(stored, 2),
    Some(@compression.CompressionError::ZstdFrameMalformed),
  )
  // Both limits are enforced before/around the backend.
  let limited = try {
    ignore(
      @compression.decode_stored(
        @format.Codec::Zstd,
        stored,
        3,
        max_output_bytes=2,
      ),
    )
    "NO_ERROR"
  } catch {
    @compression.CompressionError::OutputTooLarge => "OutputTooLarge"
    _ => "OTHER_ERROR"
  }
  assert_eq(limited, "OutputTooLarge")
  let oversized_plaintext = Bytes::make(
    @compression.max_chunk_plaintext + 1,
    b'x',
  )
  let too_large = try {
    ignore(
      @compression.compress_chunk(
        @format.Codec::Zstd,
        oversized_plaintext,
        level=1,
      ),
    )
    "NO_ERROR"
  } catch {
    @compression.CompressionError::PlaintextTooLarge => "PlaintextTooLarge"
    _ => "OTHER_ERROR"
  }
  assert_eq(too_large, "PlaintextTooLarge")
  let oversized_stored = Bytes::make(
    @compression.max_chunk_stored + 1,
    b'\x00',
  )
  assert_eq(
    catch_zstd_decode(oversized_stored, 3),
    Some(@compression.CompressionError::StoredChunkTooLarge),
  )
}

///|
test "zstd compression emits deterministic bounded regular frames for every level" {
  if !@compression.zstd_backend_available() {
    return
  }
  let payload = interop_text()
  for level in [1, 2, 3, 6, 9, 12, 15, 19] {
    let first = @compression.compress_chunk(
      @format.Codec::Zstd,
      payload,
      level~,
    )
    let second = @compression.compress_chunk(
      @format.Codec::Zstd,
      payload,
      level~,
    )
    assert_eq(first, second)
    assert_eq(first[:4].to_owned(), b"\x28\xb5\x2f\xfd")
    assert_true(first.length() <= @compression.max_chunk_stored)
    assert_eq(
      @compression.decode_stored(
        @format.Codec::Zstd,
        first,
        payload.length(),
      ),
      payload,
    )
  }
  // Larger bounded plaintext near the 4 MiB limit round-trips at low level.
  let big = interop_zeros(4194304)
  let compressed = @compression.compress_chunk(
    @format.Codec::Zstd,
    big,
    level=1,
  )
  assert_true(compressed.length() < 4194304)
  assert_eq(
    @compression.decode_stored(
      @format.Codec::Zstd,
      compressed,
      big.length(),
    ),
    big,
  )
}
