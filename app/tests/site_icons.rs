//! Site icons: address rules, redirects, limits, decoding, clearing during a
//! fetch and storage. Public sites are imitated in the process; real pages come
//! from a loopback server. Icons go to a temporary 0700 directory.
#[cfg(target_os = "macos")]
#[test]
fn webkit_site_icons() {
    let native = concat!(env!("CARGO_MANIFEST_DIR"), "/native");
    let dir = std::env::temp_dir().join(format!("browser-site_icons-{}", std::process::id()));
    std::fs::create_dir(&dir).unwrap();
    let exe = dir.join("test");
    let built = std::process::Command::new("xcrun")
        .args(["clang", "-fobjc-arc", "-fblocks", "-Wall", "-I"])
        .arg(format!("{native}/../../crates/shell/native"))
        .args(["-Wno-unused-function", "-Wno-unused-const-variable"])
        .args(["-framework", "AppKit", "-framework", "WebKit"])
        .arg(format!("{native}/SiteIconsTest.m"))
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
