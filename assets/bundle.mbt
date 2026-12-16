///|
/// An in-memory virtual filesystem bundle embedded directly into a single binary.
pub struct Bundle {
  files : Map[String, String]
}

///|
pub fn Bundle::new() -> Bundle {
  { files: {} }
}

///|
pub fn Bundle::add(self : Bundle, path : String, content : String) -> Bundle {
  let normalized = normalize_path(path)
  self.files.set(normalized, content)
  self
}

///|
pub fn Bundle::get(self : Bundle, path : String) -> String? {
  self.files.get(normalize_path(path))
}

///|
pub fn Bundle::has(self : Bundle, path : String) -> Bool {
  self.files.contains(normalize_path(path))
}

///|
pub fn Bundle::len(self : Bundle) -> Int {
  self.files.length()
}

///|
/// Return a map of all `.svg` asset paths and raw SVG XML contents in this bundle.
pub fn Bundle::svg_assets(self : Bundle) -> Map[String, String] {
  let out : Map[String, String] = Map([])
  self.files.each(fn(k, v) {
    if k.to_lower().has_suffix(".svg") {
      out.set(k, v)
    }
  })
  out
}

///|
fn normalize_path(path : String) -> String {
  let mut s = path
  if s.has_prefix("./") {
    s = s.exact_view(start=2).to_owned()
  }
  if s.has_prefix("/") {
    s = s.exact_view(start=1).to_owned()
  }
  s
}
