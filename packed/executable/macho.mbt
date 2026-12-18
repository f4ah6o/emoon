///|
/// Thin 64-bit little-endian arm64 Mach-O constants.
let macho_header_size : Int = 32

///|
let macho_magic_64 : UInt32 = 0xfeedfacfU

///|
let macho_cpu_type_arm64 : UInt32 = 0x0100000cU

///|
let macho_filetype_execute : UInt32 = 2U

///|
let max_macho_load_commands : UInt32 = 65536U

///|
let max_macho_load_commands_bytes : UInt64 = 4194304UL

///|
let macho_segment_command_64 : UInt32 = 0x19U

///|
let macho_max_section_type : UInt32 = 0x16U

///|
/// Attribute bits not defined in <mach-o/loader.h>: bits 11..24 of the
/// section flags word are reserved.
let macho_section_attribute_reserved_mask : UInt32 = 0x01fff800U

///|
priv struct MachRange {
  start : UInt64
  end : UInt64
}

///|
priv struct MachParseState {
  segment_ranges : Array[MachRange]
  section_ranges : Array[MachRange]
  segment_names : Array[Bytes]
  mut carrier_count : Int
  mut carrier_offset : UInt64
  mut carrier_size : UInt64
  mut carrier_flags : UInt32
}

///|
fn new_mach_state() -> MachParseState {
  {
    segment_ranges: [],
    section_ranges: [],
    segment_names: [],
    carrier_count: 0,
    carrier_offset: 0UL,
    carrier_size: 0UL,
    carrier_flags: 0U,
  }
}

///|
fn push_mach_range(
  ranges : Array[MachRange],
  start : UInt64,
  end : UInt64,
  what : String,
) -> Unit raise CarrierParseError {
  if end <= start {
    return
  }
  for existing in ranges {
    if start < existing.end && existing.start < end {
      raise CarrierParseError("Mach-O " + what + " file ranges overlap")
    }
  }
  ranges.push({ start, end })
}

///|
/// Validate a 16-byte Mach-O fixed name: nonempty, NUL-terminated within the
/// field, with zero padding after the first NUL.
fn validate_macho_name(
  data : BytesView,
  start : Int,
  what : String,
) -> Unit raise CarrierParseError {
  let mut end = 0
  while end < 16 && data[start + end].to_int() != 0 {
    end += 1
  }
  if end == 0 {
    raise CarrierParseError("Mach-O " + what + " name is empty")
  }
  if end == 16 {
    raise CarrierParseError(
      "Mach-O " + what + " name is not NUL-terminated within its 16-byte field",
    )
  }
  let mut index = end + 1
  while index < 16 {
    if data[start + index].to_int() != 0 {
      raise CarrierParseError("Mach-O " + what + " name has nonzero bytes after NUL")
    }
    index += 1
  }
}

///|
fn macho_name_equals(
  data : BytesView,
  start : Int,
  expected : Bytes,
) -> Bool {
  let mut index = 0
  while index < expected.length() {
    if index >= 16 || data[start + index] != expected[index] {
      return false
    }
    index += 1
  }
  while index < 16 {
    if data[start + index].to_int() != 0 {
      return false
    }
    index += 1
  }
  true
}

///|
fn require_macho_command_size(
  size : Int,
  minimum : Int,
  name : String,
) -> Unit raise CarrierParseError {
  if size < minimum {
    raise CarrierParseError(
      "Mach-O " + name + " load command is smaller than its fixed structure",
    )
  }
}

///|
fn require_macho_exact_size(
  size : Int,
  expected : Int,
  name : String,
) -> Unit raise CarrierParseError {
  if size != expected {
    raise CarrierParseError(
      "Mac-O " + name + " load command has an unexpected size",
    )
  }
}

///|
fn validate_macho_file_range(
  file_size : UInt64,
  offset : UInt64,
  size : UInt64,
  what : String,
) -> Unit raise CarrierParseError {
  let end = match checked_add_u64(offset, size) {
    Some(value) => value
    None => raise CarrierParseError("Mach-O " + what + " overflows the file range")
  }
  if end > file_size {
    raise CarrierParseError("Mach-O " + what + " lies beyond the end of the file")
  }
}

