// AppKit tests share the desktop key-window state even in separate processes.
#[cfg(target_os = "macos")]
static APPKIT_TEST_LOCK: std::sync::Mutex<()> = std::sync::Mutex::new(());

#[cfg(target_os = "macos")]
#[test]
fn native_drag_indices() {
    let _appkit_guard = APPKIT_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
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

#[cfg(target_os = "macos")]
#[test]
fn native_library_windows() {
    let _appkit_guard = APPKIT_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = std::env::temp_dir().join(format!("shell-library-test-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let exe = dir.join("library");
    let status = std::process::Command::new("xcrun")
        .args(["clang", "-fobjc-arc", "-fblocks", "-framework", "AppKit"])
        .arg(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/tests/native/library.m"
        ))
        .arg("-o")
        .arg(&exe)
        .status()
        .unwrap();
    assert!(status.success());
    let mut run = std::process::Command::new(exe);
    if let Some(previews) = std::env::var_os("SHELL_PREVIEW_DIR") {
        run.env("SHELL_PREVIEW_DIR", previews);
    }
    assert!(run.status().unwrap().success());
    std::fs::remove_dir_all(dir).unwrap();
}

#[cfg(target_os = "macos")]
#[test]
fn native_tab_search() {
    let _appkit_guard = APPKIT_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = std::env::temp_dir().join(format!("shell-tab-search-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let exe = dir.join("tab-search");
    let status = std::process::Command::new("xcrun")
        .args(["clang", "-fobjc-arc", "-fblocks", "-framework", "AppKit"])
        .arg(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/tests/native/tab_search.m"
        ))
        .arg("-o")
        .arg(&exe)
        .status()
        .unwrap();
    assert!(status.success());
    assert!(std::process::Command::new(exe).status().unwrap().success());
    std::fs::remove_dir_all(dir).unwrap();
}

#[cfg(target_os = "macos")]
#[test]
fn native_new_tab_shortcuts() {
    let _appkit_guard = APPKIT_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = std::env::temp_dir().join(format!("shell-shortcuts-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let exe = dir.join("shortcuts");
    let status = std::process::Command::new("xcrun")
        .args(["clang", "-fobjc-arc", "-fblocks", "-framework", "AppKit"])
        .arg(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/tests/native/new_tab_shortcuts.m"
        ))
        .arg("-o")
        .arg(&exe)
        .status()
        .unwrap();
    assert!(status.success());
    assert!(std::process::Command::new(exe).status().unwrap().success());
    std::fs::remove_dir_all(dir).unwrap();
}

#[cfg(target_os = "macos")]
#[test]
fn native_omnibox() {
    let _appkit_guard = APPKIT_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = std::env::temp_dir().join(format!("shell-omnibox-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let exe = dir.join("omnibox");
    assert!(std::process::Command::new("xcrun")
        .args(["clang", "-fobjc-arc", "-fblocks", "-framework", "AppKit"])
        .arg(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/tests/native/omnibox.m"
        ))
        .arg("-o")
        .arg(&exe)
        .status()
        .unwrap()
        .success());
    assert!(std::process::Command::new(exe).status().unwrap().success());
    std::fs::remove_dir_all(dir).unwrap();
}

#[cfg(target_os = "macos")]
#[test]
fn native_dropdown_clicks() {
    let _appkit_guard = APPKIT_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = std::env::temp_dir().join(format!("shell-dropdown-clicks-{}", std::process::id()));
    std::fs::create_dir(&dir).unwrap();
    let exe = dir.join("dropdown-clicks");
    assert!(std::process::Command::new("xcrun")
        .args(["clang", "-fobjc-arc", "-fblocks", "-framework", "AppKit"])
        .arg(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/tests/native/dropdown_clicks.m"
        ))
        .arg("-o")
        .arg(&exe)
        .status()
        .unwrap()
        .success());
    let output = std::process::Command::new(exe).output().unwrap();
    std::fs::remove_dir_all(dir).unwrap();
    assert!(
        output.status.success(),
        "{}\n{}",
        output.status,
        String::from_utf8_lossy(&output.stderr)
    );
}

#[cfg(target_os = "macos")]
#[test]
fn native_menu_events() {
    let _appkit_guard = APPKIT_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = std::env::temp_dir().join(format!("shell-menu-events-{}", std::process::id()));
    std::fs::create_dir(&dir).unwrap();
    let exe = dir.join("menu-events");
    assert!(std::process::Command::new("xcrun")
        .args(["clang", "-fobjc-arc", "-fblocks", "-framework", "AppKit"])
        .arg(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/tests/native/menu_events.m"
        ))
        .arg("-o")
        .arg(&exe)
        .status()
        .unwrap()
        .success());
    let output = std::process::Command::new(exe).output().unwrap();
    std::fs::remove_dir_all(dir).unwrap();
    assert!(
        output.status.success(),
        "{}\n{}",
        output.status,
        String::from_utf8_lossy(&output.stderr)
    );
}

#[cfg(target_os = "macos")]
#[test]
fn native_lossy_utf8() {
    let dir = std::env::temp_dir().join(format!("shell-lossy-utf8-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let exe = dir.join("lossy-utf8");
    assert!(std::process::Command::new("xcrun")
        .args(["clang", "-fobjc-arc", "-framework", "Foundation"])
        .arg(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/tests/native/lossy_utf8.m"
        ))
        .arg("-o")
        .arg(&exe)
        .status()
        .unwrap()
        .success());
    let output = std::process::Command::new(exe).output().unwrap();
    std::fs::remove_dir_all(dir).unwrap();
    assert!(
        output.status.success(),
        "{}\n{}",
        output.status,
        String::from_utf8_lossy(&output.stderr)
    );
}

#[cfg(target_os = "macos")]
#[test]
fn native_appearance() {
    let _appkit_guard = APPKIT_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = std::env::temp_dir().join(format!("shell-appearance-{}", std::process::id()));
    std::fs::create_dir(&dir).unwrap();
    let exe = dir.join("appearance");
    assert!(std::process::Command::new("xcrun")
        .args(["clang", "-fobjc-arc", "-fblocks", "-framework", "AppKit"])
        .arg(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/tests/native/appearance.m"
        ))
        .arg("-o")
        .arg(&exe)
        .status()
        .unwrap()
        .success());
    let mut run = std::process::Command::new(exe);
    if let Some(previews) = std::env::var_os("SHELL_PREVIEW_DIR") {
        run.env("SHELL_PREVIEW_DIR", previews);
    }
    let output = run.output().unwrap();
    std::fs::remove_dir_all(dir).unwrap();
    assert!(
        output.status.success(),
        "{}\n{}",
        output.status,
        String::from_utf8_lossy(&output.stderr)
    );
}

#[cfg(target_os = "macos")]
#[test]
fn native_tab_state() {
    let _appkit_guard = APPKIT_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = std::env::temp_dir().join(format!("shell-tab-state-{}", std::process::id()));
    std::fs::create_dir(&dir).unwrap();
    let exe = dir.join("tab-state");
    assert!(std::process::Command::new("xcrun")
        .args(["clang", "-fobjc-arc", "-fblocks", "-framework", "AppKit"])
        .arg(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/tests/native/tab_state.m"
        ))
        .arg("-o")
        .arg(&exe)
        .status()
        .unwrap()
        .success());
    let output = std::process::Command::new(exe).output().unwrap();
    std::fs::remove_dir_all(dir).unwrap();
    assert!(
        output.status.success(),
        "{}\n{}",
        output.status,
        String::from_utf8_lossy(&output.stderr)
    );
}

// Drop indices for tabs and group chips, collapsed groups, crowded strips
// and the chips shown at either edge while scrolling.
#[cfg(target_os = "macos")]
#[test]
fn native_group_drag() {
    let _appkit_guard = APPKIT_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = std::env::temp_dir().join(format!("shell-group-drag-{}", std::process::id()));
    std::fs::create_dir(&dir).unwrap();
    let exe = dir.join("group-drag");
    assert!(std::process::Command::new("xcrun")
        .args(["clang", "-fobjc-arc", "-fblocks", "-framework", "AppKit"])
        .arg(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/tests/native/group_drag.m"
        ))
        .arg("-o")
        .arg(&exe)
        .status()
        .unwrap()
        .success());
    let output = std::process::Command::new(exe).output().unwrap();
    std::fs::remove_dir_all(dir).unwrap();
    assert!(
        output.status.success(),
        "{}\n{}",
        output.status,
        String::from_utf8_lossy(&output.stderr)
    );
}

// Live tab and group dragging with synthetic events: frames before mouse-up,
// drop indices and groups, Esc, clicks, renders mid-drag, moves to another
// window, 200 tabs and the group underline in both appearances.
#[cfg(target_os = "macos")]
#[test]
fn native_tab_drag_live() {
    let _appkit_guard = APPKIT_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = std::env::temp_dir().join(format!("shell-tab-drag-live-{}", std::process::id()));
    std::fs::create_dir(&dir).unwrap();
    let exe = dir.join("tab-drag-live");
    assert!(std::process::Command::new("xcrun")
        .args(["clang", "-fobjc-arc", "-fblocks", "-framework", "AppKit"])
        .arg(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/tests/native/tab_drag_live.m"
        ))
        .arg("-o")
        .arg(&exe)
        .status()
        .unwrap()
        .success());
    let mut run = std::process::Command::new(exe);
    if let Some(previews) = std::env::var_os("SHELL_PREVIEW_DIR") {
        run.env("SHELL_PREVIEW_DIR", previews);
    }
    let output = run.output().unwrap();
    std::fs::remove_dir_all(dir).unwrap();
    assert!(
        output.status.success(),
        "{}\n{}",
        output.status,
        String::from_utf8_lossy(&output.stderr)
    );
}

