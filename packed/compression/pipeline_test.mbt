///|
test "@compression.encode_chunk store emits exact metadata and passes format and verified decode checks" {
  let payload = b"integrity checked store chunk payload"
  let encoded = @compression.encode_chunk(@format.Codec::Store, payload, 1234UL)
  assert_eq(encoded.codec, @format.Codec::Store)
  assert_eq(encoded.stored_bytes, payload)
  assert_eq(encoded.chunk.codec, @format.Codec::Store)
  assert_eq(encoded.chunk.stored_offset, 1234UL)
  assert_eq(encoded.chunk.stored_length, payload.length().to_uint64())
  assert_eq(
    encoded.chunk.plaintext_length.to_uint64(),
    payload.length().to_uint64(),
  )
  assert_true(encoded.chunk.plaintext_sha256 == @format.sha256_bytes(payload))
  assert_true(encoded.chunk.stored_sha256 == encoded.chunk.plaintext_sha256)
  assert_true(
    encoded.chunk.plaintext_sha256 == @format.sha256_bytes(encoded.stored_bytes),
  )
  // Format-level helpers accept the metadata unchanged.
  @format.verify_chunk_stored(encoded.chunk, encoded.stored_bytes)
  let decoded = @compression.decode_chunk_verified(
    encoded.chunk,
    encoded.stored_bytes,
  )
  assert_eq(decoded, payload)
  @format.verify_chunk_plaintext(encoded.chunk, decoded)
  // The store chunk is valid inside a format manifest.
  let encoded0 = @compression.encode_chunk(@format.Codec::Store, payload, 0UL)
  let entry = @format.Entry::new(
    path="payload.bin",
    plaintext_size=payload.length().to_uint64(),
    plaintext_sha256=encoded0.chunk.plaintext_sha256,
    first_chunk=0UL,
    chunk_count=1UL,
  )
  @format.validate_manifest(
    @format.Manifest::new(entries=[entry], chunks=[encoded0.chunk]),
  )
  assert_eq(
    @compression.decode_chunk_verified(
      encoded.chunk,
      encoded.stored_bytes,
      max_output_bytes=payload.length(),
    ),
    payload,
  )
  assert_eq(
    catch_decode_chunk_verified(
      encoded.chunk,
      encoded.stored_bytes,
      payload.length() - 1,
    ),
    Some(@compression.CompressionError::OutputTooLarge),
  )
  assert_eq(
    catch_decode_chunk_verified(encoded.chunk, encoded.stored_bytes, -1),
    Some(@compression.CompressionError::InvalidOutputLimit(-1)),
  )
}

///|
test "@compression.encode_chunk deflate hashes stored and plaintext bytes independently" {
  let payload = interop_text()
  let encoded = @compression.encode_chunk(
    @format.Codec::Deflate,
    payload,
    4096UL,
    level=9,
  )
  assert_eq(encoded.codec, @format.Codec::Deflate)
  assert_true(encoded.stored_bytes.length() < payload.length())
  assert_eq(encoded.chunk.codec, @format.Codec::Deflate)
  assert_eq(encoded.chunk.stored_offset, 4096UL)
  assert_eq(
    encoded.chunk.stored_length,
    encoded.stored_bytes.length().to_uint64(),
  )
  assert_eq(
    encoded.chunk.plaintext_length.to_uint64(),
    payload.length().to_uint64(),
  )
  assert_true(encoded.chunk.plaintext_sha256 == @format.sha256_bytes(payload))
  assert_true(
    encoded.chunk.stored_sha256 == @format.sha256_bytes(encoded.stored_bytes),
  )
  assert_false(encoded.chunk.stored_sha256 == encoded.chunk.plaintext_sha256)
  @format.verify_chunk_stored(encoded.chunk, encoded.stored_bytes)
  let decoded = @compression.decode_chunk_verified(
    encoded.chunk,
    encoded.stored_bytes,
  )
  assert_eq(decoded, payload)
  @format.verify_chunk_plaintext(encoded.chunk, decoded)
  assert_eq(
    @compression.decode_stored(
      @format.Codec::Deflate,
      encoded.stored_bytes,
      payload.length(),
    ),
    payload,
  )
}

