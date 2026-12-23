//! Page zoom, Print, Save Page As, View Source, Developer Tools and the page
//! context menu against real WebKit and PDFKit views, then the zoom keys from
//! page focus through the real menu bar. Simulated pages in a non-persistent
//! data store; zoom levels in a temporary 0700 directory. The key-event part
//! needs a logged-in, unlocked desktop session, like the keyboard test.
#[cfg(target_os = "macos")]
#[test]
fn webkit_page_commands() {
    let root = concat!(env!("CARGO_MANIFEST_DIR"), "/..");
    let dir = std::env::temp_dir().join(format!("browser-page-commands-{}", std::process::id()));
    std::fs::create_dir(&dir).unwrap();
    let exe = dir.join("page-commands");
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
        .arg(format!("{root}/app/native/PageCommandsTest.m"))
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
