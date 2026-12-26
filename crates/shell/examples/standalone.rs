//! Run on macOS with cargo run -p shell --example standalone.
use contracts::{LoadId, PageState, Revision, TabId, TabSnapshot, WindowId, WindowSnapshot};
use shell::{parse_command, render_line, Command};
use std::io::{BufRead, Write};
use std::process::{Command as Process, Stdio};

fn main() -> std::io::Result<()> {
    let source = concat!(env!("CARGO_MANIFEST_DIR"), "/native/Shell.m");
    let exe = std::env::temp_dir().join(format!("rust-browser-shell-{}", std::process::id()));
    let status = Process::new("clang")
        .args(["-fobjc-arc", "-fblocks", "-framework", "AppKit"])
        .arg(source)
        .arg("-o")
        .arg(&exe)
        .status()?;
    if !status.success() {
        return Err(std::io::Error::other("AppKit compilation failed"));
    }
    let mut child = Process::new(&exe)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()?;
    let mut input = child.stdin.take().unwrap();
    let output = child.stdout.take().unwrap();
    let tab = |id, title: &str, url: &str| TabSnapshot {
        id: TabId(id),
        load: LoadId(id),
        title: title.into(),
        url: url.into(),
        group: None,
        pinned: false,
        state: PageState::Ready,
        revision: Revision(0),
    };
    let mut windows = vec![WindowSnapshot {
        id: WindowId(1),
        selected: Some(TabId(2)),
        groups: vec![],
        tabs: vec![
            tab(1, "Local PDF", "file:///sample.pdf"),
            tab(2, "ChatGPT", "https://chatgpt.com"),
            tab(3, "YouTube", "https://youtube.com"),
        ],
    }];
    let mut next = 4;
    let mut closed: Vec<(WindowId, TabSnapshot, usize)> = Vec::new();
    writeln!(input, "{}", render_line(&windows[0]))?;
    input.flush()?;
    for line in std::io::BufReader::new(output).lines() {
        let line = line?;
        if let Some(control) = shell::parse_page_control(&line) {
            println!("{control:?}");
            continue;
        }
        let Some(cmd) = parse_command(&line) else {
            continue;
        };
        println!("{cmd:?}");
        match cmd {
            Command::NewWindow => {
                let id = WindowId(next);
                next += 1;
                let t = tab(next, "New Tab", "");
                next += 1;
                windows.push(WindowSnapshot {
                    id,
                    selected: Some(t.id),
                    tabs: vec![t],
                    groups: vec![],
                });
            }
            Command::Reopen => {
                if let Some((wid, t, i)) = closed.pop() {
                    if let Some(w) = windows.iter_mut().find(|w| w.id == wid) {
                        w.selected = Some(t.id);
                        w.tabs.insert(i.min(w.tabs.len()), t);
                    }
                }
            }
            Command::Navigate(id, url) => {
                for w in &mut windows {
                    if let Some(t) = w.tabs.iter_mut().find(|t| t.id == id) {
                        t.title = url.clone();
                        t.url = url.clone();
                    }
                }
            }
            Command::CloseWindow(id) => windows.retain(|w| w.id != id),
            Command::MoveTo(src, id, dst, i) => {
                if let Some(w) = windows.iter_mut().find(|w| w.id == src) {
                    if let Some(pos) = w.tabs.iter().position(|t| t.id == id) {
                        let t = w.tabs.remove(pos);
                        if w.selected == Some(id) {
                            w.selected = w.tabs.first().map(|t| t.id);
                        }
                        if let Some(w) = windows.iter_mut().find(|w| w.id == dst) {
                            w.selected = Some(id);
                            w.tabs.insert(i.min(w.tabs.len()), t);
                        }
                    }
                }
            }
            other => {
                let wid = match &other {
                    Command::NewTab(w)
                    | Command::Select(w, _)
                    | Command::CloseTab(w, _)
                    | Command::Move(w, _, _) => Some(*w),
                    _ => None,
                };
                if let Some(w) = windows.iter_mut().find(|w| Some(w.id) == wid) {
                    match other {
                        Command::NewTab(_) => {
                            let i = w
                                .tabs
                                .iter()
                                .position(|t| Some(t.id) == w.selected)
                                .map_or(0, |i| i + 1);
                            let t = tab(next, "New Tab", "");
                            next += 1;
                            w.selected = Some(t.id);
                            w.tabs.insert(i, t);
                        }
                        Command::Select(_, id) => {
                            if w.tabs.iter().any(|t| t.id == id) {
                                w.selected = Some(id);
                            }
                        }
                        Command::CloseTab(_, id) => {
                            if let Some(i) = w.tabs.iter().position(|t| t.id == id) {
                                let t = w.tabs.remove(i);
                                closed.push((w.id, t, i));
                                if w.selected == Some(id) {
                                    w.selected = w
                                        .tabs
                                        .get(i.min(w.tabs.len().saturating_sub(1)))
                                        .map(|t| t.id);
                                }
                            }
                        }
                        Command::Move(_, id, i) => {
                            if let Some(pos) = w.tabs.iter().position(|t| t.id == id) {
                                let t = w.tabs.remove(pos);
                                w.tabs.insert(i.min(w.tabs.len()), t);
                            }
                        }
                        _ => {}
                    }
                }
            }
        }
        for w in &windows {
            writeln!(input, "{}", render_line(w))?;
        }
        input.flush()?;
    }
    child.wait()?;
    let _ = std::fs::remove_file(exe);
    Ok(())
}