///|
test "@compression.encode_chunk_best records deflate for shrinking payloads and store otherwise" {
  let text = interop_text()
  let deflated = @compression.encode_chunk_best(text, 0UL)
  assert_eq(deflated.codec, @format.Codec::Deflate)
  assert_true(deflated.stored_bytes.length() < text.length())
  assert_eq(deflated.chunk.codec, @format.Codec::Deflate)
  assert_true(deflated.chunk.plaintext_sha256 == @format.sha256_bytes(text))
  assert_true(
    deflated.chunk.stored_sha256 == @format.sha256_bytes(deflated.stored_bytes),
  )
  assert_eq(
    @compression.decode_chunk_verified(deflated.chunk, deflated.stored_bytes),
    text,
  )
  let small = b"tiny"
  let stored = @compression.encode_chunk_best(small, 7UL)
  assert_eq(stored.codec, @format.Codec::Store)
  assert_eq(stored.stored_bytes, small)
  assert_eq(stored.chunk.codec, @format.Codec::Store)
  assert_eq(stored.chunk.stored_offset, 7UL)
  assert_true(stored.chunk.stored_sha256 == stored.chunk.plaintext_sha256)
  assert_eq(
    @compression.decode_chunk_verified(stored.chunk, stored.stored_bytes),
    small,
  )
  // Level 0 cannot shrink, so the best-of helper must fall back to store.
  let level0 = @compression.encode_chunk_best(text, 0UL, level=0)
  assert_eq(level0.codec, @format.Codec::Store)
  assert_eq(level0.stored_bytes, text)
  assert_eq(
    @compression.decode_chunk_verified(level0.chunk, level0.stored_bytes),
    text,
  )
  // Invalid levels fail before any deflate work even for best-of.
  assert_eq(
    catch_encode_chunk_best(text, 0UL, -1),
    Some(@compression.CompressionError::InvalidCompressionLevel(-1)),
  )
  assert_eq(
    catch_encode_chunk_best(text, 0UL, 10),
    Some(@compression.CompressionError::InvalidCompressionLevel(10)),
  )
  // Best-of is never selected for zstd. Explicit zstd encoding is either a
  // real zstd frame (native backend) or an explicit unavailable error (non-
  // native fallback); it never degrades to store/deflate.
  if @compression.zstd_backend_available() {
    let explicit = @compression.encode_chunk(@format.Codec::Zstd, text, 0UL, level=6)
    assert_eq(explicit.codec, @format.Codec::Zstd)
    assert_eq(
      @compression.decode_chunk_verified(explicit.chunk, explicit.stored_bytes),
      text,
    )
  } else {
    assert_eq(
      catch_encode_chunk(@format.Codec::Zstd, text, 0UL, 6),
      Some(@compression.CompressionError::ZstdBackendUnavailable),
    )
  }
}

