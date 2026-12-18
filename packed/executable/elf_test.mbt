///|
test "ELF64 synthetic fixture: valid bare geometries, architectures, NOBITS" {
  let bare = build_elf64()
  assert_eq(bare.length(), 488)
  expect_probe_bare(ex_locate(bare), "ELF bare locate")
  expect_probe_bare(ex_probe(bare), "ELF bare probe")

  // aarch64 ET_DYN (PIE) is accepted by the documented Linux policy.
  let aarch64_pie = ex_patch_u16(
    ex_patch_u16(bare, 16, 3U),
    18,
    183U,
  )
  expect_probe_bare(ex_locate(aarch64_pie), "ELF aarch64 PIE locate")
  expect_probe_bare(ex_probe(aarch64_pie), "ELF aarch64 PIE probe")

  // Unsupported type/machine are invalid, never bare.
  expect_probe_invalid(
    ex_probe(ex_patch_u16(bare, 16, 1U)),
    "ELF ET_REL",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u16(bare, 16, 4U)),
    "ELF ET_CORE",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u16(bare, 18, 3U)),
    "ELF EM_386",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u16(bare, 18, 243U)),
    "ELF unsupported machine",
  )

  // e_ident hardening: magic/class/data/version/OSABI/padding.
  expect_probe_invalid(ex_probe(ex_patch_u8(bare, 0, 0)), "ELF bad magic")
  expect_probe_invalid(ex_probe(ex_patch_u8(bare, 1, 0)), "ELF bad magic 1")
  expect_probe_invalid(ex_probe(ex_patch_u8(bare, 4, 1)), "ELF class32")
  expect_probe_invalid(ex_probe(ex_patch_u8(bare, 5, 2)), "ELF big endian")
  expect_probe_invalid(ex_probe(ex_patch_u8(bare, 6, 0)), "ELF ident version")
  expect_probe_invalid(ex_probe(ex_patch_u8(bare, 7, 99)), "ELF bad OSABI")
  expect_probe_invalid(ex_probe(ex_patch_u8(bare, 15, 1)), "ELF ident padding")
  expect_probe_invalid(ex_probe(ex_patch_u32(bare, 20, 2U)), "ELF e_version")
  expect_probe_invalid(ex_probe(ex_patch_u16(bare, 52, 63U)), "ELF e_ehsize")
  expect_probe_invalid(ex_probe(bare[0:63].to_owned()), "ELF header truncated")

  // SHT_NOBITS occupies no file bytes and does not extend logical EOF.
  // Turning it into a file-backed section makes its 4096-byte size exceed
  // the 488-byte physical file.
  expect_probe_invalid(
    ex_probe(ex_patch_u32(bare, 232 + 128 + 4, 1U)),
    "ELF NOBITS treated as file-backed out of bounds",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u32(bare, 232 + 8, 1U)),
    "ELF section header zero not all-zero",
  )
  // A missing section table is structurally valid when every other extent
  // still ends at physical EOF (PT_LOAD covers the whole fixture).
  let stripped = ex_patch_u16(
    ex_patch_u16(
      ex_patch_u64(ex_patch_u64(bare, 40, 0UL), 40, 0UL),
      60,
      0U,
    ),
    62,
    0U,
  )
  let stripped2 = ex_patch_u64(stripped, 40, 0UL)
  let stripped3 = ex_patch_u16(ex_patch_u16(stripped2, 60, 0U), 62, 0U)
  expect_probe_bare(ex_locate(stripped3), "ELF no section table locate")
  expect_probe_bare(ex_probe(stripped3), "ELF no section table probe")
  // A zero-size non-NOBITS section at EOF is still in bounds.
  let zero_text = ex_patch_u64(ex_patch_u64(bare, 232 + 64 + 32, 0UL), 232 + 64 + 24, 400UL)
  expect_probe_bare(ex_probe(zero_text), "ELF zero-size section at EOF")
}

