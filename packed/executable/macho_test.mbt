///|
test "Mach-O arm64 synthetic fixtures: valid bare and exact packed section" {
  let bare = build_macho_bare()
  assert_eq(bare.length(), 200)
  expect_probe_bare(ex_locate(bare), "Mach-O bare locate")
  expect_probe_bare(ex_probe(bare), "Mach-O bare probe")
  expect_probe_bare(ex_probe_macho(bare), "Mach-O direct bare probe")
  // arm64e subtype with pointer-auth capability bits and arm64-v8 subtype.
  expect_probe_bare(
    ex_probe(ex_patch_u32(bare, 8, 0x80000002U)),
    "Mach-O arm64e subtype",
  )
  expect_probe_bare(
    ex_probe(ex_patch_u32(bare, 8, 1U)),
    "Mach-O arm64 v8 subtype",
  )
  // A zero-fill section is legal outside the carrier segment and occupies no
  // file bytes, so its large size does not need a file extent.
  let zerofill = ex_patch_u64(
    ex_patch_u32(bare, 104 + 64, 1U),
    104 + 40,
    0x1000UL,
  )
  expect_probe_bare(ex_probe(zerofill), "Mach-O non-carrier zerofill section")

  let image = ex_build_v2_image()
  let fx = build_macho_packed(image.bytes)
  assert_eq(fx.bytes.length(), fx.file_size)
  assert_eq(fx.image_start, 0x4000)
  assert_eq(fx.image_size, image.bytes.length())
  let extent = expect_probe_valid(ex_locate(fx.bytes), "Mach-O packed locate")
  assert_eq(extent.kind, CarrierKind::MachOArm64)
  assert_eq(extent.image_start, fx.image_start.to_uint64())
  assert_eq(extent.image_size, fx.image_size.to_uint64())
  assert_eq(extent.logical_eof, fx.file_size.to_uint64())
  let probe_extent = expect_probe_valid(ex_probe(fx.bytes), "Mach-O packed probe")
  assert_eq(probe_extent, extent)
  let direct_extent = expect_probe_valid(
    ex_probe_macho(fx.bytes),
    "Mach-O direct packed probe",
  )
  assert_eq(direct_extent, extent)
  // The image is the exact section bytes.
  assert_true(
    fx.bytes[fx.image_start:fx.image_start + fx.image_size].to_owned() ==
    image.bytes,
  )
}

///|
test "Mach-O arm64 accepts full 16-byte section names emitted by ld64" {
  let bare = build_macho_bare()
  let full = ex_patch_bytes(bare, 104, b"__gcc_except_tab")
  expect_probe_bare(ex_probe(full), "Mach-O full 16-byte section name")
  // A shorter NUL-terminated name must still have zero padding after the NUL.
  let bad_padding = ex_patch_bytes(bare, 104 + 15, b"\x01")
  expect_probe_invalid(
    ex_probe(bad_padding),
    "Mach-O nonzero padding after section-name NUL",
  )
}

