///|
/// Pure MoonBit integration for consuming `f4ah6o/nodecute` Lockfile v1
/// selective-build plans (including per-module MoonBit replacements) and
/// staging static `libnode.a` archives for `emoon`.

///|
#derive(Eq, Debug)
pub(all) struct MoonBitReplacement {
  module_id : String
  upstream_path : String
  moonbit_package : String
  artifact_path : String
}

///|
#derive(Eq, Debug)
pub(all) struct NodecutePlan {
  lockfile_version : Int
  profile : String
  build_mode : String
  upstream_tag : String
  upstream_commit : String
  configure_flags : Array[String]
  patches : Array[String]
  js2c_excludes : Array[String]
  moonbit_replacements : Array[MoonBitReplacement]
  included_capabilities : Array[String]
  excluded_capabilities : Array[String]
  strip_binary : Bool
}

///|
#derive(Eq, Debug)
pub(all) struct StaticLibnodeSpec {
  profile : String
  upstream_tag : String
  upstream_commit : String
  effective_configure_flags : Array[String]
  patches : Array[String]
  js2c_excludes : Array[String]
  moonbit_replacements : Array[MoonBitReplacement]
  included_capabilities : Array[String]
  excluded_capabilities : Array[String]
  expected_absent_symbols : Array[String]
  expected_absent_modules : Array[String]
  strip_binary : Bool
}

///|
fn push_unique(arr : Array[String], value : String) -> Unit {
  if !arr.contains(value) {
    arr.push(value)
  }
}

///|
fn json_string_field(
  obj : Map[String, Json],
  key : String,
) -> Result[String, String] {
  match obj.get(key) {
    Some(String(s)) => Ok(s)
    Some(_) => Err("field '" + key + "' must be a JSON string")
    None => Err("missing required field '" + key + "'")
  }
}

///|
fn json_opt_string_field(
  obj : Map[String, Json],
  key : String,
  default_val : String,
) -> Result[String, String] {
  match obj.get(key) {
    Some(String(s)) => Ok(s)
    Some(_) => Err("field '" + key + "' must be a JSON string")
    None => Ok(default_val)
  }
}

///|
fn json_opt_int_field(
  obj : Map[String, Json],
  key : String,
  default_val : Int,
) -> Result[Int, String] {
  match obj.get(key) {
    Some(Number(n, ..)) => Ok(n.to_int())
    Some(_) => Err("field '" + key + "' must be a JSON number")
    None => Ok(default_val)
  }
}

///|
fn json_bool_field(
  obj : Map[String, Json],
  key : String,
  default_val : Bool,
) -> Result[Bool, String] {
  match obj.get(key) {
    Some(True) => Ok(true)
    Some(False) => Ok(false)
    Some(_) => Err("field '" + key + "' must be a JSON boolean")
    None => Ok(default_val)
  }
}

///|
fn json_string_array_field(
  obj : Map[String, Json],
  key : String,
) -> Result[Array[String], String] {
  match obj.get(key) {
    Some(Array(items)) => {
      let out : Array[String] = []
      for item in items {
        match item {
          String(s) => out.push(s)
          _ => return Err("field '" + key + "' must contain only strings")
        }
      }
      Ok(out)
    }
    Some(_) => Err("field '" + key + "' must be a JSON array")
    None => Err("missing required field '" + key + "'")
  }
}

///|
fn json_opt_string_array_field(
  obj : Map[String, Json],
  key : String,
) -> Result[Array[String], String] {
  match obj.get(key) {
    Some(_) => json_string_array_field(obj, key)
    None => Ok([])
  }
}

///|
fn json_opt_moonbit_replacements_field(
  obj : Map[String, Json],
  key : String,
) -> Result[Array[MoonBitReplacement], String] {
  match obj.get(key) {
    None => Ok([])
    Some(Array(items)) => {
      let out : Array[MoonBitReplacement] = []
      for item in items {
        let entry = match item {
          Object(m) => m
          _ => return Err("field '" + key + "' must contain only JSON objects")
        }
        let module_id = match json_string_field(entry, "module") {
          Ok(v) => v
          Err(e) => return Err(e)
        }
        let upstream_path = match json_string_field(entry, "upstream_path") {
          Ok(v) => v
          Err(e) => return Err(e)
        }
        let moonbit_package = match json_string_field(entry, "moonbit_package") {
          Ok(v) => v
          Err(e) => return Err(e)
        }
        let artifact_path = match json_string_field(entry, "artifact_path") {
          Ok(v) => v
          Err(e) => return Err(e)
        }
        out.push({ module_id, upstream_path, moonbit_package, artifact_path })
      }
      Ok(out)
    }
    Some(_) => Err("field '" + key + "' must be a JSON array")
  }
}

