# ChromeRewrite progress

Updated 2026-12-20 · macOS prototype · Latest reviewed browser build [90d5c81](https://github.com/Me3e3ep/ChromeRewrite/commit/90d5c81a0271a81e9af868b1872698e2dd0512b7)

Our goal is to use less memory than Chrome during study sessions while keeping familiar tab controls and protecting work in progress.

## Who is working on what

| Owner | Status | Next handoff |
| --- | --- | --- |
| Chrome feature gap research chat | Research only on `codex/chrome-feature-gaps` | Review `research/chrome-feature-gaps.md` for missing and partial features, then assign deeper research by feature ID. |
| Google apps and account menu chat | Controls merged. Research assigned on `codex/google-account-research`. | Document supported ways to show the active Google account and photo in `research/google-account-profile.md`. |
| ChromeRewrite independent reviews | Read-only review of the account merge and completed worker branches | Report findings by severity, commits checked, test coverage and recommendations to the main chat. |
| Main chat | Coordinates workers and integration | Track review findings, resolve blockers and handle approved merges and pushes to main. |

The account button should identify the active Google web account. A local browser profile cannot establish that identity. If WebKit cannot reliably provide it, open Google's account chooser in the existing session. Check signed-out, unknown and multiple-account cases. Keep personal data out of previews and logs.

## What works on main

- The Rust coordinator runs a native macOS shell with WebKit pages and PDFKit documents. Tabs support adjacent creation, moving, reopening, grouping, collapsing and dragging.
- New tabs have a nine-dot menu with nine destinations and a generic avatar that opens Google's account chooser. The current account and photo are not displayed inline. See [wide](previews/google-1470.png) and [narrow](previews/google-440.png) previews.
- The address bar emphasizes the parsed host and preserves edits during updates.
- Local history, bookmarks, starter blocking rules, manually saved encrypted sessions and opt-in ChatGPT draft backups are connected. See [live services and limitations](README.md#live-services-on-macos).
- Eligible read-only PDFs and passive webpages can unload after more than five minutes in the background. ChatGPT, YouTube, Google and interactive pages stay loaded. PDF recovery checks file identity and restores the reading position and zoom.

The account branch at `6f0e558` passed formatting, Clippy, 53 Rust tests, native layout and the browser smoke test. An isolated check verified navigation commands for the account button and all nine menu items. The merged browser code matches the tested branch. Live Google account states remain unverified.

## What needs work next

1. Review the account research before choosing an implementation. Determine whether a separately authorized account can reliably match the active WebKit session after account switches or sign-out.
2. Repeat the [study benchmark](crates/benchmarks/web-idle-study.md) after integration. The last signed-out comparison used five PDFs, three ChatGPT tabs and one YouTube page. Memory was 20.1% lower at the settled median across three trials and 2.9% lower in the single ten-minute idle trial. Signed-in sessions and continuous playback remain unverified.
3. Before expanding unloading, verify protection for unsaved edits, active responses, media, screen sharing and transfers. Keep tabs loaded when activity or recovery is uncertain.
4. Remaining integration work includes bookmark import and deletion controls, Keychain-backed autofill, automatic crash recovery and broader ad and tracker filtering. These items are unassigned.

## Handoff for other chats

Read the [shared worker rules](AGENTS.md), [project plan](PLAN.md) and [module ownership table](README.md#starting-a-parallel-session). Check the current remote branches and coordinate overlapping changes with the owner above. Use a separate worktree from the latest `origin/main` with a `codex/<task>` branch for Codex or a `claude/<task>` branch for Claude.

Report the branch, commit, tests run, remaining risks and next action to the main chat. Include sanitized previews for visual changes. The main chat updates this file at assignment, review and merge so parallel workers can avoid conflicting edits. This is a manual snapshot.
