///|
/// Low-level filesystem error for the extraction-cache primitives. `code` is
/// the host errno captured by the thin C boundary; `message` is its
/// human-readable form. Existing `PlatformError` APIs are unchanged.
#derive(Eq, Debug)
pub(all) suberror FsError {
  FsError(Int, String)
}

///|
pub fn FsError::code(self : FsError) -> Int {
  match self {
    FsError(code, _) => code
  }
}

///|
pub fn FsError::message(self : FsError) -> String {
  match self {
    FsError(_, message) => message
  }
}

///|
extern "C" fn c_last_errno() -> Int = "emoon_pack_last_errno"

///|
extern "C" fn c_host_os() -> Int = "emoon_pack_host_os"

///|
extern "C" fn c_getpid() -> Int = "emoon_pack_getpid"

///|
extern "C" fn c_geteuid() -> UInt32 = "emoon_pack_geteuid"

///|
extern "C" fn c_errno_noent() -> Int = "emoon_pack_errno_noent"

///|
extern "C" fn c_errno_exist() -> Int = "emoon_pack_errno_exist"

///|
extern "C" fn c_ignore_sigxfsz() -> Unit = "emoon_pack_ignore_sigxfsz"

///|
fn last_fs_error(fallback_code : Int) -> FsError {
  let code = c_last_errno()
  let message = @utf8.decode_lossy(c_last_error())
  let final_code = if code != 0 {
    code
  } else {
    fallback_code
  }
  let text = if message.length() == 0 {
    "unknown filesystem error"
  } else {
    message
  }
  FsError(final_code, text)
}

///|
/// Host operating system kind: 0 = macOS, 1 = Linux, 2 = other.
pub fn host_os() -> Int {
  c_host_os()
}

///|
pub fn host_getpid() -> Int {
  c_getpid()
}

///|
pub fn effective_uid() -> UInt32 {
  c_geteuid()
}

///|
pub fn errno_noent() -> Int {
  c_errno_noent()
}

///|
pub fn errno_exist() -> Int {
  c_errno_exist()
}

///|
/// Process-wide convenience for probes/tests that lower RLIMIT_FSIZE: writes
/// past the limit then report EFBIG instead of terminating on SIGXFSZ.
pub fn ignore_sigxfsz() -> Unit {
  c_ignore_sigxfsz()
}

///|
extern "C" fn c_secure_random(count : Int) -> Bytes = "emoon_pack_secure_random"

///|
/// Cryptographically secure random bytes from the OS entropy source. Never
/// falls back to a weak PRNG; raises when the OS source is unavailable.
pub fn secure_random(count : Int) -> Bytes raise FsError {
  if count <= 0 || count > 256 {
    raise FsError(22, "invalid random byte count")
  }
  let bytes = c_secure_random(count)
  if bytes.length() != count {
    raise last_fs_error(5)
  }
  bytes
}

///|
/// Open regular-file image handle. The final path component must not be a
/// symbolic link; the descriptor is opened with O_CLOEXEC and read via pread.
pub struct ImageHandle {
  mut handle : UInt64
}

///|
#borrow(path)
extern "C" fn c_image_open(path : Bytes, path_len : Int) -> UInt64 = "emoon_pack_image_open"

///|
extern "C" fn c_image_size(handle : UInt64) -> UInt64 = "emoon_pack_image_size"

///|
extern "C" fn c_image_read(handle : UInt64, offset : UInt64, length : Int) -> Bytes = "emoon_pack_image_read"

///|
extern "C" fn c_image_close(handle : UInt64) -> Unit = "emoon_pack_image_close"

///|
pub fn image_open(path : String) -> ImageHandle raise FsError {
  let raw = @utf8.encode(path)
  let handle = c_image_open(raw, raw.length())
  if handle == 0UL {
    raise last_fs_error(9)
  }
  { handle, }
}

///|
extern "C" fn c_image_fd(handle : UInt64) -> Int = "emoon_pack_image_fd"

///|
/// Borrow the host descriptor of an open regular-file image handle for
/// bounded read-only streaming decoders. The handle keeps ownership; callers
/// must not close or reposition this descriptor.
pub fn image_fd(handle : UInt64) -> Int {
  if handle == 0UL {
    -1
  } else {
    c_image_fd(handle)
  }
}

///|
pub fn ImageHandle::size(self : ImageHandle) -> UInt64 {
  if self.handle == 0UL {
    0UL
  } else {
    c_image_size(self.handle)
  }
}

