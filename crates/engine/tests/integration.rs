use contracts::*;
use engine::{Backend, Engine};
use tabs::Tabs;

struct TestBackend(bool);
impl Backend for TestBackend {
    fn open(&mut self, _: &PageKey, _: &str) -> Result<(), String> {
        Ok(())
    }
    fn close(&mut self, _: &PageKey) -> Result<(), String> {
        Ok(())
    }
    fn capture(&self, _: &PageKey, _: Revision) -> Option<Vec<u8>> {
        self.0.then(|| b"captured".to_vec())
    }
}

#[test]
fn tabs_engine_save_and_reload() {
    let mut tabs = Tabs::default();
    let mut engine = Engine::new(TestBackend(true));
    let effects = tabs.command(Command::NewWindow);
    let request = effects
        .into_iter()
        .find_map(|e| match e {
            Effect::Page(PageRequest::Open(k, url)) => Some((k, url)),
            _ => None,
        })
        .unwrap();
    let (key, url) = request;
    engine.request(PageRequest::Open(key.clone(), url.clone()));
    tabs.event(engine.committed(&key, url.clone(), "test".into()).unwrap());
    let window = tabs.windows()[0].id;
    tabs.command(Command::NewTab(window));
    for event in engine.observe(&key, false, Activity::default(), Revision(1), None) {
        tabs.event(event);
    }
    let save = tabs.request_save(key.tab);
    assert!(matches!(
        &save[..],
        [Effect::Page(PageRequest::Save(_, Revision(1)))]
    ));
    assert!(engine.checkpoint(&key, Revision(0)).is_none());
    let checkpoint = engine.checkpoint(&key, Revision(1)).unwrap();
    assert_eq!(checkpoint.revision, Revision(1));
    assert!(engine.confirm_saved(&key, Revision(1)));
    let release = tabs.saved(SaveResult::Saved(key.clone(), Revision(1)));
    assert!(matches!(
        &release[..],
        [Effect::Page(PageRequest::Release(..))]
    ));
    for event in engine.observe(
        &key,
        false,
        Activity {
            playing: true,
            ..Activity::default()
        },
        Revision(1),
        None,
    ) {
        tabs.event(event);
    }
    assert!(engine
        .request(PageRequest::Release(key.clone(), Revision(1)))
        .is_none());
    for event in engine.observe(&key, false, Activity::default(), Revision(2), None) {
        tabs.event(event);
    }
    assert!(!engine.confirm_saved(&key, Revision(1)));
    assert!(engine
        .request(PageRequest::Release(key.clone(), Revision(1)))
        .is_none());
    assert!(engine.confirm_saved(&key, Revision(2)));
    tabs.request_save(key.tab);
    tabs.saved(SaveResult::Saved(key.clone(), Revision(2)));
    let released = engine
        .request(PageRequest::Release(key.clone(), Revision(2)))
        .unwrap();
    tabs.event(released);
    let effects = tabs.command(Command::Select(window, key.tab));
    assert!(effects
        .iter()
        .any(|e| matches!(e, Effect::Page(PageRequest::Open(..)))));
    assert!(engine.failed(&key, "late".into()).is_none());
}

#[test]
fn unknown_drafts_cannot_be_released() {
    let mut engine = Engine::new(TestBackend(false));
    let key = PageKey {
        tab: TabId(1),
        load: LoadId(2),
    };
    engine.request(PageRequest::Open(key.clone(), "https://example.org".into()));
    engine.observe(&key, false, Activity::default(), Revision(1), None);
    assert!(engine.checkpoint(&key, Revision(1)).is_none());
    assert!(!engine.confirm_saved(&key, Revision(1)));
    assert!(engine
        .request(PageRequest::Release(key, Revision(1)))
        .is_none());
}
