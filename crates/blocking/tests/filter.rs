use blocking::{
    synthetic_rules, Decision, RequestContext, RequestFilter, ResourceKind, RuleError, RuleStore,
};

#[test]
fn synthetic_requests() {
    let rules = synthetic_rules();
    for row in include_str!("../fixtures/requests.tsv").lines() {
        let fields: Vec<_> = row.split('\t').collect();
        let kind = match fields[2] {
            "media" => ResourceKind::Media,
            "image" => ResourceKind::Image,
            "script" => ResourceKind::Script,
            "document" => ResourceKind::Document,
            _ => panic!("invalid fixture"),
        };
        let expected = if fields[3] == "block" {
            Decision::Block
        } else {
            Decision::Allow
        };
        assert_eq!(
            rules.decide(RequestContext {
                top_origin: fields[0],
                url: fields[1],
                kind
            }),
            expected,
            "{row}"
        );
    }
}

#[test]
fn exceptions_are_exact_and_exported() {
    let mut rules = synthetic_rules();
    rules.set_exception("Study.Example", true).unwrap();
    let decide = |top| {
        rules.decide(RequestContext {
            top_origin: top,
            url: "https://ads.example:443/a",
            kind: ResourceKind::Script,
        })
    };
    assert_eq!(decide("https://study.example:123"), Decision::Allow);
    assert_eq!(decide("https://other.study.example"), Decision::Block);
    let json = rules.webkit_json();
    assert!(json.contains("\"unless-top-url\":[\"^https?://study[.]example(:[0-9]+)?/\"]"));
    rules.set_exception("study.example", false).unwrap();
    assert!(!rules.webkit_json().contains("unless-top-url"));
}

#[test]
fn reject_invalid_rules_and_avoid_authority_spoofing() {
    assert_eq!(
        blocking::RuleSet::new("v", &["evil.example/.*"]).unwrap_err(),
        RuleError::InvalidHost
    );
    assert_eq!(
        blocking::RuleSet::new("", &["a.example"]).unwrap_err(),
        RuleError::EmptyVersion
    );
    assert_eq!(
        blocking::RuleSet::new("v", &[]).unwrap_err(),
        RuleError::EmptyRules
    );
    let rules = synthetic_rules();
    for url in [
        "https://ads.example@safe.example/a",
        "https://ads.example.evil.example/a",
        "file:///ads.example/a",
        "https://ads.example.invalid/a",
    ] {
        assert_eq!(
            rules.decide(RequestContext {
                top_origin: "https://study.example",
                url,
                kind: ResourceKind::Script
            }),
            Decision::Allow
        );
    }
}

#[test]
fn failed_install_keeps_last_known_good() {
    let mut store = RuleStore::new(synthetic_rules());
    let candidate = blocking::RuleSet::new("v2", &["new.example"]).unwrap();
    assert_eq!(
        store.install(candidate.clone(), |_| Err("compile failed")),
        Err("compile failed")
    );
    assert_eq!(store.active().version(), "synthetic-v1");
    store
        .install(candidate, |json| {
            assert!(json.contains("new[.]example"));
            Ok::<_, ()>(())
        })
        .unwrap();
    assert_eq!(store.active().version(), "v2");
    assert!(store.active().heap_payload_bytes() > 0);
}
