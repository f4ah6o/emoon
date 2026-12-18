///|
let stat_type_mask : UInt32 = 0o170000U
let stat_mode_regular : UInt32 = 0o100000U
let stat_mode_directory : UInt32 = 0o040000U
let permission_mask : UInt32 = 0o7777U
let private_dir_mode : UInt32 = 0o700U
let public_file_mode : UInt32 = 0o600U
let executable_file_mode : UInt32 = 0o700U

///|
fn stat_is_directory(status : @platform.FileStat) -> Bool {
  (status.mode & stat_type_mask) == stat_mode_directory
}

///|
fn stat_is_regular(status : @platform.FileStat) -> Bool {
  (status.mode & stat_type_mask) == stat_mode_regular
}

///|
fn stat_permissions(status : @platform.FileStat) -> UInt32 {
  status.mode & permission_mask
}

///|
fn entry_file_mode(executable : Bool) -> UInt32 {
  if executable {
    executable_file_mode
  } else {
    public_file_mode
  }
}

///|
/// Split a validated manifest path into raw single-component byte slices.
/// Defense in depth: rejects empty components, `.`/`..`, and NUL even though
/// `@format.decode_metadata` already validated the manifest.
pub fn split_path_bytes(
  path : String,
) -> Array[Bytes] raise ExtractError {
  let raw = @utf8.encode(path)
  let components : Array[Bytes] = []
  if raw.length() == 0 {
    raise InvalidImage("manifest path is empty")
  }
  let mut start = 0
  let mut index = 0
  while index <= raw.length() {
    if index == raw.length() || raw[index].to_int() == 0x2F {
      let length = index - start
      if length == 0 {
        raise InvalidImage("manifest path has an empty component")
      }
      let component = raw[start:index]
      if length == 1 && component[0].to_int() == 0x2E {
        raise InvalidImage("manifest path has a '.' component")
      }
      if length == 2 &&
        component[0].to_int() == 0x2E &&
        component[1].to_int() == 0x2E {
        raise InvalidImage("manifest path has a '..' component")
      }
      let mut inner = 0
      while inner < length {
        if component[inner].to_int() == 0 {
          raise InvalidImage("manifest path contains a NUL byte")
        }
        inner += 1
      }
      components.push(component.to_owned())
      start = index + 1
    }
    index += 1
  }
  components
}

///|
fn verify_private_dir_fd(fd : Int, what : String) -> Unit raise ExtractError {
  let status = @platform.fs_stat_fd(fd) catch {
    @platform.FsError(_, message) =>
      raise CacheError("cannot stat \{what}: \{message}")
  }
  if !stat_is_directory(status) {
    raise CacheError("\{what} is not a directory")
  }
  if status.uid != @platform.effective_uid() {
    raise CacheError("\{what} is not owned by the current user")
  }
  if stat_permissions(status) != private_dir_mode {
    raise CacheError("\{what} does not have exact mode 0700")
  }
}

///|
/// Open or create a managed cache directory (`emoon`, `packed-v2`) below
/// `parent`. Existing directories are never chmod-repaired: they must already
/// be owned by the current euid with exact mode 0700. Newly created
/// directories are made 0700 (fchmod defeats a restrictive/loose umask) and
/// the parent is fsynced.
fn ensure_managed_dir(
  parent : Int,
  name_text : String,
  what : String,
) -> Int raise ExtractError {
  let name = @utf8.encode(name_text)
  let first = @platform.fs_open_dir_at(parent, name) catch {
    @platform.FsError(code, message) => {
      if code == @platform.errno_noent() {
        -1
      } else {
        raise CacheError(
          "cannot open managed cache directory \{what}: \{message}",
        )
      }
    }
  }
  if first >= 0 {
    errdefer {
      @platform.fs_close(first)
    }
    verify_private_dir_fd(first, what)
    return first
  }
  let mut created = true
  @platform.fs_mkdir_at(parent, name, private_dir_mode.reinterpret_as_int())
  catch {
    @platform.FsError(code, message) => {
      if code == @platform.errno_exist() {
        created = false
      } else {
        raise CacheError("cannot create managed cache directory \{what}: \{message}")
      }
    }
  }
  let fd = @platform.fs_open_dir_retry_at(parent, name) catch {
    @platform.FsError(_, message) =>
      raise CacheError("cannot open managed cache directory \{what}: \{message}")
  }
  if created {
    @platform.fs_fchmod(fd, private_dir_mode.reinterpret_as_int()) catch {
      @platform.FsError(_, message) => {
        @platform.fs_close(fd)
        raise CacheError("cannot set permissions on \{what}: \{message}")
      }
    }
    @platform.fs_fsync(parent) catch {
      @platform.FsError(_, message) => {
        @platform.fs_close(fd)
        raise CacheError("cannot fsync cache parent after creating \{what}: \{message}")
      }
    }
  }
  errdefer {
    @platform.fs_close(fd)
  }
  verify_private_dir_fd(fd, what)
  fd
}

