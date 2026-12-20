use contracts::{LoadId, PageKey, TabId};
use identity::*;
fn page(load: u64) -> PageKey {
    PageKey {
        tab: TabId(1),
        load: LoadId(load),
    }
}
fn ctx<'a>(page: &'a PageKey, top: &'a str, frame: &'a str) -> LoginContext<'a> {
    LoginContext {
        page,
        top_origin: top,
        frame_origin: frame,
    }
}
const SITE: &str = "https://example.com";
fn credential() -> Credential {
    Credential::new("synthetic-user".into(), "synthetic-password".into())
}
#[test]
fn consent_navigation_and_restart() {
    let p = page(1);
    let mut id = Identity::new(MockStore::default());
    let prompt = id.prompt(ctx(&p, SITE, SITE)).unwrap();
    assert_eq!(
        id.save(&prompt, ctx(&p, SITE, SITE), false, &credential()),
        Err(Error::Cancelled)
    );
    id.save(&prompt, ctx(&p, SITE, SITE), true, &credential())
        .unwrap();
    id.save(&prompt, ctx(&p, SITE, SITE), true, &credential())
        .unwrap();
    assert!(matches!(
        id.fill(&prompt, ctx(&page(2), SITE, SITE), true),
        Err(Error::Stale)
    ));
    assert!(matches!(
        id.fill(&prompt, ctx(&p, SITE, SITE), false),
        Err(Error::Cancelled)
    ));
    assert_eq!(id.offer(ctx(&page(3), SITE, SITE)), FillOffer::AskUser);
    let next = id.prompt(ctx(&page(3), SITE, SITE)).unwrap();
    assert_eq!(
        id.fill(&next, ctx(&page(3), SITE, SITE), true)
            .unwrap()
            .expose_to_engine()
            .0,
        "synthetic-user"
    );
}
#[test]
fn rejects_frames_lookalikes_and_ambiguous_origins() {
    let p = page(1);
    let mut id = Identity::new(MockStore::default());
    let prompt = id.prompt(ctx(&p, SITE, SITE)).unwrap();
    id.save(&prompt, ctx(&p, SITE, SITE), true, &credential())
        .unwrap();
    for other in [
        "https://example.com.evil.test",
        "https://examp1e.com",
        "http://example.com",
        "https://example.com@evil.test",
        "https://example.com:443",
        "https://example.com/",
        "https://еxample.com",
    ] {
        assert_ne!(id.offer(ctx(&p, SITE, other)), FillOffer::AskUser);
        assert!(id.fill(&prompt, ctx(&p, other, other), true).is_err());
    }
}
#[test]
fn locked_store() {
    let p = page(1);
    let mut id = Identity::new(MockStore::default());
    let prompt = id.prompt(ctx(&p, SITE, SITE)).unwrap();
    id.store_mut().locked = true;
    assert_eq!(id.offer(ctx(&p, SITE, SITE)), FillOffer::Locked);
    assert_eq!(
        id.save(&prompt, ctx(&p, SITE, SITE), true, &credential()),
        Err(Error::Locked)
    );
    assert!(matches!(
        id.fill(&prompt, ctx(&p, SITE, SITE), true),
        Err(Error::Locked)
    ));
}
