///|
/// Optional zstd backend boundary.
///
/// Packed v2 `Codec::Zstd` requires one independent standard zstd frame per
/// chunk: no dictionary, no concatenated frames, and a frame content size
/// equal to the declared plaintext length. The native backend is provided by
/// `packed/zstd` (thin libzstd C FFI, staged at native build time from the
/// Node 24 arm64 archive); wasm-gc and other non-native targets use the
/// fail-closed fallback where `zstd_backend_available()` is false and
/// `Codec::Zstd` raises `ZstdBackendUnavailable`. `Codec::Zstd` is never
/// silently mapped to store or deflate.
pub fn zstd_backend_available() -> Bool {
  @zstd.backend_available()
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
