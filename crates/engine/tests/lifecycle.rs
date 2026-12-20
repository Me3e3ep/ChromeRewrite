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
