//! Site icons, the Back/Forward menus, PDF titles and clearing, connected as in
//! the app and driven on real pages from a loopback server.
#![cfg(target_os = "macos")]
use std::{
    io::{BufRead, BufReader},
    path::PathBuf,
    process::{Child, Command, Stdio},
};

/// The folder and server are removed when the test ends, also after a failure.
struct Run {
    dir: PathBuf,
    server: Option<Child>,
}
impl Drop for Run {
    fn drop(&mut self) {
        if let Some(server) = &mut self.server {
            let _ = server.kill();
            let _ = server.wait();
        }
        let _ = std::fs::remove_dir_all(&self.dir);
    }
}

#[test]
fn pages_feed_icons_menus_and_titles() {
    let app = env!("CARGO_MANIFEST_DIR");
    let shell = format!("{app}/../crates/shell/native");
    let dir = std::env::temp_dir().join(format!("browser-connected-{}", std::process::id()));
    std::fs::create_dir(&dir).unwrap();
    let mut run = Run { dir, server: None };
    let exe = run.dir.join("connected");
    let built = Command::new("xcrun")
        .args(["clang", "-fobjc-arc", "-fblocks", "-DSHELL_EMBEDDED", "-I"])
        .arg(&shell)
        .args(["-framework", "AppKit", "-framework", "WebKit"])
        .args(["-framework", "PDFKit"])
        .args(["-framework", "UniformTypeIdentifiers"])
        .arg(format!("{shell}/Shell.m"))
        .arg(format!("{app}/native/ConnectedTest.m"))
        // Browser.m's Rust entry points are not linked into the fixture.
        .arg("-Wl,-undefined,dynamic_lookup")
        .arg("-o")
        .arg(&exe)
        .status()
        .unwrap();
    assert!(built.success());
    let mut server = Command::new("xcrun")
        .arg("python3")
        .arg(format!("{app}/tests/native/connected_server.py"))
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()
        .unwrap();
    let out = server.stdout.take().unwrap();
    run.server = Some(server);
    let mut port = String::new();
    BufReader::new(out).read_line(&mut port).unwrap();
    let output = Command::new(&exe)
        .arg(format!("{app}/native/passive.js"))
        .arg(port.trim())
        .output()
        .unwrap();
    assert!(
        output.status.success(),
        "{}\n{}{}",
        output.status,
        String::from_utf8_lossy(&output.stdout),
        String::from_utf8_lossy(&output.stderr)
    );
}
