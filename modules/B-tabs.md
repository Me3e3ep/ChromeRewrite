# B · Tabs and windows

[Project plan](../PLAN.md) · Rust crate `tabs` · macOS first

Own order, selection, groups, search and recently closed entries. Send page requests to C and snapshots to A and F.

## Session assignment

Start with a fake engine and in-memory recovery store. Own window state, active selection, ordered groups and a stack of closed tabs and windows. Use stable IDs across moves and fresh load IDs on reload. Verify adjacent insertion, both strip edges, dragging across windows, search and repeated reopen. Reject a stale save confirmation after the tab regains focus.

Coordinate shared types in `contracts`, the application entry point and workspace registration. Publish sample inputs and expected events before connecting real modules. Keep neighboring crate implementations with their owners.

## Requirements and design notes

**Chrome interface.** Match the tab strip, toolbar, new tab page, bookmarks bar and folders, context menus, middle clicks, multiple windows and full screen. Include tab search, colored groups, dragging, reordering and moving tabs between windows. Address suggestions are optional.

**Keyboard.** Follow [Chrome shortcuts](https://support.google.com/chrome/answer/157179?hl=en) with two overrides. ⌘T always inserts and selects a blank tab immediately to the right. ⇧⌘← and ⇧⌘→ move the current tab one position. Keep ⌘W for close and ⇧⌘T for reopen. When the address bar, a text field or an editable document has focus, preserve [macOS text selection](https://support.apple.com/en-us/102650) for ⇧⌘← and ⇧⌘→.

**Recovery.** Reopen closed tabs and windows. Restore sessions after quit or crash, including back and forward navigation and scroll positions. Save unfinished forms and drafts locally before unloading when possible. Restore the text without submitting it.

**Memory.** Unload a background tab after more than five minutes away unless it is doing useful work, such as playing audio. Keep its place in the strip. A normal reload on return is acceptable.

**⇧⌘T → Interface → Tabs → Engine → History**

Tabs takes the latest closed entry, restores its position and requests a fresh page under the original profile. The interface shows it loading. Only a successful page commit records a visit. On failure, keep the tab visible with a retry action. Restoring a URL alone may lose scroll position, form state and back navigation.

An unloaded tab stays in the tab strip. Selecting it resumes that tab without consuming a closed entry. This distinction keeps memory savings from changing what ⇧⌘T does.

## Integration boundaries

| From → To | Message and minimum data | Rule |
| --- | --- | --- |
| A → B → A | Command with window, tab and action → updated window snapshot | Only B changes tab order, groups and selection. |
| B → C → B | Create, navigate or release → committed, failed, activity changed or released | Match tab ID and load ID. Drop callbacks from older loads. |
| B → E → A | Committed visit with ID, URL, title and time → search results | Ignore duplicate events. Restoring a background snapshot alone creates no visit. |
| G → B → F → B → C | Idle candidate → save request → saved revision or failure → conditional release | B cancels on focus, activity, navigation or edit changes. C confirms release before B marks the tab unloaded. |
| C and B → I | Timings, process identifiers and lifecycle counts | Exclude credentials, page text and draft contents from reports. |

Related briefs include [A · Interface](A-shell.md), [C · Engine](C-engine.md), [E · History and bookmarks](E-library.md), [F · Recovery](F-recovery.md), [G · Memory](G-memory.md), [I · Benchmarks](I-benchmarks.md).

## Acceptance checks

- [ ] Reorder a group, move a tab between windows and reopen a closed window in order.
- [ ] Opening a tab adjacent to the selected tab updates selection immediately.
- [ ] Reopening two closed entries restores the most recent first. Resuming an unloaded tab leaves this stack intact.
- [ ] A stale engine event or save completion cannot mutate a replacement page.

## Shared integration scenario

**Common test session.** In one window, open a local PDF, a ChatGPT conversation and a playing YouTube tab. Select ChatGPT, press ⌘T and expect the new tab between ChatGPT and YouTube. Close the new tab. Leave a draft in ChatGPT and select the PDF. After five minutes plus one second, only ChatGPT may unload, and only with a matching save. Returning to it must leave the recently closed entry intact.

## Handoff

List changed files, test commands and results. Distinguish checks run with simulated inputs from checks run on macOS with a real engine. Report any missing contracts, remaining failures and the next integration step. Mark unrun checks explicitly.
