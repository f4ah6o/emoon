///|
/// Extractor failures. `BareImage` is distinct from `InvalidImage`: a valid
/// carrier without a v2 image is bare, while damaged v2 metadata or payload
/// is invalid and must never be reported as bare.
#derive(Eq, Debug)
pub(all) suberror ExtractError {
  BareImage
  InvalidImage(String)
  CacheError(String)
  IoError(String)
}

///|
pub fn ExtractError::message(self : ExtractError) -> String {
  match self {
    BareImage => "bare image (no v2 packed payload)"
    InvalidImage(text) => "invalid packed image: \{text}"
    CacheError(text) => "extraction cache error: \{text}"
    IoError(text) => "extraction IO error: \{text}"
  }
}

///|
/// Result of probing an image without extracting it.
#derive(Eq, Debug)
pub(all) enum ProbeResult {
  Bare
  Invalid(String)
  Valid
}
