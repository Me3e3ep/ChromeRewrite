//! Local profile and service boundaries for the live macOS browser.
use benchmarks::{Measurement, MetricsSink, Recorder};
use blocking::RuleSet;
use contracts::{
    services::{History, IdlePolicy},
    Activity, PageKey, PageState, Visit, WindowSnapshot,
};
use library::{Bookmark, Library};
use memory::{MemoryPolicy, Pressure, ReleaseClass};
use recovery::{
    Draft, DraftIdentity, FieldKind, KeyProvider, NavigationState, ReadingPosition, RecoveryStore,
};
use serde_json::{json, Value};
use std::{
    collections::{HashMap, HashSet},
    fs,
    os::unix::fs::{DirBuilderExt, PermissionsExt},
    path::PathBuf,
    sync::mpsc::{self, Receiver, TryRecvError},
    time::{Instant, SystemTime, UNIX_EPOCH},
};
use url::Url;
use zeroize::Zeroizing;

/// Encrypted files holding work that only the Keychain session key can read.
const KEYED_WORK: [&str; 3] = ["windows.enc", "live.enc", LAST_SESSION];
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

/// A test key source: (create, quiet, key) -> found.
#[cfg(test)]
type FakeKey = std::rc::Rc<dyn Fn(bool, bool, &mut [u8; 32]) -> bool>;
/// Where the session key comes from. Tests use a fake, never the Keychain.
#[derive(Clone)]
enum Keys {
    Keychain,
    /// The smoke test's all-zero key.
    Smoke,
    /// Called with (provision, quiet). Returns whether a key was written.
    #[cfg(test)]
    Fake(FakeKey),
}

/// One page the idle tick handles, in the order to try them.
#[derive(Debug, PartialEq, Eq)]
pub struct IdleOffer {
    pub key: PageKey,
    /// Probe it as an untouched script page now.
    pub untouched: bool,
    /// Not probed as untouched this tick, but the urgent slot may still.
    pub urgent_may_try: bool,
}

pub struct Services {
    dir: Option<PathBuf>,
    smoke: bool,
    keys: Keys,
    // The session key was not available without Keychain UI for a release
    // nobody asked for. No background release tries again in this run.
    background_blocked: std::cell::Cell<bool>,
    // The session key from the person's own last Keychain fetch, kept until
    // live.enc opens with it, so a background release never has to ask.
    unlocked: std::cell::RefCell<Option<Zeroizing<[u8; 32]>>>,
    // Navigation checkpoints to drop once live.enc opens.
    drop_pending: bool,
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
    // PDF positions not yet written to live.enc, latest per file URL.
    pending: HashMap<String, ReadingPosition>,
    // After a failed write, try again at this time, backing off to 5 minutes.
    retry_at: Option<std::time::Duration>,
    retry_delay: std::time::Duration,
    prune: Prune,
    // Added to the clock in smoke tests only.
    smoke_clock: std::time::Duration,
}

const FIRST_RETRY: std::time::Duration = std::time::Duration::from_secs(5);
const LAST_RETRY: std::time::Duration = std::time::Duration::from_secs(300);

/// Dropping positions of deleted files, once per run. File checks run on a
/// background thread because a stalled network volume can block them.
enum Prune {
    Idle,
    Running {
        gone: Receiver<Vec<String>>,
        // Positions saved meanwhile are newer than the check and stay.
        touched: HashSet<String>,
    },
    Done,
}

