//! Encrypted, atomic recovery storage. The caller supplies verified engine identity.
use aes_gcm::{
    aead::{Aead, KeyInit},
    Aes256Gcm, Nonce,
};
use contracts::{
    services::CheckpointStore, Group, GroupId, LoadId, PageKey, PageState, Revision, SaveResult,
    TabId, TabSnapshot, WindowId, WindowSnapshot,
};
use rand::{rngs::OsRng, RngCore};
use serde::{Deserialize, Serialize};
use std::{
    collections::BTreeMap,
    fs::{self, OpenOptions},
    io::{self, Write},
    path::{Path, PathBuf},
};
use zeroize::Zeroizing;

const MAGIC: &[u8] = b"CRF1";
const MAX_BYTES: u64 = 64 * 1024 * 1024;

/// Implement with a persistent Keychain item. Missing or locked keys must return an error.
pub trait KeyProvider {
    fn key(&self) -> Result<Zeroizing<[u8; 32]>, Error>;
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Error {
    Io,
    KeyUnavailable,
    Authentication,
    Invalid,
    Unsupported,
    Identity,
    Stale,
    Random,
}

#[derive(Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct DraftIdentity {
    pub origin: String,
    pub account: String,
    pub conversation: String,
    pub field: String,
}

impl DraftIdentity {
    fn valid(&self) -> bool {
        self.origin.starts_with("https://")
            && self.origin.len() > 8
            && !self.origin[8..].contains(['/', '?', '#', '@', ' ', '\\'])
            && !self.account.is_empty()
            && !self.conversation.is_empty()
            && !self.field.is_empty()
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum FieldKind {
    SupportedDraft,
    Password,
    Payment,
    AuthenticationCode,
    Unsupported,
}

/// Only construct SupportedDraft after the engine verifies the editor and identity.
pub struct Draft {
    pub identity: DraftIdentity,
    pub kind: FieldKind,
    pub text: String,
}

#[derive(Clone, Serialize, Deserialize)]
struct Record {
    revision: u64,
    identity: DraftIdentity,
    text: String,
}

#[derive(Default, Serialize, Deserialize)]
struct Session {
    windows: Vec<WindowRecord>,
    pages: BTreeMap<String, Record>,
    #[serde(default)]
    navigation: BTreeMap<String, NavigationRecord>,
    #[serde(default)]
    discarded: BTreeMap<String, u64>,
    #[serde(default)]
    reading: BTreeMap<String, ReadingPosition>,
    #[serde(default)]
    composers: BTreeMap<String, String>,
    /// Save order of `reading` entries, for least-recently-saved eviction.
    /// Files written before the cap have no entries here and evict first.
    #[serde(default)]
    reading_seq: BTreeMap<String, u64>,
    #[serde(default)]
    reading_clock: u64,
}

/// PDFKit page coordinates, zero-based page number and the original file identity.
#[repr(C)]
#[derive(Clone, Copy, Default, Debug, PartialEq, Serialize, Deserialize)]
pub struct ReadingPosition {
    pub page: u64,
    pub x: f64,
    pub y: f64,
    pub zoom: f64,
    pub device: u64,
    pub inode: u64,
    pub size: u64,
    pub modified: i64,
    pub nanos: i64,
}

impl ReadingPosition {
    pub fn valid(&self) -> bool {
        self.zoom.is_finite()
            && self.zoom > 0.0
            && self.x.is_finite()
            && self.y.is_finite()
            && self.page <= u32::MAX as u64
            && self.size > 0
    }
}

/// Saved PDF positions kept in `live.enc`. Older entries are evicted
/// least recently saved first, so the file and every rewrite stay bounded.
pub const MAX_READING_ENTRIES: usize = 500;

/// Session history kept per checkpoint. Chrome keeps 50 entries per tab.
pub const MAX_HISTORY_ENTRIES: usize = 100;
/// WebKit reported about 1 KB for four short local entries.
pub const MAX_INTERACTION_BYTES: usize = 1024 * 1024;

/// Engine-owned navigation information. The adapter must exclude credentials.
/// `back` and `forward` list addresses oldest first. `interaction` is the
/// engine's opaque session history (WebKit `interactionState`). It can hold
/// per-entry form state, so it lives only in the encrypted, session-scoped store.
#[derive(Clone, Serialize, Deserialize, PartialEq)]
pub struct NavigationState {
    pub back: Vec<String>,
    pub current: String,
    pub forward: Vec<String>,
    pub scroll_x: f64,
    pub scroll_y: f64,
    pub zoom: f64,
    pub pdf_page: Option<u32>,
    #[serde(default, with = "hex_bytes", skip_serializing_if = "Option::is_none")]
    pub interaction: Option<Vec<u8>>,
}

impl NavigationState {
    pub fn valid(&self) -> bool {
        let address = |url: &String| !url.is_empty() && !url.chars().any(char::is_control);
        self.scroll_x.is_finite()
            && self.scroll_y.is_finite()
            && self.zoom.is_finite()
            && self.zoom > 0.0
            && address(&self.current)
            && self.back.len() + self.forward.len() < MAX_HISTORY_ENTRIES
            && self.back.iter().chain(&self.forward).all(address)
            && self
                .interaction
                .as_ref()
                .is_none_or(|data| !data.is_empty() && data.len() <= MAX_INTERACTION_BYTES)
    }
}

// Hex keeps the opaque blob compact inside the JSON payload.
mod hex_bytes {
    use serde::{de::Error, Deserialize, Deserializer, Serializer};

    pub fn serialize<S: Serializer>(data: &Option<Vec<u8>>, s: S) -> Result<S::Ok, S::Error> {
        match data {
            Some(bytes) => {
                let text: String = bytes.iter().map(|b| format!("{b:02x}")).collect();
                s.serialize_some(&text)
            }
            None => s.serialize_none(),
        }
    }

    pub fn deserialize<'de, D: Deserializer<'de>>(d: D) -> Result<Option<Vec<u8>>, D::Error> {
        let Some(text) = Option::<String>::deserialize(d)? else {
            return Ok(None);
        };
        if text.len() % 2 != 0 || !text.is_ascii() {
            return Err(D::Error::custom("invalid hex"));
        }
        (0..text.len())
            .step_by(2)
            .map(|i| u8::from_str_radix(&text[i..i + 2], 16).map_err(D::Error::custom))
            .collect::<Result<Vec<_>, _>>()
            .map(Some)
    }
}

#[derive(Serialize, Deserialize)]
struct NavigationRecord {
    revision: u64,
    #[serde(default)]
    sequence: Option<u64>,
    state: NavigationState,
}

#[derive(Serialize, Deserialize)]
struct WindowRecord {
    id: u64,
    selected: Option<u64>,
    groups: Vec<(u64, String, String)>,
    #[serde(default)]
    collapsed: Vec<u64>,
    tabs: Vec<TabRecord>,
}

#[derive(Serialize, Deserialize)]
struct TabRecord {
    id: u64,
    load: u64,
    url: String,
    title: String,
    group: Option<u64>,
    /// Absent in files written before tabs could be pinned.
    #[serde(default)]
    pinned: bool,
    state: u8,
    failure: Option<String>,
    revision: u64,
}

impl From<&WindowSnapshot> for WindowRecord {
    fn from(w: &WindowSnapshot) -> Self {
        Self {
            id: w.id.0,
            selected: w.selected.map(|x| x.0),
            collapsed: w
                .groups
                .iter()
                .filter(|g| g.collapsed)
                .map(|g| g.id.0)
                .collect(),
            groups: w
                .groups
                .iter()
                .map(|g| (g.id.0, g.name.clone(), g.color.clone()))
                .collect(),
            tabs: w
                .tabs
                .iter()
                .map(|t| {
                    let (state, failure) = match &t.state {
                        PageState::Loading => (0, None),
                        PageState::Ready => (1, None),
                        PageState::Failed(s) => (2, Some(s.clone())),
                        PageState::Unloaded => (3, None),
                    };
                    TabRecord {
                        id: t.id.0,
                        load: t.load.0,
                        url: t.url.clone(),
                        title: t.title.clone(),
                        group: t.group.map(|g| g.0),
                        pinned: t.pinned,
                        state,
                        failure,
                        revision: t.revision.0,
                    }
                })
                .collect(),
        }
    }
}

impl TryFrom<WindowRecord> for WindowSnapshot {
    type Error = Error;
    fn try_from(w: WindowRecord) -> Result<Self, Error> {
        let tabs = w
            .tabs
            .into_iter()
            .map(|t| {
                let state = match t.state {
                    0 => PageState::Loading,
                    1 => PageState::Ready,
                    2 => PageState::Failed(t.failure.ok_or(Error::Invalid)?),
                    3 => PageState::Unloaded,
                    _ => return Err(Error::Invalid),
                };
                Ok(TabSnapshot {
                    id: TabId(t.id),
                    load: LoadId(t.load),
                    url: t.url,
                    title: t.title,
                    group: t.group.map(GroupId),
                    pinned: t.pinned,
                    state,
                    revision: Revision(t.revision),
                })
            })
            .collect::<Result<Vec<_>, Error>>()?;
        Ok(Self {
            id: WindowId(w.id),
            selected: w.selected.map(TabId),
            tabs,
            groups: w
                .groups
                .into_iter()
                .map(|(id, name, color)| Group {
                    id: GroupId(id),
                    name,
                    color,
                    collapsed: w.collapsed.contains(&id),
                })
                .collect(),
        })
    }
}

fn page_index(page: &PageKey) -> String {
    format!("{}:{}", page.tab.0, page.load.0)
}

/// Single writer per file. The parent directory must be private and owned by the app.
pub struct RecoveryStore<K> {
    path: PathBuf,
    keys: K,
}

impl<K: KeyProvider> RecoveryStore<K> {
    pub fn new(path: impl Into<PathBuf>, keys: K) -> Self {
        Self {
            path: path.into(),
            keys,
        }
    }

    fn read(&self) -> Result<Session, Error> {
        let file = match fs::File::open(&self.path) {
            Ok(f) => f,
            Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(Session::default()),
            Err(_) => return Err(Error::Io),
        };
        if file.metadata().map_err(|_| Error::Io)?.len() > MAX_BYTES {
            return Err(Error::Invalid);
        }
        use std::io::Read;
        let mut bytes = Vec::new();
        file.take(MAX_BYTES + 1)
            .read_to_end(&mut bytes)
            .map_err(|_| Error::Io)?;
        if bytes.len() < 16 || bytes.len() as u64 > MAX_BYTES || &bytes[..4] != MAGIC {
            return Err(Error::Invalid);
        }
        let key = self.keys.key()?;
        let cipher = Aes256Gcm::new_from_slice(key.as_ref()).map_err(|_| Error::KeyUnavailable)?;
        let plain = Zeroizing::new(
            cipher
                .decrypt(
                    Nonce::from_slice(&bytes[4..16]),
                    aes_gcm::aead::Payload {
                        msg: &bytes[16..],
                        aad: MAGIC,
                    },
                )
                .map_err(|_| Error::Authentication)?,
        );
        serde_json::from_slice(&plain).map_err(|_| Error::Invalid)
    }

    fn write(&self, session: &Session) -> Result<(), Error> {
        let plain = Zeroizing::new(serde_json::to_vec(session).map_err(|_| Error::Invalid)?);
        if plain.len() as u64 > MAX_BYTES - 32 {
            return Err(Error::Invalid);
        }
        let key = self.keys.key()?;
        let cipher = Aes256Gcm::new_from_slice(key.as_ref()).map_err(|_| Error::KeyUnavailable)?;
        let mut nonce = [0u8; 12];
        OsRng
            .try_fill_bytes(&mut nonce)
            .map_err(|_| Error::Random)?;
        let encrypted = cipher
            .encrypt(
                Nonce::from_slice(&nonce),
                aes_gcm::aead::Payload {
                    msg: &plain,
                    aad: MAGIC,
                },
            )
            .map_err(|_| Error::Authentication)?;
        let parent = self
            .path
            .parent()
            .filter(|p| !p.as_os_str().is_empty())
            .unwrap_or(Path::new("."));
        let mut suffix = [0u8; 16];
        OsRng
            .try_fill_bytes(&mut suffix)
            .map_err(|_| Error::Random)?;
        let name: String = suffix.iter().map(|b| format!("{b:02x}")).collect();
        let temp = parent.join(format!(".recovery-{name}.tmp"));
        let result = (|| {
            let mut opts = OpenOptions::new();
            opts.write(true).create_new(true);
            #[cfg(unix)]
            {
                use std::os::unix::fs::OpenOptionsExt;
                opts.mode(0o600);
            }
            let mut f = opts.open(&temp).map_err(|_| Error::Io)?;
            f.write_all(MAGIC)
                .and_then(|_| f.write_all(&nonce))
                .and_then(|_| f.write_all(&encrypted))
                .and_then(|_| f.sync_all())
                .map_err(|_| Error::Io)?;
            fs::rename(&temp, &self.path).map_err(|_| Error::Io)?;
            fs::File::open(parent)
                .and_then(|f| f.sync_all())
                .map_err(|_| Error::Io)
        })();
        if result.is_err() {
            let _ = fs::remove_file(&temp);
        }
        result
    }

    pub fn save_windows(&mut self, windows: &[WindowSnapshot]) -> Result<(), Error> {
        let mut session = self.read()?;
        session.windows = windows.iter().map(WindowRecord::from).collect();
        self.write(&session)
    }

    pub fn save_reading(&mut self, url: &str, position: ReadingPosition) -> Result<(), Error> {
        self.save_readings(&[(url.into(), position)], |_| true)
    }

    /// Save several PDF positions with one decrypt and at most one atomic
    /// write. Nothing is written when every position is already stored and
    /// no entry was compacted. `keep` is asked about each stored entry that
    /// is not in this batch; returning false drops it, for example when its
    /// file no longer exists. One invalid entry rejects the whole batch.
    pub fn save_readings(
        &mut self,
        entries: &[(String, ReadingPosition)],
        mut keep: impl FnMut(&str) -> bool,
    ) -> Result<(), Error> {
        if entries
            .iter()
            .any(|(url, position)| !url.starts_with("file:///") || !position.valid())
        {
            return Err(Error::Invalid);
        }
        let mut session = self.read()?;
        let before = session.reading.len();
        session
            .reading
            .retain(|url, _| entries.iter().any(|(saved, _)| saved == url) || keep(url));
        let mut changed = session.reading.len() != before;
        for (url, position) in entries {
            if session.reading.get(url) != Some(position) {
                session.reading_clock += 1;
                session.reading.insert(url.clone(), *position);
                session
                    .reading_seq
                    .insert(url.clone(), session.reading_clock);
                changed = true;
            }
        }
        if session.reading.len() > MAX_READING_ENTRIES {
            let mut order: Vec<(u64, String)> = session
                .reading
                .keys()
                .map(|url| {
                    (
                        session.reading_seq.get(url).copied().unwrap_or(0),
                        url.clone(),
                    )
                })
                .collect();
            order.sort();
            for (_, url) in order
                .iter()
                .take(session.reading.len() - MAX_READING_ENTRIES)
            {
                session.reading.remove(url);
            }
            changed = true;
        }
        let seq = session.reading_seq.len();
        let reading = &session.reading;
        session
            .reading_seq
            .retain(|url, _| reading.contains_key(url));
        if !changed && session.reading_seq.len() == seq {
            return Ok(());
        }
        self.write(&session)
    }

    /// Every file URL with a saved position, for a caller that checks which
    /// files still exist away from the main thread.
    pub fn reading_urls(&self) -> Result<Vec<String>, Error> {
        Ok(self.read()?.reading.into_keys().collect())
    }

    pub fn reading(&self, url: &str) -> Result<Option<ReadingPosition>, Error> {
        Ok(self
            .read()?
            .reading
            .remove(url)
            .filter(ReadingPosition::valid))
    }

    // A document can be reopened with a different PageKey after a restart.
    // A composer backup is indexed by its full user-confirmed identity.
    fn composer_key(id: &DraftIdentity) -> Result<String, Error> {
        if !id.valid() {
            return Err(Error::Identity);
        }
        serde_json::to_string(id).map_err(|_| Error::Invalid)
    }

    pub fn update_composer(&mut self, draft: Draft) -> Result<(), Error> {
        if draft.kind != FieldKind::SupportedDraft {
            return Err(Error::Unsupported);
        }
        let key = Self::composer_key(&draft.identity)?;
        let mut session = self.read()?;
        if draft.text.is_empty() {
            session.composers.remove(&key);
        } else {
            session.composers.insert(key, draft.text);
        }
        self.write(&session)
    }

    /// Return a copy for local review only. Never inject it into an editor.
    pub fn review_composer(&self, id: &DraftIdentity) -> Result<Option<String>, Error> {
        Ok(self.read()?.composers.remove(&Self::composer_key(id)?))
    }

    pub fn restore_windows(&self) -> Result<Vec<WindowSnapshot>, Error> {
        self.read()?
            .windows
            .into_iter()
            .map(TryInto::try_into)
            .collect()
    }

    pub fn save_navigation(
        &mut self,
        page: &PageKey,
        revision: Revision,
        state: NavigationState,
    ) -> Result<(), Error> {
        self.save_navigation_inner(page, revision, None, state)
    }

    /// Use a monotonically increasing engine sequence to reject out-of-order
    /// navigation callbacks even when the draft revision is unchanged.
    pub fn save_navigation_sequenced(
        &mut self,
        page: &PageKey,
        revision: Revision,
        sequence: u64,
        state: NavigationState,
    ) -> Result<(), Error> {
        self.save_navigation_inner(page, revision, Some(sequence), state)
    }

    fn save_navigation_inner(
        &mut self,
        page: &PageKey,
        revision: Revision,
        sequence: Option<u64>,
        state: NavigationState,
    ) -> Result<(), Error> {
        if !state.valid() {
            return Err(Error::Invalid);
        }
        let mut session = self.read()?;
        let key = page_index(page);
        if let Some(old) = session.navigation.get(&key) {
            // Navigation can change without a draft edit. Reject older edit revisions.
            if revision.0 < old.revision
                || match (old.sequence, sequence) {
                    (Some(previous), Some(next)) => next <= previous,
                    (Some(_), None) => true,
                    _ => false,
                }
            {
                return Err(Error::Stale);
            }
        }
        session.navigation.insert(
            key,
            NavigationRecord {
                revision: revision.0,
                sequence,
                state,
            },
        );
        self.write(&session)
    }

    /// Remove only WebKit navigation checkpoints. Drafts, PDF positions and
    /// window snapshots are independent fields and survive the atomic rewrite.
    pub fn clear_navigation(&mut self) -> Result<(), Error> {
        let mut session = self.read()?;
        if session.navigation.is_empty() {
            return Ok(());
        }
        session.navigation.clear();
        self.write(&session)
    }

    pub fn restore_navigation(
        &self,
        page: &PageKey,
        revision: Revision,
    ) -> Result<Option<NavigationState>, Error> {
        Ok(self
            .read()?
            .navigation
            .remove(&page_index(page))
            .filter(|r| r.revision == revision.0 && r.state.valid())
            .map(|r| r.state))
    }

    pub fn offer_draft(
        &self,
        page: &PageKey,
        revision: Revision,
        identity: &DraftIdentity,
        current_text: &str,
    ) -> Result<Option<String>, Error> {
        if !identity.valid() {
            return Err(Error::Identity);
        }
        if !current_text.is_empty() {
            return Ok(None);
        }
        let session = self.read()?;
        Ok(session
            .pages
            .get(&page_index(page))
            .filter(|r| r.revision == revision.0 && r.identity == *identity)
            .map(|r| r.text.clone()))
    }

    /// Call on confirmed submission, discard or site-data removal.
    pub fn discard(&mut self, page: &PageKey) -> Result<(), Error> {
        let mut session = self.read()?;
        let key = page_index(page);
        if let Some(record) = session.pages.remove(&key) {
            let floor = session
                .discarded
                .entry(key.clone())
                .or_insert(record.revision);
            *floor = (*floor).max(record.revision);
        }
        session.navigation.remove(&key);
        self.write(&session)
    }

    pub fn save_draft(
        &mut self,
        page: &PageKey,
        revision: Revision,
        draft: Draft,
    ) -> Result<(), Error> {
        if draft.kind != FieldKind::SupportedDraft {
            return Err(Error::Unsupported);
        }
        if !draft.identity.valid() {
            return Err(Error::Identity);
        }
        let mut session = self.read()?;
        let key = page_index(page);
        if session
            .discarded
            .get(&key)
            .is_some_and(|floor| revision.0 <= *floor)
        {
            return Err(Error::Stale);
        }
        if let Some(old) = session.pages.get(&key) {
            if revision.0 < old.revision
                || (revision.0 == old.revision
                    && (old.identity != draft.identity || old.text != draft.text))
            {
                return Err(Error::Stale);
            }
        }
        session.pages.insert(
            key,
            Record {
                revision: revision.0,
                identity: draft.identity,
                text: draft.text,
            },
        );
        self.write(&session)
    }
}

impl<K: KeyProvider> CheckpointStore for RecoveryStore<K> {
    type Checkpoint = Draft;
    type Error = Error;
    fn save(&mut self, page: &PageKey, revision: Revision, data: Draft) -> SaveResult {
        match self.save_draft(page, revision, data) {
            Ok(()) => SaveResult::Saved(page.clone(), revision),
            Err(_) => SaveResult::Failed(page.clone()),
        }
    }
    // Restore needs verified live identity and an empty editor. Use offer_draft.
    fn restore(&self, _page: &PageKey, _revision: Revision) -> Result<Option<Draft>, Error> {
        Err(Error::Identity)
    }
}
