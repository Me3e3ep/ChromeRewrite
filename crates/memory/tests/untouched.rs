//! Untouched script pages: the probe's signal ledger and when it may apply.
use contracts::{Activity, LoadId, PageKey, TabId};
use memory::{
    signal, IdlePolicy, MemoryPolicy, Pressure, ReleaseClass, Signals, AUDIO_GRACE,
    UNTOUCHED_IDLE_THRESHOLD, UNTOUCHED_URGENT_MIN,
};
use std::time::Duration;

fn time(seconds: u64) -> Duration {
    Duration::from_secs(seconds)
}

fn page(tab: u64, load: u64) -> PageKey {
    PageKey {
        tab: TabId(tab),
        load: LoadId(load),
    }
}

const KEEPS: [u32; 13] = [
    signal::INPUT,
    signal::KEYS,
    signal::FRAME_CLICK,
    signal::FOCUS,
    signal::EDITED,
    signal::MEDIA,
    signal::CAPTURE,
    signal::TRANSFER,
    signal::BEFOREUNLOAD,
    signal::FULLSCREEN,
    signal::PICTURE_IN_PICTURE,
    signal::RELATED,
    signal::UNRESTORABLE,
];

#[test]
fn ledger_classes() {
    assert_eq!(
        Signals(signal::ANSWERED).class(),
        Some(ReleaseClass::Untouched)
    );
    assert_eq!(
        Signals(signal::ANSWERED | signal::PASSIVE).class(),
        Some(ReleaseClass::Passive)
    );
    // No answer, an empty answer or a passive claim without an answer.
    for bits in [0, signal::PASSIVE] {
        assert_eq!(Signals(bits).class(), None, "{bits:#x}");
    }
}

#[test]
fn every_signal_keeps_the_page() {
    assert_eq!(
        KEEPS
            .iter()
            .fold(signal::ANSWERED | signal::PASSIVE, |a, b| a | b),
        signal::KNOWN
    );
    for keep in KEEPS {
        for base in [signal::ANSWERED, signal::ANSWERED | signal::PASSIVE] {
            assert_eq!(Signals(base | keep).class(), None, "{keep:#x}");
        }
    }
}

#[test]
fn unknown_bits_keep_the_page() {
    for bit in 15..32 {
        assert_eq!(Signals(signal::ANSWERED | 1 << bit).class(), None);
    }
}

#[test]
fn proactive_release_is_off_by_default() {
    assert_eq!(UNTOUCHED_IDLE_THRESHOLD, None);
    let mut policy = MemoryPolicy::new();
    let p = page(1, 1);
    policy.observe(time(0), &p, false, &Activity::default());
    assert!(!policy.untouched_idle_due(&p, time(1_000_000)));
    assert!(!policy.untouched_due(&p, time(1_000_000)));
    // The passive five-minute rule is unchanged.
    assert_eq!(policy.candidates(time(301)), vec![p]);
}

#[test]
fn proactive_threshold_when_configured() {
    let mut policy = MemoryPolicy::new();
    policy.set_untouched_idle(Some(time(4 * 3600)));
    let p = page(1, 1);
    policy.observe(time(100), &p, false, &Activity::default());
    assert!(!policy.untouched_idle_due(&p, time(100 + 4 * 3600)));
    assert!(policy.untouched_idle_due(&p, time(101 + 4 * 3600)));
    assert!(policy.untouched_due(&p, time(101 + 4 * 3600)));
    // A return to the tab restarts the wait.
    policy.observe(time(20_000), &p, true, &Activity::default());
    assert!(!policy.untouched_idle_due(&p, time(30_000)));
}

#[test]
fn urgent_needs_pressure_and_ten_minutes_hidden() {
    let mut policy = MemoryPolicy::new();
    let p = page(1, 1);
    let min = UNTOUCHED_URGENT_MIN.as_secs();
    policy.observe(time(0), &p, false, &Activity::default());
    // No pressure: never, however long hidden.
    assert!(!policy.untouched_urgent_due(&p, time(10 * min)));
    for level in [Pressure::Warn, Pressure::Critical] {
        policy.set_pressure(level, time(1));
        // Past the pressure wait (10 s or 60 s), still protected.
        assert!(!policy.untouched_urgent_due(&p, time(61)));
        assert!(!policy.untouched_urgent_due(&p, time(min)));
        assert!(policy.untouched_urgent_due(&p, time(min + 1)));
        assert!(policy.untouched_due(&p, time(min + 1)));
    }
    // Pressure ended before the probe returned.
    policy.set_pressure(Pressure::Normal, time(min + 2));
    assert!(!policy.untouched_due(&p, time(min + 3)));
}

