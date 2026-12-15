///|
/// Update safety policy preventing official Electron update artifacts from
/// overwriting `emoon` and reverting the installation to Electron
/// (Spec Section 5.4 & 6 A08).
#derive(Eq, Debug)
pub(all) enum UpdateChannelMode {
  Unsupported
  SignedEmoonOnly
}

///|
#derive(Eq, Debug)
pub(all) struct UpdateCandidate {
  format : String // must be "emoon-single-binary"
  target_os : String
  target_arch : String
  sha256 : String
  signature_verified : Bool
  contains_electron : Bool
}

///|
pub struct UpdatePolicy {
  mode : UpdateChannelMode
  expected_os : String
  expected_arch : String
}

///|
pub fn UpdatePolicy::unsupported(
  expected_os : String,
  expected_arch : String,
) -> UpdatePolicy {
  { mode: UpdateChannelMode::Unsupported, expected_os, expected_arch }
}

///|
pub fn UpdatePolicy::signed_emoon_only(
  expected_os : String,
  expected_arch : String,
) -> UpdatePolicy {
  { mode: UpdateChannelMode::SignedEmoonOnly, expected_os, expected_arch }
}

///|
/// Validate whether an update artifact is permitted to replace the running binary.
pub fn UpdatePolicy::validate_candidate(
  self : UpdatePolicy,
  c : UpdateCandidate,
) -> Result[Unit, String] {
  match self.mode {
    UpdateChannelMode::Unsupported =>
      return Err("emoon: update feature unsupported (no compatible signed emoon update channel configured)")
    UpdateChannelMode::SignedEmoonOnly => ()
  }
  if c.contains_electron || c.format != "emoon-single-binary" {
    return Err("emoon: rejected update artifact (would overwrite emoon with Electron or non-single-binary package)")
  }
  if !c.signature_verified {
    return Err("emoon: rejected unsigned update artifact")
  }
  if c.target_os != self.expected_os || c.target_arch != self.expected_arch {
    return Err("emoon: rejected update artifact for mismatched platform")
  }
  if c.sha256.length() != 64 {
    return Err("emoon: rejected update artifact with invalid SHA-256")
  }
  Ok(())
}
