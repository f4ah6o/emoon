///|
/// One raw scanned regular file. `path_bytes` are the exact filesystem bytes
/// of the relative path, so invalid UTF-8 is rejected by `@format` rather
/// than being silently repaired or lossily decoded.
#derive(Eq, Debug)
pub(all) struct SourceEntry {
  path_bytes : Bytes
  executable : Bool
}

///|
pub fn SourceEntry::new(path : String, executable? : Bool = false) -> SourceEntry {
  { path_bytes: @utf8.encode(path), executable }
}

///|
pub fn SourceEntry::raw(path_bytes : Bytes, executable? : Bool = false) -> SourceEntry {
  { path_bytes, executable }
}

///|
/// A validated, bytewise-sorted regular-file entry ready for streaming.
#derive(Eq, Debug)
pub(all) struct PlannedEntry {
  path : String
  executable : Bool
}

///|
/// Unsigned bytewise lexicographic comparison of two encoded UTF-8 paths.
pub fn compare_path_bytes(left : Bytes, right : Bytes) -> Int {
  let left_len = left.length()
  let right_len = right.length()
  let common = if left_len < right_len { left_len } else { right_len }
  let mut index = 0
  while index < common {
    let a = left[index].to_int()
    let b = right[index].to_int()
    if a != b {
      return if a < b { -1 } else { 1 }
    }
    index += 1
  }
  if left_len < right_len {
    -1
  } else if left_len > right_len {
    1
  } else {
    0
  }
}

///|
/// Validate an already bytewise-sorted planned entry list with the exact v2
/// path policy: strict UTF-8, NFC, control/backslash/NUL rejection, component
/// and length limits, duplicate rejection, caseless collisions, and
/// component-wise directory/file conflicts. This mirrors the checks
/// `@format.validate_manifest` performs before any output is touched.
fn validate_planned(plan : Array[PlannedEntry]) -> Unit raise BuildError {
  if plan.length().to_uint64() > @format.max_entry_count {
    raise BuildError(
      "too many entries: \{plan.length()} exceeds \{@format.max_entry_count}",
    )
  }
  let seen_paths : Map[Bytes, Unit] = Map([])
  let seen_caseless : Map[String, String] = Map([])
  let mut previous : Bytes? = None
  for entry in plan {
    @format.validate_path(entry.path) catch {
      error =>
        raise BuildError(
          "invalid path \"\{entry.path}\": \{@debug.to_string(error)}",
        )
    }
    let raw : Bytes = @utf8.encode(entry.path)
    match previous {
      Some(last) => {
        let order = compare_path_bytes(last, raw)
        if order == 0 {
          raise BuildError("duplicate path: \"\{entry.path}\"")
        }
        if order > 0 {
          raise BuildError("paths are not sorted bytewise: \"\{entry.path}\"")
        }
      }
      None => ()
    }
    let caseless = @format.caseless_key(entry.path)
    match seen_caseless.get(caseless) {
      Some(other) =>
        raise BuildError(
          "caseless path collision: \"\{other}\" and \"\{entry.path}\"",
        )
      None => seen_caseless.set(caseless, entry.path)
    }
    let mut index = 0
    while index < raw.length() {
      if raw[index].to_int() == 0x2F {
        let prefix = raw[0:index].to_owned()
        match seen_paths.get(prefix) {
          Some(_) =>
            raise BuildError(
              "directory/file conflict: \"\{raw[0:index].to_string()}\" and \"\{entry.path}\"",
            )
          None => ()
        }
      }
      index += 1
    }
    seen_paths.set(raw, ())
    previous = Some(raw)
  }
}

///|
fn planned_from_sorted(sorted : Array[SourceEntry]) -> Array[PlannedEntry] raise BuildError {
  let plan : Array[PlannedEntry] = []
  for entry in sorted {
    let path = @format.validate_path_bytes(entry.path_bytes[:]) catch {
      error =>
        raise BuildError(
          "invalid path \"\{@utf8.decode_lossy(entry.path_bytes[:])}\": \{@debug.to_string(error)}",
        )
    }
    plan.push({ path, executable: entry.executable })
  }
  validate_planned(plan)
  plan
}

///|
/// Deterministically sort raw scanned entries bytewise by encoded UTF-8 path
/// and validate every path-policy rule before any output is created. Duplicate
/// logical paths, non-NFC spellings, invalid UTF-8, caseless collisions, and
/// directory/file conflicts are rejected here.
pub fn plan_entries(entries : Array[SourceEntry]) -> Array[PlannedEntry] raise BuildError {
  let sorted : Array[SourceEntry] = []
  for entry in entries {
    sorted.push({ path_bytes: entry.path_bytes, executable: entry.executable })
  }
  sorted.sort_by(fn(left, right) {
    compare_path_bytes(left.path_bytes, right.path_bytes)
  })
  planned_from_sorted(sorted)
}
