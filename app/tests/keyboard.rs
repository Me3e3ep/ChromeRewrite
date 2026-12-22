//! WebKit keyboard checks against the real menu bar: Undo and Redo in a web
//! textarea, menu shortcuts from page focus, focus after a tab switch and
//! Space scrolling. Needs a logged-in desktop session; uses local HTML only.
#[cfg(target_os = "macos")]
#[test]
fn webkit_keyboard_and_menu_shortcuts() {
    let root = concat!(env!("CARGO_MANIFEST_DIR"), "/..");
    let dir = std::env::temp_dir().join(format!("browser-keyboard-{}", std::process::id()));
    std::fs::create_dir(&dir).unwrap();
    let exe = dir.join("keyboard");
    let built = std::process::Command::new("xcrun")
        .args(["clang", "-fobjc-arc", "-fblocks", "-DSHELL_EMBEDDED", "-I"])
        .arg(format!("{root}/crates/shell/native"))
        .args(["-framework", "AppKit", "-framework", "WebKit"])
        .arg(format!("{root}/crates/shell/native/Shell.m"))
        .arg(format!("{root}/app/native/KeyboardTest.m"))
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
