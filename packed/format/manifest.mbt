///|
/// Manifest header and fixed record sizes.
pub let manifest_header_size : Int = 32

///|
/// Fixed bytes in one entry record excluding its variable-length path.
pub let entry_record_fixed_size : Int = 64

///|
pub let chunk_record_size : Int = 92

///|
/// Per-chunk size limits from the v2 design.
pub let max_chunk_plaintext : UInt32 = 4194304U

///|
pub let max_chunk_stored : UInt64 = 8388608UL

///|
/// Valid v2 chunk codecs: store=1, deflate=2, zstd=3.
#derive(Eq, Debug)
pub(all) enum Codec {
  Store
  Deflate
  Zstd
}

///|
pub fn Codec::to_byte(self : Codec) -> Byte {
  match self {
    Store => 1U.to_byte()
    Deflate => 2U.to_byte()
    Zstd => 3U.to_byte()
  }
}

///|
pub fn Codec::from_byte(value : Byte) -> Codec? {
  match value.to_int() {
    1 => Some(Store)
    2 => Some(Deflate)
    3 => Some(Zstd)
    _ => None
  }
}

///|
/// One regular-file manifest entry. `type` is implicitly regular=1 and
/// `entry_flags` is bit 0 executable (`executable`); all other bits/reserved
/// fields are zero in the canonical encoding.
#derive(Eq, Debug)
pub(all) struct Entry {
  path : String
  executable : Bool
  plaintext_size : UInt64
  plaintext_sha256 : Bytes
  first_chunk : UInt64
  chunk_count : UInt64
}

///|
pub fn Entry::new(
  path~ : String,
  executable? : Bool = false,
  plaintext_size~ : UInt64,
  plaintext_sha256~ : Bytes,
  first_chunk~ : UInt64,
  chunk_count~ : UInt64,
) -> Entry {
  { path, executable, plaintext_size, plaintext_sha256, first_chunk, chunk_count }
}

///|
/// One global chunk record. `codec_flags`, `reserved`, and `reserved2` are
/// always zero in the canonical encoding.
#derive(Eq, Debug)
pub(all) struct Chunk {
  codec : Codec
  stored_offset : UInt64
  stored_length : UInt64
  plaintext_length : UInt32
  plaintext_sha256 : Bytes
  stored_sha256 : Bytes
}

///|
pub fn Chunk::new(
  codec~ : Codec,
  stored_offset~ : UInt64,
  stored_length~ : UInt64,
  plaintext_length~ : UInt32,
  plaintext_sha256~ : Bytes,
  stored_sha256~ : Bytes,
) -> Chunk {
  {
    codec,
    stored_offset,
    stored_length,
    plaintext_length,
    plaintext_sha256,
    stored_sha256,
  }
}

///|
/// Decoded v2 manifest: entries sorted bytewise by path, followed by global
/// chunk records contiguous over the stored payload.
#derive(Eq, Debug)
pub(all) struct Manifest {
  entries : Array[Entry]
  chunks : Array[Chunk]
}

///|
pub fn Manifest::new(
  entries? : Array[Entry] = [],
  chunks? : Array[Chunk] = [],
) -> Manifest {
  { entries, chunks }
}

