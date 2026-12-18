///|
/// Independent in-test fixture builders. These bytes are derived from the
/// ELF64/Mach-O on-disk layouts and the v2 format API; the carrier parser is
/// never used to construct an expected fixture.
priv struct ExImageFixture {
  bytes : Bytes
  payload_start : Int
  manifest_start : Int
  footer_start : Int
}

///|
fn ex_concat(parts : Array[Bytes]) -> Bytes {
  let out : Array[Byte] = []
  for part in parts {
    for byte in part {
      out.push(byte)
    }
  }
  Bytes::from_array(out)
}

///|
fn ex_patch_u8(data : Bytes, offset : Int, value : Int) -> Bytes {
  let arr = data.to_array()
  arr[offset] = value.to_byte()
  Bytes::from_array(arr)
}

///|
fn ex_patch_u16(data : Bytes, offset : Int, value : UInt32) -> Bytes {
  let arr = data.to_array()
  let mut i = 0
  while i < 2 {
    arr[offset + i] = ((value >> (i * 8)) & 0xFFU).to_byte()
    i += 1
  }
  Bytes::from_array(arr)
}

///|
fn ex_patch_u32(data : Bytes, offset : Int, value : UInt32) -> Bytes {
  let arr = data.to_array()
  let mut i = 0
  while i < 4 {
    arr[offset + i] = ((value >> (i * 8)) & 0xFFU).to_byte()
    i += 1
  }
  Bytes::from_array(arr)
}

///|
fn ex_patch_u64(data : Bytes, offset : Int, value : UInt64) -> Bytes {
  let arr = data.to_array()
  let mut i = 0
  while i < 8 {
    arr[offset + i] = ((value >> (i * 8)) & 0xFFUL).to_byte()
    i += 1
  }
  Bytes::from_array(arr)
}

///|
fn ex_patch_bytes(data : Bytes, offset : Int, replacement : Bytes) -> Bytes {
  let arr = data.to_array()
  let mut i = 0
  while i < replacement.length() {
    arr[offset + i] = replacement[i]
    i += 1
  }
  Bytes::from_array(arr)
}

///|
fn ex_put_u16(arr : Array[Byte], offset : Int, value : UInt32) -> Unit {
  let mut i = 0
  while i < 2 {
    arr[offset + i] = ((value >> (i * 8)) & 0xFFU).to_byte()
    i += 1
  }
}

///|
fn ex_put_u32(arr : Array[Byte], offset : Int, value : UInt32) -> Unit {
  let mut i = 0
  while i < 4 {
    arr[offset + i] = ((value >> (i * 8)) & 0xFFU).to_byte()
    i += 1
  }
}

///|
fn ex_put_u64(arr : Array[Byte], offset : Int, value : UInt64) -> Unit {
  let mut i = 0
  while i < 8 {
    arr[offset + i] = ((value >> (i * 8)) & 0xFFUL).to_byte()
    i += 1
  }
}

///|
fn ex_put_bytes(arr : Array[Byte], offset : Int, data : Bytes) -> Unit {
  let mut i = 0
  while i < data.length() {
    arr[offset + i] = data[i]
    i += 1
  }
}

///|
fn ex_put_fixed_name(arr : Array[Byte], offset : Int, name : Bytes) -> Unit {
  ex_put_bytes(arr, offset, name)
}

///|
/// Minimal valid v2 image: one stored regular file, one chunk, one entry.
fn ex_build_v2_image() -> ExImageFixture {
  let plaintext : Bytes = b"hello packed v2 carrier payload\n"
  let digest = @format.sha256_bytes(plaintext)
  let chunk = @format.Chunk::new(
    codec=@format.Store,
    stored_offset=0UL,
    stored_length=plaintext.length().to_uint64(),
    plaintext_length=plaintext.length().reinterpret_as_uint(),
    plaintext_sha256=digest,
    stored_sha256=digest,
  )
  let entry = @format.Entry::new(
    path="hello.txt",
    executable=false,
    plaintext_size=plaintext.length().to_uint64(),
    plaintext_sha256=digest,
    first_chunk=0UL,
    chunk_count=1UL,
  )
  let manifest = @format.Manifest::new(entries=[entry], chunks=[chunk])
  let metadata = @format.encode_metadata(manifest, digest) catch {
    error => abort("fixture metadata encode failed: \{@debug.to_string(error)}")
  }
  let bytes = ex_concat([
    plaintext,
    metadata.manifest_bytes,
    metadata.footer_bytes,
  ])
  {
    bytes,
    payload_start: 0,
    manifest_start: plaintext.length(),
    footer_start: plaintext.length() + metadata.manifest_bytes.length(),
  }
}

