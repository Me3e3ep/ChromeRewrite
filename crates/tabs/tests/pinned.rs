//! Pinned tabs: always first, never grouped, and kept through every command.
use contracts::*;
use tabs::Tabs;

fn strip(n: usize) -> (Tabs, WindowId, Vec<TabId>) {
    let mut b = Tabs::default();
    b.command(Command::NewWindow);
    let w = b.windows()[0].id;
    for _ in 1..n {
        b.command(Command::NewTab(w));
    }
    let ids = order(&b, w);
    (b, w, ids)
}
fn order(b: &Tabs, w: WindowId) -> Vec<TabId> {
    b.window(w).unwrap().tabs.iter().map(|t| t.id).collect()
}
fn tab(b: &Tabs, w: WindowId, id: TabId) -> TabSnapshot {
    let win = b.window(w).unwrap();
    win.tabs.iter().find(|t| t.id == id).unwrap().clone()
}
fn pins(b: &Tabs, w: WindowId) -> usize {
    b.window(w)
        .unwrap()
        .tabs
        .iter()
        .filter(|t| t.pinned)
        .count()
}
fn group(b: &mut Tabs, w: WindowId, ids: &[TabId]) -> GroupId {
    b.command(Command::SetGroup(
        w,
        ids.to_vec(),
        "G".into(),
        "blue".into(),
    ));
    tab(b, w, ids[0]).group.unwrap()
}
fn opened(b: &mut Tabs, opener: TabId, d: Disposition) -> TabId {
    let effects = b.command(Command::OpenLink(opener, "https://a.test/".into(), d));
    let key = effects.iter().find_map(|e| match e {
        Effect::Page(PageRequest::Open(k, _)) => Some(k.tab),
        _ => None,
    });
    key.unwrap()
}

#[test]
fn pinning_goes_to_the_border_and_back() {
    let (mut b, w, t) = strip(4);
    b.command(Command::Select(w, t[1]));
    b.command(Command::SetPinned(w, t[2], true));
    b.command(Command::SetPinned(w, t[3], true));
    assert_eq!(order(&b, w), [t[2], t[3], t[0], t[1]]);
    // Repeating it changes nothing, and neither do unknown tabs or windows.
    b.command(Command::SetPinned(w, t[2], true));
    b.command(Command::SetPinned(w, TabId(999), true));
    b.command(Command::SetPinned(WindowId(999), t[0], true));
    assert_eq!(order(&b, w), [t[2], t[3], t[0], t[1]]);
    // The page stays loaded and selected.
    let load = tab(&b, w, t[1]).load;
    let effects = b.command(Command::SetPinned(w, t[1], true));
    assert!(effects.iter().all(|e| matches!(e, Effect::Window(_))));
    assert_eq!(b.window(w).unwrap().selected, Some(t[1]));
    assert_eq!(tab(&b, w, t[1]).load, load);
    // An unpinned tab becomes the first of the others.
    b.command(Command::SetPinned(w, t[2], false));
    assert_eq!(order(&b, w), [t[3], t[1], t[2], t[0]]);
    assert_eq!(pins(&b, w), 2);
}

#[test]
fn moves_and_drops_stay_on_their_side() {
    let (mut b, w, t) = strip(5);
    b.command(Command::SetPinned(w, t[0], true));
    b.command(Command::SetPinned(w, t[1], true));
    b.command(Command::Move(w, t[0], 4));
    assert_eq!(order(&b, w), [t[1], t[0], t[2], t[3], t[4]]);
    b.command(Command::Move(w, t[4], 0));
    assert_eq!(order(&b, w), [t[1], t[0], t[4], t[2], t[3]]);
    b.command(Command::DropTab(w, t[3], 1, None));
    assert_eq!(order(&b, w), [t[1], t[0], t[3], t[4], t[2]]);
    b.command(Command::DropTab(w, t[1], usize::MAX, None));
    assert_eq!(order(&b, w), [t[0], t[1], t[3], t[4], t[2]]);
    assert_eq!(pins(&b, w), 2);
}

