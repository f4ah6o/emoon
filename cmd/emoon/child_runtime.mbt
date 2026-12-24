///|
/// Generic opt-in child-runtime handoff for `ELECTRON_RUN_AS_NODE=1` subprocesses.
///
/// When a distribution provides `resources/emoon-child-runtime.json` (or sets
/// `EMOON_CHILD_RUNTIME_CONFIG`), selected script entries matching
/// `matchEntrySuffixes` are handed off in-place via `execv` to a SHA-256
/// verified helper executable with optional `prependArgs` inserted before the
/// child's original arguments.
///
/// Guarantees:
/// - Zero app-specific paths in `emoon` core.
/// - Non-script flags (`-e`, `-p`, `-v`, `-h`, `-c`) bypass disk checks and
///   stay on embedded `libnode` (preserving `node_mode_reentry.mjs`).
/// - Unselected scripts stay on embedded `libnode`.
/// - When `EMOON_REQUIRE_CHILD_RUNTIME_HANDOFF` is set (`"1"` or a
///   comma-separated list of entry suffixes), matching entries MUST hand off
///   and fail closed (exit 127) if the config is missing, invalid, or does not
///   match the entry — never falling back silently to `libnode`.
/// - Matched entries fail closed (exit 127) if the config or helper is missing,
///   unsafe, non-executable, or fails SHA-256 verification; never falls back to
///   `libnode`.

///|
extern "C" fn c_packed_child_runtime_config() -> Bytes = "emoon_packed_child_runtime_config"

///|
#borrow(path)
extern "C" fn c_sha256_executable(path : Bytes) -> Bytes = "emoon_sha256_executable"

///|
#borrow(helper_path, packed_argv)
extern "C" fn c_execv_handoff(
  helper_path : Bytes,
  packed_argv : Bytes,
  packed_len : Int,
  argc : Int,
) -> Int = "emoon_execv_handoff"

///|
struct ChildRuntimeConfig {
  helper : String
  helper_sha256 : String
  prepend_args : Array[String]
  match_entry_suffixes : Array[String]
}

///|
fn is_value_taking_node_flag(a : String) -> Bool {
  a == "-r" ||
  a == "--require" ||
  a == "--import" ||
  a == "--loader" ||
  a == "--experimental-loader" ||
  a == "--conditions" ||
  a == "-C" ||
  a == "--env-file" ||
  a == "--env-file-if-exists" ||
  a == "--input-type" ||
  a == "--diagnostic-dir" ||
  a == "--redirect-warnings" ||
  a == "--report-dir" ||
  a == "--report-directory" ||
  a == "--report-filename" ||
  a == "--report-signal" ||
  a == "--title" ||
  a == "--heapsnapshot-signal" ||
  a == "--max-http-header-size" ||
  a == "--icu-data-dir" ||
  a == "--openssl-config" ||
  a == "--tls-cipher-list" ||
  a == "--use-largepages" ||
  a == "--cpu-prof-dir" ||
  a == "--cpu-prof-interval" ||
  a == "--cpu-prof-name" ||
  a == "--heap-prof-dir" ||
  a == "--heap-prof-interval" ||
  a == "--heap-prof-name" ||
  a == "--trace-event-categories" ||
  a == "--trace-event-file-pattern" ||
  a == "--inspect-publish-uid" ||
  a == "--secure-heap" ||
  a == "--secure-heap-min" ||
  a == "--unhandled-rejections" ||
  a == "--dns-result-order" ||
  a == "--disable-proto" ||
  a == "--es-module-specifier-resolution" ||
  a == "--experimental-specifier-resolution" ||
  a == "--experimental-policy" ||
  a == "--policy-integrity" ||
  a == "--test-name-pattern" ||
  a == "--test-reporter" ||
  a == "--test-reporter-destination" ||
  a == "--watch-path" ||
  a == "--max-old-space-size" ||
  a == "--max-semi-space-size" ||
  a == "--stack-trace-limit" ||
  a == "--v8-pool-size"
}