///|
/// Synthetic ELF64 (ET_EXEC, EM_X86_64) with a 64-byte header at 0, two
/// program headers at 64..176 (PT_LOAD covering the whole file and a zero-size
/// PT_GNU_STACK), `.text` at 176..208, `.shstrtab` at 208..230, a NOBITS
/// `.bss` with a memory size extending past EOF, and four section headers at
/// 232..488. Its ELF logical EOF is exactly 488.
fn build_elf64() -> Bytes {
  let file_size = 488
  let arr = Bytes::make(file_size, b'\x00').to_array()
  ex_put_bytes(
    arr,
    0,
    b"\x7fELF\x02\x01\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00",
  )
  // ELF header.
  ex_put_u16(arr, 16, 2U) // e_type = ET_EXEC
  ex_put_u16(arr, 18, 62U) // e_machine = EM_X86_64
  ex_put_u32(arr, 20, 1U) // e_version = EV_CURRENT
  ex_put_u64(arr, 24, 0x401000UL) // e_entry
  ex_put_u64(arr, 32, 64UL) // e_phoff
  ex_put_u64(arr, 40, 232UL) // e_shoff
  ex_put_u32(arr, 48, 0U) // e_flags
  ex_put_u16(arr, 52, 64U) // e_ehsize
  ex_put_u16(arr, 54, 56U) // e_phentsize
  ex_put_u16(arr, 56, 2U) // e_phnum
  ex_put_u16(arr, 58, 64U) // e_shentsize
  ex_put_u16(arr, 60, 4U) // e_shnum
  ex_put_u16(arr, 62, 3U) // e_shstrndx
  // Program header 0: PT_LOAD covering [0, 488), memory includes .bss.
  ex_put_u32(arr, 64, 1U) // p_type = PT_LOAD
  ex_put_u32(arr, 68, 5U) // p_flags = R|X
  ex_put_u64(arr, 72, 0UL) // p_offset
  ex_put_u64(arr, 80, 0x400000UL) // p_vaddr
  ex_put_u64(arr, 88, 0UL) // p_paddr
  ex_put_u64(arr, 96, 488UL) // p_filesz
  ex_put_u64(arr, 104, 488UL + 4096UL) // p_memsz
  ex_put_u64(arr, 112, 0x1000UL) // p_align
  // Program header 1: zero-size PT_GNU_STACK.
  ex_put_u32(arr, 120, 0x6474e551U)
  ex_put_u32(arr, 124, 6U)
  ex_put_u64(arr, 128, 0UL)
  ex_put_u64(arr, 144, 0UL)
  ex_put_u64(arr, 152, 0UL)
  ex_put_u64(arr, 160, 0UL)
  ex_put_u64(arr, 168, 16UL)
  // .text bytes.
  let text : Bytes = b"\x90\x90\xc3\x00ELF64-TEST-CODE-0123456789"
  ex_put_bytes(arr, 176, text)
  // .shstrtab: "\0.text\0.bss\0.shstrtab\0" (22 bytes).
  let shstrtab : Bytes = b"\x00.text\x00.bss\x00.shstrtab\x00"
  ex_put_bytes(arr, 208, shstrtab)
  // Section header 1: .text (SHT_PROGBITS).
  let s1 = 232 + 64
  ex_put_u32(arr, s1, 1U) // sh_name
  ex_put_u32(arr, s1 + 4, 1U) // sh_type = SHT_PROGBITS
  ex_put_u64(arr, s1 + 8, 0x6UL) // sh_flags = ALLOC|EXECINSTR
  ex_put_u64(arr, s1 + 16, 0x401000UL) // sh_addr
  ex_put_u64(arr, s1 + 24, 176UL) // sh_offset
  ex_put_u64(arr, s1 + 32, 32UL) // sh_size
  ex_put_u64(arr, s1 + 48, 16UL) // sh_addralign
  // Section header 2: .bss (SHT_NOBITS; sh_offset + sh_size > EOF is legal).
  let s2 = 232 + 128
  ex_put_u32(arr, s2, 7U)
  ex_put_u32(arr, s2 + 4, 8U) // sh_type = SHT_NOBITS
  ex_put_u64(arr, s2 + 8, 0x3UL)
  ex_put_u64(arr, s2 + 16, 0x402000UL)
  ex_put_u64(arr, s2 + 24, 208UL)
  ex_put_u64(arr, s2 + 32, 4096UL)
  ex_put_u64(arr, s2 + 48, 16UL)
  // Section header 3: .shstrtab (SHT_STRTAB).
  let s3 = 232 + 192
  ex_put_u32(arr, s3, 12U)
  ex_put_u32(arr, s3 + 4, 3U)
  ex_put_u64(arr, s3 + 24, 208UL)
  ex_put_u64(arr, s3 + 32, 22UL)
  ex_put_u64(arr, s3 + 48, 1UL)
  Bytes::from_array(arr)
}

