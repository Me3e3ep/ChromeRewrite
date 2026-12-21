# ChromeRewrite progress

Updated 2026-12-20 · macOS prototype · Latest reviewed browser build [ff5b500](https://github.com/Me3e3ep/ChromeRewrite/commit/ff5b500c25c28a736ba8427e641b35a2f7ba8197)

Our goal is to use less memory than Chrome during study sessions while keeping familiar tab controls and protecting work in progress.

## Who is working on what

| Owner | Status | Next handoff |
| --- | --- | --- |
| Browser shortcuts and suggestions worker | Independently reviewed and merged in `ff5b500`. All 53 Rust tests, formatting, Clippy, native layout and offline smoke checks passed. | Verify physical Globe-F delivery on macOS. The synthetic Fn-F test passed. |
| Claude study research | `claude/study-gaps` owns `research/study-gaps.md` | CG01–CG05. Reuse the public research session where possible. See [Claude handoff](CLAUDE_TASKS.md). |
| Claude desktop research | `claude/desktop-gaps` owns `research/desktop-gaps.md` | CG06–CG16. Awaiting user launch via the [Claude handoff](CLAUDE_TASKS.md). |
| Chrome feature gap research chat | [16 research assignments](research/chrome-feature-gaps.md) complete | Main chat can assign follow-ups by ID. The verification column describes proposed checks. |
| Google apps and account menu chat | [Account research](research/google-account-profile.md) and navigation tests complete | Live chooser verification requires an authorized test environment. No separate browser sign-in is planned. |
| ChromeRewrite independent reviews | Reviewed the account controls and both research documents | Review future worker branches on request and report findings to the main chat. |
| Main chat | Coordinates workers and integration | Track review findings, resolve blockers and handle approved merges and pushes to main. |

Keep the generic avatar. The research found no supported way to reliably identify the active Google website account from WebKit. A separately authorized browser profile could show a different account. Keep personal data out of previews and logs.

## What works on main

- Control-Tab and Control-Shift-Tab cycle forward and backward with wraparound. Globe-F requests fullscreen. [Address suggestions](previews/address-suggestions.png) use local history, bookmarks and recent session searches. Partial queries stay local.

- The Rust coordinator runs a native macOS shell with WebKit pages and PDFKit documents. Tabs support adjacent creation, moving, reopening, grouping, collapsing and dragging.
- New tabs have a nine-dot menu with nine destinations and a generic avatar that requests Google's account chooser URL. Google may redirect or decline embedded sign-in. See [wide](previews/google-1470.png) and [narrow](previews/google-440.png) previews.
- The address bar emphasizes the parsed host and preserves edits during updates.
- Local history, bookmarks, starter blocking rules, manually saved encrypted sessions and opt-in ChatGPT draft backups are connected. See [live services and limitations](README.md#live-services-on-macos).
- Eligible read-only PDFs and passive webpages can unload after more than five minutes in the background. ChatGPT, YouTube, Google and interactive pages stay loaded. PDF recovery checks file identity and restores the reading position and zoom.

The independent reviewer cleared the account research and tests (`9e4da55`) and feature index (`f8dc840`). Formatting, Clippy, 53 Rust tests, native layout and the browser smoke test passed. The [native regression test](crates/shell/tests/native/layout.m) checks that the avatar and all nine menu items send navigation commands to each selected tab at widths of 440 and 1470 points. It runs offline. Live Google account states remain unverified.

## What needs work next

1. Prioritize [CG01–CG05](research/chrome-feature-gaps.md) for study sessions. These cover idle unloading, PDF recovery, ChatGPT drafts, YouTube playback and session recovery. Treat live Google sign-in, account switching and session persistence as separate integration checks.
2. Repeat the [study benchmark](crates/benchmarks/web-idle-study.md) after integration. The last signed-out comparison used five PDFs, three ChatGPT tabs and one YouTube page. Memory was 20.1% lower at the settled median across three trials and 2.9% lower in the single ten-minute idle trial. Signed-in sessions and continuous playback remain unverified.
3. Before expanding unloading, verify protection for unsaved edits, active responses, media, screen sharing and transfers. Keep tabs loaded when activity or recovery is uncertain.
4. Remaining integration work includes bookmark import and deletion controls, Keychain-backed autofill, automatic crash recovery and broader ad and tracker filtering. These items are unassigned.

## Handoff for other chats

Read the [shared worker rules](AGENTS.md), [project plan](PLAN.md) and [module ownership table](README.md#starting-a-parallel-session). Check the current remote branches and coordinate overlapping changes with the owner above. Use a separate worktree from the latest `origin/main` with a `codex/<task>` branch for Codex or a `claude/<task>` branch for Claude.

Report the branch, commit, tests run, remaining risks and next action to the main chat. Include sanitized previews for visual changes. The main chat updates this file at assignment, review and merge so parallel workers can avoid conflicting edits. This is a manual snapshot.
