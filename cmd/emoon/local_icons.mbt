///|
#borrow(root, path)
extern "C" fn read_icon(root : Bytes, path : Bytes) -> Bytes = "emoon_read_icon"

///| Do not retain the runtime/window or issue protocol requests from paint.
/// Custom-protocol pages can only consume previously collected resource edges.
fn icon_reader(page : String, resources : DocumentResources, dir : String?, vfs : @assets.Vfs) -> (String) -> String? {
  let base = dir.map(fn(root) { @utf8.encode(root + "\u{00}") })
  fn(icon_ref) {
    guard icon_ref.length() <= 1023 && strip_query_and_fragment(icon_ref).to_lower().has_suffix(".svg") &&
      resolve_relative(page, icon_ref) is Some(path) else { return None }
    let bytes = match resources {
      UrlResources(bundle) => {
        guard bundle.resources.get(navigation_resource_key(page, icon_ref)) is Some(resource) else { return None }
        resource.body
      }
      AppResources => match base {
        Some(root) => read_icon(root, @utf8.encode(path))
        None => vfs.get_bytes(path).unwrap_or(b"")
      }
    }
    guard bytes.length() > 0 && bytes.length() <= 32768 else { return None }
    let xml = @utf8.decode(bytes[:]) catch { _ => return None }
    Some(xml.trim().to_owned())
  }
}