///|
/// Validate every manifest invariant:
/// - counts, codec values, per-chunk stored/plaintext limits, store hash and
///   length invariants, contiguous chunk records starting at offset zero;
/// - strict path policy, NFC, bytewise sorted unique paths, no caseless
///   collisions, no component-wise directory/file conflicts;
/// - empty-file conventions and nonempty entries' chunk ranges partitioning
///   the global chunk sequence exactly once in order with matching sizes.
pub fn validate_manifest(manifest : Manifest) -> Unit raise FormatError {
  let entries = manifest.entries
  let chunks = manifest.chunks
  let entry_total = entries.length().to_uint64()
  let chunk_total = chunks.length().to_uint64()
  if entry_total > max_entry_count {
    raise EntryCountExceedsLimit
  }
  if chunk_total > max_chunk_count {
    raise ChunkCountExceedsLimit
  }

  // Paths: strict UTF-8/NFC/policy, bytewise order/uniqueness, caseless
  // collisions, and component-wise directory/file conflicts.
  let seen_caseless : Map[String, String] = Map([])
  let seen_paths : Map[Bytes, Unit] = Map([])
  let mut prev_path : Bytes? = None
  let mut i = 0
  while i < entries.length() {
    let raw : Bytes = @utf8.encode(entries[i].path)
    let raw_view : BytesView = raw.clamped_view()
    let decoded = validate_path_bytes(raw_view)
    match prev_path {
      Some(prev) => {
        let cmp = compare_bytes(prev.clamped_view(), raw_view)
        if cmp == 0 {
          raise PathDuplicate
        }
        if cmp > 0 {
          raise PathUnsorted
        }
      }
      None => ()
    }
    let key = caseless_key(decoded)
    match seen_caseless.get(key) {
      Some(_) => raise CaselessCollision
      None => seen_caseless.set(key, decoded)
    }
    let mut p = 0
    while p < raw_view.length() {
      if raw_view[p].to_int() == 0x2F {
        let prefix : Bytes = raw_view[0:p].to_owned()
        if seen_paths.contains(prefix) {
          raise PathDirectoryFileConflict
        }
      }
      p = p + 1
    }
    seen_paths.set(raw, ())
    prev_path = Some(raw)
    i = i + 1
  }

  // Global chunk records: field limits, store invariants, and exact
  // contiguous stored payload coverage from offset zero.
  let mut expected_offset : UInt64 = 0UL
  let mut c = 0
  while c < chunks.length() {
    let chunk = chunks[c]
    check_digest(chunk.plaintext_sha256)
    check_digest(chunk.stored_sha256)
    if chunk.stored_length == 0UL {
      raise ChunkStoredLengthZero
    }
    if chunk.stored_length > max_chunk_stored {
      raise ChunkStoredLengthExceedsLimit
    }
    if chunk.plaintext_length == 0U {
      raise ChunkPlaintextLengthZero
    }
    if chunk.plaintext_length > max_chunk_plaintext {
      raise ChunkPlaintextLengthExceedsLimit
    }
    match chunk.codec {
      Store => {
        if chunk.stored_length != chunk.plaintext_length.to_uint64() {
          raise StoreLengthMismatch
        }
        if chunk.stored_sha256 != chunk.plaintext_sha256 {
          raise StoreHashMismatch
        }
      }
      Deflate | Zstd => ()
    }
    if c == 0 {
      if chunk.stored_offset != 0UL {
        raise ChunkOffsetStartNonZero
      }
    } else if chunk.stored_offset != expected_offset {
      raise ChunkOffsetGapOrOverlap
    }
    expected_offset = add_u64_or_overflow(chunk.stored_offset, chunk.stored_length)
    c = c + 1
  }

  // Entry ownership: empty-file convention, exact ascending partition of the
  // chunk sequence, and plaintext length sums matching entry size.
  let mut expected_next : UInt64 = 0UL
  let mut e = 0
  while e < entries.length() {
    let entry = entries[e]
    check_digest(entry.plaintext_sha256)
    if entry.plaintext_size == 0UL {
      if entry.first_chunk != 0UL {
        raise EmptyFileFirstChunkNonZero
      }
      if entry.chunk_count != 0UL {
        raise EmptyFileHasChunks
      }
      if entry.plaintext_sha256 != sha256_empty {
        raise EmptyFileHashMismatch
      }
    } else {
      if entry.chunk_count == 0UL {
        raise NonEmptyFileNoChunks
      }
      let last = match checked_add_u64(entry.first_chunk, entry.chunk_count) {
        Some(value) => value
        None => raise ChunkRangeOverflow
      }
      if last > chunk_total {
        raise ChunkRangeOutOfBounds
      }
      if entry.first_chunk != expected_next {
        raise ChunkRangeNotContiguous
      }
      let mut sum : UInt64 = 0UL
      let mut ci = entry.first_chunk
      while ci < last {
        let chunk = chunks[ci.to_int()]
        sum = add_u64_or_overflow(sum, chunk.plaintext_length.to_uint64())
        ci = ci + 1UL
      }
      if sum != entry.plaintext_size {
        raise EntryPlaintextSizeMismatch
      }
      expected_next = last
    }
    e = e + 1
  }
  if expected_next != chunk_total {
    raise EntryChunksNotExhausted
  }
}