///|
test "encoded chunks integrate with @format manifest and metadata encoding" {
  let payload_a = interop_text()
  let payload_b = pattern_bytes(37)
  let chunk_a = @compression.encode_chunk_best(payload_a, 0UL)
  let offset_b = chunk_a.stored_bytes.length().to_uint64()
  let chunk_b = @compression.encode_chunk_best(payload_b, offset_b)
  let payload_bytes = concat_bytes(chunk_a.stored_bytes, chunk_b.stored_bytes)
  let manifest = @format.Manifest::new(
    entries=[
      @format.Entry::new(
        path="a.txt",
        plaintext_size=payload_a.length().to_uint64(),
        plaintext_sha256=@format.sha256_bytes(payload_a),
        first_chunk=0UL,
        chunk_count=1UL,
      ),
      @format.Entry::new(
        path="b.bin",
        plaintext_size=payload_b.length().to_uint64(),
        plaintext_sha256=@format.sha256_bytes(payload_b),
        first_chunk=1UL,
        chunk_count=1UL,
      ),
      @format.Entry::new(
        path="empty.txt",
        plaintext_size=0UL,
        plaintext_sha256=@format.sha256_empty,
        first_chunk=0UL,
        chunk_count=0UL,
      ),
    ],
    chunks=[chunk_a.chunk, chunk_b.chunk],
  )
  assert_eq(catch_validate_manifest(manifest), None)
  let metadata = @format.encode_metadata(
    manifest,
    @format.sha256_bytes(payload_bytes),
  )
  let decoded_metadata = @format.decode_metadata(
    metadata.footer_bytes,
    metadata.manifest_bytes,
  )
  assert_eq(decoded_metadata.manifest, manifest)
  // Resolve each chunk from its declared payload offset/length and verify it.
  let chunk0 = decoded_metadata.manifest.chunks[0]
  let stored0 = payload_bytes[chunk0.stored_offset.to_int():(chunk0.stored_offset +
    chunk0.stored_length).to_int()]
  let plain0 = @compression.decode_chunk_verified(chunk0, stored0)
  assert_eq(plain0, payload_a)
  let chunk1 = decoded_metadata.manifest.chunks[1]
  let stored1 = payload_bytes[chunk1.stored_offset.to_int():(chunk1.stored_offset +
    chunk1.stored_length).to_int()]
  let plain1 = @compression.decode_chunk_verified(chunk1, stored1)
  assert_eq(plain1, payload_b)
}

