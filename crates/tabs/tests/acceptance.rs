use contracts::*;
use tabs::Tabs;

fn setup() -> (Tabs, WindowId, TabId) {
    let mut tabs = Tabs::default();
    tabs.command(Command::NewWindow);
    let w = tabs.windows()[0].id;
    let t = tabs.window(w).unwrap().selected.unwrap();
    (tabs, w, t)
}
fn selected(tabs: &Tabs, w: WindowId) -> TabId {
    tabs.window(w).unwrap().selected.unwrap()
}
fn key(tabs: &Tabs, w: WindowId, t: TabId) -> PageKey {
    PageKey {
        tab: t,
        load: tabs
            .window(w)
            .unwrap()
            .tabs
            .iter()
            .find(|x| x.id == t)
            .unwrap()
            .load,
    }
}
fn ready(tabs: &mut Tabs, k: PageKey) {
    tabs.event(EngineEvent::Committed(
        k,
        "https://example.com".into(),
        "Example".into(),
    ));
}
#[test]
fn adjacent_insert_edges_and_search() {
    let (mut b, w, a) = setup();
    b.command(Command::NewTab(w));
    let middle = selected(&b, w);
    b.command(Command::NewTab(w));
    let last = selected(&b, w);
    b.command(Command::Select(w, a));
    b.command(Command::NewTab(w));
    let inserted = selected(&b, w);
    assert_eq!(
        b.window(w)
            .unwrap()
            .tabs
            .iter()
            .map(|t| t.id)
            .collect::<Vec<_>>(),
        vec![a, inserted, middle, last]
    );
    b.command(Command::Move(w, a, 0));
    b.command(Command::Move(w, last, usize::MAX));
    let k = key(&b, w, middle);
    ready(&mut b, k);
    assert_eq!(b.search("EXAMPLE")[0].1.id, middle);
}
#[test]
fn groups_move_windows_and_reopen_in_order() {
    let (mut b, w, a) = setup();
    b.command(Command::NewTab(w));
    let c = selected(&b, w);
    b.command(Command::NewTab(w));
    let d = selected(&b, w);
    b.command(Command::SetGroup(
        w,
        vec![a, c],
        "Study".into(),
        "blue".into(),
    ));
    let g = b.window(w).unwrap().groups[0].id;
    b.command(Command::MoveGroup(w, g, 1));
    assert_eq!(
        b.window(w)
            .unwrap()
            .tabs
            .iter()
            .map(|t| t.id)
            .collect::<Vec<_>>(),
        vec![d, a, c]
    );
    b.command(Command::NewWindow);
    let other = b.windows()[1].id;
    b.command(Command::MoveTo(w, c, other, 0));
    assert_eq!(selected(&b, other), c);
    let before = b.window(other).unwrap().clone();
    b.command(Command::CloseWindow(other));
    b.command(Command::Reopen);
    let restored = b.window(other).unwrap();
    assert_eq!(
        restored.tabs.iter().map(|t| t.id).collect::<Vec<_>>(),
        before.tabs.iter().map(|t| t.id).collect::<Vec<_>>()
    );
    assert_ne!(restored.tabs[0].load, before.tabs[0].load);
}
#[test]
fn reopen_lifo_and_resume_does_not_consume_closed() {
    let (mut b, w, a) = setup();
    let k = key(&b, w, a);
    ready(&mut b, k.clone());
    b.command(Command::NewTab(w));
    let c = selected(&b, w);
    b.command(Command::NewTab(w));
    let d = selected(&b, w);
    b.command(Command::CloseTab(w, c));
    b.command(Command::CloseTab(w, d));
    let saved = b.request_save(a);
    assert!(saved.is_empty()); // selected after closing
    b.command(Command::NewTab(w));
    b.request_save(a);
    b.saved(SaveResult::Saved(k.clone(), Revision(0)));
    b.event(EngineEvent::Released(k.clone()));
    assert_eq!(b.window(w).unwrap().tabs[0].state, PageState::Unloaded);
    b.command(Command::Select(w, a));
    assert_ne!(key(&b, w, a), k);
    b.command(Command::Reopen);
    assert_eq!(selected(&b, w), d);
    b.command(Command::Reopen);
    assert_eq!(selected(&b, w), c);
}
#[test]
fn stale_callbacks_and_edits_cancel_release() {
    let (mut b, w, a) = setup();
    let old = key(&b, w, a);
    ready(&mut b, old.clone());
    b.command(Command::NewTab(w));
    assert!(!b.request_save(a).is_empty());
    b.command(Command::Select(w, a));
    assert!(b
        .saved(SaveResult::Saved(old.clone(), Revision(0)))
        .is_empty());
    b.command(Command::NewTab(w));
    b.request_save(a);
    b.event(EngineEvent::Edited(old.clone(), Revision(1)));
    assert!(b
        .saved(SaveResult::Saved(old.clone(), Revision(0)))
        .is_empty());
    b.command(Command::Navigate(a, "https://new.example".into()));
    assert!(b
        .event(EngineEvent::Failed(old.clone(), "late".into()))
        .is_empty());
    b.command(Command::CloseTab(w, a));
    assert!(b
        .event(EngineEvent::Committed(old, "x".into(), "x".into()))
        .is_empty());
}
#[test]
fn activity_and_failed_save_protect_pages() {
    let (mut b, w, a) = setup();
    let k = key(&b, w, a);
    ready(&mut b, k.clone());
    b.command(Command::NewTab(w));
    b.request_save(a);
    b.event(EngineEvent::Activity(
        k.clone(),
        Activity {
            playing: true,
            ..Default::default()
        },
    ));
    assert!(b
        .saved(SaveResult::Saved(k.clone(), Revision(0)))
        .is_empty());
    assert!(b.request_save(a).is_empty());
    b.event(EngineEvent::Activity(k.clone(), Activity::default()));
    b.request_save(a);
    b.saved(SaveResult::Failed(k));
    assert_eq!(b.window(w).unwrap().tabs[0].state, PageState::Ready);
}

