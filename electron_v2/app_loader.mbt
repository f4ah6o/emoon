///|
/// Resolved metadata from an embedded Electron app's `package.json` in read-only VFS
/// (Spec Section 3.1: resolve `main` from embedded `package.json` without hardcoding).
#derive(Eq)
pub(all) struct AppManifest {
  name : String
  version : String
  main_entry : String
  is_esm : Bool
}

///|
/// Resolve an Electron application's entrypoint and metadata from `package.json` inside `vfs`.
pub fn resolve_app_manifest(vfs : @assets.Vfs) -> Result[AppManifest, String] {
  let raw = match vfs.get_utf8("package.json") {
    Some(s) => s
    None => return Err("missing package.json in embedded VFS")
  }
  let parsed = try {
    @json.parse(raw)
  } catch {
    _ => return Err("invalid JSON in embedded package.json")
  }
  match parsed {
    Object(obj) => {
      let name = match obj.get("name") {
        Some(String(s)) => s
        _ => "emoon-app"
      }
      let version = match obj.get("version") {
        Some(String(s)) => s
        _ => "0.0.0"
      }
      let main_raw = match obj.get("main") {
        Some(String(s)) => s
        _ => "index.js"
      }
      let main_entry = normalize_main_entry(main_raw)
      if !is_valid_relative_entry(main_entry) {
        return Err("invalid package.json main entry")
      }
      match resolve_vfs_main_entry(vfs, main_entry) {
        None => Err("package.json main entry not found in VFS: " + main_entry)
        Some(resolved) =>
          Ok({ name, version, main_entry: resolved, is_esm: detect_is_esm(obj, resolved) })
      }
    }
    _ => Err("package.json root must be a JSON object")
  }
}

///|
fn join_app_path(root : String, relative : String) -> String {
  if root.has_suffix("/") {
    root + relative
  } else {
    root + "/" + relative
  }
}

///|
fn normalize_main_entry(main_raw : String) -> String {
  let mut entry = main_raw
  while entry.has_prefix("./") {
    entry = entry.exact_view(start=2).to_owned()
  }
  while entry.length() > 1 && entry.has_suffix("/") {
    entry = entry.exact_view(start=0, end=entry.length() - 1).to_owned()
  }
  entry
}

///|
fn is_valid_relative_entry(entry : String) -> Bool {
  entry != "" && !entry.has_prefix("/") && !entry.split("/").contains("..")
}

///|
fn resolve_vfs_main_entry(vfs : @assets.Vfs, entry : String) -> String? {
  if vfs.stat(entry) is Some(_) {
    return Some(entry)
  }
  for ext in [".js", ".cjs", ".mjs"] {
    let candidate = entry + ext
    if vfs.stat(candidate) is Some(_) {
      return Some(candidate)
    }
  }
  let sub_pkg = entry + "/package.json"
  if vfs.get_utf8(sub_pkg) is Some(sub_raw) {
    let sub_parsed = try {
      Some(@json.parse(sub_raw))
    } catch {
      _ => None
    }
    match sub_parsed {
      Some(Object(sub_obj)) =>
        match sub_obj.get("main") {
          Some(String(sub_main)) => {
            let rel = normalize_main_entry(sub_main)
            if is_valid_relative_entry(rel) {
              let nested = entry + "/" + rel
              if vfs.stat(nested) is Some(_) {
                return Some(nested)
              }
              for ext in [".js", ".cjs", ".mjs"] {
                if vfs.stat(nested + ext) is Some(_) {
                  return Some(nested + ext)
                }
              }
            }
          }
          _ => ()
        }
      _ => ()
    }
  }
  for idx in ["/index.js", "/index.cjs", "/index.mjs"] {
    let candidate = entry + idx
    if vfs.stat(candidate) is Some(_) {
      return Some(candidate)
    }
  }
  None
}

///|
fn is_existing_file(path : String) -> Bool {
  try {
    @fs.is_file(path)
  } catch {
    _ => false
  }
}

///|
fn is_existing_dir(path : String) -> Bool {
  try {
    @fs.is_dir(path)
  } catch {
    _ => false
  }
}

