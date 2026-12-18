///|
/// ELF64 geometry constants.
let elf_header_size : Int = 64

///|
let elf_phdr_size : Int = 56

///|
let elf_shdr_size : Int = 64

///|
/// Both ELF program and section header tables use 16-bit counts, so their
/// maximum sizes fit in 4 MiB. Larger reads are rejected before allocation.
let max_elf_table_bytes : Int = 4194304

///|
let elf_et_exec : UInt16 = 2U.to_uint16()

///|
let elf_et_dyn : UInt16 = 3U.to_uint16()

///|
let elf_em_x86_64 : UInt16 = 62U.to_uint16()

///|
let elf_em_aarch64 : UInt16 = 183U.to_uint16()

///|
let elf_pt_load : UInt32 = 1U

///|
let elf_sht_null : UInt32 = 0U

///|
let elf_sht_strtab : UInt32 = 3U

///|
let elf_sht_nobits : UInt32 = 8U

///|
/// Structural ELF64 runtime parser shared by the v2 carrier probe and the
/// read-only legacy v1 probe. Returns the ELF logical EOF (largest file
/// extent claimed by the header, tables, segments, and file-backed sections)
/// for a structurally valid, supported ELF64 runtime, regardless of whether
/// bytes are appended after it.
fn elf64_logical_eof(source : &ByteSource) -> UInt64 raise CarrierParseError {
  let file_size = source.byte_size()
  if file_size < elf_header_size.to_uint64() {
    raise CarrierParseError("file is shorter than the ELF64 header")
  }
  let header = read_source_exact(source, 0UL, elf_header_size)
  if header[0].to_int() != 0x7f ||
    header[1].to_int() != 0x45 ||
    header[2].to_int() != 0x4c ||
    header[3].to_int() != 0x46 {
    raise CarrierParseError("e_ident magic is not ELF")
  }
  if header[4].to_int() != 2 {
    raise CarrierParseError("unsupported ELF class (only ELF64 is supported)")
  }
  if header[5].to_int() != 1 {
    raise CarrierParseError(
      "unsupported ELF data encoding (only little-endian is supported)",
    )
  }
  if header[6].to_int() != 1 {
    raise CarrierParseError("e_ident version is not EV_CURRENT")
  }
  let osabi = header[7].to_int()
  if osabi != 0 && osabi != 3 {
    raise CarrierParseError("unsupported ELF OS ABI")
  }
  if header[8].to_int() != 0 {
    raise CarrierParseError("ELF ABI version is not zero")
  }
  let mut pad_index = 9
  while pad_index < 16 {
    if header[pad_index].to_int() != 0 {
      raise CarrierParseError("ELF identification padding is not zero")
    }
    pad_index += 1
  }
  let e_type = read_u16_le(header, 16)
  if e_type != elf_et_exec && e_type != elf_et_dyn {
    raise CarrierParseError(
      "unsupported ELF type (only executable/ET_DYN PIE runtimes are supported)",
    )
  }
  let e_machine = read_u16_le(header, 18)
  if e_machine != elf_em_x86_64 && e_machine != elf_em_aarch64 {
    raise CarrierParseError(
      "unsupported ELF machine (only x86_64 and aarch64 Linux runtimes are supported)",
    )
  }
  if read_u32_le(header, 20) != 1U {
    raise CarrierParseError("e_version is not EV_CURRENT")
  }
  let e_ehsize = read_u16_le(header, 52).to_int()
  if e_ehsize != elf_header_size {
    raise CarrierParseError("e_ehsize does not match the ELF64 header size")
  }
  let e_phoff = read_u64_le(header, 32)
  let e_shoff = read_u64_le(header, 40)
  let e_phentsize = read_u16_le(header, 54).to_int()
  let e_phnum = read_u16_le(header, 56).to_int()
  let e_shentsize = read_u16_le(header, 58).to_int()
  let e_shnum = read_u16_le(header, 60).to_int()
  let e_shstrndx = read_u16_le(header, 62).to_int()

  // The header itself occupies file bytes [0, 64).
  let mut logical_eof : UInt64 = elf_header_size.to_uint64()

  // Program header table: reject extended numbering and wrong entry sizes.
  if e_phnum == 0 || e_phnum == 0xffff {
    raise CarrierParseError(
      "unsupported ELF program header count (zero or extended numbering)",
    )
  }
  if e_phentsize != elf_phdr_size {
    raise CarrierParseError("e_phentsize does not match the ELF64 program header size")
  }
  if e_phoff < elf_header_size.to_uint64() {
    raise CarrierParseError("program header table overlaps the ELF header")
  }
  let ph_table_bytes = match
    checked_mul_u64(e_phnum.to_uint64(), elf_phdr_size.to_uint64()) {
    Some(value) => value
    None => raise CarrierParseError("program header table size overflows")
  }
  if ph_table_bytes > max_elf_table_bytes.to_uint64() {
    raise CarrierParseError("program header table exceeds the supported limit")
  }
  let ph_end = match checked_add_u64(e_phoff, ph_table_bytes) {
    Some(value) => value
    None => raise CarrierParseError("program header table end overflows")
  }
  if ph_end > file_size {
    raise CarrierParseError("program header table is truncated or out of file bounds")
  }
  if ph_end > logical_eof {
    logical_eof = ph_end
  }
  let ph_table = read_source_exact(source, e_phoff, ph_table_bytes.to_int())

  let mut load_segment_count = 0
  let mut ph_index = 0
  while ph_index < e_phnum {
    let base = ph_index * elf_phdr_size
    let p_type = read_u32_le(ph_table, base)
    let p_offset = read_u64_le(ph_table, base + 8)
    let p_filesz = read_u64_le(ph_table, base + 32)
    let p_memsz = read_u64_le(ph_table, base + 40)
    if p_offset > file_size {
      raise CarrierParseError("program header offset lies beyond the file")
    }
    let segment_end = match checked_add_u64(p_offset, p_filesz) {
      Some(value) => value
      None => raise CarrierParseError("program header file extent overflows")
    }
    if segment_end > file_size {
      raise CarrierParseError("program segment file extent exceeds the file")
    }
    if p_filesz > 0UL && segment_end > logical_eof {
      logical_eof = segment_end
    }
    if p_type == elf_pt_load {
      load_segment_count += 1
      if p_filesz > p_memsz {
        raise CarrierParseError("PT_LOAD p_filesz exceeds p_memsz")
      }
    }
    ph_index += 1
  }
  if load_segment_count == 0 {
    raise CarrierParseError("ELF runtime has no PT_LOAD segment")
  }

  // Section header table: absent (shoff == 0, shnum == 0) is allowed, but
  // extended numbering is rejected because its counts live in section 0.
  let mut sh_table : Bytes = Bytes::make(0, b'\x00')
  if e_shoff == 0UL {
    if e_shnum != 0 || e_shstrndx != 0 {
      raise CarrierParseError(
        "section header offset is zero but section count or string table index is nonzero",
      )
    }
    if e_shentsize != 0 && e_shentsize != elf_shdr_size {
      raise CarrierParseError("invalid e_shentsize for an ELF without sections")
    }
  } else {
    if e_shnum == 0 {
      raise CarrierParseError(
        "e_shnum zero with nonzero e_shoff (extended numbering is unsupported)",
      )
    }
    if e_shentsize != elf_shdr_size {
      raise CarrierParseError("e_shentsize does not match the ELF64 section header size")
    }
    if e_shstrndx == 0xffff {
      raise CarrierParseError("extended section string table index is unsupported")
    }
    if e_shstrndx >= e_shnum {
      raise CarrierParseError("e_shstrndx is outside the section header table")
    }
    if e_shoff < elf_header_size.to_uint64() {
      raise CarrierParseError("section header table overlaps the ELF header")
    }
    let sh_table_bytes = match
      checked_mul_u64(e_shnum.to_uint64(), elf_shdr_size.to_uint64()) {
      Some(value) => value
      None => raise CarrierParseError("section header table size overflows")
    }
    if sh_table_bytes > max_elf_table_bytes.to_uint64() {
      raise CarrierParseError("section header table exceeds the supported limit")
    }
    let sh_end = match checked_add_u64(e_shoff, sh_table_bytes) {
      Some(value) => value
      None => raise CarrierParseError("section header table end overflows")
    }
    if sh_end > file_size {
      raise CarrierParseError("section header table is truncated or out of file bounds")
    }
    if sh_end > logical_eof {
      logical_eof = sh_end
    }
    sh_table = read_source_exact(source, e_shoff, sh_table_bytes.to_int())
    let mut sh_index = 0
    while sh_index < e_shnum {
      let base = sh_index * elf_shdr_size
      if sh_index == 0 {
        // The undefined section header is all zeroes in a canonical ELF.
        let mut byte_index = 0
        while byte_index < elf_shdr_size {
          if sh_table[base + byte_index].to_int() != 0 {
            raise CarrierParseError("section header zero is not an all-zero SHT_NULL entry")
          }
          byte_index += 1
        }
      } else {
        let sh_type = read_u32_le(sh_table, base + 4)
        let sh_offset = read_u64_le(sh_table, base + 24)
        let sh_size = read_u64_le(sh_table, base + 32)
        if sh_type == elf_sht_null {
          raise CarrierParseError("nonzero section header has SHT_NULL type")
        }
        if sh_offset > file_size {
          raise CarrierParseError("section offset lies beyond the file")
        }
        if sh_type != elf_sht_nobits {
          let section_end = match checked_add_u64(sh_offset, sh_size) {
            Some(value) => value
            None => raise CarrierParseError("section file extent overflows")
          }
          if section_end > file_size {
            raise CarrierParseError("section file extent exceeds the file")
          }
          // SHT_NOBITS occupies no file bytes; every other type contributes
          // its file-backed extent to the ELF logical EOF.
          if sh_size > 0UL && section_end > logical_eof {
            logical_eof = section_end
          }
        }
      }
      sh_index += 1
    }

    // Validate every section name against a bounded slice of shstrtab. The
    // string table can be large, so it is never loaded wholesale.
    if e_shstrndx != 0 {
      let str_base = e_shstrndx * elf_shdr_size
      let str_type = read_u32_le(sh_table, str_base + 4)
      let str_offset = read_u64_le(sh_table, str_base + 24)
      let str_size = read_u64_le(sh_table, str_base + 32)
      if str_type != elf_sht_strtab {
        raise CarrierParseError("e_shstrndx does not reference an SHT_STRTAB section")
      }
      if str_size == 0UL {
        raise CarrierParseError("section header string table is empty")
      }
      let first = read_source_exact(source, str_offset, 1)
      if first[0].to_int() != 0 {
        raise CarrierParseError("section header string table does not start with NUL")
      }
      let last_offset = match
        checked_add_u64(str_offset, str_size - 1UL) {
        Some(value) => value
        None => raise CarrierParseError("string table extent overflows")
      }
      let last = read_source_exact(source, last_offset, 1)
      if last[0].to_int() != 0 {
        raise CarrierParseError("section header string table does not end with NUL")
      }
      let max_name_probe : UInt64 = 4096UL
      let mut name_section = 0
      while name_section < e_shnum {
        let base = name_section * elf_shdr_size
        let name_offset = read_u32_le(sh_table, base).to_uint64()
        if name_offset >= str_size {
          raise CarrierParseError("section name offset is outside the string table")
        }
        let available = str_size - name_offset
        let probe_len = if available > max_name_probe {
          max_name_probe
        } else {
          available
        }
        let position = match checked_add_u64(str_offset, name_offset) {
          Some(value) => value
          None => raise CarrierParseError("section name position overflows")
        }
        let probe = read_source_exact(source, position, probe_len.to_int())
        let mut terminated = false
        let mut i = 0
        while i < probe.length() {
          if probe[i].to_int() == 0 {
            terminated = true
            break
          }
          i += 1
        }
        if !terminated {
          raise CarrierParseError("section name is unterminated or exceeds the bounded name length")
        }
        name_section += 1
      }
    }
  }
  if logical_eof > file_size {
    raise CarrierParseError("ELF logical EOF exceeds the file")
  }
  logical_eof
}

