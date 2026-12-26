# Claude Code handoff — fix web unloading before merge

The main chat pushed the six approved feature branches in [5c89828](https://github.com/Me3e3ep/ChromeRewrite/commit/5c89828bb338d60f8beeda25521a0e774fa2b3b9). The seventh branch, [claude/web-unload at 22afd38](https://github.com/Me3e3ep/ChromeRewrite/commit/22afd380113ca98b9f0f81e1726b7ab870e7baa0), is held for the six issues below. File references and line numbers refer to that reviewed revision. These findings came from code review. Reproduce them with disposable local fixtures before claiming a fix.

## Status — shelved

This is a historical review, not an active assignment. The follow-up revision `952f8c4` is also shelved. Do not resume or merge without a new request. If reauthorized, first compare the current branch with this checklist. The later review also reported cross-origin tab data loss and changes to built-in functions on every site. Preserve the protections already shipped in v0.1.5.

## Workflow if reauthorized

Read AGENTS.md and progress.md, then run `git fetch origin` and check your worktree. The existing owner should continue in the assigned `claude/web-unload` worktree. Preserve any newer work. Merge the latest `origin/main` into your own branch and resolve conflicts there. If you are a different session, coordinate with the owner through the user before editing. Keep one integration owner because the fixes overlap in Browser.m and Unload.h. Leave main, progress.md, the Desktop app and releases to the main chat.

Preserve the merged HTTP packaging template, typed-address safeguards, Find, swipe gestures, zoom, menu and drag behavior. Keep a tab loaded whenever safe restoration is uncertain. A smaller safe set of eligible pages is acceptable. Do not relax protections for drafts, active responses, media, calls, screen sharing, downloads or uploads to improve a memory benchmark.

## Merge blockers and acceptance tests

### 1. Preserve sessionStorage through failed restoration

`app/native/Browser.m` lines 334–402 and 524–583. `TabDataTake` removes the only saved copy before the write completes. An error, timeout or false result can discard it and continue loading with missing or partial data.

- Keep a retryable, in-memory, tab- and origin-bound copy until every key and value is restored and verified. Never expose partial state to the destination page or overwrite newer storage. If that cannot be guaranteed, refuse to unload tabs with nonempty storage.
- Test a successful round trip, a failed write after one key, a timeout, a false result, nonempty destination storage and a subsequent retry. Confirm unrelated tabs and origins never receive the data.

### 2. Reject late callbacks after navigation

`app/native/Browser.m` lines 552–583 and 937–965. Typed navigation can reuse the same view. A stale completion can reload the old address over a newer navigation.

- Bind completion and timeout to the exact tab, load, view and restore attempt. Invalidate outstanding work on navigation, replacement, close or data deletion. Complete at most once.
- Delay restoration of A, navigate to B in the same view, then deliver A’s completion and timeout in both orders. B must remain selected and unchanged. Repeat after closing the tab.

### 3. Respect the requested data deletion scope

`app/native/SiteInfo.h` around line 220 and `app/native/Browser.m` around line 1171. Global `web_drop_tab_data` calls can erase unrelated suspended tabs or clear session storage on a cache-only request.

- Scope site deletion to the intended sites and data categories. Preserve unrelated storage during cache-only or history-only operations while still removing the requested cache or history records. An explicit all-site-data clear must invalidate relevant in-flight restores too.
- Suspend two sites. Clear one and restore both. Repeat for cache only, history only and all site data. Race each deletion with a pending callback and confirm deleted values cannot reappear.

### 4. Treat beforeunload as a reason to keep the page open

`app/native/Unload.h` lines 125–142 and `app/native/Browser.m` lines 820–859. A synthetic event can be ignored by handlers checking `isTrusted`, consume a one-shot handler or trigger cleanup even when saving later fails.

- Do not dispatch synthetic beforeunload events to authorize automatic release. Keep pages with known handlers or uncertain handler state loaded.
- Test a trusted-event-only handler, a one-shot handler, an inline handler and a handler that mutates data. The idle probe must invoke none of them. Confirm the handlers remain available for real navigation.

### 5. Preserve single-entry history state

`app/native/Browser.m` lines 715–718 and `app/native/Unload.h` lines 209–225. Empty Back and Forward lists do not imply that the current entry has no state.

- Keep pages with non-null `history.state` loaded unless the entire state can be safely restored. Do not bypass existing history-clear protections.
- Use `history.replaceState` on the only entry. Verify state survives, including when the URL stays unchanged. Repeat after clearing history to check that deleted entries never return.

### 6. Recheck every frame and activity signal before release

`app/native/Unload.h` lines 165–167 and 511–531. The probe can miss unregistered frames, ignore inaccessible storage or use signals captured before asynchronous checks finish.

- Reject unknown, inaccessible, late or nonresponding frames. Revalidate the active document, frame set and latest activity marks immediately before release. Keeping every page with subframes loaded is a safe interim policy.
- Test same-origin, cross-origin and sandboxed frames, storage access throwing, frame insertion or navigation during the probe, and a new edit or media start while waiting. None may release the tab under uncertain conditions.

## Verification and return

Use synthetic local pages, a temporary profile and a test key. Clean up only data stores created by the fixture. Do not record real URLs, drafts, account details or storage contents. Add automated regressions in `app/native/UnloadSmoke.h`, `crates/memory/tests/untouched.rs` or the appropriate existing suite. Test normal idle and both memory pressure levels. Include an eligible passive page that unloads and returns at the saved zoom and scroll position.

Run the README checks on the integrated branch from a logged-in macOS desktop.

```sh
cargo fmt --all -- --check
cargo test -p tabs --locked
cargo test --workspace --locked
cargo clippy --workspace --all-targets --locked -- -D warnings
cargo run --release --locked -p browser -- --smoke-test
git diff --check origin/main...HEAD
```

Run the standalone WebKit tab-movement check in README.md too. Commit and push only your worker branch. Return the exact SHA, files changed, results for each numbered issue, commands run, any remaining exclusions and any tests you could not run. Request a fresh independent review before merge.
