# ChromeRewrite progress

Updated 2026-12-20 · macOS prototype · Latest reviewed browser build [65f8a76](https://github.com/Me3e3ep/ChromeRewrite/commit/65f8a76f33488c9102519b9f82f5276ee4d40ccb)

Our goal is to use less memory than Chrome during study sessions while keeping familiar tab controls and protecting work in progress.

## Who is working on what

| Owner | Status | Next handoff |
| --- | --- | --- |
| Chrome feature gap research chat | Research only on `codex/chrome-feature-gaps` | Review `research/chrome-feature-gaps.md` for missing and partial features, then assign deeper research by feature ID. |
| Google apps and account menu chat | Assigned to `codex/google-apps-account` from `65f8a76` | Add the nine-dot launcher and round account button beside Gmail and Images. Push the branch with test results and previews at normal and narrow widths. |
| Main chat | UI review complete and pushed. Account controls pending review. | Review the worker’s diff and previews, verify account behavior and rerun tests before merging. |

The account button should identify the active Google web account. A local browser profile cannot establish that identity. If WebKit cannot reliably provide it, open Google's account chooser in the existing session. Check signed-out, unknown and multiple-account cases. Keep personal data out of previews and logs.

## What works on main

- The Rust coordinator runs a native macOS shell with WebKit pages and PDFKit documents. Tabs support adjacent creation, moving, reopening, grouping, collapsing and dragging.
- The latest UI merge refines tab and address text, toolbar icons and the new-tab wordmark. The address bar emphasizes the parsed host and preserves edits during updates.
- Local history, bookmarks, starter blocking rules, manually saved encrypted sessions and opt-in ChatGPT draft backups are connected. See [live services and limitations](README.md#live-services-on-macos).
- Eligible read-only PDFs and passive webpages can unload after more than five minutes in the background. ChatGPT, YouTube, Google and interactive pages stay loaded. PDF recovery checks file identity and restores the reading position and zoom.

The UI review passed formatting, Clippy, 53 Rust tests, debug and release builds and smoke tests, plus native layout, fullscreen, tab group and drag checks. These results cover `65f8a76`. The new account controls need their own checks.

## What needs work next

1. Finish and review the account controls above. Verify that the launcher opens the intended services and the controls stay clear of the search area in narrow windows.
2. Repeat the [study benchmark](crates/benchmarks/web-idle-study.md) after integration. The last signed-out comparison used five PDFs, three ChatGPT tabs and one YouTube page. Memory was 20.1% lower at the settled median across three trials and 2.9% lower in the single ten-minute idle trial. Signed-in sessions and continuous playback remain unverified.
3. Before expanding unloading, verify protection for unsaved edits, active responses, media, screen sharing and transfers. Keep tabs loaded when activity or recovery is uncertain.
4. Remaining integration work includes bookmark import and deletion controls, Keychain-backed autofill, automatic crash recovery and broader ad and tracker filtering. These items are unassigned.

## Handoff for other chats

Read the [project plan](PLAN.md) and [module ownership table](README.md#starting-a-parallel-session). Check the current remote branches and coordinate overlapping changes with the owner above. Use a separate worktree and a `codex/` branch.

Report the branch, commit, tests run, remaining risks and next action to the main chat. Include sanitized previews for visual changes. The main chat updates this file at assignment, review and merge so parallel workers can avoid conflicting edits. This is a manual snapshot.
