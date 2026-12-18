///|
test "valid paths include NFC Unicode, hidden names, and sibling prefixes" {
  assert_true(path_encode_error("a") == None)
  assert_true(path_encode_error("a/b") == None)
  assert_true(path_encode_error("a-b") == None)
  assert_true(path_encode_error("a.b") == None)
  assert_true(path_encode_error(".hidden") == None)
  assert_true(path_encode_error("...") == None)
  assert_true(path_encode_error("a/b/c.txt") == None)
  assert_true(path_encode_error("caf\u{00E9}") == None)
  assert_true(path_encode_error("\u{65E5}\u{672C}\u{8A9E}/\u{30D5}\u{30A1}\u{30A4}\u{30EB}.txt") == None)
  assert_true(path_encode_error("\u{D55C}\u{AE00}") == None)
  assert_eq(catch_validate_path("dir/file"), None)
  // Exact valid path roundtrips through manifest bytes.
  let manifest = manifest_of_paths(["caf\u{00E9}/\u{FB01}le.txt"])
  let bytes = must_manifest_bytes(manifest)
  let decoded = @format.decode_manifest(bytes)
  assert_eq(decoded, manifest)
  assert_eq(decoded.entries[0].path, "caf\u{00E9}/\u{FB01}le.txt")
}

///|
test "path rejects empty, absolute, trailing slash, empty/dot components" {
  assert_eq(
    path_encode_error(""),
    Some(@format.FormatError::PathEmpty),
  )
  assert_eq(
    path_encode_error("/"),
    Some(@format.FormatError::PathAbsolute),
  )
  assert_eq(
    path_encode_error("/a"),
    Some(@format.FormatError::PathAbsolute),
  )
  assert_eq(
    path_encode_error("//a"),
    Some(@format.FormatError::PathAbsolute),
  )
  assert_eq(
    path_encode_error("a/"),
    Some(@format.FormatError::PathTrailingSlash),
  )
  assert_eq(
    path_encode_error("a/b/"),
    Some(@format.FormatError::PathTrailingSlash),
  )
  assert_eq(
    path_encode_error("a//b"),
    Some(@format.FormatError::PathEmptyComponent),
  )
  assert_eq(
    path_encode_error("."),
    Some(@format.FormatError::PathDotComponent),
  )
  assert_eq(
    path_encode_error(".."),
    Some(@format.FormatError::PathDotComponent),
  )
  assert_eq(
    path_encode_error("a/./b"),
    Some(@format.FormatError::PathDotComponent),
  )
  assert_eq(
    path_encode_error("a/../b"),
    Some(@format.FormatError::PathDotComponent),
  )
  assert_eq(
    path_encode_error("../x"),
    Some(@format.FormatError::PathDotComponent),
  )
}

///|
test "path rejects NUL, ASCII controls, and backslash" {
  for path in ["a\u{0000}b", "\u{0000}", "a/b\u{0000}c"] {
    assert_eq(
      path_encode_error(path),
      Some(@format.FormatError::PathNulByte),
    )
  }
  for path in ["a\u{0001}b", "\u{001F}", "a/\u{007F}b", "a\tb", "a\nb", "a\rb"] {
    assert_eq(
      path_encode_error(path),
      Some(@format.FormatError::PathAsciiControl),
    )
  }
  assert_eq(
    path_encode_error("a\\b"),
    Some(@format.FormatError::PathBackslash),
  )
  assert_eq(
    path_encode_error("\\"),
    Some(@format.FormatError::PathBackslash),
  )
}