///|
/// Parse the JSON output of `cute plan <profile>` / `cute plan-toml` (from `f4ah6o/nodecute`).
pub fn parse_nodecute_plan_json(
  raw : String,
) -> Result[NodecutePlan, String] {
  let parsed = try {
    @json.parse(raw)
  } catch {
    err => return Err("invalid JSON: " + err.to_string())
  }
  let obj = match parsed {
    Object(m) => m
    _ => return Err("nodecute plan must be a JSON object")
  }
  let lockfile_version = match json_opt_int_field(obj, "lockfile_version", 1) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let profile = match json_string_field(obj, "profile") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let build_mode = match json_opt_string_field(obj, "build_mode", "libnode") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let upstream_tag = match json_string_field(obj, "upstream_tag") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let upstream_commit = match json_string_field(obj, "upstream_commit") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let configure_flags = match json_string_array_field(obj, "configure_flags") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let patches = match json_string_array_field(obj, "patches") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let js2c_excludes = match json_opt_string_array_field(obj, "js2c_excludes") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let moonbit_replacements = match
    json_opt_moonbit_replacements_field(obj, "moonbit_replacements") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let included_capabilities = match
    json_string_array_field(obj, "included_capabilities") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let excluded_capabilities = match
    json_string_array_field(obj, "excluded_capabilities") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let strip_binary = match json_bool_field(obj, "strip_binary", true) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  Ok({
    lockfile_version,
    profile,
    build_mode,
    upstream_tag,
    upstream_commit,
    configure_flags,
    patches,
    js2c_excludes,
    moonbit_replacements,
    included_capabilities,
    excluded_capabilities,
    strip_binary,
  })
}

///|
/// Capabilities required by DeepSeek Harness Desktop (`docs/dsh-desktop-baseline.json`).
pub fn deepseek_harness_required_capabilities() -> Array[String] {
  [
    "core",
    "filesystem",
    "networking",
    "dns",
    "http",
    "crypto",
    "tls",
    "compression",
    "subprocess",
    "workers",
  ]
}

///|
/// Verify that a `nodecute` plan retains every capability required by DeepSeek Harness Desktop.
pub fn validate_for_deepseek_harness(
  plan : NodecutePlan,
) -> Result[Unit, Array[String]] {
  let missing : Array[String] = []
  for req in deepseek_harness_required_capabilities() {
    let is_excluded = plan.excluded_capabilities.contains(req)
    let is_included = plan.included_capabilities.contains(req)
    if is_excluded || !is_included {
      missing.push(req)
    }
  }
  if missing.is_empty() {
    Ok(())
  } else {
    Err(missing)
  }
}

///|
/// Verify that no MoonBit replacement module collides with `js2c_excludes`.
pub fn validate_moonbit_replacements(
  plan : NodecutePlan,
) -> Result[Unit, Array[String]] {
  let conflicts : Array[String] = []
  for repl in plan.moonbit_replacements {
    if plan.js2c_excludes.contains(repl.upstream_path) {
      push_unique(conflicts, repl.upstream_path)
    }
  }
  if conflicts.is_empty() {
    Ok(())
  } else {
    Err(conflicts)
  }
}

///|
fn derive_elimination_expectations(
  excluded_capabilities : Array[String],
) -> (Array[String], Array[String]) {
  let symbols : Array[String] = []
  let modules : Array[String] = []
  if excluded_capabilities.contains("wasi") {
    push_unique(symbols, "uvwasi_")
    push_unique(symbols, "node::wasi::")
    push_unique(modules, "node:wasi")
  }
  if excluded_capabilities.contains("sqlite") {
    push_unique(symbols, "node::sqlite::")
    push_unique(modules, "node:sqlite")
  }
  if excluded_capabilities.contains("brotli") {
    push_unique(symbols, "BrotliDecoder")
  }
  if excluded_capabilities.contains("zstd") {
    push_unique(symbols, "node::zlib::Zstd")
  }
  if excluded_capabilities.contains("inspector") {
    push_unique(modules, "node:inspector")
  }
  if excluded_capabilities.contains("ffi") {
    push_unique(modules, "node:ffi")
  }
  (symbols, modules)
}

