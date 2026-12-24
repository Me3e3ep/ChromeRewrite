use contracts::{services::CheckpointStore, *};
use rand::{rngs::OsRng, RngCore};
use recovery::*;
use std::{fs, path::PathBuf};
use zeroize::Zeroizing;

struct Keys(Option<u8>);
impl KeyProvider for Keys {
    fn key(&self) -> Result<Zeroizing<[u8; 32]>, Error> {
        self.0
            .map(|k| Zeroizing::new([k; 32]))
            .ok_or(Error::KeyUnavailable)
    }
}
struct Temp(PathBuf);
impl Temp {
    fn new() -> Self {
        let mut id = [0u8; 16];
        OsRng.fill_bytes(&mut id);
        let path =
            std::env::temp_dir().join(format!("recovery-test-{:032x}", u128::from_be_bytes(id)));
        fs::create_dir(&path).unwrap();
        Self(path)
    }
    fn file(&self) -> PathBuf {
        self.0.join("session")
    }
}
impl Drop for Temp {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}
fn page() -> PageKey {
    PageKey {
        tab: TabId(1),
        load: LoadId(2),
    }
}
fn identity() -> DraftIdentity {
    DraftIdentity {
        origin: "https://example.test".into(),
        account: "account-a".into(),
        conversation: "conversation-a".into(),
        field: "composer".into(),
    }
}
fn draft(text: &str) -> Draft {
    Draft {
        identity: identity(),
        kind: FieldKind::SupportedDraft,
        text: text.into(),
    }
}

#[test]
fn restart_identity_revision_and_newer_text() {
    let tmp = Temp::new();
    let mut store = RecoveryStore::new(tmp.file(), Keys(Some(7)));
    assert_eq!(
        store.save(&page(), Revision(3), draft("synthetic draft")),
        SaveResult::Saved(page(), Revision(3))
    );
    let bytes = fs::read(tmp.file()).unwrap();
    assert!(!bytes.windows(15).any(|s| s == b"synthetic draft"));
    drop(store);
    let mut store = RecoveryStore::new(tmp.file(), Keys(Some(7)));
    assert_eq!(
        store
            .offer_draft(&page(), Revision(3), &identity(), "")
            .unwrap()
            .as_deref(),
        Some("synthetic draft")
    );
    let mut other = identity();
    other.account = "account-b".into();
    assert_eq!(
        store.offer_draft(&page(), Revision(3), &other, "").unwrap(),
        None
    );
    other = identity();
    other.conversation = "conversation-b".into();
    assert_eq!(
        store.offer_draft(&page(), Revision(3), &other, "").unwrap(),
        None
    );
    assert_eq!(
        store
            .offer_draft(&page(), Revision(3), &identity(), "new text")
            .unwrap(),
        None
    );
    assert_eq!(
        store
            .offer_draft(&page(), Revision(4), &identity(), "")
            .unwrap(),
        None
    );
    assert_eq!(
        store.save_draft(&page(), Revision(2), draft("old")),
        Err(Error::Stale)
    );
    store.discard(&page()).unwrap();
    assert_eq!(
        store
            .offer_draft(&page(), Revision(3), &identity(), "")
            .unwrap(),
        None
    );
}

#[test]
fn unsupported_missing_key_and_corruption_fail_closed() {
    let tmp = Temp::new();
    let mut store = RecoveryStore::new(tmp.file(), Keys(Some(7)));
    for kind in [
        FieldKind::Password,
        FieldKind::Payment,
        FieldKind::AuthenticationCode,
        FieldKind::Unsupported,
    ] {
        let mut d = draft("synthetic");
        d.kind = kind;
        assert_eq!(
            store.save(&page(), Revision(1), d),
            SaveResult::Failed(page())
        );
    }
    store
        .save_draft(&page(), Revision(1), draft("synthetic"))
        .unwrap();
    let mut locked = RecoveryStore::new(tmp.file(), Keys(None));
    assert_eq!(
        locked.save(&page(), Revision(2), draft("new")),
        SaveResult::Failed(page())
    );
    assert!(matches!(
        locked.restore_windows(),
        Err(Error::KeyUnavailable)
    ));
    let mut bytes = fs::read(tmp.file()).unwrap();
    bytes[20] ^= 1;
    fs::write(tmp.file(), bytes).unwrap();
    assert!(matches!(
        store.restore_windows(),
        Err(Error::Authentication)
    ));
    assert_eq!(
        store.save(&page(), Revision(2), draft("new")),
        SaveResult::Failed(page())
    );
}

