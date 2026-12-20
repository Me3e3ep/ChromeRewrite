//! Exercise the shared save boundary with no native services or live page data.
use contracts::{services::CheckpointStore, *};
use tabs::Tabs;

#[derive(Default)]
struct Store(Option<(PageKey, Revision, String)>);

impl CheckpointStore for Store {
    type Checkpoint = String;
    type Error = ();

    fn save(&mut self, key: &PageKey, revision: Revision, data: String) -> SaveResult {
        self.0 = Some((key.clone(), revision, data));
        SaveResult::Saved(key.clone(), revision)
    }

    fn restore(&self, key: &PageKey, revision: Revision) -> Result<Option<String>, ()> {
        Ok(self
            .0
            .as_ref()
            .filter(|(k, r, _)| k == key && *r == revision)
            .map(|(_, _, data)| data.clone()))
    }
}

#[test]
fn checkpoint_survives_unload_and_resume_with_a_fresh_load_id() {
    let mut tabs = Tabs::default();
    tabs.command(Command::NewWindow);
    let window = tabs.windows().remove(0);
    let tab = &window.tabs[0];
    let key = PageKey {
        tab: tab.id,
        load: tab.load,
    };
    tabs.event(EngineEvent::Committed(
        key.clone(),
        "https://example.org".into(),
        "Editor".into(),
    ));
    tabs.event(EngineEvent::Edited(key.clone(), Revision(3)));
    tabs.command(Command::NewTab(window.id));

    let effects = tabs.request_save(tab.id);
    let [Effect::Page(PageRequest::Save(page, revision))] = effects.as_slice() else {
        panic!("expected one save request")
    };
    assert_eq!((page, revision), (&key, &Revision(3)));
    let mut store = Store::default();
    let saved = store.save(page, *revision, "draft".into());
    assert_eq!(
        tabs.saved(saved),
        vec![Effect::Page(PageRequest::Release(key.clone(), *revision))]
    );
    tabs.event(EngineEvent::Released(key.clone()));
    assert_eq!(
        tabs.window(window.id).unwrap().tabs[0].state,
        PageState::Unloaded
    );
    tabs.command(Command::Select(window.id, tab.id));
    let resumed = &tabs.window(window.id).unwrap().tabs[0];
    assert_ne!(resumed.load, key.load);
    let next = PageKey {
        tab: tab.id,
        load: resumed.load,
    };
    assert_eq!(store.restore(&key, Revision(2)).unwrap(), None);
    assert_eq!(
        store.restore(&key, *revision).unwrap().as_deref(),
        Some("draft")
    );

    // The restored editor has a new load. Its first save must start at zero
    // even when the previous load ended with unsaved edits.
    tabs.event(EngineEvent::Committed(
        next.clone(),
        "https://example.org".into(),
        "Editor".into(),
    ));
    tabs.command(Command::NewTab(window.id));
    assert_eq!(
        tabs.request_save(tab.id),
        vec![Effect::Page(PageRequest::Save(next.clone(), Revision(0)))]
    );
    let saved = store.save(&next, Revision(0), "restored draft".into());
    assert_eq!(
        tabs.saved(saved),
        vec![Effect::Page(PageRequest::Release(
            next.clone(),
            Revision(0)
        ))]
    );
    tabs.event(EngineEvent::Released(next));
    assert_eq!(
        tabs.window(window.id).unwrap().tabs[0].state,
        PageState::Unloaded
    );
}