///|
/// Validate a `lc_str`-bearing command (dylib, dylinker, rpath, sub_*,
/// target triple): the string offset must point inside the command and the
/// string must be NUL-terminated within the command bytes.
fn validate_macho_cstring_command(
  cmds : BytesView,
  cursor : Int,
  size : Int,
  header_minimum : Int,
  name : String,
) -> Unit raise CarrierParseError {
  require_macho_command_size(size, header_minimum, name)
  let string_offset = read_u32_le(cmds, cursor + 8).reinterpret_as_int()
  if string_offset < header_minimum || string_offset >= size {
    raise CarrierParseError(
      "Mach-O " + name + " string offset lies outside its load command",
    )
  }
  let mut index = string_offset
  while index < size && cmds[cursor + index].to_int() != 0 {
    index += 1
  }
  if index >= size {
    raise CarrierParseError("Mach-O " + name + " string is not NUL-terminated")
  }
}

///|
/// Parse one LC_SEGMENT_64, validating its segment range and every contained
/// section against the parent segment, file bounds, and VM bounds.
fn parse_macho_segment_command(
  state : MachParseState,
  cmds : BytesView,
  cursor : Int,
  size : Int,
  file_size : UInt64,
) -> Unit raise CarrierParseError {
  if size < 72 {
    raise CarrierParseError("LC_SEGMENT_64 command is smaller than its header")
  }
  let nsects_wide = read_u32_le(cmds, cursor + 64).to_uint64()
  let section_bytes = match checked_mul_u64(nsects_wide, 80UL) {
    Some(value) => value
    None => raise CarrierParseError("LC_SEGMENT_64 section count overflows")
  }
  let expected_size = match checked_add_u64(72UL, section_bytes) {
    Some(value) => value
    None => raise CarrierParseError("LC_SEGMENT_64 size overflows")
  }
  if expected_size != size.to_uint64() {
    raise CarrierParseError(
      "LC_SEGMENT_64 cmdsize does not equal 72 + 80 * nsects",
    )
  }
  let nsects = nsects_wide.to_int()
  let seg_start = cursor + 8
  validate_macho_name(cmds, seg_start, "segment")
  let seg_name = cmds[seg_start:seg_start + 16].to_owned()
  for existing in state.segment_names {
    if bytes_equal(existing, seg_name) {
      raise CarrierParseError("duplicate Mach-O segment name")
    }
  }
  state.segment_names.push(seg_name)
  let parent_is_emoon = macho_name_equals(cmds, seg_start, b"__EMOON")
  if parent_is_emoon && nsects != 1 {
    raise CarrierParseError(
      "Mach-O __EMOON segment must contain exactly one __packed section",
    )
  }
  let vmaddr = read_u64_le(cmds, cursor + 24)
  let vmsize = read_u64_le(cmds, cursor + 32)
  let fileoff = read_u64_le(cmds, cursor + 40)
  let filesize = read_u64_le(cmds, cursor + 48)
  let seg_flags = read_u32_le(cmds, cursor + 68)
  if (seg_flags & 0xffffffe0U) != 0U {
    raise CarrierParseError("Mach-O segment uses reserved flags")
  }
  let vm_end = match checked_add_u64(vmaddr, vmsize) {
    Some(value) => value
    None => raise CarrierParseError("Mach-O segment VM range overflows")
  }
  let file_end = match checked_add_u64(fileoff, filesize) {
    Some(value) => value
    None => raise CarrierParseError("Mach-O segment file range overflows")
  }
  if fileoff > file_size || file_end > file_size {
    raise CarrierParseError("Mach-O segment file range lies beyond the file")
  }
  if filesize > vmsize {
    raise CarrierParseError("Mach-O segment filesize exceeds vmsize")
  }
  if filesize > 0UL {
    push_mach_range(state.segment_ranges, fileoff, file_end, "segment")
  }
  let mut section_index = 0
  while section_index < nsects {
    let section = cursor + 72 + section_index * 80
    validate_macho_name(cmds, section, "section")
    validate_macho_name(cmds, section + 16, "section segment")
    if !bytes_equal(cmds[section + 16:section + 32], seg_name) {
      raise CarrierParseError(
        "Mach-O section segname does not match its owning LC_SEGMENT_64",
      )
    }
    let is_packed = macho_name_equals(cmds, section, b"__packed")
    if parent_is_emoon && !is_packed {
      raise CarrierParseError(
        "Mach-O __EMOON segment contains a section other than __packed",
      )
    }
    if is_packed && !parent_is_emoon {
      raise CarrierParseError(
        "Mach-O section __packed is not owned by the __EMOON segment",
      )
    }
    let addr = read_u64_le(cmds, section + 32)
    let sec_size = read_u64_le(cmds, section + 40)
    let offset = read_u32_le(cmds, section + 48)
    let sec_flags = read_u32_le(cmds, section + 64)
    let reserved1 = read_u32_le(cmds, section + 68)
    let reserved2 = read_u32_le(cmds, section + 72)
    let reserved3 = read_u32_le(cmds, section + 76)
    if (sec_flags & macho_section_attribute_reserved_mask) != 0U {
      raise CarrierParseError("Mach-O section uses reserved flag bits")
    }
    let sec_type = sec_flags & 0xffU
    if sec_type > macho_max_section_type {
      raise CarrierParseError("Mach-O section has an unsupported section type")
    }
    if parent_is_emoon {
      // The carrier section must be a plain S_REGULAR section with no
      // attributes and all reserved fields zero.
      if sec_flags != 0U {
        raise CarrierParseError(
          "Mach-O __EMOON,__packed section must be a plain regular section (flags 0)",
        )
      }
      if (reserved1 | reserved2 | reserved3) != 0U {
        raise CarrierParseError(
          "Mach-O __EMOON,__packed section has nonzero reserved fields",
        )
      }
    }
    let zerofill = sec_type == 1U || sec_type == 12U || sec_type == 18U
    let sec_vm_end = match checked_add_u64(addr, sec_size) {
      Some(value) => value
      None => raise CarrierParseError("Mach-O section VM range overflows")
    }
    if addr < vmaddr || sec_vm_end > vm_end {
      raise CarrierParseError("Mach-O section VM range lies outside its segment")
    }
    if !zerofill {
      let off64 = offset.to_uint64()
      let sec_file_end = match checked_add_u64(off64, sec_size) {
        Some(value) => value
        None => raise CarrierParseError("Mach-O section file range overflows")
      }
      if off64 < fileoff || sec_file_end > file_end {
        raise CarrierParseError(
          "Mach-O section file range lies outside its owning segment",
        )
      }
      if sec_size > 0UL {
        push_mach_range(state.section_ranges, off64, sec_file_end, "section")
      }
    }
    if parent_is_emoon {
      if offset.to_uint64() != fileoff {
        raise CarrierParseError(
          "Mach-O __EMOON,__packed section does not start at its segment file offset",
        )
      }
      state.carrier_count += 1
      state.carrier_offset = offset.to_uint64()
      state.carrier_size = sec_size
      state.carrier_flags = sec_flags
    }
    section_index += 1
  }
}

