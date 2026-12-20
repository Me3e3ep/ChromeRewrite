use contracts::{LoadId, PageState, Revision, TabId, TabSnapshot, WindowId};
use shell::{parse_command, render_line, shortcut, Command, Focus, Key, WindowSnapshot};

fn window(id: u64) -> WindowSnapshot {
    WindowSnapshot {
        id: WindowId(id),
        selected: Some(TabId(2)),
        groups: vec![],
        tabs: (1..=3)
            .map(|n| TabSnapshot {
                id: TabId(n),
                load: LoadId(n),
                title: format!("Tab {n}"),
                url: String::new(),
                group: None,
                state: PageState::Ready,
                revision: Revision(0),
            })
            .collect(),
    }
}
#[test]
fn shortcuts_target_each_window_and_respect_editors() {
    for id in [1, 9] {
        let w = window(id);
        assert_eq!(
            shortcut(&w, Focus::Address, Key::NewTab),
            Some(Command::NewTab(w.id))
        );
        assert_eq!(
            shortcut(&w, Focus::Strip, Key::Left),
            Some(Command::Move(w.id, TabId(2), 0))
        );
        assert_eq!(
            shortcut(&w, Focus::Strip, Key::Right),
            Some(Command::Move(w.id, TabId(2), 2))
        );
        for focus in [Focus::Address, Focus::Editor] {
            assert_eq!(shortcut(&w, focus, Key::Left), None);
            assert_eq!(shortcut(&w, focus, Key::Right), None);
        }
        assert_eq!(
            shortcut(&w, Focus::Strip, Key::Close),
            Some(Command::CloseTab(w.id, TabId(2)))
        );
        assert_eq!(
            shortcut(&w, Focus::Strip, Key::Reopen),
            Some(Command::Reopen)
        );
    }
}
#[test]
fn edges_do_not_move() {
    let mut w = window(1);
    w.selected = Some(TabId(1));
    assert_eq!(shortcut(&w, Focus::Strip, Key::Left), None);
    w.selected = Some(TabId(3));
    assert_eq!(shortcut(&w, Focus::Strip, Key::Right), None);
}
#[test]
fn native_messages_and_snapshot_order() {
    assert_eq!(
        parse_command("moveto\t1\t2\t9\t0"),
        Some(Command::MoveTo(WindowId(1), TabId(2), WindowId(9), 0))
    );
    assert_eq!(
        parse_command("nav\t1\t2\t6869"),
        Some(Command::Navigate(TabId(2), "hi".into()))
    );
    assert_eq!(parse_command("nav\t1\t2\tzz"), None);
    let line = render_line(&window(1));
    assert!(line.starts_with("S\t1\t2\t1|"));
    assert!(line.find("2|").unwrap() < line.find("3|").unwrap());
}
