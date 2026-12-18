///|
/// Maximum v2 plaintext chunk size in bytes (4 MiB). Mirrors
/// `@format.max_chunk_plaintext`; the builder splits files into chunks up to
/// this size and never represents an empty file as a chunk.
pub let max_chunk_plaintext : Int32 = 4194304

///|
/// Maximum v2 stored chunk size in bytes (8 MiB). Mirrors
/// `@format.max_chunk_stored`.
pub let max_chunk_stored : Int32 = 8388608

///|
/// Default raw DEFLATE level (0-9) for compression and best-of selection.
pub let default_deflate_level : Int32 = 6

///|
/// Parse a manifest codec byte, rejecting unknown values with
/// `UnknownCodec`. Valid mapping: store=1, deflate=2, zstd=3.
pub fn codec_from_byte(value : Byte) -> @format.Codec raise CompressionError {
  match @format.Codec::from_byte(value) {
    Some(codec) => codec
    None => raise UnknownCodec(value.to_int())
  }
}

///|
/// Map a raw flate error to the public classified decode error. Cancellation
/// is never requested by this package, but is preserved as a distinct variant.
fn classify_inflate_error(error : @flate.InflateError) -> CompressionError {
  let InflateError(kind, _message) = error
  match kind {
    Truncated => InflateTruncated
    Corrupt => InflateCorrupt
    TrailingData => InflateTrailingData
    OutputLimitExceeded(limit=_, observed=_) => OutputTooLarge
    Cancelled => InflateCancelled
    InvalidArgument => InflateInvalidArgument
    @flate.InflateErrorKind::.. => InflateCorrupt
  }
}

///|
/// Map the thin zstd boundary error to the public compression error,
/// preserving strictness classes (truncation, trailing/concatenated data,
/// dictionary, checksum, malformed, output limit) and never downgrading a
/// backend failure to another codec.
fn map_zstd_error(error : @zstd.ZstdError) -> CompressionError {
  match error {
    ZstdUnavailable => ZstdBackendUnavailable
    ZstdInvalidArgument(_) => ZstdFrameMalformed
    ZstdPlaintextTooLarge => PlaintextTooLarge
    ZstdStoredTooLarge => StoredChunkTooLarge
    ZstdOutputTooLarge => OutputTooLarge
    ZstdFrameMalformed => ZstdFrameMalformed
    ZstdTruncated => ZstdTruncated
    ZstdTrailingData => ZstdTrailingData
    ZstdDictionaryRequired => ZstdDictionaryRequired
    ZstdChecksumMismatch => ZstdChecksumMismatch
    ZstdCompressFailed(message) => ZstdCompressionFailed(message)
    ZstdDecompressFailed(message) => ZstdDecompressionFailed(message)
    ZstdIoFailed(message) => ZstdDecompressionFailed(message)
  }
}

///|
/// Compress exactly one nonempty plaintext chunk (at most 4 MiB) with the
/// selected v2 codec.
///
/// - `Store`: returns an owned copy of plaintext; `level` is ignored.
/// - `Deflate`: writes one independent raw RFC 1951 DEFLATE stream (no zlib or
///   gzip wrapper) using `moonbitlang/core/compress/flate`; `level` must be
///   0-9 or `InvalidCompressionLevel(level)` is raised. Only this bounded
///   chunk (<=4 MiB) is held in memory; callers stream files chunk by chunk.
/// - `Zstd`: validates level 1-19 and encodes one regular zstd frame with the
///   native backend; non-native builds without a backend raise
///   `ZstdBackendUnavailable` and never map to another codec.
///
/// Empty input raises `EmptyChunk`, input larger than 4 MiB raises
/// `PlaintextTooLarge`, and a stored result larger than 8 MiB raises
/// `StoredChunkTooLarge`.
pub fn compress_chunk(
  codec : @format.Codec,
  plaintext : BytesView,
  level~ : Int32 = default_deflate_level,
) -> Bytes raise CompressionError {
  let length = plaintext.length()
  if length == 0 {
    raise EmptyChunk
  }
  if length > max_chunk_plaintext {
    raise PlaintextTooLarge
  }
  if codec == @format.Codec::Store {
    plaintext.to_owned()
  } else if codec == @format.Codec::Deflate {
    if level < 0 || level > 9 {
      raise InvalidCompressionLevel(level)
    }
    let compressed = @flate.deflate_all(
      plaintext,
      strategy=@flate.Standard(level~),
    )
    if compressed.length() > max_chunk_stored {
      raise StoredChunkTooLarge
    }
    compressed
  } else if codec == @format.Codec::Zstd {
    if level < 1 || level > 19 {
      raise InvalidCompressionLevel(level)
    }
    if !@zstd.backend_available() {
      raise ZstdBackendUnavailable
    }
    let compressed = @zstd.compress_exact(plaintext, level.to_int()) catch {
      error => raise map_zstd_error(error)
    }
    if compressed.length() > max_chunk_stored {
      raise StoredChunkTooLarge
    }
    compressed
  } else {
    raise ZstdBackendUnavailable
  }
}

