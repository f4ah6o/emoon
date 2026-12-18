///|
/// Result of encode_metadata: the exact manifest bytes and the 256-byte
/// footer that follows them after the stored payload.
#derive(Eq, Debug)
pub(all) struct EncodedMetadata {
  manifest_bytes : Bytes
  footer_bytes : Bytes
}

///|
/// Verified footer + manifest pair (payload bytes are verified separately).
#derive(Eq, Debug)
pub(all) struct PackedMetadata {
  footer : Footer
  manifest : Manifest
}

///|
/// Cross-check a validated footer against a manifest:
/// counts must match and the chunks' contiguous coverage must end exactly at
/// `footer.payload_size`.
pub fn validate_footer_manifest(
  footer : Footer,
  manifest : Manifest,
) -> Unit raise FormatError {
  validate_footer_layout(footer)
  validate_manifest(manifest)
  if footer.entry_count != manifest.entries.length().to_uint64() {
    raise EntryCountMismatch
  }
  if footer.chunk_count != manifest.chunks.length().to_uint64() {
    raise ChunkCountMismatch
  }
  if footer.payload_size != chunk_coverage_end(manifest) {
    raise PayloadSizeMismatch
  }
}

///|
/// Encode manifest bytes, hash them, build the footer over those exact bytes
/// and counts, and hash/seal the footer. The caller supplies the stored
/// payload's SHA-256 (stream it while writing payload bytes in the writer).
pub fn encode_metadata(
  manifest : Manifest,
  payload_sha256 : Bytes,
) -> EncodedMetadata raise FormatError {
  let manifest_bytes = encode_manifest(manifest)
  let manifest_digest = sha256_bytes(manifest_bytes)
  let footer = Footer::build(
    payload_size=chunk_coverage_end(manifest),
    manifest_size=manifest_bytes.length().to_uint64(),
    entry_count=manifest.entries.length().to_uint64(),
    chunk_count=manifest.chunks.length().to_uint64(),
    payload_sha256~,
    manifest_sha256=manifest_digest,
  )
  let footer_bytes = encode_footer(footer)
  { manifest_bytes, footer_bytes }
}

///|
/// Decode footer and manifest bytes as one verified metadata unit:
/// - decode_footer verifies structure, limits, layout, and footer_sha256;
/// - manifest bytes must be exactly footer.manifest_size bytes;
/// - manifest_sha256 must match those exact manifest bytes;
/// - decode_manifest validates every manifest invariant;
/// - footer counts and payload_size must agree with the manifest.
///
/// This function intentionally takes only footer bytes and manifest bytes; it
/// never requires loading the payload or the whole image. Payload bytes must
/// still be hashed against footer.payload_sha256 before trust/use.
pub fn decode_metadata(
  footer_bytes : BytesView,
  manifest_bytes : BytesView,
) -> PackedMetadata raise FormatError {
  let footer = decode_footer(footer_bytes)
  if manifest_bytes.length().to_uint64() != footer.manifest_size {
    raise ManifestSizeMismatch
  }
  let computed = sha256_bytes(manifest_bytes)
  if computed != footer.manifest_sha256 {
    raise ManifestHashMismatch
  }
  let manifest = decode_manifest(manifest_bytes)
  validate_footer_manifest(footer, manifest)
  { footer, manifest }
}
