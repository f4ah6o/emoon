///|
test "resolve_app_manifest resolves generic ESM and CJS Electron apps from VFS" {
  let vfs_esm = @assets.Vfs::new()
    .add_utf8(
      "package.json",
      "{\"name\":\"@example/my-app\",\"version\":\"1.2.3\",\"type\":\"module\",\"main\":\"./lib/main.js\"}",
    )
    .add_utf8("lib/main.js", "import { app } from 'electron'\n")
  let m = match resolve_app_manifest(vfs_esm) {
    Ok(v) => v
    Err(e) => fail(e)
  }
  assert_eq(m.name, "@example/my-app")
  assert_eq(m.version, "1.2.3")
  assert_eq(m.main_entry, "lib/main.js")
  assert_true(m.is_esm)

  // Missing main entry in VFS must fail cleanly
  let vfs_missing = @assets.Vfs::new().add_utf8(
    "package.json",
    "{\"name\":\"broken\",\"main\":\"dist/missing.js\"}",
  )
  assert_true(resolve_app_manifest(vfs_missing) is Err(_))
}

///|
test "verify_manifest_json validates unmodified SHA-256 manifest and catches tampering" {
  let vfs = @assets.Vfs::new().add_utf8("main.js", "abc")
  let ok_json = "{\"files\":[{\"relativePath\":\"main.js\",\"byteLength\":3,\"sha256\":\"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad\"}]}"
  assert_eq(verify_manifest_json(vfs, ok_json), Ok(1))

  let tampered_json = "{\"files\":[{\"relativePath\":\"main.js\",\"byteLength\":3,\"sha256\":\"0000000000000000000000000000000000000000000000000000000000000000\"}]}"
  assert_true(verify_manifest_json(vfs, tampered_json) is Err(_))
}

///|
test "resolve_app_manifest_dir reads an unmodified application directory" {
  let m = match resolve_app_manifest_dir("tests/fixtures/minimal-electron-app") {
    Ok(v) => v
    Err(e) => fail(e)
  }
  assert_eq(m.name, "emoon-minimal-electron-app")
  assert_eq(m.version, "0.1.0")
  assert_eq(m.main_entry, "main.js")
  assert_true(m.is_esm)
  assert_true(resolve_app_manifest_dir("tests/fixtures/missing-app-dir") is Err(_))
}

///|
test "resolve_app_manifest resolves directory and extensionless package.json main entries" {
  let vfs_dir = @assets.Vfs::new()
    .add_utf8(
      "package.json",
      "{\"name\":\"webpack-app\",\"version\":\"1.0.0\",\"main\":\"./.webpack/main\"}",
    )
    .add_utf8(".webpack/main/index.js", "module.exports = {}\n")
  let m_dir = match resolve_app_manifest(vfs_dir) {
    Ok(v) => v
    Err(e) => fail(e)
  }
  assert_eq(m_dir.main_entry, ".webpack/main/index.js")
  assert_false(m_dir.is_esm)

  let vfs_extless = @assets.Vfs::new()
    .add_utf8(
      "package.json",
      "{\"name\":\"extless-app\",\"version\":\"1.0.0\",\"main\":\"./dist/main\"}",
    )
    .add_utf8("dist/main.cjs", "module.exports = {}\n")
  let m_ext = match resolve_app_manifest(vfs_extless) {
    Ok(v) => v
    Err(e) => fail(e)
  }
  assert_eq(m_ext.main_entry, "dist/main.cjs")
  assert_false(m_ext.is_esm)
}
