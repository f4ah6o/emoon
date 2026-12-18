///|
fn expect_probe_invalid_result(result : @extractor.ProbeResult, label : String) -> Unit raise {
  match result {
    @extractor.Invalid(_) => ()
    _ => abort(label + ": expected Invalid")
  }
}

///|
test "strict ELF integration rejects zero footer, overlay gaps, and damaged logical EOF" {
  let bare = test_runtime_elf()
  let sample = sample_test_image()
  let image = sample.bytes[sample.runtime_size:sample.bytes.length()].to_owned()
  let packed = test_concat_parts([bare, image])
  assert_eq(memory_probe(packed), @extractor.Valid)
  match load_carrier_result(packed) {
    @extractor.TailValid(loaded) => {
      assert_eq(loaded.image_start(), 128UL)
      assert_eq(loaded.image_size(), image.length().to_uint64())
      assert_eq(loaded.footer().image_size, image.length().to_uint64())
      @extractor.verify_carrier(loaded) catch {
        error => abort("unexpected ELF carrier failure: \{error.message()}")
      }
      loaded.close()
    }
    _ => abort("expected strict ELF carrier to load")
  }
  // Footer bytes all zeroed: metadata magic fully disappears while the ELF
  // overlay remains, so the result must be Invalid and never Bare.
  let zero_footer = test_concat_parts([
    packed[0:packed.length() - 256].to_owned(),
    Bytes::make(256, b'\x00'),
  ])
  expect_probe_invalid_result(memory_probe(zero_footer), "zero footer probe")
  match load_carrier_result(zero_footer) {
    @extractor.TailInvalid(_) => ()
    _ => abort("zero footer must be TailInvalid")
  }
  // Footer removed entirely.
  let no_footer = packed[0:packed.length() - 256].to_owned()
  expect_probe_invalid_result(memory_probe(no_footer), "removed footer probe")
  // A gap between ELF logical EOF and image start leaves a valid footer at
  // EOF but a mismatched image_start; rejected.
  let gap = test_concat_parts([bare, Bytes::make(8, b'\x00'), image])
  expect_probe_invalid_result(memory_probe(gap), "overlay gap probe")
  match load_carrier_result(gap) {
    @extractor.TailInvalid(_) => ()
    _ => abort("overlay gap must be TailInvalid")
  }
  // Corrupt ELF header magic: no fallback to bare.
  expect_probe_invalid_result(
    memory_probe(test_patch_byte(packed, 0, 0x00)),
    "ELF bad magic probe",
  )
  // Corrupt ELF logical EOF without changing the physical file or footer:
  // PT_LOAD filesz/memsz raised from 128 to 136 makes image_start (128) no
  // longer equal the ELF logical EOF (136).
  let logical_eof_broken = test_patch_byte(
    test_patch_byte(packed, 96, 0x88),
    104,
    0x88,
  )
  expect_probe_invalid_result(
    memory_probe(logical_eof_broken),
    "ELF logical EOF corruption probe",
  )
  match load_carrier_result(logical_eof_broken) {
    @extractor.TailInvalid(_) => ()
    _ => abort("damaged ELF logical EOF must be TailInvalid")
  }
  // Truncation and appended trailing bytes.
  expect_probe_invalid_result(
    memory_probe(packed[0:packed.length() - 1].to_owned()),
    "packed ELF truncated probe",
  )
  expect_probe_invalid_result(
    memory_probe(test_concat_parts([packed, b"\x00"])),
    "packed ELF trailing byte probe",
  )
  // Payload damage: structural loading still yields metadata, but full probe
  // and carrier verification reject the damaged payload.
  let bad_payload = test_flip_byte(packed, 128)
  expect_probe_invalid_result(memory_probe(bad_payload), "damaged payload probe")
  match load_carrier_result(bad_payload) {
    @extractor.TailValid(loaded) => {
      let rejected = try {
        @extractor.verify_carrier(loaded)
        false
      } catch {
        @extractor.InvalidImage(_) => true
        _ => false
      }
      assert_true(rejected)
      loaded.close()
    }
    _ => abort("damaged payload metadata should still load")
  }
}