///|
test "path rejects strict invalid UTF-8 byte sequences" {
  assert_eq(
    catch_validate_path_bytes(b""),
    Some(@format.FormatError::PathEmpty),
  )
  let invalid : Array[Bytes] = [
    b"\xff",
    b"a/\x80",
    b"\xc0\xaf", // overlong '/'
    b"\xc1\xbf", // overlong
    b"\xe0\x80\xaf", // overlong
    b"\xed\xa0\x80", // UTF-16 surrogate U+D800
    b"\xed\xbf\xbf", // UTF-16 surrogate U+DFFF
    b"\xe2\x82", // truncated 3-byte sequence
    b"\xf0\x9f\x92", // truncated 4-byte sequence
    b"\xf4\x90\x80\x80", // above U+10FFFF
    b"\xf5\x80\x80\x80", // invalid lead byte
    b"a/\xc3", // truncated 2-byte sequence in second component
  ]
  for bytes in invalid {
    assert_eq(
      catch_validate_path_bytes(bytes),
      Some(@format.FormatError::PathInvalidUtf8),
    )
  }
  // Valid non-ASCII UTF-8 decodes and validates.
  assert_eq(@format.validate_path_bytes(b"caf\xc3\xa9"), "caf\u{00E9}")
  // Raw invalid UTF-8 inside a manifest path is rejected at decode.
  let bytes = must_manifest_bytes(base_single_store_manifest())
  assert_eq(
    catch_manifest_decode(patch_byte(bytes, 36, 0xFF)),
    Some(@format.FormatError::PathInvalidUtf8),
  )
}

///|
test "path rejects non-NFC spellings even when the host accepts them" {
  assert_eq(
    path_encode_error("e\u{0301}"),
    Some(@format.FormatError::PathNotNfc),
  )
  assert_eq(
    path_encode_error("cafe\u{0301}"),
    Some(@format.FormatError::PathNotNfc),
  )
  assert_eq(
    path_encode_error("A\u{030A}"),
    Some(@format.FormatError::PathNotNfc),
  )
  assert_eq(
    path_encode_error("\u{1112}\u{1161}\u{11AB}"),
    Some(@format.FormatError::PathNotNfc),
  )
  assert_eq(
    path_encode_error("a\u{0323}\u{0301}"),
    Some(@format.FormatError::PathNotNfc),
  )
  assert_eq(
    path_encode_error("dir/e\u{0301}/file"),
    Some(@format.FormatError::PathNotNfc),
  )
  // Precomposed NFC forms are accepted.
  assert_eq(path_encode_error("\u{00E9}"), None)
  assert_eq(path_encode_error("\u{00C5}"), None)
  // Raw NFD UTF-8 bytes are non-NFC at decode too.
  let nfd_manifest = raw_two_empty_entries_manifest("e\u{0301}", "z")
  assert_eq(
    catch_manifest_decode(nfd_manifest),
    Some(@format.FormatError::PathNotNfc),
  )
}

///|
test "path length, component length, and component count limits" {
  // Component length 255 valid / 256 invalid.
  let comp255 = "a".repeat(255)
  let comp256 = "a".repeat(256)
  assert_eq(path_encode_error(comp255), None)
  assert_eq(
    path_encode_error(comp256),
    Some(@format.FormatError::PathComponentTooLong),
  )
  assert_eq(
    path_encode_error("ok/" + comp256),
    Some(@format.FormatError::PathComponentTooLong),
  )
  // Component count 128 valid / 129 invalid.
  let parts128 : Array[String] = []
  let mut i = 0
  while i < 128 {
    parts128.push("a")
    i = i + 1
  }
  let path128 = join_slash(parts128)
  assert_eq(path_encode_error(path128), None)
  parts128.push("a")
  assert_eq(
    path_encode_error(join_slash(parts128)),
    Some(@format.FormatError::PathTooManyComponents),
  )
  // Path 4096 bytes valid: 15*255 + 254 + 1 + 16 separators = 4096.
  let parts4096 : Array[String] = []
  i = 0
  while i < 15 {
    parts4096.push(comp255)
    i = i + 1
  }
  parts4096.push("b".repeat(254))
  parts4096.push("c")
  let path4096 = join_slash(parts4096)
  assert_eq(path4096.length(), 4096)
  assert_eq(path_encode_error(path4096), None)
  // Roundtrip a maximum-length path through manifest bytes.
  let manifest = manifest_of_paths([path4096])
  let decoded = @format.decode_manifest(must_manifest_bytes(manifest))
  assert_eq(decoded.entries[0].path, path4096)
  // 4097 bytes rejected before any component/order checks.
  let parts4097 : Array[String] = []
  i = 0
  while i < 15 {
    parts4097.push(comp255)
    i = i + 1
  }
  parts4097.push("b".repeat(254))
  parts4097.push("cc")
  let path4097 = join_slash(parts4097)
  assert_eq(path4097.length(), 4097)
  assert_eq(
    path_encode_error(path4097),
    Some(@format.FormatError::PathTooLong),
  )
  assert_eq(
    path_encode_error("a".repeat(4097)),
    Some(@format.FormatError::PathTooLong),
  )
  // 4096-byte single component hits the component limit, not path length.
  assert_eq(
    path_encode_error("a".repeat(4096)),
    Some(@format.FormatError::PathComponentTooLong),
  )
}

