///|
/// Expected exact cache tree derived from the verified manifest: every
/// regular file plus every implied parent directory.
priv struct ExpectedTree {
  files : Map[String, @format.Entry]
  dirs : Map[String, Unit]
}

///|
priv struct CacheWalkState {
  mut files_seen : Int
  mut dirs_seen : Int
}

///|
fn build_expected_tree(
  manifest : @format.Manifest,
) -> ExpectedTree raise ExtractError {
  let files : Map[String, @format.Entry] = Map([])
  let dirs : Map[String, Unit] = Map([])
  for entry in manifest.entries {
    let components = split_path_bytes(entry.path)
    if files.contains(entry.path) {
      raise InvalidImage("manifest contains duplicate entry paths")
    }
    files.set(entry.path, entry)
    let mut prefix = ""
    let mut index = 0
    while index + 1 < components.length() {
      let part = @utf8.decode(components[index], ignore_bom=false) catch {
        _ => raise InvalidImage("manifest path is not valid UTF-8")
      }
      if index == 0 {
        prefix = part
      } else {
        prefix = prefix + "/" + part
      }
      if files.contains(prefix) {
        raise InvalidImage("manifest has a directory/file conflict")
      }
      dirs.set(prefix, ())
      index += 1
    }
  }
  { files, dirs }
}

///|
fn hash_buffer_size() -> Int {
  65536
}

///|
/// Validate one regular cached file without following symlinks: owner=euid,
/// nlink=1, exact size and mode, then stream its SHA-256 and compare with the
/// manifest plaintext digest. Returns `Some(reason)` on any mismatch.
fn validate_cached_file(
  dir_fd : Int,
  raw_name : Bytes,
  relative : String,
  entry : @format.Entry,
) -> String? {
  let expected_mode = entry_file_mode(entry.executable)
  let status = @platform.fs_stat_at(dir_fd, raw_name) catch {
    @platform.FsError(_, message) =>
      return Some("cannot stat cached file \{relative}: \{message}")
  }
  if !stat_is_regular(status) {
    return Some("cached path is not a regular file: \{relative}")
  }
  if status.uid != @platform.effective_uid() {
    return Some("cached file has the wrong owner: \{relative}")
  }
  if status.nlink != 1UL {
    return Some("cached file has unexpected hard links: \{relative}")
  }
  if status.size != entry.plaintext_size {
    return Some("cached file has the wrong size: \{relative}")
  }
  if stat_permissions(status) != expected_mode {
    return Some("cached file has the wrong mode: \{relative}")
  }
  let fd = @platform.fs_open_read_at(dir_fd, raw_name) catch {
    @platform.FsError(_, message) =>
      return Some("cannot open cached file \{relative}: \{message}")
  }
  defer {
    @platform.fs_close(fd)
  }
  let opened = @platform.fs_stat_fd(fd) catch {
    @platform.FsError(_, message) =>
      return Some("cannot stat opened cached file \{relative}: \{message}")
  }
  if !stat_is_regular(opened) ||
    opened.uid != @platform.effective_uid() ||
    opened.nlink != 1UL ||
    opened.size != entry.plaintext_size ||
    stat_permissions(opened) != expected_mode {
    return Some("cached file metadata changed while opening: \{relative}")
  }
  let hasher = @compression.Sha256::new()
  let buffer = Bytes::make(hash_buffer_size(), b'\x00')
  let mut total : UInt64 = 0UL
  while true {
    let count = @platform.fs_read(fd, buffer, 0, buffer.length()) catch {
      @platform.FsError(_, message) =>
        return Some("cannot read cached file \{relative}: \{message}")
    }
    if count == 0 {
      break
    }
    hasher.update(buffer[:count]) catch {
      _ => return Some("cached file hash update failed: \{relative}")
    }
    total = total + count.to_uint64()
    if total > entry.plaintext_size {
      return Some("cached file grew beyond its declared size: \{relative}")
    }
  }
  if total != entry.plaintext_size {
    return Some("cached file is truncated: \{relative}")
  }
  let digest = hasher.finalize() catch {
    _ => return Some("cached file hash finalization failed: \{relative}")
  }
  if !digest_matches(digest, entry.plaintext_sha256) {
    return Some("cached file SHA-256 mismatch: \{relative}")
  }
  None
}

///|
/// Walk the actual cached directory tree relative to `dir_fd` and reject any
/// extra, missing, symlinked, special, wrongly typed, wrongly owned,
/// wrongly permissioned, hard-linked, wrong-sized, or wrong-hash entry.
fn validate_cached_dir(
  dir_fd : Int,
  prefix : String,
  expected : ExpectedTree,
  state : CacheWalkState,
) -> String? {
  let names = @platform.fs_list_dir(dir_fd) catch {
    @platform.FsError(_, message) =>
      return Some("cannot list cached directory: \{message}")
  }
  for raw_name in names {
    let name = @utf8.decode(raw_name, ignore_bom=false) catch {
      _ => return Some("cached tree contains a non-UTF-8 name")
    }
    let relative = if prefix.length() == 0 {
      name
    } else {
      prefix + "/" + name
    }
    let status = @platform.fs_stat_at(dir_fd, raw_name) catch {
      @platform.FsError(_, message) =>
        return Some("cannot stat cached entry \{relative}: \{message}")
    }
    if stat_is_directory(status) {
      if !expected.dirs.contains(relative) {
        return Some("unexpected cached directory: \{relative}")
      }
      if status.uid != @platform.effective_uid() ||
        stat_permissions(status) != private_dir_mode {
        return Some("cached directory metadata mismatch: \{relative}")
      }
      let child = @platform.fs_open_dir_at(dir_fd, raw_name) catch {
        @platform.FsError(_, message) =>
          return Some("cannot open cached directory \{relative}: \{message}")
      }
      let opened = @platform.fs_stat_fd(child) catch {
        @platform.FsError(_, message) => {
          @platform.fs_close(child)
          return Some("cannot stat opened cached directory \{relative}: \{message}")
        }
      }
      if !stat_is_directory(opened) ||
        opened.uid != @platform.effective_uid() ||
        stat_permissions(opened) != private_dir_mode {
        @platform.fs_close(child)
        return Some("cached directory metadata changed while opening: \{relative}")
      }
      state.dirs_seen += 1
      let inner = validate_cached_dir(child, relative, expected, state)
      @platform.fs_close(child)
      match inner {
        Some(reason) => return Some(reason)
        None => ()
      }
    } else if stat_is_regular(status) {
      match expected.files.get(relative) {
        None => return Some("unexpected cached file: \{relative}")
        Some(entry) => {
          match validate_cached_file(dir_fd, raw_name, relative, entry) {
            Some(reason) => return Some(reason)
            None => state.files_seen += 1
          }
        }
      }
    } else {
      return Some("cached tree contains a symlink or special file: \{relative}")
    }
  }
  None
}

///|
/// Fully validate an existing final cache root against the manifest tree.
/// Returns `None` only when the root and every descendant match exactly.
/// Carrier payload verification is performed separately (`verify_carrier`).
fn validate_cache_root(root_fd : Int, image : PackedImage) -> String? {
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
  let expected = build_expected_tree(image.manifest()) catch {
    InvalidImage(message) => return Some("manifest defense: \{message}")
    CacheError(message) => return Some("manifest defense: \{message}")
    IoError(message) => return Some("manifest defense: \{message}")
    BareImage => return Some("manifest defense failure")
  }
  let state : CacheWalkState = { files_seen: 0, dirs_seen: 0 }
  match validate_cached_dir(root_fd, "", expected, state) {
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
