use contracts::{Activity, EngineEvent, LoadId, PageKey, PageRequest, Revision, TabId};
use engine::{Backend, Engine, PdfPosition};

#[derive(Default)]
struct Fake {
    fail_close: bool,
}
impl Backend for Fake {
    fn open(&mut self, _: &PageKey, url: &str) -> Result<(), String> {
        if url == "/missing.pdf" {
            Err("missing PDF".into())
        } else {
            Ok(())
        }
    }
    fn capture(&self, _: &PageKey, _: Revision) -> Option<Vec<u8>> {
        Some(vec![])
    }
    fn close(&mut self, _: &PageKey) -> Result<(), String> {
        if self.fail_close {
            Err("still attached".into())
        } else {
            Ok(())
        }
    }
}
fn key(load: u64) -> PageKey {
    PageKey {
        tab: TabId(1),
        load: LoadId(load),
    }
}

#[test]
fn release_requires_current_idle_background_revision() {
    let mut e = Engine::new(Fake::default());
    e.request(PageRequest::Open(key(1), "/study.pdf".into()));
    let release = PageRequest::Release(key(1), Revision(2));
    assert_eq!(e.request(release.clone()), None);
    e.observe(
        &key(1),
        false,
        Activity::default(),
        Revision(2),
        Some(PdfPosition {
            page: 4,
            scale_milli: 1250,
        }),
    );
    assert_eq!(
        e.checkpoint(&key(1), Revision(2))
            .unwrap()
            .pdf
            .unwrap()
            .page,
        4
    );
    e.observe(
        &key(1),
        false,
        Activity {
            playing: true,
            ..Activity::default()
        },
        Revision(2),
        None,
    );
    assert_eq!(e.request(release.clone()), None);
    e.observe(&key(1), false, Activity::default(), Revision(3), None);
    assert_eq!(e.request(release), None);
    assert!(e.confirm_saved(&key(1), Revision(3)));
    assert_eq!(
        e.request(PageRequest::Release(key(1), Revision(3))),
        Some(EngineEvent::Released(key(1)))
    );
    e.request(PageRequest::Open(key(2), "https://example.org".into()));
    assert_eq!(e.failed(&key(1), "crash".into()), None);
    assert_eq!(e.committed(&key(1), "old".into(), "old".into()), None);
    assert_eq!(e.request(PageRequest::Close(key(1))), None);
    assert!(e.failed(&key(2), "crash".into()).is_some());
}

#[test]
fn missing_pdf_and_failed_close() {
    let mut e = Engine::new(Fake { fail_close: true });
    assert!(matches!(
        e.request(PageRequest::Open(key(1), "/missing.pdf".into())),
        Some(EngineEvent::Failed(..))
    ));
    e.request(PageRequest::Open(key(2), "https://example.org".into()));
    assert_eq!(e.request(PageRequest::Close(key(2))), None);
    assert!(e.checkpoint(&key(2), Revision(0)).is_some());
}

#[derive(Default)]
struct InPlace {
    log: std::rc::Rc<std::cell::RefCell<Vec<String>>>,
}
impl Backend for InPlace {
    fn open(&mut self, key: &PageKey, _: &str) -> Result<(), String> {
        self.log.borrow_mut().push(format!("open {}", key.load.0));
        Ok(())
    }
    fn close(&mut self, key: &PageKey) -> Result<(), String> {
        self.log.borrow_mut().push(format!("close {}", key.load.0));
        Ok(())
    }
    fn capture(&self, _: &PageKey, _: Revision) -> Option<Vec<u8>> {
        Some(vec![])
    }
    fn navigate(&mut self, from: &PageKey, to: &PageKey, _: &str) -> Result<(), String> {
        self.log
            .borrow_mut()
            .push(format!("navigate {} {}", from.load.0, to.load.0));
        Ok(())
    }
}

#[test]
fn typed_navigation_rekeys_the_live_page_and_clears_its_save() {
    let mut e = Engine::new(InPlace::default());
    e.request(PageRequest::Open(key(1), "https://example.org/a".into()));
    e.observe(&key(1), false, Activity::default(), Revision(0), None);
    assert!(e.confirm_saved(&key(1), Revision(0)));
    assert_eq!(
        e.request(PageRequest::Navigate(
            key(1),
            key(2),
            "https://example.org/b".into()
        )),
        None
    );
    // The old handle is retired, and the durable save no longer authorizes release.
    assert_eq!(e.checkpoint(&key(1), Revision(0)), None);
    assert_eq!(e.request(PageRequest::Release(key(1), Revision(0))), None);
    e.observe(&key(2), false, Activity::default(), Revision(0), None);
    assert_eq!(e.request(PageRequest::Release(key(2), Revision(0))), None);
    assert_eq!(
        e.checkpoint(&key(2), Revision(0)).unwrap().url,
        "https://example.org/b"
    );
    assert_eq!(e.committed(&key(1), "x".into(), "x".into()), None);
    assert!(e.committed(&key(2), "y".into(), "y".into()).is_some());
    // A stale source key must not move the page.
    assert_eq!(
        e.request(PageRequest::Navigate(key(1), key(3), "z".into())),
        Some(EngineEvent::Failed(key(3), "stale page handle".into()))
    );
    assert!(e.confirm_saved(&key(2), Revision(0)));
    assert_eq!(
        e.request(PageRequest::Release(key(2), Revision(0))),
        Some(EngineEvent::Released(key(2)))
    );
    // With no live page, a navigation opens one.
    assert_eq!(
        e.request(PageRequest::Navigate(key(2), key(4), "w".into())),
        None
    );
    assert!(e.checkpoint(&key(4), Revision(0)).is_some());
}

#[test]
fn default_backend_navigation_replaces_the_page() {
    let mut e = Engine::new(Fake::default());
    e.request(PageRequest::Open(key(1), "https://example.org".into()));
    assert_eq!(
        e.request(PageRequest::Navigate(key(1), key(2), "/missing.pdf".into())),
        Some(EngineEvent::Failed(key(2), "missing PDF".into()))
    );
    assert_eq!(e.checkpoint(&key(2), Revision(0)), None);
    assert_eq!(
        e.request(PageRequest::Open(key(3), "https://example.org".into())),
        None
    );
}

#[test]
fn in_place_backend_receives_one_navigation() {
    let backend = InPlace::default();
    let log = backend.log.clone();
    let mut e = Engine::new(backend);
    e.request(PageRequest::Open(key(1), "a".into()));
    e.request(PageRequest::Navigate(key(1), key(2), "b".into()));
    e.request(PageRequest::Close(key(2)));
    assert_eq!(*log.borrow(), ["open 1", "navigate 1 2", "close 2"]);
}