///|
fn resolve_dir_main_entry(app_dir : String, entry : String) -> String? {
  let base = join_app_path(app_dir, entry)
  if is_existing_file(base) {
    return Some(entry)
  }
  for ext in [".js", ".cjs", ".mjs"] {
    let candidate = entry + ext
    if is_existing_file(join_app_path(app_dir, candidate)) {
      return Some(candidate)
    }
  }
  if is_existing_dir(base) {
    let sub_pkg = join_app_path(base, "package.json")
    if is_existing_file(sub_pkg) {
      let sub_raw = try {
        Some(@fs.read_file_to_string(sub_pkg))
      } catch {
        _ => None
      }
      match sub_raw {
        Some(text) => {
          let sub_parsed = try {
            Some(@json.parse(text))
          } catch {
            _ => None
          }
          match sub_parsed {
            Some(Object(sub_obj)) =>
              match sub_obj.get("main") {
                Some(String(sub_main)) => {
                  let rel = normalize_main_entry(sub_main)
                  if is_valid_relative_entry(rel) {
                    let nested = entry + "/" + rel
                    if is_existing_file(join_app_path(app_dir, nested)) {
                      return Some(nested)
                    }
                    for ext in [".js", ".cjs", ".mjs"] {
                      let with_ext = nested + ext
                      if is_existing_file(join_app_path(app_dir, with_ext)) {
                        return Some(with_ext)
                      }
                    }
                  }
                }
                _ => ()
              }
            _ => ()
          }
        }
        None => ()
      }
    }
    for idx in ["/index.js", "/index.cjs", "/index.mjs"] {
      let candidate = entry + idx
      if is_existing_file(join_app_path(app_dir, candidate)) {
        return Some(candidate)
      }
    }
  }
  None
}

///|
fn detect_is_esm(obj : Map[String, Json], resolved_entry : String) -> Bool {
  if resolved_entry.has_suffix(".mjs") {
    true
  } else if resolved_entry.has_suffix(".cjs") {
    false
  } else {
    match obj.get("type") {
      Some(String(t)) => t == "module"
      _ => false
    }
  }
}

///|
/// Resolve an Electron application's `package.json` entrypoint from a read-only
/// application directory on disk. The directory is never modified; the returned
/// `main_entry` is relative to it and uses `/` separators.
pub fn resolve_app_manifest_dir(
  app_dir : String,
) -> Result[AppManifest, String] {
  if app_dir == "" {
    return Err("empty application directory")
  }
  let package_path = join_app_path(app_dir, "package.json")
  let raw = try {
    @fs.read_file_to_string(package_path)
  } catch {
    _ => return Err("missing or unreadable package.json in application directory")
  }
  let parsed = try {
    @json.parse(raw)
  } catch {
    _ => return Err("invalid JSON in application package.json")
  }
  match parsed {
    Object(obj) => {
      let name = match obj.get("name") {
        Some(String(s)) => s
        _ => "emoon-app"
      }
      let version = match obj.get("version") {
        Some(String(s)) => s
        _ => "0.0.0"
      }
      let main_raw = match obj.get("main") {
        Some(String(s)) => s
        _ => "index.js"
      }
      let main_entry = normalize_main_entry(main_raw)
      if !is_valid_relative_entry(main_entry) {
        return Err("invalid package.json main entry")
      }
      match resolve_dir_main_entry(app_dir, main_entry) {
        None =>
          Err("package.json main entry not found in application directory: " + main_entry)
        Some(resolved) =>
          Ok({ name, version, main_entry: resolved, is_esm: detect_is_esm(obj, resolved) })
      }
    }
    _ => Err("package.json root must be a JSON object")
  }
}

///|
/// Parse a JSON manifest (`{ "files": [{ "relativePath", "byteLength", "sha256" }] }`)
/// generated by `scripts/pack_vfs.mjs` or `pin_baseline.mjs` and verify every entry
/// against the embedded read-only VFS (Spec Section 1 & A01).
pub fn verify_manifest_json(
  vfs : @assets.Vfs,
  manifest_json : String,
) -> Result[Int, Array[String]] {
  let parsed = try {
    @json.parse(manifest_json)
  } catch {
    _ => return Err(["invalid manifest JSON"])
  }
  let files_arr = match parsed {
    Object(obj) =>
      match obj.get("files") {
        Some(Array(arr)) => arr
        _ => return Err(["manifest JSON missing 'files' array"])
      }
    _ => return Err(["manifest JSON root must be an object"])
  }
  let entries : Array[@assets.ManifestEntry] = []
  for item in files_arr {
    match item {
      Object(f) => {
        let path = match f.get("relativePath") {
          Some(String(s)) => s
          _ => return Err(["manifest entry missing relativePath"])
        }
        let byte_length = match f.get("byteLength") {
          Some(Number(n, ..)) => n.to_int()
          _ => return Err(["manifest entry missing byteLength for " + path])
        }
        let sha256 = match f.get("sha256") {
          Some(String(s)) => s
          _ => return Err(["manifest entry missing sha256 for " + path])
        }
        entries.push({ relative_path: path, byte_length, sha256 })
      }
      _ => return Err(["manifest entry must be an object"])
    }
  }
  match vfs.verify_manifest(entries) {
    Ok(_) => Ok(entries.length())
    Err(mismatches) => Err(mismatches)
  }
}
