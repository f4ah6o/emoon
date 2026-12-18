///|
/// Optional zstd backend boundary.
///
/// Packed v2 `Codec::Zstd` requires one independent standard zstd frame per
/// chunk: no dictionary, no concatenated frames, and a frame content size
/// equal to the declared plaintext length. This host has no zstd headers or
/// library and the Phase 2 build deliberately links no zstd C backend, so
/// `zstd_backend_available()` returns `false` on every target (native and
/// wasm-gc) and `Codec::Zstd` compression/decode raises
/// `ZstdBackendUnavailable`. `Codec::Zstd` is never silently mapped to store
/// or deflate.
///
/// A future optional backend is a thin C layer (native only, kept off for
/// wasm-gc so the pure MoonBit code builds everywhere) that must expose only
/// two bounded, chunk-scoped operations; all hashing, length policy, metadata,
/// and error classification stay in this package:
///
///   - `int emoon_zstd_compress(const uint8_t *src, size_t src_len, int level,
///     uint8_t **out, size_t *out_len)`: encode 1..=4 MiB plaintext at level
///     1..=19 as a single standard frame recording the content size; the
///     caller owns/frees `*out`, and the result must be 1..=8 MiB. The backend
///     must reject failures instead of returning a truncated frame.
///   - `int emoon_zstd_decompress(const uint8_t *src, size_t src_len,
///     uint8_t *dst, size_t expected_len)`: decode exactly one frame into a
///     caller-owned buffer whose capacity is `expected_len`, reject dictionaries,
///     concatenated frames, trailing bytes, output beyond `expected_len`,
///     truncated/corrupt input, and succeed only after writing exactly
///     `expected_len` bytes. No partial output is accepted on failure.
///
/// Enabling the backend requires zstd headers/library at build time plus a
/// native-only stub/link configuration; until then this pure stub preserves
/// native and wasm-gc builds and fails closed. The real zstd backend remains
/// unverified/optional (tracked for Phase 5/6).
pub fn zstd_backend_available() -> Bool {
  false
}

///|
/// Whether this build can encode/decode `codec`. Store and deflate are always
/// pure MoonBit; zstd follows `zstd_backend_available()`.
pub fn supports_codec(codec : @format.Codec) -> Bool {
  if codec == @format.Codec::Store {
    true
  } else if codec == @format.Codec::Deflate {
    true
  } else if codec == @format.Codec::Zstd {
    zstd_backend_available()
  } else {
    false
  }
}
