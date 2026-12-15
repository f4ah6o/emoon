///|
/// Bundled offline toolchain registry & build-profile classifier
/// (Spec Section 5.3 & 6 A08).
///
/// Enforces:
/// - A prototype build omitting offline tools (Python/Node/pnpm) is NEVER
///   classified as `CompleteCompat`.
/// - Tool-only Node is strictly scoped to package/tool operations and NEVER
///   permitted to execute Main, Renderer, or Host.
#derive(Eq, Debug)
pub(all) enum ToolRole {
  UserToolOnly
  PackageManager
}

///|
#derive(Eq, Debug)
pub(all) enum BuildCompatibilityLabel {
  Prototype
  CompleteCompat
}

///|
#derive(Eq, Debug)
pub(all) struct BundledToolSpec {
  name : String
  version : String
  role : ToolRole
  packed_bytes : Int
  unpacked_bytes : Int
  present : Bool
}

///|
pub struct BundledToolRegistry {
  tools : Array[BundledToolSpec]
}

///|
pub fn BundledToolRegistry::new() -> BundledToolRegistry {
  { tools: [] }
}

///|
pub fn BundledToolRegistry::add(
  self : BundledToolRegistry,
  spec : BundledToolSpec,
) -> Unit {
  self.tools.push(spec)
}

///|
/// Classify whether this build qualifies as `CompleteCompat` or `Prototype`.
pub fn BundledToolRegistry::compatibility_label(
  self : BundledToolRegistry,
) -> BuildCompatibilityLabel {
  if self.tools.is_empty() {
    return BuildCompatibilityLabel::Prototype
  }
  for t in self.tools {
    if !t.present {
      return BuildCompatibilityLabel::Prototype
    }
  }
  BuildCompatibilityLabel::CompleteCompat
}

///|
/// Guard ensuring bundled tool Node is NEVER used to run Main, Renderer, or Host.
pub fn allow_tool_for_runtime_role(
  tool_name : String,
  target_role : String,
) -> Result[Unit, String] {
  if target_role == "main" ||
    target_role == "renderer" ||
    target_role == "host" {
    return Err(
      "emoon: bundled tool '" +
      tool_name +
      "' is forbidden for runtime role '" +
      target_role +
      "' (must use embedded libnode/V8)",
    )
  }
  Ok(())
}

///|
pub fn BundledToolRegistry::total_unpacked_bytes(
  self : BundledToolRegistry,
) -> Int {
  let mut sum = 0
  for t in self.tools {
    if t.present {
      sum = sum + t.unpacked_bytes
    }
  }
  sum
}
