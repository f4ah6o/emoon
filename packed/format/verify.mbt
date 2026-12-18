///|
/// Verify stored chunk bytes against declared stored_length and stored_sha256
/// before decoding. Any mismatch raises before plaintext is produced.
pub fn verify_chunk_stored(
  chunk : Chunk,
  stored_bytes : BytesView,
) -> Unit raise FormatError {
  if stored_bytes.length().to_uint64() != chunk.stored_length {
    raise ChunkStoredLengthMismatch
  }
  let actual = sha256_bytes(stored_bytes)
  if actual != chunk.stored_sha256 {
    raise ChunkStoredHashMismatch
  }
}

///|
/// Verify decoded chunk plaintext against declared plaintext_length and
/// plaintext_sha256 before accepting or writing it.
pub fn verify_chunk_plaintext(
  chunk : Chunk,
  plaintext : BytesView,
) -> Unit raise FormatError {
  if plaintext.length().to_uint64() != chunk.plaintext_length.to_uint64() {
    raise ChunkPlaintextLengthMismatch
  }
  let actual = sha256_bytes(plaintext)
  if actual != chunk.plaintext_sha256 {
    raise ChunkPlaintextHashMismatch
  }
}

///|
/// Verify one entry's complete extracted plaintext against its size and hash.
pub fn verify_entry_plaintext(
  entry : Entry,
  plaintext : BytesView,
) -> Unit raise FormatError {
  if plaintext.length().to_uint64() != entry.plaintext_size {
    raise EntryPlaintextLengthMismatch
  }
  let actual = sha256_bytes(plaintext)
  if actual != entry.plaintext_sha256 {
    raise EntryPlaintextHashMismatch
  }
}

///|
/// Convenience verification for an in-memory payload. Streaming readers
/// should feed payload slices to moonbitlang/x/crypto's SHA256 instead and
/// compare the digest with `footer.payload_sha256`.
pub fn verify_payload_sha256(
  footer : Footer,
  payload_bytes : BytesView,
) -> Unit raise FormatError {
  if payload_bytes.length().to_uint64() != footer.payload_size {
    raise PayloadSizeMismatch
  }
  let actual = sha256_bytes(payload_bytes)
  if actual != footer.payload_sha256 {
    raise PayloadHashMismatch
  }
}
