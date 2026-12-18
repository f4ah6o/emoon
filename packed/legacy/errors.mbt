///|
/// Strict read-only errors for the legacy Packed Format v1 reader. Variants
/// are deliberately separate from the v2 `@format.FormatError` so a v2 image
/// can never be mistaken for v1 metadata and diagnostics stay specific.
#derive(Eq, Debug)
pub(all) suberror LegacyError {
  FooterSizeInvalid
  FooterMagicMismatch
  FooterChecksumMismatch
  FooterVersionMismatch
  FooterLengthMismatch
  FooterFlagsNonZero
  FooterEntryCountExceedsLimit
  FileShorterThanFooter
  PayloadOffsetZero
  ManifestLengthInvalid
  IntegerOverflow
  ManifestDoesNotFollowPayload
  FooterNotAtEndOfFile
  PayloadBoundsInvalid
  ManifestHashMismatch
  ManifestTooShort
  ManifestTooLong
  ManifestMagicMismatch
  ManifestVersionMismatch
  ManifestFlagsNonZero
  ManifestCountMismatch
  ManifestEntryCountExceedsLimit
  ManifestEntryTruncated
  ManifestPathLengthInvalid
  ManifestExecutableNotBoolean
  ManifestPathTruncated
  ManifestTrailingBytes
  ManifestDuplicatePath
  ManifestEntriesNotSorted
  PathEmpty
  PathTooLong
  PathAbsolute
  PathTrailingSlash
  PathNulByte
  PathEmptyComponent
  PathTooLongComponent
  PathTraversalComponent
  PathTooDeep
  EntryCompressedLengthTooShort
  EntryExtentsNotContiguous
  EntryExtentOverflow
  PayloadNotExactlyCovered
}