///|
test "Mach-O arm64 header, magic, CPU, file type, and load-command region limits" {
  let bare = build_macho_bare()
  let image = ex_build_v2_image()
  let fx = build_macho_packed(image.bytes)
  // Unsupported magic/container forms never probe as Bare.
  expect_probe_invalid(ex_probe(ex_patch_u32(bare, 0, 0U)), "Mach-O zero magic")
  expect_probe_invalid(
    ex_probe(ex_patch_bytes(bare, 0, b"\xfe\xed\xfa\xcf")),
    "Mach-O big-endian 64-bit magic",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u32(bare, 0, 0xfeedfaceU)),
    "Mach-O 32-bit magic",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_bytes(bare, 0, b"\xca\xfe\xba\xbe")),
    "Mach-O fat magic",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_bytes(bare, 0, b"\xca\xfe\xba\xbf")),
    "Mach-O fat64 magic",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_bytes(bare, 0, b"\xbe\xba\xfe\xca")),
    "Mach-O swapped fat magic",
  )
  expect_probe_invalid(
    ex_probe_macho(ex_patch_bytes(bare, 0, b"\xca\xfe\xba\xbe")),
    "Mach-O direct fat magic",
  )
  expect_probe_invalid(ex_probe(b""), "empty file")
  expect_probe_invalid(ex_probe(b"\xcf\xfa\xed\xfe"), "4-byte Mach-O magic only")
  expect_probe_invalid(ex_probe(bare[0:31].to_owned()), "truncated Mach-O header")

  expect_probe_invalid(
    ex_probe(ex_patch_u32(bare, 4, 0x01000007U)),
    "Mach-O x86_64 CPU",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u32(bare, 8, 3U)),
    "Mach-O unsupported CPU subtype",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u32(bare, 12, 6U)),
    "Mach-O MH_DYLIB file type",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u32(bare, 12, 1U)),
    "Mach-O MH_OBJECT file type",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u32(bare, 28, 1U)),
    "Mach-O header reserved nonzero",
  )
  expect_probe_invalid(ex_probe(ex_patch_u32(fx.bytes, 16, 0U)), "Mach-O ncmds zero")
  expect_probe_invalid(
    ex_probe(ex_patch_u32(fx.bytes, 16, 65537U)),
    "Mach-O ncmds above supported limit",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u32(fx.bytes, 16, 1000U)),
    "Mach-O ncmds cannot fit in sizeofcmds",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u32(fx.bytes, 20, 0x400001U)),
    "Mach-O sizeofcmds above supported limit",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u32(fx.bytes, 20, 0x9000U)),
    "Mach-O load commands truncated beyond file",
  )
  // sizeofcmds larger than the consumed commands is unexplained trailing
  // load-command bytes and must be rejected.
  expect_probe_invalid(
    ex_probe(ex_patch_u32(fx.bytes, 20, 384U)),
    "Mach-O sizeofcmds trailing bytes",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u32(fx.bytes, 16, 2U)),
    "Mach-O ncmds leaves trailing commands",
  )
}

///|
test "Mach-O arm64 load command boundaries, sizes, and unknown commands" {
  let image = ex_build_v2_image()
  let fx = build_macho_packed(image.bytes)
  let linkedit = fx.linkedit_cmd
  let emoon = fx.emoon_cmd
  expect_probe_invalid(
    ex_probe(ex_patch_u32(fx.bytes, linkedit + 4, 0U)),
    "Mach-O command size zero",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u32(fx.bytes, linkedit + 4, 4U)),
    "Mach-O command size below header",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u32(fx.bytes, linkedit + 4, 73U)),
    "Mach-O command size not 8-byte aligned",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u32(fx.bytes, linkedit + 4, 80U)),
    "Mach-O segment cmdsize mismatch",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u32(fx.bytes, linkedit + 4, 0xfffffff8U)),
    "Mach-O command size exceeds sizeofcmds",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u32(fx.bytes, emoon + 4, 144U)),
    "Mach-O __EMOON cmdsize shorter than 72 + nsects*80",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u32(fx.bytes, emoon + 64, 2U)),
    "Mach-O __EMOON nsects inconsistent with cmdsize",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u32(fx.bytes, linkedit, 0x7777U)),
    "Mach-O unknown load command",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u32(fx.bytes, linkedit, 0x1U)),
    "Mach-O unsupported 32-bit LC_SEGMENT",
  )
  // A known command whose internal size formula is wrong (LC_BUILD_VERSION
  // is not present here; LC_UUID's exact size is tested by replacing the
  // __LINKEDIT segment command with an LC_UUID-typed command of size 72).
  expect_probe_invalid(
    ex_probe(ex_patch_u32(fx.bytes, linkedit, 0x1bU)),
    "Mach-O LC_UUID wrong cmdsize",
  )
}