///|
/// Adapt a `nodecute` BuildPlan for `emoon`'s static `libnode.a` embedding pipeline.
/// - Preserves `--enable-static` and `--with-intl=small-icu` from `cute-emoon` / `cute-moonbit-libnode`
/// - Converts `--shared` -> `--enable-static` if a shared profile (e.g. `cute-desktop`) is passed
/// - Drops `--enable-lto` unless `enable_lto=true` (`ld -r --force-group-allocation` compatibility)
/// - Ensures `--without-npm` and `--without-node-snapshot`
pub fn adapt_for_static_libnode(
  plan : NodecutePlan,
  enable_lto? : Bool = false,
) -> StaticLibnodeSpec {
  let flags : Array[String] = []
  let mut has_without_intl = false
  let mut has_with_intl = false
  for flag in plan.configure_flags {
    if flag == "--shared" {
      continue
    }
    if flag == "--enable-lto" && !enable_lto {
      continue
    }
    if flag == "--without-intl" {
      has_without_intl = true
    }
    if flag.has_prefix("--with-intl=") {
      has_with_intl = true
    }
    push_unique(flags, flag)
  }
  push_unique(flags, "--enable-static")
  push_unique(flags, "--without-npm")
  push_unique(flags, "--without-node-snapshot")
  if enable_lto {
    push_unique(flags, "--enable-lto")
  }
  if !has_without_intl && !has_with_intl {
    push_unique(flags, "--with-intl=small-icu")
  }
  flags.sort_by(fn(a, b) { a.lexical_compare(b) })
  let (expected_absent_symbols, expected_absent_modules) = derive_elimination_expectations(
    plan.excluded_capabilities,
  )
  {
    profile: plan.profile,
    upstream_tag: plan.upstream_tag,
    upstream_commit: plan.upstream_commit,
    effective_configure_flags: flags,
    patches: plan.patches.copy(),
    js2c_excludes: plan.js2c_excludes.copy(),
    moonbit_replacements: plan.moonbit_replacements.copy(),
    included_capabilities: plan.included_capabilities.copy(),
    excluded_capabilities: plan.excluded_capabilities.copy(),
    expected_absent_symbols,
    expected_absent_modules,
    strip_binary: plan.strip_binary,
  }
}

///|
fn json_str_array(items : Array[String]) -> Json {
  let arr : Array[Json] = []
  for item in items {
    arr.push(Json::string(item))
  }
  Json::array(arr)
}

///|
fn json_moonbit_replacements_array(items : Array[MoonBitReplacement]) -> Json {
  let arr : Array[Json] = []
  for item in items {
    let entry : Map[String, Json] = {
      "module": Json::string(item.module_id),
      "upstream_path": Json::string(item.upstream_path),
      "moonbit_package": Json::string(item.moonbit_package),
      "artifact_path": Json::string(item.artifact_path),
    }
    arr.push(Json::object(entry))
  }
  Json::array(arr)
}

///|
/// Serialize a `StaticLibnodeSpec` to `nodecute-manifest.json` staged alongside `lib/libnode.a`.
pub fn StaticLibnodeSpec::to_manifest_json(self : StaticLibnodeSpec) -> String {
  let obj : Map[String, Json] = {
    "schema_version": Json::number(1.0),
    "builder": Json::string("nodecute"),
    "profile": Json::string(self.profile),
    "upstream_tag": Json::string(self.upstream_tag),
    "upstream_commit": Json::string(self.upstream_commit),
    "effective_configure_flags": json_str_array(self.effective_configure_flags),
    "applied_patches": json_str_array(self.patches),
    "js2c_excludes": json_str_array(self.js2c_excludes),
    "moonbit_replacements": json_moonbit_replacements_array(
      self.moonbit_replacements,
    ),
    "included_capabilities": json_str_array(self.included_capabilities),
    "excluded_capabilities": json_str_array(self.excluded_capabilities),
    "expected_absent_symbols": json_str_array(self.expected_absent_symbols),
    "expected_absent_modules": json_str_array(self.expected_absent_modules),
    "strip_binary": Json::boolean(self.strip_binary),
  }
  Json::object(obj).stringify(indent=2)
}

///|
/// Normalize an upstream tag like `"v26.15.0"` to bare version `"26.15.0"`.
pub fn strip_v_prefix(tag : String) -> String {
  if tag.has_prefix("v") && tag.length() > 1 {
    tag.unsafe_substring(start=1, end=tag.length())
  } else {
    tag
  }
}