///|
test "@compression.decode_chunk_verified rejects stored tamper before decode and plaintext tamper after" {
  let payload = interop_text()
  let encoded = @compression.encode_chunk_best(payload, 8192UL)
  assert_eq(encoded.codec, @format.Codec::Deflate)
  let chunk = encoded.chunk
  let stored = encoded.stored_bytes
  assert_eq(@compression.decode_chunk_verified(chunk, stored), payload)
  // Stored bytes changed with the same length -> stored hash check fails first.
  let tampered = patch_byte(
    stored,
    stored.length() / 2,
    stored[stored.length() / 2].to_int() ^ 0xFF,
  )
  assert_eq(
    catch_decode_chunk_verified_default(chunk, tampered),
    Some(@compression.CompressionError::StoredHashMismatch),
  )
  // Stored bytes truncated or extended -> stored length check fails first.
  assert_eq(
    catch_decode_chunk_verified_default(chunk, stored[:stored.length() - 1]),
    Some(@compression.CompressionError::StoredLengthMismatch),
  )
  assert_eq(
    catch_decode_chunk_verified_default(chunk, concat_bytes(stored, b"\x00")),
    Some(@compression.CompressionError::StoredLengthMismatch),
  )
  // Declared stored_length tampered -> actual length differs from metadata.
  let bad_stored_length = @format.Chunk::new(
    codec=@format.Codec::Deflate,
    stored_offset=8192UL,
    stored_length=chunk.stored_length + 1UL,
    plaintext_length=chunk.plaintext_length,
    plaintext_sha256=chunk.plaintext_sha256,
    stored_sha256=chunk.stored_sha256,
  )
  assert_eq(
    catch_decode_chunk_verified_default(bad_stored_length, stored),
    Some(@compression.CompressionError::StoredLengthMismatch),
  )
  // Declared stored_sha256 tampered -> StoredHashMismatch.
  let bad_stored_hash = @format.Chunk::new(
    codec=@format.Codec::Deflate,
    stored_offset=8192UL,
    stored_length=chunk.stored_length,
    plaintext_length=chunk.plaintext_length,
    plaintext_sha256=chunk.plaintext_sha256,
    stored_sha256=flip_byte(chunk.stored_sha256, 0),
  )
  assert_eq(
    catch_decode_chunk_verified_default(bad_stored_hash, stored),
    Some(@compression.CompressionError::StoredHashMismatch),
  )
  // Short digests are rejected by metadata validation.
  let short_stored_hash = @format.Chunk::new(
    codec=@format.Codec::Deflate,
    stored_offset=8192UL,
    stored_length=chunk.stored_length,
    plaintext_length=chunk.plaintext_length,
    plaintext_sha256=chunk.plaintext_sha256,
    stored_sha256=chunk.stored_sha256[:31].to_owned(),
  )
  assert_eq(
    catch_decode_chunk_verified_default(short_stored_hash, stored),
    Some(@compression.CompressionError::DigestLengthInvalid),
  )
  let short_plaintext_hash = @format.Chunk::new(
    codec=@format.Codec::Deflate,
    stored_offset=8192UL,
    stored_length=chunk.stored_length,
    plaintext_length=chunk.plaintext_length,
    plaintext_sha256=chunk.plaintext_sha256[:31].to_owned(),
    stored_sha256=chunk.stored_sha256,
  )
  assert_eq(
    catch_decode_chunk_verified_default(short_plaintext_hash, stored),
    Some(@compression.CompressionError::DigestLengthInvalid),
  )
  // Stored bytes verify, decode succeeds, then plaintext_sha256 tamper fails.
  let bad_plaintext_hash = @format.Chunk::new(
    codec=@format.Codec::Deflate,
    stored_offset=8192UL,
    stored_length=chunk.stored_length,
    plaintext_length=chunk.plaintext_length,
    plaintext_sha256=flip_byte(chunk.plaintext_sha256, 0),
    stored_sha256=chunk.stored_sha256,
  )
  assert_eq(
    catch_decode_chunk_verified_default(bad_plaintext_hash, stored),
    Some(@compression.CompressionError::PlaintextHashMismatch),
  )
  // Declared plaintext_length too large -> decoded output is shorter.
  let large_plaintext_length = @format.Chunk::new(
    codec=@format.Codec::Deflate,
    stored_offset=8192UL,
    stored_length=chunk.stored_length,
    plaintext_length=chunk.plaintext_length + 1U,
    plaintext_sha256=chunk.plaintext_sha256,
    stored_sha256=chunk.stored_sha256,
  )
  assert_eq(
    catch_decode_chunk_verified_default(large_plaintext_length, stored),
    Some(@compression.CompressionError::PlaintextLengthMismatch),
  )
  // Declared plaintext_length too small -> decoded output is too large.
  let small_plaintext_length = @format.Chunk::new(
    codec=@format.Codec::Deflate,
    stored_offset=8192UL,
    stored_length=chunk.stored_length,
    plaintext_length=chunk.plaintext_length - 1U,
    plaintext_sha256=chunk.plaintext_sha256,
    stored_sha256=chunk.stored_sha256,
  )
  assert_eq(
    catch_decode_chunk_verified_default(small_plaintext_length, stored),
    Some(@compression.CompressionError::OutputTooLarge),
  )
  // Declared metadata limits.
  let zero_stored_length = @format.Chunk::new(
    codec=@format.Codec::Deflate,
    stored_offset=8192UL,
    stored_length=0UL,
    plaintext_length=chunk.plaintext_length,
    plaintext_sha256=chunk.plaintext_sha256,
    stored_sha256=chunk.stored_sha256,
  )
  assert_eq(
    catch_decode_chunk_verified_default(zero_stored_length, stored),
    Some(@compression.CompressionError::StoredLengthZero),
  )
  let huge_stored_length = @format.Chunk::new(
    codec=@format.Codec::Deflate,
    stored_offset=8192UL,
    stored_length=@format.max_chunk_stored + 1UL,
    plaintext_length=chunk.plaintext_length,
    plaintext_sha256=chunk.plaintext_sha256,
    stored_sha256=chunk.stored_sha256,
  )
  assert_eq(
    catch_decode_chunk_verified_default(huge_stored_length, stored),
    Some(@compression.CompressionError::StoredChunkTooLarge),
  )
  let zero_plaintext_length = @format.Chunk::new(
    codec=@format.Codec::Deflate,
    stored_offset=8192UL,
    stored_length=chunk.stored_length,
    plaintext_length=0U,
    plaintext_sha256=chunk.plaintext_sha256,
    stored_sha256=chunk.stored_sha256,
  )
  assert_eq(
    catch_decode_chunk_verified_default(zero_plaintext_length, stored),
    Some(@compression.CompressionError::InvalidPlaintextLength(0)),
  )
  let huge_plaintext_length = @format.Chunk::new(
    codec=@format.Codec::Deflate,
    stored_offset=8192UL,
    stored_length=chunk.stored_length,
    plaintext_length=@format.max_chunk_plaintext + 1U,
    plaintext_sha256=chunk.plaintext_sha256,
    stored_sha256=chunk.stored_sha256,
  )
  assert_eq(
    catch_decode_chunk_verified_default(huge_plaintext_length, stored),
    Some(@compression.CompressionError::InvalidPlaintextLength(4194305)),
  )
  // Caller output cap.
  assert_eq(
    catch_decode_chunk_verified(chunk, stored, payload.length() - 1),
    Some(@compression.CompressionError::OutputTooLarge),
  )
  assert_eq(
    catch_decode_chunk_verified(chunk, stored, -1),
    Some(@compression.CompressionError::InvalidOutputLimit(-1)),
  )
  assert_eq(
    @compression.decode_chunk_verified(
      chunk,
      stored,
      max_output_bytes=payload.length(),
    ),
    payload,
  )
}

