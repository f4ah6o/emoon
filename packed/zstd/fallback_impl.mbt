///|
/// Non-native fallback: no C backend is linked, so zstd stays unavailable and
/// every operation fails closed instead of substituting store or deflate.
pub fn backend_available() -> Bool {
  false
}

///|
pub fn backend_version() -> Int {
  0
}

///|
pub fn compress_exact(plaintext : BytesView, level : Int) -> Bytes raise ZstdError {
  ignore(plaintext)
  ignore(level)
  raise ZstdUnavailable
}

///|
pub fn decompress_exact(
  stored : BytesView,
  expected_length : Int,
) -> Bytes raise ZstdError {
  ignore(stored)
  ignore(expected_length)
  raise ZstdUnavailable
}

///|
pub fn decode_fd_exact(
  src_fd : Int,
  src_offset : UInt64,
  src_len : UInt64,
  dst_fd : Int,
  expected_length : UInt64,
) -> Unit raise ZstdError {
  ignore(src_fd)
  ignore(src_offset)
  ignore(src_len)
  ignore(dst_fd)
  ignore(expected_length)
  raise ZstdUnavailable
}