///|
fn find_node_script_entry(args : Array[String]) -> String? {
  let mut i = 1
  while i < args.length() {
    let a = args[i]
    if a == "-e" ||
      a == "--eval" ||
      a.has_prefix("--eval=") ||
      a.has_prefix("-e=") ||
      a == "-p" ||
      a == "--print" ||
      a.has_prefix("--print=") ||
      a.has_prefix("-p=") ||
      a == "-pe" ||
      a == "-ep" ||
      a == "-v" ||
      a == "--version" ||
      a == "-h" ||
      a == "--help" ||
      a == "-c" ||
      a == "--check" {
      return None
    }
    if a == "--" {
      if i + 1 < args.length() {
        return Some(args[i + 1])
      }
      return None
    }
    if is_value_taking_node_flag(a) {
      i = i + 2
      continue
    }
    if a.has_prefix("-") {
      i = i + 1
      continue
    }
    return Some(a)
  }
  None
}

///|
fn is_safe_relative_helper_path(rel : String) -> Bool {
  if rel == "" || rel.has_prefix("/") || rel.contains("\\") {
    return false
  }
  for part in rel.split("/") {
    let s = part.to_owned()
    if s == "" || s == "." || s == ".." {
      return false
    }
  }
  true
}

///|
fn is_hex_sha256(s : String) -> Bool {
  if s.length() != 64 {
    return false
  }
  for ch in s {
    let ok = (ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f')
    if !ok {
      return false
    }
  }
  true
}

///|
fn normalize_slashes(path : String) -> String {
  let buf = StringBuilder()
  for ch in path {
    if ch == '\\' {
      buf.write_char('/')
    } else {
      buf.write_char(ch)
    }
  }
  buf.to_string()
}

///|
fn entry_matches_suffixes(
  entry : String,
  resolved : String?,
  suffixes : Array[String],
) -> Bool {
  let norm_entry = normalize_slashes(entry)
  let norm_resolved = match resolved {
    Some(r) => Some(normalize_slashes(r))
    None => None
  }
  for suffix in suffixes {
    if suffix == "" {
      continue
    }
    if norm_entry.has_suffix(suffix) {
      return true
    }
    match norm_resolved {
      Some(r) => if r.has_suffix(suffix) { return true }
      None => ()
    }
  }
  false
}

///|
fn is_handoff_required_for_entry(entry : String, resolved : String?) -> Bool {
  let raw = match @env.get_env_var("EMOON_REQUIRE_CHILD_RUNTIME_HANDOFF") {
    Some(v) => v.trim().to_owned()
    None => return false
  }
  if raw == "" || raw == "0" || raw == "false" {
    return false
  }
  if raw == "1" || raw == "true" {
    return true
  }
  let suffixes : Array[String] = []
  for part in raw.split(",") {
    let s = part.trim().to_owned()
    if s != "" {
      suffixes.push(s)
    }
  }
  entry_matches_suffixes(entry, resolved, suffixes)
}

///|
fn parse_string_array(v : Json) -> Array[String]? {
  match v {
    Array(items) => {
      let out : Array[String] = []
      for item in items {
        match item {
          String(s) => out.push(s)
          _ => return None
        }
      }
      Some(out)
    }
    _ => None
  }
}

///|
fn parse_child_runtime_config(text : String) -> Result[ChildRuntimeConfig, String] {
  let parsed = try {
    @json.parse(text)
  } catch {
    _ => return Err("invalid JSON")
  }
  guard parsed is Object(obj) else { return Err("root must be a JSON object") }
  let schema_ok = match obj.get("schema") {
    Some(Number(n, ..)) => n == 1.0
    _ => false
  }
  if !schema_ok {
    return Err("unsupported or missing schema (expected 1)")
  }
  let helper = match obj.get("helper") {
    Some(String(s)) => s
    _ => return Err("missing string field 'helper'")
  }
  let helper_sha256 = match obj.get("helperSha256") {
    Some(String(s)) => s
    _ => return Err("missing string field 'helperSha256'")
  }
  let prepend_args = match obj.get("prependArgs") {
    Some(v) =>
      match parse_string_array(v) {
        Some(arr) => arr
        None => return Err("field 'prependArgs' must be an array of strings")
      }
    None => []
  }
  let match_entry_suffixes = match obj.get("matchEntrySuffixes") {
    Some(v) =>
      match parse_string_array(v) {
        Some(arr) => arr
        None => return Err("field 'matchEntrySuffixes' must be an array of strings")
      }
    None => return Err("missing array field 'matchEntrySuffixes'")
  }
  if match_entry_suffixes.length() == 0 {
    return Err("field 'matchEntrySuffixes' must not be empty")
  }
  for suffix in match_entry_suffixes {
    if suffix == "" {
      return Err("field 'matchEntrySuffixes' must not contain empty strings")
    }
  }
  match obj.get("failClosed") {
    Some(False) => return Err("field 'failClosed' must not be false")
    Some(True) | None => ()
    Some(_) => return Err("field 'failClosed' must be a boolean")
  }
  if !is_safe_relative_helper_path(helper) {
    return Err("unsafe relative helper path: " + helper)
  }
  if !is_hex_sha256(helper_sha256) {
    return Err("helperSha256 must be 64 lowercase hex characters")
  }
  Ok({ helper, helper_sha256, prepend_args, match_entry_suffixes })
}

///|
fn pack_nul_argv(argv : Array[String]) -> Bytes {
  let out : Array[Byte] = []
  for arg in argv {
    let encoded = @utf8.encode(arg)
    for b in encoded {
      out.push(b)
    }
    out.push(b'\x00')
  }
  Bytes::from_array(out)
}

///|
fn should_unpack_distribution_for_handoff(
  packed_policy : ChildRuntimeConfig?,
  packed_required : Bool,
) -> Bool {
  match packed_policy {
    Some(_) => packed_required
    None => false
  }
}

///|
fn locate_child_runtime_config(allow_unpack : Bool) -> String? {
  match @env.get_env_var("EMOON_CHILD_RUNTIME_CONFIG") {
    Some(cfg) => if cfg != "" { return Some(cfg) }
    None => ()
  }
  if !allow_unpack {
    return None
  }
  let root = distribution_root()
  if root.length() == 0 {
    return None
  }
  let path = @utf8.decode_lossy(root[:])
  if !path.has_prefix("/") || @utf8.encode(path) != root {
    println("emoon: child runtime handoff failed (fail-closed): invalid distribution root")
    c_exit(127)
  }
  let candidate = path + "/resources/emoon-child-runtime.json"
  if @fs.path_exists(candidate) {
    Some(candidate)
  } else {
    None
  }
}

///|
fn parse_packed_policy_bytes(raw : Bytes) -> Result[ChildRuntimeConfig?, String] {
  if raw.length() == 0 {
    return Ok(None)
  }
  if raw.length() == 1 && raw[0] == b'\x00' {
    return Err("corrupt or unreadable embedded child-runtime policy")
  }
  let text = @utf8.decode_lossy(raw[:])
  if @utf8.encode(text) != raw {
    return Err("embedded child-runtime policy is not valid UTF-8")
  }
  match parse_child_runtime_config(text) {
    Ok(cfg) => Ok(Some(cfg))
    Err(e) => Err(e)
  }
}

///|
fn config_matches_packed_policy(
  cfg : ChildRuntimeConfig,
  policy : ChildRuntimeConfig,
) -> Bool {
  cfg.helper == policy.helper &&
  cfg.helper_sha256 == policy.helper_sha256 &&
  cfg.prepend_args == policy.prepend_args &&
  cfg.match_entry_suffixes == policy.match_entry_suffixes
}

///|
fn maybe_handoff_child_runtime(args : Array[String]) -> Unit {
  let entry = match find_node_script_entry(args) {
    Some(e) => e
    None => return
  }
  perf_trace("child.handoff.start", entry)
  let packed_policy = match
    parse_packed_policy_bytes(c_packed_child_runtime_config()) {
    Ok(p) => p
    Err(e) => {
      println(
        "emoon: child runtime handoff failed (fail-closed): invalid embedded policy (" +
        e +
        ")",
      )
      c_exit(127)
      None
    }
  }
  perf_trace("child.handoff.policy", "")
  let resolved_entry = @libnode_ffi.real_path(entry)
  let packed_required = match packed_policy {
    Some(p) =>
      entry_matches_suffixes(entry, resolved_entry, p.match_entry_suffixes)
    None => false
  }
  let required = packed_required ||
    is_handoff_required_for_entry(entry, resolved_entry)
  let allow_unpack = should_unpack_distribution_for_handoff(
    packed_policy,
    packed_required,
  )
  let cfg_path = match locate_child_runtime_config(allow_unpack) {
    Some(p) => p
    None => {
      if required {
        println(
          "emoon: child runtime handoff failed (fail-closed): handoff required for " +
          entry +
          " but emoon-child-runtime.json is missing",
        )
        c_exit(127)
      }
      return
    }
  }
  perf_trace("child.handoff.config", cfg_path)
  let cfg_text = try {
    @fs.read_file_to_string(cfg_path)
  } catch {
    _ => {
      println(
        "emoon: child runtime handoff failed (fail-closed): cannot read config " +
        cfg_path,
      )
      c_exit(127)
      ""
    }
  }
  let cfg = match parse_child_runtime_config(cfg_text) {
    Ok(c) => c
    Err(e) => {
      println(
        "emoon: child runtime handoff failed (fail-closed): invalid config (" +
        e +
        ")",
      )
      c_exit(127)
      abort("unreachable")
    }
  }
  if !entry_matches_suffixes(entry, resolved_entry, cfg.match_entry_suffixes) {
    if required {
      println(
        "emoon: child runtime handoff failed (fail-closed): handoff required for " +
        entry +
        " but config matchEntrySuffixes did not match",
      )
      c_exit(127)
    }
    return
  }
  if packed_required {
    match packed_policy {
      Some(p) =>
        if !config_matches_packed_policy(cfg, p) {
          println(
            "emoon: child runtime handoff failed (fail-closed): config does not match embedded executable policy",
          )
          c_exit(127)
        }
      None => ()
    }
  }

  let helper_abs = parent_directory(cfg_path) + "/" + cfg.helper
  let actual_sha = c_sha256_executable(@utf8.encode(helper_abs))
  if actual_sha.length() != 64 {
    println(
      "emoon: child runtime handoff failed (fail-closed): helper missing, symlinked, or not executable: " +
      helper_abs,
    )
    c_exit(127)
  }
  let actual_hex = @utf8.decode_lossy(actual_sha[:])
  if actual_hex != cfg.helper_sha256 {
    println(
      "emoon: child runtime handoff failed (fail-closed): helper SHA-256 mismatch for " +
      helper_abs,
    )
    c_exit(127)
  }
  perf_trace("child.handoff.execv", helper_abs)

  let handoff_argv : Array[String] = [helper_abs]
  for pre in cfg.prepend_args {
    handoff_argv.push(pre)
  }
  let mut i = 1
  while i < args.length() {
    handoff_argv.push(args[i])
    i = i + 1
  }
  let packed = pack_nul_argv(handoff_argv)
  let rc = c_execv_handoff(
    @utf8.encode(helper_abs),
    packed,
    packed.length(),
    handoff_argv.length(),
  )
  c_exit(rc)
}