#[test]
fn interrupted_write_and_window_navigation_roundtrip() {
    let tmp = Temp::new();
    let mut store = RecoveryStore::new(tmp.file(), Keys(Some(7)));
    let windows = vec![WindowSnapshot {
        id: WindowId(1),
        selected: Some(TabId(1)),
        groups: vec![],
        tabs: vec![TabSnapshot {
            id: TabId(1),
            load: LoadId(2),
            url: "https://example.test".into(),
            title: "Example".into(),
            group: None,
            pinned: false,
            state: PageState::Ready,
            revision: Revision(3),
        }],
    }];
    store.save_windows(&windows).unwrap();
    store
        .save_navigation(
            &page(),
            Revision(3),
            NavigationState {
                back: vec!["https://example.test/a".into()],
                current: "https://example.test/b".into(),
                forward: vec![],
                scroll_x: 0.0,
                scroll_y: 200.0,
                zoom: 1.5,
                pdf_page: Some(2),
                interaction: None,
            },
        )
        .unwrap();
    // An abandoned temporary file models interruption before rename.
    fs::write(tmp.0.join(".recovery-interrupted.tmp"), b"partial").unwrap();
    drop(store);
    let store = RecoveryStore::new(tmp.file(), Keys(Some(7)));
    assert_eq!(store.restore_windows().unwrap(), windows);
    assert_eq!(
        store
            .restore_navigation(&page(), Revision(3))
            .unwrap()
            .unwrap()
            .pdf_page,
        Some(2)
    );
    assert!(store
        .restore_navigation(&page(), Revision(4))
        .unwrap()
        .is_none());
}

#[test]
fn pdf_navigation_changes_without_draft_edits() {
    let tmp = Temp::new();
    let mut store = RecoveryStore::new(tmp.file(), Keys(Some(7)));
    let navigation = |page| NavigationState {
        back: vec![],
        current: "file:///synthetic.pdf".into(),
        forward: vec![],
        scroll_x: 0.0,
        scroll_y: 0.0,
        zoom: 1.0,
        pdf_page: Some(page),
        interaction: None,
    };
    store
        .save_navigation(&page(), Revision(0), navigation(1))
        .unwrap();
    store
        .save_navigation(&page(), Revision(0), navigation(2))
        .unwrap();
    drop(store);
    let store = RecoveryStore::new(tmp.file(), Keys(Some(7)));
    assert_eq!(
        store
            .restore_navigation(&page(), Revision(0))
            .unwrap()
            .unwrap()
            .pdf_page,
        Some(2)
    );
}

#[test]
fn navigation_rejects_older_revision() {
    let tmp = Temp::new();
    let mut store = RecoveryStore::new(tmp.file(), Keys(Some(7)));
    let nav = || NavigationState {
        back: vec![],
        current: "file:///synthetic.pdf".into(),
        forward: vec![],
        scroll_x: 0.0,
        scroll_y: 0.0,
        zoom: 1.0,
        pdf_page: Some(2),
        interaction: None,
    };
    store.save_navigation(&page(), Revision(2), nav()).unwrap();
    assert_eq!(
        store.save_navigation(&page(), Revision(1), nav()),
        Err(Error::Stale)
    );
}

#[test]
fn discarded_draft_cannot_be_resurrected_after_restart() {
    let tmp = Temp::new();
    let mut store = RecoveryStore::new(tmp.file(), Keys(Some(7)));
    store
        .save_draft(&page(), Revision(2), draft("synthetic"))
        .unwrap();
    store.discard(&page()).unwrap();
    assert_eq!(
        store.save_draft(&page(), Revision(2), draft("synthetic")),
        Err(Error::Stale)
    );
    drop(store);
    let mut store = RecoveryStore::new(tmp.file(), Keys(Some(7)));
    assert_eq!(
        store
            .offer_draft(&page(), Revision(2), &identity(), "")
            .unwrap(),
        None
    );
    assert_eq!(
        store.save_draft(&page(), Revision(1), draft("older")),
        Err(Error::Stale)
    );
    assert_eq!(
        store.save_draft(&page(), Revision(2), draft("delayed")),
        Err(Error::Stale)
    );
    store
        .save_draft(&page(), Revision(3), draft("new edit"))
        .unwrap();
    assert_eq!(
        store
            .offer_draft(&page(), Revision(3), &identity(), "")
            .unwrap()
            .as_deref(),
        Some("new edit")
    );
}

