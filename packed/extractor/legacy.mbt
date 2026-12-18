///|
/// Read-only Packed Format v1 compatibility API: strict ELF64 tail carrier
/// parsing, footer/manifest/hash validation, native zstd extraction, and the
/// separate `emoon/packed-v1/<manifest-sha256>` cache namespace.
///
/// v1 is a distinct format from v2: none of the v2 `PackedImage`,
/// `ProbeResult`, or `extract_image` entry points accept v1 bytes, and the v1
/// entry points below never accept v2 images. Legacy v1 extraction is only
/// available on native builds with the libzstd backend; metadata parsing also
/// lives in the target-independent `packed/legacy` package.

///|
/// Result of a read-only v1 probe. `LegacyValid` requires footer checksum,
/// geometry, strict ELF64 carrier, manifest hash/schema, and global payload
/// hash all to verify. A damaged packed image is never reported as bare.
#derive(Eq, Debug)
pub(all) enum LegacyProbeResult {
  LegacyBare
  LegacyInvalid(String)
  LegacyValid
}

///|
/// Outcome of loading legacy v1 metadata from a carrier. Payload bytes are
/// hashed separately by `verify_legacy_carrier`.
pub(all) enum LegacyTailLoad {
  LegacyTailBare
  LegacyTailInvalid(String)
  LegacyTailValid(LegacyPackedImage)
}

///|
/// Loaded v1 image metadata. `source` stays borrowed until the owner closes
/// the underlying `ImageSource`.
pub struct LegacyPackedImage {
  priv source : &ImageSource
  priv metadata : @legacy.LegacyMetadata
  priv logical_eof : UInt64
  priv image_size : UInt64
  priv footer_bytes : Bytes
  priv manifest_bytes : Bytes
}

///|
pub fn LegacyPackedImage::footer(self : LegacyPackedImage) -> @legacy.LegacyFooter {
  self.metadata.footer
}

///|
pub fn LegacyPackedImage::manifest(self : LegacyPackedImage) -> @legacy.LegacyManifest {
  self.metadata.manifest
}

///|
pub fn LegacyPackedImage::footer_bytes(self : LegacyPackedImage) -> Bytes {
  self.footer_bytes
}

///|
pub fn LegacyPackedImage::manifest_bytes(self : LegacyPackedImage) -> Bytes {
  self.manifest_bytes
}

///|
/// Absolute offset where the v1 payload begins (the ELF runtime length).
pub fn LegacyPackedImage::image_start(self : LegacyPackedImage) -> UInt64 {
  self.logical_eof
}

///|
/// Size of the trailing v1 overlay: payload + manifest + 160-byte footer.
pub fn LegacyPackedImage::image_size(self : LegacyPackedImage) -> UInt64 {
  self.image_size
}

///|
/// Cache key: lowercase hex of the footer's verified `manifest_sha256`.
pub fn LegacyPackedImage::cache_key(self : LegacyPackedImage) -> String {
  @format.digest_to_hex(self.metadata.footer.manifest_sha256)
}

///|
pub fn LegacyPackedImage::close(self : LegacyPackedImage) -> Unit {
  self.source.close()
}

///|
fn legacy_format_error_text(error : @legacy.LegacyError) -> String {
  @debug.to_string(error)
}

///|
fn legacy_zstd_error_text(error : @zstd.ZstdError) -> String {
  error.message()
}

///|
/// Borrow the raw host descriptor of an open regular-file image for the
/// legacy zstd fd-streaming decoder. Only valid for `FileSource`.
fn FileSource::legacy_fd(self : FileSource) -> Int {
  @platform.image_fd(self.inner.handle)
}

