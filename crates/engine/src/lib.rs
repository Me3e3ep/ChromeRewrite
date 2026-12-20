//! Page lifecycle and private-backend boundary. Native UI work must run on the main thread.
use contracts::{Activity, Revision, TabId};
pub use contracts::{EngineEvent, PageKey, PageRequest};
use std::collections::HashMap;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Checkpoint {
    pub url: String,
    pub revision: Revision,
    pub pdf: Option<PdfPosition>,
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
}

/// Backend operations complete synchronously on the owning UI thread. A successful
/// close means the native page has been detached and its owned handle released.
pub trait Backend {
    fn open(&mut self, key: &PageKey, url: &str) -> Result<(), String>;
    fn close(&mut self, key: &PageKey) -> Result<(), String>;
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
                    },
                );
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
            if page.visible || page.activity.busy() || page.revision != revision {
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
        })
    }

    pub fn observe(
        &mut self,
        key: &PageKey,
        visible: bool,
        activity: Activity,
        revision: Revision,
        pdf: Option<PdfPosition>,
    ) -> Option<EngineEvent> {
        let page = self.pages.get_mut(&key.tab)?;
        if page.key != *key || revision < page.revision {
            return None;
        }
        page.visible = visible;
        page.activity = activity.clone();
        page.revision = revision;
        page.pdf = pdf;
        Some(EngineEvent::Activity(key.clone(), activity))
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