#[test]
fn close_and_move_select_unloaded_neighbors_and_cancel_pending_saves() {
    for moving in [false, true] {
        let (mut b, w, a) = setup();
        let ak = key(&b, w, a);
        ready(&mut b, ak.clone());
        b.command(Command::NewTab(w));
        let c = selected(&b, w);
        b.request_save(a);
        b.saved(SaveResult::Saved(ak.clone(), Revision(0)));
        b.event(EngineEvent::Released(ak.clone()));
        let destination = if moving {
            b.command(Command::NewWindow);
            Some(b.windows()[1].id)
        } else {
            None
        };
        let effects = if let Some(d) = destination {
            b.command(Command::MoveTo(w, c, d, 0))
        } else {
            b.command(Command::CloseTab(w, c))
        };
        assert_eq!(selected(&b, w), a);
        assert_ne!(key(&b, w, a), ak);
        assert!(effects
            .iter()
            .any(|e| matches!(e, Effect::Page(PageRequest::Open(k, _)) if k.tab == a)));
    }

    let (mut b, w, a) = setup();
    let ak = key(&b, w, a);
    ready(&mut b, ak.clone());
    b.command(Command::NewTab(w));
    let c = selected(&b, w);
    b.request_save(a);
    b.command(Command::CloseTab(w, c)); // auto-select a
    b.command(Command::NewTab(w)); // background a again
    assert!(b.saved(SaveResult::Saved(ak, Revision(0))).is_empty());
}

#[test]
fn moving_unloaded_tab_resumes_and_playback_survives_move() {
    let (mut b, w, a) = setup();
    let ak = key(&b, w, a);
    ready(&mut b, ak.clone());
    b.command(Command::NewTab(w));
    b.request_save(a);
    b.saved(SaveResult::Saved(ak.clone(), Revision(0)));
    b.event(EngineEvent::Released(ak.clone()));
    b.command(Command::NewWindow);
    let d = b.windows()[1].id;
    let effects = b.command(Command::MoveTo(w, a, d, 0));
    let resumed = key(&b, d, a);
    assert_ne!(resumed, ak);
    assert!(effects
        .iter()
        .any(|e| matches!(e, Effect::Page(PageRequest::Open(k, _)) if k == &resumed)));
    ready(&mut b, resumed.clone());
    b.event(EngineEvent::Activity(
        resumed,
        Activity {
            playing: true,
            ..Default::default()
        },
    ));
    b.command(Command::MoveTo(d, a, w, 0));
    b.command(Command::NewTab(w)); // select another tab
    assert!(b.request_save(a).is_empty());
}

