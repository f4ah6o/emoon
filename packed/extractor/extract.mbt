///|
priv struct Staging {
  parent_fd : Int
  name : String
  dir_fd : Int
  mut dir_open : Bool
  mut active : Bool
}

///|
/// Close the staging descriptor and, unless publication already consumed the
/// staging name, recursively remove the staging directory without following
/// symlinks. Idempotent.
fn Staging::cleanup(self : Staging) -> Unit {
  if self.dir_open {
    @platform.fs_close(self.dir_fd)
    self.dir_open = false
  }
  if self.active {
    let name = @utf8.encode(self.name)
    let mut failed = false
    @platform.fs_remove_tree_at(self.parent_fd, name) catch {
      @platform.FsError(_, _) => {
        failed = true
      }
    }
    if !failed {
      self.active = false
    }
  }
}

///|
/// Under the held per-key lock, remove only stale names matching the exact
/// `.tmp-<key>-<pid>-<random128>` grammar for this key. Unrelated names are
/// never inspected beyond listing. Any failure aborts the extraction attempt.
fn cleanup_stale_staging(
  packed_fd : Int,
  key : String,
) -> Unit raise ExtractError {
  let names = @platform.fs_list_dir(packed_fd) catch {
    @platform.FsError(_, message) =>
      raise CacheError(
        "cannot list cache directory for stale staging cleanup: \{message}",
      )
  }
  let mut removed = false
  for raw_name in names {
    let name = @utf8.decode(raw_name, ignore_bom=false) catch { _ => "" }
    if name.length() == 0 {
      continue
    }
    if is_staging_name_for_key(name, key) {
      @platform.fs_remove_tree_at(packed_fd, raw_name) catch {
        @platform.FsError(_, message) =>
          raise CacheError("cannot remove stale staging directory: \{message}")
      }
      removed = true
    }
  }
  if removed {
    @platform.fs_fsync(packed_fd) catch {
      @platform.FsError(_, message) =>
        raise CacheError(
          "cannot fsync cache directory after stale staging cleanup: \{message}",
        )
    }
  }
}

///|
/// Open `<key>.lock` with O_CREAT|O_RDWR|O_NOFOLLOW|O_CLOEXEC mode 0600, then
/// before flock verify via fstat that it is a regular file owned by the
/// current euid with nlink=1 and apply fchmod 0600. Symlinks, non-regular
/// files, wrong owners, and hard-linked locks are rejected, never unlinked.
fn acquire_key_lock(packed_fd : Int, key : String) -> Int raise ExtractError {
  let lock_name = @utf8.encode(key + ".lock")
  let fd = @platform.fs_open_lock_at(packed_fd, lock_name) catch {
    @platform.FsError(_, message) =>
      raise CacheError("cannot open cache lock: \{message}")
  }
  let status = @platform.fs_stat_fd(fd) catch {
    @platform.FsError(_, message) => {
      @platform.fs_close(fd)
      raise CacheError("cannot inspect cache lock: \{message}")
    }
  }
  if !stat_is_regular(status) ||
    status.uid != @platform.effective_uid() ||
    status.nlink != 1UL {
    @platform.fs_close(fd)
    raise CacheError(
      "cache lock must be a regular file owned by the current user with nlink=1",
    )
  }
  @platform.fs_fchmod(fd, public_file_mode.reinterpret_as_int())
  catch {
    @platform.FsError(_, message) => {
      @platform.fs_close(fd)
      raise CacheError("cannot set cache lock permissions: \{message}")
    }
  }
  let after = @platform.fs_stat_fd(fd) catch {
    @platform.FsError(_, message) => {
      @platform.fs_close(fd)
      raise CacheError("cannot re-inspect cache lock: \{message}")
    }
  }
  if !stat_is_regular(after) ||
    after.uid != @platform.effective_uid() ||
    after.nlink != 1UL ||
    stat_permissions(after) != public_file_mode {
    @platform.fs_close(fd)
    raise CacheError("cache lock metadata is unsafe after fchmod")
  }
  @platform.fs_flock_exclusive(fd) catch {
    @platform.FsError(_, message) => {
      @platform.fs_close(fd)
      raise CacheError("cannot acquire cache lock: \{message}")
    }
  }
  fd
}

