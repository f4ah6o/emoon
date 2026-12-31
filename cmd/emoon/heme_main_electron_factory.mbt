///|
/// Electron virtual module factory wrapper for the `f4ah6o/heme` Main realm.
let prepared_electron_factory_cache : Ref[(String, String)?] = { val: None }

///|
fn prepare_electron_factory_js(raw : String) -> String {
  match prepared_electron_factory_cache.val {
    Some((cached_raw, cached_out)) if cached_raw == raw => return cached_out
    _ => ()
  }
  let buf = StringBuilder::new()
  buf.write_string(
    "globalThis.__emoonCreateElectronModule = function(http, crypto, execFile, EventEmitter, Readable, homedir, tmpdir, dirname, isAbsolute, join, resolve, fileURLToPath, pathToFileURL) {\n",
  )
  for line_view in raw.split("\n") {
    let trimmed = line_view.trim()
    if trimmed.has_prefix("import ") {
      continue
    }
    if line_view.contains("export function createElectronModule") {
      buf.write_string(
        line_view.to_owned().replace_all(
          old="export function createElectronModule",
          new="function createElectronModule",
        ),
      )
    } else {
      buf.write_string(line_view.to_owned())
    }
    buf.write_string("\n")
  }
  buf.write_string("return createElectronModule;\n};\n")
  let out = @heme_renderer.compact_js_source(buf.to_string())
  prepared_electron_factory_cache.val = Some((raw, out))
  out
}