#[test]
fn moving_selected_tab_cancels_pending_save_in_destination() {
    let (mut b, w, a) = setup();
    let ak = key(&b, w, a);
    ready(&mut b, ak.clone());
    b.command(Command::NewTab(w));
    b.request_save(a);
    b.command(Command::NewWindow);
    let d = b.windows()[1].id;
    b.command(Command::MoveTo(w, a, d, 0));
    b.command(Command::NewTab(d));
    assert!(b.saved(SaveResult::Saved(ak, Revision(0))).is_empty());
}

#[test]
fn live_view_updates_address_and_title_without_duplicate_initial_visits() {
    let (mut tabs, window, tab) = setup();
    let first = key(&tabs, window, tab);
    ready(&mut tabs, first.clone());
    let updates = tabs.event(EngineEvent::Committed(
        first.clone(),
        "https://example.org/next".into(),
        "New title".into(),
    ));
    assert!(!updates
        .iter()
        .any(|effect| matches!(effect, Effect::Visit(_))));
    let snapshot = &tabs.window(window).unwrap().tabs[0];
    assert_eq!(snapshot.url, "https://example.org/next");
    assert_eq!(snapshot.title, "New title");
    tabs.command(Command::Navigate(tab, "https://example.org/other".into()));
    assert!(tabs
        .event(EngineEvent::Committed(first, "old".into(), "stale".into()))
        .is_empty());
}

#[test]
fn retiring_the_last_empty_window_preserves_the_reopen_stack() {
    let (mut tabs, window, tab) = setup();
    tabs.discard_empty_window(window);
    assert!(tabs.window(window).is_some());
    tabs.command(Command::CloseTab(window, tab));
    tabs.discard_empty_window(window);
    assert!(tabs.windows().is_empty());
    tabs.command(Command::Reopen);
    assert_eq!(tabs.windows()[0].selected, Some(tab));
}

#[test]
fn append_session_keeps_current_work_and_loads_only_selected_tabs() {
    let (mut tabs, w, first) = setup();
    tabs.command(Command::NewTab(w));
    let second = selected(&tabs, w);
    tabs.command(Command::SetGroup(
        w,
        vec![first, second],
        "Study".into(),
        "blue".into(),
    ));
    let saved = tabs.windows();
    let events = tabs.append_session(saved.clone());
    assert_eq!(tabs.window(w), Some(&saved[0]));
    assert_eq!(
        events
            .iter()
            .filter(|e| matches!(e, Effect::Page(PageRequest::Open(..))))
            .count(),
        1
    );
    let new = &tabs.windows()[1];
    assert_ne!(new.id, w);
    assert_ne!(new.tabs[0].id, first);
    assert_ne!(new.groups[0].id, saved[0].groups[0].id);
    assert_eq!(new.tabs[0].group, Some(new.groups[0].id));
    assert_eq!(new.selected, Some(new.tabs[1].id));
    assert_eq!(new.tabs[0].state, PageState::Unloaded);
    assert_eq!(new.tabs[1].state, PageState::Loading);
}

#[test]
fn restored_fallback_selection_is_visible() {
    let (mut tabs, w, first) = setup();
    tabs.command(Command::SetGroup(
        w,
        vec![first],
        "Study".into(),
        "blue".into(),
    ));
    let mut saved = tabs.windows();
    saved[0].groups[0].collapsed = true;
    saved[0].selected = None;
    tabs.append_session(saved);
    let restored = &tabs.windows()[1];
    assert_eq!(restored.selected, Some(restored.tabs[0].id));
    assert!(!restored.groups[0].collapsed);
}