///|
/// Read exactly `length` bytes at `offset` with fd-based pread. Returns an
/// owned byte sequence; out-of-bounds or short reads raise.
pub fn ImageHandle::read_at(
  self : ImageHandle,
  offset : UInt64,
  length : Int,
) -> Bytes raise FsError {
  if self.handle == 0UL {
    raise FsError(9, "image handle is closed")
  }
  if length < 0 || length > 268435456 {
    raise FsError(22, "invalid image read length")
  }
  if length == 0 {
    return Bytes::make(0, b'\x00')
  }
  let bytes = c_image_read(self.handle, offset, length)
  if bytes.length() != length {
    raise last_fs_error(5)
  }
  bytes
}

///|
pub fn ImageHandle::close(self : ImageHandle) -> Unit {
  if self.handle != 0UL {
    c_image_close(self.handle)
    self.handle = 0UL
  }
}

///|
extern "C" fn c_fs_open_root() -> Int = "emoon_pack_fs_open_root"

///|
#borrow(name)
extern "C" fn c_fs_open_dir_at(parent : Int, name : Bytes, name_len : Int) -> Int = "emoon_pack_fs_open_dir_at"

///|
#borrow(name)
extern "C" fn c_fs_mkdir_at(
  parent : Int,
  name : Bytes,
  name_len : Int,
  mode : Int,
) -> Int = "emoon_pack_fs_mkdir_at"

///|
#borrow(name)
extern "C" fn c_fs_unlink_at(
  parent : Int,
  name : Bytes,
  name_len : Int,
  flags : Int,
) -> Int = "emoon_pack_fs_unlink_at"

///|
#borrow(old_name, new_name)
extern "C" fn c_fs_rename_at(
  old_parent : Int,
  old_name : Bytes,
  old_len : Int,
  new_parent : Int,
  new_name : Bytes,
  new_len : Int,
) -> Int = "emoon_pack_fs_rename_at"

///|
extern "C" fn c_fs_fsync(fd : Int) -> Int = "emoon_pack_fs_fsync"

///|
extern "C" fn c_fs_fchmod(fd : Int, mode : Int) -> Int = "emoon_pack_fs_fchmod"

///|
extern "C" fn c_fs_close(fd : Int) -> Int = "emoon_pack_fs_close"

///|
extern "C" fn c_fs_list_dir(fd : Int) -> Bytes = "emoon_pack_fs_list_dir"

///|
#borrow(name)
extern "C" fn c_fs_stat_at(parent : Int, name : Bytes, name_len : Int) -> Bytes = "emoon_pack_fs_stat_at"

///|
extern "C" fn c_fs_stat_fd(fd : Int) -> Bytes = "emoon_pack_fs_stat_fd"

///|
#borrow(name)
extern "C" fn c_fs_open_read_at(parent : Int, name : Bytes, name_len : Int) -> Int = "emoon_pack_fs_open_read_at"

///|
#borrow(name)
extern "C" fn c_fs_open_create_at(
  parent : Int,
  name : Bytes,
  name_len : Int,
  mode : Int,
) -> Int = "emoon_pack_fs_open_create_at"

///|
#borrow(name)
extern "C" fn c_fs_open_lock_at(parent : Int, name : Bytes, name_len : Int) -> Int = "emoon_pack_fs_open_lock_at"

///|
extern "C" fn c_fs_flock_exclusive(fd : Int) -> Int = "emoon_pack_fs_flock_exclusive"

///|
#borrow(buffer)
extern "C" fn c_fs_read(
  fd : Int,
  buffer : Bytes,
  buffer_offset : Int,
  capacity : Int,
) -> Int = "emoon_pack_fs_read"

///|
#borrow(data)
extern "C" fn c_fs_write(
  fd : Int,
  data : Bytes,
  offset : Int,
  length : Int,
) -> Int = "emoon_pack_fs_write"

///|
#borrow(name)
extern "C" fn c_fs_remove_tree_at(parent : Int, name : Bytes, name_len : Int) -> Int = "emoon_pack_fs_remove_tree_at"

///|
fn fs_read_u32_le(data : Bytes, offset : Int) -> UInt32 {
  data[offset].to_uint() |
  (data[offset + 1].to_uint() << 8) |
  (data[offset + 2].to_uint() << 16) |
  (data[offset + 3].to_uint() << 24)
}

