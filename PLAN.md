# A Rust browser that uses less RAM than Chrome

[Approved plan in ChatGPT](https://chatgpt.com/space/page_9f844643d92481918ce7d5977557e148) · Planning complete · Implementation pending

Build a Rust browser for macOS that feels like Chrome and uses as little RAM as possible without disrupting study or video playback. Use this Mac’s 24 GB of RAM as the first test environment. Plan for other platforms later.

## Assign a Codex session

Choose one brief per session. Start with B for shared interfaces and I for the Chrome baseline. C, D and H can investigate engine compatibility together while the other owners work with simulated inputs.

| Module brief | Rust crate | Responsibility |
| --- | --- | --- |
| [A · Interface](modules/A-shell.md) | `shell` | Render window snapshots. Map keys, clicks, menus and drag gestures to commands. |
| [B · Tabs and windows](modules/B-tabs.md) | `tabs` | Own order, selection, groups, search and recently closed entries. Send page requests to C and snapshots to A and F. |
| [C · Engine](modules/C-engine.md) | `engine` | Own page handles, PDF and media support, isolation and engine updates. Report navigation, activity and failure by tab and load ID. |
| [D · Identity and autofill](modules/D-identity.md) | `identity` | Connect C to persistent site sessions and macOS Keychain. Keep secrets out of visit records. |
| [E · History and bookmarks](modules/E-library.md) | `library` | Import, deduplicate, search and delete local records. Consume committed visits and serve A. |
| [F · Recovery](modules/F-recovery.md) | `recovery` | Save versioned window snapshots and engine recovery data. Return restore requests to B. |
| [G · Memory](modules/G-memory.md) | `memory` | Track time away using a testable clock. Ask B to recheck activity before releasing through C. |
| [H · Blocking](modules/H-blocking.md) | `blocking` | Compile ad and tracker rules for C before navigation. Expose per-site controls to A. |
| [I · Benchmarks](modules/I-benchmarks.md) | `benchmarks` | Own reproducible sessions, measurements and compatibility reports. |

### Example session prompt

> Implement Module G using [its brief](modules/G-memory.md). Stay within the memory crate and its tests. Use the shared contracts when available. Simulate missing dependencies locally and report any contract changes needed by B. Run the acceptance checks and summarize results, gaps and integration steps.

## In scope

- **Architecture.** Start with an existing rendering engine behind a Rust interface. Keep platform services separate so other operating systems can follow. Reconsider a Rust engine such as Servo if the initial approach cannot meet the memory goal.
- **Chrome interface.** Match the tab strip, toolbar, new tab page, bookmarks bar and folders, context menus, middle clicks, multiple windows and full screen. Include tab search, colored groups, dragging, reordering and moving tabs between windows. Address suggestions are optional.
- **Keyboard.** Follow [Chrome shortcuts](https://support.google.com/chrome/answer/157179?hl=en) with two overrides. ⌘T always inserts and selects a blank tab immediately to the right. ⇧⌘← and ⇧⌘→ move the current tab one position. Keep ⌘W for close and ⇧⌘T for reopen. When the address bar, a text field or an editable document has focus, preserve [macOS text selection](https://support.apple.com/en-us/102650) for ⇧⌘← and ⇧⌘→.
- **Google.** Keep one main session for Gmail, YouTube, Drive and Docs. Extra Google accounts within the session are optional. Separate work and personal profiles and bookmark sync are unnecessary. Use a local password manager with macOS Keychain and browser autofill.
- **History and migration.** Import Chrome bookmarks and history, search visits and clear by date or site. Preserve folder order. Preview imports and avoid duplicates on a second import.
- **Recovery.** Reopen closed tabs and windows. Restore sessions after quit or crash, including back and forward navigation and scroll positions. Save unfinished forms and drafts locally before unloading when possible. Restore the text without submitting it.
- **Memory.** Unload a background tab after more than five minutes away unless it is doing useful work, such as playing audio. Keep its place in the strip. A normal reload on return is acceptable.
- **Built-in tools.** Implement adjacent tabs and keyboard rearrangement directly. The four named Chrome extensions need not run. Include native ad and tracker blocking from the first release.
- **Study workflow.** Open local PDF files and use multiple ChatGPT tabs in one window. Restore the reading position after unloading.

## Proposed first milestone

Test the daily workflows before committing to an engine. Reject candidates that require weaker security, fail essential Google sign-in or cannot reliably run the study workload. Use supported login paths only. Include ad and tracker blocking in the initial comparison. Check whether each engine can enforce rules before page requests leave the browser and report enough information to protect active work.

Compare [WebKit through Wry](https://docs.rs/wry/latest/src/wry/lib.rs.html) and [Chromium through CEF](https://github.com/tauri-apps/cef-rs) on macOS. Check PDF navigation, video playback, ChatGPT streaming, Google Docs edits and recovery. Test whether the adapter exposes enough state, including [WebKit interaction state](https://developer.apple.com/documentation/webkit/wkwebview/interactionstate). Verify each site separately. Neither engine guarantees lower RAM or full Chrome extension support.

[Google may block embedded sign-in](https://support.google.com/accounts/answer/7675428?hl=en). Test Google websites independently of autofill. [Apple Keychain Services](https://developer.apple.com/documentation/security/keychain-services) provides secure local storage. The browser must still identify login fields, verify the site and offer to save or fill credentials. Propose optional one-time password import with a [plaintext export warning](https://support.google.com/chrome/answer/13068232?hl=en). Never include secrets in logs, history or recovery files.

### How to judge RAM savings

| Session | Repeatable actions | What must survive |
| --- | --- | --- |
| Relaxing | Open four YouTube tabs. Play one, switch to another and return. | Audio continues while playing. Paused videos retain position. |
| Studying | Open four or five local PDFs, two or three ChatGPT tabs in one window and one YouTube page. Scroll a PDF, start a reply, leave another prompt unsent and return. | Check page, zoom, streamed response and playback. Record draft recovery separately. |
| Recovery | Repeat after closing a window, quitting and simulating a crash. | Correct window, group, order, selection, navigation and recoverable edits return. |

Repeat the same session three times per browser on one machine. Match versions of the sites, account state and extensions where possible. Record Chrome’s [Memory Saver setting](https://support.google.com/chrome/answer/12929150?hl=en). Include renderer, network and GPU processes, accounting for shared memory once. Sample just before and after five minutes. Confirm that memory falls when a page is released and that returning before the deadline resets the timer.

Compare median memory during active work, after ten minutes idle and after revisiting tabs. Report peaks, reloads and time until input works. Test Chrome as used and with comparable blocking in both browsers. Report each workload separately. A candidate should use less RAM consistently beyond run variation without disrupting work. If savings appear only while idle, investigate active page costs before choosing [Servo](https://doc.servo.org/).

## Proposed parallel work

Use a Rust workspace with one crate per assignment below. Put shared data types and interface definitions in `contracts`. Keep macOS window handling in A, engine bindings in C and Keychain access in D. A small application entry point connects the implementations. The proposed crate boundaries allow tests to substitute a fake engine, clock or store.

**How to assign work.** Give each contributor one row, its matching handoff below and the shared scenarios. B coordinates contract changes and owns the application entry point. Owners control their own crate and tests. Send interface changes to affected owners before merging. Each handoff should list completed behavior, how to run its tests, outstanding failures and the next integration dependency.

Agree on stable window, tab, group and navigation IDs plus sample sessions first. Commands request changes. Events report outcomes. Tabs owns the current state. Give each module owner simulated inputs and expected outputs so work can proceed before the real engine is available.

| Owner | Responsibility and handoff | Independent acceptance test |
| --- | --- | --- |
| A · Interface | Render window snapshots. Map keys, clicks, menus and drag gestures to commands. | Test ⌘T and both move commands in full screen and two windows. |
| B · Tabs and windows | Own order, selection, groups, search and recently closed entries. Send page requests to C and snapshots to A and F. | Reorder a group, move a tab between windows and reopen a closed window in order. |
| C · Engine | Own page handles, PDF and media support, isolation and engine updates. Report navigation, activity and failure by tab and load ID. | Ignore a stale load after close. Verify playback, PDF navigation and renderer crash isolation. |
| D · Identity and autofill | Connect C to persistent site sessions and macOS Keychain. Keep secrets out of visit records. | Sign in, restart and sign out. Never fill a lookalike origin. |
| E · History and bookmarks | Import, deduplicate, search and delete local records. Consume committed visits and serve A. | Import twice, preserve folders and clear one domain without affecting others. |
| F · Recovery | Save versioned window snapshots and engine recovery data. Return restore requests to B. | Interrupt a write and recover the last valid session. Restore a draft in the correct conversation only. |
| G · Memory | Track time away using a testable clock. Ask B to recheck activity before releasing through C. | A tab becoming active during a save cancels release. Keep playback and streaming live. Test both sides of five minutes. |
| H · Blocking | Compile ad and tracker rules for C before navigation. Expose per-site controls to A. | Verify blocking and site exceptions without breaking sign-in or video. |
| I · Benchmarks | Own reproducible sessions, measurements and compatibility reports. | Establish the Chrome baseline independently and repeat on each candidate. |

### Example handoff during study

**Memory → Tabs → Recovery → Engine → Interface**

Switch from a local PDF to ChatGPT. After more than five minutes away, save the file reference, page, zoom and navigation state. Check again that the PDF is still in the background and idle before releasing it. Selecting the tab opens the document at the saved position. If the file moved, offer to locate it.

**Proposed activity rules.** Never unload a visible page. Protect playback, calls, screen sharing, active transfers and a ChatGPT response in progress. Background timers and analytics alone do not count. Recheck as soon as activity ends if five minutes have already passed. Test a tab that resumes playback while recovery is saving.

**Unsent ChatGPT prompt.** Recovery saves a supported draft locally and confirms that it matches the current edit revision. Tabs rechecks that the page is still idle before release. On return, reload the conversation and offer the saved text if the editor is empty. Never send it automatically or overwrite newer text.

**Proposed failure rule.** Keep the page loaded if it has unsaved edits and capture fails, the editor is unsupported or the latest revision cannot be verified. Retry after conditions change. Report how often this prevents unloading. Crash recovery can only recover the last successful save.

**Proposed privacy rule.** Encrypt local drafts with a key protected by Keychain. Bind each draft to its site, account context, conversation and field. If the match is uncertain, withhold autofill. Exclude passwords, payment fields and authentication codes. Delete saved copies on confirmed submission, discard or site data removal.

### Example handoff when reopening a tab

**⇧⌘T → Interface → Tabs → Engine → History**

Tabs takes the latest closed entry, restores its position and requests a fresh page under the original profile. The interface shows it loading. Only a successful page commit records a visit. On failure, keep the tab visible with a retry action. Restoring a URL alone may lose scroll position, form state and back navigation.

An unloaded tab stays in the tab strip. Selecting it resumes that tab without consuming a closed entry. This distinction keeps memory savings from changing what ⇧⌘T does.

## Proposed integration order

1. **Test the risks first.** C, D and H check both engines with sign-in, filtering, PDF reopening and editor recovery. I measures Chrome independently. B coordinates the shared contracts with A, F and G. Pick an engine only after the same tests pass and the comparison shows a credible path to lower memory.
2. **Connect the first window.** All nine owners can use the agreed examples in parallel. Integrate A, B, C, E and H for open, navigate, block, close, reopen and search. Verify that late events cannot alter the wrong page.
3. **Protect user data before enabling automatic unloading.** Connect D and F. Verify sign-in after restart, interrupted writes and draft recovery. Turn on G only after successful and failed saves both behave as expected.
4. **Decide whether the release meets the goal.** I repeats both workloads with unloading on and off. Compare results with Chrome, including active memory, blocking costs and reload delays. Reject silent data loss or interrupted playback. If results overlap normal run variation, repeat the tests and leave the savings claim unproven. Identify costly processes before evaluating a Rust engine.

## Contributor handoffs

### Shared contracts and dependencies

**Build dependencies.** Each crate relies on contracts. Only the application entry point needs every concrete implementation. The arrows below describe runtime messages. They do not require crates to import one another.

| From → To | Message and minimum data | Rule |
| --- | --- | --- |
| A → B → A | Command with window, tab and action → updated window snapshot | Only B changes tab order, groups and selection. |
| B → C → B | Create, navigate or release → committed, failed, activity changed or released | Match tab ID and load ID. Drop callbacks from older loads. |
| C ↔ D and H | Verified page origin for credentials and request context for filtering | D decides whether to offer a fill. H supplies rules. C enforces both at the engine boundary. |
| B → E → A | Committed visit with ID, URL, title and time → search results | Ignore duplicate events. Restoring a background snapshot alone creates no visit. |
| G → B → F → B → C | Idle candidate → save request → saved revision or failure → conditional release | B cancels on focus, activity, navigation or edit changes. C confirms release before B marks the tab unloaded. |
| C and B → I | Timings, process identifiers and lifecycle counts | Exclude credentials, page text and draft contents from reports. |

**Common test session.** In one window, open a local PDF, a ChatGPT conversation and a playing YouTube tab. Select ChatGPT, press ⌘T and expect the new tab between ChatGPT and YouTube. Close the new tab. Leave a draft in ChatGPT and select the PDF. After five minutes plus one second, only ChatGPT may unload, and only with a matching save. Returning to it must leave the recently closed entry intact.

### A–C · Window and page behavior

**A · `shell`.** Start with sample window snapshots and a command recorder. Draw the tab strip, group colors, toolbar, address bar, bookmarks and new tab page. Send menu, pointer and keyboard actions through one command path. Verify the same move shortcut in the tab strip, address bar, ChatGPT editor and Google Docs. Only the first should move a tab.

**B · `tabs`.** Start with a fake engine and in-memory recovery store. Own window state, active selection, ordered groups and a stack of closed tabs and windows. Use stable IDs across moves and fresh load IDs on reload. Verify adjacent insertion, both strip edges, dragging across windows, search and repeated reopen. Reject a stale save confirmation after the tab regains focus.

**C · `engine`.** Provide the same navigation, PDF, activity, save and release operations for each candidate. Keep native handles and threading details private. Deliver a capability comparison covering isolation, updates, blocking, Google access, streaming and draft support. Test a missing PDF, a renderer crash and a late callback after release.

### D–F · Local data and recovery

**D · `identity`.** Use a fake credential store before connecting Keychain. Keep site cookies in the engine’s persistent session. Offer password save, update and fill for verified sites. Verify a locked Keychain, sign-out, a lookalike domain and a restart. Document unsupported login flows.

**E · `library`.** Use synthetic Chrome bookmark and history samples. Propose a local SQLite database for visits and bookmark folders. Preview a read-only import, report unsupported entries and keep the source untouched. Test repeated imports, title and URL search, removal by date or site and folder ordering.

**F · `recovery`.** Use simulated engine snapshots and a temporary store. Save window structure on change and checkpoint supported edits so crash recovery can work before the idle timer fires. Return the saved revision or a specific failure. Test interrupted writes, changed accounts, unsupported fields, newer page text and a missing draft key.

### G–I · Memory, filtering and measurement

**G · `memory`.** Use a simulated clock and activity events. Verify no release at 4:59 or 5:00, eligibility at 5:01, reset on return and immediate reassessment when playback ends. G recommends release. B owns the final decision. Test failed saves and a new edit during release.

**H · `blocking`.** Start with a small test list of allowed and blocked requests. Supply rules to C before the first navigation. Propose a per-site exception and retain the last working rules if an update fails. Check blocked third-party trackers, allowed first-party requests, video playback, Google sign-in and rule memory cost. Document list sources and licenses before distribution.

**I · `benchmarks`.** Start with the Chrome baseline and the two workload scripts described above. Record machine, browser and engine versions, settings, run order and raw measurements. Deliver a comparison by workload and phase, including variation and failures. Flag runs where shared process memory cannot be attributed reliably.