///|
fn probe_macho_arm64_inner(
  source : &ByteSource,
) -> CarrierProbe raise CarrierParseError {
  let file_size = source.byte_size()
  if file_size < macho_header_size.to_uint64() {
    raise CarrierParseError("file is shorter than the 32-byte Mach-O header")
  }
  let header = read_source_exact(source, 0UL, macho_header_size)
  let magic = read_u32_le(header, 0)
  if magic != macho_magic_64 {
    raise CarrierParseError(
      "unsupported Mach-O magic (only thin little-endian 64-bit is supported)",
    )
  }
  let cputype = read_u32_le(header, 4)
  if cputype != macho_cpu_type_arm64 {
    raise CarrierParseError("unsupported Mach-O CPU type (only arm64 is supported)")
  }
  let cpusubtype = read_u32_le(header, 8)
  let subtype_base = cpusubtype & 0x00ffffffU
  if subtype_base != 0U && subtype_base != 1U && subtype_base != 2U {
    raise CarrierParseError(
      "unsupported Mach-O arm64 CPU subtype (supported: ALL, V8, ARM64E)",
    )
  }
  let filetype = read_u32_le(header, 12)
  if filetype != macho_filetype_execute {
    raise CarrierParseError(
      "unsupported Mach-O file type (only MH_EXECUTE is supported)",
    )
  }
  let ncmds = read_u32_le(header, 16)
  let sizeofcmds = read_u32_le(header, 20)
  let reserved = read_u32_le(header, 28)
  if reserved != 0U {
    raise CarrierParseError("Mach-O header reserved field is nonzero")
  }
  if ncmds == 0U {
    raise CarrierParseError("Mach-O has zero load commands")
  }
  if ncmds > max_macho_load_commands {
    raise CarrierParseError("Mach-O load command count exceeds the supported limit")
  }
  if sizeofcmds.to_uint64() > max_macho_load_commands_bytes {
    raise CarrierParseError(
      "Mach-O sizeofcmds exceeds the supported load-command limit",
    )
  }
  let minimum_command_bytes = match checked_mul_u64(ncmds.to_uint64(), 8UL) {
    Some(value) => value
    None => raise CarrierParseError("Mach-O ncmds * 8 overflows")
  }
  if minimum_command_bytes > sizeofcmds.to_uint64() {
    raise CarrierParseError(
      "Mach-O ncmds cannot fit in the declared sizeofcmds",
    )
  }
  let commands_end = match
    checked_add_u64(
      macho_header_size.to_uint64(),
      sizeofcmds.to_uint64(),
    ) {
    Some(value) => value
    None => raise CarrierParseError("Mach-O load command region overflows")
  }
  if commands_end > file_size {
    raise CarrierParseError(
      "Mach-O load command region is truncated or extends beyond the file",
    )
  }
  let sizeofcmds_int = sizeofcmds.reinterpret_as_int()
  let cmds = read_source_exact(source, macho_header_size.to_uint64(), sizeofcmds_int)
  let state = new_mach_state()
  let mut cursor = 0
  let mut command_index = 0
  let command_count = ncmds.reinterpret_as_int()
  while command_index < command_count {
    if cursor + 8 > sizeofcmds_int {
      raise CarrierParseError("Mach-O load command header is truncated")
    }
    let cmd = read_u32_le(cmds, cursor)
    let cmdsize = read_u32_le(cmds, cursor + 4)
    if cmdsize < 8U {
      raise CarrierParseError("Mach-O load command size is zero or smaller than its header")
    }
    if (cmdsize & 7U) != 0U {
      raise CarrierParseError("Mach-O load command size is not 8-byte aligned")
    }
    let remaining = sizeofcmds_int - cursor
    if cmdsize.to_uint64() > remaining.to_uint64() {
      raise CarrierParseError("Mach-O load command extends beyond sizeofcmds")
    }
    let size = cmdsize.reinterpret_as_int()
    if cmd == macho_segment_command_64 {
      parse_macho_segment_command(state, cmds, cursor, size, file_size)
    } else {
      match cmd {
        0x2U => {
          // LC_SYMTAB
          require_macho_exact_size(size, 24, "LC_SYMTAB")
          let symoff = read_u32_le(cmds, cursor + 8).to_uint64()
          let nsyms = read_u32_le(cmds, cursor + 12).to_uint64()
          let stroff = read_u32_le(cmds, cursor + 16).to_uint64()
          let strsize = read_u32_le(cmds, cursor + 20).to_uint64()
          let symtab_bytes = match checked_mul_u64(nsyms, 16UL) {
            Some(value) => value
            None => raise CarrierParseError("Mach-O symbol table size overflows")
          }
          validate_macho_file_range(file_size, symoff, symtab_bytes, "symbol table")
          validate_macho_file_range(file_size, stroff, strsize, "string table")
        }
        0x4U | 0x5U =>
          // LC_THREAD / LC_UNIXTHREAD
          require_macho_command_size(size, 16, "LC_THREAD/LC_UNIXTHREAD")
        0xbU =>
          // LC_DYSYMTAB
          require_macho_exact_size(size, 80, "LC_DYSYMTAB")
        0xcU | 0xdU | 0x80000018U | 0x8000001fU | 0x20U | 0x80000023U =>
          // Dylib load commands with struct dylib_command header.
          validate_macho_cstring_command(cmds, cursor, size, 24, "dylib")
        0xeU | 0xfU | 0x12U | 0x13U | 0x14U | 0x15U | 0x27U | 0x8000001cU =>
          // Dylinker, sub_*, dyld_environment, rpath commands.
          validate_macho_cstring_command(cmds, cursor, size, 12, "string")
        0x16U =>
          // LC_TWOLEVEL_HINTS
          require_macho_exact_size(size, 16, "LC_TWOLEVEL_HINTS")
        0x17U =>
          // LC_PREBIND_CKSUM
          require_macho_exact_size(size, 12, "LC_PREBIND_CKSUM")
        0x1aU =>
          // LC_ROUTINES_64
          require_macho_exact_size(size, 72, "LC_ROUTINES_64")
        0x1bU =>
          // LC_UUID
          require_macho_exact_size(size, 24, "LC_UUID")
        0x1dU | 0x1eU | 0x26U | 0x29U | 0x2bU | 0x2eU | 0x80000033U |
        0x80000034U | 0x36U | 0x37U | 0x38U | 0x3aU => {
          // linkedit_data_command family.
          require_macho_exact_size(size, 16, "linkedit data")
          let dataoff = read_u32_le(cmds, cursor + 8).to_uint64()
          let datasize = read_u32_le(cmds, cursor + 12).to_uint64()
          validate_macho_file_range(file_size, dataoff, datasize, "linkedit data")
        }
        0x22U | 0x80000022U => {
          // LC_DYLD_INFO / LC_DYLD_INFO_ONLY
          require_macho_exact_size(size, 48, "LC_DYLD_INFO")
          let mut pair = 0
          while pair < 5 {
            let off = read_u32_le(cmds, cursor + 8 + pair * 8).to_uint64()
            let len = read_u32_le(cmds, cursor + 12 + pair * 8).to_uint64()
            validate_macho_file_range(file_size, off, len, "dyld info")
            pair += 1
          }
        }
        0x24U | 0x25U | 0x2aU | 0x2fU | 0x30U =>
          // LC_VERSION_MIN_* and LC_SOURCE_VERSION
          require_macho_exact_size(size, 16, "version")
        0x80000028U =>
          // LC_MAIN
          require_macho_exact_size(size, 24, "LC_MAIN")
        0x2cU => {
          // LC_ENCRYPTION_INFO_64
          require_macho_exact_size(size, 24, "LC_ENCRYPTION_INFO_64")
          let cryptoff = read_u32_le(cmds, cursor + 8).to_uint64()
          let cryptsize = read_u32_le(cmds, cursor + 12).to_uint64()
          validate_macho_file_range(file_size, cryptoff, cryptsize, "encryption info")
        }
        0x2dU =>
          // LC_LINKER_OPTION
          require_macho_command_size(size, 12, "LC_LINKER_OPTION")
        0x31U => {
          // LC_NOTE
          require_macho_exact_size(size, 40, "LC_NOTE")
          let dataoff = read_u64_le(cmds, cursor + 24)
          let datasize = read_u64_le(cmds, cursor + 32)
          validate_macho_file_range(file_size, dataoff, datasize, "note data")
        }
        0x32U => {
          // LC_BUILD_VERSION
          require_macho_command_size(size, 24, "LC_BUILD_VERSION")
          let ntools = read_u32_le(cmds, cursor + 20).to_uint64()
          let tools_bytes = match checked_mul_u64(ntools, 8UL) {
            Some(value) => value
            None => raise CarrierParseError("LC_BUILD_VERSION tool count overflows")
          }
          let expected = match checked_add_u64(24UL, tools_bytes) {
            Some(value) => value
            None => raise CarrierParseError("LC_BUILD_VERSION size overflows")
          }
          if expected != size.to_uint64() {
            raise CarrierParseError(
              "LC_BUILD_VERSION cmdsize does not equal 24 + 8 * ntools",
            )
          }
        }
        0x39U =>
          // LC_TARGET_TRIPLE
          validate_macho_cstring_command(cmds, cursor, size, 12, "LC_TARGET_TRIPLE")
        _ =>
          raise CarrierParseError("Mach-O load command is unknown or unsupported")
      }
    }
    cursor += size
    command_index += 1
  }
  if cursor != sizeofcmds_int {
    raise CarrierParseError(
      "Mach-O load commands do not consume sizeofcmds exactly (trailing bytes)",
    )
  }

  // The load-command-covered file extents (nonempty LC_SEGMENT_64 ranges)
  // must be mutually non-overlapping, start at 0, and cover the file exactly.
  // Any gap or trailing overlay is invalid.
  let mut covered : UInt64 = 0UL
  let mut lowest_start : UInt64 = max_u64
  for range in state.segment_ranges {
    let length = range.end - range.start
    covered = match checked_add_u64(covered, length) {
      Some(value) => value
      None => raise CarrierParseError("Mach-O covered file extent overflows")
    }
    if range.start < lowest_start {
      lowest_start = range.start
    }
  }
  if state.segment_ranges.length() == 0 ||
    lowest_start != 0UL ||
    covered != file_size {
    raise CarrierParseError(
      "Mach-O segment file extents do not cover the file exactly (gap or trailing overlay)",
    )
  }
  if state.carrier_count == 0 {
    return CarrierProbe::Bare
  }
  if state.carrier_count != 1 {
    raise CarrierParseError("Mach-O contains duplicate __EMOON,__packed sections")
  }
  if state.carrier_flags != 0U {
    raise CarrierParseError(
      "Mach-O __EMOON,__packed section has unsupported flags or reserved fields",
    )
  }
  let section_size = state.carrier_size
  let section_offset = state.carrier_offset
  if section_size < @format.footer_size.to_uint64() {
    raise CarrierParseError(
      "Mach-O __EMOON,__packed section is shorter than the v2 footer",
    )
  }
  let section_end = match checked_add_u64(section_offset, section_size) {
    Some(value) => value
    None => raise CarrierParseError("Mach-O carrier section extent overflows")
  }
  if section_offset < commands_end || section_end > file_size {
    raise CarrierParseError(
      "Mach-O carrier section overlaps the header/load commands or exceeds the file",
    )
  }
  let footer_offset = section_end - @format.footer_size.to_uint64()
  let footer_bytes = read_source_exact(source, footer_offset, @format.footer_size)
  let footer = @format.decode_footer(footer_bytes) catch {
    error =>
      raise CarrierParseError(
        "Mach-O carrier footer at section end is invalid: \{format_error_text(error)}",
      )
  }
  if footer.image_size != section_size {
    raise CarrierParseError(
      "Mach-O __EMOON,__packed section size does not equal footer image_size (padding or truncation)",
    )
  }
  @format.validate_image_extent(footer, section_offset, section_end) catch {
    error =>
      raise CarrierParseError(
        "Mach-O carrier image extent does not match the __EMOON,__packed section: \{format_error_text(error)}",
      )
  }
  CarrierProbe::Valid({
    kind: CarrierKind::MachOArm64,
    image_start: section_offset,
    image_size: section_size,
    logical_eof: file_size,
  })
}

///|
/// Strict thin 64-bit little-endian arm64 Mach-O structural probe and
/// carrier-section check. The only accepted image window is the exact
/// `__EMOON,__packed` section, with the v2 footer at the section's physical
/// end and `footer.image_size == section size`.
pub fn probe_macho_arm64(source : &ByteSource) -> CarrierProbe {
  probe_macho_arm64_inner(source) catch {
    CarrierParseError(message) => CarrierProbe::Invalid("Mach-O: \{message}")
  }
}