///|
test "paths must be strictly sorted bytewise and unique" {
  assert_eq(
    paths_encode_error(["b", "a"]),
    Some(@format.FormatError::PathUnsorted),
  )
  assert_eq(
    paths_encode_error(["a", "a"]),
    Some(@format.FormatError::PathDuplicate),
  )
  assert_eq(
    paths_encode_error(["a/b", "a-b"]),
    Some(@format.FormatError::PathUnsorted),
  )
  assert_eq(
    paths_encode_error(["a/b", "a-b", "c"]),
    Some(@format.FormatError::PathUnsorted),
  )
  // Bytewise order: uppercase ASCII precedes lowercase, and UTF-8 preserves
  // code point order for multibyte characters.
  assert_eq(paths_encode_error(["B", "a"]), None)
  assert_eq(
    paths_encode_error(["A.txt", "B.txt", "a.md", "b.md"]),
    None,
  )
  assert_eq(
    paths_encode_error(["a-b", "a/b", "ab"]),
    None,
  )
  assert_eq(
    paths_encode_error(["Z", "a", "\u{00E9}", "\u{65E5}"]),
    None,
  )
  assert_eq(
    paths_encode_error(["\u{65E5}", "\u{00E9}"]),
    Some(@format.FormatError::PathUnsorted),
  )
  // Non-adjacent duplicate.
  assert_eq(
    paths_encode_error(["a", "b", "a"]),
    Some(@format.FormatError::PathUnsorted),
  )
}

///|
test "caseless collisions cover ASCII case, full folding, and non-adjacent entries" {
  assert_eq(
    paths_encode_error(["Readme", "readme"]),
    Some(@format.FormatError::CaselessCollision),
  )
  // Collision is detected even when non-colliding entries sort between them.
  assert_eq(
    paths_encode_error(["A", "B", "a"]),
    Some(@format.FormatError::CaselessCollision),
  )
  assert_eq(
    paths_encode_error(["ss", "\u{00DF}"]),
    Some(@format.FormatError::CaselessCollision),
  )
  assert_eq(
    paths_encode_error(["ss", "z", "\u{1E9E}"]),
    Some(@format.FormatError::CaselessCollision),
  )
  assert_eq(
    paths_encode_error(["fi", "\u{FB01}"]),
    Some(@format.FormatError::CaselessCollision),
  )
  assert_eq(
    paths_encode_error(["ffi", "\u{FB03}"]),
    Some(@format.FormatError::CaselessCollision),
  )
  // U+0130 and i + combining dot above have the same NFC(casefold) key.
  assert_eq(
    paths_encode_error(["i\u{0307}", "\u{0130}"]),
    Some(@format.FormatError::CaselessCollision),
  )
  // ASCII K/k collide caselessly.
  assert_eq(
    paths_encode_error(["K", "k"]),
    Some(@format.FormatError::CaselessCollision),
  )
  // Kelvin sign U+212A has a canonical decomposition to K, so it is non-NFC
  // and rejected by path policy before caseless comparison.
  assert_eq(
    paths_encode_error(["k", "\u{212A}"]),
    Some(@format.FormatError::PathNotNfc),
  )
  assert_eq(
    paths_encode_error(["\u{017F}", "s"]),
    Some(@format.FormatError::PathUnsorted),
  )
  assert_eq(
    paths_encode_error(["s", "\u{017F}"]),
    Some(@format.FormatError::CaselessCollision),
  )
  assert_eq(
    paths_encode_error(["\u{03A3}", "\u{03C2}", "\u{03C3}"]),
    Some(@format.FormatError::CaselessCollision),
  )
  assert_eq(
    paths_encode_error(["\u{1F00}\u{03B9}", "\u{1F88}"]),
    Some(@format.FormatError::CaselessCollision),
  )
  assert_eq(
    paths_encode_error(["Dir/File", "dir/file"]),
    Some(@format.FormatError::CaselessCollision),
  )
  assert_eq(
    paths_encode_error(["\u{00C4}", "\u{00E4}"]),
    Some(@format.FormatError::CaselessCollision),
  )
  assert_eq(
    paths_encode_error(["\u{00C9}", "\u{00E9}"]),
    Some(@format.FormatError::CaselessCollision),
  )
  // Decoder runs the same caseless collision check on wire entries.
  let raw_collision = raw_two_empty_entries_manifest("Readme", "readme")
  assert_eq(
    catch_manifest_decode(raw_collision),
    Some(@format.FormatError::CaselessCollision),
  )
  // Distinct caseless keys are allowed.
  assert_eq(paths_encode_error(["Readme.md", "readme.txt"]), None)
  assert_eq(paths_encode_error(["A", "a.txt"]), None)
  assert_eq(paths_encode_error(["A.txt", "a"]), None)
  assert_eq(paths_encode_error(["dir/File", "dir/file.txt"]), None)
}

