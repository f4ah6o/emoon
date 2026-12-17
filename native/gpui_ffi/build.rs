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
    let arch = match env::var("CARGO_CFG_TARGET_ARCH").as_deref() {
        Ok("aarch64") => "arm64",
        Ok("x86_64") => "x86_64",
        _ => panic!("unsupported AppKit target"),
    };
    let dir = PathBuf::from(env::var_os("OUT_DIR").expect("Cargo OUT_DIR"));
    let object = dir.join("appkit.o");
    let archive = dir.join("libemoon_appkit.a");
    run(Command::new("/usr/bin/xcrun")
        .args(["--sdk", "macosx", "clang", "-arch", arch, "-fobjc-arc", "-O2", "-Wall", "-Wextra", "-c", "src/appkit.m", "-o"])
        .arg(&object));
    run(Command::new("/usr/bin/ar").arg("rcs").arg(&archive).arg(&object));
    println!("cargo:rustc-link-search=native={}", dir.display());
    println!("cargo:rustc-link-lib=static=emoon_appkit");
    println!("cargo:rustc-link-lib=framework=AppKit");
}
