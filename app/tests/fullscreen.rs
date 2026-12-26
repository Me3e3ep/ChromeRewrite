//! Page full screen (requestFullscreen) through the real page and window code.
//! The default test keeps every window hidden and stands in for WebKit's view
//! swap. The ignored test uses WebKit's real full screen window: it covers the
//! screen for about 40 seconds, ends by itself and needs an unlocked desktop.
//! Run it with `cargo test -p browser --test fullscreen -- --ignored`.
#[cfg(target_os = "macos")]
fn run(args: &[&str]) {
    let root = concat!(env!("CARGO_MANIFEST_DIR"), "/..");
    let dir = std::env::temp_dir().join(format!(
        "browser-fullscreen-{}-{}",
        std::process::id(),
        args.len()
    ));
    std::fs::create_dir(&dir).unwrap();
    let exe = dir.join("fullscreen");
    let built = std::process::Command::new("xcrun")
        .args(["clang", "-fobjc-arc", "-fblocks", "-DSHELL_EMBEDDED", "-I"])
        .arg(format!("{root}/crates/shell/native"))
        .args(["-framework", "AppKit", "-framework", "WebKit"])
        .args(["-framework", "PDFKit"])
        .args(["-framework", "UniformTypeIdentifiers"])
        .arg(format!("{root}/crates/shell/native/Shell.m"))
        .arg(format!("{root}/app/native/FullscreenTest.m"))
        // Browser.m's Rust entry points are not linked into the fixture.
        .arg("-Wl,-undefined,dynamic_lookup")
        .arg("-o")
        .arg(&exe)
        .status()
        .unwrap();
    assert!(built.success());
    let output = std::process::Command::new(&exe)
        .args(args)
        .output()
        .unwrap();
    std::fs::remove_dir_all(dir).unwrap();
    assert!(
        output.status.success(),
        "{}\n{}{}",
        output.status,
        String::from_utf8_lossy(&output.stdout),
        String::from_utf8_lossy(&output.stderr)
    );
}

#[cfg(target_os = "macos")]
#[test]
fn page_fullscreen_state() {
    run(&[]);
}

#[cfg(target_os = "macos")]
#[test]
#[ignore = "covers the screen for about 40 seconds"]
fn page_fullscreen_in_webkit() {
    run(&["--real"]);
}
