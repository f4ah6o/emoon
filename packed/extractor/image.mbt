///|
/// A v2 image whose footer and manifest bytes have been structurally validated
/// and whose footer/manifest hashes match. Payload bytes are verified
/// separately by streaming (`verify_carrier`) before trust, publication, or a
/// warm-cache return.
pub struct PackedImage {
  priv source : &ImageSource
  priv footer : @format.Footer
  priv manifest : @format.Manifest
  priv image_start : UInt64
  priv image_size : UInt64
  priv footer_bytes : Bytes
  priv manifest_bytes : Bytes
}

///|
pub fn PackedImage::footer(self : PackedImage) -> @format.Footer {
  self.footer
}

///|
pub fn PackedImage::manifest(self : PackedImage) -> @format.Manifest {
  self.manifest
}

///|
pub fn PackedImage::footer_bytes(self : PackedImage) -> Bytes {
  self.footer_bytes
}

///|
pub fn PackedImage::manifest_bytes(self : PackedImage) -> Bytes {
  self.manifest_bytes
}

///|
pub fn PackedImage::image_start(self : PackedImage) -> UInt64 {
  self.image_start
}

///|
/// Size of the verified image window: the ELF overlay image or the exact
/// Mach-O `__EMOON,__packed` section size.
pub fn PackedImage::image_size(self : PackedImage) -> UInt64 {
  self.image_size
}

///|
/// Cache key: lowercase hex of `manifest_sha256` from the verified footer.
pub fn PackedImage::cache_key(self : PackedImage) -> String {
  @format.digest_to_hex(self.footer.manifest_sha256)
}

///|
/// Release the underlying source descriptor (idempotent for FileSource).
pub fn PackedImage::close(self : PackedImage) -> Unit {
  self.source.close()
}

///|
fn format_error_text(error : @format.FormatError) -> String {
  @debug.to_string(error)
}

///|
fn compression_error_text(error : @compression.CompressionError) -> String {
  @debug.to_string(error)
}

///|
fn bytes_equal(a : Bytes, b : Bytes) -> Bool {
  if a.length() != b.length() {
    return false
  }
  let mut index = 0
  while index < a.length() {
    if a[index] != b[index] {
      return false
    }
    index += 1
  }
  true
}

///|
/// Phase 4 legacy tail-carrier heuristic: decide whether the final 256 bytes look
/// like a v2 footer at all. A valid footer always carries both magics; one
/// damaged magic must still be classified as a corrupt packed image rather
/// than bare. Fixed header fields catch a footer whose magic bytes were both
/// overwritten while its layout survived. This helper is used only by the
/// explicit legacy `load_tail_image` API/tests; normal probing and extraction
/// use strict `packed/executable` carrier parsing and never this heuristic.
fn looks_like_footer_candidate(footer_bytes : Bytes) -> Bool {
  let start_magic = bytes_equal(
    footer_bytes[0:8].to_owned(),
    @format.footer_magic_start,
  )
  let end_magic = bytes_equal(
    footer_bytes[248:256].to_owned(),
    @format.footer_magic_end,
  )
  if start_magic || end_magic {
    return true
  }
  let footer_len = footer_bytes[8].to_int() |
    (footer_bytes[9].to_int() << 8)
  let version = footer_bytes[10].to_int() |
    (footer_bytes[11].to_int() << 8)
  let flags = footer_bytes[12].to_int() |
    (footer_bytes[13].to_int() << 8) |
    (footer_bytes[14].to_int() << 16) |
    (footer_bytes[15].to_int() << 24)
  let payload_offset = footer_bytes[16].to_int() |
    (footer_bytes[17].to_int() << 8) |
    (footer_bytes[18].to_int() << 16) |
    (footer_bytes[19].to_int() << 24)
  footer_len == 256 &&
  version == 2 &&
  flags == 0 &&
  payload_offset == 0
}

///|
fn block_contains(block : Bytes, needle : Bytes) -> Bool {
  let limit = block.length() - needle.length()
  if limit < 0 {
    return false
  }
  let mut index = 0
  while index <= limit {
    let mut offset = 0
    while offset < needle.length() && block[index + offset] == needle[offset] {
      offset += 1
    }
    if offset == needle.length() {
      return true
    }
    index += 1
  }
  false
}

