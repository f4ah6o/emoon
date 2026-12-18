///|
/// Pure streaming v2 image builder. The caller supplies already-read plaintext
/// chunks (at most 4 MiB each) and writes the returned stored bytes to the
/// staged output. The builder keeps only the current chunk, the manifest
/// records, and streaming hashers in memory; it never holds a whole file or
/// payload.
pub struct StreamBuilder {
  plan : Array[PlannedEntry]
  entries : Array[@format.Entry]
  chunks : Array[@format.Chunk]
  payload_hasher : @compression.Sha256
  mut file_hasher : @compression.Sha256?
  mut next_entry : Int
  mut file_open : Bool
  mut short_chunk_seen : Bool
  mut first_chunk : UInt64
  mut file_chunk_count : UInt64
  mut file_plaintext_size : UInt64
  mut payload_size : UInt64
  mut uncompressed_size : UInt64
  mut finished : Bool
  level : Int
  codec : @format.Codec
}

///|
/// Create a streaming builder for a validated, bytewise-sorted plan.
/// `level` is the codec level: for Deflate (the default codec) 0-9 is used
/// for per-chunk best-of selection, where chunks that do not shrink are
/// stored; for Zstd 1-19 is used and every chunk is emitted as a regular zstd
/// frame; Store ignores the level. An unavailable zstd backend is rejected
/// explicitly and never falls back to another codec.
pub fn StreamBuilder::new(
  plan : Array[PlannedEntry],
  level? : Int = 6,
  codec? : @format.Codec = @format.Codec::Deflate,
) -> StreamBuilder raise BuildError {
  let is_store = match codec {
    @format.Codec::Store => true
    @format.Codec::Deflate => false
    @format.Codec::Zstd => {
      if !@compression.supports_codec(@format.Codec::Zstd) {
        raise BuildError("zstd compression backend is unavailable")
      }
      false
    }
    _ =>
      raise BuildError(
        "unsupported stream builder codec: only store, deflate, and zstd are available",
      )
  }
  if codec == @format.Codec::Deflate && (level < 0 || level > 9) {
    raise BuildError("invalid deflate level \{level}: expected 0-9")
  }
  if codec == @format.Codec::Zstd && (level < 1 || level > 19) {
    raise BuildError("invalid zstd level \{level}: expected 1-19")
  }
  validate_planned(plan)
  let own_plan : Array[PlannedEntry] = []
  for entry in plan {
    own_plan.push({ path: entry.path, executable: entry.executable })
  }
  {
    plan: own_plan,
    entries: [],
    chunks: [],
    payload_hasher: @compression.Sha256::new(),
    file_hasher: None,
    next_entry: 0,
    file_open: false,
    short_chunk_seen: false,
    first_chunk: 0UL,
    file_chunk_count: 0UL,
    file_plaintext_size: 0UL,
    payload_size: 0UL,
    uncompressed_size: 0UL,
    finished: false,
    level,
    codec,
  }
}

///|
pub fn StreamBuilder::entry_count(self : StreamBuilder) -> Int {
  self.plan.length()
}

///|
pub fn StreamBuilder::payload_size(self : StreamBuilder) -> UInt64 {
  self.payload_size
}

///|
pub fn StreamBuilder::uncompressed_size(self : StreamBuilder) -> UInt64 {
  self.uncompressed_size
}

///|
pub fn StreamBuilder::is_finished(self : StreamBuilder) -> Bool {
  self.finished
}

///|
/// Begin the next planned regular file. Files must be begun, fed, and ended
/// in the sorted plan order.
pub fn StreamBuilder::begin_file(self : StreamBuilder) -> Unit raise BuildError {
  if self.finished {
    raise BuildError("stream builder is already finished")
  }
  if self.file_open {
    raise BuildError("a file is already open in the stream builder")
  }
  if self.next_entry >= self.plan.length() {
    raise BuildError("all planned files have already been processed")
  }
  self.file_open = true
  self.file_hasher = Some(@compression.Sha256::new())
  self.first_chunk = self.chunks.length().to_uint64()
  self.file_chunk_count = 0UL
  self.file_plaintext_size = 0UL
  self.short_chunk_seen = false
}

///|
/// Feed one plaintext chunk of the current file. Chunks must be nonempty, at
/// most 4 MiB, and every non-final chunk must be exactly 4 MiB. Returns the
/// stored bytes to append to the payload; the manifest chunk record, payload
/// hash, and file plaintext hash are updated atomically with the returned
/// bytes.
pub fn StreamBuilder::feed_chunk(
  self : StreamBuilder,
  plaintext : BytesView,
) -> Bytes raise BuildError {
  if self.finished {
    raise BuildError("stream builder is already finished")
  }
  if !self.file_open {
    raise BuildError("no file is open in the stream builder")
  }
  let length = plaintext.length()
  let max_chunk = @compression.max_chunk_plaintext
  if length <= 0 {
    raise BuildError("chunk plaintext must not be empty")
  }
  if length > max_chunk {
    raise BuildError("chunk plaintext exceeds the 4 MiB limit: \{length} bytes")
  }
  if self.short_chunk_seen {
    raise BuildError("non-final chunk is shorter than 4 MiB")
  }
  let encoded = if self.codec == @format.Codec::Store {
    @compression.encode_chunk(@format.Codec::Store, plaintext, self.payload_size) catch {
      error => raise BuildError("chunk compression failed: \{@debug.to_string(error)}")
    }
  } else if self.codec == @format.Codec::Zstd {
    @compression.encode_chunk(
      @format.Codec::Zstd,
      plaintext,
      self.payload_size,
      level=self.level,
    ) catch {
      error => raise BuildError("chunk compression failed: \{@debug.to_string(error)}")
    }
  } else {
    @compression.encode_chunk_best(
      plaintext,
      self.payload_size,
      level=self.level,
    ) catch {
      error => raise BuildError("chunk compression failed: \{@debug.to_string(error)}")
    }
  }
  let chunk = encoded.chunk
  let stored = encoded.stored_bytes
  if chunk.stored_offset != self.payload_size ||
    chunk.stored_length != stored.length().to_uint64() {
    raise BuildError("internal chunk metadata mismatch")
  }
  match self.file_hasher {
    Some(hasher) =>
      hasher.update(plaintext) catch {
        error => raise BuildError("plaintext SHA-256 update failed: \{@debug.to_string(error)}")
      }
    None => raise BuildError("no active file hasher")
  }
  self.payload_hasher.update(stored) catch {
    error => raise BuildError("payload SHA-256 update failed: \{@debug.to_string(error)}")
  }
  self.chunks.push(chunk)
  self.file_chunk_count = self.file_chunk_count + 1UL
  self.file_plaintext_size = self.file_plaintext_size + length.to_uint64()
  self.payload_size = self.payload_size + chunk.stored_length
  if length < max_chunk {
    self.short_chunk_seen = true
  }
  stored
}