///|
test "@compression.decode_chunk_verified enforces store length/hash metadata rules matching @format" {
  let payload = b"store integrity rules payload"
  let encoded = @compression.encode_chunk(@format.Codec::Store, payload, 0UL)
  let chunk = encoded.chunk
  assert_eq(
    @compression.decode_chunk_verified(chunk, encoded.stored_bytes),
    payload,
  )
  let entry = @format.Entry::new(
    path="store.bin",
    plaintext_size=payload.length().to_uint64(),
    plaintext_sha256=chunk.plaintext_sha256,
    first_chunk=0UL,
    chunk_count=1UL,
  )
  assert_eq(
    catch_validate_manifest(
      @format.Manifest::new(entries=[entry], chunks=[chunk]),
    ),
    None,
  )
  // Store metadata: stored_length must equal plaintext_length.
  let bad_length = @format.Chunk::new(
    codec=@format.Codec::Store,
    stored_offset=0UL,
    stored_length=chunk.stored_length + 1UL,
    plaintext_length=chunk.plaintext_length,
    plaintext_sha256=chunk.plaintext_sha256,
    stored_sha256=chunk.stored_sha256,
  )
  assert_eq(
    catch_decode_chunk_verified_default(bad_length, encoded.stored_bytes),
    Some(@compression.CompressionError::StoreLengthMismatch),
  )
  assert_eq(
    catch_validate_manifest(
      @format.Manifest::new(entries=[entry], chunks=[bad_length]),
    ),
    Some(@format.FormatError::StoreLengthMismatch),
  )
  // Store metadata: stored_sha256 must equal plaintext_sha256.
  let bad_stored_hash = @format.Chunk::new(
    codec=@format.Codec::Store,
    stored_offset=0UL,
    stored_length=chunk.stored_length,
    plaintext_length=chunk.plaintext_length,
    plaintext_sha256=chunk.plaintext_sha256,
    stored_sha256=flip_byte(chunk.stored_sha256, 0),
  )
  assert_eq(
    catch_decode_chunk_verified_default(bad_stored_hash, encoded.stored_bytes),
    Some(@compression.CompressionError::StoreHashMismatch),
  )
  assert_eq(
    catch_validate_manifest(
      @format.Manifest::new(entries=[entry], chunks=[bad_stored_hash]),
    ),
    Some(@format.FormatError::StoreHashMismatch),
  )
  // Tampering either plaintext hash alone also breaks the store equality rule.
  let bad_plaintext_hash = @format.Chunk::new(
    codec=@format.Codec::Store,
    stored_offset=0UL,
    stored_length=chunk.stored_length,
    plaintext_length=chunk.plaintext_length,
    plaintext_sha256=flip_byte(chunk.plaintext_sha256, 0),
    stored_sha256=chunk.stored_sha256,
  )
  assert_eq(
    catch_decode_chunk_verified_default(
      bad_plaintext_hash,
      encoded.stored_bytes,
    ),
    Some(@compression.CompressionError::StoreHashMismatch),
  )
  // Actual stored bytes: length first, then hash, both before decode.
  assert_eq(
    catch_decode_chunk_verified_default(
      chunk,
      encoded.stored_bytes[:encoded.stored_bytes.length() - 1],
    ),
    Some(@compression.CompressionError::StoredLengthMismatch),
  )
  let tampered = patch_byte(
    encoded.stored_bytes,
    0,
    encoded.stored_bytes[0].to_int() ^ 0xFF,
  )
  assert_eq(
    catch_decode_chunk_verified_default(chunk, tampered),
    Some(@compression.CompressionError::StoredHashMismatch),
  )
}