#[test]
fn groups_and_pins_exclude_each_other() {
    let (mut b, w, t) = strip(5);
    let g = group(&mut b, w, &[t[2], t[3]]);
    // Unpinning a tab that is not pinned leaves it in its group.
    b.command(Command::SetPinned(w, t[2], false));
    assert_eq!(tab(&b, w, t[2]).group, Some(g));
    // Pinning leaves the group. The last member takes the group with it.
    b.command(Command::SetPinned(w, t[3], true));
    assert_eq!((tab(&b, w, t[3]).group, order(&b, w)[0]), (None, t[3]));
    assert_eq!(b.window(w).unwrap().groups.len(), 1);
    // Dropping a pinned tab on a group leaves it pinned and ungrouped.
    b.command(Command::DropTab(w, t[3], 3, Some(g)));
    let dropped = tab(&b, w, t[3]);
    assert_eq!(
        (dropped.pinned, dropped.group, order(&b, w)[0]),
        (true, None, t[3])
    );
    // Adding it to a group from the menu unpins it, as in Chrome.
    b.command(Command::JoinGroup(w, t[3], Some(g)));
    let joined = tab(&b, w, t[3]);
    assert_eq!((joined.pinned, joined.group), (false, Some(g)));
    // Leaving a group it is not in changes nothing.
    b.command(Command::SetPinned(w, t[0], true));
    b.command(Command::JoinGroup(w, t[0], None));
    assert!(tab(&b, w, t[0]).pinned);
    // So does a new group, which then starts after the pinned tabs.
    b.command(Command::SetPinned(w, t[1], true));
    let new = group(&mut b, w, &[t[0], t[4]]);
    assert_eq!(order(&b, w)[..3], [t[1], t[0], t[4]]);
    assert_eq!(tab(&b, w, t[0]).group, Some(new));
    // A group cannot move in front of them.
    b.command(Command::MoveGroup(w, g, 0));
    assert_eq!(order(&b, w)[0], t[1]);
    b.command(Command::SetPinned(w, t[2], true));
    b.command(Command::SetPinned(w, t[3], true));
    assert!(b.window(w).unwrap().groups.iter().all(|x| x.id != g));
}

#[test]
fn new_tabs_open_after_the_pinned_ones() {
    let (mut b, w, t) = strip(4);
    b.command(Command::SetPinned(w, t[0], true));
    b.command(Command::SetPinned(w, t[1], true));
    b.command(Command::Select(w, t[0]));
    // Links from a pinned tab keep their order, as in Chrome.
    let c1 = opened(&mut b, t[0], Disposition::BackgroundTab);
    let c2 = opened(&mut b, t[0], Disposition::BackgroundTab);
    assert_eq!(order(&b, w), [t[0], t[1], c1, c2, t[2], t[3]]);
    let c3 = opened(&mut b, t[0], Disposition::ForegroundTab);
    assert_eq!(order(&b, w)[2], c3);
    b.command(Command::Select(w, t[0]));
    b.command(Command::NewTab(w));
    let blank = b.window(w).unwrap().selected.unwrap();
    assert_eq!(order(&b, w)[2], blank);
    assert!([c1, c2, c3, blank].iter().all(|id| !tab(&b, w, *id).pinned));
}

#[test]
fn pins_survive_windows_closing_and_reopening() {
    let (mut b, w, t) = strip(4);
    b.command(Command::SetPinned(w, t[0], true));
    b.command(Command::SetPinned(w, t[1], true));
    b.command(Command::CloseTab(w, t[0]));
    b.command(Command::Reopen);
    assert_eq!(order(&b, w)[..2], [t[0], t[1]]);
    assert!(tab(&b, w, t[0]).pinned);
    b.command(Command::NewWindow);
    let other = b.windows()[1].id;
    let blank = order(&b, other)[0];
    b.command(Command::MoveTo(w, t[1], other, usize::MAX));
    assert_eq!(order(&b, other), [t[1], blank]);
    // An unpinned tab lands behind it.
    b.command(Command::MoveTo(w, t[2], other, 0));
    assert_eq!(order(&b, other), [t[1], t[2], blank]);
    b.command(Command::CloseWindow(other));
    b.command(Command::Reopen);
    assert_eq!(order(&b, other), [t[1], t[2], blank]);
    assert_eq!(pins(&b, other), 1);
}