///|
/// Create a unique staging sibling `.tmp-<key>-<pid>-<random128>` with
/// mkdirat mode 0700 using cryptographically secure random bits; retry on
/// EEXIST. Newly created staging is fchmod-exact 0700, verified, and its
/// parent fsynced before use.
fn create_staging(packed_fd : Int, key : String) -> Staging raise ExtractError {
  let pid = @platform.host_getpid()
  let mut attempt = 0
  while attempt < 128 {
    let random = @platform.secure_random(16) catch {
      @platform.FsError(_, message) =>
        raise CacheError("secure random source unavailable: \{message}")
    }
    if random.length() != 16 {
      raise CacheError("secure random source returned the wrong length")
    }
    let name = make_staging_name(key, pid, random)
    let name_bytes = @utf8.encode(name)
    let mut exists = false
    let mut mkdir_failure : String? = None
    @platform.fs_mkdir_at(packed_fd, name_bytes, private_dir_mode.reinterpret_as_int())
    catch {
      @platform.FsError(code, message) => {
        if code == @platform.errno_exist() {
          exists = true
        } else {
          mkdir_failure = Some(message)
        }
      }
    }
    match mkdir_failure {
      Some(message) =>
        raise CacheError("cannot create staging directory: \{message}")
      None => ()
    }
    if exists {
      attempt += 1
      continue
    }
    let fd = @platform.fs_open_dir_at(packed_fd, name_bytes) catch {
      @platform.FsError(_, message) => {
        @platform.fs_remove_tree_at(packed_fd, name_bytes) catch {
          @platform.FsError(_, _) => ()
        }
        raise CacheError("cannot open newly created staging directory: \{message}")
      }
    }
    let mut setup_failure : String? = None
    @platform.fs_fchmod(fd, private_dir_mode.reinterpret_as_int()) catch {
      @platform.FsError(_, message) => {
        setup_failure = Some("cannot set staging directory permissions: \{message}")
      }
    }
    match setup_failure {
      None => {
        verify_private_dir_fd(fd, "staging directory") catch {
          error => {
            setup_failure = Some(error.message())
          }
        }
      }
      Some(_) => ()
    }
    match setup_failure {
      None => {
        @platform.fs_fsync(packed_fd) catch {
          @platform.FsError(_, message) => {
            setup_failure = Some("cannot fsync staging parent directory: \{message}")
          }
        }
      }
      Some(_) => ()
    }
    match setup_failure {
      Some(message) => {
        @platform.fs_close(fd)
        @platform.fs_remove_tree_at(packed_fd, name_bytes) catch {
          @platform.FsError(_, _) => ()
        }
        raise CacheError(message)
      }
      None => ()
    }
    return {
      parent_fd: packed_fd,
      name,
      dir_fd: fd,
      dir_open: true,
      active: true,
    }
  }
  raise CacheError("could not allocate a unique staging directory name")
}

///|
/// Open an existing staging parent component or create it with mkdirat 0700.
/// Existing components must already be owned by the current euid with exact
/// mode 0700; wrong types, modes, owners, or non-directory replacements are
/// rejected rather than repaired.
fn open_or_create_staging_dir(
  parent_fd : Int,
  name : Bytes,
  entry_path : String,
) -> Int raise ExtractError {
  let opened = @platform.fs_open_dir_at(parent_fd, name) catch {
    @platform.FsError(code, message) => {
      if code == @platform.errno_noent() {
        -1
      } else {
        raise CacheError(
          "cannot open staging parent for '\{entry_path}': \{message}",
        )
      }
    }
  }
  if opened >= 0 {
    errdefer {
      @platform.fs_close(opened)
    }
    verify_private_dir_fd(opened, "staging parent directory")
    return opened
  }
  let mut already_existed = false
  let mut mkdir_failure : String? = None
  @platform.fs_mkdir_at(parent_fd, name, private_dir_mode.reinterpret_as_int())
  catch {
    @platform.FsError(code, message) => {
      if code == @platform.errno_exist() {
        already_existed = true
      } else {
        mkdir_failure = Some(message)
      }
    }
  }
  match mkdir_failure {
    Some(message) =>
      raise CacheError(
        "cannot create staging directory for '\{entry_path}': \{message}",
      )
    None => ()
  }
  let created = !already_existed
  let fd = @platform.fs_open_dir_retry_at(parent_fd, name) catch {
    @platform.FsError(_, message) =>
      raise CacheError(
        "cannot open staging directory for '\{entry_path}': \{message}",
      )
  }
  let mut failure : String? = None
  if created {
    @platform.fs_fchmod(fd, private_dir_mode.reinterpret_as_int()) catch {
      @platform.FsError(_, message) => {
        failure = Some("cannot set staging directory permissions: \{message}")
      }
    }
  }
  match failure {
    None => {
      verify_private_dir_fd(fd, "staging directory") catch {
        error => {
          failure = Some(error.message())
        }
      }
    }
    Some(_) => ()
  }
  match failure {
    Some(message) => {
      @platform.fs_close(fd)
      raise CacheError(message)
    }
    None => ()
  }
  fd
}

