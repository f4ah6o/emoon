///|
fn catch_ensure_manifest_size(size : UInt64) -> FormatError? {
  try {
    ensure_manifest_size(size)
    None
  } catch {
    e => Some(e)
  }
}

///|
test "manifest size limit helper accepts limit and rejects limit + 1" {
  assert_eq(catch_ensure_manifest_size(0UL), None)
  assert_eq(catch_ensure_manifest_size(268435456UL), None)
  assert_eq(
    catch_ensure_manifest_size(268435457UL),
    Some(FormatError::ManifestSizeExceedsLimit),
  )
  assert_eq(
    catch_ensure_manifest_size(UInt64::lnot(0UL)),
    Some(FormatError::ManifestSizeExceedsLimit),
  )
}

///|
test "generated full casefold table is sorted, unique, and fully used" {
  assert_eq(unicode_version, "16.0.0")
  let n = full_casefold_keys.length()
  assert_eq(n, 1557) // C=1453 + F=104 from CaseFolding-16.0.0.txt
  assert_eq(full_casefold_values.length(), n)
  let mut i = 0
  while i < n {
    if i > 0 {
      assert_true(full_casefold_keys[i - 1] < full_casefold_keys[i])
    }
    let source = full_casefold_keys[i].unsafe_to_char().to_string()
    let expected = full_casefold_values[i]
    assert_true(expected.length() > 0)
    assert_eq(full_casefold(source), expected)
    // Binary lookup agrees with the table for every generated key.
    assert_eq(lookup_full_casefold(full_casefold_keys[i]), Some(expected))
    // The single source code point is not its own fold mapping.
    assert_true(source != expected)
    i = i + 1
  }
  // Identity lookups are absent.
  assert_eq(lookup_full_casefold(0x61), None)
  assert_eq(lookup_full_casefold(0x110000), None)
  // Spot checks for status F (full) and C (common) mappings.
  assert_eq(lookup_full_casefold(0x00DF), Some("ss"))
  assert_eq(lookup_full_casefold(0xFB03), Some("ffi"))
  assert_eq(lookup_full_casefold(0x0130), Some("i\u{0307}"))
  // Turkic-only status T must not be present: U+0049 maps to "i" (C), not
  // dotless i, and U+0130 maps to "i" + U+0307 (F), not plain "i".
  assert_eq(full_casefold("I"), "i")
  assert_eq(full_casefold("\u{0130}"), "i\u{0307}")
}

///|
test "footer body is exactly the hashed 216-byte prefix" {
  let footer = Footer::build(
    payload_size=82UL,
    manifest_size=768UL,
    entry_count=5UL,
    chunk_count=4UL,
    payload_sha256=sha256_empty,
    manifest_sha256=sha256_empty,
  )
  let body = encode_footer_body(footer)
  assert_eq(body.length(), 216)
  assert_eq(body.length(), footer_hashed_size)
  let bytes = encode_footer(footer)
  assert_true(bytes[0:216].to_owned() == body)
  assert_true(bytes[216:248].to_owned() == sha256_bytes(body))
}