///|
/// Read the final 160 bytes of `source` and classify/validate it as v1
/// metadata. Only ELF64 carriers with an exact tail overlay are accepted;
/// bare ELF64 images with no overlay are `LegacyTailBare`. Payload bytes are
/// not hashed here.
pub fn load_legacy_carrier_image(source : &ImageSource) -> LegacyTailLoad {
  let total = source.source_size()
  if total < @legacy.legacy_footer_size.to_uint64() {
    // Mirrors v1 load_container: a regular file shorter than the fixed footer
    // is classified absent before carrier checks.
    return LegacyTailBare
  }
  let footer_offset = total - @legacy.legacy_footer_size.to_uint64()
  let footer_bytes = source.read_at(
    footer_offset,
    @legacy.legacy_footer_size,
  ) catch {
    IoError(message) => return LegacyTailInvalid("cannot read v1 footer: \{message}")
    InvalidImage(message) =>
      return LegacyTailInvalid("cannot read v1 footer: \{message}")
    CacheError(message) =>
      return LegacyTailInvalid("cannot read v1 footer: \{message}")
    BareImage => return LegacyTailInvalid("cannot read v1 footer")
  }
  if footer_bytes.length() != @legacy.legacy_footer_size {
    return LegacyTailInvalid("v1 footer read is truncated")
  }
  let adapter = ImageSourceAdapter::new(source)
  let byte_source : &@executable.ByteSource = adapter
  if !@legacy.has_legacy_footer_magic(footer_bytes) {
    // No v1 footer magic: bare only for a structurally valid ELF64 runtime
    // whose logical EOF equals physical EOF. Any trailing overlay or
    // non-ELF/non-structural image is invalid, never bare.
    match @executable.locate_elf64_runtime(byte_source) {
      Some(logical_eof) =>
        if logical_eof == total {
          return LegacyTailBare
        } else {
          return LegacyTailInvalid(
            "ELF64 runtime has trailing bytes without a valid v1 footer footer magic",
          )
        }
      None =>
        return LegacyTailInvalid(
          "legacy v1 carrier is not a structurally valid ELF64 runtime and has no v1 footer",
        )
    }
  }
  let footer = @legacy.decode_legacy_footer(footer_bytes) catch {
    error => return LegacyTailInvalid("v1 footer: \{legacy_format_error_text(error)}")
  }
  @legacy.validate_legacy_footer_geometry(footer, total) catch {
    error =>
      return LegacyTailInvalid(
        "v1 footer geometry: \{legacy_format_error_text(error)}",
      )
  }
  let logical_eof = match @executable.locate_elf64_runtime(byte_source) {
    Some(value) => value
    None =>
      return LegacyTailInvalid(
        "legacy v1 carrier is not a structurally valid ELF64 runtime",
      )
  }
  if logical_eof != footer.payload_offset {
    return LegacyTailInvalid(
      "v1 payload_offset does not equal the ELF64 runtime logical EOF",
    )
  }
  if footer.manifest_length > legacy_manifest_read_limit() {
    return LegacyTailInvalid("v1 manifest exceeds the 128 MiB limit")
  }
  let manifest_length = footer.manifest_length.to_int()
  let manifest_bytes = source.read_at(footer.manifest_offset, manifest_length)
  catch {
    IoError(message) =>
      return LegacyTailInvalid("cannot read v1 manifest: \{message}")
    InvalidImage(message) =>
      return LegacyTailInvalid("cannot read v1 manifest: \{message}")
    CacheError(message) =>
      return LegacyTailInvalid("cannot read v1 manifest: \{message}")
    BareImage => return LegacyTailInvalid("cannot read v1 manifest")
  }
  if manifest_bytes.length() != manifest_length {
    return LegacyTailInvalid("v1 manifest read is truncated")
  }
  let metadata = @legacy.decode_legacy_metadata(footer_bytes, manifest_bytes)
  catch {
    error =>
      return LegacyTailInvalid(
        "v1 metadata: \{legacy_format_error_text(error)}",
      )
  }
  LegacyTailValid({
    source,
    metadata,
    logical_eof,
    image_size: total - logical_eof,
    footer_bytes,
    manifest_bytes,
  })
}

///|
fn legacy_manifest_read_limit() -> UInt64 {
  134217728UL
}

///|
/// Stream the exact compressed payload byte range through `hasher`.
fn hash_legacy_payload(
  source : &ImageSource,
  footer : @legacy.LegacyFooter,
  hasher : @compression.Sha256,
) -> Unit raise ExtractError {
  let block_size = 1048576
  let mut completed = 0UL
  while completed < footer.payload_length {
    let remaining = footer.payload_length - completed
    let want = if remaining < block_size.to_uint64() {
      remaining.to_int()
    } else {
      block_size
    }
    let block = source.read_at(footer.payload_offset + completed, want)
    if block.length() != want {
      raise InvalidImage("short read while hashing v1 payload")
    }
    hasher.update(block) catch {
      _ => raise InvalidImage("v1 payload hash update failed")
    }
    completed = completed + want.to_uint64()
  }
}

