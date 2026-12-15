///|
test "UpdatePolicy blocks Electron overwrite, unsigned artifacts, and reports unsupported mode (Spec 5.4 / A08)" {
  let valid_sha = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
  let good : UpdateCandidate = {
    format: "emoon-single-binary",
    target_os: "linux",
    target_arch: "x64",
    sha256: valid_sha,
    signature_verified: true,
    contains_electron: false,
  }

  // Unsupported mode explicitly rejects even well-formed candidates
  let unsupported = UpdatePolicy::unsupported("linux", "x64")
  assert_true(unsupported.validate_candidate(good) is Err(_))

  let policy = UpdatePolicy::signed_emoon_only("linux", "x64")
  assert_true(policy.validate_candidate(good) is Ok(_))

  // Reject upstream Electron update that would revert emoon to Electron
  let electron_pkg : UpdateCandidate = {
    format: "electron-appimage",
    target_os: "linux",
    target_arch: "x64",
    sha256: valid_sha,
    signature_verified: true,
    contains_electron: true,
  }
  assert_true(policy.validate_candidate(electron_pkg) is Err(_))

  // Reject unsigned emoon binary
  let unsigned : UpdateCandidate = {
    format: "emoon-single-binary",
    target_os: "linux",
    target_arch: "x64",
    sha256: valid_sha,
    signature_verified: false,
    contains_electron: false,
  }
  assert_true(policy.validate_candidate(unsigned) is Err(_))
}