// True only when a local file is known to be deleted. Removable and network
// volumes, including a stale empty folder under /Volumes, always keep their
// positions, and so does a file whose folder is missing.
fn reading_file_gone(raw: &str) -> bool {
    let Some(path) = Url::parse(raw).ok().and_then(|u| u.to_file_path().ok()) else {
        return false;
    };
    let mounted = [
        "/Volumes/",
        "/Network/",
        "/net/",
        "/automount/",
        "/private/var/automount/",
    ]
    .iter()
    .any(|root| path.starts_with(root));
    !mounted
        && path.parent().is_some_and(|dir| dir.is_dir())
        && matches!(path.try_exists(), Ok(false))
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
            keys: if smoke { Keys::Smoke } else { Keys::Keychain },
            background_blocked: std::cell::Cell::new(false),
            unlocked: std::cell::RefCell::new(None),
            drop_pending: false,
            holding_last: Default::default(),
            db,
            policy: MemoryPolicy::new(),
            seen: HashSet::new(),
            start: Instant::now(),
            metrics: Recorder::default(),
            filter_bytes: 0,
            live: None,
            library_ui: Default::default(),
            pending: HashMap::new(),
            retry_at: None,
            retry_delay: std::time::Duration::ZERO,
            prune: Prune::Idle,
            smoke_clock: std::time::Duration::ZERO,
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
        self.store_with(name, create, false)
    }
    // `quiet` never shows Keychain UI: a key that needs it is an error.
    fn store_with(
        &self,
        name: &str,
        create: bool,
        quiet: bool,
    ) -> Result<RecoveryStore<SessionKey>, &'static str> {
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
        let unavailable = "Session key unavailable. Check Keychain access.";
        // Create a key only when no other encrypted work exists. A missing
        // key next to such files must fail rather than replace it.
        let provision = || -> Result<bool, &'static str> {
            Ok(create && !exists && !other_keyed_work(&path, name)?)
        };
        match &self.keys {
            Keys::Smoke => {}
            Keys::Keychain if quiet => {
                identity::keychain::session_key_quiet(provision()?, &mut key)
                    .map_err(|_| unavailable)?
            }
            Keys::Keychain => {
                identity::keychain::session_key(provision()?, &mut key).map_err(|_| unavailable)?
            }
            #[cfg(test)]
            Keys::Fake(fake) => {
                if !fake(provision()?, quiet, &mut key) {
                    return Err(unavailable);
                }
            }
        }
        // The person's own fetch succeeded: background work may use the key.
        if !quiet {
            self.background_blocked.set(false);
            *self.unlocked.borrow_mut() = Some(key.clone());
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
        // Never unlink a previous snapshot before an atomic replacement.
        // Even an empty quit must not erase an unreadable file.
        if windows.is_empty() {
            if self.last_summary()?.is_some() {
                self.forget_last()?;
            }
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
    pub fn last_summary(&self) -> Result<Option<(usize, usize)>, &'static str> {
        let Some(dir) = &self.dir else {
            return Ok(None);
        };
        if !dir
            .join(LAST_SESSION)
            .try_exists()
            .map_err(|_| "Cannot check previous session.")?
        {
            return Ok(None);
        }
        let windows = self.read_last()?;
        let tabs = windows.iter().map(|w| w.tabs.len()).sum();
        Ok((!windows.is_empty()).then_some((windows.len(), tabs)))
    }
    /// The caller consumes the file only after attaching the restored windows.
    pub fn restore_last(&self) -> Result<Vec<WindowSnapshot>, &'static str> {
        self.read_last()
    }
    pub fn forget_last(&self) -> Result<(), &'static str> {
        let path = self
            .dir
            .as_ref()
            .ok_or("Private profile unavailable.")?
            .join(LAST_SESSION);
        match fs::remove_file(path) {
            Ok(()) => Ok(()),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(()),
            Err(_) => Err("Unable to remove the last session."),
        }?;
        self.hold_last(false);
        Ok(())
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
            let store = match self.unlocked_live() {
                Some(store) => store,
                None => self.store("live.enc", create)?,
            };
            self.open_live(store);
        }
        self.live.as_mut().ok_or("Recovery unavailable.")
    }
    // live.enc with the key the person's own fetch returned, without asking again.
    fn unlocked_live(&self) -> Option<RecoveryStore<SessionKey>> {
        let path = self.dir.as_ref()?.join("live.enc");
        let key = self.unlocked.borrow_mut().take()?;
        Some(RecoveryStore::new(path, SessionKey(key)))
    }
    fn open_live(&mut self, store: RecoveryStore<SessionKey>) {
        *self.unlocked.borrow_mut() = None;
        let store = self.live.insert(store);
        // Before this run saves any checkpoint of its own.
        if std::mem::take(&mut self.drop_pending) {
            let _ = store.clear_navigation();
        }
    }
    // live.enc for work nobody asked for, such as an idle release. It never
    // shows Keychain UI. If the key needs it, the answer is remembered for the
    // run, so later tabs and back-offs do not ask again, and pages stay loaded.
    // A store opened meanwhile for the person's own action is used as is.
    fn live_background(&mut self) -> Option<&mut RecoveryStore<SessionKey>> {
        if self.live.is_none() {
            if let Some(store) = self.unlocked_live() {
                self.open_live(store);
            } else if !self.background_blocked.get() {
                match self.store_with("live.enc", true, true) {
                    Ok(store) => self.open_live(store),
                    Err(_) => self.background_blocked.set(true),
                }
            }
        }
        self.live.as_mut()
    }
    /// Whether background releases can save their state without Keychain UI.
    pub fn background_ready(&mut self) -> bool {
        self.live_background().is_some()
    }
    /// Remove every WebKit navigation checkpoint, at launch and on a normal
    /// quit. No later run reads them, and they would otherwise pile up in
    /// live.enc. PDF positions, drafts and window snapshots stay. Never shows
    /// Keychain UI; if the key is not available, they go once live.enc opens.
    pub fn drop_navigation(&mut self) {
        let exists = self
            .dir
            .as_ref()
            .is_some_and(|d| d.join("live.enc").try_exists().unwrap_or(false));
        if exists {
            match self.live_background() {
                Some(store) => {
                    let _ = store.clear_navigation();
                }
                None => self.drop_pending = true,
            }
        }
    }
    /// Keep a PDF position in memory. Nothing is written until `flush_pdf`.
    pub fn queue_pdf(&mut self, url: &str, pos: ReadingPosition) -> bool {
        if !url.starts_with("file:///") || !pos.valid() {
            return false;
        }
        if let Prune::Running { touched, .. } = &mut self.prune {
            touched.insert(url.into());
        }
        self.pending.insert(url.into(), pos);
        true
    }
    pub fn pending_pdfs(&self) -> usize {
        self.pending.len()
    }
    /// Write every queued position with one atomic update of live.enc. It
    /// checks no files, so it is safe on quit. On failure the positions stay
    /// queued and `retry_due` schedules another attempt with backoff.
    pub fn flush_pdf(&mut self) -> Result<(), &'static str> {
        self.flush_pdf_with(false)
    }
    /// `flush_pdf` before a background release, without Keychain UI.
    pub fn flush_pdf_background(&mut self) -> Result<(), &'static str> {
        self.flush_pdf_with(true)
    }
    fn flush_pdf_with(&mut self, background: bool) -> Result<(), &'static str> {
        if self.pending.is_empty() {
            return Ok(());
        }
        let failed = "Could not save PDF reading position. Check Keychain and profile access.";
        let entries: Vec<_> = self.pending.iter().map(|(u, p)| (u.clone(), *p)).collect();
        let store = if background {
            self.live_background().ok_or(failed)
        } else {
            self.live(true).map_err(|_| failed)
        };
        let saved =
            store.and_then(|store| store.save_readings(&entries, |_| true).map_err(|_| failed));
        if saved.is_err() {
            self.retry_delay = (self.retry_delay * 2).clamp(FIRST_RETRY, LAST_RETRY);
            self.retry_at = Some(self.start.elapsed() + self.retry_delay);
            return saved;
        }
        self.retry_at = None;
        self.retry_delay = std::time::Duration::ZERO;
        self.pending.clear();
        Ok(())
    }
    /// Whether a failed write should be tried again now.
    pub fn retry_due(&self) -> bool {
        self.retry_due_at(self.start.elapsed())
    }
    fn retry_due_at(&self, now: std::time::Duration) -> bool {
        !self.pending.is_empty() && self.retry_at.is_some_and(|at| now >= at)
    }
    /// Advance pruning by one step on an idle tick. It starts only once
    /// recovery is already open, so it never asks for the Keychain key.
    pub fn prune_tick(&mut self) {
        match std::mem::replace(&mut self.prune, Prune::Done) {
            Prune::Idle => {
                let Some(Ok(urls)) = self.live.as_ref().map(|store| store.reading_urls()) else {
                    self.prune = Prune::Idle;
                    return;
                };
                let (send, gone) = mpsc::channel();
                std::thread::spawn(move || {
                    let _ = send.send(urls.into_iter().filter(|u| reading_file_gone(u)).collect());
                });
                self.prune = Prune::Running {
                    gone,
                    touched: HashSet::new(),
                };
            }
            Prune::Running { gone, touched } => match gone.try_recv() {
                Ok(list) => {
                    let gone: HashSet<String> = list
                        .into_iter()
                        .filter(|url| !touched.contains(url) && !self.pending.contains_key(url))
                        .collect();
                    if let (false, Some(store)) = (gone.is_empty(), self.live.as_mut()) {
                        let _ = store.save_readings(&[], |url| !gone.contains(url));
                    }
                }
                Err(TryRecvError::Empty) => self.prune = Prune::Running { gone, touched },
                Err(TryRecvError::Disconnected) => {}
            },
            Prune::Done => {}
        }
    }
    /// The latest known position, queued or saved. Use for restoring a view.
    pub fn pdf(&mut self, url: &str) -> Option<ReadingPosition> {
        if !url.starts_with("file:///") {
            return None;
        }
        if let Some(pos) = self.pending.get(url) {
            return Some(*pos);
        }
        self.saved_pdf(url)
    }
    /// Only what live.enc holds. Use to verify a save before release.
    pub fn saved_pdf(&mut self, url: &str) -> Option<ReadingPosition> {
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
        // Releases are never asked for, so the key must not need Keychain UI.
        let Some(store) = self.live_background() else {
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
    fn now(&self, simulate: bool) -> std::time::Duration {
        let extra = if self.smoke && simulate {
            memory::IDLE_THRESHOLD + std::time::Duration::from_secs(1)
        } else {
            std::time::Duration::ZERO
        };
        self.clock() + extra
    }
    // Elapsed time, plus the smoke test's offset.
    fn clock(&self) -> std::time::Duration {
        self.start.elapsed()
            + if self.smoke {
                self.smoke_clock
            } else {
                std::time::Duration::ZERO
            }
    }
    pub fn set_smoke_clock(&mut self, offset: std::time::Duration) {
        if self.smoke {
            self.smoke_clock = offset;
        }
    }
    /// The urgent slot may probe this page as an untouched script page.
    pub fn untouched_urgent_due(&self, key: &PageKey) -> bool {
        self.policy.untouched_urgent_due(key, self.clock())
    }
    /// The pages this idle tick handles. An untouched script page is
    /// probed after `memory::UNTOUCHED_IDLE_THRESHOLD` (Memory Saver), and a
    /// yes backs off the next one, so a kept page is probed again after 2, 4,
    /// 8, 16 and then every 30 minutes. At most
    /// `memory::UNTOUCHED_OFFERS_PER_TICK` are probed per tick, and none
    /// while offline, since the page could not reload. A page probed here is
    /// not offered to the urgent slot in the same tick.
    pub fn idle_plan(&mut self, simulate: bool, online: bool) -> Vec<IdleOffer> {
        let now = self.clock();
        let mut offered = 0;
        let mut plan = Vec::new();
        for key in self.candidates(simulate) {
            let untouched = online
                && offered < memory::UNTOUCHED_OFFERS_PER_TICK
                && self.policy.untouched_idle_offer(&key, now);
            offered += usize::from(untouched);
            let urgent_may_try = !untouched && self.policy.untouched_urgent_due(&key, now);
            plan.push(IdleOffer {
                key,
                untouched,
                urgent_may_try,
            });
        }
        plan
    }
    pub fn under_pressure(&self) -> bool {
        self.policy.pressure() != Pressure::Normal
    }
    pub fn candidates(&self, simulate: bool) -> Vec<PageKey> {
        self.policy.candidates(self.now(simulate))
    }
    pub fn pressure(&mut self, level: Pressure) {
        self.policy.set_pressure(level, self.start.elapsed());
    }
    /// One extra page to release under memory pressure, if one is due.
    /// `advance` moves the smoke test's clock and is ignored otherwise.
    pub fn urgent_candidate(
        &mut self,
        advance: std::time::Duration,
        exclude: &[PageKey],
    ) -> Option<PageKey> {
        let advance = if self.smoke {
            advance
        } else {
            std::time::Duration::ZERO
        };
        self.policy
            .urgent_candidate(self.clock() + advance, exclude)
    }
    pub fn urgent_refused(&mut self, advance: std::time::Duration) {
        let advance = if self.smoke {
            advance
        } else {
            std::time::Duration::ZERO
        };
        self.policy.urgent_refused(self.clock() + advance);
    }
    /// Whether a page may still be released when an asynchronous check
    /// returns: past the normal deadline, or past the current pressure one.
    /// Whether a probed web page may still be released. An untouched page
    /// needs the pressure or proactive deadline at the time of the answer.
    pub fn releasable_as(&self, key: &PageKey, simulate: bool, class: ReleaseClass) -> bool {
        match class {
            ReleaseClass::Passive => self.releasable(key, simulate),
            ReleaseClass::Untouched => self.policy.untouched_due(key, self.clock()),
        }
    }
    pub fn releasable(&self, key: &PageKey, simulate: bool) -> bool {
        let now = self.now(simulate);
        self.policy.candidates(now).contains(key)
            || (self.policy.pressure() != Pressure::Normal
                && self
                    .policy
                    .candidates_after(now, self.policy.pressure().threshold())
                    .contains(key))
    }
    pub fn observe_activity(
        &mut self,
        windows: &[WindowSnapshot],
        activity: impl Fn(&PageKey) -> Activity,
    ) {
        let mut live = HashSet::new();
        // The deadlines are read on the same clock, which the smoke test moves.
        let now = self.clock();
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
        format!("Loaded tabs: {loaded}\nUnloaded tabs: {unloaded}\nIdle candidates over 5 minutes: {}\nRule string payload: {} bytes\nAutomatic release: passive HTTPS pages and read-only local PDFs hidden over 5 minutes. Memory Saver: also HTTPS pages hidden over 10 minutes with no input, edits, focus, media or transfers, and no beforeunload handler that would warn.",self.policy.candidates(now).len(),self.filter_bytes)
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
    fn untouched_pages_wait_ten_minutes_at_any_pressure() {
        use contracts::{LoadId, TabId};
        use std::time::Duration;
        let mut s = Services::new(true);
        let key = PageKey {
            tab: TabId(1),
            load: LoadId(1),
        };
        s.policy
            .observe(Duration::ZERO, &key, false, &Activity::default());
        // Hidden five minutes: passive yes, untouched not yet.
        s.set_smoke_clock(Duration::from_secs(300));
        assert!(s.releasable_as(&key, false, ReleaseClass::Passive));
        assert!(!s.releasable_as(&key, false, ReleaseClass::Untouched));
        assert!(!s.idle_plan(false, true)[0].untouched);
        // Memory Saver: after ten minutes, without pressure.
        s.set_smoke_clock(Duration::from_secs(3600));
        assert!(s.policy.untouched_idle_due(&key, s.clock()) && !s.untouched_urgent_due(&key));
        assert!(s.releasable_as(&key, false, ReleaseClass::Untouched));
        // Never while offline: the page could not reload.
        assert!(!s.idle_plan(false, false)[0].untouched);
        // One probe, then the back-off; the answer is still accepted.
        assert!(s.idle_plan(false, true)[0].untouched);
        assert!(!s.idle_plan(false, true)[0].untouched);
        assert!(s.releasable_as(&key, false, ReleaseClass::Untouched));
        // Pressure adds the urgent slot and keeps the same answer.
        s.pressure(Pressure::Critical);
        assert!(s.untouched_urgent_due(&key));
        assert!(s.releasable_as(&key, false, ReleaseClass::Untouched));
        s.pressure(Pressure::Normal);
        assert!(s.releasable_as(&key, false, ReleaseClass::Untouched));
        // Shown before the probe answers: keep it.
        s.policy
            .observe(Duration::from_secs(3600), &key, true, &Activity::default());
        assert!(!s.releasable_as(&key, false, ReleaseClass::Untouched));
    }

    fn web_key(tab: u64) -> PageKey {
        PageKey {
            tab: contracts::TabId(tab),
            load: contracts::LoadId(tab + 100),
        }
    }

    #[test]
    fn idle_tick_caps_probes_and_keeps_them_from_the_urgent_slot() {
        use std::time::Duration;
        let mut s = Services::new(true);
        let keys: Vec<_> = (1..=4).map(web_key).collect();
        for key in &keys {
            s.policy
                .observe(Duration::ZERO, key, false, &Activity::default());
        }
        s.set_smoke_clock(Duration::from_secs(3600));
        s.pressure(Pressure::Critical);
        let plan = s.idle_plan(false, true);
        let probed: Vec<_> = plan
            .iter()
            .filter(|o| o.untouched)
            .map(|o| &o.key)
            .collect();
        assert_eq!(probed, [&keys[0], &keys[1]]);
        assert_eq!(probed.len(), memory::UNTOUCHED_OFFERS_PER_TICK);
        // The probed pages are not the urgent slot's; the rest still are.
        assert!(plan.iter().all(|o| o.urgent_may_try != o.untouched));
        let handled: Vec<_> = plan
            .iter()
            .filter(|o| !o.urgent_may_try)
            .map(|o| o.key.clone())
            .collect();
        assert_eq!(
            s.urgent_candidate(Duration::ZERO, &handled),
            Some(keys[2].clone())
        );
        // The next tick probes the pages the cap held back, without waiting.
        let next: Vec<_> = s
            .idle_plan(false, true)
            .into_iter()
            .filter(|o| o.untouched)
            .map(|o| o.key)
            .collect();
        assert_eq!(next, [keys[2].clone(), keys[3].clone()]);
    }

    fn web_state() -> NavigationState {
        NavigationState {
            current: "https://example.org/article".into(),
            back: vec![],
            forward: vec![],
            pdf_page: None,
            scroll_x: 0.,
            scroll_y: 40.,
            zoom: 1.,
            interaction: None,
        }
    }

    #[test]
    fn background_release_never_asks_for_the_key() {
        use std::{cell::Cell, rc::Rc};
        let mut s = Services::new(true);
        let (quiet, asked) = (Rc::new(Cell::new(0)), Rc::new(Cell::new(0)));
        let (q, a) = (quiet.clone(), asked.clone());
        // The fake key needs Keychain UI, which only the person's own action may show.
        s.keys = Keys::Fake(Rc::new(move |_, silent, key: &mut [u8; 32]| {
            if silent {
                q.set(q.get() + 1);
                return false;
            }
            a.set(a.get() + 1);
            key.fill(7);
            true
        }));
        let (key, rev) = (web_key(1), contracts::Revision(0));
        assert!(!s.save_web(&key, rev, &web_state()));
        assert!(!s.background_ready());
        assert!(s.queue_pdf("file:///tmp/book.pdf", position(2)));
        assert!(s.flush_pdf_background().is_err());
        assert!(!s.save_web(&web_key(2), rev, &web_state()));
        // Asked once without UI, remembered for the run, never with UI.
        assert_eq!((quiet.get(), asked.get()), (1, 0));
        // The person's own action may ask. Background releases then use it.
        s.flush_pdf().unwrap();
        assert_eq!(asked.get(), 1);
        assert!(s.background_ready());
        assert!(s.save_web(&key, rev, &web_state()));
        assert_eq!((quiet.get(), asked.get()), (1, 1));
    }

    #[test]
    fn a_granted_key_ends_the_block_and_drops_old_checkpoints() {
        use std::{cell::Cell, rc::Rc};
        let mut s = Services::new(true);
        // An earlier run left a checkpoint.
        s.keys = Keys::Fake(Rc::new(|_, _, key: &mut [u8; 32]| {
            key.fill(7);
            true
        }));
        let (key, rev) = (web_key(1), contracts::Revision(0));
        assert!(s.save_web(&key, rev, &web_state()));
        s.draft(chat(), Some("kept draft")).unwrap();
        s.live = None;
        // This run starts with a key that needs Keychain UI.
        let (quiet, asked) = (Rc::new(Cell::new(0)), Rc::new(Cell::new(0)));
        let (q, a) = (quiet.clone(), asked.clone());
        s.keys = Keys::Fake(Rc::new(move |_, silent, key: &mut [u8; 32]| {
            if silent {
                q.set(q.get() + 1);
                return false;
            }
            a.set(a.get() + 1);
            key.fill(7);
            true
        }));
        s.drop_navigation();
        assert!(!s.background_ready());
        assert_eq!((quiet.get(), asked.get()), (1, 0));
        // The person allows access for another store, as the restore prompt does.
        s.store(LAST_SESSION, true).unwrap();
        assert_eq!(asked.get(), 1);
        // Background work now opens live.enc with that key, asks nothing,
        // and first drops the old checkpoint.
        assert!(s.background_ready());
        assert_eq!((quiet.get(), asked.get()), (1, 1));
        assert!(s
            .live(false)
            .unwrap()
            .restore_navigation(&key, rev)
            .unwrap()
            .is_none());
        assert_eq!(
            s.draft(chat(), None).unwrap().as_deref(),
            Some("kept draft")
        );
        // Checkpoints of this run stay.
        assert!(s.save_web(&key, rev, &web_state()));
        s.live = None;
        assert!(s
            .live(false)
            .unwrap()
            .restore_navigation(&key, rev)
            .unwrap()
            .is_some());
    }

    #[test]
    fn navigation_checkpoints_are_dropped_but_positions_and_drafts_stay() {
        let mut s = Services::new(true);
        let (key, rev) = (web_key(1), contracts::Revision(0));
        assert!(s.save_web(&key, rev, &web_state()));
        assert!(s.queue_pdf("file:///tmp/book.pdf", position(3)));
        s.flush_pdf().unwrap();
        s.draft(chat(), Some("kept draft")).unwrap();
        s.drop_navigation();
        s.live = None;
        let store = s.live(false).unwrap();
        assert!(store.restore_navigation(&key, rev).unwrap().is_none());
        assert_eq!(s.saved_pdf("file:///tmp/book.pdf"), Some(position(3)));
        assert_eq!(
            s.draft(chat(), None).unwrap().as_deref(),
            Some("kept draft")
        );
        // Nothing to drop, or no live.enc yet, is fine.
        s.drop_navigation();
        let mut fresh = Services::new(true);
        fresh.drop_navigation();
        assert!(!fresh.dir.as_ref().unwrap().join("live.enc").exists());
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
        assert!(s.queue_pdf(url, pos));
        s.flush_pdf().unwrap();
        s.draft(chat(), Some("backup")).unwrap();
        assert!(!s.queue_pdf("https://example.org/book.pdf", pos));
        assert!(!s.queue_pdf(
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
        assert!(s.queue_pdf(url, pos));
        assert!(s.flush_pdf().is_err());
        // The position stays queued and restorable, but not verified on disk.
        assert_eq!(s.pdf(url), Some(pos));
        assert_eq!(s.saved_pdf(url), None);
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

    fn position(page: u64) -> ReadingPosition {
        ReadingPosition {
            page,
            x: 10.,
            y: 600.,
            zoom: 1.25,
            size: 2048,
            inode: 9,
            ..Default::default()
        }
    }

    #[test]
    fn pdf_positions_batch_in_memory_and_survive_a_crash_once_flushed() {
        let mut s = Services::new(true);
        let path = s.dir.as_ref().unwrap().join("live.enc");
        let (a, b) = ("file:///tmp/a.pdf", "file:///tmp/b.pdf");
        // Switching away only queues: no file is created or rewritten.
        for page in 0..20 {
            assert!(s.queue_pdf(a, position(page)));
        }
        assert!(s.queue_pdf(b, position(3)));
        assert!(!path.exists());
        assert_eq!(s.pending_pdfs(), 2);
        assert_eq!(s.pdf(a), Some(position(19)));
        assert_eq!(s.saved_pdf(a), None);
        s.flush_pdf().unwrap();
        assert_eq!(s.pending_pdfs(), 0);
        let written = std::fs::read(&path).unwrap();
        // Nothing queued: no write at all.
        s.flush_pdf().unwrap();
        assert_eq!(std::fs::read(&path).unwrap(), written);
        // Queued but never flushed: lost by a crash, by design.
        assert!(s.queue_pdf(a, position(40)));
        // A crash keeps nothing in memory. A new store reads only the disk.
        s.live = None;
        s.pending.clear();
        assert_eq!(s.pdf(a), Some(position(19)));
        assert_eq!(s.pdf(b), Some(position(3)));
    }

    #[test]
    fn pruning_runs_off_the_main_thread_and_keeps_mounted_and_newer_files() {
        let mut s = Services::new(true);
        let dir = s.dir.clone().unwrap();
        let kept = dir.join("kept.pdf");
        std::fs::write(&kept, b"%PDF").unwrap();
        let url = |name: &std::path::Path| Url::from_file_path(name).unwrap().to_string();
        let gone = url(&dir.join("gone.pdf"));
        let reopened = url(&dir.join("reopened.pdf"));
        let volume = "file:///Volumes/missing-synthetic-volume/book.pdf";
        let stale_root = "file:///Volumes/book.pdf";
        let missing_folder = url(&dir.join("moved/book.pdf"));
        let all = [
            url(&kept),
            gone.clone(),
            reopened.clone(),
            volume.into(),
            stale_root.into(),
            missing_folder.clone(),
        ];
        // Pruning waits until recovery is open and never runs inside a flush.
        s.prune_tick();
        assert!(matches!(s.prune, Prune::Idle));
        for (i, u) in all.iter().enumerate() {
            assert!(s.queue_pdf(u, position(i as u64)));
        }
        s.flush_pdf().unwrap();
        assert_eq!(s.saved_pdf(&gone), Some(position(1)));
        s.prune_tick();
        assert!(matches!(s.prune, Prune::Running { .. }));
        // Saved after the check started: newer than its answer, so it stays.
        assert!(s.queue_pdf(&reopened, position(9)));
        s.flush_pdf().unwrap();
        for _ in 0..200 {
            s.prune_tick();
            if matches!(s.prune, Prune::Done) {
                break;
            }
            std::thread::sleep(std::time::Duration::from_millis(10));
        }
        assert!(matches!(s.prune, Prune::Done));
        assert_eq!(s.saved_pdf(&gone), None);
        assert_eq!(s.saved_pdf(&reopened), Some(position(9)));
        for kept in [url(&kept), volume.into(), stale_root.into(), missing_folder] {
            assert!(s.saved_pdf(&kept).is_some(), "{kept}");
        }
    }

    #[test]
    fn failed_writes_retry_with_backoff_and_stop_once_saved() {
        let mut s = Services::new(true);
        let url = "file:///tmp/retry.pdf";
        assert!(s.queue_pdf(url, position(1)));
        s.flush_pdf().unwrap();
        let path = s.dir.as_ref().unwrap().join("live.enc");
        let good = std::fs::read(&path).unwrap();
        std::fs::write(&path, b"CRF1 unreadable synthetic data").unwrap();
        assert!(s.queue_pdf(url, position(2)));
        let start = s.start.elapsed();
        let secs = std::time::Duration::from_secs;
        assert!(s.flush_pdf().is_err());
        assert!(!s.retry_due_at(start));
        assert!(s.retry_due_at(start + secs(6)));
        assert!(s.flush_pdf().is_err());
        // The second failure waits twice as long.
        assert!(!s.retry_due_at(start + secs(8)));
        assert!(s.retry_due_at(start + secs(11)));
        for _ in 0..10 {
            assert!(s.flush_pdf().is_err());
        }
        assert!(!s.retry_due_at(start + secs(299)));
        assert!(s.retry_due_at(start + secs(301)));
        // Repaired: the retry writes, and nothing further is due.
        std::fs::write(&path, good).unwrap();
        s.flush_pdf().unwrap();
        assert_eq!(s.saved_pdf(url), Some(position(2)));
        assert!(!s.retry_due_at(start + secs(10_000)));
    }

    #[test]
    fn pressure_releases_hidden_idle_pages_early_but_never_visible_ones() {
        let mut s = Services::new(true);
        let mut tabs = tabs::Tabs::default();
        tabs.command(contracts::Command::NewWindow);
        tabs.command(contracts::Command::NewTab(tabs.windows()[0].id));
        let mut windows = tabs.windows();
        for t in &mut windows[0].tabs {
            t.state = PageState::Ready;
        }
        let hidden = windows[0]
            .tabs
            .iter()
            .find(|t| Some(t.id) != windows[0].selected)
            .map(|t| PageKey {
                tab: t.id,
                load: t.load,
            })
            .unwrap();
        s.observe_activity(&windows, |_| Activity::default());
        let soon = std::time::Duration::from_secs(11);
        assert_eq!(s.urgent_candidate(soon, &[]), None);
        assert!(!s.releasable(&hidden, false));
        s.pressure(Pressure::Critical);
        assert_eq!(s.urgent_candidate(soon, &[]), Some(hidden.clone()));
        // Rate limited: the next one waits for the 5 s interval.
        assert_eq!(s.urgent_candidate(soon, &[]), None);
        s.pressure(Pressure::Normal);
        assert!(!s.releasable(&hidden, false));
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
        assert!(s.last_summary().unwrap().is_none());
        s.save_last(tabs.windows()).unwrap();
        assert_eq!(s.last_summary().unwrap(), Some((1, 1)));
        assert!(s.restore().is_err());
        let bytes = std::fs::read(s.dir.as_ref().unwrap().join(LAST_SESSION)).unwrap();
        assert!(!bytes.windows(11).any(|b| b == b"example.org"));
        let restored = s.restore_last().unwrap();
        assert!(s.last_summary().unwrap().is_some());
        s.forget_last().unwrap();
        assert_eq!(restored.len(), 1);
        assert_eq!(restored[0].id, w);
        assert_ne!(restored[0].id, empty);
        assert_eq!(restored[0].selected, Some(first));
        assert!(restored[0].groups.is_empty());
        assert_eq!(restored[0].tabs[0].url, "https://example.org/a");
        assert_eq!(restored[0].tabs[0].state, PageState::Unloaded);
        assert!(s.last_summary().unwrap().is_none() && s.restore_last().is_err());
        // An unanswered launch prompt keeps the session through a quit.
        s.save_last(tabs.windows()).unwrap();
        s.hold_last(true);
        s.save_last(vec![]).unwrap();
        assert_eq!(s.last_summary().unwrap(), Some((1, 1)));
        s.forget_last().unwrap();
        // Nothing restorable removes an older quit session.
        s.save_last(tabs.windows()).unwrap();
        s.save_last(vec![]).unwrap();
        assert!(s.last_summary().unwrap().is_none());
        s.forget_last().unwrap();
    }

    #[test]
    fn inaccessible_last_session_survives_quit_until_explicit_discard() {
        let s = Services::new(true);
        let dir = s.dir.clone().unwrap();
        let last = dir.join(LAST_SESSION);
        let mut tabs = tabs::Tabs::default();
        tabs.command(contracts::Command::NewWindow);
        s.save_last(tabs.windows()).unwrap();
        let original = fs::read(&last).unwrap();
        // Simulate a temporarily unreadable snapshot without touching Keychain.
        let unreadable = b"unreadable snapshot";
        fs::write(&last, unreadable).unwrap();
        assert!(other_keyed_work(&dir.join("windows.enc"), "windows.enc").unwrap());
        assert!(s.last_summary().is_err());
        assert!(s.save_last(tabs.windows()).is_err());
        assert!(s.save_last(vec![]).is_err());
        assert_eq!(fs::read(&last).unwrap(), unreadable);
        s.hold_last(true);
        assert!(s.restore_last().is_err());
        fs::write(&last, &original).unwrap();
        s.save_last(vec![]).unwrap();
        assert_eq!(fs::read(&last).unwrap(), original);
        assert_eq!(s.restore_last().unwrap().len(), 1);
        s.forget_last().unwrap();
        assert!(!last.exists());
        assert!(!other_keyed_work(&dir.join("windows.enc"), "windows.enc").unwrap());
    }
}
