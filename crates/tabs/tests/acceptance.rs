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