///|
/// Detect v2 magic markers anywhere in the source. Used only when the final
/// 256 bytes are not a footer candidate: a packed image that was truncated or
/// had trailing bytes appended must be invalid rather than degrade to bare.
/// This is a Phase 4 tail-carrier aid; strict ELF/Mach-O carriers use their
/// own structural EOF/section checks instead.
fn source_contains_v2_magic(source : &ImageSource) -> Bool {
  let total = source.source_size()
  let chunk_size = 1048576
  // Only the final 1 MiB is inspected. A truncated/appended packed tail keeps
  // its footer or manifest magic within this window, while an arbitrary large
  // bare runtime with incidental string constants earlier is not misread.
  let scan_start : UInt64 = if total > 1048576UL {
    total - 1048576UL
  } else {
    0UL
  }
  let needles : Array[Bytes] = [
    @format.footer_magic_start,
    @format.footer_magic_end,
    @format.manifest_magic,
  ]
  let mut position : UInt64 = scan_start
  while position < total {
    let remaining = total - position
    let want = if remaining < chunk_size.to_uint64() {
      remaining.to_int()
    } else {
      chunk_size
    }
    let block = source.read_at(position, want) catch {
      IoError(_) => return false
      InvalidImage(_) => return false
      CacheError(_) => return false
      BareImage => return false
    }
    for needle in needles {
      if block_contains(block, needle) {
        return true
      }
    }
    if want < 16 {
      break
    }
    if position + want.to_uint64() >= total {
      break
    }
    position = position + want.to_uint64() - 8UL
  }
  false
}

///|
/// Outcome of loading a v2 metadata unit from a carrier. `TailBare` means no
/// v2 image is present in a valid carrier; `TailInvalid` is a damaged or
/// unsupported carrier/image; `TailValid` carries verified footer+manifest
/// bytes (payload bytes are verified separately, while streaming).
pub(all) enum TailLoad {
  TailBare
  TailInvalid(String)
  TailValid(PackedImage)
}

///|
/// Legacy Phase 4 explicit tail-loader API: load and validate footer +
/// manifest from a tail-positioned v2 image using the tail heuristic. This is
/// retained for tests and explicit callers only. Normal probe/extract paths
/// use strict carriers (`probe_source`, `load_carrier_image`, `extract_file`).
/// Payload bytes are not hashed here. Never returns `TailValid` for a damaged
/// footer or manifest.
pub fn load_tail_image(source : &ImageSource) -> TailLoad {
  let total = source.source_size()
  if total < @format.footer_size.to_uint64() {
    return TailBare
  }
  let footer_offset = total - @format.footer_size.to_uint64()
  let footer_bytes = source.read_at(footer_offset, @format.footer_size) catch {
    IoError(message) => return TailInvalid("cannot read footer bytes: \{message}")
    InvalidImage(message) => return TailInvalid("cannot read footer bytes: \{message}")
    CacheError(message) => return TailInvalid("cannot read footer bytes: \{message}")
    BareImage => return TailInvalid("cannot read footer bytes")
  }
  if footer_bytes.length() != @format.footer_size {
    return TailInvalid("footer bytes are truncated")
  }
  if !looks_like_footer_candidate(footer_bytes) {
    if source_contains_v2_magic(source) {
      return TailInvalid(
        "v2 magic bytes are present but the footer is not aligned at EOF (truncated image or trailing bytes)",
      )
    }
    return TailBare
  }
  let decoded_footer = @format.decode_footer(footer_bytes) catch {
    error => return TailInvalid("footer: \{format_error_text(error)}")
  }
  if decoded_footer.image_size > total {
    return TailInvalid("image_size exceeds carrier size")
  }
  let image_start = total - decoded_footer.image_size
  @format.validate_image_extent(decoded_footer, image_start, total) catch {
    error => return TailInvalid("image extent: \{format_error_text(error)}")
  }
  if decoded_footer.manifest_size > @format.manifest_size_limit {
    return TailInvalid("manifest exceeds the format size limit")
  }
  let manifest_size = decoded_footer.manifest_size.to_int()
  if manifest_size < @format.manifest_header_size {
    return TailInvalid("manifest is shorter than its header")
  }
  if decoded_footer.manifest_offset > total - image_start ||
    decoded_footer.manifest_size >
    total - image_start - decoded_footer.manifest_offset {
    return TailInvalid("manifest range exceeds the image")
  }
  let manifest_position = image_start + decoded_footer.manifest_offset
  let manifest_bytes = source.read_at(manifest_position, manifest_size) catch {
    IoError(message) =>
      return TailInvalid("cannot read manifest bytes: \{message}")
    InvalidImage(message) =>
      return TailInvalid("cannot read manifest bytes: \{message}")
    CacheError(message) =>
      return TailInvalid("cannot read manifest bytes: \{message}")
    BareImage => return TailInvalid("cannot read manifest bytes")
  }
  if manifest_bytes.length() != manifest_size {
    return TailInvalid("manifest bytes are truncated")
  }
  let metadata = @format.decode_metadata(footer_bytes, manifest_bytes) catch {
    error => return TailInvalid("metadata: \{format_error_text(error)}")
  }
  let image : PackedImage = {
    source,
    footer: metadata.footer,
    manifest: metadata.manifest,
    image_start,
    image_size: decoded_footer.image_size,
    footer_bytes,
    manifest_bytes,
  }
  TailValid(image)
}