///|
test "strict Mach-O integration reads section-offset images and rejects section corruption" {
  let sample = sample_test_image()
  let image = sample.bytes[sample.runtime_size:sample.bytes.length()].to_owned()
  let macho = test_runtime_macho_packed(image)
  let total = macho.length()
  assert_eq(memory_probe(macho), @extractor.Valid)
  match load_carrier_result(macho) {
    @extractor.TailValid(loaded) => {
      assert_eq(loaded.image_start(), 256UL)
      assert_eq(loaded.image_size(), image.length().to_uint64())
      assert_eq(loaded.footer().image_size, image.length().to_uint64())
      @extractor.verify_carrier(loaded) catch {
        error => abort("unexpected Mach-O carrier failure: \{error.message()}")
      }
      loaded.close()
    }
    _ => abort("expected strict Mach-O carrier to load")
  }
  // Section flags must remain plain S_REGULAR with no reserved fields.
  expect_probe_invalid_result(
    memory_probe(test_patch_u32(macho, 176 + 64, 1U)),
    "Mach-O carrier zerofill flags probe",
  )
  expect_probe_invalid_result(
    memory_probe(test_patch_u32(macho, 176 + 64, 0x01000000U)),
    "Mach-O carrier reserved flags probe",
  )
  // Duplicate/extra section: nsects=2 no longer matches cmdsize.
  expect_probe_invalid_result(
    memory_probe(test_patch_u32(macho, 104 + 64, 2U)),
    "Mach-O duplicate section probe",
  )
  // Section size out of bounds.
  expect_probe_invalid_result(
    memory_probe(test_patch_u64(macho, 176 + 40, (total + 100).to_uint64())),
    "Mach-O section out of bounds probe",
  )
  // Segment file range out of bounds.
  expect_probe_invalid_result(
    memory_probe(test_patch_u64(macho, 104 + 48, (total + 100).to_uint64())),
    "Mach-O segment out of bounds probe",
  )
  // Zeroed footer at section end.
  let zero_footer = test_concat_parts([
    macho[0:total - 256].to_owned(),
    Bytes::make(256, b'\x00'),
  ])
  expect_probe_invalid_result(memory_probe(zero_footer), "Mach-O zero footer probe")
  match load_carrier_result(zero_footer) {
    @extractor.TailInvalid(_) => ()
    _ => abort("Mach-O zero footer must be TailInvalid")
  }
  // Manifest damage (magic byte) and payload damage.
  let manifest_at = 256 + image.length() - 256 - sample.manifest_size
  expect_probe_invalid_result(
    memory_probe(test_patch_byte(macho, manifest_at, 0)),
    "Mach-O manifest magic probe",
  )
  match load_carrier_result(test_patch_byte(macho, manifest_at, 0)) {
    @extractor.TailInvalid(_) => ()
    _ => abort("Mach-O damaged manifest must be TailInvalid")
  }
  let bad_payload = test_flip_byte(macho, 256 + 2)
  expect_probe_invalid_result(memory_probe(bad_payload), "Mach-O payload probe")
  match load_carrier_result(bad_payload) {
    @extractor.TailValid(loaded) => {
      let rejected = try {
        @extractor.verify_carrier(loaded)
        false
      } catch {
        @extractor.InvalidImage(_) => true
        _ => false
      }
      assert_true(rejected)
      loaded.close()
    }
    _ => abort("Mach-O damaged payload metadata should still load")
  }
  // Trailing overlay beyond segment coverage is invalid, not bare.
  expect_probe_invalid_result(
    memory_probe(test_concat_parts([macho, b"\x00"])),
    "Mach-O trailing byte probe",
  )
}
