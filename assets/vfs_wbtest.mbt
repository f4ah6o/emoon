///|
test "sha256_hex matches FIPS 180-4 test vectors" {
  assert_eq(
    sha256_hex(b""),
    "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
  )
  assert_eq(
    sha256_hex(b"abc"),
    "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
  )
}

///|
test "Vfs deduplicates identical blobs and verifies manifest" {
  let vfs = Vfs::new()
    .add_utf8("lib/main.js", "export const ok = true;\n")
    .add_utf8("lib/dup.js", "export const ok = true;\n")
    .add_bytes("assets/icon.bin", b"\x00\x01\x02\x03")
  assert_eq(vfs.file_count(), 3)
  assert_eq(vfs.unique_blob_count(), 2)
  assert_eq(vfs.get_utf8("./lib/main.js"), Some("export const ok = true;\n"))

  let main_stat = vfs.stat("lib/main.js").unwrap()
  let dup_stat = vfs.stat("lib/dup.js").unwrap()
  let bin_stat = vfs.stat("assets/icon.bin").unwrap()
  let expected : Array[ManifestEntry] = [
    {
      relative_path: "lib/main.js",
      byte_length: main_stat.byte_length,
      sha256: main_stat.sha256,
    },
    {
      relative_path: "lib/dup.js",
      byte_length: dup_stat.byte_length,
      sha256: dup_stat.sha256,
    },
    {
      relative_path: "assets/icon.bin",
      byte_length: bin_stat.byte_length,
      sha256: bin_stat.sha256,
    },
  ]
  assert_true(vfs.verify_manifest(expected) is Ok(_))

  // M02: Empty manifest must be rejected
  assert_true(vfs.verify_manifest([]) is Err(_))

  // M02: Missing entry in manifest (extra file in VFS) must be rejected
  let partial : Array[ManifestEntry] = [
    {
      relative_path: "lib/main.js",
      byte_length: main_stat.byte_length,
      sha256: main_stat.sha256,
    },
  ]
  assert_true(vfs.verify_manifest(partial) is Err(_))

  // M02: Duplicate normalized paths must be rejected
  let dup_paths : Array[ManifestEntry] = [
    {
      relative_path: "lib/main.js",
      byte_length: main_stat.byte_length,
      sha256: main_stat.sha256,
    },
    {
      relative_path: "./lib/main.js",
      byte_length: main_stat.byte_length,
      sha256: main_stat.sha256,
    },
    {
      relative_path: "lib/dup.js",
      byte_length: dup_stat.byte_length,
      sha256: dup_stat.sha256,
    },
    {
      relative_path: "assets/icon.bin",
      byte_length: bin_stat.byte_length,
      sha256: bin_stat.sha256,
    },
  ]
  assert_true(vfs.verify_manifest(dup_paths) is Err(_))

  // SHA-256 mismatch must be rejected
  let bad : Array[ManifestEntry] = [
    {
      relative_path: "lib/main.js",
      byte_length: main_stat.byte_length,
      sha256: "0000000000000000000000000000000000000000000000000000000000000000",
    },
    {
      relative_path: "lib/dup.js",
      byte_length: dup_stat.byte_length,
      sha256: dup_stat.sha256,
    },
    {
      relative_path: "assets/icon.bin",
      byte_length: bin_stat.byte_length,
      sha256: bin_stat.sha256,
    },
  ]
  assert_true(vfs.verify_manifest(bad) is Err(_))
}