#[test]
fn sequenced_navigation_rejects_delayed_callbacks_at_same_edit_revision() {
    let tmp = Temp::new();
    let mut store = RecoveryStore::new(tmp.file(), Keys(Some(7)));
    let nav = |page| NavigationState {
        back: vec![],
        current: "file:///synthetic.pdf".into(),
        forward: vec![],
        scroll_x: 0.0,
        scroll_y: 0.0,
        zoom: 1.0,
        pdf_page: Some(page),
        interaction: None,
    };
    store
        .save_navigation_sequenced(&page(), Revision(0), 2, nav(2))
        .unwrap();
    assert_eq!(
        store.save_navigation_sequenced(&page(), Revision(0), 1, nav(1)),
        Err(Error::Stale)
    );
    assert_eq!(
        store.save_navigation(&page(), Revision(0), nav(1)),
        Err(Error::Stale)
    );
    assert_eq!(
        store
            .restore_navigation(&page(), Revision(0))
            .unwrap()
            .unwrap()
            .pdf_page,
        Some(2)
    );
}

#[test]
fn session_history_round_trips_encrypted_and_rejects_oversized_lists() {
    let tmp = Temp::new();
    let mut store = RecoveryStore::new(tmp.file(), Keys(Some(7)));
    let blob: Vec<u8> = (0..=255).cycle().take(4096).collect();
    let state = NavigationState {
        back: vec![
            "https://example.test/a".into(),
            "https://example.test/b".into(),
        ],
        current: "https://example.test/c".into(),
        forward: vec!["https://example.test/d".into()],
        scroll_x: 0.0,
        scroll_y: 120.0,
        zoom: 1.0,
        pdf_page: None,
        interaction: Some(blob.clone()),
    };
    store
        .save_navigation(&page(), Revision(0), state.clone())
        .unwrap();
    let raw = fs::read(tmp.file()).unwrap();
    assert!(!raw.windows(16).any(|w| w == &blob[..16]));
    drop(store);
    let mut store = RecoveryStore::new(tmp.file(), Keys(Some(7)));
    let restored = store
        .restore_navigation(&page(), Revision(0))
        .unwrap()
        .unwrap();
    assert_eq!(restored.interaction.as_deref(), Some(&blob[..]));
    assert!(restored == state);

    let mut long = state.clone();
    long.back = (0..MAX_HISTORY_ENTRIES)
        .map(|i| format!("https://example.test/{i}"))
        .collect();
    assert_eq!(
        store.save_navigation(&page(), Revision(1), long),
        Err(Error::Invalid)
    );
    for interaction in [Some(vec![]), Some(vec![0; MAX_INTERACTION_BYTES + 1])] {
        let bad = NavigationState {
            interaction,
            ..state.clone()
        };
        assert!(!bad.valid());
    }
    let control = NavigationState {
        back: vec!["https://example.test/\nx".into()],
        ..state.clone()
    };
    assert!(!control.valid());
}

