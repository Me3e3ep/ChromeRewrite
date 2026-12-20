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

Run `cargo test -p memory` and
`cargo clippy -p memory --all-targets -- -D warnings`.