///|
/// Load and validate footer + manifest bytes from an already located image
/// window. The window may be an ELF overlay ending at physical EOF or a
/// Mach-O carrier section that ends before EOF; in both cases the footer is
/// the final 256 bytes of the image window. Payload bytes are not hashed
/// here. Never returns `TailValid` for a damaged footer/manifest or a window
/// whose footer geometry does not match the extent.
fn load_extent_image(
  source : &ImageSource,
  extent : @executable.ImageExtent,
) -> TailLoad {
  let total = source.source_size()
  if extent.image_size < @format.footer_size.to_uint64() {
    return TailInvalid("image is shorter than its footer")
  }
  if extent.image_start > total ||
    extent.image_size > total - extent.image_start {
    return TailInvalid("image extent exceeds carrier size")
  }
  let image_end = extent.image_start + extent.image_size
  let footer_position = image_end - @format.footer_size.to_uint64()
  let footer_bytes = source.read_at(footer_position, @format.footer_size)
  catch {
    IoError(message) => return TailInvalid("cannot read footer bytes: \{message}")
    InvalidImage(message) =>
      return TailInvalid("cannot read footer bytes: \{message}")
    CacheError(message) =>
      return TailInvalid("cannot read footer bytes: \{message}")
    BareImage => return TailInvalid("cannot read footer bytes")
  }
  if footer_bytes.length() != @format.footer_size {
    return TailInvalid("footer bytes are truncated")
  }
  let decoded_footer = @format.decode_footer(footer_bytes) catch {
    error => return TailInvalid("footer: \{format_error_text(error)}")
  }
  if decoded_footer.image_size != extent.image_size {
    return TailInvalid("footer image_size does not match the carrier image window")
  }
  @format.validate_image_extent(decoded_footer, extent.image_start, image_end)
  catch {
    error => return TailInvalid("image extent: \{format_error_text(error)}")
  }
  if decoded_footer.manifest_size > @format.manifest_size_limit {
    return TailInvalid("manifest exceeds the format size limit")
  }
  let manifest_size = decoded_footer.manifest_size.to_int()
  if manifest_size < @format.manifest_header_size {
    return TailInvalid("manifest is shorter than its header")
  }
  if decoded_footer.manifest_offset > extent.image_size ||
    decoded_footer.manifest_size >
    extent.image_size - decoded_footer.manifest_offset {
    return TailInvalid("manifest range exceeds the image")
  }
  let manifest_position = extent.image_start + decoded_footer.manifest_offset
  let manifest_bytes = source.read_at(manifest_position, manifest_size) catch {
    IoError(message) =>
      return TailInvalid("cannot read manifest bytes: \{message}")
    InvalidImage(message) =>
      return TailInvalid("cannot read manifest bytes: \{message}")
    CacheError(message) =>
      return TailInvalid("cannot read manifest bytes: \{message}")
    BareImage => return TailInvalid("cannot read manifest bytes")
  }
  if manifest_bytes.length() != manifest_size {
    return TailInvalid("manifest bytes are truncated")
  }
  let metadata = @format.decode_metadata(footer_bytes, manifest_bytes) catch {
    error => return TailInvalid("metadata: \{format_error_text(error)}")
  }
  let image : PackedImage = {
    source,
    footer: metadata.footer,
    manifest: metadata.manifest,
    image_start: extent.image_start,
    image_size: extent.image_size,
    footer_bytes,
    manifest_bytes,
  }
  TailValid(image)
}

///|
/// Strict carrier loader: parse the executable structure, require the footer
/// and image extent to match the carrier geometry (ELF logical EOF overlay or
/// exact Mach-O `__EMOON,__packed` section), then read and verify footer +
/// manifest hashes. Payload bytes are verified later during extraction or by
/// `verify_carrier`; use `probe_source`/`probe_file` for full verification
/// including the global payload hash.
pub fn load_carrier_image(source : &ImageSource) -> TailLoad {
  let adapter = ImageSourceAdapter::new(source)
  let byte_source : &@executable.ByteSource = adapter
  match @executable.locate_carrier(byte_source) {
    @executable.CarrierProbe::Bare => TailBare
    @executable.CarrierProbe::Invalid(message) => TailInvalid(message)
    @executable.CarrierProbe::Valid(extent) =>
      load_extent_image(source, extent)
  }
}

///|
fn hash_source_range(
  source : &ImageSource,
  start : UInt64,
  size : UInt64,
  hasher : @compression.Sha256,
) -> Unit raise ExtractError {
  let block_size = 1048576
  let mut completed : UInt64 = 0UL
  while completed < size {
    let remaining = size - completed
    let want = if remaining < block_size.to_uint64() {
      remaining.to_int()
    } else {
      block_size
    }
    let block = source.read_at(start + completed, want)
    if block.length() != want {
      raise InvalidImage("short read while hashing carrier")
    }
    hasher.update(block) catch {
      _ => raise InvalidImage("carrier hash update failed")
    }
    completed = completed + want.to_uint64()
  }
}

