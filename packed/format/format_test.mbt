///|
test "public SHA-256 helper and pinned Unicode version" {
  assert_eq(
    @format.sha256_hex(b"abc"),
    "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
  )
  assert_eq(@format.unicode_version, "16.0.0")
}