///|
/// Re-read and verify the v1 footer checksum, geometry, ELF carrier,
/// manifest hash/schema, and global compressed payload hash from the
/// source. Used by probes, warm-cache returns, and raced-publication adoption.
pub fn verify_legacy_carrier(image : LegacyPackedImage) -> Unit raise ExtractError {
  let total = image.source.source_size()
  if total < @legacy.legacy_footer_size.to_uint64() {
    raise InvalidImage("v1 carrier is shorter than its footer")
  }
  let footer_offset = total - @legacy.legacy_footer_size.to_uint64()
  let footer_again = image.source.read_at(
    footer_offset,
    @legacy.legacy_footer_size,
  )
  if footer_again.length() != @legacy.legacy_footer_size {
    raise InvalidImage("v1 carrier footer read is truncated")
  }
  let footer = @legacy.decode_legacy_footer(footer_again) catch {
    error => raise InvalidImage("v1 carrier footer: \{legacy_format_error_text(error)}")
  }
  @legacy.validate_legacy_footer_geometry(footer, total) catch {
    error =>
      raise InvalidImage("v1 carrier geometry: \{legacy_format_error_text(error)}")
  }
  let loaded = image.metadata.footer
  if footer.payload_offset != loaded.payload_offset ||
    footer.payload_length != loaded.payload_length ||
    footer.manifest_offset != loaded.manifest_offset ||
    footer.manifest_length != loaded.manifest_length ||
    footer.entry_count != loaded.entry_count ||
    footer.payload_sha256 != loaded.payload_sha256 ||
    footer.manifest_sha256 != loaded.manifest_sha256 {
    raise InvalidImage("v1 carrier footer changed since load")
  }
  let adapter = ImageSourceAdapter::new(image.source)
  let byte_source : &@executable.ByteSource = adapter
  match @executable.locate_elf64_runtime(byte_source) {
    Some(logical_eof) =>
      if logical_eof != footer.payload_offset {
        raise InvalidImage("v1 carrier ELF logical EOF no longer matches payload_offset")
      }
    None => raise InvalidImage("v1 carrier ELF64 runtime is no longer structurally valid")
  }
  let manifest_length = footer.manifest_length.to_int()
  let manifest_again = image.source.read_at(
    footer.manifest_offset,
    manifest_length,
  )
  if manifest_again.length() != manifest_length {
    raise InvalidImage("v1 carrier manifest read is truncated")
  }
  if manifest_again != image.manifest_bytes {
    raise InvalidImage("v1 carrier manifest changed since load")
  }
  let _ = @legacy.decode_legacy_metadata(footer_again, manifest_again) catch {
    error =>
      raise InvalidImage("v1 carrier metadata: \{legacy_format_error_text(error)}")
  }
  let hasher = @compression.Sha256::new()
  hash_legacy_payload(image.source, footer, hasher)
  let digest = hasher.finalize() catch {
    _ => raise InvalidImage("v1 payload hash finalization failed")
  }
  if !digest_matches(digest, footer.payload_sha256) {
    raise InvalidImage("v1 carrier payload SHA-256 mismatch")
  }
}

///|
/// Full v1 probe of a source: carrier structure, footer checksum/geometry,
/// manifest hash/schema, and streaming payload SHA-256 must all verify.
pub fn probe_legacy_source(source : &ImageSource) -> LegacyProbeResult {
  match load_legacy_carrier_image(source) {
    LegacyTailBare => LegacyBare
    LegacyTailInvalid(message) => LegacyInvalid(message)
    LegacyTailValid(image) =>
      try {
        verify_legacy_carrier(image)
        LegacyValid
      } catch {
        InvalidImage(message) => LegacyInvalid(message)
        CacheError(message) => LegacyInvalid(message)
        IoError(message) => LegacyInvalid(message)
        BareImage => LegacyInvalid("v1 carrier disappeared during probe")
      }
  }
}

///|
/// Probe a packed file on disk as legacy v1 without extracting.
pub fn probe_legacy_file(path : String) -> LegacyProbeResult {
  let source = FileSource::open(path) catch {
    IoError(message) => return LegacyInvalid("cannot open packed image: \{message}")
    InvalidImage(message) =>
      return LegacyInvalid("cannot open packed image: \{message}")
    CacheError(message) =>
      return LegacyInvalid("cannot open packed image: \{message}")
    BareImage => return LegacyInvalid("cannot open packed image")
  }
  let trait_source : &ImageSource = source
  let result = probe_legacy_source(trait_source)
  trait_source.close()
  source.inner.close()
  result
}

