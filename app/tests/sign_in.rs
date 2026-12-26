//! The path a website sign-in takes, with synthetic data on loopback servers:
//! the user agent in every kind of web view, redirects and cookies across
//! sites, pop-ups with an opener, forms, frames, passkey requests and the
//! message for a refused sign-in. A second test keeps a session across two
//! processes in a data store of its own, which it removes.
#![cfg(target_os = "macos")]
use std::{
    path::{Path, PathBuf},
    process::{Command, Output},
};

const NATIVE: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/native");

/// A build folder that is removed when a test ends, also after a failure.
struct Fixture(PathBuf);

impl Fixture {
    fn build(name: &str) -> Self {
        let root = concat!(env!("CARGO_MANIFEST_DIR"), "/..");
        let dir = std::env::temp_dir().join(format!("browser-{name}-{}", std::process::id()));
        std::fs::create_dir(&dir).unwrap();
        let fixture = Self(dir);
        let built = Command::new("xcrun")
            .args(["clang", "-fobjc-arc", "-fblocks", "-DSHELL_EMBEDDED", "-I"])
            .arg(format!("{root}/crates/shell/native"))
            .args(["-framework", "AppKit", "-framework", "WebKit"])
            .args(["-framework", "PDFKit"])
            .args(["-framework", "UniformTypeIdentifiers"])
            .arg(format!("{root}/crates/shell/native/Shell.m"))
            .arg(format!("{NATIVE}/SignInTest.m"))
            // Browser.m's Rust entry points are not linked into the fixture.
            .arg("-Wl,-undefined,dynamic_lookup")
            .arg("-o")
            .arg(fixture.exe())
            .status()
            .unwrap();
        assert!(built.success());
        fixture
    }

    fn exe(&self) -> PathBuf {
        // WebKit names its folders after the program.
        let name = self.0.file_name().unwrap();
        Path::new(&self.0).join(name)
    }

    fn run(&self, mode: &str, args: &[&str]) -> Output {
        Command::new(self.exe())
            .args([mode, NATIVE])
            .args(args)
            .output()
            .unwrap()
    }
}

impl Drop for Fixture {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

fn check(output: &Output) -> String {
    let text = String::from_utf8_lossy(&output.stdout).into_owned();
    assert!(
        output.status.success(),
        "{}\n{text}{}",
        output.status,
        String::from_utf8_lossy(&output.stderr)
    );
    text
}

#[test]
fn webkit_sign_in_flow() {
    let fixture = Fixture::build("sign-in-flow");
    print!("{}", check(&fixture.run("flow", &[])));
}

#[test]
fn session_survives_a_restart() {
    let fixture = Fixture::build("sign-in-session");
    let major = Command::new("sw_vers")
        .arg("-productVersion")
        .output()
        .unwrap();
    let major = String::from_utf8_lossy(&major.stdout);
    if major.split('.').next().unwrap().parse::<u32>().unwrap() < 14 {
        println!("Skipped: a separate persistent data store needs macOS 14");
        return;
    }
    let store = Command::new("uuidgen").output().unwrap();
    let store = String::from_utf8_lossy(&store.stdout).trim().to_owned();
    let saved = fixture.run("save", &[&store]);
    let out = String::from_utf8_lossy(&saved.stdout).into_owned();
    let port = out
        .lines()
        .find_map(|line| line.strip_prefix("port "))
        .unwrap_or("0");
    let kept = fixture.run("check", &[&store, port]);
    // Remove the store before reporting any failure.
    let removed = fixture.run("remove", &[&store]);
    check(&saved);
    print!("{}", check(&kept));
    check(&removed);
}

#[test]
fn fallback_version_matches_the_bundle() {
    let plist = include_str!("../Info.plist");
    let version = plist
        .split("<key>CFBundleShortVersionString</key>")
        .nth(1)
        .and_then(|rest| rest.split("<string>").nth(1))
        .and_then(|rest| rest.split("</string>").next())
        .unwrap();
    let header = include_str!("../native/UserAgent.h");
    assert!(header.contains(&format!("#define BROWSER_VERSION @\"{version}\"\n")));
}
