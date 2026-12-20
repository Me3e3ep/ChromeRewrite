//! Background tab eligibility. Observations must come from B's current page state.
//! Candidates are advisory; B must revalidate before save and conditional release.

pub use contracts::services::IdlePolicy;
use contracts::{Activity, PageKey, TabId};
use std::collections::HashMap;
use std::time::Duration;

pub const IDLE_THRESHOLD: Duration = Duration::from_secs(300);

#[derive(Debug)]
struct Entry {
    page: PageKey,
    away_since: Option<Duration>,
    busy: bool,
}

/// One entry per tab. B must forget the old page on navigation or close and
/// discard stale engine events before forwarding observations.
#[derive(Debug, Default)]
pub struct MemoryPolicy {
    pages: HashMap<TabId, Entry>,
}

impl MemoryPolicy {
    pub fn new() -> Self {
        Self::default()
    }
}

impl IdlePolicy for MemoryPolicy {
    fn observe(&mut self, now: Duration, page: &PageKey, visible: bool, activity: &Activity) {
        let entry = self.pages.entry(page.tab).or_insert_with(|| Entry {
            page: page.clone(),
            away_since: None,
            busy: false,
        });
        if entry.page != *page {
            *entry = Entry {
                page: page.clone(),
                away_since: None,
                busy: false,
            };
        }
        if visible {
            entry.away_since = None;
        } else {
            entry.away_since.get_or_insert(now);
        }
        entry.busy = activity.busy();
    }

    fn forget(&mut self, page: &PageKey) {
        if self
            .pages
            .get(&page.tab)
            .is_some_and(|entry| entry.page == *page)
        {
            self.pages.remove(&page.tab);
        }
    }

    fn candidates(&self, now: Duration) -> Vec<PageKey> {
        let mut pages: Vec<_> = self
            .pages
            .values()
            .filter(|entry| {
                !entry.busy
                    && entry
                        .away_since
                        .and_then(|since| now.checked_sub(since))
                        .is_some_and(|elapsed| elapsed > IDLE_THRESHOLD)
            })
            .map(|entry| entry.page.clone())
            .collect();
        pages.sort_by_key(|page| page.tab);
        pages
    }
}