///|
fn fs_read_u64_le(data : Bytes, offset : Int) -> UInt64 {
  let lo : UInt64 = fs_read_u32_le(data, offset).to_uint64()
  let hi : UInt64 = fs_read_u32_le(data, offset + 4).to_uint64()
  lo | (hi << 32)
}

///|
/// Decoded `fstat`/`fstatat(AT_SYMLINK_NOFOLLOW)` metadata.
#derive(Eq, Debug)
pub(all) struct FileStat {
  mode : UInt32
  uid : UInt32
  gid : UInt32
  nlink : UInt64
  size : UInt64
  dev : UInt64
  ino : UInt64
}

///|
fn decode_stat_blob(blob : Bytes) -> FileStat raise FsError {
  if blob.length() != 48 {
    raise last_fs_error(5)
  }
  {
    mode: fs_read_u32_le(blob, 0),
    uid: fs_read_u32_le(blob, 4),
    gid: fs_read_u32_le(blob, 8),
    nlink: fs_read_u64_le(blob, 16),
    size: fs_read_u64_le(blob, 24),
    dev: fs_read_u64_le(blob, 32),
    ino: fs_read_u64_le(blob, 40),
  }
}

///|
pub fn fs_open_root() -> Int raise FsError {
  let fd = c_fs_open_root()
  if fd < 0 {
    raise last_fs_error(5)
  }
  fd
}

///|
/// Open a child directory relative to `parent` with
/// O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC. The name must be one component.
pub fn fs_open_dir_at(parent : Int, name : Bytes) -> Int raise FsError {
  let fd = c_fs_open_dir_at(parent, name, name.length())
  if fd < 0 {
    raise last_fs_error(5)
  }
  fd
}

///|
#borrow(name)
extern "C" fn c_fs_open_dir_retry_at(parent : Int, name : Bytes, name_len : Int) -> Int = "emoon_pack_fs_open_dir_retry_at"

///|
/// Open a child directory relative to `parent`, retrying transient ENOENT
/// with a short bounded pause. Used only immediately after mkdirat (or a
/// concurrent EEXIST) to absorb the macOS APFS create-vs-lookup race.
pub fn fs_open_dir_retry_at(parent : Int, name : Bytes) -> Int raise FsError {
  let fd = c_fs_open_dir_retry_at(parent, name, name.length())
  if fd < 0 {
    raise last_fs_error(5)
  }
  fd
}

///|
pub fn fs_mkdir_at(parent : Int, name : Bytes, mode : Int) -> Unit raise FsError {
  if c_fs_mkdir_at(parent, name, name.length(), mode) != 0 {
    raise last_fs_error(5)
  }
}

///|
pub fn fs_unlink_at(parent : Int, name : Bytes, flags : Int) -> Unit raise FsError {
  if c_fs_unlink_at(parent, name, name.length(), flags) != 0 {
    raise last_fs_error(5)
  }
}

///|
pub fn fs_rename_at(
  old_parent : Int,
  old_name : Bytes,
  new_parent : Int,
  new_name : Bytes,
) -> Unit raise FsError {
  if c_fs_rename_at(
    old_parent,
    old_name,
    old_name.length(),
    new_parent,
    new_name,
    new_name.length(),
  ) !=
    0 {
    raise last_fs_error(5)
  }
}

///|
pub fn fs_fsync(fd : Int) -> Unit raise FsError {
  if c_fs_fsync(fd) != 0 {
    raise last_fs_error(5)
  }
}

///|
pub fn fs_fchmod(fd : Int, mode : Int) -> Unit raise FsError {
  if c_fs_fchmod(fd, mode) != 0 {
    raise last_fs_error(5)
  }
}

///|
/// Best-effort close for directory/borrowed descriptors. Idempotent for
/// negative descriptors; use `fs_close_checked` for files whose close error
/// must be observed.
pub fn fs_close(fd : Int) -> Unit {
  if fd >= 0 {
    let _ = c_fs_close(fd)
  }
}

///|
pub fn fs_close_checked(fd : Int) -> Unit raise FsError {
  if fd < 0 {
    raise FsError(9, "invalid descriptor for close")
  }
  if c_fs_close(fd) != 0 {
    raise last_fs_error(5)
  }
}

