//! Pinch and smart zoom on pages opened through page_open: the pointer anchor,
//! limits, Actual Size, history swipes, Find, clicks, tab switches, unloading
//! and PDFs. Synthetic gestures go straight to the view, so no key window is
//! needed. Real trackpad gestures need a manual check.
#[cfg(target_os = "macos")]
#[test]
fn webkit_pinch_zoom() {
    let root = concat!(env!("CARGO_MANIFEST_DIR"), "/..");
    let dir = std::env::temp_dir().join(format!("browser-pinch-{}", std::process::id()));
    std::fs::create_dir(&dir).unwrap();
    let exe = dir.join("pinch");
    let built = std::process::Command::new("xcrun")
        .args(["clang", "-fobjc-arc", "-fblocks", "-DSHELL_EMBEDDED", "-I"])
        .arg(format!("{root}/crates/shell/native"))
        .args([
            "-framework",
            "AppKit",
            "-framework",
            "WebKit",
            "-framework",
            "PDFKit",
        ])
        .args(["-framework", "UniformTypeIdentifiers"])
        .arg(format!("{root}/crates/shell/native/Shell.m"))
        .arg(format!("{root}/app/native/PinchTest.m"))
        // Browser.m's Rust entry points are not linked into the fixture.
        .arg("-Wl,-undefined,dynamic_lookup")
        .arg("-o")
        .arg(&exe)
        .status()
        .unwrap();
    assert!(built.success());
    let output = std::process::Command::new(&exe).output().unwrap();
    std::fs::remove_dir_all(dir).unwrap();
    assert!(
        output.status.success(),
        "{}\n{}{}",
        output.status,
        String::from_utf8_lossy(&output.stdout),
        String::from_utf8_lossy(&output.stderr)
    );
}
