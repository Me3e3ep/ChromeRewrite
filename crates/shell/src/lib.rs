//! Snapshot-driven macOS browser chrome. The native view owns no tab state.
pub use contracts::{Activity, Command, WindowSnapshot};
use contracts::{Disposition, GroupId, PageState, TabId, TabSnapshot, WindowId};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Focus {
    Strip,
    Address,
    Editor,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Key {
    NewTab,
    Close,
    Reopen,
    Left,
    Right,
}

/// None leaves the event to the native text system.
pub fn shortcut(window: &WindowSnapshot, focus: Focus, key: Key) -> Option<Command> {
    let tab = window.selected;
    match key {
        Key::NewTab => Some(Command::NewTab(window.id)),
        Key::Reopen => Some(Command::Reopen),
        Key::Close => tab.map(|t| Command::CloseTab(window.id, t)),
        Key::Left | Key::Right if focus == Focus::Strip => {
            let index = window.tabs.iter().position(|t| Some(t.id) == tab)?;
            let next = if key == Key::Left {
                index.checked_sub(1)?
            } else {
                index.checked_add(1)?
            };
            if next >= window.tabs.len() {
                return None;
            }
            Some(Command::Move(window.id, tab?, next))
        }
        _ => None,
    }
}

fn hex(s: &str) -> String {
    s.as_bytes().iter().map(|b| format!("{b:02x}")).collect()
}
/// Line protocol consumed by native/Shell.m. Strings are UTF-8 encoded as hex.
/// Each tab is `id|title|url|group|color|gid|collapsed|state`.
pub fn render_line(w: &WindowSnapshot) -> String {
    render_line_with(w, |_| Activity::default())
}

/// Like [`render_line`], with live engine activity per tab. The host passes
/// what the engine reports, so a tab shows loading for its whole main-frame
/// load and a speaker while it plays audio.
pub fn render_line_with(w: &WindowSnapshot, activity: impl Fn(&TabSnapshot) -> Activity) -> String {
    let mut fields = vec![
        "S".into(),
        w.id.0.to_string(),
        w.selected
            .map(|t| t.0.to_string())
            .unwrap_or_else(|| "-".into()),
    ];
    for t in &w.tabs {
        let group = t.group.and_then(|id| w.groups.iter().find(|g| g.id == id));
        fields.push(format!(
            "{}|{}|{}|{}|{}|{}|{}|{}",
            t.id.0,
            hex(&t.title),
            hex(&t.url),
            group.map(|g| hex(&g.name)).unwrap_or_default(),
            group.map(|g| hex(&g.color)).unwrap_or_default(),
            group.map(|g| g.id.0.to_string()).unwrap_or_default(),
            group.is_some_and(|g| g.collapsed) as u8,
            tab_state(t, &activity(t))
        ));
    }
    fields.join("\t")
}

/// One state letter, then flags in any order: `a` when the page plays audio,
/// `p` when the tab is pinned. `l` loading, `r` ready, `f` failed, `u`
/// unloaded. An unloaded tab has no page, so it never shows loading or audio
/// even if stale activity says otherwise. Flags go here because the native
/// parser drops a tab whose field count it does not know, while it ignores
/// letters it does not know.
fn tab_state(t: &TabSnapshot, a: &Activity) -> String {
    let pin = if t.pinned { "p" } else { "" };
    let state = match t.state {
        PageState::Unloaded => return format!("u{pin}"),
        PageState::Loading => 'l',
        _ if a.loading => 'l',
        PageState::Failed(_) => 'f',
        PageState::Ready => 'r',
    };
    let mut code = state.to_string();
    if a.playing {
        code.push('a');
    }
    code + pin
}
fn unhex(s: &str) -> Option<String> {
    if !s.len().is_multiple_of(2) || !s.is_ascii() {
        return None;
    }
    let bytes: Option<Vec<u8>> = (0..s.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&s[i..i + 2], 16).ok())
        .collect();
    String::from_utf8(bytes?).ok()
}
/// Decode native gestures into the shared command path.
pub fn parse_command(line: &str) -> Option<Command> {
    let p: Vec<_> = line.trim_end().split('\t').collect();
    let w = || Some(WindowId(p.get(1)?.parse().ok()?));
    let t = || Some(TabId(p.get(2)?.parse().ok()?));
    match *p.first()? {
        "new" => Some(Command::NewTab(w()?)),
        "window" => Some(Command::NewWindow),
        "closewindow" => Some(Command::CloseWindow(w()?)),
        "close" => Some(Command::CloseTab(w()?, t()?)),
        "select" => Some(Command::Select(w()?, t()?)),
        "reopen" => Some(Command::Reopen),
        "move" => Some(Command::Move(w()?, t()?, p.get(3)?.parse().ok()?)),
        "moveto" => Some(Command::MoveTo(
            w()?,
            t()?,
            WindowId(p.get(3)?.parse().ok()?),
            p.get(4)?.parse().ok()?,
        )),
        "drop" => Some(Command::DropTab(
            w()?,
            t()?,
            p.get(3)?.parse().ok()?,
            p.get(4)?.parse().ok().map(GroupId),
        )),
        "groupnew" => Some(Command::SetGroup(
            w()?,
            vec![t()?],
            unhex(p.get(3)?)?,
            unhex(p.get(4)?)?,
        )),
        "groupjoin" => Some(Command::JoinGroup(
            w()?,
            t()?,
            Some(GroupId(p.get(3)?.parse().ok()?)),
        )),
        "ungrouptab" => Some(Command::JoinGroup(w()?, t()?, None)),
        "groupedit" => Some(Command::EditGroup(
            w()?,
            GroupId(p.get(2)?.parse().ok()?),
            unhex(p.get(3)?)?,
            unhex(p.get(4)?)?,
        )),
        "collapse" => Some(Command::CollapseGroup(
            w()?,
            GroupId(p.get(2)?.parse().ok()?),
            p.get(3)?.parse().ok()?,
        )),
        "ungroup" => Some(Command::Ungroup(w()?, GroupId(p.get(2)?.parse().ok()?))),
        "groupclose" => Some(Command::CloseGroup(w()?, GroupId(p.get(2)?.parse().ok()?))),
        "grouptab" => Some(Command::GroupTab(w()?, GroupId(p.get(2)?.parse().ok()?))),
        "groupmove" => Some(Command::MoveGroup(
            w()?,
            GroupId(p.get(2)?.parse().ok()?),
            p.get(3)?.parse().ok()?,
        )),
        "pin" => Some(Command::SetPinned(w()?, t()?, true)),
        "unpin" => Some(Command::SetPinned(w()?, t()?, false)),
        "nav" => Some(Command::Navigate(t()?, unhex(p.get(3)?)?)),
        // open <opener tab> <hex url> <bg|fg|win>
        "open" => Some(Command::OpenLink(
            TabId(p.get(1)?.parse().ok()?),
            unhex(p.get(2)?)?,
            match *p.get(3)? {
                "bg" => Disposition::BackgroundTab,
                "fg" => Disposition::ForegroundTab,
                "win" => Disposition::Window,
                _ => return None,
            },
        )),
        _ => None,
    }
}

