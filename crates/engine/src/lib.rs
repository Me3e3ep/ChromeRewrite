//! Page lifecycle and private-backend boundary. Native UI work must run on the main thread.
use contracts::{Activity, Revision, TabId};
pub use contracts::{EngineEvent, PageKey, PageRequest};
use std::collections::HashMap;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Checkpoint {
    pub url: String,
    pub revision: Revision,
    pub pdf: Option<PdfPosition>,
    /// Backend-certified recovery data, including any supported unsaved edits.
    pub recovery: Vec<u8>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PdfPosition {
    pub page: usize,
    pub scale_milli: u32,
}

struct Page {
    key: PageKey,
    url: String,
    revision: Revision,
    activity: Activity,
    visible: bool,
    pdf: Option<PdfPosition>,
    saved: Option<Revision>,
}

/// Backend operations complete synchronously on the owning UI thread. A successful
/// close means the native page has been detached and its owned handle released.
pub trait Backend {
    fn open(&mut self, key: &PageKey, url: &str) -> Result<(), String>;
    fn close(&mut self, key: &PageKey) -> Result<(), String>;
    /// Load a typed address into the live page, re-keyed from `from` to `to`.
    /// Backends that can keep the view keep its back/forward history.
    fn navigate(&mut self, from: &PageKey, to: &PageKey, url: &str) -> Result<(), String> {
        self.close(from)?;
        self.open(to, url)
    }
    /// Return None when edits cannot be reliably captured or ruled out.
    /// An empty payload explicitly certifies there are no unsaved edits.
    fn capture(&self, _key: &PageKey, _revision: Revision) -> Option<Vec<u8>> {
        None
    }
}

pub struct Engine<B> {
    backend: B,
    pages: HashMap<TabId, Page>,
}

impl<B: Backend> Engine<B> {
    pub fn new(backend: B) -> Self {
        Self {
            backend,
            pages: HashMap::new(),
        }
    }

    pub fn request(&mut self, request: PageRequest) -> Option<EngineEvent> {
        match request {
            PageRequest::Open(key, url) => {
                if self.pages.contains_key(&key.tab) {
                    return Some(EngineEvent::Failed(key, "tab already loaded".into()));
                }
                if let Err(error) = self.backend.open(&key, &url) {
                    return Some(EngineEvent::Failed(key, error));
                }
                self.pages.insert(
                    key.tab,
                    Page {
                        key,
                        url,
                        revision: Revision(0),
                        activity: Activity::default(),
                        visible: true,
                        pdf: None,
                        saved: None,
                    },
                );
                None
            }
            PageRequest::Navigate(from, to, url) => {
                let Some(page) = self.pages.get_mut(&from.tab) else {
                    // The handle is already gone, for example after a release
                    // B did not accept. Open a fresh page instead.
                    return self.request(PageRequest::Open(to, url));
                };
                if page.key != from || to.tab != from.tab {
                    return Some(EngineEvent::Failed(to, "stale page handle".into()));
                }
                if let Err(error) = self.backend.navigate(&from, &to, &url) {
                    self.pages.remove(&from.tab);
                    return Some(EngineEvent::Failed(to, error));
                }
                *page = Page {
                    key: to,
                    url,
                    revision: Revision(0),
                    activity: Activity::default(),
                    visible: page.visible,
                    pdf: None,
                    saved: None,
                };
                None
            }
            PageRequest::Close(key) => self.remove(key, None),
            PageRequest::Release(key, revision) => self.remove(key, Some(revision)),
            PageRequest::Save(_, _) => None,
        }
    }

    fn remove(&mut self, key: PageKey, revision: Option<Revision>) -> Option<EngineEvent> {
        let page = self.pages.get(&key.tab)?;
        if page.key != key {
            return None;
        }
        if let Some(revision) = revision {
            if page.visible
                || page.activity.busy()
                || page.revision != revision
                || page.saved != Some(revision)
            {
                return None;
            }
        }
        if self.backend.close(&key).is_err() {
            return None;
        }
        self.pages.remove(&key.tab);
        Some(EngineEvent::Released(key))
    }

    pub fn checkpoint(&self, key: &PageKey, revision: Revision) -> Option<Checkpoint> {
        let page = self.pages.get(&key.tab)?;
        if page.key != *key || page.revision != revision {
            return None;
        }
        Some(Checkpoint {
            url: page.url.clone(),
            revision,
            pdf: page.pdf.clone(),
            recovery: self.backend.capture(key, revision)?,
        })
    }

    /// Call only after the checkpoint for this exact revision is durably saved.
    pub fn confirm_saved(&mut self, key: &PageKey, revision: Revision) -> bool {
        if self.checkpoint(key, revision).is_none() {
            return false;
        }
        let page = self.pages.get_mut(&key.tab).unwrap();
        page.saved = Some(revision);
        true
    }

    /// Deliver every returned event in order to Tabs. A revision change
    /// invalidates any earlier durable save.
    pub fn observe(
        &mut self,
        key: &PageKey,
        visible: bool,
        activity: Activity,
        revision: Revision,
        pdf: Option<PdfPosition>,
    ) -> Vec<EngineEvent> {
        let Some(page) = self.pages.get_mut(&key.tab) else {
            return vec![];
        };
        if page.key != *key || revision < page.revision {
            return vec![];
        }
        let mut events = Vec::new();
        if revision != page.revision {
            page.saved = None;
            events.push(EngineEvent::Edited(key.clone(), revision));
        }
        page.visible = visible;
        page.activity = activity.clone();
        page.revision = revision;
        page.pdf = pdf;
        events.push(EngineEvent::Activity(key.clone(), activity));
        events
    }

    pub fn committed(&mut self, key: &PageKey, url: String, title: String) -> Option<EngineEvent> {
        let page = self.pages.get_mut(&key.tab)?;
        if page.key != *key {
            return None;
        }
        page.url = url.clone();
        Some(EngineEvent::Committed(key.clone(), url, title))
    }

    pub fn failed(&self, key: &PageKey, reason: String) -> Option<EngineEvent> {
        let page = self.pages.get(&key.tab)?;
        (page.key == *key).then_some(EngineEvent::Failed(key.clone(), reason))
    }
}