///|
/// Open normalized cache base and ensure private `emoon/packed-v1` managed
/// directories exist, returning the open `packed-v1` descriptor. Unlike the
/// historical v1 C++ repair of wrong modes/symlinks in managed directories,
/// this implementation is deliberately stricter: existing managed
/// directories must already be owned by the current euid with exact mode
/// 0700, and symlinks/non-directories are rejected rather than repaired.
fn open_packed_v1_cache_dir(normalized : String) -> Int raise ExtractError {
  let base_fd = open_cache_base_dir(normalized)
  let mut base_open = true
  defer {
    if base_open {
      @platform.fs_close(base_fd)
    }
  }
  let emoon_fd = ensure_managed_dir(base_fd, "emoon", "cache directory 'emoon'")
  @platform.fs_close(base_fd)
  base_open = false
  let mut emoon_open = true
  defer {
    if emoon_open {
      @platform.fs_close(emoon_fd)
    }
  }
  let packed_fd = ensure_managed_dir(
    emoon_fd,
    "packed-v1",
    "cache directory 'packed-v1'",
  )
  @platform.fs_close(emoon_fd)
  emoon_open = false
  packed_fd
}

///|
/// Absolute legacy v1 cache root for a normalized base and key.
pub fn legacy_cache_root_path(normalized_base : String, key : String) -> String {
  if normalized_base == "/" {
    "/emoon/packed-v1/" + key
  } else {
    normalized_base + "/emoon/packed-v1/" + key
  }
}

///|
priv struct LegacyExpectedFile {
  size : UInt64
  executable : Bool
  sha256 : Bytes
}

///|
priv struct LegacyExpectedTree {
  files : Map[String, LegacyExpectedFile]
  dirs : Map[String, Unit]
}

///|
priv struct LegacyCacheWalkState {
  mut files_seen : Int
  mut dirs_seen : Int
}

///|
fn legacy_concat_raw(a : Bytes, b : Bytes) -> Bytes {
  let out : Array[Byte] = []
  for byte in a {
    out.push(byte)
  }
  for byte in b {
    out.push(byte)
  }
  Bytes::from_array(out)
}

///|
fn build_legacy_expected_tree(
  manifest : @legacy.LegacyManifest,
) -> LegacyExpectedTree raise ExtractError {
  let files : Map[String, LegacyExpectedFile] = Map([])
  let dirs : Map[String, Unit] = Map([])
  for entry in manifest.entries {
    let components = @legacy.split_legacy_path(entry.path) catch {
      error => raise InvalidImage("legacy manifest path defense: \{legacy_format_error_text(error)}")
    }
    let key = @format.digest_to_hex(entry.path)
    if files.contains(key) {
      raise InvalidImage("legacy manifest contains duplicate entry paths")
    }
    files.set(key, {
      size: entry.size,
      executable: entry.executable,
      sha256: entry.plaintext_sha256,
    })
    let mut prefix : Bytes = Bytes::make(0, b'\x00')
    let mut index = 0
    while index + 1 < components.length() {
      prefix = if index == 0 {
        components[index]
      } else {
        legacy_concat_raw(legacy_concat_raw(prefix, b"/"), components[index])
      }
      let prefix_key = @format.digest_to_hex(prefix)
      if files.contains(prefix_key) {
        raise InvalidImage("legacy manifest has a directory/file conflict")
      }
      dirs.set(prefix_key, ())
      index += 1
    }
  }
  { files, dirs, }
}