///|
test "component-wise directory/file conflicts reject proper directory prefixes only" {
  assert_eq(
    paths_encode_error(["a", "a/b"]),
    Some(@format.FormatError::PathDirectoryFileConflict),
  )
  assert_eq(
    paths_encode_error(["a", "a/b/c"]),
    Some(@format.FormatError::PathDirectoryFileConflict),
  )
  assert_eq(
    paths_encode_error(["a/b", "a/b/c"]),
    Some(@format.FormatError::PathDirectoryFileConflict),
  )
  // Conflict is detected even when sibling names sort between a and a/b.
  assert_eq(
    paths_encode_error(["a", "a!", "a/b"]),
    Some(@format.FormatError::PathDirectoryFileConflict),
  )
  // Plain string prefixes that are not component prefixes are allowed.
  assert_eq(paths_encode_error(["a", "ab"]), None)
  assert_eq(paths_encode_error(["a", "a-b"]), None)
  assert_eq(paths_encode_error(["a", "a.b"]), None)
  assert_eq(paths_encode_error(["a", "a b"]), None)
  assert_eq(paths_encode_error(["a/b", "ab"]), None)
  assert_eq(paths_encode_error(["a/b", "a/bc"]), None)
  // Decode path also rejects a conflicting manifest (not only encode).
  let conflict_manifest = @format.Manifest::new(
    entries=[
      empty_entry("a", 0UL, 0UL),
      empty_entry("a/b", 0UL, 0UL),
    ],
    chunks=[],
  )
  assert_eq(
    catch_manifest_encode(conflict_manifest),
    Some(@format.FormatError::PathDirectoryFileConflict),
  )
  // Build raw bytes with the same two entries by encoding them individually is
  // impossible (encoder rejects), so verify the decoder via a hand-built
  // manifest header + two entry records.
  let raw_manifest = raw_two_empty_entries_manifest("a", "a/b")
  assert_eq(
    catch_manifest_decode(raw_manifest),
    Some(@format.FormatError::PathDirectoryFileConflict),
  )
}

///|
/// Hand-build a manifest header with two empty entries using the documented
/// binary layout; used for decoder-only rejection checks.
fn raw_two_empty_entries_manifest(path1 : String, path2 : String) -> Bytes {
  let out = @buffer.Buffer(capacity=200)
  out.write_bytesview(b"EMANIF02")
  out.write_uint16_le(2U.to_uint16())
  out.write_uint16_le(32U.to_uint16())
  out.write_uint_le(0U)
  out.write_uint64_le(2UL)
  out.write_uint64_le(0UL)
  for path in [path1, path2] {
    let p : Bytes = @utf8.encode(path)
    out.write_uint_le(p.length().reinterpret_as_uint())
    out.write_bytesview(p)
    out.write_byte(1U.to_byte())
    out.write_byte(0U.to_byte())
    out.write_uint16_le(0U.to_uint16())
    out.write_uint64_le(0UL)
    out.write_bytesview(@format.sha256_empty)
    out.write_uint64_le(0UL)
    out.write_uint64_le(0UL)
  }
  out.to_bytes()
}
