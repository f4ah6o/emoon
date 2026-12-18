///|
test "chunk size constants mirror v2 format limits" {
  assert_eq(@compression.max_chunk_plaintext, 4194304)
  assert_eq(@compression.max_chunk_stored, 8388608)
  assert_eq(@compression.default_deflate_level, 6)
  assert_eq(
    @compression.max_chunk_plaintext.to_uint64(),
    @format.max_chunk_plaintext.to_uint64(),
  )
  assert_eq(@compression.max_chunk_stored.to_uint64(), @format.max_chunk_stored)
}

///|
test "store codec returns exact bytes, accepts views, and rejects length mismatches" {
  let payload = b"store codec round-trip payload"
  let stored = @compression.compress_chunk(@format.Codec::Store, payload)
  assert_eq(stored, payload)
  assert_eq(stored.length(), payload.length())
  let decoded = @compression.decode_stored(
    @format.Codec::Store,
    stored,
    payload.length(),
  )
  assert_eq(decoded, payload)
  // Arbitrary BytesView inputs and stored views are accepted.
  let shifted = concat_bytes(b"prefix", concat_bytes(payload, b"suffix"))
  let decoded_view = @compression.decode_stored(
    @format.Codec::Store,
    shifted[6:6 + payload.length()],
    payload.length(),
  )
  assert_eq(decoded_view, payload)
  let payload_view = shifted[6:6 + payload.length()]
  assert_eq(
    @compression.compress_chunk(@format.Codec::Store, payload_view),
    payload,
  )
  // Store ignores the level by design.
  assert_eq(
    @compression.compress_chunk(@format.Codec::Store, payload, level=0),
    payload,
  )
  assert_eq(
    @compression.compress_chunk(@format.Codec::Store, payload, level=9),
    payload,
  )
  // Stored length must equal the declared plaintext length.
  assert_eq(
    catch_decode_stored_default(
      @format.Codec::Store,
      payload[:payload.length() - 1],
      payload.length(),
    ),
    Some(@compression.CompressionError::StoredLengthMismatch),
  )
  assert_eq(
    catch_decode_stored_default(
      @format.Codec::Store,
      concat_bytes(payload, b"x"),
      payload.length(),
    ),
    Some(@compression.CompressionError::StoredLengthMismatch),
  )
  // Expected plaintext length bounds.
  assert_eq(
    catch_decode_stored_default(@format.Codec::Store, payload, 0),
    Some(@compression.CompressionError::InvalidPlaintextLength(0)),
  )
  assert_eq(
    catch_decode_stored_default(@format.Codec::Store, payload, -5),
    Some(@compression.CompressionError::InvalidPlaintextLength(-5)),
  )
  assert_eq(
    catch_decode_stored_default(
      @format.Codec::Store,
      payload,
      @compression.max_chunk_plaintext + 1,
    ),
    Some(
      @compression.CompressionError::InvalidPlaintextLength(
        @compression.max_chunk_plaintext + 1,
      ),
    ),
  )
  // Output cap bounds.
  assert_eq(
    catch_decode_stored(@format.Codec::Store, payload, payload.length(), -1),
    Some(@compression.CompressionError::InvalidOutputLimit(-1)),
  )
  assert_eq(
    catch_decode_stored(@format.Codec::Store, payload, payload.length(), 0),
    Some(@compression.CompressionError::OutputTooLarge),
  )
  assert_eq(
    catch_decode_stored(
      @format.Codec::Store,
      payload,
      payload.length(),
      payload.length() - 1,
    ),
    Some(@compression.CompressionError::OutputTooLarge),
  )
  assert_eq(
    @compression.decode_stored(
      @format.Codec::Store,
      payload,
      payload.length(),
      max_output_bytes=payload.length(),
    ),
    payload,
  )
}