#[test]
fn navigation_records_without_session_history_still_load() {
    let old = r#"{"back":[],"current":"https://example.test/","forward":[],"scroll_x":0.0,"scroll_y":4.0,"zoom":1.0,"pdf_page":null}"#;
    let state: NavigationState = serde_json::from_str(old).unwrap();
    assert!(state.valid() && state.interaction.is_none());
    let text = serde_json::to_string(&state).unwrap();
    assert!(!text.contains("interaction"));
    let with = NavigationState {
        interaction: Some(vec![0, 15, 255]),
        ..state
    };
    let text = serde_json::to_string(&with).unwrap();
    assert!(text.contains(r#""interaction":"000fff""#));
    let back: NavigationState = serde_json::from_str(&text).unwrap();
    assert!(back == with);
    assert!(serde_json::from_str::<NavigationState>(&text.replace("000fff", "0g")).is_err());
}
#[test]
fn clearing_navigation_preserves_other_recovery_data() {
    let tmp = Temp::new();
    let mut store = RecoveryStore::new(tmp.file(), Keys(Some(7)));
    let windows = vec![WindowSnapshot {
        id: WindowId(1),
        selected: Some(TabId(1)),
        groups: vec![],
        tabs: vec![TabSnapshot {
            id: TabId(1),
            load: LoadId(2),
            url: "https://example.test".into(),
            title: "Example".into(),
            group: None,
            pinned: false,
            state: PageState::Ready,
            revision: Revision(3),
        }],
    }];
    store.save_windows(&windows).unwrap();
    store.save(&page(), Revision(3), draft("synthetic draft"));
    let pos = ReadingPosition {
        size: 123,
        zoom: 1.,
        ..Default::default()
    };
    store
        .save_reading("file:///tmp/synthetic.pdf", pos)
        .unwrap();
    store
        .save_navigation(
            &page(),
            Revision(3),
            NavigationState {
                back: vec!["https://example.test/old".into()],
                current: "https://example.test".into(),
                forward: vec!["https://example.test/next".into()],
                interaction: Some(vec![1, 2, 3]),
                scroll_x: 0.,
                scroll_y: 0.,
                zoom: 1.,
                pdf_page: None,
            },
        )
        .unwrap();
    store.clear_navigation().unwrap();
    drop(store);
    let store = RecoveryStore::new(tmp.file(), Keys(Some(7)));
    assert!(store
        .restore_navigation(&page(), Revision(3))
        .unwrap()
        .is_none());
    assert_eq!(store.restore_windows().unwrap(), windows);
    assert_eq!(
        store.reading("file:///tmp/synthetic.pdf").unwrap(),
        Some(pos)
    );
    assert_eq!(
        store
            .offer_draft(&page(), Revision(3), &identity(), "")
            .unwrap()
            .as_deref(),
        Some("synthetic draft")
    );
}

fn reading(n: u64) -> ReadingPosition {
    ReadingPosition {
        page: n % 60,
        x: 1.5,
        y: 700.25,
        zoom: 1.25,
        device: 1,
        inode: n + 1,
        size: 4096,
        modified: 1_700_000_000,
        nanos: 5,
    }
}
fn reading_url(n: u64) -> String {
    format!("file:///synthetic/reading-{n:04}.pdf")
}

#[test]
fn batched_reading_writes_once_and_skips_unchanged() {
    let tmp = Temp::new();
    let mut store = RecoveryStore::new(tmp.file(), Keys(Some(7)));
    store.update_composer(draft("kept draft")).unwrap();
    let batch: Vec<_> = (0..3).map(|n| (reading_url(n), reading(n))).collect();
    store.save_readings(&batch, |_| true).unwrap();
    let written = fs::read(tmp.file()).unwrap();
    // A fresh nonce on every write means identical bytes prove no rewrite.
    store.save_readings(&batch, |_| true).unwrap();
    store.save_reading(&reading_url(1), reading(1)).unwrap();
    store.save_readings(&[], |_| true).unwrap();
    assert_eq!(fs::read(tmp.file()).unwrap(), written);
    // One invalid entry rejects the batch without writing any of it.
    let mut bad = batch.clone();
    bad[0].1 = reading(40);
    bad.push(("https://example.test/a.pdf".into(), reading(9)));
    assert_eq!(store.save_readings(&bad, |_| true), Err(Error::Invalid));
    assert_eq!(fs::read(tmp.file()).unwrap(), written);
    // A simulated crash: no shutdown path runs, a temporary file is left
    // behind, and a new process reads what the last write committed.
    fs::write(tmp.0.join(".recovery-crash.tmp"), b"partial").unwrap();
    drop(store);
    let store = RecoveryStore::new(tmp.file(), Keys(Some(7)));
    for (url, position) in &batch {
        assert_eq!(store.reading(url).unwrap(), Some(*position));
    }
    assert_eq!(
        store.review_composer(&identity()).unwrap().as_deref(),
        Some("kept draft")
    );
}

#[test]
fn reading_entries_are_capped_least_recently_saved_first() {
    let tmp = Temp::new();
    let mut store = RecoveryStore::new(tmp.file(), Keys(Some(7)));
    let total = MAX_READING_ENTRIES as u64 + 5;
    let batch: Vec<_> = (0..total).map(|n| (reading_url(n), reading(n))).collect();
    // Save in two batches so entries 0..100 are the least recently saved.
    store.save_readings(&batch[..100], |_| true).unwrap();
    // Re-saving entry 0 with a new position makes it the most recent of the first batch.
    store
        .save_reading(&reading_url(0), reading(total + 1))
        .unwrap();
    store.save_readings(&batch[100..], |_| true).unwrap();
    for n in 1..6 {
        assert_eq!(store.reading(&reading_url(n)).unwrap(), None, "{n}");
    }
    for n in [0, 6, 99, 100, total - 1] {
        assert!(store.reading(&reading_url(n)).unwrap().is_some(), "{n}");
    }
}

#[test]
fn compaction_drops_missing_files_but_keeps_the_batch() {
    let tmp = Temp::new();
    let mut store = RecoveryStore::new(tmp.file(), Keys(Some(7)));
    let batch: Vec<_> = (0..4).map(|n| (reading_url(n), reading(n))).collect();
    store.save_readings(&batch, |_| true).unwrap();
    let mut asked = vec![];
    store
        .save_readings(&batch[3..], |url| {
            asked.push(url.to_owned());
            url != reading_url(1) && url != reading_url(3)
        })
        .unwrap();
    let mut urls = store.reading_urls().unwrap();
    urls.sort();
    assert_eq!(urls, vec![reading_url(0), reading_url(2), reading_url(3)]);
    // Entries in the batch are never offered for removal.
    assert_eq!(asked, vec![reading_url(0), reading_url(1), reading_url(2)]);
    assert_eq!(store.reading(&reading_url(1)).unwrap(), None);
    for n in [0, 2, 3] {
        assert_eq!(store.reading(&reading_url(n)).unwrap(), Some(reading(n)));
    }
}

#[test]
fn files_written_before_the_cap_still_load_and_evict_first() {
    use aes_gcm::{
        aead::{Aead, KeyInit, Payload},
        Aes256Gcm, Nonce,
    };
    let tmp = Temp::new();
    // The format before reading_seq existed: one map of positions.
    let legacy: std::collections::BTreeMap<_, _> = (0..MAX_READING_ENTRIES as u64)
        .map(|n| (reading_url(n), reading(n)))
        .collect();
    let plain = serde_json::to_vec(&serde_json::json!({
        "windows": [], "pages": {}, "reading": legacy,
    }))
    .unwrap();
    let nonce = [3u8; 12];
    let cipher = Aes256Gcm::new_from_slice(&[7; 32]).unwrap();
    let sealed = cipher
        .encrypt(
            Nonce::from_slice(&nonce),
            Payload {
                msg: &plain,
                aad: b"CRF1",
            },
        )
        .unwrap();
    fs::write(tmp.file(), [b"CRF1".as_slice(), &nonce, &sealed].concat()).unwrap();
    let mut store = RecoveryStore::new(tmp.file(), Keys(Some(7)));
    assert_eq!(store.reading(&reading_url(7)).unwrap(), Some(reading(7)));
    let fresh = 10_000;
    store
        .save_reading(&reading_url(fresh), reading(fresh))
        .unwrap();
    assert!(store.reading(&reading_url(fresh)).unwrap().is_some());
    let kept = (0..MAX_READING_ENTRIES as u64)
        .filter(|n| store.reading(&reading_url(*n)).unwrap().is_some())
        .count();
    assert_eq!(kept, MAX_READING_ENTRIES - 1);
}

#[test]
fn pins_are_saved_and_older_sessions_still_open() {
    use aes_gcm::{
        aead::{Aead, KeyInit, Payload},
        Aes256Gcm, Nonce,
    };
    let tmp = Temp::new();
    // As written before tabs could be pinned.
    let plain = serde_json::to_vec(&serde_json::json!({
        "windows": [{
            "id": 1, "selected": 3, "groups": [[9, "Study", "blue"]], "collapsed": [9],
            "tabs": [
                {"id": 2, "load": 4, "url": "https://example.test/a", "title": "A", "group": 9,
                 "state": 3, "failure": null, "revision": 0},
                {"id": 3, "load": 5, "url": "https://example.test/b", "title": "B", "group": null,
                 "state": 3, "failure": null, "revision": 0},
            ],
        }],
        "pages": {},
    }))
    .unwrap();
    let nonce = [3u8; 12];
    let cipher = Aes256Gcm::new_from_slice(&[7; 32]).unwrap();
    let payload = Payload {
        msg: &plain,
        aad: b"CRF1",
    };
    let sealed = cipher.encrypt(Nonce::from_slice(&nonce), payload).unwrap();
    fs::write(tmp.file(), [b"CRF1".as_slice(), &nonce, &sealed].concat()).unwrap();
    let mut store = RecoveryStore::new(tmp.file(), Keys(Some(7)));
    let mut windows = store.restore_windows().unwrap();
    assert_eq!(windows[0].tabs.len(), 2);
    assert!(windows[0].tabs.iter().all(|t| !t.pinned));
    assert_eq!(windows[0].tabs[0].group, Some(contracts::GroupId(9)));

    windows[0].tabs.swap(0, 1);
    windows[0].tabs[0].pinned = true;
    store.save_windows(&windows).unwrap();
    let store = RecoveryStore::new(tmp.file(), Keys(Some(7)));
    assert_eq!(store.restore_windows().unwrap(), windows);
}
