///|
/// Failures raised by the compression/hashing building blocks shared by the
/// v2 builder and extractor.
///
/// Variants are grouped so callers can tell which stage rejected the input:
/// - chunk input/limit checks (`EmptyChunk`, `PlaintextTooLarge`,
///   `InvalidCompressionLevel`, `StoredChunkTooLarge`, `InvalidPlaintextLength`,
///   `InvalidOutputLimit`);
/// - raw codec decode (`OutputTooLarge`, `StoredLengthMismatch`,
///   `PlaintextLengthMismatch`, `InflateTruncated`, `InflateCorrupt`,
///   `InflateTrailingData`, `InflateInvalidArgument`, `InflateCancelled`);
/// - chunk metadata and integrity (`StoredLengthZero`, `StoredHashMismatch`,
///   `PlaintextHashMismatch`, `StoreLengthMismatch`, `StoreHashMismatch`,
///   `DigestLengthInvalid`);
/// - optional codec, codec byte parsing, and hasher state
///   (`UnknownCodec`, `ZstdBackendUnavailable`, `HashAlreadyFinalized`).
///
/// No operation returns partial plaintext on any of these failures.
#derive(Eq, Debug)
pub(all) suberror CompressionError {
  // Chunk input and bounds.
  EmptyChunk
  PlaintextTooLarge
  InvalidCompressionLevel(Int32)
  StoredChunkTooLarge
  InvalidPlaintextLength(Int32)
  InvalidOutputLimit(Int32)

  // Bounded raw decode checks.
  OutputTooLarge
  StoredLengthMismatch
  PlaintextLengthMismatch
  InflateTruncated
  InflateCorrupt
  InflateTrailingData
  InflateInvalidArgument
  InflateCancelled

  // Chunk metadata and integrity pipeline checks.
  StoredLengthZero
  StoreLengthMismatch
  StoreHashMismatch
  StoredHashMismatch
  PlaintextHashMismatch
  DigestLengthInvalid

  // Codec parsing, optional zstd backend, and hasher lifecycle.
  UnknownCodec(Int32)
  ZstdBackendUnavailable
  ZstdCompressionFailed(String)
  ZstdDecompressionFailed(String)
  ZstdFrameMalformed
  ZstdTruncated
  ZstdTrailingData
  ZstdDictionaryRequired
  ZstdChecksumMismatch
  HashAlreadyFinalized
}
