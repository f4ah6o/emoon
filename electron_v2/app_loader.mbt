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
      let main_entry = if main_raw.has_prefix("./") {
        main_raw.exact_view(start=2).to_owned()
      } else {
        main_raw
      }
      let is_esm = match obj.get("type") {
        Some(String(t)) => t == "module"
        _ => main_entry.has_suffix(".mjs")
      }
      match vfs.stat(main_entry) {
        None => Err("package.json main entry not found in VFS: " + main_entry)
        Some(_) => Ok({ name, version, main_entry, is_esm })
      }
    }
    _ => Err("package.json root must be a JSON object")
  }
}