///|
/// Result of automatic codec selection for one chunk.
#derive(Eq, Debug)
pub(all) struct CompressedChunk {
  codec : @format.Codec
  stored_bytes : Bytes
}

///|
/// Default per-chunk writer choice: encode raw DEFLATE at `level` (0-9) and
/// use it only when its byte length is strictly smaller than the plaintext;
/// otherwise use `Store` with the plaintext bytes. Invalid levels and empty or
/// oversized chunks are rejected exactly as in `compress_chunk`. `Zstd` is
/// never selected by this helper.
pub fn compress_chunk_best(
  plaintext : BytesView,
  level~ : Int32 = default_deflate_level,
) -> CompressedChunk raise CompressionError {
  let compressed = compress_chunk(@format.Codec::Deflate, plaintext, level~)
  if compressed.length() < plaintext.length() {
    { codec: @format.Codec::Deflate, stored_bytes: compressed, }
  } else {
    {
      codec: @format.Codec::Store,
      stored_bytes: compress_chunk(@format.Codec::Store, plaintext),
    }
  }
}

///|
/// Strictly bounded decode of one stored chunk back to plaintext.
///
/// `expected_plaintext_length` is the declared v2 plaintext length and must be
/// in 1..=4 MiB (`InvalidPlaintextLength` otherwise). `max_output_bytes` is the
/// caller's output cap (default 4 MiB, nonnegative; negative raises
/// `InvalidOutputLimit`). Stored input larger than 8 MiB is rejected with
/// `StoredChunkTooLarge`.
///
/// - `Store`: requires stored length == expected length (`StoredLengthMismatch`)
///   and returns an owned plaintext copy.
/// - `Deflate`: decodes exactly one raw DEFLATE stream with the inflate output
///   limit set to the expected plaintext length. Truncation, corrupt input,
///   trailing compressed bytes, output beyond the expected length or
///   `max_output_bytes`, and shorter output are rejected as `InflateTruncated`,
///   `InflateCorrupt`, `InflateTrailingData`, `OutputTooLarge`, or
///   `PlaintextLengthMismatch`; no partial output is ever returned.
/// - `Zstd`: strictly decodes one bounded zstd frame with the native backend;
///   non-native builds raise `ZstdBackendUnavailable` (no fallback codec).
///
/// Both expected length and `max_output_bytes` are enforced; if the expected
/// length already exceeds `max_output_bytes`, `OutputTooLarge` is raised
/// before decoding.
pub fn decode_stored(
  codec : @format.Codec,
  stored : BytesView,
  expected_plaintext_length : Int32,
  max_output_bytes~ : Int32 = max_chunk_plaintext,
) -> Bytes raise CompressionError {
  if expected_plaintext_length <= 0 ||
    expected_plaintext_length > max_chunk_plaintext {
    raise InvalidPlaintextLength(expected_plaintext_length)
  }
  if max_output_bytes < 0 {
    raise InvalidOutputLimit(max_output_bytes)
  }
  if stored.length() > max_chunk_stored {
    raise StoredChunkTooLarge
  }
  if expected_plaintext_length > max_output_bytes {
    raise OutputTooLarge
  }
  if codec == @format.Codec::Store {
    if stored.length() != expected_plaintext_length {
      raise StoredLengthMismatch
    }
    stored.to_owned()
  } else if codec == @format.Codec::Deflate {
    let decoded = @flate.inflate_exact(
      stored,
      max_output_bytes=expected_plaintext_length,
    ) catch {
      error => raise classify_inflate_error(error)
    }
    if decoded.length() != expected_plaintext_length {
      raise PlaintextLengthMismatch
    }
    decoded
  } else if codec == @format.Codec::Zstd {
    if !@zstd.backend_available() {
      raise ZstdBackendUnavailable
    }
    let decoded = @zstd.decompress_exact(
      stored,
      expected_plaintext_length,
    ) catch {
      error => raise map_zstd_error(error)
    }
    if decoded.length() != expected_plaintext_length {
      raise PlaintextLengthMismatch
    }
    decoded
  } else {
    raise ZstdBackendUnavailable
  }
}