/// Timing only, so it never fails on speed. Run with
/// `cargo test -p shell --test native native_strip_bench -- --ignored --nocapture`.
#[cfg(target_os = "macos")]
#[test]
#[ignore]
fn native_strip_bench() {
    let _appkit_guard = APPKIT_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = std::env::temp_dir().join(format!("shell-strip-bench-{}", std::process::id()));
    std::fs::create_dir(&dir).unwrap();
    let exe = dir.join("strip-bench");
    assert!(std::process::Command::new("xcrun")
        .args(["clang", "-fobjc-arc", "-fblocks", "-framework", "AppKit"])
        .arg(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/tests/native/strip_bench.m"
        ))
        .arg("-o")
        .arg(&exe)
        .status()
        .unwrap()
        .success());
    let output = std::process::Command::new(exe)
        .arg("--state")
        .output()
        .unwrap();
    std::fs::remove_dir_all(dir).unwrap();
    print!("{}", String::from_utf8_lossy(&output.stdout));
    assert!(output.status.success());
}

#[cfg(target_os = "macos")]
#[test]
fn native_bookmark_link_clicks() {
    let _appkit_guard = APPKIT_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = std::env::temp_dir().join(format!("shell-bookmark-links-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let exe = dir.join("bookmark-links");
    assert!(std::process::Command::new("xcrun")
        .args(["clang", "-fobjc-arc", "-fblocks", "-framework", "AppKit"])
        .arg(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/tests/native/bookmark_links.m"
        ))
        .arg("-o")
        .arg(&exe)
        .status()
        .unwrap()
        .success());
    let output = std::process::Command::new(exe).output().unwrap();
    std::fs::remove_dir_all(dir).unwrap();
    assert!(
        output.status.success(),
        "{}\n{}",
        output.status,
        String::from_utf8_lossy(&output.stderr)
    );
}

// The real menu bar with synthetic keys: shortcuts, Undo and Redo in a text
// field, Find repeat, focus after tab changes and the ⌘Q guard.
#[cfg(target_os = "macos")]
#[test]
fn native_keyboard() {
    let _appkit_guard = APPKIT_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = std::env::temp_dir().join(format!("shell-keyboard-{}", std::process::id()));
    std::fs::create_dir(&dir).unwrap();
    let exe = dir.join("keyboard");
    assert!(std::process::Command::new("xcrun")
        .args(["clang", "-fobjc-arc", "-fblocks", "-framework", "AppKit"])
        .arg(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/tests/native/keyboard.m"
        ))
        .arg("-o")
        .arg(&exe)
        .status()
        .unwrap()
        .success());
    let output = std::process::Command::new(exe).output().unwrap();
    std::fs::remove_dir_all(dir).unwrap();
    assert!(
        output.status.success(),
        "{}\n{}",
        output.status,
        String::from_utf8_lossy(&output.stderr)
    );
}