///|
test "optional zstd backend availability matches target and never silently falls back" {
  assert_true(@compression.supports_codec(@format.Codec::Store))
  assert_true(@compression.supports_codec(@format.Codec::Deflate))
  let payload = interop_text()
  if @compression.zstd_backend_available() {
    assert_true(@compression.supports_codec(@format.Codec::Zstd))
    // Invalid zstd levels 1-19 are rejected before the backend is called.
    for level in [-1, 0, 20, 100] {
      assert_eq(
        catch_compress_chunk(@format.Codec::Zstd, payload, level),
        Some(@compression.CompressionError::InvalidCompressionLevel(level)),
      )
      assert_eq(
        catch_encode_chunk(@format.Codec::Zstd, payload, 0UL, level),
        Some(@compression.CompressionError::InvalidCompressionLevel(level)),
      )
    }
    // Valid levels produce real zstd frames that round-trip and never map to
    // another codec; the magic is the regular zstd frame magic.
    for level in [1, 6, 19] {
      let compressed = @compression.compress_chunk(
        @format.Codec::Zstd,
        payload,
        level~,
      )
      assert_true(compressed.length() > 4)
      assert_eq(
        compressed[:4].to_owned(),
        b"\x28\xb5\x2f\xfd",
      )
      assert_eq(
        @compression.decode_stored(
          @format.Codec::Zstd,
          compressed,
          payload.length(),
        ),
        payload,
      )
    }
    let encoded = @compression.encode_chunk(
      @format.Codec::Zstd,
      payload,
      0UL,
      level=6,
    )
    assert_eq(encoded.chunk.codec, @format.Codec::Zstd)
    assert_eq(
      encoded.chunk.plaintext_sha256,
      @format.sha256_bytes(payload),
    )
    assert_eq(
      @compression.decode_chunk_verified(encoded.chunk, encoded.stored_bytes),
      payload,
    )
    // Best-of still only ever returns Store or Deflate.
    let best = @compression.compress_chunk_best(payload)
    assert_eq(best.codec, @format.Codec::Deflate)
    let best_small = @compression.compress_chunk_best(b"x")
    assert_eq(best_small.codec, @format.Codec::Store)
    assert_eq(best_small.stored_bytes, b"x")
    // Store/deflate bytes are not accepted as zstd frames.
    let valid_deflate = @compression.compress_chunk(
      @format.Codec::Deflate,
      payload,
    )
    assert_eq(
      catch_decode_stored_default(
        @format.Codec::Zstd,
        valid_deflate,
        payload.length(),
      ),
      Some(@compression.CompressionError::ZstdFrameMalformed),
    )
    assert_eq(
      catch_decode_stored(@format.Codec::Zstd, b"abc", 3, 3),
      Some(@compression.CompressionError::ZstdFrameMalformed),
    )
  } else {
    assert_false(@compression.supports_codec(@format.Codec::Zstd))
    // Valid design levels pass validation, then fail closed because no backend exists.
    for level in [1, 6, 19] {
      assert_eq(
        catch_compress_chunk(@format.Codec::Zstd, payload, level),
        Some(@compression.CompressionError::ZstdBackendUnavailable),
      )
    }
    assert_eq(
      catch_compress_chunk_default(@format.Codec::Zstd, payload),
      Some(@compression.CompressionError::ZstdBackendUnavailable),
    )
    assert_eq(
      catch_encode_chunk(@format.Codec::Zstd, payload, 0UL, 6),
      Some(@compression.CompressionError::ZstdBackendUnavailable),
    )
    for level in [-1, 0, 20, 100] {
      assert_eq(
        catch_compress_chunk(@format.Codec::Zstd, payload, level),
        Some(@compression.CompressionError::InvalidCompressionLevel(level)),
      )
      assert_eq(
        catch_encode_chunk(@format.Codec::Zstd, payload, 0UL, level),
        Some(@compression.CompressionError::InvalidCompressionLevel(level)),
      )
    }
    let valid_deflate = @compression.compress_chunk(
      @format.Codec::Deflate,
      payload,
    )
    assert_eq(
      catch_decode_stored_default(
        @format.Codec::Zstd,
        valid_deflate,
        payload.length(),
      ),
      Some(@compression.CompressionError::ZstdBackendUnavailable),
    )
    assert_eq(
      catch_decode_stored(@format.Codec::Zstd, b"abc", 3, 3),
      Some(@compression.CompressionError::ZstdBackendUnavailable),
    )
    assert_eq(
      catch_decode_stored_byte(3U.to_byte(), valid_deflate, payload.length()),
      Some(@compression.CompressionError::ZstdBackendUnavailable),
    )
    let stored = valid_deflate
    let chunk = @format.Chunk::new(
      codec=@format.Codec::Zstd,
      stored_offset=0UL,
      stored_length=stored.length().to_uint64(),
      plaintext_length=payload.length().to_uint64().to_uint(),
      plaintext_sha256=@format.sha256_bytes(payload),
      stored_sha256=@format.sha256_bytes(stored),
    )
    assert_eq(
      catch_decode_chunk_verified_default(chunk, stored),
      Some(@compression.CompressionError::ZstdBackendUnavailable),
    )
  }
  // Metadata/stored-integrity checks happen before any backend call on both
  // target kinds.
  let stored = @compression.compress_chunk(@format.Codec::Deflate, payload)
  let chunk = @format.Chunk::new(
    codec=@format.Codec::Zstd,
    stored_offset=0UL,
    stored_length=stored.length().to_uint64(),
    plaintext_length=payload.length().to_uint64().to_uint(),
    plaintext_sha256=@format.sha256_bytes(payload),
    stored_sha256=@format.sha256_bytes(stored),
  )
  let tampered = patch_byte(stored, 0, stored[0].to_int() ^ 0xFF)
  assert_eq(
    catch_decode_chunk_verified_default(chunk, tampered),
    Some(@compression.CompressionError::StoredHashMismatch),
  )
  let bad_length = @format.Chunk::new(
    codec=@format.Codec::Zstd,
    stored_offset=0UL,
    stored_length=stored.length().to_uint64(),
    plaintext_length=0U,
    plaintext_sha256=@format.sha256_bytes(payload),
    stored_sha256=@format.sha256_bytes(stored),
  )
  assert_eq(
    catch_decode_chunk_verified_default(bad_length, stored),
    Some(@compression.CompressionError::InvalidPlaintextLength(0)),
  )
}