///|
test "Mach-O arm64 segment and section structural checks" {
  let image = ex_build_v2_image()
  let fx = build_macho_packed(image.bytes)
  let emoon = fx.emoon_cmd
  let text = fx.text_cmd
  let emoon_filesize = fx.file_size - 64 - fx.image_start
  // Segment file bounds and checked arithmetic.
  expect_probe_invalid(
    ex_probe(ex_patch_u64(fx.bytes, emoon + 48, fx.file_size.to_uint64())),
    "Mach-O segment filesize beyond file",
  )
  expect_probe_invalid(
    ex_probe(
      ex_patch_u64(
        ex_patch_u64(fx.bytes, emoon + 40, 0x4000UL),
        emoon + 48,
        UInt64::lnot(0UL),
      ),
    ),
    "Mach-O segment fileoff+filesize overflow",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u64(fx.bytes, emoon + 40, 0x1000UL)),
    "Mach-O segment file ranges overlap",
  )
  expect_probe_invalid(
    ex_probe(
      ex_patch_u64(
        fx.bytes,
        emoon + 48,
        (emoon_filesize + 64).to_uint64(),
      ),
    ),
    "Mach-O segment filesize exceeds vmsize",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u64(fx.bytes, emoon + 24, 0xfffffffffffff000UL)),
    "Mach-O segment VM range overflow",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u32(fx.bytes, emoon + 68, 0x20U)),
    "Mach-O segment reserved flags",
  )
  // Missing coverage: shrink the first segment and leave a gap before the
  // next segment (the file bytes are no longer fully explained).
  expect_probe_invalid(
    ex_probe(ex_patch_u64(fx.bytes, text + 48, 0x2000UL)),
    "Mach-O segment coverage gap",
  )
  // Section segname must match the owning LC_SEGMENT_64.
  expect_probe_invalid(
    ex_probe(
      ex_patch_bytes(
        fx.bytes,
        fx.emoon_section + 16,
        b"__TEXT\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00",
      ),
    ),
    "Mach-O section segname mismatch",
  )
  // Section file extents must stay inside the owning segment and the file.
  expect_probe_invalid(
    ex_probe(
      ex_patch_u64(
        fx.bytes,
        fx.emoon_section + 40,
        (emoon_filesize + 8).to_uint64(),
      ),
    ),
    "Mach-O carrier section outside owning segment",
  )
  expect_probe_invalid(
    ex_probe(
      ex_patch_u64(
        fx.bytes,
        fx.text_section + 40,
        0x4000UL,
      ),
    ),
    "Mach-O __text section file extent outside owning segment",
  )
  expect_probe_invalid(
    ex_probe(
      ex_patch_u64(
        ex_patch_u32(fx.bytes, fx.text_section + 48, 0x3ff8U),
        fx.text_section + 40,
        16UL,
      ),
    ),
    "Mach-O __text section crosses segment file end",
  )
  expect_probe_invalid(
    ex_probe(
      ex_patch_u64(
        ex_patch_u32(fx.bytes, fx.emoon_section + 48, 0xfffffff0U),
        fx.emoon_section + 40,
        UInt64::lnot(0UL),
      ),
    ),
    "Mach-O section file extent overflow",
  )
  // Section VM ranges must stay inside the owning segment.
  expect_probe_invalid(
    ex_probe(ex_patch_u64(fx.bytes, fx.emoon_section + 32, 0x200000000UL)),
    "Mach-O section VM range outside segment",
  )
  expect_probe_invalid(
    ex_probe(
      ex_patch_u64(
        ex_patch_u64(
          fx.bytes,
          fx.emoon_section + 32,
          0xfffffffffffff000UL,
        ),
        fx.emoon_section + 40,
        0x2000UL,
      ),
    ),
    "Mach-O section VM range overflow",
  )
  // Section flags and reserved fields.
  expect_probe_invalid(
    ex_probe(ex_patch_u32(fx.bytes, fx.emoon_section + 64, 1U)),
    "Mach-O carrier section zerofill flags",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u32(fx.bytes, fx.emoon_section + 64, 0x80000000U)),
    "Mach-O carrier section attribute flags",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u32(fx.bytes, fx.emoon_section + 64, 0x01000000U)),
    "Mach-O carrier section reserved flag bit",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u32(fx.bytes, fx.emoon_section + 68, 1U)),
    "Mach-O carrier section reserved1",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u32(fx.bytes, fx.emoon_section + 72, 1U)),
    "Mach-O carrier section reserved2",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u32(fx.bytes, fx.emoon_section + 76, 1U)),
    "Mach-O carrier section reserved3",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u32(fx.bytes, fx.text_section + 64, 0x00000017U)),
    "Mach-O unknown section type",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u32(fx.bytes, fx.text_section + 64, 0x00000800U)),
    "Mach-O reserved section attribute bit",
  )
  // Duplicate __EMOON,__packed sections.
  let duplicate = build_macho_duplicate_packed_section(image.bytes)
  expect_probe_invalid(ex_locate(duplicate), "Mach-O duplicate section locate")
  expect_probe_invalid(ex_probe(duplicate), "Mach-O duplicate section probe")
}

