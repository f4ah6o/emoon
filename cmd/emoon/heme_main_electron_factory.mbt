///|
/// Electron virtual module factory wrapper for the `f4ah6o/heme` Main realm.

///|
fn prepare_electron_factory_js(raw : String) -> String {
  let buf = StringBuilder::new()
  buf.write_string(
    "globalThis.__emoonCreateElectronModule = function(http, crypto, execFile, EventEmitter, Readable, homedir, tmpdir, dirname, isAbsolute, join, resolve, fileURLToPath, pathToFileURL) {\n",
  )
  for line_view in raw.split("\n") {
    let line = line_view.to_owned()
    if line.trim().to_owned().has_prefix("import ") {
      continue
    }
    if line.contains("export function createElectronModule") {
      buf.write_string(
        line.replace_all(
          old="export function createElectronModule",
          new="function createElectronModule",
        ),
      )
    } else {
      buf.write_string(line)
    }
    buf.write_string("\n")
  }
  buf.write_string("return createElectronModule;\n};\n")
  buf.to_string()
}
