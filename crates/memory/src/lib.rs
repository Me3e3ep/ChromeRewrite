//! Background tab eligibility. Observations must come from B's current page state.
//! Candidates are advisory; B must revalidate before save and conditional release.

pub use contracts::services::IdlePolicy;
use contracts::{Activity, PageKey, TabId};
use std::collections::{HashMap, HashSet};
use std::time::Duration;

pub const IDLE_THRESHOLD: Duration = Duration::from_secs(300);
/// While memory pressure lasts, release at most one more page this often.
/// Chrome's urgent discarding on macOS uses the same 5 s cadence.
pub const URGENT_INTERVAL: Duration = Duration::from_secs(5);

/// The system memory-pressure level, as reported by a dispatch source.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub enum Pressure {
    #[default]
    Normal,
    Warn,
    Critical,
}

impl Pressure {
    pub fn parse(level: &str) -> Option<Self> {
        match level {
            "normal" => Some(Self::Normal),
            "warn" => Some(Self::Warn),
            "critical" => Some(Self::Critical),
            _ => None,
        }
    }

    /// How long a page must be hidden and idle before it may be released at
    /// this level. Pressure shortens only the wait; every other check stays.
    pub fn threshold(self) -> Duration {
        match self {
            Self::Normal => IDLE_THRESHOLD,
            Self::Warn => Duration::from_secs(60),
            Self::Critical => Duration::from_secs(10),
        }
    }
}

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
    pressure: Pressure,
    urgent_due: Option<Duration>,
    tried: HashSet<PageKey>,
}

impl MemoryPolicy {
    pub fn new() -> Self {
        Self::default()
    }

    /// Idle, hidden pages away for strictly longer than `threshold`, longest
    /// hidden first. Busy and visible pages never qualify.
    pub fn candidates_after(&self, now: Duration, threshold: Duration) -> Vec<PageKey> {
        let mut pages: Vec<_> = self
            .pages
            .values()
            .filter(|entry| !entry.busy)
            .filter_map(|entry| {
                let since = entry.away_since?;
                (now.checked_sub(since)? > threshold).then(|| (since, entry.page.clone()))
            })
            .collect();
        pages.sort_by_key(|(since, page)| (*since, page.tab));
        pages.into_iter().map(|(_, page)| page).collect()
    }

    pub fn pressure(&self) -> Pressure {
        self.pressure
    }

    /// Record a pressure event. Each Warn or Critical event allows one urgent
    /// release right away. Normal ends the episode.
    pub fn set_pressure(&mut self, level: Pressure, now: Duration) {
        self.pressure = level;
        if level == Pressure::Normal {
            self.urgent_due = None;
            self.tried.clear();
        } else {
            self.urgent_due = Some(now);
        }
    }

    /// At most one page per pressure event, then one per `URGENT_INTERVAL`
    /// while pressure lasts. The longest hidden eligible page comes first.
    /// Each page is offered once per episode, so a page that cannot be
    /// released does not block the next one. `exclude` lists pages the
    /// caller is already releasing through `candidates`.
    pub fn urgent_candidate(&mut self, now: Duration, exclude: &[PageKey]) -> Option<PageKey> {
        if self.pressure == Pressure::Normal || self.urgent_due.is_none_or(|due| now < due) {
            return None;
        }
        let page = self
            .candidates_after(now, self.pressure.threshold())
            .into_iter()
            .find(|page| !self.tried.contains(page) && !exclude.contains(page))?;
        self.tried.insert(page.clone());
        self.urgent_due = Some(now + URGENT_INTERVAL);
        Some(page)
    }

    /// The caller found the last urgent candidate cannot be released, for
    /// example a parked form PDF. Give the slot to the next candidate now.
    pub fn urgent_refused(&mut self, now: Duration) {
        if self.pressure != Pressure::Normal {
            self.urgent_due = Some(now);
        }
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
        self.tried.remove(page);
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