///|
/// Validate one cached v1 regular file without following symlinks and stream
/// its SHA-256 against the manifest plaintext digest.
fn validate_legacy_cached_file(
  dir_fd : Int,
  raw_name : Bytes,
  label_key : String,
  expected : LegacyExpectedFile,
) -> String? {
  let expected_mode = entry_file_mode(expected.executable)
  let status = @platform.fs_stat_at(dir_fd, raw_name) catch {
    @platform.FsError(_, message) =>
      return Some("cannot stat cached file \{label_key}: \{message}")
  }
  if !stat_is_regular(status) {
    return Some("cached path is not a regular file: \{label_key}")
  }
  if status.uid != @platform.effective_uid() {
    return Some("cached file has the wrong owner: \{label_key}")
  }
  if status.nlink != 1UL {
    return Some("cached file has unexpected hard links: \{label_key}")
  }
  if status.size != expected.size {
    return Some("cached file has the wrong size: \{label_key}")
  }
  if stat_permissions(status) != expected_mode {
    return Some("cached file has the wrong mode: \{label_key}")
  }
  let fd = @platform.fs_open_read_at(dir_fd, raw_name) catch {
    @platform.FsError(_, message) =>
      return Some("cannot open cached file \{label_key}: \{message}")
  }
  defer {
    @platform.fs_close(fd)
  }
  let opened = @platform.fs_stat_fd(fd) catch {
    @platform.FsError(_, message) =>
      return Some("cannot stat opened cached file \{label_key}: \{message}")
  }
  if !stat_is_regular(opened) ||
    opened.uid != @platform.effective_uid() ||
    opened.nlink != 1UL ||
    opened.size != expected.size ||
    stat_permissions(opened) != expected_mode {
    return Some("cached file metadata changed while opening: \{label_key}")
  }
  let hasher = @compression.Sha256::new()
  let buffer = Bytes::make(hash_buffer_size(), b'\x00')
  let mut total = 0UL
  while true {
    let count = @platform.fs_read(fd, buffer, 0, buffer.length()) catch {
      @platform.FsError(_, message) =>
        return Some("cannot read cached file \{label_key}: \{message}")
    }
    if count == 0 {
      break
    }
    hasher.update(buffer[:count]) catch {
      _ => return Some("cached file hash update failed: \{label_key}")
    }
    total = total + count.to_uint64()
    if total > expected.size {
      return Some("cached file grew beyond its declared size: \{label_key}")
    }
  }
  if total != expected.size {
    return Some("cached file is truncated: \{label_key}")
  }
  let digest = hasher.finalize() catch {
    _ => return Some("cached file hash finalization failed: \{label_key}")
  }
  if !digest_matches(digest, expected.sha256) {
    return Some("cached file SHA-256 mismatch: \{label_key}")
  }
  None
}

///|
fn validate_legacy_cached_dir(
  dir_fd : Int,
  prefix_raw : Bytes,
  expected : LegacyExpectedTree,
  state : LegacyCacheWalkState,
) -> String? {
  let names = @platform.fs_list_dir(dir_fd) catch {
    @platform.FsError(_, message) =>
      return Some("cannot list cached directory: \{message}")
  }
  for raw_name in names {
    let relative_raw = if prefix_raw.length() == 0 {
      raw_name
    } else {
      legacy_concat_raw(legacy_concat_raw(prefix_raw, b"/"), raw_name)
    }
    let key = @format.digest_to_hex(relative_raw)
    let status = @platform.fs_stat_at(dir_fd, raw_name) catch {
      @platform.FsError(_, message) =>
        return Some("cannot stat cached entry \{key}: \{message}")
    }
    if stat_is_directory(status) {
      if !expected.dirs.contains(key) {
        return Some("unexpected cached directory: \{key}")
      }
      if status.uid != @platform.effective_uid() ||
        stat_permissions(status) != private_dir_mode {
        return Some("cached directory metadata mismatch: \{key}")
      }
      let child = @platform.fs_open_dir_at(dir_fd, raw_name) catch {
        @platform.FsError(_, message) =>
          return Some("cannot open cached directory \{key}: \{message}")
      }
      let opened = @platform.fs_stat_fd(child) catch {
        @platform.FsError(_, message) => {
          @platform.fs_close(child)
          return Some("cannot stat opened cached directory \{key}: \{message}")
        }
      }
      if !stat_is_directory(opened) ||
        opened.uid != @platform.effective_uid() ||
        stat_permissions(opened) != private_dir_mode {
        @platform.fs_close(child)
        return Some("cached directory metadata changed while opening: \{key}")
      }
      state.dirs_seen += 1
      let inner = validate_legacy_cached_dir(child, relative_raw, expected, state)
      @platform.fs_close(child)
      match inner {
        Some(reason) => return Some(reason)
        None => ()
      }
    } else if stat_is_regular(status) {
      match expected.files.get(key) {
        None => return Some("unexpected cached file: \{key}")
        Some(file) => {
          match validate_legacy_cached_file(dir_fd, raw_name, key, file) {
            Some(reason) => return Some(reason)
            None => state.files_seen += 1
          }
        }
      }
    } else {
      return Some("cached tree contains a symlink or special file: \{key}")
    }
  }
  None
}

