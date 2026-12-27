# ChromeRewrite progress

Updated 2026-12-27 · macOS prototype · [v0.1.5 for Apple silicon](https://github.com/Me3e3ep/ChromeRewrite/releases/tag/v0.1.5) · [Tested source 8cad10d](https://github.com/Me3e3ep/ChromeRewrite/commit/8cad10d87b5ccb271d3b738b71fbd5f7f3601d90)

Our goal is to use less memory than Chrome during study sessions while keeping familiar tab controls and protecting work in progress.

## Who is working on what

| Owner | Status | Next handoff |
| --- | --- | --- |
| Interaction refinements | Merged through `8564d67`. Smoother drag scrolling, clipped spinner pauses, dropdown feedback and deferred launch with `open -g /path/to/ChromeRewrite.app --args --background`. | Review, 111 headless tests, offscreen smoke, formatting and Clippy passed. Foreground checks were skipped on the final revision. Profile large sets of clipped loading tabs during drags. |
| Claude feature review | Merged and pushed six branches at `cd0dee3`. Appearance, address selection, swipe navigation, live tab dragging, URL and Find updates, menus and zoom. Preserved the HTTP packaging template. | 123 workspace tests, formatting, Clippy, standalone native UI checks, strip benchmark and release smoke passed. See the release header for the current published version. |
| Claude web unloading | Held `claude/web-unload` at `22afd38`. Do not merge this revision. See [Claude’s review checklist](CLAUDE_WEB_UNLOAD.md). | Preserve sessionStorage across failed restores, reject stale navigation callbacks, scope data clearing to the correct site and data types, and keep pages loaded when beforeunload, frame coverage or history state make recovery uncertain. Add regression tests before reconsidering. |
| Claude integration review | Merged `463a8d6` and fixes through `9df93d7`. Includes appearance, tab state, text conversion, links, keyboard controls, session recovery and memory pressure. | 113 workspace tests, formatting, Clippy, native UI and Find tests, strip benchmark and release smoke passed. Repeat the study RAM benchmark before claiming savings. |
| Recovery and memory | Retained unreadable quit sessions, guarded deferred tab closure, restored hidden selections, separated PDF Find from manual selections and fixed narrow speaker spacing. | Normal idle timeout remains five minutes. macOS warning and critical pressure allow eligible tabs to unload after 60 and 10 seconds respectively. Test live Keychain denial and memory pressure on real workloads. |
| AppKit interaction QA | Merged desktop build 0.1.2 at `7ba59e3`. Both dropdowns dismissed on outside clicks and focus loss. Fixed Return activation, Back selection and tab movement outside editors. All 81 workspace tests, native layout checks, WebKit key tests, formatting, Clippy and release smoke passed. | Simulated AppKit events covered standard fields and frames. Physical input and closed shadow-root editors remain unverified. |
| Dropdown UI | Merged through `4197241`. Custom tab group and three-dot menus. Group chips at either edge reappear when fully scrolled into view. | Native drag and layout checks passed at 440, 640 and 1100 points. Outside-click dismissal passed in AppKit. Physical input remains unverified. |
| Interaction QA | Merged `cb29adf`. The Cargo suite now includes the macOS click fixture. All 139 synthetic clicks passed, including reaching group 31 in a 440 × 340 window. | All 80 workspace tests, formatting, Clippy, native layout, hover, grouping, drag, Find and browser smoke checks passed. |
| Claude follow-ups | See [Claude UI assignments](CLAUDE_UI.md) for independent keyboard and visual QA tasks. | Use separate worktrees and report findings. |
| UI worker · CG12 | Site information panels merged in `6a28728` after independent review. Native fixtures and browser smoke passed. | Test the four detail panels on live sites. Notifications remain read-only. |
| UI worker · CG07 | Navigation controls merged in `0275ae5`. All 76 Rust tests, formatting, Clippy, native layout, WebKit navigation and browser smoke passed. | Live hover and remote network timing remain unverified. |
| UI worker · CG06 | Tab hover cards merged in `2f3d851`. All 76 Rust tests, formatting, Clippy, hover, layout, group, drag and browser smoke checks passed. | Physical pointer timing and multi-monitor placement remain unverified. |
| UI worker · Tab Search | Merged in `2faea57`. All 77 workspace tests, native search, hover, layout, group and drag checks, formatting, Clippy and browser smoke passed. | Physical keyboard behavior still needs a manual check. |
| UI worker · CG08 | New-tab shortcuts merged in `e5ed752`. All 78 workspace tests, native shortcut, search, hover, layout, group and drag checks, formatting, Clippy and browser smoke passed. | Two-window refresh and stale actions were tested with synthetic preferences. |
| UI worker · Address bar | Merged in `404dc09` after independent approval of `0125501`. All 79 workspace tests, formatting, Clippy and browser smoke passed. | Native focus loss, refocus, switching tabs, Command-L and Escape passed. Physical keyboard testing remains open. |
| UI worker · Find in page | Merged `3e8ab6f`. WebKit and PDFKit checks passed. Regression test in `476530f` verifies ⌘F, Globe+F and Find cleanup on tab changes. | PDF navigation covers the first 2,000 matches. Physical keyboard testing remains open. |
| Browser shortcuts and suggestions worker | Independently reviewed and merged in `ff5b500`. All 53 Rust tests, formatting, Clippy, native layout and offline smoke checks passed. | Verify physical Globe-F delivery on macOS. The synthetic Fn-F test passed. |
| Claude study research | [CG01–CG05 report](https://github.com/Me3e3ep/ChromeRewrite/blob/e966a24/research/study-gaps.md) pushed on `claude/study-gaps` | Separate documentation review pending. |
| Claude desktop research | [CG06–CG16 report](https://github.com/Me3e3ep/ChromeRewrite/blob/8f973d5/research/desktop-gaps.md) pushed on `claude/desktop-gaps` | Separate documentation review pending. |
| Claude transfers · CG10, CG12 | `claude/transfers` · `ca37224` → `36a5fec` | Upload picker, download list, transfer protection and media permissions. Check real sites, dragged files and quitting during downloads. |
| Claude address history · CG07 | `claude/address-history` · `8d90765` → `fc88897` | Typed navigation, error pages and encrypted history across unloading. Check failed-link address display and web/PDF transitions. CG01 owners should account for linked pages becoming eligible for unloading. |
| Claude library · CG09, CG10 | `claude/library-ui` · `a3d5b29` → `3cd2eb4` | Bookmark import and management, searchable history and data clearing. Check drag ordering, popover placement, shortcuts and clearing suggestions. Undo covers one deletion. |
| Chrome feature gap research chat | [16 research assignments](research/chrome-feature-gaps.md) complete | Main chat can assign follow-ups by ID. The verification column describes proposed checks. |
| Google apps and account menu chat | [Account research](research/google-account-profile.md) and navigation tests complete | Live chooser verification requires an authorized test environment. No separate browser sign-in is planned. |
| ChromeRewrite independent reviews | Reviewed the combined transfers, address history and library UI changes and regression fixes. | See the integration checks below. |
| Main chat | Coordinates workers and integration | Track review findings, resolve blockers and handle approved merges and pushes to main. |
| Secondary main chat · Claude orchestrator | The user gave this session permission to merge to main after review. It merges in its own worktree and leaves the main checkout alone. | Run `git fetch` and check this table before merging. The two main chats cannot message each other. |
| Claude Chrome matching | Merged the history and bookmark windows (`c069fdd`), address bar and new tab page (`19d94a2`) and engine stage one (`76c3da4`). | 136 workspace tests, formatting, Clippy and browser smoke passed on the combined tree. Physical input, input methods and VoiceOver remain unverified. |
| Claude tab strip | Merged `claude/chrome-tab-strip` (`d3a11b0`): Chrome tab widths, pinned tabs, tab menu, group editor and a fix for the flaky `native_tab_state` test. | Reload for unselected tabs, Move Tab to New Window and a full Duplicate need `app/` or contract changes. Real mouse and VoiceOver checks remain. |
| Claude reported issues | Merged [Google sign-in](https://github.com/Me3e3ep/ChromeRewrite/issues/1) (`8806ea4`), [page full screen](https://github.com/Me3e3ep/ChromeRewrite/issues/2) (`9fdec04`), [pinch zoom](https://github.com/Me3e3ep/ChromeRewrite/issues/3) (`570f1c5`) and [Google appearance](https://github.com/Me3e3ep/ChromeRewrite/issues/4) (`9183cbe`). 143 workspace tests, formatting, Clippy and browser smoke passed with the tab strip included. | Issues stay open until the user confirms a real Google sign-in, Netflix full screen and trackpad zoom. New tab page zoom, page dialogs and a full screen Escape hint are not built. |
| Claude engine stage two · `claude/chrome-engine-be6f70` | Merged and released in v0.1.5: passive pages stay loaded when their tab has shown another origin or a form result (`75e5e81`), site icons, Back and Forward menus and PDF titles (`caa9a57`), and tiles behind dark or white icons (`69e024b`). 148 workspace tests, formatting, Clippy and the packaged app's smoke test passed. | The bundled Wikipedia icon is almost invisible until the site is visited. A physical mouse, real pop-up menus and VoiceOver remain unverified. Tab mute is left out because WebKit has no public call for it. |
| Claude web unloading review | The user shelved `claude/web-unload` (`952f8c4`) after review. Do not merge or continue it without a new request. | Tab data from other origins is lost, cleared data can return, a late callback can replace a newer navigation, and a script changes built-in functions on every site. It saves 8–11% of memory across nine test sites. The branch stays for reference. |

Keep the generic avatar. The research found no supported way to reliably identify the active Google website account from WebKit. A separately authorized browser profile could show a different account. Keep personal data out of previews and logs.

## Desktop integration review

All three desktop branches merged into main in `9e32749` after independent approval of `b530a49`. The two research reports remain separate.

- **History clearing** removes saved WebKit navigation checkpoints for all time even with a partial visit range. WebKit bundles the entries together. Unloaded tabs cannot restore the cleared Back/Forward list. Open tabs keep live navigation and are protected from unloading with stale history. PDF positions, drafts and explicit session snapshots remain intact. This is logical deletion, with no guarantee of secure disk erasure.
- **Transfer cleanup** consumes the WebKit download interruption marker before ignoring error 102. A regression check covers subsequent failed navigation.
- **Combined checks** passed with 76 Rust tests, formatting, Clippy, native layout, downloads, library, groups and eight drag cases with window activation. Isolated loopback smoke checks covered transfers, navigation restoration and history clearing. Live sites and manual interactions remain unverified.

## What works on main

- New tabs hide `about:blank`. Clicking away from the address bar shows the committed URL. Unsubmitted edits stay in memory per tab and return when editing resumes.

- Custom new-tab shortcuts have Edit, Remove and Undo controls. Changes are reflected across open windows.

- Open Tab Search with Shift-Command-A or the tab strip chevron. Filter the current window’s tabs by title or site, including tabs in collapsed groups. Use the arrow keys and Return to select a result or Escape to dismiss.

- Hover over a tab to see its title and site without loading the page. Local files show their filename, and the cards filter sensitive paths and URLs.

- Back and Forward reflect the selected tab’s history. Reload switches to Stop while loading. The WebKit regression test covers switching tabs mid-load and verifies that background completions leave the active toolbar alone.

- The site information button opens connection details, cookies and storage, playback settings and page information. Removing listed records requires confirmation. WebKit may group related subdomains.

- The browser can pick files for upload, list and cancel downloads, and protect tabs during transfers. Typed web addresses preserve Back and Forward history. The library supports bookmark import and management, searchable history and clearing browsing data.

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
4. Check the new bookmark, history and transfer controls on macOS with disposable test data. Keychain-backed autofill, automatic crash recovery and broader ad and tracker filtering remain unassigned.

## Handoff for other chats

Read the [shared worker rules](AGENTS.md), [project plan](PLAN.md) and [module ownership table](README.md#starting-a-parallel-session). Check the current remote branches and coordinate overlapping changes with the owner above. Use a separate worktree from the latest `origin/main` with a `codex/<task>` branch for Codex or a `claude/<task>` branch for Claude.

Report the branch, commit, tests run, remaining risks and next action to the main chat. Include sanitized previews for visual changes. The main chat updates this file at assignment, review and merge so parallel workers can avoid conflicting edits. This is a manual snapshot.
