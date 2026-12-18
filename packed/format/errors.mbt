///|
/// Inspection kinds rejected by the Packed Format v2 footer, manifest,
/// path policy, metadata cross-checks, and digest helpers.
///
/// Every rejection raises one of these variants instead of a free-form
/// string, so callers and tests can distinguish the exact rule that failed.
#derive(Eq, Debug)
pub(all) suberror FormatError {
  // Footer wire format and layout.
  FooterSizeInvalid
  FooterMagicStartMismatch
  FooterMagicEndMismatch
  FooterLengthInvalid
  UnsupportedFormatVersion
  ReservedFlagsNonZero
  ReservedBytesNonZero
  IntegerOverflow
  PayloadOffsetNonZero
  ManifestOffsetInconsistent
  ImageSizeInconsistent
  ImageExtentMismatch
  ManifestSizeExceedsLimit
  EntryCountExceedsLimit
  ChunkCountExceedsLimit
  FooterHashMismatch
  DigestLengthInvalid

  // Manifest wire format.
  ManifestTooShort
  ManifestMagicMismatch
  UnsupportedManifestVersion
  ManifestHeaderLengthInvalid
  ManifestFlagsNonZero
  EntryTruncated
  ChunkTruncated
  ManifestTrailingBytes
  InvalidEntryType
  InvalidEntryFlags
  EntryReservedNonZero
  InvalidCodec
  CodecFlagsNonZero
  ChunkReservedNonZero
  ChunkReserved2NonZero
  ChunkStoredLengthZero
  ChunkStoredLengthExceedsLimit
  ChunkPlaintextLengthZero
  ChunkPlaintextLengthExceedsLimit
  StoreLengthMismatch
  StoreHashMismatch
  ChunkOffsetStartNonZero
  ChunkOffsetGapOrOverlap

  // Entry/chunk ownership and empty-file conventions.
  EmptyFileFirstChunkNonZero
  EmptyFileHasChunks
  EmptyFileHashMismatch
  NonEmptyFileNoChunks
  ChunkRangeOverflow
  ChunkRangeOutOfBounds
  ChunkRangeNotContiguous
  EntryChunksNotExhausted
  EntryPlaintextSizeMismatch

  // Paths, normalization, ordering, and collisions.
  PathEmpty
  PathTooLong
  PathInvalidUtf8
  PathAbsolute
  PathTrailingSlash
  PathEmptyComponent
  PathDotComponent
  PathTooManyComponents
  PathComponentTooLong
  PathNulByte
  PathAsciiControl
  PathBackslash
  PathNotNfc
  PathUnsorted
  PathDuplicate
  CaselessCollision
  PathDirectoryFileConflict

  // Metadata cross-checks and digest verification helpers.
  EntryCountMismatch
  ChunkCountMismatch
  PayloadSizeMismatch
  ManifestSizeMismatch
  ManifestHashMismatch
  PayloadHashMismatch
  ChunkStoredLengthMismatch
  ChunkStoredHashMismatch
  ChunkPlaintextLengthMismatch
  ChunkPlaintextHashMismatch
  EntryPlaintextLengthMismatch
  EntryPlaintextHashMismatch
}