///|
fn validate_legacy_cache_root(
  root_fd : Int,
  image : LegacyPackedImage,
) -> String? {
  let root_status = @platform.fs_stat_fd(root_fd) catch {
    @platform.FsError(_, message) =>
      return Some("cannot stat cached root: \{message}")
  }
  if !stat_is_directory(root_status) {
    return Some("cached root is not a directory")
  }
  if root_status.uid != @platform.effective_uid() {
    return Some("cached root is not owned by the current user")
  }
  if stat_permissions(root_status) != private_dir_mode {
    return Some("cached root does not have exact mode 0700")
  }
  let expected = build_legacy_expected_tree(image.metadata.manifest) catch {
    InvalidImage(message) => return Some("legacy manifest defense: \{message}")
    CacheError(message) => return Some("legacy manifest defense: \{message}")
    IoError(message) => return Some("legacy manifest defense: \{message}")
    BareImage => return Some("legacy manifest defense failure")
  }
  let state : LegacyCacheWalkState = { files_seen: 0, dirs_seen: 0 }
  match validate_legacy_cached_dir(
    root_fd,
    Bytes::make(0, b'\x00'),
    expected,
    state,
  ) {
    Some(reason) => return Some(reason)
    None => ()
  }
  if state.files_seen != expected.files.length() {
    return Some("cached tree is missing files")
  }
  if state.dirs_seen != expected.dirs.length() {
    return Some("cached tree is missing directories")
  }
  None
}

///|
/// Extract one v1 entry into staging: exclusive regular-file creation,
/// streaming zstd frame decode of the exact recorded extent into the file,
/// plaintext size and SHA-256 verification by bounded read-back, exact mode
/// fchmod, fsync, and close.
fn extract_legacy_entry(
  image : LegacyPackedImage,
  staging_fd : Int,
  source_fd : Int,
  entry : @legacy.LegacyEntry,
) -> Unit raise ExtractError {
  let footer = image.metadata.footer
  let components = @legacy.split_legacy_path(entry.path) catch {
    error => raise InvalidImage("legacy manifest path defense: \{legacy_format_error_text(error)}")
  }
  if components.length() == 0 {
    raise InvalidImage("empty legacy manifest path")
  }
  let label = @format.digest_to_hex(entry.path)
  let leaf_name = components[components.length() - 1]
  let leaf_mode = entry_file_mode(entry.executable)
  let opened : Array[Int] = []
  let mut file_fd = -1
  defer {
    if file_fd >= 0 {
      @platform.fs_close(file_fd)
    }
    for fd in opened {
      @platform.fs_close(fd)
    }
  }
  let mut current = staging_fd
  let mut parent_index = 0
  while parent_index + 1 < components.length() {
    let next = open_or_create_staging_dir(
      current,
      components[parent_index],
      label,
    )
    opened.push(next)
    current = next
    parent_index += 1
  }
  file_fd = @platform.fs_open_create_at(
    current,
    leaf_name,
    leaf_mode.reinterpret_as_int(),
  ) catch {
    @platform.FsError(_, message) =>
      raise CacheError("cannot create extracted file '\{label}': \{message}")
  }
  let initial = @platform.fs_stat_fd(file_fd) catch {
    @platform.FsError(_, message) =>
      raise CacheError("cannot stat created file '\{label}': \{message}")
  }
  if !stat_is_regular(initial) ||
    initial.uid != @platform.effective_uid() ||
    initial.nlink != 1UL {
    raise CacheError("created file has unsafe metadata: \{label}")
  }
  if source_fd < 0 {
    raise CacheError("legacy packed image has no streaming source descriptor")
  }
  if entry.compressed_offset > footer.payload_length ||
    entry.compressed_length > footer.payload_length - entry.compressed_offset {
    raise InvalidImage("legacy compressed extent exceeds payload: \{label}")
  }
  let absolute_offset = footer.payload_offset + entry.compressed_offset
  @zstd.decode_fd_exact(
    source_fd,
    absolute_offset,
    entry.compressed_length,
    file_fd,
    entry.size,
  ) catch {
    error =>
      raise InvalidImage(
        "legacy entry zstd decode failed for '\{label}': \{legacy_zstd_error_text(error)}",
      )
  }
  let decoded_stat = @platform.fs_stat_fd(file_fd) catch {
    @platform.FsError(_, message) =>
      raise CacheError("cannot stat decoded file '\{label}': \{message}")
  }
  if !stat_is_regular(decoded_stat) ||
    decoded_stat.size != entry.size ||
    decoded_stat.uid != @platform.effective_uid() ||
    decoded_stat.nlink != 1UL {
    raise InvalidImage("decoded legacy entry size mismatch: \{label}")
  }
  // Verify plaintext size and SHA-256 by reading back the exact file bytes
  // written by the streaming decoder with bounded memory.
  let read_fd = @platform.fs_open_read_at(current, leaf_name) catch {
    @platform.FsError(_, message) =>
      raise CacheError("cannot open extracted file for verification '\{label}': \{message}")
  }
  let mut read_open = true
  defer {
    if read_open {
      @platform.fs_close(read_fd)
    }
  }
  let opened_stat = @platform.fs_stat_fd(read_fd) catch {
    @platform.FsError(_, message) =>
      raise CacheError("cannot stat extracted file '\{label}': \{message}")
  }
  if !stat_is_regular(opened_stat) ||
    opened_stat.uid != @platform.effective_uid() ||
    opened_stat.nlink != 1UL ||
    opened_stat.size != entry.size {
    raise InvalidImage("extracted legacy file metadata mismatch: \{label}")
  }
  let hasher = @compression.Sha256::new()
  let buffer = Bytes::make(hash_buffer_size(), b'\x00')
  let mut total = 0UL
  while true {
    let count = @platform.fs_read(read_fd, buffer, 0, buffer.length()) catch {
      @platform.FsError(_, message) =>
        raise CacheError("cannot read extracted file '\{label}': \{message}")
    }
    if count == 0 {
      break
    }
    hasher.update(buffer[:count]) catch {
      _ => raise InvalidImage("legacy entry hash update failed: \{label}")
    }
    total = total + count.to_uint64()
    if total > entry.size {
      raise InvalidImage("extracted legacy file exceeds its declared size: \{label}")
    }
  }
  @platform.fs_close(read_fd)
  read_open = false
  if total != entry.size {
    raise InvalidImage("extracted legacy file is truncated: \{label}")
  }
  let digest = hasher.finalize() catch {
    _ => raise InvalidImage("legacy entry hash finalization failed: \{label}")
  }
  if !digest_matches(digest, entry.plaintext_sha256) {
    raise InvalidImage("legacy entry plaintext SHA-256 mismatch: \{label}")
  }
  @platform.fs_fchmod(file_fd, leaf_mode.reinterpret_as_int()) catch {
    @platform.FsError(_, message) =>
      raise CacheError("cannot set permissions on extracted file '\{label}': \{message}")
  }
  let final_status = @platform.fs_stat_fd(file_fd) catch {
    @platform.FsError(_, message) =>
      raise CacheError("cannot stat extracted file '\{label}': \{message}")
  }
  if !stat_is_regular(final_status) ||
    final_status.uid != @platform.effective_uid() ||
    final_status.nlink != 1UL ||
    stat_permissions(final_status) != leaf_mode ||
    final_status.size != entry.size {
    raise CacheError("extracted file metadata mismatch: \{label}")
  }
  @platform.fs_fsync(file_fd) catch {
    @platform.FsError(_, message) =>
      raise CacheError("cannot fsync extracted file '\{label}': \{message}")
  }
  let closing_fd = file_fd
  file_fd = -1
  @platform.fs_close_checked(closing_fd) catch {
    @platform.FsError(_, message) =>
      raise CacheError("cannot close extracted file '\{label}': \{message}")
  }
}

