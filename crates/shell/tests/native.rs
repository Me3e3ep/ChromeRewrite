#[cfg(target_os = "macos")]
#[test]
fn native_drag_indices() {
    let dir = std::env::temp_dir().join(format!("shell-drag-test-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let exe = dir.join("drag");
    let status = std::process::Command::new("clang")
        .arg(concat!(env!("CARGO_MANIFEST_DIR"), "/tests/native/drag.c"))
        .arg("-o")
        .arg(&exe)
        .status()
        .unwrap();
    assert!(status.success());
    assert!(std::process::Command::new(exe).status().unwrap().success());
    std::fs::remove_dir_all(dir).unwrap();
}
