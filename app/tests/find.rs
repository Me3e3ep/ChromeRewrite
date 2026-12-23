//! WebKit and PDFKit Find: matching, the "n/m" count from the isolated
//! counting script and PDFKit's streamed matches, and cleanup. Uses local
//! HTML and an in-memory PDF only.
#[cfg(target_os = "macos")]
#[test]
fn webkit_and_pdfkit_find_counts() {
    let root = concat!(env!("CARGO_MANIFEST_DIR"), "/..");
    let dir = std::env::temp_dir().join(format!("browser-find-{}", std::process::id()));
    std::fs::create_dir(&dir).unwrap();
    let exe = dir.join("find");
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
        .arg(format!("{root}/crates/shell/native/Shell.m"))
        .arg(format!("{root}/app/native/FindPageTest.m"))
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