///|
test "raw deflate round-trips levels 0 through 9 across payload shapes" {
  let payloads : Array[Bytes] = [
    interop_text(),
    interop_binary(),
    pattern_bytes(1),
    b"abc",
    pattern_bytes(300),
  ]
  let mut level = 0
  while level <= 9 {
    for payload in payloads {
      let compressed = @compression.compress_chunk(
        @format.Codec::Deflate,
        payload,
        level~,
      )
      assert_true(compressed.length() > 0)
      assert_true(compressed.length() <= @compression.max_chunk_stored)
      let decoded = @compression.decode_stored(
        @format.Codec::Deflate,
        compressed,
        payload.length(),
      )
      assert_eq(decoded, payload)
      let exact_cap = @compression.decode_stored(
        @format.Codec::Deflate,
        compressed,
        payload.length(),
        max_output_bytes=payload.length(),
      )
      assert_eq(exact_cap, payload)
    }
    level = level + 1
  }
}

///|
test "@compression.compress_chunk_best selects deflate only when strictly smaller than plaintext" {
  let text = interop_text()
  let best_text = @compression.compress_chunk_best(text)
  assert_eq(best_text.codec, @format.Codec::Deflate)
  assert_true(best_text.stored_bytes.length() < text.length())
  assert_eq(
    @compression.decode_stored(
      @format.Codec::Deflate,
      best_text.stored_bytes,
      text.length(),
    ),
    text,
  )
  // Tiny input: raw DEFLATE framing overhead makes the stream larger, so store.
  let tiny = b"\x00\x01\x02\x03"
  let tiny_deflate = @compression.compress_chunk(@format.Codec::Deflate, tiny)
  assert_true(tiny_deflate.length() > tiny.length())
  let best_tiny = @compression.compress_chunk_best(tiny)
  assert_eq(best_tiny.codec, @format.Codec::Store)
  assert_eq(best_tiny.stored_bytes, tiny)
  assert_eq(
    @compression.decode_stored(
      @format.Codec::Store,
      best_tiny.stored_bytes,
      tiny.length(),
    ),
    tiny,
  )
  // Level 0 emits stored DEFLATE blocks with overhead, never strictly smaller.
  let best_level0 = @compression.compress_chunk_best(text, level=0)
  assert_eq(best_level0.codec, @format.Codec::Store)
  assert_eq(best_level0.stored_bytes, text)
  let deflate_level0 = @compression.compress_chunk(
    @format.Codec::Deflate,
    text,
    level=0,
  )
  assert_true(deflate_level0.length() >= text.length())
  // One-byte input cannot shrink.
  let one = b"Z"
  assert_true(
    @compression.compress_chunk(@format.Codec::Deflate, one).length() >
    one.length(),
  )
  let best_one = @compression.compress_chunk_best(one)
  assert_eq(best_one.codec, @format.Codec::Store)
  assert_eq(best_one.stored_bytes, one)
  // Compressible binary payload selects deflate at level 9.
  let binary = interop_binary()
  let best_binary = @compression.compress_chunk_best(binary, level=9)
  assert_eq(best_binary.codec, @format.Codec::Deflate)
  assert_true(best_binary.stored_bytes.length() < binary.length())
  assert_eq(
    @compression.decode_stored(
      @format.Codec::Deflate,
      best_binary.stored_bytes,
      binary.length(),
    ),
    binary,
  )
}

///|
test "deflate levels outside 0 through 9 are rejected by all writer entry points" {
  let payload = b"level validation payload"
  let bad_levels : Array[Int32] = [-100, -1, 10, 11, 100]
  for level in bad_levels {
    assert_eq(
      catch_compress_chunk(@format.Codec::Deflate, payload, level),
      Some(@compression.CompressionError::InvalidCompressionLevel(level)),
    )
    assert_eq(
      catch_compress_chunk_best(payload, level),
      Some(@compression.CompressionError::InvalidCompressionLevel(level)),
    )
    assert_eq(
      catch_encode_chunk(@format.Codec::Deflate, payload, 0UL, level),
      Some(@compression.CompressionError::InvalidCompressionLevel(level)),
    )
    assert_eq(
      catch_encode_chunk_best(payload, 0UL, level),
      Some(@compression.CompressionError::InvalidCompressionLevel(level)),
    )
  }
  for level in [0, 1, 6, 9] {
    let compressed = @compression.compress_chunk(
      @format.Codec::Deflate,
      payload,
      level~,
    )
    assert_true(compressed.length() > 0)
    assert_eq(
      @compression.decode_stored(
        @format.Codec::Deflate,
        compressed,
        payload.length(),
      ),
      payload,
    )
  }
}