///|
fn digest_matches(actual : Bytes, expected : Bytes) -> Bool {
  if actual.length() != 32 || expected.length() != 32 {
    return false
  }
  let mut diff = 0
  let mut index = 0
  while index < 32 {
    diff = diff |
      (actual[index].to_int() ^ expected[index].to_int())
    index += 1
  }
  diff == 0
}

///|
/// Re-read and verify the carrier's footer hash, manifest hash, and streaming
/// global payload hash from the source. Used by probes, warm-cache returns,
/// and raced-publication adoption so damaged packed data is never masked by
/// cache contents.
pub fn verify_carrier(image : PackedImage) -> Unit raise ExtractError {
  let total = image.source.source_size()
  if image.image_size < @format.footer_size.to_uint64() ||
    image.image_start > total ||
    image.image_size > total - image.image_start {
    raise InvalidImage("carrier image extent is outside the source")
  }
  let footer_position = image.image_start + image.image_size -
    @format.footer_size.to_uint64()
  let footer_again = image.source.read_at(footer_position, @format.footer_size)
  if footer_again.length() != @format.footer_size {
    raise InvalidImage("carrier footer read is truncated")
  }
  let footer_hash = @format.sha256_bytes(
    footer_again[0:@format.footer_hashed_size]
  )
  if !digest_matches(footer_hash, image.footer.footer_sha256) {
    raise InvalidImage("carrier footer SHA-256 mismatch")
  }
  let footer_view = @format.decode_footer(footer_again) catch {
    error => raise InvalidImage("carrier footer: \{format_error_text(error)}")
  }
  if footer_view.manifest_size != image.footer.manifest_size ||
    footer_view.payload_size != image.footer.payload_size ||
    footer_view.image_size != image.footer.image_size ||
    footer_view.manifest_offset != image.footer.manifest_offset ||
    footer_view.manifest_sha256 != image.footer.manifest_sha256 ||
    footer_view.payload_sha256 != image.footer.payload_sha256 {
    raise InvalidImage("carrier footer changed since load")
  }
  let manifest_position = image.image_start + image.footer.manifest_offset
  let manifest_size = image.footer.manifest_size.to_int()
  let manifest_again = image.source.read_at(manifest_position, manifest_size)
  if manifest_again.length() != manifest_size {
    raise InvalidImage("carrier manifest read is truncated")
  }
  let manifest_hash = @format.sha256_bytes(manifest_again)
  if !digest_matches(manifest_hash, image.footer.manifest_sha256) {
    raise InvalidImage("carrier manifest SHA-256 mismatch")
  }
  let payload_position = image.image_start + image.footer.payload_offset
  let hasher = @compression.Sha256::new()
  hash_source_range(
    image.source,
    payload_position,
    image.footer.payload_size,
    hasher,
  )
  let payload_hash = hasher.finalize() catch {
    _ => raise InvalidImage("carrier payload hash finalization failed")
  }
  if !digest_matches(payload_hash, image.footer.payload_sha256) {
    raise InvalidImage("carrier payload SHA-256 mismatch")
  }
}

///|
/// Strictly probe a source. ELF64 and Mach-O arm64 are structurally parsed by
/// `packed/executable`; a v2 image is accepted only from the exact ELF
/// overlay (`image_start == logical EOF`) or the exact Mach-O
/// `__EMOON,__packed` section. `Valid` is returned only when footer, manifest,
/// and the global payload hash all verify. Corrupt or unsupported carriers
/// never degrade to `Bare`.
pub fn probe_source(source : &ImageSource) -> ProbeResult {
  let adapter = ImageSourceAdapter::new(source)
  let byte_source : &@executable.ByteSource = adapter
  match @executable.probe_carrier(byte_source) {
    @executable.CarrierProbe::Bare => Bare
    @executable.CarrierProbe::Invalid(message) => Invalid(message)
    @executable.CarrierProbe::Valid(_extent) => Valid
  }
}

///|
/// Probe a packed file on disk without extracting. Bare, invalid, and valid
/// are distinct; a damaged packed image is never reported as bare.
pub fn probe_file(path : String) -> ProbeResult {
  let source = FileSource::open(path) catch {
    IoError(message) => return Invalid("cannot open packed image: \{message}")
    InvalidImage(message) => return Invalid("cannot open packed image: \{message}")
    CacheError(message) => return Invalid("cannot open packed image: \{message}")
    BareImage => return Invalid("cannot open packed image")
  }
  let trait_source : &ImageSource = source
  let result = probe_source(trait_source)
  trait_source.close()
  source.inner.close()
  result
}
