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

// Typed address classification and search encoding (Foundation only).
#[cfg(target_os = "macos")]
#[test]
fn native_typed_input() {
    let dir = std::env::temp_dir().join(format!("shell-typed-input-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let exe = dir.join("typed-input");
    assert!(std::process::Command::new("xcrun")
        .args([
            "clang",
            "-fobjc-arc",
            "-fblocks",
            "-Werror",
            "-framework",
            "Foundation"
        ])
        .arg(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/tests/native/typed_input.m"
        ))
        .arg("-o")
        .arg(&exe)
        .status()
        .unwrap()
        .success());
    assert!(std::process::Command::new(exe).status().unwrap().success());
    std::fs::remove_dir_all(dir).unwrap();
}

// Find bar count, icons and per-tab state, and the "Not secure" chip.
#[cfg(target_os = "macos")]
#[test]
fn native_find_bar_and_security_chip() {
    let _appkit_guard = APPKIT_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = std::env::temp_dir().join(format!("shell-find-bar-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let exe = dir.join("find-bar");
    assert!(std::process::Command::new("xcrun")
        .args(["clang", "-fobjc-arc", "-fblocks", "-framework", "AppKit"])
        .arg(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/tests/native/find_bar.m"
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

// Chrome's first-click select-all in the address field, with synthetic mouse
// events: drags, multi-clicks, right-clicks, ⌘L and updates while editing.
#[cfg(target_os = "macos")]
#[test]
fn native_address_clicks() {
    let _appkit_guard = APPKIT_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = std::env::temp_dir().join(format!("shell-address-clicks-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let exe = dir.join("address-clicks");
    assert!(std::process::Command::new("xcrun")
        .args(["clang", "-fobjc-arc", "-fblocks", "-framework", "AppKit"])
        .arg(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/tests/native/address_clicks.m"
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
        "{}\n{}\n{}",
        output.status,
        String::from_utf8_lossy(&output.stdout),
        String::from_utf8_lossy(&output.stderr)
    );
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
fn native_dark_mode() {
    let _appkit_guard = APPKIT_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = std::env::temp_dir().join(format!("shell-dark-mode-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let exe = dir.join("dark-mode");
    assert!(std::process::Command::new("xcrun")
        .args(["clang", "-fobjc-arc", "-fblocks"])
        .args([
            "-framework",
            "AppKit",
            "-framework",
            "WebKit",
            "-framework",
            "PDFKit"
        ])
        .arg("-I")
        .arg(concat!(env!("CARGO_MANIFEST_DIR"), "/native"))
        .arg(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/tests/native/dark_mode.m"
        ))
        .arg("-o")
        .arg(&exe)
        .status()
        .unwrap()
        .success());
    // Once in this Mac's own appearance, and once with System resolving to
    // Light for this process only (an argument-domain default; nothing is
    // written), so a dark Mac covers both. The real setting is never changed.
    for extra in [&[][..], &["-NSRequiresAquaSystemAppearance", "YES"][..]] {
        let mut run = std::process::Command::new(&exe);
        run.args(extra);
        if let Some(previews) = std::env::var_os("SHELL_PREVIEW_DIR") {
            run.env("SHELL_PREVIEW_DIR", previews);
        }
        let output = run.output().unwrap();
        assert!(
            output.status.success(),
            "{:?} {}\n{}",
            extra,
            output.status,
            String::from_utf8_lossy(&output.stderr)
        );
    }
    std::fs::remove_dir_all(dir).unwrap();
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

// Tab widths, overflow marks, widths kept while closing, pinned tabs, the tab
// menu, the group bubble and drags at the pinned border, in both themes at
// three widths.
#[cfg(target_os = "macos")]
#[test]
fn native_tab_strip() {
    let _appkit_guard = APPKIT_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = std::env::temp_dir().join(format!("shell-tab-strip-{}", std::process::id()));
    std::fs::create_dir(&dir).unwrap();
    let exe = dir.join("tab-strip");
    assert!(std::process::Command::new("xcrun")
        .args(["clang", "-fobjc-arc", "-fblocks", "-framework", "AppKit"])
        .arg(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/tests/native/tab_strip.m"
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

// Address display, suggestions, new tab page and bookmarks bar in both themes.
#[cfg(target_os = "macos")]
#[test]
fn native_address_display() {
    let _appkit_guard = APPKIT_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = std::env::temp_dir().join(format!("shell-address-display-{}", std::process::id()));
    std::fs::create_dir(&dir).unwrap();
    let exe = dir.join("address-display");
    assert!(std::process::Command::new("xcrun")
        .args(["clang", "-fobjc-arc", "-fblocks", "-framework", "AppKit"])
        .arg(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/tests/native/address_display.m"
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
        "{}: {}",
        output.status,
        String::from_utf8_lossy(&output.stderr)
    );
}

// New tab page: wordmark, layout at many sizes, alignment, focus, labels and contrast.
#[cfg(target_os = "macos")]
#[test]
fn native_new_tab_look() {
    let _appkit_guard = APPKIT_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = std::env::temp_dir().join(format!("shell-new-tab-look-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let exe = dir.join("new-tab-look");
    assert!(std::process::Command::new("xcrun")
        .args(["clang", "-fobjc-arc", "-fblocks", "-framework", "AppKit"])
        .arg(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/tests/native/new_tab_look.m"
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
    assert!(run.status().unwrap().success());
    std::fs::remove_dir_all(dir).unwrap();
}

/// Timing and memory only, so it never fails on speed. Run with
/// `cargo test -p shell --test native native_new_tab_bench -- --ignored --nocapture`.
#[cfg(target_os = "macos")]
#[test]
#[ignore]
fn native_new_tab_bench() {
    let _appkit_guard = APPKIT_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = std::env::temp_dir().join(format!("shell-new-tab-bench-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let exe = dir.join("new-tab-bench");
    assert!(std::process::Command::new("xcrun")
        .args([
            "clang",
            "-fobjc-arc",
            "-fblocks",
            "-framework",
            "AppKit",
            "-framework",
            "QuartzCore"
        ])
        .arg(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/tests/native/new_tab_bench.m"
        ))
        .arg("-o")
        .arg(&exe)
        .status()
        .unwrap()
        .success());
    let output = std::process::Command::new(exe).output().unwrap();
    print!("{}", String::from_utf8_lossy(&output.stdout));
    assert!(output.status.success());
    std::fs::remove_dir_all(dir).unwrap();
}

/// Timing and memory only, so it never fails on speed. Run with
/// `cargo test -p shell --test native native_address_bench -- --ignored --nocapture`.
#[cfg(target_os = "macos")]
#[test]
#[ignore]
fn native_address_bench() {
    let _appkit_guard = APPKIT_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = std::env::temp_dir().join(format!("shell-address-bench-{}", std::process::id()));
    std::fs::create_dir(&dir).unwrap();
    let exe = dir.join("address-bench");
    assert!(std::process::Command::new("xcrun")
        .args(["clang", "-fobjc-arc", "-fblocks", "-framework", "AppKit"])
        .arg(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/tests/native/address_bench.m"
        ))
        .arg("-o")
        .arg(&exe)
        .status()
        .unwrap()
        .success());
    let output = std::process::Command::new(exe).output().unwrap();
    std::fs::remove_dir_all(dir).unwrap();
    print!("{}", String::from_utf8_lossy(&output.stdout));
    assert!(output.status.success());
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
        .args(["-framework", "QuartzCore"])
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

// Site icons in tabs, bookmarks and suggestions, and the menus of the Back and
// Forward buttons.
#[cfg(target_os = "macos")]
#[test]
fn native_site_icons_and_history_menus() {
    let _appkit_guard = APPKIT_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = std::env::temp_dir().join(format!("shell-site-icons-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let exe = dir.join("site-icons");
    assert!(std::process::Command::new("xcrun")
        .args(["clang", "-fobjc-arc", "-fblocks", "-framework", "AppKit"])
        .arg(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/tests/native/site_icons.m"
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

// Two-finger history swipes on native page surfaces: direction, the system
// setting, vertical and momentum scrolling, and Back/Forward availability.
#[cfg(target_os = "macos")]
#[test]
fn native_swipe_navigation() {
    let _appkit_guard = APPKIT_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = std::env::temp_dir().join(format!("shell-swipe-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let exe = dir.join("swipe");
    let status = std::process::Command::new("xcrun")
        .args(["clang", "-fobjc-arc", "-fblocks", "-framework", "AppKit"])
        .arg(concat!(env!("CARGO_MANIFEST_DIR"), "/tests/native/swipe.m"))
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
fn native_main_menu() {
    let _appkit_guard = APPKIT_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = std::env::temp_dir().join(format!("shell-main-menu-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let exe = dir.join("main-menu");
    assert!(std::process::Command::new("xcrun")
        .args(["clang", "-fobjc-arc", "-fblocks", "-framework", "AppKit"])
        .arg(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/tests/native/main_menu.m"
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
        "{}\n{}{}",
        output.status,
        String::from_utf8_lossy(&output.stdout),
        String::from_utf8_lossy(&output.stderr)
    );
}