///|
test "ELF64 header, program-header table and segment boundary checks" {
  let bare = build_elf64()
  // Program header table geometry.
  expect_probe_invalid(ex_probe(ex_patch_u16(bare, 56, 0U)), "ELF phnum zero")
  expect_probe_invalid(
    ex_probe(ex_patch_u16(bare, 56, 0xffffU)),
    "ELF phnum extended",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u16(bare, 54, 55U)),
    "ELF phentsize wrong",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u16(bare, 56, 3U)),
    "ELF phdr table beyond file",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u64(bare, 32, 0UL)),
    "ELF phoff overlaps header",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u64(bare, 32, 480UL)),
    "ELF phoff table truncated",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u64(bare, 32, 0xfffffffffffffff0UL)),
    "ELF phoff addition overflow",
  )

  // Program segments: file bounds, checked addition, PT_LOAD invariants.
  // PT_LOAD at 64: p_offset +8, p_filesz +32, p_memsz +40, p_type +0.
  expect_probe_invalid(
    ex_probe(ex_patch_u64(bare, 72, 489UL)),
    "ELF segment offset beyond file",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u64(bare, 96, 489UL)),
    "ELF segment filesz beyond file",
  )
  expect_probe_invalid(
    ex_probe(
      ex_patch_u64(
        ex_patch_u64(bare, 72, 480UL),
        96,
        UInt64::lnot(0UL),
      ),
    ),
    "ELF segment offset+filesz overflow",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u64(bare, 104, 256UL)),
    "ELF PT_LOAD filesz exceeds memsz",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u32(bare, 64, 4U)),
    "ELF no PT_LOAD segment",
  )
  // A zero-filesz program header still has to have an in-bounds offset.
  expect_probe_invalid(
    ex_probe(ex_patch_u64(bare, 120 + 8, 489UL)),
    "ELF zero-size segment offset beyond file",
  )
  // Truncating one byte makes the section header table and PT_LOAD exceed EOF.
  expect_probe_invalid(
    ex_probe(bare[0:487].to_owned()),
    "ELF bare truncated by one byte",
  )
}

///|
test "ELF64 section table, section extents, and shstrtab checks" {
  let bare = build_elf64()
  let s1 = 232 + 64
  let s2 = 232 + 128
  let s3 = 232 + 192
  expect_probe_invalid(
    ex_probe(ex_patch_u16(bare, 58, 63U)),
    "ELF shentsize wrong",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u16(bare, 60, 0U)),
    "ELF shnum zero with nonzero shoff",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u64(bare, 40, 0UL)),
    "ELF shoff zero with nonzero shnum",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u64(bare, 40, 48UL)),
    "ELF shoff overlaps header",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u64(bare, 40, 488UL)),
    "ELF section table beyond file",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u64(bare, 40, 0xfffffffffffffff0UL)),
    "ELF shoff addition overflow",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u16(bare, 62, 4U)),
    "ELF shstrndx out of bounds",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u16(bare, 62, 0xffffU)),
    "ELF shstrndx extended",
  )

  // File-backed section extents.
  expect_probe_invalid(
    ex_probe(ex_patch_u64(bare, s1 + 24, 480UL)),
    "ELF section offset+size beyond file",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u32(bare, s1 + 4, 0U)),
    "ELF nonzero SHT_NULL section",
  )
  expect_probe_invalid(
    ex_probe(
      ex_patch_u64(
        ex_patch_u64(bare, s1 + 24, 480UL),
        s1 + 32,
        UInt64::lnot(0UL),
      ),
    ),
    "ELF section offset+size overflow",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u64(bare, s1 + 24, 489UL)),
    "ELF section offset beyond file",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u64(bare, s2 + 24, 489UL)),
    "ELF NOBITS offset beyond file",
  )

  // Section header string table structure and bounded section names.
  expect_probe_invalid(
    ex_probe(ex_patch_u32(bare, s3 + 4, 1U)),
    "ELF shstrtab not STRTAB",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u16(bare, 62, 1U)),
    "ELF shstrndx points at non-string section",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u32(bare, s1, 100U)),
    "ELF section name offset out of bounds",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u8(bare, 229, 0x58)),
    "ELF shstrtab last byte not NUL",
  )
}