///|
test "Mach-O arm64 carrier section identity and completeness" {
  let image = ex_build_v2_image()
  let fx = build_macho_packed(image.bytes)
  // Missing/renamed __packed in an existing __EMOON segment is an incomplete
  // carrier, never bare.
  expect_probe_invalid(
    ex_probe(ex_patch_u8(fx.bytes, fx.emoon_section + 7, 0x58)),
    "Mach-O __EMOON segment missing __packed",
  )
  // A __packed section outside the __EMOON segment is rejected.
  expect_probe_invalid(
    ex_probe(
      ex_patch_bytes(
        fx.bytes,
        fx.text_section,
        b"__packed\x00\x00\x00\x00\x00\x00\x00\x00",
      ),
    ),
    "Mach-O stray __packed in __TEXT",
  )
  // Renaming the __EMOON segment without renaming its section breaks the
  // owning-segment name invariant.
  expect_probe_invalid(
    ex_probe(
      ex_patch_bytes(
        fx.bytes,
        fx.emoon_cmd + 8,
        b"__FOOOO\x00\x00\x00\x00\x00\x00\x00\x00\x00",
      ),
    ),
    "Mach-O segment/section name mismatch",
  )
  // No carrier at all in a structurally valid Mach-O is Bare, but trailing
  // overlay bytes are invalid rather than Bare.
  let bare = build_macho_bare()
  expect_probe_bare(ex_probe(bare), "Mach-O genuinely bare")
  expect_probe_invalid(
    ex_probe(ex_concat([bare, b"\x00"])),
    "Mach-O bare plus one-byte overlay",
  )
  expect_probe_invalid(
    ex_probe(ex_concat([bare, Bytes::make(300, b'\x00')])),
    "Mach-O bare plus zero overlay",
  )
  expect_probe_invalid(
    ex_probe(fx.bytes[0:fx.file_size - 1].to_owned()),
    "Mach-O packed truncated at EOF",
  )
  expect_probe_invalid(
    ex_probe(ex_concat([fx.bytes, b"\x00"])),
    "Mach-O packed one trailing byte",
  )
  expect_probe_invalid(
    ex_probe(ex_concat([fx.bytes, Bytes::make(300, b'\x00')])),
    "Mach-O packed trailing zeros",
  )
}