///|
priv struct ExMachFixture {
  bytes : Bytes
  file_size : Int
  text_cmd : Int
  emoon_cmd : Int
  linkedit_cmd : Int
  text_section : Int
  emoon_section : Int
  image_start : Int
  image_size : Int
}

///|
fn ex_write_segment(
  arr : Array[Byte],
  command : Int,
  name : Bytes,
  vmaddr : UInt64,
  vmsize : UInt64,
  fileoff : UInt64,
  filesize : UInt64,
  nsects : UInt32,
  flags : UInt32,
  maxprot : UInt32,
  initprot : UInt32,
) -> Unit {
  let size = 72 + nsects.reinterpret_as_int() * 80
  ex_put_u32(arr, command, 0x19U)
  ex_put_u32(arr, command + 4, size.reinterpret_as_uint())
  ex_put_fixed_name(arr, command + 8, name)
  ex_put_u64(arr, command + 24, vmaddr)
  ex_put_u64(arr, command + 32, vmsize)
  ex_put_u64(arr, command + 40, fileoff)
  ex_put_u64(arr, command + 48, filesize)
  ex_put_u32(arr, command + 56, maxprot)
  ex_put_u32(arr, command + 60, initprot)
  ex_put_u32(arr, command + 64, nsects)
  ex_put_u32(arr, command + 68, flags)
}

///|
fn ex_write_section(
  arr : Array[Byte],
  section : Int,
  sectname : Bytes,
  segname : Bytes,
  addr : UInt64,
  size : UInt64,
  offset : UInt32,
  flags : UInt32,
) -> Unit {
  ex_put_fixed_name(arr, section, sectname)
  ex_put_fixed_name(arr, section + 16, segname)
  ex_put_u64(arr, section + 32, addr)
  ex_put_u64(arr, section + 40, size)
  ex_put_u32(arr, section + 48, offset)
  ex_put_u32(arr, section + 52, 2U) // align
  ex_put_u32(arr, section + 64, flags)
}

///|
/// Minimal structurally valid thin arm64 Mach-O executable (MH_EXECUTE) with
/// only one LC_SEGMENT_64 (`__TEXT`) covering [0,200) and one regular __text
/// section at 184..200. No __EMOON segment or section is present.
fn build_macho_bare() -> Bytes {
  let file_size = 200
  let arr = Bytes::make(file_size, b'\x00').to_array()
  ex_put_u32(arr, 0, 0xfeedfacfU)
  ex_put_u32(arr, 4, 0x0100000cU) // CPU_TYPE_ARM64
  ex_put_u32(arr, 8, 0U) // CPU_SUBTYPE_ARM64_ALL
  ex_put_u32(arr, 12, 2U) // MH_EXECUTE
  ex_put_u32(arr, 16, 1U) // ncmds
  ex_put_u32(arr, 20, 152U) // sizeofcmds
  ex_put_u32(arr, 24, 0U) // flags
  ex_put_u32(arr, 28, 0U) // reserved
  ex_write_segment(
    arr,
    32,
    b"__TEXT",
    0x100000000UL,
    0x4000UL,
    0UL,
    200UL,
    1U,
    0U,
    5U,
    5U,
  )
  ex_write_section(
    arr,
    104,
    b"__text",
    b"__TEXT",
    0x100000000UL + 184UL,
    16UL,
    184U,
    0x80000400U,
  )
  Bytes::from_array(arr)
}

