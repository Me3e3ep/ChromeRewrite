//! Which passive pages idle release may close: pages whose view visited
//! another origin or that follow a form submission stay loaded. Real HTTPS
//! pages come from a loopback server with a certificate made for this run.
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
fn passive_release_keeps_tab_storage_and_form_results() {
    let app = env!("CARGO_MANIFEST_DIR");
    let shell = format!("{app}/../crates/shell/native");
    let dir = std::env::temp_dir().join(format!("browser-release-{}", std::process::id()));
    std::fs::create_dir(&dir).unwrap();
    let mut run = Run { dir, server: None };
    let (exe, cert, key) = (
        run.dir.join("release"),
        run.dir.join("cert.pem"),
        run.dir.join("key.pem"),
    );
    let made = Command::new("/usr/bin/openssl")
        .args([
            "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
        ])
        .args(["-subj", "/CN=localhost", "-keyout"])
        .arg(&key)
        .arg("-out")
        .arg(&cert)
        .output()
        .unwrap();
    assert!(
        made.status.success(),
        "{}",
        String::from_utf8_lossy(&made.stderr)
    );
    let built = Command::new("xcrun")
        .args(["clang", "-fobjc-arc", "-fblocks", "-DSHELL_EMBEDDED", "-I"])
        .arg(&shell)
        .args(["-framework", "AppKit", "-framework", "WebKit"])
        .args(["-framework", "PDFKit"])
        .args(["-framework", "UniformTypeIdentifiers"])
        .arg(format!("{shell}/Shell.m"))
        .arg(format!("{app}/native/ReleaseTest.m"))
        // Browser.m's Rust entry points are not linked into the fixture.
        .arg("-Wl,-undefined,dynamic_lookup")
        .arg("-o")
        .arg(&exe)
        .status()
        .unwrap();
    assert!(built.success());
    let mut server = Command::new("xcrun")
        .arg("python3")
        .arg(format!("{app}/tests/native/release_server.py"))
        .args([&cert, &key])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()
        .unwrap();
    let out = server.stdout.take().unwrap();
    run.server = Some(server);
    let mut ports = String::new();
    BufReader::new(out).read_line(&mut ports).unwrap();
    let output = Command::new(&exe)
        .arg(format!("{app}/native/passive.js"))
        .args(ports.split_whitespace())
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