///|
test "empty input is rejected as a chunk by compress, best, and encode" {
  let codecs : Array[@format.Codec] = [
    @format.Codec::Store,
    @format.Codec::Deflate,
    @format.Codec::Zstd,
  ]
  for codec in codecs {
    assert_eq(
      catch_compress_chunk_default(codec, b""),
      Some(@compression.CompressionError::EmptyChunk),
    )
    assert_eq(
      catch_compress_chunk(codec, b""[:], 6),
      Some(@compression.CompressionError::EmptyChunk),
    )
    assert_eq(
      catch_encode_chunk_default(codec, b"", 0UL),
      Some(@compression.CompressionError::EmptyChunk),
    )
  }
  assert_eq(
    catch_compress_chunk_best_default(b""),
    Some(@compression.CompressionError::EmptyChunk),
  )
  assert_eq(
    catch_compress_chunk_best(b"", 6),
    Some(@compression.CompressionError::EmptyChunk),
  )
  assert_eq(
    catch_encode_chunk_best(b"", 0UL, 6),
    Some(@compression.CompressionError::EmptyChunk),
  )
}

///|
test "deflate decode classifies truncated, corrupt, and trailing input" {
  let payload = interop_text()
  let compressed = @compression.compress_chunk(@format.Codec::Deflate, payload)
  assert_true(compressed.length() > 1)
  let trunc_lengths : Array[Int32] = [
    0,
    1,
    compressed.length() / 2,
    compressed.length() - 1,
  ]
  for length in trunc_lengths {
    assert_eq(
      catch_decode_stored_default(
        @format.Codec::Deflate,
        compressed[:length],
        payload.length(),
      ),
      Some(@compression.CompressionError::InflateTruncated),
    )
  }
  // Trailing compressed bytes are never accepted or ignored.
  assert_eq(
    catch_decode_stored_default(
      @format.Codec::Deflate,
      concat_bytes(compressed, b"\x00"),
      payload.length(),
    ),
    Some(@compression.CompressionError::InflateTrailingData),
  )
  assert_eq(
    catch_decode_stored_default(
      @format.Codec::Deflate,
      concat_bytes(compressed, b"trailing bytes"),
      payload.length(),
    ),
    Some(@compression.CompressionError::InflateTrailingData),
  )
  // Corrupt: reserved block type 3 (BTYPE=11) in the first block.
  let corrupt_reserved = patch_byte(
    compressed,
    0,
    (compressed[0].to_int() & 0xF8) | 0x06,
  )
  assert_eq(
    catch_decode_stored_default(
      @format.Codec::Deflate,
      corrupt_reserved,
      payload.length(),
    ),
    Some(@compression.CompressionError::InflateCorrupt),
  )
  assert_eq(
    catch_decode_stored_default(
      @format.Codec::Deflate,
      b"\xff",
      payload.length(),
    ),
    Some(@compression.CompressionError::InflateCorrupt),
  )
  // A corrupt stream stays rejected even under a very large expected length.
  assert_eq(
    catch_decode_stored_default(
      @format.Codec::Deflate,
      corrupt_reserved,
      @compression.max_chunk_plaintext,
    ),
    Some(@compression.CompressionError::InflateCorrupt),
  )
}