///|
priv struct ExtractCursor {
  mut next_offset : UInt64
  mut next_chunk : UInt64
}

///|
/// Extract one manifest entry into the staging tree: create implied
/// directories safely, exclusively create the regular file, verify every
/// chunk's stored hash before bounded decoding and plaintext hash after,
/// append each chunk to the file, then fchmod exact mode, fsync, and close.
fn extract_entry(
  image : PackedImage,
  staging_fd : Int,
  entry : @format.Entry,
  payload_hasher : @compression.Sha256,
  cursor : ExtractCursor,
) -> Unit raise ExtractError {
  let footer = image.footer()
  let manifest = image.manifest()
  let components = split_path_bytes(entry.path)
  if components.length() == 0 {
    raise InvalidImage("empty manifest path")
  }
  let leaf_name = components[components.length() - 1]
  let leaf_mode = entry_file_mode(entry.executable)
  let chunk_total = manifest.chunks.length().to_uint64()
  if entry.plaintext_size == 0UL {
    if entry.first_chunk != 0UL ||
      entry.chunk_count != 0UL ||
      !digest_matches(entry.plaintext_sha256, @format.sha256_empty) {
      raise InvalidImage("invalid empty-file metadata: \{entry.path}")
    }
  } else {
    if entry.chunk_count == 0UL {
      raise InvalidImage("nonempty entry has no chunks: \{entry.path}")
    }
    if entry.first_chunk != cursor.next_chunk {
      raise InvalidImage("entry chunk range is not contiguous: \{entry.path}")
    }
    if entry.first_chunk > chunk_total ||
      entry.chunk_count > chunk_total - entry.first_chunk {
      raise InvalidImage("entry chunk range is out of bounds: \{entry.path}")
    }
  }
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
      entry.path,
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
      raise CacheError(
        "cannot create extracted file '\{entry.path}': \{message}",
      )
  }
  let initial = @platform.fs_stat_fd(file_fd) catch {
    @platform.FsError(_, message) =>
      raise CacheError("cannot stat created file '\{entry.path}': \{message}")
  }
  if !stat_is_regular(initial) ||
    initial.uid != @platform.effective_uid() ||
    initial.nlink != 1UL {
    raise CacheError("created file has unsafe metadata: \{entry.path}")
  }
  if entry.plaintext_size != 0UL {
    let entry_hasher = @compression.Sha256::new()
    let mut entry_written : UInt64 = 0UL
    let mut offset_in_entry : UInt64 = 0UL
    while offset_in_entry < entry.chunk_count {
      let chunk_index = entry.first_chunk + offset_in_entry
      if chunk_index >= chunk_total {
        raise InvalidImage("chunk index is out of bounds: \{entry.path}")
      }
      let chunk = manifest.chunks[chunk_index.to_int()]
      if chunk.stored_offset != cursor.next_offset {
        raise InvalidImage("chunk stored offsets are not contiguous")
      }
      if chunk.stored_offset > footer.payload_size ||
        chunk.stored_length > footer.payload_size - chunk.stored_offset {
        raise InvalidImage("chunk stored range exceeds payload")
      }
      if chunk.stored_length == 0UL || chunk.stored_length > 8388608UL {
        raise InvalidImage("chunk stored length is out of range")
      }
      if chunk.plaintext_length == 0U || chunk.plaintext_length > 4194304U {
        raise InvalidImage("chunk plaintext length is out of range")
      }
      if chunk.plaintext_sha256.length() != 32 ||
        chunk.stored_sha256.length() != 32 {
        raise InvalidImage("chunk digest length is invalid")
      }
      let stored_length = chunk.stored_length.to_int()
      let stored_position = image.image_start +
        footer.payload_offset +
        chunk.stored_offset
      let stored = image.source.read_at(stored_position, stored_length)
      catch {
        InvalidImage(message) =>
          raise InvalidImage("cannot read stored chunk: \{message}")
        IoError(message) =>
          raise InvalidImage("cannot read stored chunk: \{message}")
        CacheError(message) =>
          raise InvalidImage("cannot read stored chunk: \{message}")
        BareImage => raise InvalidImage("cannot read stored chunk")
      }
      if stored.length() != stored_length {
        raise InvalidImage("stored chunk read returned the wrong length")
      }
      payload_hasher.update(stored) catch {
        _ => raise InvalidImage("payload hash update failed")
      }
      // decode_chunk_verified validates declared chunk metadata and
      // stored_length/stored_sha256 before any decoding, decodes with the
      // bounded output limit, and verifies plaintext length/hash before
      // returning plaintext.
      let plain = @compression.decode_chunk_verified(
        chunk,
        stored,
        max_output_bytes=4194304,
      ) catch {
        error =>
          raise InvalidImage(
            "chunk decode failed: \{compression_error_text(error)}",
          )
      }
      if plain.length().to_uint64() != chunk.plaintext_length.to_uint64() {
        raise InvalidImage("decoded chunk length mismatch")
      }
      @format.verify_chunk_plaintext(chunk, plain) catch {
        error =>
          raise InvalidImage(
            "chunk plaintext verification failed: \{format_error_text(error)}",
          )
      }
      entry_hasher.update(plain) catch {
        _ => raise InvalidImage("entry hash update failed")
      }
      let plain_length = plain.length()
      entry_written = entry_written + plain_length.to_uint64()
      if entry_written > entry.plaintext_size {
        raise InvalidImage("entry plaintext exceeds its declared size")
      }
      @platform.fs_write(file_fd, plain, 0, plain_length) catch {
        @platform.FsError(_, message) =>
          raise CacheError(
            "cannot write extracted file '\{entry.path}': \{message}",
          )
      }
      cursor.next_offset = cursor.next_offset + chunk.stored_length
      cursor.next_chunk = cursor.next_chunk + 1UL
      offset_in_entry = offset_in_entry + 1UL
    }
    if entry_written != entry.plaintext_size {
      raise InvalidImage("entry plaintext size mismatch: \{entry.path}")
    }
    let entry_digest = entry_hasher.finalize() catch {
      _ => raise InvalidImage("entry hash finalization failed")
    }
    if !digest_matches(entry_digest, entry.plaintext_sha256) {
      raise InvalidImage("entry plaintext SHA-256 mismatch: \{entry.path}")
    }
  }
  @platform.fs_fchmod(file_fd, leaf_mode.reinterpret_as_int()) catch {
    @platform.FsError(_, message) =>
      raise CacheError(
        "cannot set permissions on extracted file '\{entry.path}': \{message}",
      )
  }
  let final_status = @platform.fs_stat_fd(file_fd) catch {
    @platform.FsError(_, message) =>
      raise CacheError("cannot stat extracted file '\{entry.path}': \{message}")
  }
  if !stat_is_regular(final_status) ||
    final_status.uid != @platform.effective_uid() ||
    final_status.nlink != 1UL ||
    stat_permissions(final_status) != leaf_mode ||
    final_status.size != entry.plaintext_size {
    raise CacheError("extracted file metadata mismatch: \{entry.path}")
  }
  @platform.fs_fsync(file_fd) catch {
    @platform.FsError(_, message) =>
      raise CacheError("cannot fsync extracted file '\{entry.path}': \{message}")
  }
  let closing_fd = file_fd
  file_fd = -1
  @platform.fs_close_checked(closing_fd) catch {
    @platform.FsError(_, message) =>
      raise CacheError("cannot close extracted file '\{entry.path}': \{message}")
  }
}

