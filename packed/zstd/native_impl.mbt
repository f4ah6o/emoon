///|
extern "C" fn c_last_code() -> Int = "emoon_packed_zstd_last_code"

///|
extern "C" fn c_last_error() -> Bytes = "emoon_packed_zstd_last_error"

///|
extern "C" fn c_runtime_version() -> Int = "emoon_packed_zstd_runtime_version"

///|
#borrow(src)
extern "C" fn c_compress(src : Bytes, src_len : Int, level : Int) -> Bytes = "emoon_packed_zstd_compress"

///|
#borrow(src)
extern "C" fn c_decompress(src : Bytes, src_len : Int, expected_len : Int) -> Bytes = "emoon_packed_zstd_decompress"

///|
extern "C" fn c_decode_fd(
  src_fd : Int,
  src_offset : UInt64,
  src_len : UInt64,
  dst_fd : Int,
  expected_len : UInt64,
) -> Int64 = "emoon_packed_zstd_decode_fd"

///|
pub fn backend_available() -> Bool {
  true
}

///|
/// libzstd runtime version as `MAJOR*10000 + MINOR*100 + RELEASE`
/// (for example 10507 for Zstandard 1.5.7).
pub fn backend_version() -> Int {
  c_runtime_version()
}

///|
fn last_error_text() -> String {
  @utf8.decode_lossy(c_last_error())
}

///|
fn raise_error(code : Int, fallback : String) -> Unit raise ZstdError {
  let message = last_error_text()
  let detail = if message.length() > 0 { message } else { fallback }
  match code {
    1 => raise ZstdInvalidArgument(detail)
    2 => raise ZstdPlaintextTooLarge
    3 => raise ZstdStoredTooLarge
    4 => raise ZstdOutputTooLarge
    5 => raise ZstdFrameMalformed
    6 => raise ZstdTruncated
    7 => raise ZstdTrailingData
    8 => raise ZstdDictionaryRequired
    9 => raise ZstdChecksumMismatch
    10 => raise ZstdCompressFailed(detail)
    11 => raise ZstdDecompressFailed(detail)
    12 => raise ZstdIoFailed(detail)
    13 => raise ZstdDecompressFailed(detail)
    _ => raise ZstdDecompressFailed(detail)
  }
}

///|
/// Compress a bounded 0..=4 MiB plaintext into one regular zstd frame with a
/// recorded content size and frame checksum, at level 1..=19. The output must
/// be 1..=8 MiB. Not intended for empty chunks in v2 (v2 has no empty chunks)
/// but empty input is encoded as a valid frame for lower-level callers.
pub fn compress_exact(plaintext : BytesView, level : Int) -> Bytes raise ZstdError {
  let owned = plaintext.to_owned()
  let compressed = c_compress(owned, owned.length(), level)
  let code = c_last_code()
  if code != 0 {
    raise_error(code, "zstd compression failed")
  }
  compressed
}

///|
/// Decode exactly one complete regular zstd frame into exactly
/// `expected_length` bytes (0..=4 MiB). Rejects dictionaries, checksum
/// errors, skippable first frames, concatenated/trailing bytes, truncation,
/// unknown content size, and output beyond the declared length.
pub fn decompress_exact(
  stored : BytesView,
  expected_length : Int,
) -> Bytes raise ZstdError {
  let owned = stored.to_owned()
  let decoded = c_decompress(owned, owned.length(), expected_length)
  let code = c_last_code()
  if code != 0 {
    raise_error(code, "zstd decompression failed")
  }
  decoded
}

///|
/// Stream one legacy v1 zstd frame from the exact compressed extent
/// `[src_offset, src_offset + src_len)` of `src_fd` into `dst_fd`, using a
/// fresh decoder context without a dictionary. Requires the frame to end
/// exactly at the recorded extent end, consume all compressed bytes, produce
/// exactly `expected_length` plaintext bytes, and never write more than the
/// declared size. Output is written sequentially to the current file offset.
pub fn decode_fd_exact(
  src_fd : Int,
  src_offset : UInt64,
  src_len : UInt64,
  dst_fd : Int,
  expected_length : UInt64,
) -> Unit raise ZstdError {
  let status = c_decode_fd(src_fd, src_offset, src_len, dst_fd, expected_length)
  let code = c_last_code()
  if status != 0 || code != 0 {
    raise_error(code, "zstd streaming decompression failed")
  }
}
