///|
/// Snapshot imports are local only. Check canonical paths (including symlinks)
/// against the document directory before reading a linked sheet.
fn append_local_stylesheets(
  buf : StringBuilder,
  html : String,
  html_path : String,
) -> Unit {
  guard @libnode_ffi.real_path(parent_directory(html_path)) is Some(root) else {
    return
  }
  let base = if root == "/" { root } else { root + "/" }
  for href in @html.parse_document(html).stylesheet_links {
    let mut name = href
    for delim in ["?", "#"] {
      if name.find(delim) is Some(i) {
        name = name.exact_view(end=i).to_owned()
      }
    }
    if name == "" || name.contains(":") || name.has_prefix("/") {
      continue
    }
    guard @libnode_ffi.real_path(base + name) is Some(path) else { continue }
    if !path.has_prefix(base) || !path.to_lower().has_suffix(".css") {
      continue
    }
    try {
      buf.write_string(@fs.read_file_to_string(path))
      buf.write_string("\n")
    } catch {
      _ => println("emoon: failed to load local stylesheet: " + name)
    }
  }
}