#[test]
fn group_lifecycle_uses_ids_and_restores_as_a_batch() {
    let (mut tabs, w, first) = setup();
    tabs.command(Command::NewTab(w));
    let second = selected(&tabs, w);
    tabs.command(Command::NewTab(w));
    let third = selected(&tabs, w);
    tabs.command(Command::SetGroup(w, vec![first], "".into(), "blue".into()));
    tabs.command(Command::SetGroup(w, vec![second], "".into(), "red".into()));
    let groups = tabs.window(w).unwrap().groups.clone();
    assert_ne!(groups[0].id, groups[1].id);
    let g = groups[0].id;
    tabs.command(Command::JoinGroup(w, third, Some(g)));
    tabs.command(Command::EditGroup(w, g, "Work".into(), "green".into()));
    tabs.command(Command::CollapseGroup(w, g, true));
    assert!(
        tabs.window(w)
            .unwrap()
            .groups
            .iter()
            .find(|x| x.id == g)
            .unwrap()
            .collapsed
    );
    tabs.command(Command::Select(w, first));
    assert!(
        !tabs
            .window(w)
            .unwrap()
            .groups
            .iter()
            .find(|x| x.id == g)
            .unwrap()
            .collapsed
    );
    tabs.command(Command::CloseGroup(w, g));
    assert_eq!(tabs.window(w).unwrap().tabs.len(), 1);
    tabs.command(Command::Reopen);
    assert_eq!(tabs.window(w).unwrap().tabs.len(), 3);
    tabs.command(Command::Ungroup(w, g));
    assert!(tabs
        .window(w)
        .unwrap()
        .tabs
        .iter()
        .any(|t| t.id == first && t.group.is_none()));
    assert!(tabs
        .window(w)
        .unwrap()
        .tabs
        .iter()
        .any(|t| t.id == third && t.group.is_none()));
}

#[test]
fn collapsed_groups_keep_a_visible_selection_and_drag_order() {
    let (mut tabs, w, a) = setup();
    tabs.command(Command::NewTab(w));
    let b = selected(&tabs, w);
    tabs.command(Command::SetGroup(
        w,
        vec![a, b],
        "Study".into(),
        "cyan".into(),
    ));
    let g = tabs.window(w).unwrap().groups[0].id;
    tabs.command(Command::CollapseGroup(w, g, true));
    let c = selected(&tabs, w);
    assert_ne!(c, a);
    assert_ne!(c, b);
    assert!(tabs.window(w).unwrap().groups[0].collapsed);
    tabs.command(Command::DropTab(w, c, 2, Some(g)));
    assert!(!tabs.window(w).unwrap().groups[0].collapsed);
    tabs.command(Command::DropTab(w, c, 0, None));
    tabs.command(Command::MoveGroup(w, g, 0));
    let order = |t: &Tabs| {
        t.window(w)
            .unwrap()
            .tabs
            .iter()
            .map(|x| x.id)
            .collect::<Vec<_>>()
    };
    assert_eq!(order(&tabs), vec![a, b, c]);
    tabs.command(Command::CloseGroup(w, g));
    tabs.command(Command::Reopen);
    assert_eq!(order(&tabs), vec![a, b, c]);
}