///|
test "deflate decode enforces expected plaintext length and output cap strictly" {
  let payload = interop_text()
  let compressed = @compression.compress_chunk(@format.Codec::Deflate, payload)
  assert_true(compressed.length() < payload.length())
  // Decoded output longer than expected hits the inflate limit -> OutputTooLarge.
  assert_eq(
    catch_decode_stored_default(
      @format.Codec::Deflate,
      compressed,
      payload.length() - 1,
    ),
    Some(@compression.CompressionError::OutputTooLarge),
  )
  // Decoded output shorter than expected -> PlaintextLengthMismatch.
  assert_eq(
    catch_decode_stored_default(
      @format.Codec::Deflate,
      compressed,
      payload.length() + 1,
    ),
    Some(@compression.CompressionError::PlaintextLengthMismatch),
  )
  // Caller cap smaller than declared expected -> OutputTooLarge before inflate.
  assert_eq(
    catch_decode_stored(
      @format.Codec::Deflate,
      compressed,
      payload.length(),
      payload.length() - 1,
    ),
    Some(@compression.CompressionError::OutputTooLarge),
  )
  assert_eq(
    catch_decode_stored(@format.Codec::Deflate, compressed, payload.length(), 0),
    Some(@compression.CompressionError::OutputTooLarge),
  )
  assert_eq(
    catch_decode_stored(
      @format.Codec::Deflate,
      compressed,
      payload.length(),
      -1,
    ),
    Some(@compression.CompressionError::InvalidOutputLimit(-1)),
  )
  // Exact and larger caps succeed, returning the complete plaintext.
  assert_eq(
    @compression.decode_stored(
      @format.Codec::Deflate,
      compressed,
      payload.length(),
      max_output_bytes=payload.length(),
    ),
    payload,
  )
  assert_eq(
    @compression.decode_stored(
      @format.Codec::Deflate,
      compressed,
      payload.length(),
      max_output_bytes=@compression.max_chunk_plaintext,
    ),
    payload,
  )
  assert_eq(
    catch_decode_stored_default(
      @format.Codec::Deflate,
      compressed,
      @compression.max_chunk_plaintext + 1,
    ),
    Some(
      @compression.CompressionError::InvalidPlaintextLength(
        @compression.max_chunk_plaintext + 1,
      ),
    ),
  )
}

///|
test "deflate expansion bomb is rejected by the output bound without partial output" {
  let bomb = @compression.compress_chunk(
    @format.Codec::Deflate,
    interop_zeros(65536),
    level=6,
  )
  assert_true(bomb.length() < 256)
  assert_true(bomb.length() * 100 < 65536)
  // 65536 bytes expand from under 256 compressed bytes; expected 4096 is overrun.
  assert_eq(
    catch_decode_stored_default(@format.Codec::Deflate, bomb, 4096),
    Some(@compression.CompressionError::OutputTooLarge),
  )
  assert_eq(
    catch_decode_stored(@format.Codec::Deflate, bomb, 65536, 1024),
    Some(@compression.CompressionError::OutputTooLarge),
  )
  assert_eq(
    catch_decode_stored(@format.Codec::Deflate, bomb, 65536, 65535),
    Some(@compression.CompressionError::OutputTooLarge),
  )
  // The same bomb succeeds only when both limits allow the exact final length.
  let decoded = @compression.decode_stored(
    @format.Codec::Deflate,
    bomb,
    65536,
    max_output_bytes=65536,
  )
  assert_eq(decoded.length(), 65536)
  assert_eq(decoded, interop_zeros(65536))
}

///|
test "codec bytes parse known values and reject unknown codecs in decode" {
  assert_eq(@compression.codec_from_byte(1U.to_byte()), @format.Codec::Store)
  assert_eq(@compression.codec_from_byte(2U.to_byte()), @format.Codec::Deflate)
  assert_eq(@compression.codec_from_byte(3U.to_byte()), @format.Codec::Zstd)
  let payload = b"abc"
  assert_eq(
    @compression.decode_stored_byte(1U.to_byte(), payload, payload.length()),
    payload,
  )
  let compressed = @compression.compress_chunk(@format.Codec::Deflate, payload)
  assert_eq(
    @compression.decode_stored_byte(2U.to_byte(), compressed, payload.length()),
    payload,
  )
  let unknown : Array[Int32] = [0, 4, 5, 127, 255]
  for value in unknown {
    let byte = value.to_byte()
    assert_eq(
      catch_codec_from_byte(byte),
      Some(@compression.CompressionError::UnknownCodec(value)),
    )
    assert_eq(
      catch_decode_stored_byte(byte, payload, payload.length()),
      Some(@compression.CompressionError::UnknownCodec(value)),
    )
  }
}