///|
/// Extract every manifest entry into the staging directory, stream the global
/// payload hash over stored bytes in chunk order, verify every entry's
/// plaintext hash, confirm footer/manifest coverage, and fsync all staging
/// directories child-first. Nothing is published here.
fn extract_all(image : PackedImage, staging_fd : Int) -> Unit raise ExtractError {
  let manifest = image.manifest()
  let footer = image.footer()
  let payload_hasher = @compression.Sha256::new()
  let cursor : ExtractCursor = { next_offset: 0UL, next_chunk: 0UL }
  for entry in manifest.entries {
    extract_entry(image, staging_fd, entry, payload_hasher, cursor)
  }
  if cursor.next_chunk != manifest.chunks.length().to_uint64() ||
    cursor.next_chunk != footer.chunk_count {
    raise InvalidImage("not all manifest chunks were consumed")
  }
  if cursor.next_offset != footer.payload_size {
    raise InvalidImage("stored payload coverage does not match footer")
  }
  let payload_digest = payload_hasher.finalize() catch {
    _ => raise InvalidImage("payload hash finalization failed")
  }
  if !digest_matches(payload_digest, footer.payload_sha256) {
    raise InvalidImage("payload SHA-256 mismatch")
  }
  fsync_staging_tree(staging_fd, 0)
}

