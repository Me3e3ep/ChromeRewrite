# Memory policy

Create a `MemoryPolicy` and import `IdlePolicy`. Feed it authoritative
visibility and activity observations with elapsed monotonic time from one
clock origin. Call `candidates` on timer ticks and after activity changes.
The threshold is strictly greater than 300 seconds. Busy time counts as time
away, so ending playback or streaming triggers immediate eligibility when
the threshold has already passed.

B must discard stale events before calling `observe` and call `forget` on
close or navigation. A late forget for an old load cannot remove the new
entry. Observations themselves carry no ordering metadata.

Candidates are advisory. B must recheck the current page, visibility,
activity and revision before saving and after receiving the matching durable
save. On failure, keep the page loaded and retry after conditions change.
C must conditionally release the same page and revision and confirm release
before B marks it unloaded. Preserve the checkpoint key for restoration.
These tests simulate the coordinator and engine boundary. Real engine
playback, draft capture and memory savings remain unverified.

Under memory pressure, call `set_pressure` with each level the system
reports and `urgent_candidate` on every timer tick. Pressure only shortens
the wait (60 s at Warn, 10 s at Critical). It allows one release per event,
then one every 5 seconds while pressure lasts, as Chrome does on macOS.
Busy and visible pages never qualify, each page is offered once per episode,
and Normal ends the episode. The same save and release checks apply.

Web pages come in two release classes. `Signals` decodes the native
probe's bit set: `ANSWERED` must be set, and any other bit except `PASSIVE`
keeps the page, as does an unknown bit. Passive pages follow the rules
above. Untouched script pages (`ReleaseClass::Untouched`) are released
once they have been hidden longer than `UNTOUCHED_IDLE_THRESHOLD`
(Memory Saver, 10 minutes), at any pressure level. Ask
`untouched_idle_offer` on each idle tick: it says yes when the page is due
and then backs off, waiting `UNTOUCHED_RETRY_FIRST` (2 minutes) before the
next yes and doubling up to `UNTOUCHED_RETRY_MAX` (30 minutes), so a page
the probe keeps is not probed on every tick. Ask for at most
`UNTOUCHED_OFFERS_PER_TICK` (2) per tick; the rest are asked on the next
tick, since each release rewrites the encrypted store. Showing the tab or loading a
new page resets the back-off. Under pressure the urgent slot may also offer
an untouched page once per episode, after `untouched_urgent_due` confirms it
has been hidden longer than both the pressure wait and
`UNTOUCHED_URGENT_MIN` (10 minutes); this ignores the back-off. With
`set_untouched_idle(None)` only the urgent slot releases untouched pages.
Untouched pages also stay loaded for `AUDIO_GRACE` (60 s) after the last
observation that reported playback. Recheck `untouched_due` when the
asynchronous probe returns: a page shown, busy or playing by then stays. A
page the urgent slot offers before it is untouched-due is offered once more
when it becomes due, so an early passive refusal does not skip its
untouched check.

Run `cargo test -p memory` and
`cargo clippy -p memory --all-targets -- -D warnings`.
