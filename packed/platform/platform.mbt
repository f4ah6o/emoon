///|
/// Platform errors are plain IO/security messages from the thin POSIX
/// boundary. They are intentionally not format errors: policy validation
/// belongs to `packed/builder` and `packed/format`.
#derive(Eq, Debug)
pub(all) suberror PlatformError {
  PlatformError(String)
}

///|
/// One regular file discovered below a distribution root. `path_bytes` keeps
/// the exact filesystem bytes so the pure builder can reject invalid UTF-8,
/// non-NFC spellings, control characters, and collisions with `@format`.
#derive(Eq, Debug)
pub(all) struct ScanEntry {
  path_bytes : Bytes
  executable : Bool
}

///|
/// An open distribution root directory descriptor.
pub struct Root {
  mut handle : UInt64
}

///|
/// An open regular-file reader (runtime executable or distribution member).
pub struct Reader {
  mut handle : UInt64
}

///|
/// A staged temporary output sibling. `abort` is always safe to call once via
/// `defer`: after a successful `finish` it only releases the handle, while on
/// every earlier failure it unlinks the temporary file.
pub struct Output {
  mut handle : UInt64
}

///|
#borrow(path)
extern "C" fn c_root_open(path : Bytes, path_len : Int) -> UInt64 = "emoon_pack_root_open"

///|
extern "C" fn c_root_close(handle : UInt64) -> Unit = "emoon_pack_root_close"

///|
extern "C" fn c_scan(root_handle : UInt64) -> Bytes = "emoon_pack_scan"

///|
#borrow(path)
extern "C" fn c_source_open(
  root_handle : UInt64,
  path : Bytes,
  path_len : Int,
) -> UInt64 = "emoon_pack_source_open"

///|
#borrow(path)
extern "C" fn c_runtime_open(path : Bytes, path_len : Int) -> UInt64 = "emoon_pack_runtime_open"

///|
#borrow(buffer)
extern "C" fn c_reader_read(handle : UInt64, buffer : Bytes, capacity : Int) -> Int = "emoon_pack_reader_read"

///|
extern "C" fn c_reader_size(handle : UInt64) -> UInt64 = "emoon_pack_reader_size"

///|
extern "C" fn c_reader_mode(handle : UInt64) -> Int = "emoon_pack_reader_mode"

///|
extern "C" fn c_reader_close(handle : UInt64) -> Unit = "emoon_pack_reader_close"

///|
#borrow(out_path)
extern "C" fn c_output_create(
  root_handle : UInt64,
  runtime_handle : UInt64,
  out_path : Bytes,
  out_len : Int,
) -> UInt64 = "emoon_pack_output_create"

///|
#borrow(data)
extern "C" fn c_output_write(
  handle : UInt64,
  data : Bytes,
  offset : Int,
  length : Int,
) -> Int = "emoon_pack_output_write"

///|
extern "C" fn c_output_open_reader(handle : UInt64) -> UInt64 = "emoon_pack_output_open_reader"

///|
extern "C" fn c_output_finish(handle : UInt64, runtime_mode : Int) -> Int = "emoon_pack_output_finish"

///|
extern "C" fn c_output_finish_exact(handle : UInt64, mode : Int) -> Int = "emoon_pack_output_finish_exact"

///|
#borrow(out_path)
extern "C" fn c_image_output_create(
  root_handle : UInt64,
  out_path : Bytes,
  out_len : Int,
) -> UInt64 = "emoon_pack_image_output_create"

///|
extern "C" fn c_output_abort(handle : UInt64) -> Unit = "emoon_pack_output_abort"

///|
extern "C" fn c_last_error() -> Bytes = "emoon_pack_last_error"

///|
fn last_error() -> String {
  let message = @utf8.decode_lossy(c_last_error())
  if message.length() == 0 {
    "unknown platform error"
  } else {
    message
  }
}

///|
fn read_u32_le(bytes : Bytes, position : Int) -> Int {
  bytes[position].to_int() |
  (bytes[position + 1].to_int() << 8) |
  (bytes[position + 2].to_int() << 16) |
  (bytes[position + 3].to_int() << 24)
}

///|
/// Open a distribution root. The final path component must not be a symbolic
/// link, and the opened descriptor must be a directory.
pub fn open_root(path : String) -> Root raise PlatformError {
  let raw = @utf8.encode(path)
  let handle = c_root_open(raw, raw.length())
  if handle == 0UL {
    raise PlatformError(last_error())
  }
  { handle, }
}

///|
pub fn Root::close(self : Root) -> Unit {
  if self.handle != 0UL {
    c_root_close(self.handle)
    self.handle = 0UL
  }
}

///|
/// Recursively scan every regular file below the root, including hidden
/// names, dereferencing only in-root symbolic links. Symlink escapes,
/// absolute/dangling links, depth overflow, directory loops, and special
/// files fail before any entry is returned.
pub fn Root::scan(self : Root) -> Array[ScanEntry] raise PlatformError {
  let blob = c_scan(self.handle)
  if blob.length() == 0 {
    raise PlatformError(last_error())
  }
  if blob.length() < 4 {
    raise PlatformError("truncated scan listing from platform")
  }
  let count = read_u32_le(blob, 0)
  let entries : Array[ScanEntry] = []
  let mut position = 4
  let mut index = 0
  while index < count {
    if position + 4 > blob.length() {
      raise PlatformError("truncated scan listing from platform")
    }
    let path_len = read_u32_le(blob, position)
    position += 4
    if path_len <= 0 || path_len > blob.length() - position - 1 {
      raise PlatformError("truncated scan listing from platform")
    }
    let path_bytes = blob[position:position + path_len].to_owned()
    position += path_len
    let executable = blob[position].to_int() != 0
    position += 1
    entries.push({ path_bytes, executable })
    index += 1
  }
  if position != blob.length() {
    raise PlatformError("trailing bytes in scan listing from platform")
  }
  entries
}