///|
/// Stored payload byte length implied by validated contiguous chunk records
/// (the end offset of the last chunk, or zero without chunks).
fn chunk_coverage_end(manifest : Manifest) -> UInt64 {
  let n = manifest.chunks.length()
  if n == 0 {
    0UL
  } else {
    let last = manifest.chunks[n - 1]
    last.stored_offset + last.stored_length
  }
}

///|
/// Enforce the manifest byte-size limit (268435456 bytes). Shared by the
/// encoder's computed size and the decoder's input size check.
fn ensure_manifest_size(size : UInt64) -> Unit raise FormatError {
  if size > manifest_size_limit {
    raise ManifestSizeExceedsLimit
  }
}

///|
/// Validate `manifest` and return the exact stored payload size it covers.
pub fn manifest_payload_size(manifest : Manifest) -> UInt64 raise FormatError {
  validate_manifest(manifest)
  chunk_coverage_end(manifest)
}

///|
/// Validate and encode a manifest in the exact v2 layout:
/// 32-byte header, all entry records in order, all chunk records in order,
/// no padding or trailing bytes.
pub fn encode_manifest(manifest : Manifest) -> Bytes raise FormatError {
  validate_manifest(manifest)
  let entries = manifest.entries
  let chunks = manifest.chunks
  let mut total : UInt64 = manifest_header_size.to_uint64()
  let mut i = 0
  while i < entries.length() {
    let path_len = @utf8.encode(entries[i].path).length().to_uint64()
    total = add_u64_or_overflow(total, entry_record_fixed_size.to_uint64())
    total = add_u64_or_overflow(total, path_len)
    i = i + 1
  }
  let mut c = 0
  while c < chunks.length() {
    total = add_u64_or_overflow(total, chunk_record_size.to_uint64())
    c = c + 1
  }
  ensure_manifest_size(total)
  let out = @buffer.Buffer(capacity=total.to_int())
  out.write_bytesview(manifest_magic)
  out.write_uint16_le(2U.to_uint16())
  out.write_uint16_le(manifest_header_size.to_uint16())
  out.write_uint_le(0U)
  out.write_uint64_le(entries.length().to_uint64())
  out.write_uint64_le(chunks.length().to_uint64())
  i = 0
  while i < entries.length() {
    let entry = entries[i]
    let path_bytes : Bytes = @utf8.encode(entry.path)
    out.write_uint_le(path_bytes.length().reinterpret_as_uint())
    out.write_bytesview(path_bytes)
    out.write_byte(1U.to_byte()) // type: regular file
    out.write_byte(if entry.executable { 1U.to_byte() } else { 0U.to_byte() })
    out.write_uint16_le(0U.to_uint16()) // reserved
    out.write_uint64_le(entry.plaintext_size)
    out.write_bytesview(entry.plaintext_sha256)
    out.write_uint64_le(entry.first_chunk)
    out.write_uint64_le(entry.chunk_count)
    i = i + 1
  }
  c = 0
  while c < chunks.length() {
    let chunk = chunks[c]
    out.write_byte(chunk.codec.to_byte())
    out.write_byte(0U.to_byte()) // codec_flags
    out.write_uint16_le(0U.to_uint16()) // reserved
    out.write_uint64_le(chunk.stored_offset)
    out.write_uint64_le(chunk.stored_length)
    out.write_uint_le(chunk.plaintext_length)
    out.write_uint_le(0U) // reserved2
    out.write_bytesview(chunk.plaintext_sha256)
    out.write_bytesview(chunk.stored_sha256)
    c = c + 1
  }
  out.to_bytes()
}

