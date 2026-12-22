//! Local profile and service boundaries for the live macOS browser.
use benchmarks::{Measurement, MetricsSink, Recorder};
use blocking::RuleSet;
use contracts::{
    services::{History, IdlePolicy},
    Activity, PageKey, PageState, Visit, WindowSnapshot,
};
use library::{Bookmark, Library};
use memory::MemoryPolicy;
use recovery::{
    Draft, DraftIdentity, FieldKind, KeyProvider, NavigationState, ReadingPosition, RecoveryStore,
};
use serde_json::{json, Value};
use std::{
    collections::HashSet,
    fs,
    os::unix::fs::{DirBuilderExt, PermissionsExt},
    path::PathBuf,
    time::{Instant, SystemTime, UNIX_EPOCH},
};
use url::Url;
use zeroize::Zeroizing;

/// Encrypted files holding work that only the Keychain session key can read.
/// `last-session.enc` is left out: it is replaced at every quit, so a stale
/// copy must never stop a lost key from being created again.
const KEYED_WORK: [&str; 2] = ["windows.enc", "live.enc"];
/// Windows saved on quit and offered at the next launch. Separate from the
/// manual "Save Tab Session" snapshot in `windows.enc`, which it never replaces.
const LAST_SESSION: &str = "last-session.enc";

struct SessionKey(Zeroizing<[u8; 32]>);
impl KeyProvider for SessionKey {
    fn key(&self) -> Result<Zeroizing<[u8; 32]>, recovery::Error> {
        Ok(self.0.clone())
    }
}

/// Drop the opaque WebKit list as a unit. Its contents cannot be selectively redacted.
pub(crate) fn forget_navigation_history(state: &mut NavigationState) {
    state.back.clear();
    state.forward.clear();
    state.interaction = None;
}

pub struct Services {
    dir: Option<PathBuf>,
    smoke: bool,
    /// The launch prompt for `last-session.enc` has not been answered yet.
    holding_last: std::cell::Cell<bool>,
    db: Option<Library>,
    policy: MemoryPolicy,
    seen: HashSet<PageKey>,
    start: Instant,
    metrics: Recorder,
    filter_bytes: u64,
    live: Option<RecoveryStore<SessionKey>>,
    library_ui: library::api::Session,
}

fn folder(b: &Bookmark) -> Value {
    match &b.url {
        Some(url) => json!({"title":b.title,"url":url}),
        None => {
            json!({"title":b.title,"children":b.children.iter().map(folder).collect::<Vec<_>>()})
        }
    }
}

fn other_keyed_work(path: &std::path::Path, name: &str) -> Result<bool, &'static str> {
    let mut found = false;
    for other in KEYED_WORK.iter().filter(|other| **other != name) {
        found |= path
            .with_file_name(other)
            .try_exists()
            .map_err(|_| "Unable to check recovery state.")?;
    }
    Ok(found)
}

/// Keeps only restorable tabs and the windows that still have some.
fn quit_snapshot(windows: Vec<WindowSnapshot>) -> Vec<WindowSnapshot> {
    windows
        .into_iter()
        .filter_map(|mut w| {
            w.tabs
                .retain(|t| t.url == "about:blank" || safe_url(&t.url).is_some());
            for tab in &mut w.tabs {
                tab.state = PageState::Unloaded;
            }
            let live: HashSet<_> = w.tabs.iter().filter_map(|t| t.group).collect();
            w.groups.retain(|g| live.contains(&g.id));
            if !w.tabs.iter().any(|t| Some(t.id) == w.selected) {
                w.selected = w.tabs.first().map(|t| t.id);
            }
            (!w.tabs.is_empty()).then_some(w)
        })
        .collect()
}

fn safe_url(raw: &str) -> Option<Url> {
    let url = Url::parse(raw).ok()?;
    if !url.username().is_empty() || url.password().is_some() {
        return None;
    }
    match url.scheme() {
        "https" | "http" if url.host().is_some() => Some(url),
        "file" if url.host().is_none() && url.path().to_ascii_lowercase().ends_with(".pdf") => {
            Some(url)
        }
        _ => None,
    }
}

