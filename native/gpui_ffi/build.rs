use std::{env, path::PathBuf, process::Command};

fn run(command: &mut Command) {
    let status = command.status().expect("start Apple build tool");
    assert!(status.success(), "Apple build command failed: {command:?}");
}

fn main() {
    println!("cargo:rerun-if-changed=src/appkit.m");
    if env::var("CARGO_CFG_TARGET_OS").as_deref() != Ok("macos") {
        return;
    }
    // Keep this in sync with the native AppKit cfg in window_backend.rs.
    // Other architectures can still build the headless crate.
    if env::var("CARGO_CFG_TARGET_ARCH").as_deref() != Ok("aarch64")
        || env::var_os("CARGO_FEATURE_REAL_GPUI").is_some()
    {
        return;
    }
    let dir = PathBuf::from(env::var_os("OUT_DIR").expect("Cargo OUT_DIR"));
    let object = dir.join("appkit.o");
    let archive = dir.join("libemoon_appkit.a");
    run(Command::new("/usr/bin/xcrun")
        .args(["--sdk", "macosx", "clang", "-arch", "arm64", "-fobjc-arc", "-O2", "-Wall", "-Wextra", "-c", "src/appkit.m", "-o"])
        .arg(&object));
    run(Command::new("/usr/bin/ar").arg("rcs").arg(&archive).arg(&object));
    println!("cargo:rustc-link-search=native={}", dir.display());
    println!("cargo:rustc-link-lib=static=emoon_appkit");
    println!("cargo:rustc-link-lib=framework=AppKit");
}
