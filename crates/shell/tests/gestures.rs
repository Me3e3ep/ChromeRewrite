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
                pinned: false,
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

#[test]
fn page_controls_target_the_selected_page() {
    use shell::{parse_page_control, PageControl};
    assert_eq!(
        parse_page_control("back\t4\t8"),
        Some((WindowId(4), TabId(8), PageControl::Back))
    );
    assert_eq!(
        parse_page_control("forward\t4\t8"),
        Some((WindowId(4), TabId(8), PageControl::Forward))
    );
    assert_eq!(
        parse_page_control("reload\t4\t8"),
        Some((WindowId(4), TabId(8), PageControl::Reload))
    );
    assert_eq!(
        parse_page_control("reload-hard\t4\t8"),
        Some((WindowId(4), TabId(8), PageControl::ReloadIgnoringCache))
    );
    assert_eq!(parse_page_control("reload\tbad"), None);
}

#[test]
fn snapshot_lines_carry_page_state_and_activity() {
    use shell::{render_line_with, Activity};
    let field = |line: &str, tab: usize| {
        let entry = line.split('\t').nth(2 + tab).unwrap().to_string();
        assert_eq!(entry.split('|').count(), 8, "{entry}");
        entry.rsplit('|').next().unwrap().to_string()
    };
    let mut w = window(1);
    w.tabs[0].state = PageState::Loading;
    w.tabs[1].state = PageState::Unloaded;
    w.tabs[2].state = PageState::Failed("offline".into());
    let line = render_line(&w);
    assert_eq!(
        (field(&line, 1), field(&line, 2), field(&line, 3)),
        ("l".into(), "u".into(), "f".into())
    );
    w.tabs[2].state = PageState::Ready;
    assert_eq!(field(&render_line(&w), 3), "r");

    // Live activity: a ready page still loading its main frame shows the
    // throbber, playback adds the speaker, and an unloaded tab shows neither.
    let busy = Activity {
        loading: true,
        playing: true,
        ..Default::default()
    };
    let line = render_line_with(&w, |t| {
        if t.id == TabId(1) {
            Activity::default()
        } else {
            busy.clone()
        }
    });
    assert_eq!(
        (field(&line, 1), field(&line, 2), field(&line, 3)),
        ("l".into(), "u".into(), "la".into())
    );
    let playing = Activity {
        playing: true,
        ..Default::default()
    };
    assert_eq!(field(&render_line_with(&w, |_| playing.clone()), 3), "ra");
}

#[test]
fn link_openings_parse_each_disposition() {
    use contracts::Disposition::*;
    // "https://a.test/" hex-encoded, as Shell.m and Links.h send it.
    let url = "68747470733a2f2f612e746573742f";
    for (word, d) in [
        ("bg", BackgroundTab),
        ("fg", ForegroundTab),
        ("win", Window),
    ] {
        assert_eq!(
            parse_command(&format!("open\t7\t{url}\t{word}")),
            Some(Command::OpenLink(TabId(7), "https://a.test/".into(), d))
        );
    }
    assert_eq!(parse_command(&format!("open\t7\t{url}\tpopup")), None);
    assert_eq!(parse_command(&format!("open\tx\t{url}\tbg")), None);
    assert_eq!(parse_command("open\t7\tzz\tbg"), None);
    assert_eq!(parse_command("open\t7"), None);
}

#[test]
fn pins_travel_in_the_state_letters() {
    use shell::{render_line_with, Activity};
    let mut w = window(1);
    w.tabs[0].pinned = true;
    w.tabs[1].pinned = true;
    w.tabs[1].state = PageState::Unloaded;
    let playing = Activity {
        playing: true,
        ..Default::default()
    };
    let line = render_line_with(&w, |_| playing.clone());
    let tabs: Vec<Vec<&str>> = line
        .split('\t')
        .skip(3)
        .map(|t| t.split('|').collect())
        .collect();
    // The native parser drops tabs with a field count it does not know.
    assert!(tabs.iter().all(|t| t.len() == 8));
    assert_eq!((tabs[0][7], tabs[1][7], tabs[2][7]), ("rap", "up", "ra"));
    let set = |pinned| Some(Command::SetPinned(WindowId(1), TabId(2), pinned));
    assert_eq!(parse_command("pin\t1\t2"), set(true));
    assert_eq!(parse_command("unpin\t1\t2"), set(false));
    assert_eq!(parse_command("pin\t1"), None);
}

#[test]
fn history_jumps_name_one_entry() {
    use shell::{parse_history_jump, parse_page_control};
    assert_eq!(
        parse_history_jump("go\t4\t8\t17\n"),
        Some((WindowId(4), TabId(8), 17))
    );
    for bad in [
        "go\t4\t8",
        "go\t4\t8\t-1",
        "go\t4\t8\t1\t2",
        "back\t4\t8\t1",
    ] {
        assert_eq!(parse_history_jump(bad), None);
    }
    assert_eq!(parse_page_control("go\t4\t8\t17"), None);
    assert_eq!(parse_command("go\t4\t8\t17"), None);
}
