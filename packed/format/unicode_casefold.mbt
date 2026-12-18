///|
/// Pinned Unicode version used for both NFC normalization and full case
/// folding. NFC comes from moonbit-community/normalization@0.5.0 (and its
/// moonbit-community/ucd@0.5.0 data), which both advertise Unicode 16.0.0.
/// The full case folding table in unicode_casefold_data.mbt is generated
/// from CaseFolding-16.0.0.txt (statuses C and F) by tools/gen_casefold.py.
pub let unicode_version : String = "16.0.0"

///|
/// Binary search in the generated full case folding table.
fn lookup_full_casefold(cp : Int) -> String? {
  let mut lo = 0
  let mut hi = full_casefold_keys.length()
  while lo < hi {
    let mid = (lo + hi) / 2
    let key = full_casefold_keys[mid]
    if key == cp {
      return Some(full_casefold_values[mid])
    }
    if key < cp {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  None
}

///|
/// Normalize a String to Unicode NFC. Uses the reviewed pure-MoonBit
/// implementation from moonbit-community/normalization (Unicode 16.0.0).
pub fn normalize_nfc(s : String) -> String {
  @normalization.nfc(s)
}

///|
/// True iff `s` is already in Unicode NFC.
pub fn is_nfc(s : String) -> Bool {
  normalize_nfc(s) == s
}

///|
/// Locale-independent Unicode full case folding (default full case folding,
/// CaseFolding.txt statuses C and F, Unicode 16.0.0). This is a per-code-point
/// mapping; result order follows the input and no normalization is applied.
pub fn full_casefold(s : String) -> String {
  let out = StringBuilder()
  for ch in s {
    let cp = ch.to_int()
    if cp >= 0x41 && cp <= 0x5A {
      out.write_char((cp + 0x20).unsafe_to_char())
    } else {
      match lookup_full_casefold(cp) {
        Some(mapped) => out.write_string(mapped)
        None => out.write_char(ch)
      }
    }
  }
  out.to_string()
}

///|
/// Portable canonical caseless key:
/// NFC(full_unicode_casefold(NFC(path_utf8))).
///
/// Two paths with equal keys collide caselessly and may not both appear in a
/// v2 manifest. Paths themselves must already be NFC; this function applies
/// NFC to its input so callers can also use it on arbitrary Unicode text.
pub fn caseless_key(path : String) -> String {
  normalize_nfc(full_casefold(normalize_nfc(path)))
}
