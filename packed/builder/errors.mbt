///|
/// Pure builder errors. Path-policy failures include the offending path and
/// the underlying `@format.FormatError` reason; compression and metadata
/// failures include the underlying typed error rendered for diagnostics.
#derive(Eq, Debug)
pub(all) suberror BuildError {
  BuildError(String)
}

///|
pub fn BuildError::message(self : BuildError) -> String {
  match self {
    BuildError(text) => text
  }
}