///|
/// Decode and fully validate one manifest byte sequence. Rejects short,
/// oversized, malformed, truncated, trailing-byte, unknown-field, bad-path,
/// duplicate/unsorted/colliding/conflicting, bad-codec, bad-range, and
/// bad-digest-length inputs.
pub fn decode_manifest(manifest_bytes : BytesView) -> Manifest raise FormatError {
  let total_len = manifest_bytes.length()
  ensure_manifest_size(total_len.to_uint64())
  if total_len < manifest_header_size {
    raise ManifestTooShort
  }
  if compare_bytes(manifest_bytes[0:8], manifest_magic) != 0 {
    raise ManifestMagicMismatch
  }
  if read_u16_le(manifest_bytes, 8).to_int() != 2 {
    raise UnsupportedManifestVersion
  }
  if read_u16_le(manifest_bytes, 10).to_int() != manifest_header_size {
    raise ManifestHeaderLengthInvalid
  }
  if read_u32_le(manifest_bytes, 12) != 0U {
    raise ManifestFlagsNonZero
  }
  let entry_count = read_u64_le(manifest_bytes, 16)
  let chunk_count = read_u64_le(manifest_bytes, 24)
  if entry_count > max_entry_count {
    raise EntryCountExceedsLimit
  }
  if chunk_count > max_chunk_count {
    raise ChunkCountExceedsLimit
  }
  let mut pos = manifest_header_size
  let entries : Array[Entry] = []
  let entry_total = entry_count.to_int()
  let mut e = 0
  while e < entry_total {
    if total_len - pos < 4 {
      raise EntryTruncated
    }
    let path_len_u32 = read_u32_le(manifest_bytes, pos)
    pos = pos + 4
    if path_len_u32 == 0U {
      raise PathEmpty
    }
    if path_len_u32 > max_path_len.reinterpret_as_uint() {
      raise PathTooLong
    }
    let path_len = path_len_u32.reinterpret_as_int()
    if total_len - pos < path_len {
      raise EntryTruncated
    }
    let path_bytes = manifest_bytes[pos:pos + path_len]
    let path = validate_path_bytes(path_bytes)
    pos = pos + path_len
    if total_len - pos < 60 {
      raise EntryTruncated
    }
    let entry_type = manifest_bytes[pos].to_int()
    pos = pos + 1
    if entry_type != 1 {
      raise InvalidEntryType
    }
    let flags = manifest_bytes[pos].to_int()
    pos = pos + 1
    if (flags & 0xFE) != 0 {
      raise InvalidEntryFlags
    }
    let reserved = read_u16_le(manifest_bytes, pos)
    pos = pos + 2
    if reserved.to_int() != 0 {
      raise EntryReservedNonZero
    }
    let plaintext_size = read_u64_le(manifest_bytes, pos)
    pos = pos + 8
    let plaintext_sha256 = manifest_bytes[pos:pos + 32].to_owned()
    pos = pos + 32
    let first_chunk = read_u64_le(manifest_bytes, pos)
    pos = pos + 8
    let entry_chunk_count = read_u64_le(manifest_bytes, pos)
    pos = pos + 8
    entries.push(
      Entry::new(
        path~,
        executable=(flags & 1) != 0,
        plaintext_size~,
        plaintext_sha256~,
        first_chunk~,
        chunk_count=entry_chunk_count,
      ),
    )
    e = e + 1
  }
  let chunks : Array[Chunk] = []
  let chunk_total = chunk_count.to_int()
  let mut c = 0
  while c < chunk_total {
    if total_len - pos < chunk_record_size {
      raise ChunkTruncated
    }
    let codec_byte = manifest_bytes[pos]
    pos = pos + 1
    let codec = match Codec::from_byte(codec_byte) {
      Some(value) => value
      None => raise InvalidCodec
    }
    let codec_flags = manifest_bytes[pos].to_int()
    pos = pos + 1
    if codec_flags != 0 {
      raise CodecFlagsNonZero
    }
    let reserved = read_u16_le(manifest_bytes, pos)
    pos = pos + 2
    if reserved.to_int() != 0 {
      raise ChunkReservedNonZero
    }
    let stored_offset = read_u64_le(manifest_bytes, pos)
    pos = pos + 8
    let stored_length = read_u64_le(manifest_bytes, pos)
    pos = pos + 8
    let plaintext_length = read_u32_le(manifest_bytes, pos)
    pos = pos + 4
    let reserved2 = read_u32_le(manifest_bytes, pos)
    pos = pos + 4
    if reserved2 != 0U {
      raise ChunkReserved2NonZero
    }
    let plaintext_sha256 = manifest_bytes[pos:pos + 32].to_owned()
    pos = pos + 32
    let stored_sha256 = manifest_bytes[pos:pos + 32].to_owned()
    pos = pos + 32
    chunks.push(
      Chunk::new(
        codec~,
        stored_offset~,
        stored_length~,
        plaintext_length~,
        plaintext_sha256~,
        stored_sha256~,
      ),
    )
    c = c + 1
  }
  if pos != total_len {
    raise ManifestTrailingBytes
  }
  let manifest = Manifest::new(entries~, chunks~)
  validate_manifest(manifest)
  manifest
}