#[test]
fn early_urgent_offer_still_gets_its_untouched_check() {
    let mut policy = MemoryPolicy::new();
    let (p, q) = (page(1, 1), page(2, 2));
    let min = UNTOUCHED_URGENT_MIN.as_secs();
    policy.observe(time(0), &p, false, &Activity::default());
    policy.observe(time(5), &q, false, &Activity::default());
    policy.set_pressure(Pressure::Critical, time(20));
    // Offered early, as a passive page only, and refused.
    assert_eq!(policy.urgent_candidate(time(20), &[]), Some(p.clone()));
    policy.urgent_refused(time(20));
    // It does not hold the slot: the next page gets it.
    assert_eq!(policy.urgent_candidate(time(20), &[]), Some(q.clone()));
    policy.urgent_refused(time(20));
    assert_eq!(policy.urgent_candidate(time(min), &[]), None);
    // Once ten minutes have passed, each is offered again as untouched.
    assert_eq!(policy.urgent_candidate(time(min + 1), &[]), Some(p.clone()));
    policy.urgent_refused(time(min + 1));
    assert_eq!(policy.urgent_candidate(time(min + 1), &[]), None);
    assert_eq!(policy.urgent_candidate(time(min + 6), &[]), Some(q.clone()));
    policy.urgent_refused(time(min + 6));
    // Then never again in this episode.
    assert_eq!(policy.urgent_candidate(time(2 * min), &[]), None);
    // A new episode starts over.
    policy.set_pressure(Pressure::Normal, time(2 * min));
    policy.set_pressure(Pressure::Critical, time(2 * min + 1));
    assert_eq!(policy.urgent_candidate(time(2 * min + 1), &[]), Some(p));
}

#[test]
fn busy_visible_replaced_and_unknown_pages_never_qualify() {
    let mut policy = MemoryPolicy::new();
    policy.set_untouched_idle(Some(time(60)));
    policy.set_pressure(Pressure::Critical, time(0));
    let late = time(10_000);
    let visible = page(1, 1);
    policy.observe(time(0), &visible, true, &Activity::default());
    let busy = page(2, 1);
    let transfer = Activity {
        transferring: true,
        ..Activity::default()
    };
    policy.observe(time(0), &busy, false, &transfer);
    let old = page(3, 1);
    policy.observe(time(0), &old, false, &Activity::default());
    policy.observe(time(1), &page(3, 2), false, &Activity::default());
    for p in [visible, busy, old, page(4, 1)] {
        assert!(!policy.untouched_due(&p, late), "{p:?}");
    }
    assert!(policy.untouched_due(&page(3, 2), late));
}

#[test]
fn audio_grace_after_playback() {
    let mut policy = MemoryPolicy::new();
    policy.set_pressure(Pressure::Critical, time(0));
    let p = page(1, 1);
    let playing = Activity {
        playing: true,
        ..Activity::default()
    };
    policy.observe(time(0), &p, false, &playing);
    let stop = 2000;
    policy.observe(time(stop), &p, false, &playing);
    policy.observe(time(stop + 5), &p, false, &Activity::default());
    let grace = AUDIO_GRACE.as_secs();
    assert!(!policy.untouched_urgent_due(&p, time(stop + grace - 1)));
    assert!(!policy.untouched_urgent_due(&p, time(stop + grace)));
    assert!(policy.untouched_urgent_due(&p, time(stop + grace + 1)));
    // Passive pages keep today's behaviour: eligible once playback ends.
    assert_eq!(policy.candidates(time(stop + 6)), vec![p]);
}

#[test]
fn forget_clears_untouched_state() {
    let mut policy = MemoryPolicy::new();
    policy.set_pressure(Pressure::Critical, time(0));
    let p = page(1, 1);
    policy.observe(time(0), &p, false, &Activity::default());
    assert!(policy.untouched_urgent_due(&p, time(2000)));
    policy.forget(&p);
    assert!(!policy.untouched_urgent_due(&p, time(2000)));
}
