///|
/// Pure MoonBit integration for consuming `f4ah6o/nodecute` selective-build
/// plans and staging static `libnode.a` archives for `emoon`.

///|
#derive(Eq, Debug)
pub(all) struct NodecutePlan {
  profile : String
  upstream_tag : String
  upstream_commit : String
  configure_flags : Array[String]
  patches : Array[String]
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
/// Parse the JSON output of `cute plan <profile>` (from `f4ah6o/nodecute`).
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
  let profile = match json_string_field(obj, "profile") {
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
    profile,
    upstream_tag,
    upstream_commit,
    configure_flags,
    patches,
    included_capabilities,
    excluded_capabilities,
    strip_binary,
  })
}

///|
/// Capabilities required by DeepSeek Harness Desktop (`docs/dsh-desktop-baseline.json`):
/// - `core`: node:events, node:module, node:os, node:path, node:stream, node:timers/promises, node:url, node:util
/// - `filesystem`: node:fs, node:fs/promises
/// - `networking` + `dns`: net/IPC sockets + DNS resolution
/// - `http`: node:http + ws transport
/// - `crypto` + `tls`: node:crypto + HTTPS/WSS API gateway
/// - `compression`: zlib (ws permessage-deflate / HTTP)
/// - `subprocess`: node:child_process (host-process.ts ELECTRON_RUN_AS_NODE)
/// - `workers`: node:worker_threads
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
/// Returns `Ok(())` on success, or `Err(missing_capabilities)`.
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
/// Compute expected physically-eliminated native symbol patterns and runtime-absent
/// built-in module specifiers for a set of excluded `nodecute` capabilities.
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
/// - Drops `--shared` and adds `--enable-static`
/// - Drops `--enable-lto` unless `enable_lto=true` (preserves `ld -r` archive bundling compatibility)
/// - Ensures `--without-npm`, `--without-corepack`, `--without-node-snapshot`
/// - Adds `--with-intl=small-icu` unless `--without-intl` is already set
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
  push_unique(flags, "--without-corepack")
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
