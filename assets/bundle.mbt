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
