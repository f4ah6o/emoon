///|
/// Random-access byte source for a packed image. Carriers own the mapping from
/// executable file or section to an image window; the extractor only asks for
/// bounded slices (footer, manifest, one stored chunk, or a streaming hash
/// block), so the whole payload never needs to be resident in memory.
pub(open) trait ImageSource {
  fn source_size(Self) -> UInt64
  fn read_at(Self, offset : UInt64, length : Int) -> Bytes raise ExtractError
  fn close(Self) -> Unit
}

///|
/// Small in-memory source intended for unit tests and tiny synthetic images.
/// Production extraction reads packed files through `FileSource`.
pub struct MemorySource {
  priv data : Bytes
}

///|
pub fn MemorySource::new(data : Bytes) -> MemorySource {
  { data, }
}

///|
pub impl ImageSource for MemorySource with source_size(self) {
  self.data.length().to_uint64()
}

///|
pub impl ImageSource for MemorySource with read_at(
  self,
  offset,
  length,
) -> Bytes raise ExtractError {
  let total = self.data.length().to_uint64()
  if length < 0 || offset > total || length.to_uint64() > total - offset {
    raise IoError("memory image read is out of bounds")
  }
  let start = offset.to_int()
  self.data[start:start + length].to_owned()
}

///|
pub impl ImageSource for MemorySource with close(_self) -> Unit {
}

///|
/// Generic carrier byte-source adapter used by the strict executable probe.
pub impl @executable.ByteSource for MemorySource with byte_size(self) -> UInt64 {
  self.data.length().to_uint64()
}

///|
pub impl @executable.ByteSource for MemorySource with read_bytes_at(
  self,
  offset,
  length,
) -> Bytes? {
  let total = self.data.length().to_uint64()
  if length < 0 || offset > total || length.to_uint64() > total - offset {
    return None
  }
  let start = offset.to_int()
  Some(self.data[start:start + length].to_owned())
}

///|
/// Regular packed file read with fd-based pread. The final path component is
/// opened with O_NOFOLLOW and O_CLOEXEC; the descriptor is closed explicitly.
pub struct FileSource {
  priv inner : @platform.ImageHandle
}

///|
pub fn FileSource::open(path : String) -> FileSource raise ExtractError {
  let inner = @platform.image_open(path) catch {
    @platform.FsError(_, message) => raise IoError(message)
  }
  { inner, }
}

///|
pub impl ImageSource for FileSource with source_size(self) {
  self.inner.size()
}

///|
pub impl ImageSource for FileSource with read_at(
  self,
  offset,
  length,
) -> Bytes raise ExtractError {
  self.inner.read_at(offset, length) catch {
    @platform.FsError(_, message) => raise IoError(message)
  }
}

///|
pub impl ImageSource for FileSource with close(self) -> Unit {
  self.inner.close()
}

///|
pub impl @executable.ByteSource for FileSource with byte_size(self) -> UInt64 {
  self.inner.size()
}

///|
pub impl @executable.ByteSource for FileSource with read_bytes_at(
  self,
  offset,
  length,
) -> Bytes? {
  if length < 0 || length > 268435456 {
    return None
  }
  let data = self.inner.read_at(offset, length) catch { _ => return None }
  if data.length() != length {
    None
  } else {
    Some(data)
  }
}

///|
/// Adapter for callers that only have a generic `&ImageSource`.
priv struct ImageSourceAdapter {
  source : &ImageSource
}

///|
fn ImageSourceAdapter::new(source : &ImageSource) -> ImageSourceAdapter {
  { source, }
}

///|
impl @executable.ByteSource for ImageSourceAdapter with byte_size(self) -> UInt64 {
  self.source.source_size()
}

///|
impl @executable.ByteSource for ImageSourceAdapter with read_bytes_at(
  self,
  offset,
  length,
) -> Bytes? {
  try {
    Some(self.source.read_at(offset, length))
  } catch {
    _ => None
  }
}