///|
/// List every entry name in an open directory except `.` and `..`. Names are
/// raw filesystem bytes in unspecified order; errors raise.
pub fn fs_list_dir(fd : Int) -> Array[Bytes] raise FsError {
  let blob = c_fs_list_dir(fd)
  if blob.length() < 4 {
    raise last_fs_error(5)
  }
  let count = fs_read_u32_le(blob, 0).reinterpret_as_int()
  if count < 0 || count > 1000000 {
    raise FsError(5, "malformed directory listing from platform")
  }
  let names : Array[Bytes] = []
  let mut position = 4
  let mut index = 0
  while index < count {
    if position + 4 > blob.length() {
      raise FsError(5, "truncated directory listing from platform")
    }
    let name_len = fs_read_u32_le(blob, position).reinterpret_as_int()
    position += 4
    if name_len <= 0 || name_len > 255 || name_len > blob.length() - position {
      raise FsError(5, "malformed name length in directory listing")
    }
    names.push(blob[position:position + name_len].to_owned())
    position += name_len
    index += 1
  }
  if position != blob.length() {
    raise FsError(5, "trailing bytes in directory listing from platform")
  }
  names
}

///|
/// `fstatat(parent, name, AT_SYMLINK_NOFOLLOW)`; never follows a symlink.
pub fn fs_stat_at(parent : Int, name : Bytes) -> FileStat raise FsError {
  decode_stat_blob(c_fs_stat_at(parent, name, name.length()))
}

///|
/// `fstat(fd)` of an already-open descriptor.
pub fn fs_stat_fd(fd : Int) -> FileStat raise FsError {
  if fd < 0 {
    raise FsError(9, "invalid descriptor for fstat")
  }
  decode_stat_blob(c_fs_stat_fd(fd))
}

///|
/// Open an existing regular file read-only relative to `parent`, without
/// following a symbolic link (O_NOFOLLOW|O_CLOEXEC).
pub fn fs_open_read_at(parent : Int, name : Bytes) -> Int raise FsError {
  let fd = c_fs_open_read_at(parent, name, name.length())
  if fd < 0 {
    raise last_fs_error(5)
  }
  fd
}

///|
/// Exclusively create a new regular file relative to `parent` with
/// O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC and the supplied low mode
/// bits (subject to the process umask until the caller's fchmod).
pub fn fs_open_create_at(parent : Int, name : Bytes, mode : Int) -> Int raise FsError {
  let fd = c_fs_open_create_at(parent, name, name.length(), mode)
  if fd < 0 {
    raise last_fs_error(5)
  }
  fd
}

///|
/// Open/create a per-key lock file with
/// O_CREAT|O_RDWR|O_NOFOLLOW|O_CLOEXEC mode 0600. Callers must still fstat the
/// returned descriptor and reject symlinks, non-regular files, wrong owners,
/// and hard-linked locks before flock.
pub fn fs_open_lock_at(parent : Int, name : Bytes) -> Int raise FsError {
  let fd = c_fs_open_lock_at(parent, name, name.length())
  if fd < 0 {
    raise last_fs_error(5)
  }
  fd
}

///|
/// Acquire an exclusive advisory lock, retrying on EINTR.
pub fn fs_flock_exclusive(fd : Int) -> Unit raise FsError {
  if c_fs_flock_exclusive(fd) != 0 {
    raise last_fs_error(5)
  }
}

///|
/// Bounded positional read. Returns the number of bytes read (0 at EOF) or
/// raises on any IO error.
pub fn fs_read(
  fd : Int,
  buffer : Bytes,
  buffer_offset : Int,
  capacity : Int,
) -> Int raise FsError {
  let count = c_fs_read(fd, buffer, buffer_offset, capacity)
  if count < 0 {
    raise last_fs_error(5)
  }
  count
}

///|
/// Write all bytes, retrying on EINTR and short writes.
pub fn fs_write(fd : Int, data : Bytes, offset : Int, length : Int) -> Unit raise FsError {
  if c_fs_write(fd, data, offset, length) != 0 {
    raise last_fs_error(5)
  }
}

///|
/// Recursively remove one entry relative to `parent` without following
/// symlinks (dirfd open with O_NOFOLLOW, fstatat with AT_SYMLINK_NOFOLLOW,
/// unlinkat for non-directories). Missing entries are treated as removed.
pub fn fs_remove_tree_at(parent : Int, name : Bytes) -> Unit raise FsError {
  if c_fs_remove_tree_at(parent, name, name.length()) != 0 {
    raise last_fs_error(5)
  }
}