///|
test "ELF64 strict carrier: exact overlay accepted, corruption and overlay errors rejected" {
  let bare = build_elf64()
  let image = ex_build_v2_image()
  let runtime_size = bare.length()
  assert_eq(image.bytes.length(), image.footer_start + 256)
  let packed = ex_concat([bare, image.bytes])
  let extent = expect_probe_valid(ex_locate(packed), "ELF packed locate")
  assert_eq(extent.kind, CarrierKind::Elf64)
  assert_eq(extent.image_start, runtime_size.to_uint64())
  assert_eq(extent.image_size, image.bytes.length().to_uint64())
  assert_eq(extent.logical_eof, runtime_size.to_uint64())
  let verified = expect_probe_valid(ex_probe(packed), "ELF packed probe")
  assert_eq(verified, extent)
  let direct = ex_probe_elf(packed)
  let direct_extent = expect_probe_valid(direct, "ELF direct probe_elf64")
  assert_eq(direct_extent, extent)

  let footer_at = runtime_size + image.footer_start
  // Footer magic start, magic end, both magics, hash, version, image_size.
  expect_probe_invalid(
    ex_probe(ex_patch_u8(packed, footer_at, 0)),
    "ELF packed footer magic_start corrupted",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u8(packed, footer_at + 255, 0)),
    "ELF packed footer magic_end corrupted",
  )
  expect_probe_invalid(
    ex_probe(
      ex_patch_u8(ex_patch_u8(packed, footer_at, 0), footer_at + 255, 0),
    ),
    "ELF packed footer both magics corrupted",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u8(packed, footer_at, 0x58)),
    "ELF packed footer magic_start overwritten with text",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u8(packed, footer_at + 216, 0x80)),
    "ELF packed footer hash corrupted",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u8(packed, footer_at + 10, 1)),
    "ELF packed footer version corrupted",
  )
  expect_probe_invalid(
    ex_probe(ex_patch_u8(packed, footer_at + 64, 1)),
    "ELF packed footer image_size corrupted",
  )
  // Entire footer zeroed: metadata magic is completely gone, but the ELF
  // overlay still exists, so this must remain Invalid (never Bare).
  let zero_footer = ex_patch_bytes(
    packed,
    footer_at,
    Bytes::make(256, b'\x00'),
  )
  expect_probe_invalid(ex_locate(zero_footer), "ELF zero footer locate")
  expect_probe_invalid(ex_probe(zero_footer), "ELF zero footer probe")
  // Footer removed entirely (and truncation of the packed tail).
  let no_footer = packed[0:footer_at].to_owned()
  expect_probe_invalid(ex_probe(no_footer), "ELF packed footer removed")
  let minus_one = packed[0:packed.length() - 1].to_owned()
  expect_probe_invalid(ex_probe(minus_one), "ELF packed truncated by one byte")
  // Appending bytes after a valid image destroys footer-at-EOF alignment.
  let appended = ex_concat([packed, b"\x00"])
  expect_probe_invalid(ex_probe(appended), "ELF packed trailing byte")
  // A valid footer at EOF with an extra gap before the image has
  // image_start != ELF logical EOF, so it is invalid.
  let gap = ex_concat([bare, Bytes::make(8, b'\x00'), image.bytes])
  let gap_result = ex_locate(gap)
  expect_probe_invalid(gap_result, "ELF overlay image_start mismatch locate")
  expect_probe_invalid(ex_probe(gap), "ELF overlay image_start mismatch probe")
  // Bare ELF with unexplained trailing bytes that do not form a footer.
  expect_probe_invalid(
    ex_probe(ex_concat([bare, Bytes::make(300, b'\x00')])),
    "ELF bare plus zero overlay",
  )
  expect_probe_invalid(
    ex_probe(ex_concat([bare, b"garbage"])),
    "ELF bare plus short garbage overlay",
  )
  // A truncated ELF runtime is invalid before any footer consideration.
  expect_probe_invalid(
    ex_probe(ex_concat([bare[0:487].to_owned(), image.bytes])),
    "ELF truncated runtime with image",
  )
  // Payload and manifest damage is caught by full probe verification; the
  // structural locator still finds the image window because footer geometry
  // is intact.
  let bad_payload = ex_patch_u8(packed, runtime_size + image.payload_start, 0x58)
  let _ = expect_probe_valid(ex_locate(bad_payload), "ELF damaged payload locate")
  expect_probe_invalid(ex_probe(bad_payload), "ELF damaged payload probe")
  let bad_manifest = ex_patch_u8(
    packed,
    runtime_size + image.manifest_start + 40,
    0x58,
  )
  let _ = expect_probe_valid(ex_locate(bad_manifest), "ELF damaged manifest locate")
  expect_probe_invalid(ex_probe(bad_manifest), "ELF damaged manifest probe")
  // A damaged metadata magic in the manifest is invalid as well.
  let bad_manifest_magic = ex_patch_u8(
    packed,
    runtime_size + image.manifest_start,
    0,
  )
  let _ = expect_probe_valid(
    ex_locate(bad_manifest_magic),
    "ELF damaged manifest magic locate",
  )
  expect_probe_invalid(
    ex_probe(bad_manifest_magic),
    "ELF damaged manifest magic probe",
  )
}
