use contracts::{Activity, LoadId, PageKey, Revision, SaveResult, TabId};
use memory::{IdlePolicy, MemoryPolicy};
use std::time::Duration;

fn time(seconds: u64) -> Duration {
    Duration::from_secs(seconds)
}

fn page(load: u64) -> PageKey {
    PageKey {
        tab: TabId(1),
        load: LoadId(load),
    }
}

#[test]
fn threshold_and_return_reset() {
    let mut policy = MemoryPolicy::new();
    let p = page(1);
    let idle = Activity::default();
    policy.observe(time(10), &p, false, &idle);
    for second in [309, 310] {
        assert!(policy.candidates(time(second)).is_empty());
    }
    assert_eq!(policy.candidates(time(311)), vec![p.clone()]);
    policy.observe(time(312), &p, true, &idle);
    assert!(policy.candidates(time(900)).is_empty());
    policy.observe(time(901), &p, false, &idle);
    assert!(policy.candidates(time(1201)).is_empty());
    assert_eq!(policy.candidates(time(1202)), vec![p]);
}

#[test]
fn all_busy_states_defer_and_end_reassesses_without_reset() {
    let mut policy = MemoryPolicy::new();
    let p = page(1);
    for activity in [
        Activity {
            playing: true,
            ..Activity::default()
        },
        Activity {
            call: true,
            ..Activity::default()
        },
        Activity {
            sharing: true,
            ..Activity::default()
        },
        Activity {
            transferring: true,
            ..Activity::default()
        },
        Activity {
            streaming: true,
            ..Activity::default()
        },
        Activity {
            loading: true,
            ..Activity::default()
        },
    ] {
        policy.observe(time(0), &p, false, &activity);
        assert!(policy.candidates(time(301)).is_empty());
    }
    policy.observe(time(302), &p, false, &Activity::default());
    assert_eq!(policy.candidates(time(302)), vec![p]);
}

// CG01/CG10: a slow download in a background tab survives repeated sweeps
// and the tab becomes eligible as soon as the transfer ends.
#[test]
fn active_transfer_keeps_background_tab_through_sweeps() {
    let mut policy = MemoryPolicy::new();
    let p = page(1);
    let transferring = Activity {
        transferring: true,
        ..Activity::default()
    };
    policy.observe(time(0), &p, true, &Activity::default());
    for second in (5..=1200).step_by(5) {
        policy.observe(time(second), &p, false, &transferring);
        assert!(policy.candidates(time(second)).is_empty());
    }
    policy.observe(time(1205), &p, false, &Activity::default());
    assert_eq!(policy.candidates(time(1205)), vec![p]);
}

#[test]
fn navigation_and_late_forget_do_not_remove_new_page() {
    let mut policy = MemoryPolicy::new();
    let idle = Activity::default();
    policy.observe(time(0), &page(1), false, &idle);
    policy.observe(time(301), &page(2), false, &idle);
    policy.forget(&page(1));
    assert!(policy.candidates(time(601)).is_empty());
    assert_eq!(policy.candidates(time(602)), vec![page(2)]);
    policy.forget(&page(2));
    assert!(policy.candidates(time(900)).is_empty());
}

#[derive(Clone)]
struct Live {
    key: PageKey,
    visible: bool,
    activity: Activity,
    revision: Revision,
}

fn coordinated_release(live: &mut Live, save: SaveResult, change: impl FnOnce(&mut Live)) -> bool {
    let expected_key = live.key.clone();
    let revision = live.revision;
    change(live);
    matches!(save, SaveResult::Saved(ref key, rev) if *key == expected_key && rev == revision)
        && live.key == expected_key
        && live.revision == revision
        && !live.visible
        && !live.activity.busy()
}

#[test]
fn simulated_save_and_release_races() {
    let live = Live {
        key: page(1),
        visible: false,
        activity: Activity::default(),
        revision: Revision(3),
    };
    let saved = SaveResult::Saved(page(1), Revision(3));
    assert!(coordinated_release(
        &mut live.clone(),
        saved.clone(),
        |_| {}
    ));
    assert!(!coordinated_release(
        &mut live.clone(),
        SaveResult::Failed(page(1)),
        |_| {}
    ));
    assert!(!coordinated_release(
        &mut live.clone(),
        saved.clone(),
        |l| l.visible = true
    ));
    assert!(!coordinated_release(
        &mut live.clone(),
        saved.clone(),
        |l| l.activity.playing = true
    ));
    assert!(!coordinated_release(
        &mut live.clone(),
        saved.clone(),
        |l| l.revision = Revision(4)
    ));
    assert!(!coordinated_release(&mut live.clone(), saved, |l| l.key = page(2)));
}

