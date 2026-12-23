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
/// Untouched script pages are released under memory pressure only after
/// they have been hidden this long, as Chrome protects recently hidden tabs
/// from urgent discards (`kNonVisiblePagesUrgentProtectionTime`).
pub const UNTOUCHED_URGENT_MIN: Duration = Duration::from_secs(600);
/// Memory Saver: untouched script pages are released without memory
/// pressure once hidden this long. Chrome's Memory Saver waits 2 to 6 hours;
/// this browser trades the reload on return for a smaller footprint sooner.
pub const UNTOUCHED_IDLE_THRESHOLD: Option<Duration> = Some(Duration::from_secs(600));
/// After an untouched page is offered for release without pressure, the next
/// offer waits this long, doubling each time up to `UNTOUCHED_RETRY_MAX`, so
/// a page that stays loaded is not probed on every tick. Showing the tab or
/// loading a new page starts over.
pub const UNTOUCHED_RETRY_FIRST: Duration = Duration::from_secs(120);
pub const UNTOUCHED_RETRY_MAX: Duration = Duration::from_secs(1800);
/// At most this many untouched pages are probed per idle tick, so many tabs
/// due at once do not all wake their web processes in the same tick.
pub const UNTOUCHED_OFFERS_PER_TICK: usize = 2;
/// An untouched page stays loaded this long after it was last seen playing,
/// like Chrome's `kTabAudioProtectionTime`.
pub const AUDIO_GRACE: Duration = Duration::from_secs(60);

/// Bits reported by the native web probe. Each bit other than `ANSWERED`
/// and `PASSIVE` is a reason to keep the page, after Chromium's
/// `CannotDiscardReason`.
pub mod signal {
    /// The probe completed. Without it nothing is known and the page stays.
    pub const ANSWERED: u32 = 1 << 0;
    /// The passive-page check passed: no script, form, media or frame ever.
    pub const PASSIVE: u32 = 1 << 1;
    /// A trusted edit in any frame: beforeinput, input, change, paste, drop,
    /// cut, submit or composition.
    pub const INPUT: u32 = 1 << 2;
    /// A trusted key press other than scrolling, navigation or a shortcut.
    pub const KEYS: u32 = 1 << 3;
    /// A trusted click inside a subframe, whose state cannot be inspected.
    pub const FRAME_CLICK: u32 = 1 << 4;
    /// An editable element or a frame has focus.
    pub const FOCUS: u32 = 1 << 5;
    /// A form field differs from its default value, or files were chosen.
    pub const EDITED: u32 = 1 << 6;
    /// Media or Web Audio is playing or played within `AUDIO_GRACE`.
    pub const MEDIA: u32 = 1 << 7;
    /// Camera or microphone capture.
    pub const CAPTURE: u32 = 1 << 8;
    /// A download or upload this page started is unfinished.
    pub const TRANSFER: u32 = 1 << 9;
    /// A beforeunload handler asks to keep the page.
    pub const BEFOREUNLOAD: u32 = 1 << 10;
    pub const FULLSCREEN: u32 = 1 << 11;
    pub const PICTURE_IN_PICTURE: u32 = 1 << 12;
    /// A window.open child or opener that still references the other page.
    pub const RELATED: u32 = 1 << 13;
    /// The page cannot be restored as it is: a selection, design mode, a
    /// scrolled inner element, an unfinished load, a changed address, a
    /// document other than HTML or plain text (such as a PDF, which scrolls
    /// inside WebKit) or non-empty `sessionStorage` in any frame.
    pub const UNRESTORABLE: u32 = 1 << 14;
    /// A trusted click in any frame that neither followed a link nor changed
    /// the page's address within a second. It may have started a timer or
    /// changed a counter that only memory holds.
    pub const CLICK: u32 = 1 << 15;
    /// Every bit this version understands. Any other bit keeps the page.
    pub const KNOWN: u32 = (1 << 16) - 1;
}

/// Which rules made a web page releasable.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ReleaseClass {
    /// No script, form, media or frame ever. Released after `IDLE_THRESHOLD`.
    Passive,
    /// Scripts allowed, but no signal that could hold work or playback.
    /// Released after `UNTOUCHED_IDLE_THRESHOLD` (Memory Saver), or under
    /// memory pressure after `UNTOUCHED_URGENT_MIN`.
    Untouched,
}

/// One probe's answer. A missing answer or an unknown bit keeps the page.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Signals(pub u32);

impl Signals {
    pub fn class(self) -> Option<ReleaseClass> {
        let Self(bits) = self;
        let keep = signal::KNOWN & !(signal::ANSWERED | signal::PASSIVE);
        if bits & signal::ANSWERED == 0 || bits & !signal::KNOWN != 0 || bits & keep != 0 {
            return None;
        }
        Some(if bits & signal::PASSIVE != 0 {
            ReleaseClass::Passive
        } else {
            ReleaseClass::Untouched
        })
    }
    /// An untouched page whose only veto is a `beforeunload` handler. The
    /// host may ask the page, as the last step of a release, whether it would
    /// show the leave-page warning, and release it as untouched if not.
    pub fn askable(self) -> bool {
        self.0 & signal::BEFOREUNLOAD != 0
            && Signals(self.0 & !signal::BEFOREUNLOAD).class() == Some(ReleaseClass::Untouched)
    }
}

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
    // Last observation that reported playback, for `AUDIO_GRACE`.
    audible_at: Option<Duration>,
    // Idle offers of this hidden page as untouched, and when the next may come.
    offers: u32,
    next_offer: Duration,
}