///|
/// Realistic linker-like thin arm64 Mach-O packed carrier layout:
///   __TEXT      [0, 0x4000)                 __text section at 408
///   __EMOON     [0x4000, 0x4000+roundup)    __packed section at 0x4000
///   __LINKEDIT  [after __EMOON, EOF)        64 zero bytes
/// The __EMOON segment filesize is page-rounded like ld64 `-sectcreate`, so
/// page padding after the section is legitimate; the section itself contains
/// exactly `image` bytes and its size must equal footer.image_size.
fn build_macho_packed(image : Bytes) -> ExMachFixture {
  let page = 0x4000
  let emoon_filesize = (image.length() + page - 1) / page * page
  let linkedit_fileoff = page + emoon_filesize
  let file_size = linkedit_fileoff + 64
  let arr = Bytes::make(file_size, b'\x00').to_array()
  let text_cmd = 32
  let emoon_cmd = 184
  let linkedit_cmd = 336
  let header_end = 408
  let text_section = text_cmd + 72
  let emoon_section = emoon_cmd + 72
  let vmaddr_text : UInt64 = 0x100000000UL
  let vmaddr_emoon : UInt64 = vmaddr_text + page.to_uint64()
  let vmaddr_linkedit : UInt64 = vmaddr_emoon +
    emoon_filesize.to_uint64()
  ex_put_u32(arr, 0, 0xfeedfacfU)
  ex_put_u32(arr, 4, 0x0100000cU)
  ex_put_u32(arr, 8, 0U)
  ex_put_u32(arr, 12, 2U)
  ex_put_u32(arr, 16, 3U) // ncmds
  ex_put_u32(arr, 20, 376U) // sizeofcmds = 152 + 152 + 72
  ex_write_segment(
    arr,
    text_cmd,
    b"__TEXT",
    vmaddr_text,
    page.to_uint64(),
    0UL,
    page.to_uint64(),
    1U,
    0U,
    5U,
    5U,
  )
  ex_write_section(
    arr,
    text_section,
    b"__text",
    b"__TEXT",
    vmaddr_text + header_end.to_uint64(),
    16UL,
    header_end.reinterpret_as_uint(),
    0x80000400U,
  )
  ex_write_segment(
    arr,
    emoon_cmd,
    b"__EMOON",
    vmaddr_emoon,
    emoon_filesize.to_uint64(),
    page.to_uint64(),
    emoon_filesize.to_uint64(),
    1U,
    4U, // SG_NORELOC, as emitted by ld64 for -sectcreate
    3U,
    0U,
  )
  ex_write_section(
    arr,
    emoon_section,
    b"__packed",
    b"__EMOON",
    vmaddr_emoon,
    image.length().to_uint64(),
    page.reinterpret_as_uint(),
    0U,
  )
  ex_write_segment(
    arr,
    linkedit_cmd,
    b"__LINKEDIT",
    vmaddr_linkedit,
    page.to_uint64(),
    linkedit_fileoff.to_uint64(),
    64UL,
    0U,
    0U,
    1U,
    1U,
  )
  ex_put_bytes(arr, page, image)
  {
    bytes: Bytes::from_array(arr),
    file_size,
    text_cmd,
    emoon_cmd,
    linkedit_cmd,
    text_section,
    emoon_section,
    image_start: page,
    image_size: image.length(),
  }
}