#[test]
fn a_saved_session_restores_pins_and_repairs_their_order() {
    let (mut b, w, t) = strip(4);
    group(&mut b, w, &[t[2], t[3]]);
    b.command(Command::SetPinned(w, t[1], true));
    b.command(Command::Select(w, t[1]));
    let mut saved = b.windows();
    let mut fresh = Tabs::default();
    fresh.append_session(saved.clone());
    let win = &fresh.windows()[0];
    let shape = |w: &WindowSnapshot| {
        let tabs = w.tabs.iter().map(|t| (t.pinned, t.group.is_some()));
        tabs.collect::<Vec<_>>()
    };
    let good = [(true, false), (false, false), (false, true), (false, true)];
    assert_eq!(shape(win), good);
    assert_eq!(win.selected, Some(win.tabs[0].id));
    // Only the selected page loads.
    let live = win.tabs.iter().filter(|t| t.state != PageState::Unloaded);
    assert_eq!(live.count(), 1);
    // A file with a pinned tab in a group, behind the others.
    saved[0].tabs[3].pinned = true;
    saved[0].tabs.swap(0, 1);
    saved[0].selected = Some(t[3]);
    let mut fresh = Tabs::default();
    fresh.append_session(saved);
    let win = &fresh.windows()[0];
    assert_eq!(
        shape(win),
        [(true, false), (true, false), (false, false), (false, true)]
    );
    assert_eq!(win.selected, Some(win.tabs[1].id));
}

#[test]
fn no_sequence_of_commands_mixes_them() {
    let mut seed = 7u64;
    let mut next = move |n: usize| {
        seed = seed
            .wrapping_mul(6364136223846793005)
            .wrapping_add(1442695040888963407);
        (seed >> 33) as usize % n
    };
    let (mut b, _, _) = strip(6);
    b.command(Command::NewWindow);
    for step in 0..20_000 {
        let windows = b.windows();
        let win = &windows[next(windows.len())];
        let w = win.id;
        let other = windows[next(windows.len())].id;
        if win.tabs.is_empty() {
            b.command(Command::NewTab(w));
            continue;
        }
        let t = win.tabs[next(win.tabs.len())].id;
        let i = next(win.tabs.len() + 2);
        let g = (!win.groups.is_empty()).then(|| win.groups[next(win.groups.len().max(1))].id);
        let many = win.tabs.len() > 14;
        b.command(match (next(15), g) {
            (0 | 1, _) => Command::SetPinned(w, t, true),
            (2, _) => Command::SetPinned(w, t, false),
            (3, _) => Command::Move(w, t, i),
            (4, _) => Command::MoveTo(w, t, other, i),
            (5, g) => Command::DropTab(w, t, i, g),
            (6, g) => Command::JoinGroup(w, t, g),
            (7, _) => Command::SetGroup(
                w,
                vec![t, win.tabs[i % win.tabs.len()].id],
                "".into(),
                "".into(),
            ),
            (8, Some(g)) => Command::MoveGroup(w, g, i),
            (9, Some(g)) => Command::GroupTab(w, g),
            (10, Some(g)) => Command::CollapseGroup(w, g, true),
            (11, _) => Command::Select(w, t),
            (12, _) if many => Command::CloseTab(w, t),
            (12, _) => Command::Reopen,
            (13, _) if !many => {
                Command::OpenLink(t, "https://a.test/".into(), Disposition::BackgroundTab)
            }
            _ if many => Command::CloseTab(w, t),
            _ => Command::NewTab(w),
        });
        for win in b.windows() {
            let tabs = &win.tabs;
            assert!(
                tabs.is_sorted_by_key(|t| !t.pinned),
                "step {step}: {tabs:?}"
            );
            assert!(
                tabs.iter().all(|t| !t.pinned || t.group.is_none()),
                "step {step}"
            );
            for g in &win.groups {
                let mut runs = tabs.chunk_by(|a, b| a.group == b.group);
                let runs = runs.by_ref().filter(|r| r[0].group == Some(g.id)).count();
                assert_eq!(runs, 1, "step {step}: group in one piece");
            }
        }
    }
}
