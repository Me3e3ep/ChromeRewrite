use std::{env, path::PathBuf, process::Command};

fn main() {
    if env::var("CARGO_CFG_TARGET_OS").as_deref() != Ok("macos") {
        return;
    }
    let out = PathBuf::from(env::var_os("OUT_DIR").unwrap());
    let shell = "../crates/shell/native";
    println!("cargo:rerun-if-changed={shell}");
    println!("cargo:rerun-if-changed=native");
    for (name, src) in [
        ("shell", "../crates/shell/native/Shell.m"),
        ("host", "native/Browser.m"),
    ] {
        let obj = out.join(format!("{name}.o"));
        let status = Command::new("xcrun")
            .args([
                "clang",
                "-fobjc-arc",
                "-fblocks",
                "-DSHELL_EMBEDDED",
                "-I",
                shell,
                "-c",
                src,
                "-o",
            ])
            .arg(&obj)
            .status()
            .expect("macOS command line tools required");
        assert!(status.success(), "failed to compile {src}");
        println!("cargo:rustc-link-arg-bin=browser={}", obj.display());
    }
    for framework in [
        "CoreGraphics",
        "AppKit",
        "WebKit",
        "PDFKit",
        "UniformTypeIdentifiers",
        "Network",
    ] {
        println!("cargo:rustc-link-lib=framework={framework}");
    }
}