///|
/// Finish the current file and append its manifest entry. Empty files have
/// zero chunks, `first_chunk = 0`, and the SHA-256 of empty input.
pub fn StreamBuilder::end_file(self : StreamBuilder) -> Unit raise BuildError {
  if self.finished {
    raise BuildError("stream builder is already finished")
  }
  if !self.file_open {
    raise BuildError("no file is open in the stream builder")
  }
  let digest = match self.file_hasher {
    Some(hasher) =>
      hasher.finalize() catch {
        error => raise BuildError("plaintext SHA-256 finalization failed: \{@debug.to_string(error)}")
      }
    None => raise BuildError("no active file hasher")
  }
  self.file_hasher = None
  self.file_open = false
  self.short_chunk_seen = false
  let planned = self.plan[self.next_entry]
  if self.file_plaintext_size == 0UL {
    if self.file_chunk_count != 0UL {
      raise BuildError("empty file must not have chunks")
    }
    if digest != @format.sha256_empty {
      raise BuildError("empty file SHA-256 mismatch")
    }
    self.entries.push(
      @format.Entry::new(
        path=planned.path,
        executable=planned.executable,
        plaintext_size=0UL,
        plaintext_sha256=digest,
        first_chunk=0UL,
        chunk_count=0UL,
      ),
    )
  } else {
    if self.file_chunk_count == 0UL {
      raise BuildError("nonempty file must have at least one chunk")
    }
    self.entries.push(
      @format.Entry::new(
        path=planned.path,
        executable=planned.executable,
        plaintext_size=self.file_plaintext_size,
        plaintext_sha256=digest,
        first_chunk=self.first_chunk,
        chunk_count=self.file_chunk_count,
      ),
    )
  }
  self.uncompressed_size = self.uncompressed_size + self.file_plaintext_size
  self.next_entry = self.next_entry + 1
}

///|
/// Finish streaming all planned files, encode the manifest and footer, and
/// round-trip decode them to verify counts, coverage, hashes, and layout
/// before the caller writes them and publishes the output.
pub fn StreamBuilder::finish(self : StreamBuilder) -> @format.EncodedMetadata raise BuildError {
  if self.finished {
    raise BuildError("stream builder is already finished")
  }
  if self.file_open {
    raise BuildError("a file is still open in the stream builder")
  }
  if self.next_entry != self.plan.length() {
    raise BuildError(
      "not all planned files were processed: \{self.next_entry} of \{self.plan.length()}",
    )
  }
  let payload_digest = self.payload_hasher.finalize() catch {
    error => raise BuildError("payload SHA-256 finalization failed: \{@debug.to_string(error)}")
  }
  let manifest = @format.Manifest::new(entries=self.entries, chunks=self.chunks)
  let encoded = @format.encode_metadata(manifest, payload_digest) catch {
    error => raise BuildError("cannot encode metadata: \{@debug.to_string(error)}")
  }
  let decoded = @format.decode_metadata(encoded.footer_bytes, encoded.manifest_bytes) catch {
    error => raise BuildError("encoded metadata failed verification: \{@debug.to_string(error)}")
  }
  let footer = decoded.footer
  let manifest_size = encoded.manifest_bytes.length().to_uint64()
  let footer_size = encoded.footer_bytes.length().to_uint64()
  if footer.payload_offset != 0UL {
    raise BuildError("metadata verification failed: payload_offset is not zero")
  }
  if footer.payload_size != self.payload_size {
    raise BuildError("metadata verification failed: payload_size mismatch")
  }
  if footer.manifest_offset != self.payload_size {
    raise BuildError("metadata verification failed: manifest_offset mismatch")
  }
  if footer.manifest_size != manifest_size {
    raise BuildError("metadata verification failed: manifest_size mismatch")
  }
  if footer.entry_count != self.entries.length().to_uint64() {
    raise BuildError("metadata verification failed: entry_count mismatch")
  }
  if footer.chunk_count != self.chunks.length().to_uint64() {
    raise BuildError("metadata verification failed: chunk_count mismatch")
  }
  if footer_size != @format.footer_size.to_uint64() {
    raise BuildError("metadata verification failed: footer_size mismatch")
  }
  if footer.image_size != self.payload_size + manifest_size + footer_size {
    raise BuildError("metadata verification failed: image_size mismatch")
  }
  if footer.payload_sha256 != payload_digest {
    raise BuildError("metadata verification failed: payload hash mismatch")
  }
  @format.validate_footer_manifest(footer, decoded.manifest) catch {
    error =>
      raise BuildError("metadata verification failed: \{@debug.to_string(error)}")
  }
  self.finished = true
  encoded
}