///|
fn probe_elf64_inner(source : &ByteSource) -> CarrierProbe raise CarrierParseError {
  let file_size = source.byte_size()
  let logical_eof = elf64_logical_eof(source)
  if file_size == logical_eof {
    // A structurally valid ELF with exact file geometry and no trailing
    // overlay is a bare runtime.
    return CarrierProbe::Bare
  }

  // Physical bytes beyond the ELF logical EOF are an overlay. For a packed
  // ELF v2 image the footer is at physical EOF and image_start =
  // file_size - image_size must equal the ELF logical EOF exactly. A damaged
  // or missing footer here is invalid, never bare.
  if file_size < @format.footer_size.to_uint64() {
    raise CarrierParseError(
      "ELF has trailing bytes beyond logical EOF that cannot contain a v2 footer",
    )
  }
  let footer_offset = file_size - @format.footer_size.to_uint64()
  let footer_bytes = read_source_exact(source, footer_offset, @format.footer_size)
  let footer = @format.decode_footer(footer_bytes) catch {
    error =>
      raise CarrierParseError(
        "ELF overlay does not end with a valid v2 footer: \{format_error_text(error)}",
      )
  }
  if footer.image_size > file_size {
    raise CarrierParseError("footer image_size exceeds the ELF file size")
  }
  let image_start = file_size - footer.image_size
  if image_start != logical_eof {
    raise CarrierParseError(
      "v2 image start does not equal the ELF logical EOF (overlay is not an exact v2 image)",
    )
  }
  @format.validate_image_extent(footer, image_start, file_size) catch {
    error =>
      raise CarrierParseError(
        "v2 image extent does not end at physical EOF: \{format_error_text(error)}",
      )
  }
  CarrierProbe::Valid({
    kind: CarrierKind::Elf64,
    image_start,
    image_size: footer.image_size,
    logical_eof,
  })
}

///|
/// Strict structural ELF64 runtime location for carriers other than v2.
/// Returns `Some(logical_eof)` only for a structurally valid supported ELF64
/// runtime; it performs no overlay/footer classification. A `None` result
/// means the image is not a supported structurally valid ELF64 runtime.
pub fn locate_elf64_runtime(source : &ByteSource) -> UInt64? {
  Some(elf64_logical_eof(source)) catch {
    CarrierParseError(_) => None
  }
}

///|
/// Strict ELF64 structural probe and footer/image-position check.
///
/// Supported runtimes: little-endian ELF64, e_type ET_EXEC or ET_DYN (PIE),
/// e_machine EM_X86_64 or EM_AARCH64 (the two Linux runtime architectures
/// covered by this project). Everything else is `Invalid`.
pub fn probe_elf64(source : &ByteSource) -> CarrierProbe {
  probe_elf64_inner(source) catch {
    CarrierParseError(message) => CarrierProbe::Invalid("ELF64: \{message}")
  }
}
