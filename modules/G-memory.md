# G · Memory

[Project plan](../PLAN.md) · Rust crate `memory` · macOS first

Track time away using a testable clock. Ask B to recheck activity before releasing through C.

## Session assignment

Use a simulated clock and activity events. Verify no release at 4:59 or 5:00, eligibility at 5:01, reset on return and immediate reassessment when playback ends. G recommends release. B owns the final decision. Test failed saves and a new edit during release.

Own the `memory` crate and its tests. B coordinates shared contracts and workspace registration. If a dependency is missing, use a local test double and report the required interface to B. Keep changes to other crates with their owners.

## Requirements and design notes

**Memory.** Unload a background tab after more than five minutes away unless it is doing useful work, such as playing audio. Keep its place in the strip. A normal reload on return is acceptable.

Switch from a local PDF to ChatGPT. After more than five minutes away, save the file reference, page, zoom and navigation state. Check again that the PDF is still in the background and idle before releasing it. Selecting the tab opens the document at the saved position. If the file moved, offer to locate it.

**Proposed activity rules.** Never unload a visible page. Protect playback, calls, screen sharing, active transfers and a ChatGPT response in progress. Background timers and analytics alone do not count. Recheck as soon as activity ends if five minutes have already passed. Test a tab that resumes playback while recovery is saving.

**Unsent ChatGPT prompt.** Recovery saves a supported draft locally and confirms that it matches the current edit revision. Tabs rechecks that the page is still idle before release. On return, reload the conversation and offer the saved text if the editor is empty. Never send it automatically or overwrite newer text.

**Proposed failure rule.** Keep the page loaded if it has unsaved edits and capture fails, the editor is unsupported or the latest revision cannot be verified. Retry after conditions change. Report how often this prevents unloading. Crash recovery can only recover the last successful save.

## Integration boundaries

| From → To | Message and minimum data | Rule |
| --- | --- | --- |
| G → B → F → B → C | Idle candidate → save request → saved revision or failure → conditional release | B cancels on focus, activity, navigation or edit changes. C confirms release before B marks the tab unloaded. |

Related briefs include [B · Tabs and windows](B-tabs.md), [C · Engine](C-engine.md), [F · Recovery](F-recovery.md).

## Acceptance checks

- [ ] A tab becoming active during a save cancels release. Keep playback and streaming live. Test both sides of five minutes.
- [ ] At 5:00 the tab stays loaded. At 5:01 an idle background tab is eligible.
- [ ] Returning resets the timer. Playback, calls, transfers and active responses defer release.
- [ ] Simulate a failed save and show that the coordinated flow never issues release.

## Shared integration scenario

**Common test session.** In one window, open a local PDF, a ChatGPT conversation and a playing YouTube tab. Select ChatGPT, press ⌘T and expect the new tab between ChatGPT and YouTube. Close the new tab. Leave a draft in ChatGPT and select the PDF. After five minutes plus one second, only ChatGPT may unload, and only with a matching save. Returning to it must leave the recently closed entry intact.

## Handoff

List changed files, test commands and results. Distinguish checks run with simulated inputs from checks run on macOS with a real engine. Report any missing contracts, remaining failures and the next integration step. Mark unrun checks explicitly.