///|
fn extract_legacy_all(
  image : LegacyPackedImage,
  staging_fd : Int,
  source_fd : Int,
) -> Unit raise ExtractError {
  verify_legacy_carrier(image)
  for entry in image.metadata.manifest.entries {
    extract_legacy_entry(image, staging_fd, source_fd, entry)
  }
  fsync_staging_tree(staging_fd, 0)
}

///|
fn publish_legacy_staging(
  packed_fd : Int,
  staging : Staging,
  final_name : Bytes,
  image : LegacyPackedImage,
  root_path : String,
) -> String raise ExtractError {
  let staging_name = @utf8.encode(staging.name)
  let mut rename_failure : String? = None
  @platform.fs_rename_at(packed_fd, staging_name, packed_fd, final_name) catch {
    @platform.FsError(_, message) => {
      rename_failure = Some(message)
    }
  }
  match rename_failure {
    None => {
      staging.active = false
      @platform.fs_fsync(packed_fd) catch {
        @platform.FsError(_, message) =>
          raise CacheError(
            "cannot fsync cache directory after publishing: \{message}",
          )
      }
      return root_path
    }
    Some(message) => {
      let raced_fd = @platform.fs_open_dir_at(packed_fd, final_name) catch {
        @platform.FsError(code, _) => {
          if code == @platform.errno_noent() {
            -1
          } else {
            -2
          }
        }
      }
      if raced_fd >= 0 {
        let reason = validate_legacy_cache_root(raced_fd, image)
        @platform.fs_close(raced_fd)
        match reason {
          Some(cause) =>
            raise CacheError(
              "cannot publish extracted cache (\{message}); raced final cache is invalid: \{cause}",
            )
          None => {
            verify_legacy_carrier(image) catch {
              InvalidImage(cause) => raise InvalidImage(cause)
              CacheError(cause) => raise CacheError(cause)
              IoError(cause) => raise IoError(cause)
              BareImage => raise InvalidImage("v1 carrier disappeared during publish")
            }
            return root_path
          }
        }
      } else if raced_fd == -2 {
        raise CacheError(
          "cannot publish extracted cache (\{message}); raced final cache is not a safe directory",
        )
      } else {
        raise CacheError("cannot publish extracted cache: \{message}")
      }
    }
  }
}

