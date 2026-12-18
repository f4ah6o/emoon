///|
/// SHA-256 digest size in bytes.
pub let sha256_digest_size : Int32 = 32

///|
/// Streaming SHA-256 hasher over arbitrary `BytesView` chunks.
///
/// The wrapper around `moonbitlang/x/crypto`'s `SHA256` accepts any number of
/// updates (including empty views and sub-views of a larger buffer) and
/// returns the 32-byte digest exactly once. After `finalize` or
/// `finalize_hex` succeeds, further `update` or `finalize` calls raise
/// `HashAlreadyFinalized`; the digest is never reused or silently recomputed.
/// Callers streaming files or payloads feed bounded chunks to `update` instead
/// of loading the whole input.
struct Sha256 {
  hasher : @crypto.SHA256
  mut finalized : Bool
}

///|
pub fn Sha256::new() -> Sha256 {
  { hasher: @crypto.SHA256::new(), finalized: false, }
}

///|
/// Feed another byte view to the hash. Empty views are accepted and do not
/// change the state.
pub fn Sha256::update(
  self : Sha256,
  data : BytesView,
) -> Unit raise CompressionError {
  if self.finalized {
    raise HashAlreadyFinalized
  }
  self.hasher.update(data)
}

///|
/// Finalize and return a newly allocated 32-byte digest. Single use only:
/// raising `HashAlreadyFinalized` leaves the prior digest untouched.
pub fn Sha256::finalize(self : Sha256) -> Bytes raise CompressionError {
  if self.finalized {
    raise HashAlreadyFinalized
  }
  self.finalized = true
  let digest = self.hasher.finalize()
  Bytes::from_array(digest[:])
}

///|
/// Finalize once and return the digest as lowercase hexadecimal (64 chars).
pub fn Sha256::finalize_hex(self : Sha256) -> String raise CompressionError {
  digest_to_hex(self.finalize())
}

///|
/// Lowercase hexadecimal encoding of a digest (also the v2 cache-key form).
pub fn digest_to_hex(digest : BytesView) -> String {
  @crypto.bytes_to_hex_string(digest)
}
