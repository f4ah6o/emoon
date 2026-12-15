///|
/// Writable user-profile persistence store strictly separated from the
/// read-only embedded VFS (Spec Section 5.1 & 6 A05).
///
/// Guarantees:
/// - Rejects path traversal (`..`), absolute paths, and null bytes so writes
///   can NEVER escape `user_data_dir` or touch the read-only VFS.
/// - Persists and reloads settings, window state, and conversation history
///   cleanly across process restarts.
pub struct ProfileStore {
  user_data_dir : String
}

///|
pub fn ProfileStore::new(user_data_dir : String) -> ProfileStore {
  { user_data_dir, }
}

///|
fn validate_profile_relpath(rel : String) -> Result[String, String] {
  if rel == "" ||
    rel.has_prefix("/") ||
    rel.has_prefix("\\") ||
    rel.contains("..") ||
    rel.contains("\u0000") {
    return Err("invalid profile relative path: " + rel)
  }
  Ok(rel)
}

///|
fn ProfileStore::resolve_path(
  self : ProfileStore,
  rel : String,
) -> Result[String, String] {
  match validate_profile_relpath(rel) {
    Err(e) => Err(e)
    Ok(clean) => Ok(self.user_data_dir + "/" + clean)
  }
}

///|
pub fn ProfileStore::write_text(
  self : ProfileStore,
  rel : String,
  content : String,
) -> Result[Unit, String] {
  let full = match self.resolve_path(rel) {
    Ok(p) => p
    Err(e) => return Err(e)
  }
  try {
    if !@fs.path_exists(self.user_data_dir) {
      @fs.create_dir(self.user_data_dir)
    }
    @fs.write_string_to_file(full, content)
    Ok(())
  } catch {
    _ => Err("failed to write profile file: " + rel)
  }
}

///|
pub fn ProfileStore::read_text(
  self : ProfileStore,
  rel : String,
) -> Result[String, String] {
  let full = match self.resolve_path(rel) {
    Ok(p) => p
    Err(e) => return Err(e)
  }
  try {
    Ok(@fs.read_file_to_string(full))
  } catch {
    _ => Err("failed to read profile file: " + rel)
  }
}

///|
pub fn ProfileStore::exists(self : ProfileStore, rel : String) -> Bool {
  match self.resolve_path(rel) {
    Ok(p) => @fs.path_exists(p)
    Err(_) => false
  }
}