///|
test "Mach-O arm64 carrier footer, section padding, metadata, and payload checks" {
  let image = ex_build_v2_image()
  let fx = build_macho_packed(image.bytes)
  let image_at = fx.image_start
  let footer_at = image_at + image.footer_start
  // Footer/section-end corruption.
  expect_probe_invalid(
    ex_probe(ex_patch_u8(fx.bytes, footer_at, 0)),
    "Mach-O carrier footer magic corrupted",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u8(fx.bytes, footer_at + 255, 0)),
    "Mach-O carrier footer end magic corrupted",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u8(fx.bytes, footer_at + 216, 0x80)),
    "Mach-O carrier footer hash corrupted",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u8(fx.bytes, footer_at + 64, 1)),
    "Mach-O carrier footer image_size corrupted",
  )
  let zero_footer = ex_patch_bytes(
    fx.bytes,
    footer_at,
    Bytes::make(256, b'\x00'),
  )
  expect_probe_invalid(ex_locate(zero_footer), "Mach-O zero footer locate")
  expect_probe_invalid(ex_probe(zero_footer), "Mach-O zero footer probe")
  // Footer must be the final 256 bytes of the section; removing or appending
  // bytes shifts it away from section end.
  expect_probe_invalid(
    ex_probe(ex_patch_u64(fx.bytes, fx.emoon_section + 40, (fx.image_size - 1).to_uint64())),
    "Mach-O section size shrunk (footer not at section end)",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u64(fx.bytes, fx.emoon_section + 40, (fx.image_size + 8).to_uint64())),
    "Mach-O section size includes extra padding",
  )
  // Padding inserted before the footer: footer at section end still decodes,
  // but footer.image_size != section size.
  let padded_image = ex_concat([
    image.bytes[0:image.footer_start].to_owned(),
    Bytes::make(16, b'\x00'),
    image.bytes[image.footer_start:image.bytes.length()].to_owned(),
  ])
  let padded_fx = build_macho_packed(padded_image)
  expect_probe_invalid(
    ex_locate(padded_fx.bytes),
    "Mach-O image_size vs section size mismatch locate",
  )
  expect_probe_invalid(
    ex_probe(padded_fx.bytes),
    "Mach-O image_size vs section size mismatch probe",
  )
  // Trailing bytes after the footer inside the section: footer is not at the
  // section end.
  let trailing_image = ex_concat([image.bytes, Bytes::make(16, b'\x00')])
  let trailing_fx = build_macho_packed(trailing_image)
  expect_probe_invalid(
    ex_locate(trailing_fx.bytes),
    "Mach-O trailing bytes inside section locate",
  )
  expect_probe_invalid(
    ex_probe(trailing_fx.bytes),
    "Mach-O trailing bytes inside section probe",
  )
  // Manifest and payload damage are rejected by full verification, while the
  // structural locator still returns the exact section extent.
  let bad_manifest = ex_patch_u8(
    fx.bytes,
    image_at + image.manifest_start + 40,
    0x58,
  )
  let _ = expect_probe_valid(
    ex_locate(bad_manifest),
    "Mach-O damaged manifest locate",
  )
  expect_probe_invalid(
    ex_probe(bad_manifest),
    "Mach-O damaged manifest probe",
  )
  let bad_manifest_magic = ex_patch_u8(
    fx.bytes,
    image_at + image.manifest_start,
    0,
  )
  let _ = expect_probe_valid(
    ex_locate(bad_manifest_magic),
    "Mach-O damaged manifest magic locate",
  )
  expect_probe_invalid(
    ex_probe(bad_manifest_magic),
    "Mach-O damaged manifest magic probe",
  )
  let bad_payload = ex_patch_u8(fx.bytes, image_at + image.payload_start, 0x58)
  let _ = expect_probe_valid(
    ex_locate(bad_payload),
    "Mach-O damaged payload locate",
  )
  expect_probe_invalid(ex_probe(bad_payload), "Mach-O damaged payload probe")
}

///|
test "carrier dispatch rejects unknown and malformed non-executable inputs" {
  let unknown = Bytes::make(4096, b'\x5a')
  expect_probe_invalid(ex_locate(unknown), "random non-executable locate")
  expect_probe_invalid(ex_probe(unknown), "random non-executable probe")
  expect_probe_invalid(ex_probe(b"#!/bin/sh\necho hi\n"), "shell script")
  expect_probe_invalid(ex_probe(b"a"), "one byte file")
  expect_probe_invalid(ex_probe(b""), "zero byte file")
  let elf = build_elf64()
  let elf_fx = ex_concat([elf, ex_build_v2_image().bytes])
  let elf_extent = expect_probe_valid(ex_probe(elf_fx), "ELF dispatch")
  assert_eq(elf_extent.kind, CarrierKind::Elf64)
  let macho_extent = expect_probe_valid(
    ex_probe(build_macho_packed(ex_build_v2_image().bytes).bytes),
    "Mach-O dispatch",
  )
  assert_eq(macho_extent.kind, CarrierKind::MachOArm64)
}