///|
/// Safely re-open one scanned regular file relative to the root. The path is
/// resolved again component by component with the same symlink and regular
/// file checks used during scanning.
pub fn Root::open_source(self : Root, path : String) -> Reader raise PlatformError {
  let raw = @utf8.encode(path)
  let handle = c_source_open(self.handle, raw, raw.length())
  if handle == 0UL {
    raise PlatformError(last_error())
  }
  { handle, }
}

///|
/// Open the runtime executable. The final component must not be a symbolic
/// link, and the file must be a nonempty regular file.
pub fn open_runtime(path : String) -> Reader raise PlatformError {
  let raw = @utf8.encode(path)
  let handle = c_runtime_open(raw, raw.length())
  if handle == 0UL {
    raise PlatformError(last_error())
  }
  { handle, }
}

///|
pub fn Reader::size(self : Reader) -> UInt64 {
  if self.handle == 0UL {
    0UL
  } else {
    c_reader_size(self.handle)
  }
}

///|
/// Permission bits of the opened file (`st_mode & 07777`).
pub fn Reader::mode(self : Reader) -> Int {
  if self.handle == 0UL {
    0
  } else {
    c_reader_mode(self.handle)
  }
}

///|
/// Fill up to `capacity` bytes (at most 4 MiB). Returns 0 only at EOF and
/// raises on any IO error; short reads from the OS are retried internally.
pub fn Reader::read_chunk(self : Reader, buffer : Bytes, capacity : Int) -> Int raise PlatformError {
  if self.handle == 0UL {
    raise PlatformError("reader handle is closed")
  }
  let count = c_reader_read(self.handle, buffer, capacity)
  if count < 0 {
    raise PlatformError(last_error())
  }
  count
}

///|
pub fn Reader::close(self : Reader) -> Unit {
  if self.handle != 0UL {
    c_reader_close(self.handle)
    self.handle = 0UL
  }
}

///|
/// Validate the output location (outside the input root, not aliasing the
/// runtime by canonical path, inode, or hard link) and create a unique
/// temporary sibling in the output directory with private permissions.
pub fn create_output(root : Root, runtime : Reader, out_path : String) -> Output raise PlatformError {
  let raw = @utf8.encode(out_path)
  let handle = c_output_create(root.handle, runtime.handle, raw, raw.length())
  if handle == 0UL {
    raise PlatformError(last_error())
  }
  { handle, }
}

///|
/// Create a staged output for a pure v2 image (no runtime prefix). The output
/// still cannot be inside the distribution root, may not be a symbolic link,
/// and is published atomically by `finish_exact`.
pub fn create_image_output(root : Root, out_path : String) -> Output raise PlatformError {
  let raw = @utf8.encode(out_path)
  let handle = c_image_output_create(root.handle, raw, raw.length())
  if handle == 0UL {
    raise PlatformError(last_error())
  }
  { handle, }
}

///|
pub fn Output::write(self : Output, data : Bytes, offset : Int, length : Int) -> Unit raise PlatformError {
  if self.handle == 0UL {
    raise PlatformError("output handle is closed")
  }
  if c_output_write(self.handle, data, offset, length) != 0 {
    raise PlatformError(last_error())
  }
}

///|
pub fn Output::write_all(self : Output, data : Bytes) -> Unit raise PlatformError {
  self.write(data, 0, data.length())
}

///|
/// Open a read-only view of the still-staged temporary sibling for byte-exact
/// verification before publication. The caller must close the returned
/// reader before calling `finish` or `abort` on this output.
pub fn Output::open_staged_reader(self : Output) -> Reader raise PlatformError {
  if self.handle == 0UL {
    raise PlatformError("output handle is closed")
  }
  let handle = c_output_open_reader(self.handle)
  if handle == 0UL {
    raise PlatformError(last_error())
  }
  { handle, }
}

///|
/// Apply the runtime's low permission bits plus owner read/execute, fsync the
/// file, atomically rename it over the final output, and fsync the parent
/// directory. The handle remains valid for the final `abort` call.
pub fn Output::finish(self : Output, runtime_mode : Int) -> Unit raise PlatformError {
  if self.handle == 0UL {
    raise PlatformError("output handle is closed")
  }
  if c_output_finish(self.handle, runtime_mode) != 0 {
    raise PlatformError(last_error())
  }
}

///|
/// Apply an exact low permission mode without adding execute bits, fsync, and
/// atomically publish the staged output. Intended for pure v2 image files.
pub fn Output::finish_exact(self : Output, mode : Int) -> Unit raise PlatformError {
  if self.handle == 0UL {
    raise PlatformError("output handle is closed")
  }
  if c_output_finish_exact(self.handle, mode) != 0 {
    raise PlatformError(last_error())
  }
}

///|
/// Release the output handle, unlinking the temporary sibling if publication
/// did not happen. Idempotent.
pub fn Output::abort(self : Output) -> Unit {
  if self.handle != 0UL {
    c_output_abort(self.handle)
    self.handle = 0UL
  }
}
