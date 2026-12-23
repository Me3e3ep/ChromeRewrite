//! Untouched script pages: the probe's signal ledger and when it may apply.
use contracts::{Activity, LoadId, PageKey, TabId};
use memory::{
    signal, IdlePolicy, MemoryPolicy, Pressure, ReleaseClass, Signals, AUDIO_GRACE,
    UNTOUCHED_IDLE_THRESHOLD, UNTOUCHED_RETRY_FIRST, UNTOUCHED_RETRY_MAX, UNTOUCHED_URGENT_MIN,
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

const KEEPS: [u32; 14] = [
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
    signal::CLICK,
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
    for bit in 16..32 {
        assert_eq!(Signals(signal::ANSWERED | 1 << bit).class(), None);
    }
}

#[test]
fn memory_saver_releases_after_ten_minutes_without_pressure() {
    assert_eq!(UNTOUCHED_IDLE_THRESHOLD, Some(time(600)));
    let mut policy = MemoryPolicy::new();
    assert_eq!(policy.pressure(), Pressure::Normal);
    let p = page(1, 1);
    policy.observe(time(100), &p, false, &Activity::default());
    // The passive five-minute rule is unchanged.
    assert_eq!(policy.candidates(time(401)), vec![p.clone()]);
    // Exactly ten minutes is not enough; strictly more is.
    assert!(!policy.untouched_idle_due(&p, time(400)));
    assert!(!policy.untouched_idle_due(&p, time(700)));
    assert!(!policy.untouched_due(&p, time(700)));
    assert!(policy.untouched_idle_due(&p, time(701)));
    assert!(policy.untouched_due(&p, time(701)));
    // Pressure is not needed and does not change the deadline.
    assert!(!policy.untouched_urgent_due(&p, time(701)));
}

#[test]
fn returning_to_the_tab_restarts_the_wait() {
    let mut policy = MemoryPolicy::new();
    let p = page(1, 1);
    policy.observe(time(0), &p, false, &Activity::default());
    assert!(policy.untouched_idle_due(&p, time(601)));
    policy.observe(time(1000), &p, true, &Activity::default());
    assert!(!policy.untouched_idle_due(&p, time(1000)));
    policy.observe(time(1010), &p, false, &Activity::default());
    assert!(!policy.untouched_idle_due(&p, time(1610)));
    assert!(policy.untouched_idle_due(&p, time(1611)));
}

#[test]
fn memory_saver_waits_out_the_audio_grace() {
    let mut policy = MemoryPolicy::new();
    let p = page(1, 1);
    let playing = Activity {
        playing: true,
        ..Activity::default()
    };
    policy.observe(time(0), &p, false, &playing);
    // Playback ended at 1000 s, long after the ten-minute deadline.
    policy.observe(time(1000), &p, false, &playing);
    policy.observe(time(1005), &p, false, &Activity::default());
    let grace = AUDIO_GRACE.as_secs();
    assert!(!policy.untouched_idle_due(&p, time(1000 + grace)));
    assert!(policy.untouched_idle_due(&p, time(1001 + grace)));
}

#[test]
fn busy_or_shown_while_the_probe_runs() {
    let mut policy = MemoryPolicy::new();
    let p = page(1, 1);
    policy.observe(time(0), &p, false, &Activity::default());
    assert!(policy.untouched_idle_offer(&p, time(601)));
    // The page starts a transfer before the probe answers: keep it.
    let busy = Activity {
        transferring: true,
        ..Activity::default()
    };
    policy.observe(time(602), &p, false, &busy);
    assert!(!policy.untouched_due(&p, time(602)));
    // Shown before the answer: keep it, and the wait starts over.
    policy.observe(time(603), &p, false, &Activity::default());
    policy.observe(time(604), &p, true, &Activity::default());
    assert!(!policy.untouched_due(&p, time(604)));
    policy.observe(time(605), &p, false, &Activity::default());
    assert!(!policy.untouched_due(&p, time(1205)));
    assert!(policy.untouched_due(&p, time(1206)));
}

#[test]
fn kept_pages_are_offered_again_with_back_off() {
    let mut policy = MemoryPolicy::new();
    let p = page(1, 1);
    policy.observe(time(0), &p, false, &Activity::default());
    assert!(!policy.untouched_idle_offer(&p, time(600)));
    // Offers at 601 s, then 2, 4, 8, 16 and 30 minutes apart, never closer.
    let mut at = 601;
    let mut offers = vec![];
    for now in 601..20_000 {
        if policy.untouched_idle_offer(&p, time(now)) {
            offers.push(now - at);
            at = now;
        }
    }
    assert_eq!(&offers[..7], &[0, 120, 240, 480, 960, 1800, 1800]);
    assert!(offers[6..]
        .iter()
        .all(|gap| *gap == UNTOUCHED_RETRY_MAX.as_secs()));
    assert_eq!(UNTOUCHED_RETRY_FIRST, time(120));
    // The back-off delays only offers, never the recheck of an answer.
    assert!(policy.untouched_due(&p, time(at + 1)));
    // Showing the tab starts over, well before the 30-minute wait is over.
    let shown = at + 1;
    policy.observe(time(shown), &p, true, &Activity::default());
    policy.observe(time(shown), &p, false, &Activity::default());
    assert!(!policy.untouched_idle_offer(&p, time(shown + 600)));
    assert!(policy.untouched_idle_offer(&p, time(shown + 601)));
    assert!(shown + 601 < at + UNTOUCHED_RETRY_MAX.as_secs());
    assert!(!policy.untouched_idle_offer(&p, time(shown + 602)));
    assert!(policy.untouched_idle_offer(&p, time(shown + 721)));
    // So does a new page in the tab.
    let q = page(1, 2);
    policy.observe(time(30_602), &q, false, &Activity::default());
    assert!(policy.untouched_idle_offer(&q, time(31_203)));
    // Busy and visible pages are never offered.
    let r = page(2, 1);
    policy.observe(time(0), &r, true, &Activity::default());
    assert!(!policy.untouched_idle_offer(&r, time(5000)));
}

#[test]
fn memory_saver_can_be_turned_off() {
    let mut policy = MemoryPolicy::new();
    policy.set_untouched_idle(None);
    let p = page(1, 1);
    policy.observe(time(0), &p, false, &Activity::default());
    assert!(!policy.untouched_idle_due(&p, time(1_000_000)));
    assert!(!policy.untouched_idle_offer(&p, time(1_000_000)));
    assert!(!policy.untouched_due(&p, time(1_000_000)));
    assert_eq!(policy.candidates(time(301)), vec![p]);
}

#[test]
fn urgent_needs_pressure_and_ten_minutes_hidden() {
    let mut policy = MemoryPolicy::new();
    // The urgent slot on its own, as with Memory Saver off.
    policy.set_untouched_idle(None);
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

#[test]
fn only_a_lone_beforeunload_veto_is_askable() {
    use memory::signal::*;
    assert!(Signals(ANSWERED | BEFOREUNLOAD).askable());
    // Every other veto still keeps the page without asking.
    for other in [
        INPUT,
        KEYS,
        FOCUS,
        EDITED,
        MEDIA,
        UNRESTORABLE,
        CLICK,
        1 << 20,
    ] {
        assert!(
            !Signals(ANSWERED | BEFOREUNLOAD | other).askable(),
            "{other:#x}"
        );
    }
    // No answer, no handler, or a passive page: nothing to ask.
    assert!(!Signals(BEFOREUNLOAD).askable());
    assert!(!Signals(ANSWERED).askable());
    assert!(!Signals(ANSWERED | PASSIVE | BEFOREUNLOAD).askable());
    assert_eq!(Signals(ANSWERED | BEFOREUNLOAD).class(), None);
}