#[test]
fn typed_address_reuses_the_live_page_under_a_fresh_key() {
    let (mut b, w, a) = setup();
    let old = key(&b, w, a);
    ready(&mut b, old.clone());
    b.command(Command::NewTab(w));
    assert!(!b.request_save(a).is_empty());
    let effects = b.command(Command::Navigate(a, "https://example.org/c".into()));
    let pages: Vec<_> = effects
        .iter()
        .filter_map(|e| match e {
            Effect::Page(p) => Some(p.clone()),
            _ => None,
        })
        .collect();
    let new = key(&b, w, a);
    assert_ne!(new, old);
    assert_eq!(
        pages,
        vec![PageRequest::Navigate(
            old.clone(),
            new.clone(),
            "https://example.org/c".into()
        )]
    );
    let tab = &b.window(w).unwrap().tabs[0];
    assert_eq!(
        (tab.url.as_str(), &tab.state, tab.revision),
        ("https://example.org/c", &PageState::Loading, Revision(0))
    );
    // The pending save and every callback for the previous address are retired.
    assert!(b
        .saved(SaveResult::Saved(old.clone(), Revision(0)))
        .is_empty());
    assert!(b
        .event(EngineEvent::Committed(old.clone(), "x".into(), "x".into()))
        .is_empty());
    assert!(b.event(EngineEvent::Failed(old, "late".into())).is_empty());
    b.event(EngineEvent::Committed(
        new.clone(),
        "https://example.org/c".into(),
        "C".into(),
    ));
    assert_eq!(b.window(w).unwrap().tabs[0].state, PageState::Ready);
    // A failed load stays on the same key so Retry and Back can recover it.
    b.event(EngineEvent::Failed(new.clone(), "refused".into()));
    b.event(EngineEvent::Committed(
        new.clone(),
        "https://example.org/b".into(),
        "B".into(),
    ));
    let tab = &b.window(w).unwrap().tabs[0];
    assert_eq!((tab.state.clone(), tab.load), (PageState::Ready, new.load));
}

#[test]
fn typed_address_in_an_unloaded_tab_opens_without_closing() {
    let (mut b, w, a) = setup();
    let old = key(&b, w, a);
    ready(&mut b, old.clone());
    b.command(Command::NewTab(w));
    b.request_save(a);
    b.saved(SaveResult::Saved(old.clone(), Revision(0)));
    b.event(EngineEvent::Released(old.clone()));
    assert_eq!(b.window(w).unwrap().tabs[0].state, PageState::Unloaded);
    let pages: Vec<_> = b
        .command(Command::Navigate(a, "https://example.org/d".into()))
        .into_iter()
        .filter(|e| matches!(e, Effect::Page(_)))
        .collect();
    let new = key(&b, w, a);
    assert_eq!(
        pages,
        vec![Effect::Page(PageRequest::Open(
            new,
            "https://example.org/d".into()
        ))]
    );
}