///|
/// Open an absolute, normalized cache base one component at a time from `/`
/// using O_NOFOLLOW|O_DIRECTORY|O_CLOEXEC. Missing components are created as
/// private 0700 directories; existing components are respected as-is and
/// symlinks or non-directories fail closed.
fn open_cache_base_dir(normalized_base : String) -> Int raise ExtractError {
  let raw = @utf8.encode(normalized_base)
  let mut current = @platform.fs_open_root() catch {
    @platform.FsError(_, message) =>
      raise CacheError("cannot open filesystem root: \{message}")
  }
  let mut position = 1
  while position < raw.length() {
    while position < raw.length() && raw[position].to_int() == 0x2F {
      position += 1
    }
    if position >= raw.length() {
      break
    }
    let start = position
    while position < raw.length() && raw[position].to_int() != 0x2F {
      position += 1
    }
    let name = raw[start:position].to_owned()
    let opened = @platform.fs_open_dir_at(current, name) catch {
      @platform.FsError(code, message) => {
        if code == @platform.errno_noent() {
          -1
        } else {
          @platform.fs_close(current)
          raise CacheError("cannot open cache base component: \{message}")
        }
      }
    }
    if opened >= 0 {
      @platform.fs_close(current)
      current = opened
      continue
    }
    let mut created = true
    @platform.fs_mkdir_at(current, name, private_dir_mode.reinterpret_as_int())
    catch {
      @platform.FsError(code, message) => {
        if code == @platform.errno_exist() {
          created = false
        } else {
          @platform.fs_close(current)
          raise CacheError("cannot create cache base component: \{message}")
        }
      }
    }
    let fd = @platform.fs_open_dir_retry_at(current, name) catch {
      @platform.FsError(_, message) => {
        @platform.fs_close(current)
        raise CacheError("cannot open cache base component: \{message}")
      }
    }
    if created {
      @platform.fs_fchmod(fd, private_dir_mode.reinterpret_as_int()) catch {
        @platform.FsError(_, message) => {
          @platform.fs_close(fd)
          @platform.fs_close(current)
          raise CacheError("cannot set permissions on cache base component: \{message}")
        }
      }
      let status = @platform.fs_stat_fd(fd) catch {
        @platform.FsError(_, message) => {
          @platform.fs_close(fd)
          @platform.fs_close(current)
          raise CacheError("cannot stat created cache base component: \{message}")
        }
      }
      if !stat_is_directory(status) || status.uid != @platform.effective_uid() {
        @platform.fs_close(fd)
        @platform.fs_close(current)
        raise CacheError("created cache base component has unsafe metadata")
      }
      @platform.fs_fsync(current) catch {
        @platform.FsError(_, message) => {
          @platform.fs_close(fd)
          @platform.fs_close(current)
          raise CacheError("cannot fsync cache base parent: \{message}")
        }
      }
    }
    @platform.fs_close(current)
    current = fd
  }
  current
}

///|
/// Child-first fsync of every directory in a freshly extracted staging tree.
/// Regular files were already fchmod-exact, fsynced, and closed per entry.
fn fsync_staging_tree(dir_fd : Int, depth : Int) -> Unit raise ExtractError {
  if depth > 300 {
    raise CacheError("staging directory nesting is too deep")
  }
  let names = @platform.fs_list_dir(dir_fd) catch {
    @platform.FsError(_, message) =>
      raise CacheError("cannot list staging directory: \{message}")
  }
  for name in names {
    let status = @platform.fs_stat_at(dir_fd, name) catch {
      @platform.FsError(_, message) =>
        raise CacheError("cannot stat staging entry: \{message}")
    }
    if stat_is_directory(status) {
      let child = @platform.fs_open_dir_at(dir_fd, name) catch {
        @platform.FsError(_, message) =>
          raise CacheError("cannot open staging subdirectory: \{message}")
      }
      errdefer {
        @platform.fs_close(child)
      }
      verify_private_dir_fd(child, "staging directory")
      fsync_staging_tree(child, depth + 1)
      @platform.fs_fsync(child) catch {
        @platform.FsError(_, message) =>
          raise CacheError("cannot fsync staging subdirectory: \{message}")
      }
      @platform.fs_close(child)
    } else if stat_is_regular(status) {
      () // already fsynced and closed when its entry finished
    } else {
      raise CacheError("staging tree contains a symlink or special file")
    }
  }
  @platform.fs_fsync(dir_fd) catch {
    @platform.FsError(_, message) =>
      raise CacheError("cannot fsync staging directory: \{message}")
  }
}
