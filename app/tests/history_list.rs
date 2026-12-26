//! The Back/Forward list against real WebKit views, and titles for pages
//! without one. Pages come from a scheme served inside the test process.
#[cfg(target_os = "macos")]
#[test]
fn webkit_history_list_and_titles() {
    let native = concat!(env!("CARGO_MANIFEST_DIR"), "/native");
    let dir = std::env::temp_dir().join(format!("browser-history_list-{}", std::process::id()));
    std::fs::create_dir(&dir).unwrap();
    let exe = dir.join("test");
    let built = std::process::Command::new("xcrun")
        .args(["clang", "-fobjc-arc", "-fblocks", "-Wall"])
        .args(["-Wno-unused-function", "-Wno-unused-const-variable"])
        .args(["-framework", "AppKit", "-framework", "WebKit"])
        .arg(format!("{native}/HistoryListTest.m"))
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
    print!("{}", String::from_utf8_lossy(&output.stdout));
}