///|
test "4 MiB plaintext maximum is accepted; over 4 MiB plaintext or over 8 MiB stored is rejected" {
  let max_payload = interop_zeros(@compression.max_chunk_plaintext)
  // Store at the exact 4 MiB plaintext maximum.
  let stored = @compression.compress_chunk(@format.Codec::Store, max_payload)
  assert_eq(stored.length(), @compression.max_chunk_plaintext)
  let decoded = @compression.decode_stored(
    @format.Codec::Store,
    stored,
    @compression.max_chunk_plaintext,
    max_output_bytes=@compression.max_chunk_plaintext,
  )
  assert_eq(decoded.length(), @compression.max_chunk_plaintext)
  assert_eq(decoded, max_payload)
  // Raw deflate at the exact 4 MiB plaintext maximum.
  let compressed = @compression.compress_chunk(
    @format.Codec::Deflate,
    max_payload,
    level=1,
  )
  assert_true(compressed.length() > 0)
  assert_true(compressed.length() <= @compression.max_chunk_stored)
  assert_true(compressed.length() < max_payload.length())
  let inflated = @compression.decode_stored(
    @format.Codec::Deflate,
    compressed,
    @compression.max_chunk_plaintext,
    max_output_bytes=@compression.max_chunk_plaintext,
  )
  assert_eq(inflated.length(), @compression.max_chunk_plaintext)
  assert_eq(inflated, max_payload)
  // Best-of selection at the boundary picks deflate for compressible zeros.
  let best = @compression.compress_chunk_best(max_payload, level=1)
  assert_eq(best.codec, @format.Codec::Deflate)
  assert_true(best.stored_bytes.length() < max_payload.length())
  // One byte over 4 MiB is rejected before compression.
  let over = interop_zeros(@compression.max_chunk_plaintext + 1)
  assert_eq(
    catch_compress_chunk_default(@format.Codec::Store, over),
    Some(@compression.CompressionError::PlaintextTooLarge),
  )
  assert_eq(
    catch_compress_chunk_default(@format.Codec::Deflate, over),
    Some(@compression.CompressionError::PlaintextTooLarge),
  )
  assert_eq(
    catch_compress_chunk_default(@format.Codec::Zstd, over),
    Some(@compression.CompressionError::PlaintextTooLarge),
  )
  assert_eq(
    catch_compress_chunk_best_default(over),
    Some(@compression.CompressionError::PlaintextTooLarge),
  )
  assert_eq(
    catch_encode_chunk_default(@format.Codec::Store, over, 0UL),
    Some(@compression.CompressionError::PlaintextTooLarge),
  )
  assert_eq(
    catch_encode_chunk_default(@format.Codec::Deflate, over, 0UL),
    Some(@compression.CompressionError::PlaintextTooLarge),
  )
  // Stored input one byte over 8 MiB is rejected before any decode.
  let huge = interop_zeros(@compression.max_chunk_stored + 1)
  assert_eq(
    catch_decode_stored_default(@format.Codec::Store, huge, 1),
    Some(@compression.CompressionError::StoredChunkTooLarge),
  )
  assert_eq(
    catch_decode_stored_default(@format.Codec::Deflate, huge, 1),
    Some(@compression.CompressionError::StoredChunkTooLarge),
  )
  assert_eq(
    catch_decode_stored_byte(1U.to_byte(), huge, 1),
    Some(@compression.CompressionError::StoredChunkTooLarge),
  )
  // Exactly 8 MiB stored passes the stored-size guard, then fails the store length check.
  let stored_max = interop_zeros(@compression.max_chunk_stored)
  assert_eq(
    catch_decode_stored_default(@format.Codec::Store, stored_max, 1),
    Some(@compression.CompressionError::StoredLengthMismatch),
  )
}