///|
/// Publish the fully written, verified, and fsynced staging directory with
/// renameat(staging -> final key) in the same parent, then fsync the parent.
/// If rename fails and a raced final directory exists, adopt it only after
/// full tree and carrier validation; otherwise fail and let the staging guard
/// remove staging. Staging ownership is tracked precisely by `active`.
fn publish_staging(
  packed_fd : Int,
  staging : Staging,
  final_name : Bytes,
  image : PackedImage,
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
        let reason = validate_cache_root(raced_fd, image)
        @platform.fs_close(raced_fd)
        match reason {
          Some(cause) =>
            raise CacheError(
              "cannot publish extracted cache (\{message}); raced final cache is invalid: \{cause}",
            )
          None => {
            verify_carrier(image) catch {
              InvalidImage(cause) => raise InvalidImage(cause)
              CacheError(cause) => raise CacheError(cause)
              IoError(cause) => raise IoError(cause)
              BareImage => raise InvalidImage("carrier disappeared during publish")
            }
            // Adopt the raced fully validated final. Our staging is no longer
            // needed and remains active so the deferred cleanup removes it.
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
/// Open the normalized cache base and ensure the private `emoon/packed-v2`
/// managed directories exist, returning the open `packed-v2` descriptor.
/// Intermediate descriptors are closed on both success and error paths.
fn open_packed_cache_dir(normalized : String) -> Int raise ExtractError {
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
    "packed-v2",
    "cache directory 'packed-v2'",
  )
  @platform.fs_close(emoon_fd)
  emoon_open = false
  packed_fd
}

///|
/// Extract a loaded v2 image into the cache below `cache_base` and return the
/// absolute cache root path. A valid warm cache is returned without
/// re-extracting after verifying the full tree and carrier integrity. Invalid
/// cache entries are removed under the per-key lock and rebuilt. Cold
/// extraction publishes atomically only after all hashes verify.
pub fn extract_image(image : PackedImage, cache_base : String) -> String raise ExtractError {
  let normalized = normalize_cache_base(cache_base)
  let key = image.cache_key()
  if !is_cache_key(key) {
    raise InvalidImage("manifest hash did not produce a valid cache key")
  }
  let packed_fd = open_packed_cache_dir(normalized)
  defer {
    @platform.fs_close(packed_fd)
  }
  let lock_fd = acquire_key_lock(packed_fd, key)
  defer {
    @platform.fs_close(lock_fd)
  }
  let final_name = @utf8.encode(key)
  let root_path = cache_root_path(normalized, key)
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
    let reason = validate_cache_root(existing_fd, image)
    @platform.fs_close(existing_fd)
    match reason {
      None => {
        // Warm hit: never re-extract, but re-verify the carrier so damaged
        // packed data is never masked by apparently valid cache contents.
        verify_carrier(image) catch {
          InvalidImage(message) => raise InvalidImage(message)
          CacheError(message) => raise CacheError(message)
          IoError(message) => raise IoError(message)
          BareImage => raise InvalidImage("carrier disappeared")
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
  extract_all(image, staging.dir_fd)
  publish_staging(packed_fd, staging, final_name, image, root_path)
}

///|
/// Extract the packed file at `packed_path` into the cache below the absolute
/// `cache_base`, returning the absolute extraction root path. Raises
/// `BareImage` for a bare carrier, `InvalidImage` for damaged v2 images, and
/// `CacheError`/`IoError` for other failures. A damaged packed image never
/// degrades to bare and never publishes a partial final directory.
pub fn extract_file(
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
  match load_carrier_image(trait_source) {
    TailBare => raise BareImage
    TailInvalid(message) => raise InvalidImage(message)
    TailValid(image) => extract_image(image, cache_base)
  }
}

///|
/// Extract using the cache base resolved from `XDG_CACHE_HOME` / `HOME`.
pub fn extract_file_from_env(packed_path : String) -> String raise ExtractError {
  let base = resolve_cache_base_from_env()
  extract_file(packed_path, base)
}