///|
/// Byte-oriented decode helper for raw manifest/CLI paths: parse the codec
/// byte first (unknown values raise `UnknownCodec`) and then perform the same
/// strict bounded decode as `decode_stored`.
pub fn decode_stored_byte(
  codec_byte : Byte,
  stored : BytesView,
  expected_plaintext_length : Int32,
  max_output_bytes~ : Int32 = max_chunk_plaintext,
) -> Bytes raise CompressionError {
  let codec = codec_from_byte(codec_byte)
  decode_stored(codec, stored, expected_plaintext_length, max_output_bytes~)
}

///|
/// Result of encoding one chunk with its v2 metadata. `chunk` is the exact
/// `@format.Chunk` record for the manifest; `stored_bytes` is the payload
/// slice to write at `chunk.stored_offset`.
#derive(Eq, Debug)
pub(all) struct EncodedChunk {
  codec : @format.Codec
  stored_bytes : Bytes
  chunk : @format.Chunk
}

///|
/// Hash an in-memory bounded view with the streaming helper.
fn hash_once(data : BytesView) -> Bytes raise CompressionError {
  let hasher = Sha256::new()
  hasher.update(data)
  hasher.finalize()
}

///|
/// Build the encoded chunk and metadata from already compressed bytes. The
/// caller's plaintext has already been validated (1..=4 MiB) and the stored
/// bytes bounded (1..=8 MiB).
fn encode_chunk_from_stored(
  codec : @format.Codec,
  plaintext : BytesView,
  stored_bytes : Bytes,
  stored_offset : UInt64,
) -> EncodedChunk raise CompressionError {
  let plaintext_sha256 = hash_once(plaintext)
  let stored_sha256 = if codec == @format.Codec::Store {
    plaintext_sha256
  } else {
    hash_once(stored_bytes)
  }
  let chunk = @format.Chunk::new(
    codec~,
    stored_offset~,
    stored_length=stored_bytes.length().to_uint64(),
    plaintext_length=plaintext.length().to_uint64().to_uint(),
    plaintext_sha256~,
    stored_sha256~,
  )
  { codec, stored_bytes, chunk, }
}

///|
/// In-memory chunk writer helper: compress one bounded plaintext chunk with
/// `codec`/`level`, then compute both digests and the `@format.Chunk`
/// metadata in one call so callers never re-hash manually. For `Store`,
/// `stored_sha256` is the same 32-byte SHA-256 as `plaintext_sha256` and
/// `stored_length == plaintext_length`, matching the v2 format rules.
///
/// This helper is chunk-scoped: it accepts a plaintext view of at most 4 MiB
/// and returns at most 8 MiB of stored bytes. Actual files, payloads, and
/// images must be streamed chunk by chunk by the builder/extractor; whole
/// files or payloads are never required in memory.
///
/// Raises the same compression/input errors as `compress_chunk` (including
/// `ZstdBackendUnavailable` when the target has no zstd backend, never a
/// fallback). `stored_offset` is
/// recorded verbatim for the builder to assign contiguous payload offsets.
pub fn encode_chunk(
  codec : @format.Codec,
  plaintext : BytesView,
  stored_offset : UInt64,
  level~ : Int32 = default_deflate_level,
) -> EncodedChunk raise CompressionError {
  let stored_bytes = compress_chunk(codec, plaintext, level~)
  encode_chunk_from_stored(codec, plaintext, stored_bytes, stored_offset)
}