///|
/// Extract a loaded legacy v1 image into the `emoon/packed-v1/<key>` cache.
/// A valid warm cache is returned only after re-verifying the full carrier
/// payload hash; invalid cache entries are removed under the per-key lock and
/// rebuilt atomically. This function requires a `FileSource` (the production
/// path via `extract_legacy_file`) so stored extents can be streamed directly
/// from the already-open regular file descriptor.
fn extract_legacy_image_with_fd(
  image : LegacyPackedImage,
  cache_base : String,
  source_fd : Int,
) -> String raise ExtractError {
  let normalized = normalize_cache_base(cache_base)
  let key = image.cache_key()
  if !is_cache_key(key) {
    raise InvalidImage("legacy manifest hash did not produce a valid cache key")
  }
  let packed_fd = open_packed_v1_cache_dir(normalized)
  defer {
    @platform.fs_close(packed_fd)
  }
  let lock_fd = acquire_key_lock(packed_fd, key)
  defer {
    @platform.fs_close(lock_fd)
  }
  let final_name = @utf8.encode(key)
  let root_path = legacy_cache_root_path(normalized, key)
  let mut invalid_final = false
  let existing_fd = @platform.fs_open_dir_at(packed_fd, final_name) catch {
    @platform.FsError(code, _) => {
      if code == @platform.errno_noent() {
        -1
      } else {
        -2
      }
    }
  }
  if existing_fd >= 0 {
    let reason = validate_legacy_cache_root(existing_fd, image)
    @platform.fs_close(existing_fd)
    match reason {
      None => {
        verify_legacy_carrier(image) catch {
          InvalidImage(message) => raise InvalidImage(message)
          CacheError(message) => raise CacheError(message)
          IoError(message) => raise IoError(message)
          BareImage => raise InvalidImage("v1 carrier disappeared")
        }
        return root_path
      }
      Some(_) => {
        invalid_final = true
      }
    }
  } else if existing_fd == -2 {
    invalid_final = true
  }
  if invalid_final {
    @platform.fs_remove_tree_at(packed_fd, final_name) catch {
      @platform.FsError(_, message) =>
        raise CacheError("cannot remove invalid cache entry: \{message}")
    }
    @platform.fs_fsync(packed_fd) catch {
      @platform.FsError(_, message) =>
        raise CacheError(
          "cannot fsync cache directory after removing invalid entry: \{message}",
        )
    }
  }
  cleanup_stale_staging(packed_fd, key)
  let staging = create_staging(packed_fd, key)
  defer {
    staging.cleanup()
  }
  extract_legacy_all(image, staging.dir_fd, source_fd)
  publish_legacy_staging(packed_fd, staging, final_name, image, root_path)
}

///|
/// Extract a legacy v1 packed file into the cache under `cache_base`.
/// Raises `BareImage` for a bare carrier, `InvalidImage` for damaged v1
/// metadata/payload, `CacheError`/`IoError` for cache/filesystem failures.
pub fn extract_legacy_file(
  packed_path : String,
  cache_base : String,
) -> String raise ExtractError {
  let source = FileSource::open(packed_path) catch {
    IoError(message) => raise IoError(message)
    InvalidImage(message) => raise IoError(message)
    CacheError(message) => raise IoError(message)
    BareImage => raise IoError("cannot open packed image")
  }
  let trait_source : &ImageSource = source
  defer {
    trait_source.close()
    source.inner.close()
  }
  match load_legacy_carrier_image(trait_source) {
    LegacyTailBare => raise BareImage
    LegacyTailInvalid(message) => raise InvalidImage(message)
    LegacyTailValid(image) => {
      let source_fd = source.legacy_fd()
      extract_legacy_image_with_fd(image, cache_base, source_fd)
    }
  }
}

///|
/// Extract a legacy v1 packed file using the cache base resolved from
/// `XDG_CACHE_HOME` or `HOME`.
pub fn extract_legacy_file_from_env(packed_path : String) -> String raise ExtractError {
  let base = resolve_cache_base_from_env()
  extract_legacy_file(packed_path, base)
}