///|
/// Same page-rounded layout, but the __EMOON segment declares two identical
/// __packed sections (a duplicate-carrier-section malformed fixture).
fn build_macho_duplicate_packed_section(image : Bytes) -> Bytes {
  let page = 0x4000
  let emoon_filesize = (image.length() + page - 1) / page * page
  let linkedit_fileoff = page + emoon_filesize
  let file_size = linkedit_fileoff + 64
  let arr = Bytes::make(file_size, b'\x00').to_array()
  let text_cmd = 32
  let emoon_cmd = 184
  let linkedit_cmd = 416
  let header_end = 488
  let vmaddr_text : UInt64 = 0x100000000UL
  let vmaddr_emoon : UInt64 = vmaddr_text + page.to_uint64()
  let vmaddr_linkedit : UInt64 = vmaddr_emoon +
    emoon_filesize.to_uint64()
  ex_put_u32(arr, 0, 0xfeedfacfU)
  ex_put_u32(arr, 4, 0x0100000cU)
  ex_put_u32(arr, 8, 0U)
  ex_put_u32(arr, 12, 2U)
  ex_put_u32(arr, 16, 3U)
  ex_put_u32(arr, 20, 456U) // 152 + 232 + 72
  ex_write_segment(
    arr,
    text_cmd,
    b"__TEXT",
    vmaddr_text,
    page.to_uint64(),
    0UL,
    page.to_uint64(),
    1U,
    0U,
    5U,
    5U,
  )
  ex_write_section(
    arr,
    text_cmd + 72,
    b"__text",
    b"__TEXT",
    vmaddr_text + header_end.to_uint64(),
    16UL,
    header_end.reinterpret_as_uint(),
    0x80000400U,
  )
  ex_write_segment(
    arr,
    emoon_cmd,
    b"__EMOON",
    vmaddr_emoon,
    emoon_filesize.to_uint64(),
    page.to_uint64(),
    emoon_filesize.to_uint64(),
    2U,
    4U,
    3U,
    0U,
  )
  ex_write_section(
    arr,
    emoon_cmd + 72,
    b"__packed",
    b"__EMOON",
    vmaddr_emoon,
    image.length().to_uint64(),
    page.reinterpret_as_uint(),
    0U,
  )
  ex_write_section(
    arr,
    emoon_cmd + 152,
    b"__packed",
    b"__EMOON",
    vmaddr_emoon,
    image.length().to_uint64(),
    page.reinterpret_as_uint(),
    0U,
  )
  ex_write_segment(
    arr,
    linkedit_cmd,
    b"__LINKEDIT",
    vmaddr_linkedit,
    page.to_uint64(),
    linkedit_fileoff.to_uint64(),
    64UL,
    0U,
    0U,
    1U,
    1U,
  )
  ex_put_bytes(arr, page, image)
  Bytes::from_array(arr)
}

///|
priv struct ExTestSource {
  data : Bytes
}

///|
impl ByteSource for ExTestSource with byte_size(self) -> UInt64 {
  self.data.length().to_uint64()
}

///|
impl ByteSource for ExTestSource with read_bytes_at(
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
fn ex_locate(data : Bytes) -> CarrierProbe {
  let source : ExTestSource = { data, }
  let byte_source : &ByteSource = source
  locate_carrier(byte_source)
}

///|
fn ex_probe(data : Bytes) -> CarrierProbe {
  let source : ExTestSource = { data, }
  let byte_source : &ByteSource = source
  probe_carrier(byte_source)
}

///|
fn ex_probe_elf(data : Bytes) -> CarrierProbe {
  let source : ExTestSource = { data, }
  let byte_source : &ByteSource = source
  probe_elf64(byte_source)
}

///|
fn ex_probe_macho(data : Bytes) -> CarrierProbe {
  let source : ExTestSource = { data, }
  let byte_source : &ByteSource = source
  probe_macho_arm64(byte_source)
}

///|
fn expect_probe_bare(result : CarrierProbe, label : String) -> Unit raise {
  match result {
    CarrierProbe::Bare => ()
    _ => abort(label + ": expected Bare, got " + @debug.to_string(result))
  }
}

///|
fn expect_probe_invalid(result : CarrierProbe, label : String) -> Unit raise {
  match result {
    CarrierProbe::Invalid(_) => ()
    _ => abort(label + ": expected Invalid, got " + @debug.to_string(result))
  }
}

///|
fn expect_probe_valid(
  result : CarrierProbe,
  label : String,
) -> ImageExtent raise {
  match result {
    CarrierProbe::Valid(extent) => extent
    _ => abort(label + ": expected Valid, got " + @debug.to_string(result))
  }
}
