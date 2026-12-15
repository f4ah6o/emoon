///|
/// Native `.node` addon ABI & physical-extraction registry (Spec Section 2.2 & 4 P1).
///
/// Records every native addon's required ABI, whether physical extraction to disk
/// is required (`dlopen`), and its resolution status. Unresolved addons fail
/// explicitly with diagnostic context rather than silently degrading.
#derive(Eq, Debug)
pub(all) enum AddonStatus {
  Resolved(String) // resolved physical path or static builtin symbol
  Unresolved(String) // explicit reason
}

///|
#derive(Eq, Debug)
pub(all) struct NativeAddonRecord {
  name : String
  napi_version : Int
  requires_physical_file : Bool
  status : AddonStatus
}

///|
pub struct NativeAddonRegistry {
  expected_node_abi : Int
  addons : Map[String, NativeAddonRecord]
}

///|
pub fn NativeAddonRegistry::new(expected_node_abi : Int) -> NativeAddonRegistry {
  { expected_node_abi, addons: Map([]) }
}

///|
pub fn NativeAddonRegistry::register(
  self : NativeAddonRegistry,
  rec : NativeAddonRecord,
) -> Unit {
  self.addons.set(rec.name, rec)
}

///|
pub fn NativeAddonRegistry::resolve(
  self : NativeAddonRegistry,
  name : String,
) -> Result[String, String] {
  match self.addons.get(name) {
    None =>
      Err(
        "emoon: native addon '" +
        name +
        "' not registered (node_abi=" +
        self.expected_node_abi.to_string() +
        ")",
      )
    Some(rec) =>
      match rec.status {
        AddonStatus::Resolved(target) => Ok(target)
        AddonStatus::Unresolved(reason) =>
          Err(
            "emoon: native addon '" +
            name +
            "' unresolved (napi=" +
            rec.napi_version.to_string() +
            ", physical_extract=" +
            rec.requires_physical_file.to_string() +
            "): " +
            reason,
          )
      }
  }
}