/// Page controls require engine history operations from the application host.
/// They are separate from tab commands because the shared contract has no history commands.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PageControl {
    Back,
    Forward,
    Reload,
    /// ⇧⌘R: reload without validating cached responses.
    ReloadIgnoringCache,
}

/// `go <window> <tab> <entry>`: jump to one entry of the Back/Forward list.
/// The native side numbers entries when it lists them and refuses a number
/// that is no longer in the tab's list or whose history was cleared.
pub fn parse_history_jump(line: &str) -> Option<(WindowId, TabId, u64)> {
    let fields: Vec<_> = line.trim_end().split('\t').collect();
    let ["go", window, tab, entry] = fields.as_slice() else {
        return None;
    };
    Some((
        WindowId(window.parse().ok()?),
        TabId(tab.parse().ok()?),
        entry.parse().ok()?,
    ))
}

pub fn parse_page_control(line: &str) -> Option<(WindowId, TabId, PageControl)> {
    let fields: Vec<_> = line.trim_end().split('\t').collect();
    let [action, window, tab] = fields.as_slice() else {
        return None;
    };
    let action = match *action {
        "back" => PageControl::Back,
        "forward" => PageControl::Forward,
        "reload" => PageControl::Reload,
        "reload-hard" => PageControl::ReloadIgnoringCache,
        _ => return None,
    };
    Some((
        WindowId(window.parse().ok()?),
        TabId(tab.parse().ok()?),
        action,
    ))
}