fn order(tabs: &Tabs, w: WindowId) -> Vec<TabId> {
    tabs.window(w).unwrap().tabs.iter().map(|t| t.id).collect()
}
fn open(tabs: &mut Tabs, opener: TabId, url: &str, d: Disposition) -> (TabId, Vec<Effect>) {
    let effects = tabs.command(Command::OpenLink(opener, url.into(), d));
    let opened: Vec<_> = effects
        .iter()
        .filter_map(|e| match e {
            Effect::Page(PageRequest::Open(k, u)) => Some((k.tab, u.clone())),
            _ => None,
        })
        .collect();
    assert_eq!(opened.len(), 1, "one page opens: {effects:?}");
    assert_eq!(opened[0].1, url);
    (opened[0].0, effects)
}
#[test]
fn background_links_follow_chrome_opener_order() {
    let (mut b, w, a) = setup();
    b.command(Command::NewTab(w));
    let next = selected(&b, w);
    b.command(Command::Select(w, a));
    let (c1, _) = open(&mut b, a, "https://a.test/1", Disposition::BackgroundTab);
    let (c2, _) = open(&mut b, a, "https://a.test/2", Disposition::BackgroundTab);
    let (c3, _) = open(&mut b, a, "https://a.test/3", Disposition::BackgroundTab);
    // Each background tab goes after the previous one, before the old neighbour.
    assert_eq!(order(&b, w), vec![a, c1, c2, c3, next]);
    assert_eq!(selected(&b, w), a);
    let t = &b.window(w).unwrap().tabs[1];
    assert_eq!(
        (t.state.clone(), t.url.as_str()),
        (PageState::Loading, "https://a.test/1")
    );
    // Moving between an opener and the tabs it opened keeps the relationship.
    b.command(Command::Select(w, c2));
    b.command(Command::Select(w, a));
    let (c4, _) = open(&mut b, a, "https://a.test/4", Disposition::BackgroundTab);
    assert_eq!(order(&b, w), vec![a, c1, c2, c3, c4, next]);
    // Switching to an unrelated tab starts a new task: the next link goes
    // right after its opener.
    b.command(Command::Select(w, c2));
    b.command(Command::Select(w, next));
    b.command(Command::Select(w, a));
    let (c5, _) = open(&mut b, a, "https://a.test/5", Disposition::BackgroundTab);
    assert_eq!(order(&b, w), vec![a, c5, c1, c2, c3, c4, next]);
    // So does typing an address in the opener.
    let (c6, _) = open(&mut b, a, "https://a.test/6", Disposition::BackgroundTab);
    assert_eq!(order(&b, w)[..3], [a, c5, c6]);
    b.command(Command::Navigate(a, "https://elsewhere.test/".into()));
    let (c7, _) = open(&mut b, a, "https://a.test/7", Disposition::BackgroundTab);
    assert_eq!(order(&b, w)[..3], [a, c7, c5]);
}
#[test]
fn foreground_links_select_and_closing_returns_to_the_opener() {
    let (mut b, w, a) = setup();
    b.command(Command::NewTab(w));
    let next = selected(&b, w);
    b.command(Command::Select(w, a));
    let (bg, _) = open(&mut b, a, "https://a.test/bg", Disposition::BackgroundTab);
    let (fg, _) = open(&mut b, a, "https://a.test/fg", Disposition::ForegroundTab);
    assert_eq!(order(&b, w), vec![a, fg, bg, next]);
    assert_eq!(selected(&b, w), fg);
    // Closing the foreground child moves to its sibling from the same opener.
    b.command(Command::CloseTab(w, fg));
    assert_eq!(selected(&b, w), bg);
    // The sibling was opened by `a` and is now selected without a user Select,
    // so closing it returns to `a`, not to the neighbour on the right.
    b.command(Command::CloseTab(w, bg));
    assert_eq!(selected(&b, w), a);
    // After a user selection the openers are forgotten: plain neighbour rule.
    let (fg2, _) = open(&mut b, a, "https://a.test/fg2", Disposition::ForegroundTab);
    b.command(Command::Select(w, next));
    b.command(Command::Select(w, fg2));
    b.command(Command::CloseTab(w, fg2));
    assert_eq!(selected(&b, w), next);
}
#[test]
fn links_join_the_opener_group_and_window_links_open_a_window() {
    let (mut b, w, a) = setup();
    b.command(Command::NewTab(w));
    let other = selected(&b, w);
    b.command(Command::SetGroup(w, vec![a], "Study".into(), "blue".into()));
    b.command(Command::Select(w, a));
    let g = b.window(w).unwrap().groups[0].id;
    let (child, _) = open(&mut b, a, "https://a.test/c", Disposition::BackgroundTab);
    let win = b.window(w).unwrap();
    assert_eq!(order(&b, w), vec![a, child, other]);
    assert_eq!(win.tabs[1].group, Some(g));
    assert_eq!(win.tabs[2].group, None);

    let before = b.windows().len();
    let (solo, _) = open(&mut b, a, "https://a.test/w", Disposition::Window);
    let windows = b.windows();
    assert_eq!(windows.len(), before + 1);
    let nw = windows
        .iter()
        .find(|x| x.tabs.iter().any(|t| t.id == solo))
        .unwrap();
    assert_eq!(
        (nw.tabs.len(), nw.selected, nw.tabs[0].group),
        (1, Some(solo), None)
    );
    assert_eq!(selected(&b, w), a);
    // A window link needs no live opener; tab links do.
    let (_, _) = open(&mut b, TabId(9999), "https://a.test/x", Disposition::Window);
    for d in [Disposition::BackgroundTab, Disposition::ForegroundTab] {
        let e = b.command(Command::OpenLink(TabId(9999), "https://a.test/y".into(), d));
        assert!(!e.iter().any(|e| matches!(e, Effect::Page(_))));
    }
}
#[test]
fn closed_and_moved_openers_are_forgotten() {
    let (mut b, w, a) = setup();
    let (c1, _) = open(&mut b, a, "https://a.test/1", Disposition::BackgroundTab);
    // Moving the opener away drops its links: a new child of c1 goes next to c1.
    b.command(Command::NewWindow);
    let w2 = b.windows().into_iter().find(|x| x.id != w).unwrap().id;
    b.command(Command::MoveTo(w, a, w2, 0));
    let (c2, _) = open(&mut b, c1, "https://a.test/2", Disposition::BackgroundTab);
    assert_eq!(order(&b, w), vec![c1, c2]);
    // Closing an opener forgets its children, so closing a child later uses
    // the neighbour rule.
    let (fg, _) = open(&mut b, c1, "https://a.test/3", Disposition::ForegroundTab);
    b.command(Command::CloseTab(w, c1));
    assert_eq!(order(&b, w), vec![fg, c2]);
    b.command(Command::CloseTab(w, fg));
    assert_eq!(selected(&b, w), c2);
}
#[test]
fn background_links_stay_out_of_a_child_moved_to_another_group() {
    let (mut b, w, a) = setup();
    b.command(Command::SetGroup(w, vec![a], "Study".into(), "blue".into()));
    let g = b.window(w).unwrap().groups[0].id;
    let (c1, _) = open(&mut b, a, "https://a.test/1", Disposition::BackgroundTab);
    b.command(Command::SetGroup(w, vec![c1], "Other".into(), "red".into()));
    let x = b.window(w).unwrap().tabs[1].group;
    assert!(x.is_some() && x != Some(g));
    // Chromium places it before the group discontinuity (crbug.com/40789226).
    let (c2, _) = open(&mut b, a, "https://a.test/2", Disposition::BackgroundTab);
    assert_eq!(order(&b, w), vec![a, c2, c1]);
    let groups: Vec<_> = b.window(w).unwrap().tabs.iter().map(|t| t.group).collect();
    assert_eq!(groups, vec![Some(g), Some(g), x]);
}
#[test]
fn closing_an_opener_hands_its_tabs_to_its_own_opener() {
    let (mut b, w, a) = setup();
    let (c1, _) = open(&mut b, a, "https://a.test/1", Disposition::ForegroundTab);
    let (g1, _) = open(&mut b, c1, "https://a.test/g1", Disposition::BackgroundTab);
    assert_eq!(order(&b, w), vec![a, c1, g1]);
    // Closing the selected tab prefers a tab it opened.
    b.command(Command::CloseTab(w, c1));
    assert_eq!(selected(&b, w), g1);
    // g1 now counts as opened by `a`: a new background link from `a` goes
    // after it, and closing g1 returns to `a`.
    b.command(Command::Select(w, a));
    let (c2, _) = open(&mut b, a, "https://a.test/2", Disposition::BackgroundTab);
    assert_eq!(order(&b, w), vec![a, g1, c2]);
    b.command(Command::Select(w, g1));
    b.command(Command::CloseTab(w, g1));
    assert_eq!(selected(&b, w), c2);
    b.command(Command::CloseTab(w, c2));
    assert_eq!(selected(&b, w), a);
}

#[test]
fn only_foreground_links_expand_a_collapsed_opener_group() {
    let (mut b, w, opener) = setup();
    b.command(Command::NewTab(w));
    let other = selected(&b, w);
    b.command(Command::SetGroup(
        w,
        vec![opener],
        "Study".into(),
        "blue".into(),
    ));
    let group = b.window(w).unwrap().groups[0].id;
    b.command(Command::CollapseGroup(w, group, true));

    open(
        &mut b,
        opener,
        "https://a.test/bg",
        Disposition::BackgroundTab,
    );
    assert_eq!(selected(&b, w), other);
    assert!(b.window(w).unwrap().groups[0].collapsed);

    let (child, _) = open(
        &mut b,
        opener,
        "https://a.test/fg",
        Disposition::ForegroundTab,
    );
    assert_eq!(selected(&b, w), child);
    assert!(!b.window(w).unwrap().groups[0].collapsed);
}
