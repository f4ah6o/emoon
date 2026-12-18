///|
/// Optional native Zstandard (libzstd) boundary for packed v2 chunks and
/// legacy v1 entry frames.
///
/// The native backend is a thin C stub over the staged Node 24 arm64
/// `libzstd.a` (Zstandard 1.5.7 public headers vendored under `vendor/`).
/// Non-native targets use `fallback_impl.mbt`, which reports the backend as
/// unavailable and never silently substitutes another codec.
#derive(Eq, Debug)
pub(all) suberror ZstdError {
  ZstdUnavailable
  ZstdInvalidArgument(String)
  ZstdPlaintextTooLarge
  ZstdStoredTooLarge
  ZstdOutputTooLarge
  ZstdFrameMalformed
  ZstdTruncated
  ZstdTrailingData
  ZstdDictionaryRequired
  ZstdChecksumMismatch
  ZstdCompressFailed(String)
  ZstdDecompressFailed(String)
  ZstdIoFailed(String)
}

///|
pub fn ZstdError::message(self : ZstdError) -> String {
  match self {
    ZstdUnavailable =>
      "zstd backend is unavailable on this target; stage libzstd for native builds"
    ZstdInvalidArgument(detail) => "zstd invalid argument: \{detail}"
    ZstdPlaintextTooLarge => "zstd plaintext exceeds the 4 MiB limit"
    ZstdStoredTooLarge => "zstd stored input exceeds the 8 MiB limit"
    ZstdOutputTooLarge => "zstd output exceeds the declared plaintext length"
    ZstdFrameMalformed => "zstd frame is malformed or does not match the declared plaintext length"
    ZstdTruncated => "zstd frame is truncated"
    ZstdTrailingData => "zstd input contains trailing or concatenated bytes after the frame"
    ZstdDictionaryRequired => "zstd frame requires a dictionary, which is not permitted"
    ZstdChecksumMismatch => "zstd frame checksum mismatch"
    ZstdCompressFailed(detail) => "zstd compression failed: \{detail}"
    ZstdDecompressFailed(detail) => "zstd decompression failed: \{detail}"
    ZstdIoFailed(detail) => "zstd stream IO failed: \{detail}"
  }
}