mod pressure {
    use super::*;
    use memory::{Pressure, URGENT_INTERVAL};

    fn tab(id: u64) -> PageKey {
        PageKey {
            tab: TabId(id),
            load: LoadId(id * 10),
        }
    }

    #[test]
    fn thresholds_shorten_only_under_pressure() {
        assert_eq!(Pressure::Normal.threshold(), memory::IDLE_THRESHOLD);
        assert_eq!(Pressure::Warn.threshold(), time(60));
        assert_eq!(Pressure::Critical.threshold(), time(10));
        assert_eq!(Pressure::parse("critical"), Some(Pressure::Critical));
        assert_eq!(Pressure::parse("warn"), Some(Pressure::Warn));
        assert_eq!(Pressure::parse("normal"), Some(Pressure::Normal));
        assert_eq!(Pressure::parse("high"), None);
    }

    #[test]
    fn one_release_per_event_then_one_per_interval() {
        let mut policy = MemoryPolicy::new();
        let idle = Activity::default();
        // Tab 3 was hidden first, so it is released first.
        for (id, since) in [(1, 20), (2, 15), (3, 10)] {
            policy.observe(time(since), &tab(id), false, &idle);
        }
        assert_eq!(policy.urgent_candidate(time(40), &[]), None);
        policy.set_pressure(Pressure::Critical, time(40));
        assert_eq!(policy.urgent_candidate(time(40), &[]), Some(tab(3)));
        assert_eq!(policy.urgent_candidate(time(41), &[]), None);
        assert_eq!(policy.urgent_candidate(time(44), &[]), None);
        // The next idle tick after the interval releases one more.
        assert_eq!(
            policy.urgent_candidate(time(40) + URGENT_INTERVAL, &[]),
            Some(tab(2))
        );
        // A new event allows one immediately.
        policy.set_pressure(Pressure::Critical, time(46));
        assert_eq!(policy.urgent_candidate(time(46), &[]), Some(tab(1)));
        // Each page is offered once per episode, even if it stayed loaded.
        assert_eq!(policy.urgent_candidate(time(60), &[]), None);
        policy.set_pressure(Pressure::Normal, time(61));
        assert_eq!(policy.urgent_candidate(time(61), &[]), None);
        policy.set_pressure(Pressure::Warn, time(62));
        // Warn waits 60 s: tab 3 has been away 52 s.
        assert_eq!(policy.urgent_candidate(time(62), &[]), None);
        assert_eq!(policy.urgent_candidate(time(71), &[]), Some(tab(3)));
    }

    #[test]
    fn busy_visible_recent_and_excluded_pages_never_qualify() {
        let mut policy = MemoryPolicy::new();
        let idle = Activity::default();
        let busy = Activity {
            playing: true,
            ..Activity::default()
        };
        policy.observe(time(0), &tab(1), false, &busy);
        policy.observe(time(0), &tab(2), true, &idle);
        policy.observe(time(25), &tab(3), false, &idle);
        policy.observe(time(0), &tab(4), false, &idle);
        policy.set_pressure(Pressure::Critical, time(30));
        assert_eq!(policy.urgent_candidate(time(30), &[tab(4)]), None);
        assert_eq!(
            policy.candidates_after(time(30), Pressure::Critical.threshold()),
            vec![tab(4)]
        );
        // Forgetting a page also clears it from this episode's tried set.
        assert_eq!(policy.urgent_candidate(time(30), &[]), Some(tab(4)));
        policy.forget(&tab(4));
        assert!(policy.candidates(time(1000)).len() == 1);
        assert_eq!(policy.urgent_candidate(time(36), &[]), Some(tab(3)));
    }

    #[test]
    fn a_refused_page_passes_its_slot_to_the_next_one() {
        let mut policy = MemoryPolicy::new();
        let idle = Activity::default();
        policy.observe(time(0), &tab(1), false, &idle);
        policy.observe(time(1), &tab(2), false, &idle);
        policy.set_pressure(Pressure::Critical, time(30));
        assert_eq!(policy.urgent_candidate(time(30), &[]), Some(tab(1)));
        assert_eq!(policy.urgent_candidate(time(30), &[]), None);
        policy.urgent_refused(time(30));
        assert_eq!(policy.urgent_candidate(time(30), &[]), Some(tab(2)));
        // A refusal outside pressure never opens a slot.
        policy.set_pressure(Pressure::Normal, time(31));
        policy.urgent_refused(time(31));
        assert_eq!(policy.urgent_candidate(time(31), &[]), None);
    }
}
