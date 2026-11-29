use std::{env, path::PathBuf, process::Command};

fn main() {
    let target = env::var("TARGET").expect("Cargo provides TARGET");
    let arch = if target.starts_with("aarch64") {
        "arm64"
    } else {
        "x86_64"
    };
    let out = PathBuf::from(env::var_os("OUT_DIR").expect("Cargo provides OUT_DIR"));
    let object = out.join("native.o");
    let status = Command::new("xcrun")
        .args([
            "clang",
            "-arch",
            arch,
            "-mmacosx-version-min=13.0",
            "-fobjc-arc",
            "-Wall",
            "-Wextra",
            "-Werror",
            "-c",
            "src/native.m",
            "-o",
        ])
        .arg(&object)
        .status()
        .expect("run macOS SDK clang");
    assert!(status.success(), "compile AppKit bridge");
    println!("cargo:rustc-link-arg={}", object.display());
    println!("cargo:rustc-link-lib=framework=ServiceManagement");
    println!("cargo:rerun-if-changed=src/native.m");
    println!("cargo:rerun-if-changed=src/bridge.h");
}