// Restrict reload to simple HTTPS addresses. Interactive sites stay live even
// if an error page, consent screen or incomplete shell looks passive.
pub fn web_candidate(raw: &str) -> bool {
    let Some(url) = safe_url(raw) else {
        return false;
    };
    let Some(host) = url.domain() else {
        return false;
    };
    let host = host.trim_end_matches('.');
    url.scheme() == "https"
        && url.query().is_none()
        && url.fragment().is_none()
        && url.port().is_none()
        && ![
            "chatgpt.com",
            "openai.com",
            "youtube.com",
            "youtu.be",
            "youtube-nocookie.com",
            "google.com",
        ]
        .iter()
        .any(|site| host == *site || host.strip_suffix(site).is_some_and(|s| s.ends_with('.')))
}

// History entries reload from the network on Back, so they may use HTTP or
// carry queries. Embedded credentials and other schemes keep the tab loaded.
fn history_entry(raw: &str) -> bool {
    Url::parse(raw).is_ok_and(|url| {
        matches!(url.scheme(), "http" | "https")
            && url.host().is_some()
            && url.username().is_empty()
            && url.password().is_none()
    })
}

impl Services {
    pub fn new(smoke: bool) -> Self {
        // Tests must never open the user's profile or Keychain.
        let dir = if smoke {
            Some(std::env::temp_dir().join(format!("browser-test-{:032x}", rand::random::<u128>())))
        } else {
            std::env::var_os("HOME")
                .map(|h| PathBuf::from(h).join("Library/Application Support/ChromeRewrite"))
        };
        let dir = dir.filter(|d| {
            fs::DirBuilder::new()
                .recursive(!smoke)
                .mode(0o700)
                .create(d)
                .is_ok()
                && fs::symlink_metadata(d)
                    .is_ok_and(|m| m.is_dir() && m.permissions().mode() & 0o077 == 0)
        });
        let db = dir
            .as_ref()
            .and_then(|d| Library::open(d.join("library.sqlite")).ok());
        if db.is_none() {
            eprintln!("Local library unavailable. Check the private profile directory.");
        }
        Self {
            dir,
            smoke,
            holding_last: Default::default(),
            db,
            policy: MemoryPolicy::new(),
            seen: HashSet::new(),
            start: Instant::now(),
            metrics: Recorder::default(),
            filter_bytes: 0,
            live: None,
            library_ui: Default::default(),
        }
    }
    pub fn rules(&mut self) -> String {
        // Small local starter set. No downloads or third-party list licensing.
        let rules = RuleSet::new(
            "starter-1",
            &[
                "doubleclick.net",
                "google-analytics.com",
                "googlesyndication.com",
            ],
        )
        .expect("static domains");
        self.filter_bytes = rules.heap_payload_bytes() as u64;
        self.metrics.record(
            self.start.elapsed(),
            Measurement::FilterBytes(self.filter_bytes),
        );
        rules.webkit_json()
    }
    pub fn visit(&mut self, key: PageKey, url: &str, title: &str) {
        let Some(db) = &mut self.db else { return };
        let Some(mut url) = safe_url(url) else { return };
        // A YouTube watch URL without its video ID would reopen the wrong page.
        let video = match (url.host_str(), url.path()) {
            (Some("www.youtube.com" | "youtube.com" | "m.youtube.com"), "/watch") => url
                .query_pairs()
                .find(|(k, _)| k == "v")
                .map(|(_, v)| v.into_owned()),
            _ => None,
        };
        url.set_fragment(None);
        url.set_query(None);
        if let Some(id) = video {
            url.query_pairs_mut().append_pair("v", &id);
        }
        let now = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap_or_default()
            .as_micros() as i64;
        let event = format!("{:032x}", rand::random::<u128>());
        let visit = Visit {
            key,
            url: url.into(),
            title: title.into(),
        };
        if db.record_event(&event, &visit, now).is_err() {
            eprintln!("Could not store visit");
        }
    }
    /// Bookmark a page unless its normalized URL is already bookmarked.
    pub fn bookmark(&mut self, url: &str, title: &str) -> Result<(), &'static str> {
        let url = safe_url(url).ok_or("Open a website or PDF first.")?;
        let db = self.db.as_mut().ok_or("Library unavailable.")?;
        if db
            .bookmarks_for_url(url.as_str())
            .map_err(|_| "Bookmark could not be saved.")?
            .is_empty()
        {
            db.add_bookmark(None, title, Some(url.as_str()))
                .map_err(|_| "Bookmark could not be saved.")?;
        }
        Ok(())
    }
    /// Handle a request from the native library windows. Pages are starred
    /// only with addresses that pass the same check as ⌘D.
    pub fn library(&mut self, req: &Value) -> Result<Value, String> {
        let mut req = req.clone();
        if req["op"] == "star" {
            let url = req["url"]
                .as_str()
                .and_then(safe_url)
                .ok_or("Open a website or PDF first.")?;
            req["url"] = Value::String(url.into());
        }
        let db = self.db.as_mut().ok_or("Library unavailable.")?;
        self.library_ui.handle(db, &req)
    }
    pub fn menu(&self) -> Value {
        let Some(db) = &self.db else {
            return json!({"bookmarks":[],"recent":[]});
        };
        let bookmarks = db
            .bookmarks()
            .unwrap_or_default()
            .iter()
            .map(folder)
            .collect::<Vec<_>>();
        let recent = db
            .search("", 25)
            .unwrap_or_default()
            .into_iter()
            .filter(|v| safe_url(&v.url).is_some())
            .map(|v| json!({"title":v.title,"url":v.url}))
            .collect::<Vec<_>>();
        json!({"bookmarks":bookmarks,"recent":recent})
    }
    fn store(&self, name: &str, create: bool) -> Result<RecoveryStore<SessionKey>, &'static str> {
        let path = self
            .dir
            .as_ref()
            .ok_or("Private profile unavailable.")?
            .join(name);
        let exists = path
            .try_exists()
            .map_err(|_| "Could not check saved session.")?;
        if !create && !exists {
            return Err("No saved session yet.");
        }
        let mut key = Zeroizing::new([0; 32]);
        if !self.smoke {
            // Create a key only when no other encrypted work exists. A missing
            // key next to such files must fail rather than replace it.
            let provision = create && !exists && !other_keyed_work(&path, name)?;
            identity::keychain::session_key(provision, &mut key)
                .map_err(|_| "Session key unavailable. Check Keychain access.")?;
        }
        Ok(RecoveryStore::new(path, SessionKey(key)))
    }
    pub fn save(&self, mut windows: Vec<WindowSnapshot>) -> Result<(), &'static str> {
        if windows.is_empty() {
            return Err("Open a window first.");
        }
        for tab in windows.iter_mut().flat_map(|w| &mut w.tabs) {
            if tab.url != "about:blank" && safe_url(&tab.url).is_none() {
                return Err("Wait for navigation to finish or close unsupported tabs.");
            }
            // Never serialize an engine error or an unfinished draft as window state.
            tab.state = PageState::Unloaded;
        }
        self.store("windows.enc", true)?
            .save_windows(&windows)
            .map_err(|_| "Unable to save the session.")
    }
    pub fn restore(&self) -> Result<Vec<WindowSnapshot>, &'static str> {
        let windows = self
            .store("windows.enc", false)?
            .restore_windows()
            .map_err(|_| "Unable to read the saved session.")?;
        if windows
            .iter()
            .flat_map(|w| &w.tabs)
            .any(|t| t.url != "about:blank" && safe_url(&t.url).is_none())
        {
            return Err("Session contains an unsupported address.");
        }
        Ok(windows)
    }
    /// Best-effort save on quit. Tabs still loading or showing an unsupported
    /// address are left out instead of failing the whole save.
    pub fn save_last(&self, windows: Vec<WindowSnapshot>) -> Result<(), &'static str> {
        if self.holding_last.get() {
            return Ok(());
        }
        let windows = quit_snapshot(windows);
        // An unreadable copy (corrupt, or from a lost key) holds nothing to
        // keep. Replace it instead of failing on every quit.
        if windows.is_empty() || self.read_last().is_err() {
            self.forget_last()?;
        }
        if windows.is_empty() {
            return Ok(());
        }
        self.store(LAST_SESSION, true)?
            .save_windows(&windows)
            .map_err(|_| "Unable to save the session.")
    }
    /// While held, quitting neither replaces nor deletes the saved session.
    pub fn hold_last(&self, hold: bool) {
        self.holding_last.set(hold);
    }
    /// Window and tab counts of the session saved on quit, if any.
    pub fn last_summary(&self) -> Option<(usize, usize)> {
        let path = self.dir.as_ref()?.join(LAST_SESSION);
        if !path.try_exists().unwrap_or(false) {
            return None;
        }
        let windows = self.read_last().ok()?;
        let tabs = windows.iter().map(|w| w.tabs.len()).sum();
        (!windows.is_empty()).then_some((windows.len(), tabs))
    }
    /// Reads and deletes the session saved on quit, so it is offered once.
    pub fn restore_last(&self) -> Result<Vec<WindowSnapshot>, &'static str> {
        self.hold_last(false);
        let windows = self.read_last()?;
        self.forget_last()?;
        Ok(windows)
    }
    pub fn forget_last(&self) -> Result<(), &'static str> {
        self.hold_last(false);
        let path = self
            .dir
            .as_ref()
            .ok_or("Private profile unavailable.")?
            .join(LAST_SESSION);
        match fs::remove_file(path) {
            Ok(()) => Ok(()),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(()),
            Err(_) => Err("Unable to remove the last session."),
        }
    }
    fn read_last(&self) -> Result<Vec<WindowSnapshot>, &'static str> {
        let windows = self
            .store(LAST_SESSION, false)?
            .restore_windows()
            .map_err(|_| "Unable to read the last session.")?;
        if windows
            .iter()
            .flat_map(|w| &w.tabs)
            .any(|t| t.url != "about:blank" && safe_url(&t.url).is_none())
        {
            return Err("Session contains an unsupported address.");
        }
        Ok(windows)
    }
    fn live(&mut self, create: bool) -> Result<&mut RecoveryStore<SessionKey>, &'static str> {
        if self.live.is_none() {
            self.live = Some(self.store("live.enc", create)?);
        }
        self.live.as_mut().ok_or("Recovery unavailable.")
    }
    pub fn save_pdf(&mut self, url: &str, pos: ReadingPosition) -> bool {
        let Ok(store) = self.live(true) else {
            return false;
        };
        store.save_reading(url, pos).is_ok()
    }
    pub fn pdf(&mut self, url: &str) -> Option<ReadingPosition> {
        if !url.starts_with("file:///") {
            return None;
        }
        self.live(false).ok()?.reading(url).ok().flatten()
    }
    pub fn draft(
        &mut self,
        id: DraftIdentity,
        text: Option<&str>,
    ) -> Result<Option<String>, &'static str> {
        if id.origin != "https://chatgpt.com"
            || id.field != "prompt-textarea"
            || id.account.trim().is_empty()
            || id.conversation.is_empty()
            || !id
                .conversation
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || b == b'-')
        {
            return Err("Unverified chat context.");
        }
        let store = self.live(true)?;
        if let Some(text) = text {
            if text.len() > 256 * 1024 {
                return Err("Draft too large. Keep this tab open.");
            }
            store
                .update_composer(Draft {
                    identity: id,
                    kind: FieldKind::SupportedDraft,
                    text: text.into(),
                })
                .map_err(|_| "Draft could not be saved. Keep this tab open.")?;
            Ok(None)
        } else {
            store
                .review_composer(&id)
                .map_err(|_| "Unable to read the draft.")
        }
    }
    pub fn clear_navigation(&mut self) -> Result<(), &'static str> {
        let path = self
            .dir
            .as_ref()
            .ok_or("Private profile unavailable.")?
            .join("live.enc");
        if !path
            .try_exists()
            .map_err(|_| "Unable to check navigation recovery.")?
        {
            return Ok(());
        }
        self.live(false)?
            .clear_navigation()
            .map_err(|_| "Could not clear navigation recovery. Check Keychain and profile access.")
    }
    pub fn save_web(
        &mut self,
        key: &PageKey,
        rev: contracts::Revision,
        state: &NavigationState,
    ) -> bool {
        // Back and forward entries are kept only as part of a complete WebKit
        // session history. Without one, the page stays loaded.
        let history = !state.back.is_empty() || !state.forward.is_empty();
        if !web_candidate(&state.current)
            || !state.valid()
            || history != state.interaction.is_some()
            || !state
                .back
                .iter()
                .chain(&state.forward)
                .all(|u| history_entry(u))
        {
            return false;
        }
        let Ok(store) = self.live(true) else {
            return false;
        };
        store.save_navigation(key, rev, state.clone()).is_ok()
            && store
                .restore_navigation(key, rev)
                .is_ok_and(|saved| saved.as_ref() == Some(state))
    }
    pub fn forget_web(&mut self, key: &PageKey) {
        if let Some(store) = self.live.as_mut() {
            let _ = store.discard(key);
        }
    }
    pub fn candidates(&self, simulate: bool) -> Vec<PageKey> {
        let extra = if self.smoke && simulate {
            memory::IDLE_THRESHOLD + std::time::Duration::from_secs(1)
        } else {
            std::time::Duration::ZERO
        };
        self.policy.candidates(self.start.elapsed() + extra)
    }
    pub fn observe_activity(
        &mut self,
        windows: &[WindowSnapshot],
        activity: impl Fn(&PageKey) -> Activity,
    ) {
        let mut live = HashSet::new();
        let now = self.start.elapsed();
        for w in windows {
            for t in &w.tabs {
                if t.state != PageState::Ready {
                    continue;
                }
                let key = PageKey {
                    tab: t.id,
                    load: t.load,
                };
                self.policy
                    .observe(now, &key, w.selected == Some(t.id), &activity(&key));
                live.insert(key);
            }
        }
        for old in self.seen.difference(&live) {
            self.policy.forget(old);
        }
        self.seen = live;
    }
    pub fn diagnostics(&mut self, windows: &[WindowSnapshot]) -> String {
        let mut loaded = 0;
        let mut unloaded = 0;
        for t in windows.iter().flat_map(|w| &w.tabs) {
            if t.state == PageState::Unloaded {
                unloaded += 1
            } else {
                loaded += 1
            }
        }
        let now = self.start.elapsed();
        // Retain only a bounded number of local diagnostic samples.
        if self.metrics.samples().len() >= 128 {
            self.metrics = Recorder::default();
        }
        self.metrics
            .record(now, Measurement::Tabs { loaded, unloaded });
        format!("Loaded tabs: {loaded}\nUnloaded tabs: {unloaded}\nIdle candidates over 5 minutes: {}\nRule string payload: {} bytes\nAutomatic release: passive HTTPS pages and read-only local PDFs.",self.policy.candidates(now).len(),self.filter_bytes)
    }
}
impl Drop for Services {
    fn drop(&mut self) {
        if self.smoke {
            self.db.take();
            if let Some(dir) = &self.dir {
                let _ = fs::remove_dir_all(dir);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn chat() -> DraftIdentity {
        DraftIdentity {
            origin: "https://chatgpt.com".into(),
            account: "personal".into(),
            conversation: "chat-1".into(),
            field: "prompt-textarea".into(),
        }
    }

    #[test]
    fn manual_backups_are_private_scoped_and_deletable() {
        let mut s = Services::new(true);
        let text = "private prompt\n第二行";
        s.draft(chat(), Some(text)).unwrap();
        let bytes = std::fs::read(s.dir.as_ref().unwrap().join("live.enc")).unwrap();
        assert!(!bytes.windows(text.len()).any(|w| w == text.as_bytes()));
        s.live = None;
        for id in [
            DraftIdentity {
                account: "work".into(),
                ..chat()
            },
            DraftIdentity {
                conversation: "chat-2".into(),
                ..chat()
            },
        ] {
            assert_eq!(s.draft(id, None).unwrap(), None);
        }
        for id in [
            DraftIdentity {
                origin: "https://chatgpt.com.example".into(),
                ..chat()
            },
            DraftIdentity {
                conversation: "chat/2".into(),
                ..chat()
            },
            DraftIdentity {
                account: " ".into(),
                ..chat()
            },
            DraftIdentity {
                field: "password".into(),
                ..chat()
            },
        ] {
            assert!(s.draft(id, Some("bad")).is_err());
        }
        assert!(s.draft(chat(), Some(&"a".repeat(262145))).is_err());
        assert_eq!(s.draft(chat(), None).unwrap().as_deref(), Some(text));
        s.draft(chat(), Some("")).unwrap();
        s.live = None;
        assert_eq!(s.draft(chat(), None).unwrap(), None);
    }

    #[test]
    fn reading_and_draft_coexist_and_fail_closed_on_corruption() {
        let mut s = Services::new(true);
        let url = "file:///tmp/book.pdf";
        let pos = ReadingPosition {
            page: 3,
            x: 45.5,
            y: 710.25,
            zoom: 1.5,
            size: 1024,
            inode: 33,
            ..Default::default()
        };
        assert!(s.save_pdf(url, pos));
        s.draft(chat(), Some("backup")).unwrap();
        assert!(!s.save_pdf("https://example.org/book.pdf", pos));
        assert!(!s.save_pdf(
            url,
            ReadingPosition {
                zoom: f64::NAN,
                ..pos
            }
        ));
        s.live = None;
        assert_eq!(s.pdf(url), Some(pos));
        assert_eq!(s.pdf("file:///tmp/other.pdf"), None);
        let path = s.dir.as_ref().unwrap().join("live.enc");
        let mut data = std::fs::read(&path).unwrap();
        data[20] ^= 1;
        std::fs::write(&path, &data).unwrap();
        assert_eq!(s.pdf(url), None);
        assert!(!s.save_pdf(url, pos));
        assert!(s.draft(chat(), None).is_err());
        assert!(s.draft(chat(), Some("")).is_err());
        assert_eq!(std::fs::read(path).unwrap(), data);
    }

    #[test]
    fn activity_and_foreground_tabs_are_excluded_from_idle_sweeps() {
        let mut s = Services::new(true);
        let mut tabs = tabs::Tabs::default();
        tabs.command(contracts::Command::NewWindow);
        let mut windows = tabs.windows();
        let w = &mut windows[0];
        w.tabs[0].state = PageState::Ready;
        let key = PageKey {
            tab: w.tabs[0].id,
            load: w.tabs[0].load,
        };
        s.observe_activity(&windows, |_| Activity::default());
        assert!(s.candidates(true).is_empty());
        windows[0].selected = None;
        for busy in [
            Activity {
                playing: true,
                ..Default::default()
            },
            Activity {
                transferring: true,
                ..Default::default()
            },
            Activity {
                loading: true,
                ..Default::default()
            },
        ] {
            s.observe_activity(&windows, |_| busy.clone());
            assert!(s.candidates(true).is_empty());
            assert!(s
                .diagnostics(&windows)
                .contains("Idle candidates over 5 minutes: 0"));
        }
        s.observe_activity(&windows, |_| Activity::default());
        assert!(s.candidates(false).is_empty());
        assert_eq!(s.candidates(true), vec![key]);
        s.observe_activity(&[], |_| Activity::default());
        assert!(s.candidates(true).is_empty());
    }

    #[test]
    fn clear_history_redacts_previously_saved_back_and_forward() {
        let mut services = Services::new(true);
        let key = PageKey {
            tab: contracts::TabId(1),
            load: contracts::LoadId(2),
        };
        let rev = contracts::Revision(0);
        let state = NavigationState {
            current: "https://example.org/current".into(),
            back: vec!["https://example.org/cleared-back".into()],
            forward: vec!["https://example.org/cleared-forward".into()],
            interaction: Some(vec![1, 2, 3]),
            scroll_x: 0.,
            scroll_y: 42.,
            zoom: 1.,
            pdf_page: None,
        };
        assert!(services.save_web(&key, rev, &state));
        let mut restored = services
            .live(false)
            .unwrap()
            .restore_navigation(&key, rev)
            .unwrap()
            .unwrap();
        forget_navigation_history(&mut restored);
        assert!(restored.back.is_empty() && restored.forward.is_empty());
        assert!(restored.interaction.is_none());
        assert_eq!(restored.current, state.current);
        assert_eq!(restored.scroll_y, 42.);
        // The unloaded tab opens its current URL without staging WebKit state.
        assert!(services.save_web(&key, rev, &restored));
    }

    #[test]
    fn web_checkpoint_excludes_sensitive_or_unrecoverable_pages() {
        for url in [
            "http://example.org",
            "file:///tmp/file.pdf",
            "https://user@example.org",
            "https://example.org/?token=secret",
            "https://example.org/#page",
            "https://chatgpt.com/c/chat",
            "https://www.youtube.com/watch",
            "https://mail.google.com./",
            "https://youtu.be/test",
            "https://example.org:8443",
        ] {
            assert!(!web_candidate(url), "{url}");
        }
        let mut s = Services::new(true);
        let key = PageKey {
            tab: contracts::TabId(31),
            load: contracts::LoadId(47),
        };
        let mut state = NavigationState {
            current: "https://example.org/article".into(),
            back: vec![],
            forward: vec![],
            pdf_page: None,
            scroll_x: 0.,
            scroll_y: 412.25,
            zoom: 1.25,
            interaction: None,
        };
        let rev = contracts::Revision(0);
        assert!(s.save_web(&key, rev, &state));
        s.forget_web(&key);
        assert!(s
            .live(false)
            .unwrap()
            .restore_navigation(&key, rev)
            .unwrap()
            .is_none());
        state.scroll_y = f64::NAN;
        assert!(!s.save_web(&key, rev, &state));
        state.scroll_y = 0.;
        // History needs the opaque WebKit session history, and every entry
        // must reload over HTTP(S) without embedded credentials.
        state.back.push("https://example.org/previous?q=1".into());
        assert!(!s.save_web(&key, rev, &state));
        state.interaction = Some(vec![1, 2, 3]);
        assert!(s.save_web(&key, rev, &state));
        state.forward.push("http://127.0.0.1:8080/next".into());
        assert!(s.save_web(&key, rev, &state));
        for entry in [
            "other",
            "https://user:pw@example.org/",
            "javascript:alert(1)",
            "file:///a.pdf",
        ] {
            state.forward = vec![entry.into()];
            assert!(!s.save_web(&key, rev, &state), "{entry}");
        }
        state.forward.clear();
        state.back.clear();
        assert!(!s.save_web(&key, rev, &state));
        state.interaction = None;
        std::fs::write(s.dir.as_ref().unwrap().join("live.enc"), b"corrupt").unwrap();
        assert!(!s.save_web(&key, rev, &state));
    }
    #[test]
    fn library_requests_validate_pages_and_never_duplicate() {
        let mut s = Services::new(true);
        assert!(s
            .library(&json!({"op":"star","url":"javascript:alert(1)","title":"x"}))
            .is_err());
        assert!(s
            .library(&json!({"op":"star","url":"https://user@example.org/","title":"x"}))
            .is_err());
        let star = s
            .library(&json!({"op":"star","url":"https://example.org/a#frag","title":"A"}))
            .unwrap();
        assert_eq!(star["created"], true);
        s.bookmark("https://EXAMPLE.org/a", "A again").unwrap();
        assert_eq!(s.menu()["bookmarks"].as_array().unwrap().len(), 1);
        let id = star["bookmark"]["id"].clone();
        assert_eq!(
            s.library(&json!({"op":"remove","id":id})).unwrap()["changed"],
            true
        );
        assert!(s.menu()["bookmarks"].as_array().unwrap().is_empty());
        s.library(&json!({"op":"undo"})).unwrap();
        assert_eq!(s.menu()["bookmarks"][0]["title"], "A");
        assert!(s.library(&json!({"op":"unknown"})).is_err());
    }
    #[test]
    fn private_library_and_encrypted_window_round_trip() {
        let mut s = Services::new(true);
        let mut tabs = tabs::Tabs::default();
        tabs.command(contracts::Command::NewWindow);
        let windows = tabs.windows();
        let t = &windows[0].tabs[0];
        let key = PageKey {
            tab: t.id,
            load: t.load,
        };
        s.visit(
            key.clone(),
            "https://example.org/path?x=secret#fragment",
            "Study",
        );
        s.visit(key, "https://example.org/path?x=secret", "Study");
        s.bookmark("https://example.org", "Example").unwrap();
        assert!(s.bookmark("javascript:alert(1)", "bad").is_err());
        let menu = s.menu();
        assert_eq!(menu["recent"].as_array().unwrap().len(), 2);
        assert_eq!(menu["recent"][0]["url"], "https://example.org/path");
        assert_eq!(menu["bookmarks"][0]["title"], "Example");
        s.visit(
            PageKey {
                tab: t.id,
                load: t.load,
            },
            "https://www.youtube.com/watch?v=abc&other=test",
            "Video",
        );
        assert_eq!(
            s.menu()["recent"][0]["url"],
            "https://www.youtube.com/watch?v=abc"
        );
        s.save(windows.clone()).unwrap();
        assert_eq!(s.restore().unwrap()[0].selected, windows[0].selected);
        s.observe_activity(&windows, |_| Activity::default());
        assert!(s.diagnostics(&windows).contains("Loaded tabs: 1"));
    }

    #[test]
    fn quit_session_is_separate_lenient_and_offered_once() {
        use contracts::Command;
        let s = Services::new(true);
        let mut tabs = tabs::Tabs::default();
        tabs.command(Command::NewWindow);
        let w = tabs.windows()[0].id;
        let first = tabs.windows()[0].tabs[0].id;
        tabs.command(Command::Navigate(first, "https://example.org/a".into()));
        tabs.command(Command::NewTab(w));
        let loading = tabs.windows()[0].selected.unwrap();
        tabs.command(Command::Navigate(loading, "not a url".into()));
        tabs.command(Command::SetGroup(
            w,
            vec![loading],
            "Gone".into(),
            "blue".into(),
        ));
        tabs.command(Command::NewWindow);
        let empty = tabs.windows()[1].id;
        let blank = tabs.windows()[1].tabs[0].id;
        tabs.command(Command::Navigate(blank, "javascript:alert(1)".into()));
        // The manual snapshot stays untouched by the quit save.
        s.save(vec![tabs.windows()[0].clone()]).unwrap_err();
        assert!(s.last_summary().is_none());
        s.save_last(tabs.windows()).unwrap();
        assert_eq!(s.last_summary(), Some((1, 1)));
        assert!(s.restore().is_err());
        let bytes = std::fs::read(s.dir.as_ref().unwrap().join(LAST_SESSION)).unwrap();
        assert!(!bytes.windows(11).any(|b| b == b"example.org"));
        let restored = s.restore_last().unwrap();
        assert_eq!(restored.len(), 1);
        assert_eq!(restored[0].id, w);
        assert_ne!(restored[0].id, empty);
        assert_eq!(restored[0].selected, Some(first));
        assert!(restored[0].groups.is_empty());
        assert_eq!(restored[0].tabs[0].url, "https://example.org/a");
        assert_eq!(restored[0].tabs[0].state, PageState::Unloaded);
        assert!(s.last_summary().is_none() && s.restore_last().is_err());
        // An unanswered launch prompt keeps the session through a quit.
        s.save_last(tabs.windows()).unwrap();
        s.hold_last(true);
        s.save_last(vec![]).unwrap();
        assert_eq!(s.last_summary(), Some((1, 1)));
        s.forget_last().unwrap();
        // Nothing restorable removes an older quit session.
        s.save_last(tabs.windows()).unwrap();
        s.save_last(vec![]).unwrap();
        assert!(s.last_summary().is_none());
        s.forget_last().unwrap();
    }

    #[test]
    fn stale_last_session_is_replaced_and_never_blocks_a_new_key() {
        let s = Services::new(true);
        let dir = s.dir.clone().unwrap();
        let last = dir.join(LAST_SESSION);
        // Garbage stands in for a corrupt file or one written under a lost key.
        std::fs::write(&last, b"not an encrypted session").unwrap();
        assert!(s.last_summary().is_none());
        // With only this leftover file, a missing key may still be created.
        assert!(!other_keyed_work(&dir.join("windows.enc"), "windows.enc").unwrap());
        assert!(!other_keyed_work(&last, LAST_SESSION).unwrap());
        std::fs::write(dir.join("live.enc"), b"x").unwrap();
        assert!(other_keyed_work(&dir.join("windows.enc"), "windows.enc").unwrap());
        assert!(other_keyed_work(&last, LAST_SESSION).unwrap());
        std::fs::remove_file(dir.join("live.enc")).unwrap();
        let mut tabs = tabs::Tabs::default();
        tabs.command(contracts::Command::NewWindow);
        let first = tabs.windows()[0].tabs[0].id;
        tabs.command(contracts::Command::Navigate(
            first,
            "https://example.org/".into(),
        ));
        s.save_last(tabs.windows()).unwrap();
        assert_eq!(s.last_summary(), Some((1, 1)));
        std::fs::write(&last, b"corrupt again").unwrap();
        s.save_last(vec![]).unwrap();
        assert!(!last.exists());
    }
}