/// One entry per tab. B must forget the old page on navigation or close and
/// discard stale engine events before forwarding observations.
#[derive(Debug)]
pub struct MemoryPolicy {
    pages: HashMap<TabId, Entry>,
    pressure: Pressure,
    urgent_due: Option<Duration>,
    tried: HashSet<PageKey>,
    // Offered before the untouched wait was over. Offered once more, as an
    // untouched page, when it is.
    early: HashSet<PageKey>,
    untouched_idle: Option<Duration>,
}

impl Default for MemoryPolicy {
    fn default() -> Self {
        Self {
            pages: HashMap::new(),
            pressure: Pressure::Normal,
            urgent_due: None,
            tried: HashSet::new(),
            early: HashSet::new(),
            untouched_idle: UNTOUCHED_IDLE_THRESHOLD,
        }
    }
}

impl MemoryPolicy {
    pub fn new() -> Self {
        Self::default()
    }

    /// Override `UNTOUCHED_IDLE_THRESHOLD`, for tests and experiments.
    pub fn set_untouched_idle(&mut self, threshold: Option<Duration>) {
        self.untouched_idle = threshold;
    }

    // How long this exact page has been hidden and idle, outside the audio
    // grace period. None for visible, busy, unknown or replaced pages.
    fn untouched_hidden(&self, page: &PageKey, now: Duration) -> Option<Duration> {
        let entry = self.pages.get(&page.tab)?;
        if entry.page != *page
            || entry.busy
            || entry
                .audible_at
                .is_some_and(|at| now.saturating_sub(at) <= AUDIO_GRACE)
        {
            return None;
        }
        now.checked_sub(entry.away_since?)
    }

    /// Whether the urgent release now being offered may treat this page as
    /// an untouched script page: pressure lasts and the page has been hidden
    /// longer than both the pressure wait and `UNTOUCHED_URGENT_MIN`.
    pub fn untouched_urgent_due(&self, page: &PageKey, now: Duration) -> bool {
        self.pressure != Pressure::Normal
            && self
                .untouched_hidden(page, now)
                .is_some_and(|hidden| hidden > self.pressure.threshold().max(UNTOUCHED_URGENT_MIN))
    }

    /// Whether a normal idle release may treat this page as untouched: it has
    /// been hidden longer than `UNTOUCHED_IDLE_THRESHOLD`, at any pressure.
    pub fn untouched_idle_due(&self, page: &PageKey, now: Duration) -> bool {
        self.untouched_idle.is_some_and(|threshold| {
            self.untouched_hidden(page, now)
                .is_some_and(|hidden| hidden > threshold)
        })
    }

    /// Whether the idle sweep should probe this page as untouched now. Like
    /// `untouched_idle_due`, but each yes pushes the next one back, from
    /// `UNTOUCHED_RETRY_FIRST` doubling to `UNTOUCHED_RETRY_MAX`. Use
    /// `untouched_due` to recheck the answer, which this does not delay.
    pub fn untouched_idle_offer(&mut self, page: &PageKey, now: Duration) -> bool {
        if !self.untouched_idle_due(page, now) {
            return false;
        }
        let Some(entry) = self.pages.get_mut(&page.tab) else {
            return false;
        };
        if now < entry.next_offer {
            return false;
        }
        let wait = UNTOUCHED_RETRY_FIRST
            .saturating_mul(1 << entry.offers.min(16))
            .min(UNTOUCHED_RETRY_MAX);
        entry.offers = entry.offers.saturating_add(1);
        entry.next_offer = now + wait;
        true
    }

    /// Whether an untouched page may still be released when its probe
    /// returns. Pressure may have ended in the meantime.
    pub fn untouched_due(&self, page: &PageKey, now: Duration) -> bool {
        self.untouched_urgent_due(page, now) || self.untouched_idle_due(page, now)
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
            self.early.clear();
        } else {
            self.urgent_due = Some(now);
        }
    }

    /// At most one page per pressure event, then one per `URGENT_INTERVAL`
    /// while pressure lasts. The longest hidden eligible page comes first.
    /// Each page is offered once per episode, so a page that cannot be
    /// released does not block the next one. A page offered before
    /// `untouched_urgent_due` is offered once more when it becomes due, so it
    /// still gets its untouched check. `exclude` lists pages the caller is
    /// already releasing through `candidates`.
    pub fn urgent_candidate(&mut self, now: Duration, exclude: &[PageKey]) -> Option<PageKey> {
        if self.pressure == Pressure::Normal || self.urgent_due.is_none_or(|due| now < due) {
            return None;
        }
        let page = self
            .candidates_after(now, self.pressure.threshold())
            .into_iter()
            .find(|page| {
                !self.tried.contains(page)
                    && !exclude.contains(page)
                    && !(self.early.contains(page) && !self.untouched_urgent_due(page, now))
            })?;
        if self.untouched_urgent_due(&page, now) {
            self.tried.insert(page.clone());
        } else {
            self.early.insert(page.clone());
        }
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
        let fresh = || Entry {
            page: page.clone(),
            away_since: None,
            busy: false,
            audible_at: None,
            offers: 0,
            next_offer: Duration::ZERO,
        };
        let entry = self.pages.entry(page.tab).or_insert_with(fresh);
        if entry.page != *page {
            *entry = fresh();
        }
        if activity.playing {
            entry.audible_at = Some(now);
        }
        if visible {
            entry.away_since = None;
            entry.offers = 0;
            entry.next_offer = Duration::ZERO;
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
        self.early.remove(page);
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
