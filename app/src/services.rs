//! Local profile and service boundaries for the live macOS browser.
use benchmarks::{Measurement, MetricsSink, Recorder};
use blocking::RuleSet;
use contracts::{
    services::{History, IdlePolicy},
    Activity, PageKey, PageState, Visit, WindowSnapshot,
};
use library::{Bookmark, Library};
use memory::MemoryPolicy;
use recovery::{KeyProvider, RecoveryStore};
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

struct SessionKey(Zeroizing<[u8; 32]>);
impl KeyProvider for SessionKey {
    fn key(&self) -> Result<Zeroizing<[u8; 32]>, recovery::Error> {
        Ok(self.0.clone())
    }
}

pub struct Services {
    dir: Option<PathBuf>,
    smoke: bool,
    db: Option<Library>,
    policy: MemoryPolicy,
    seen: HashSet<PageKey>,
    start: Instant,
    metrics: Recorder,
    filter_bytes: u64,
}

fn folder(b: &Bookmark) -> Value {
    match &b.url {
        Some(url) => json!({"title":b.title,"url":url}),
        None => {
            json!({"title":b.title,"children":b.children.iter().map(folder).collect::<Vec<_>>()})
        }
    }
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
            db,
            policy: MemoryPolicy::new(),
            seen: HashSet::new(),
            start: Instant::now(),
            metrics: Recorder::default(),
            filter_bytes: 0,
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
    pub fn bookmark(&mut self, url: &str, title: &str) -> Result<(), &'static str> {
        let url = safe_url(url).ok_or("Open a website or PDF first.")?;
        self.db
            .as_mut()
            .ok_or("Library unavailable.")?
            .add_bookmark(None, title, Some(url.as_str()))
            .map_err(|_| "Bookmark could not be saved.")?;
        Ok(())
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
    fn session(&self, create: bool) -> Result<RecoveryStore<SessionKey>, &'static str> {
        let path = self
            .dir
            .as_ref()
            .ok_or("Private profile unavailable.")?
            .join("windows.enc");
        let exists = path
            .try_exists()
            .map_err(|_| "Could not check saved session.")?;
        if !create && !exists {
            return Err("No saved session yet.");
        }
        let mut key = Zeroizing::new([0; 32]);
        if !self.smoke {
            identity::keychain::session_key(create && !exists, &mut key)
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
        self.session(true)?
            .save_windows(&windows)
            .map_err(|_| "Unable to save the session.")
    }
    pub fn restore(&self) -> Result<Vec<WindowSnapshot>, &'static str> {
        let windows = self
            .session(false)?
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
    pub fn observe(&mut self, windows: &[WindowSnapshot]) {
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
                // Measure background time only. Pending native activity and draft
                // verification, an idle candidate is never permission to release.
                self.policy
                    .observe(now, &key, w.selected == Some(t.id), &Activity::default());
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
        format!("Loaded tabs: {loaded}\nUnloaded tabs: {unloaded}\nBackground over 5 minutes: {}\nRule string payload: {} bytes\nAutomatic release is off.",self.policy.candidates(now).len(),self.filter_bytes)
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
        s.observe(&windows);
        assert!(s.diagnostics(&windows).contains("Loaded tabs: 1"));
    }
}
