///|
/// Validate and normalize an absolute cache base path. Rejects empty paths,
/// relative paths, NUL bytes, and `.`/`..` components. Redundant `/` and a
/// trailing `/` are collapsed so the returned path is canonical (root is
/// `/`). This is pure policy; opening the components happens via dirfds.
pub fn normalize_cache_base(raw : String) -> String raise ExtractError {
  let bytes = @utf8.encode(raw)
  if bytes.length() == 0 {
    raise CacheError("cache base must not be empty")
  }
  if bytes[0].to_int() != 0x2F {
    raise CacheError("cache base must be an absolute path")
  }
  let components : Array[String] = []
  let mut position = 1
  while position < bytes.length() {
    while position < bytes.length() && bytes[position].to_int() == 0x2F {
      position += 1
    }
    if position >= bytes.length() {
      break
    }
    let start = position
    while position < bytes.length() && bytes[position].to_int() != 0x2F {
      if bytes[position].to_int() == 0 {
        raise CacheError("cache base must not contain a NUL byte")
      }
      position += 1
    }
    let component_bytes = bytes[start:position]
    let component = @utf8.decode(component_bytes, ignore_bom=false) catch {
      _ => raise CacheError("cache base must be valid UTF-8")
    }
    if component == "." || component == ".." {
      raise CacheError("cache base must not contain traversal components")
    }
    components.push(component)
  }
  if components.length() == 0 {
    return "/"
  }
  let mut result = ""
  let mut index = 0
  while index < components.length() {
    if index == 0 {
      result = "/" + components[index]
    } else {
      result = result + "/" + components[index]
    }
    index += 1
  }
  result
}

///|
/// Resolve the cache base from environment values. `os_kind`: 0 = macOS
/// (default `$HOME/Library/Caches`), 1 = Linux (default `$HOME/.cache`).
/// A present nonempty `XDG_CACHE_HOME` overrides the platform default on
/// either OS and must itself be valid (invalid values are rejected, never
/// silently ignored). An unset or empty `XDG_CACHE_HOME` falls back to HOME.
pub fn cache_base_from_env_values(
  xdg_cache_home : String?,
  home : String?,
  os_kind : Int,
) -> String raise ExtractError {
  match xdg_cache_home {
    Some(value) if value.length() > 0 => normalize_cache_base(value)
    _ => {
      match home {
        Some(value) if value.length() > 0 => {
          let normalized_home = normalize_cache_base(value)
          let suffix = if os_kind == 0 {
            "/Library/Caches"
          } else if os_kind == 1 {
            "/.cache"
          } else {
            raise CacheError("unsupported host operating system")
          }
          let joined = if normalized_home == "/" {
            suffix
          } else {
            normalized_home + suffix
          }
          normalize_cache_base(joined)
        }
        _ => raise CacheError("neither XDG_CACHE_HOME nor HOME is set")
      }
    }
  }
}

///|
/// Resolve the cache base from the current process environment.
pub fn resolve_cache_base_from_env() -> String raise ExtractError {
  let os_kind = @platform.host_os()
  let xdg = @env.get_env_var("XDG_CACHE_HOME")
  let home = @env.get_env_var("HOME")
  cache_base_from_env_values(xdg, home, os_kind)
}

///|
/// Absolute extraction root for a normalized cache base and cache key.
pub fn cache_root_path(normalized_base : String, key : String) -> String {
  if normalized_base == "/" {
    "/emoon/packed-v2/" + key
  } else {
    normalized_base + "/emoon/packed-v2/" + key
  }
}
