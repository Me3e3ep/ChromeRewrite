# C · Engine

[Project plan](../PLAN.md) · Rust crate `engine` · macOS first

Own page handles, PDF and media support, isolation and engine updates. Report navigation, activity and failure by tab and load ID.

## Session assignment

Provide the same navigation, PDF, activity, save and release operations for each candidate. Keep native handles and threading details private. Deliver a capability comparison covering isolation, updates, blocking, Google access, streaming and draft support. Test a missing PDF, a renderer crash and a late callback after release.

Own the `engine` crate and its tests. B coordinates shared contracts and workspace registration. If a dependency is missing, use a local test double and report the required interface to B. Keep changes to other crates with their owners.

## Requirements and design notes

**Architecture.** Start with an existing rendering engine behind a Rust interface. Keep platform services separate so other operating systems can follow. Reconsider a Rust engine such as Servo if the initial approach cannot meet the memory goal.

**Memory.** Unload a background tab after more than five minutes away unless it is doing useful work, such as playing audio. Keep its place in the strip. A normal reload on return is acceptable.

**Study workflow.** Open local PDF files and use multiple ChatGPT tabs in one window. Restore the reading position after unloading.

Test the daily workflows before committing to an engine. Reject candidates that require weaker security, fail essential Google sign-in or cannot reliably run the study workload. Use supported login paths only. Include ad and tracker blocking in the initial comparison. Check whether each engine can enforce rules before page requests leave the browser and report enough information to protect active work.

Compare [WebKit through Wry](https://docs.rs/wry/latest/src/wry/lib.rs.html) and [Chromium through CEF](https://github.com/tauri-apps/cef-rs) on macOS. Check PDF navigation, video playback, ChatGPT streaming, Google Docs edits and recovery. Test whether the adapter exposes enough state, including [WebKit interaction state](https://developer.apple.com/documentation/webkit/wkwebview/interactionstate). Verify each site separately. Neither engine guarantees lower RAM or full Chrome extension support.

Switch from a local PDF to ChatGPT. After more than five minutes away, save the file reference, page, zoom and navigation state. Check again that the PDF is still in the background and idle before releasing it. Selecting the tab opens the document at the saved position. If the file moved, offer to locate it.

**Proposed activity rules.** Never unload a visible page. Protect playback, calls, screen sharing, active transfers and a ChatGPT response in progress. Background timers and analytics alone do not count. Recheck as soon as activity ends if five minutes have already passed. Test a tab that resumes playback while recovery is saving.

## Integration boundaries

| From → To | Message and minimum data | Rule |
| --- | --- | --- |
| B → C → B | Create, navigate or release → committed, failed, activity changed or released | Match tab ID and load ID. Drop callbacks from older loads. |
| C ↔ D and H | Verified page origin for credentials and request context for filtering | D decides whether to offer a fill. H supplies rules. C enforces both at the engine boundary. |
| G → B → F → B → C | Idle candidate → save request → saved revision or failure → conditional release | B cancels on focus, activity, navigation or edit changes. C confirms release before B marks the tab unloaded. |
| C and B → I | Timings, process identifiers and lifecycle counts | Exclude credentials, page text and draft contents from reports. |

Related briefs include [B · Tabs and windows](B-tabs.md), [D · Identity and autofill](D-identity.md), [F · Recovery](F-recovery.md), [G · Memory](G-memory.md), [H · Blocking](H-blocking.md), [I · Benchmarks](I-benchmarks.md).

## Acceptance checks

- [ ] Ignore a stale load after close. Verify playback, PDF navigation and renderer crash isolation.
- [ ] Report supported and missing capabilities separately for WebKit and CEF.
- [ ] A release request produces a confirmation only after the page handle is released.
- [ ] Record actual Google login and PDF restore outcomes separately from simulated tests.

## Shared integration scenario

**Common test session.** In one window, open a local PDF, a ChatGPT conversation and a playing YouTube tab. Select ChatGPT, press ⌘T and expect the new tab between ChatGPT and YouTube. Close the new tab. Leave a draft in ChatGPT and select the PDF. After five minutes plus one second, only ChatGPT may unload, and only with a matching save. Returning to it must leave the recently closed entry intact.

## Handoff

List changed files, test commands and results. Distinguish checks run with simulated inputs from checks run on macOS with a real engine. Report any missing contracts, remaining failures and the next integration step. Mark unrun checks explicitly.
