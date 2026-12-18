///|
test "Unicode version is pinned to 16.0.0 for NFC and case folding" {
  assert_eq(@format.unicode_version, "16.0.0")
}

///|
test "NFC normalization and NFC predicate" {
  assert_true(@format.is_nfc("plain/ascii-name_1.txt"))
  assert_true(@format.is_nfc("caf\u{00E9}"))
  assert_true(!@format.is_nfc("cafe\u{0301}"))
  assert_true(@format.is_nfc("\u{00C5}"))
  assert_true(!@format.is_nfc("A\u{030A}"))
  assert_eq(@format.normalize_nfc("e\u{0301}"), "\u{00E9}")
  assert_eq(@format.normalize_nfc("cafe\u{0301}"), "caf\u{00E9}")
  // Hangul conjoining Jamo compose to the precomposed syllable.
  assert_eq(@format.normalize_nfc("\u{1112}\u{1161}\u{11AB}"), "\u{D55C}")
  assert_true(@format.is_nfc("\u{D55C}"))
  assert_true(!@format.is_nfc("\u{1112}\u{1161}\u{11AB}"))
  // Canonical ordering and composition.
  assert_eq(@format.normalize_nfc("a\u{0323}\u{0301}"), "\u{1EA1}\u{0301}")
  assert_true(@format.is_nfc("\u{1EA1}\u{0301}"))
  assert_true(!@format.is_nfc("a\u{0323}\u{0301}"))
  // A leading combining mark has no starter to compose with and stays NFD-like.
  assert_eq(@format.normalize_nfc("\u{0301}e"), "\u{0301}e")
}

///|
test "full casefold covers ASCII, Latin, Greek, ligatures, and astral planes" {
  assert_eq(@format.full_casefold("ABCxyz-123"), "abcxyz-123")
  assert_eq(@format.full_casefold("Stra\u{00DF}e"), "strasse")
  assert_eq(@format.full_casefold("\u{1E9E}"), "ss") // capital sharp s
  assert_eq(@format.full_casefold("\u{00B5}"), "\u{03BC}") // micro sign -> Greek mu
  assert_eq(@format.full_casefold("\u{0130}"), "i\u{0307}") // dotted capital I
  // Default full folding is locale-independent: no Turkic dotless-i rule.
  assert_eq(@format.full_casefold("I"), "i")
  assert_eq(@format.full_casefold("I\u{0307}"), "i\u{0307}")
  // Final sigma folds to ordinary sigma; no context-sensitive final-sigma form.
  assert_eq(@format.full_casefold("\u{03A3}\u{03C2}\u{03C3}"), "\u{03C3}\u{03C3}\u{03C3}")
  assert_eq(@format.full_casefold("\u{039F}\u{03A3}"), "\u{03BF}\u{03C3}")
  assert_eq(@format.full_casefold("\u{FB00}"), "ff")
  assert_eq(@format.full_casefold("\u{FB01}"), "fi")
  assert_eq(@format.full_casefold("\u{FB03}"), "ffi")
  assert_eq(@format.full_casefold("\u{FB04}"), "ffl")
  assert_eq(@format.full_casefold("\u{01C5}"), "\u{01C6}") // titlecase dz
  assert_eq(@format.full_casefold("\u{01C4}"), "\u{01C6}")
  assert_eq(@format.full_casefold("\u{212A}"), "k") // Kelvin sign
  assert_eq(@format.full_casefold("\u{017F}"), "s") // long s
  assert_eq(@format.full_casefold("\u{0149}"), "\u{02BC}n")
  assert_eq(@format.full_casefold("\u{0587}"), "\u{0565}\u{0582}")
  assert_eq(@format.full_casefold("\u{1F88}"), "\u{1F00}\u{03B9}")
  assert_eq(@format.full_casefold("\u{10400}"), "\u{10428}") // astral Deseret
  // Unicode 16.0.0 additions prove the table is pinned to Unicode 16 data.
  assert_eq(@format.full_casefold("\u{1C89}"), "\u{1C8A}") // Cyrillic Tje
  assert_eq(@format.full_casefold("\u{10D50}"), "\u{10D70}") // Garay
  assert_eq(@format.caseless_key("\u{1C89}"), "\u{1C8A}")
}

///|
test "canonical caseless key = NFC(full_casefold(NFC(path)))" {
  assert_eq(@format.caseless_key("Readme"), "readme")
  assert_eq(@format.caseless_key("README"), "readme")
  assert_eq(@format.caseless_key("Stra\u{00DF}e"), "strasse")
  assert_eq(@format.caseless_key("\u{1E9E}"), "ss")
  assert_eq(@format.caseless_key("\u{0130}"), "i\u{0307}")
  assert_eq(@format.caseless_key("i\u{0307}"), "i\u{0307}")
  assert_eq(@format.caseless_key("\u{00E9}"), "\u{00E9}")
  assert_eq(@format.caseless_key("E\u{0301}"), "\u{00E9}")
  // The key itself normalizes first, even though v2 paths reject non-NFC input.
  assert_eq(@format.caseless_key("e\u{0301}"), "\u{00E9}")
  assert_eq(@format.caseless_key("cafe\u{0301}"), "caf\u{00E9}")
  assert_eq(@format.caseless_key("\u{FB01}"), "fi")
  assert_eq(@format.caseless_key("\u{FB03}"), "ffi")
  assert_eq(@format.caseless_key("\u{03A3}"), "\u{03C3}")
  assert_eq(@format.caseless_key("\u{03C2}"), "\u{03C3}")
  assert_eq(@format.caseless_key("\u{212A}"), "k")
  assert_eq(@format.caseless_key("CAF\u{00C9}"), "caf\u{00E9}")
  // Full folding plus NFC recomposition: U+1F88 and U+1F00 U+03B9 collide.
  assert_eq(@format.caseless_key("\u{1F88}"), @format.caseless_key("\u{1F00}\u{03B9}"))
  assert_eq(@format.caseless_key("\u{1F88}"), "\u{1F00}\u{03B9}")
  // NFC of the folded result: U+0390 folds to iota + dialytika + tonos, which
  // NFC recomposes back to U+0390.
  assert_eq(@format.caseless_key("\u{0390}"), "\u{0390}")
}