///|
/// Best-of writer helper: choose `Deflate` only when raw DEFLATE is strictly
/// smaller than plaintext, otherwise `Store`, and return the encoded bytes
/// plus hashes/metadata in the same bounded in-memory chunk pipeline as
/// `encode_chunk`. `level` must be 0-9 for the deflate candidate even when the
/// fallback is ultimately `Store`.
pub fn encode_chunk_best(
  plaintext : BytesView,
  stored_offset : UInt64,
  level~ : Int32 = default_deflate_level,
) -> EncodedChunk raise CompressionError {
  let selected = compress_chunk_best(plaintext, level~)
  encode_chunk_from_stored(
    selected.codec,
    plaintext,
    selected.stored_bytes,
    stored_offset,
  )
}

///|
/// Check the declared metadata of a chunk before touching its stored bytes:
/// limits, digest sizes, and the store-equality rules mirrored from
/// `@format.validate_manifest`.
fn validate_chunk_metadata(
  chunk : @format.Chunk,
) -> Unit raise CompressionError {
  if chunk.stored_length == 0UL {
    raise StoredLengthZero
  }
  if chunk.stored_length > @format.max_chunk_stored {
    raise StoredChunkTooLarge
  }
  if chunk.plaintext_length == 0U ||
    chunk.plaintext_length > @format.max_chunk_plaintext {
    raise InvalidPlaintextLength(chunk.plaintext_length.reinterpret_as_int())
  }
  if chunk.plaintext_sha256.length() != sha256_digest_size ||
    chunk.stored_sha256.length() != sha256_digest_size {
    raise DigestLengthInvalid
  }
  if chunk.codec == @format.Codec::Store {
    if chunk.stored_length != chunk.plaintext_length.to_uint64() {
      raise StoreLengthMismatch
    }
    if chunk.stored_sha256 != chunk.plaintext_sha256 {
      raise StoreHashMismatch
    }
  }
}

///|
/// Integrity-checked decode for one `@format.Chunk`:
/// 1. validate declared chunk metadata and store length/hash rules;
/// 2. verify the supplied stored bytes match `chunk.stored_length` and
///    `chunk.stored_sha256` before any decompression (`StoredLengthMismatch`,
///    `StoredHashMismatch`);
/// 3. decode strictly bounded by `chunk.plaintext_length` and
///    `max_output_bytes`;
/// 4. verify the decoded plaintext length and `chunk.plaintext_sha256`
///    (`PlaintextLengthMismatch`, `PlaintextHashMismatch`) before returning it.
///
/// Plaintext is returned only after every check passes; partial output is
/// discarded on failure. The stored and plaintext views are bounded to one
/// chunk (<=8 MiB stored, <=4 MiB plaintext); callers stream files, payloads,
/// and images chunk by chunk. For zstd chunks stored integrity is checked
/// first, then the frame is decoded with the backend (or fails with
/// `ZstdBackendUnavailable` on non-native targets).
pub fn decode_chunk_verified(
  chunk : @format.Chunk,
  stored_bytes : BytesView,
  max_output_bytes~ : Int32 = max_chunk_plaintext,
) -> Bytes raise CompressionError {
  validate_chunk_metadata(chunk)
  if max_output_bytes < 0 {
    raise InvalidOutputLimit(max_output_bytes)
  }
  if stored_bytes.length().to_uint64() != chunk.stored_length {
    raise StoredLengthMismatch
  }
  let stored_hasher = Sha256::new()
  stored_hasher.update(stored_bytes)
  if stored_hasher.finalize() != chunk.stored_sha256 {
    raise StoredHashMismatch
  }
  let expected_length = chunk.plaintext_length.reinterpret_as_int()
  let plaintext = decode_stored(
    chunk.codec,
    stored_bytes,
    expected_length,
    max_output_bytes~,
  )
  if plaintext.length() != expected_length {
    raise PlaintextLengthMismatch
  }
  let plaintext_hasher = Sha256::new()
  plaintext_hasher.update(plaintext)
  if plaintext_hasher.finalize() != chunk.plaintext_sha256 {
    raise PlaintextHashMismatch
  }
  plaintext
}
