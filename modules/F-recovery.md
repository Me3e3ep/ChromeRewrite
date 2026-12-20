# F · Recovery

[Project plan](../PLAN.md) · Rust crate `recovery` · macOS first

Save versioned window snapshots and engine recovery data. Return restore requests to B.

## Session assignment

Use simulated engine snapshots and a temporary store. Save window structure on change and checkpoint supported edits so crash recovery can work before the idle timer fires. Return the saved revision or a specific failure. Test interrupted writes, changed accounts, unsupported fields, newer page text and a missing draft key.

Own the `recovery` crate and its tests. B coordinates shared contracts and workspace registration. If a dependency is missing, use a local test double and report the required interface to B. Keep changes to other crates with their owners.

## Requirements and design notes

**Recovery.** Reopen closed tabs and windows. Restore sessions after quit or crash, including back and forward navigation and scroll positions. Save unfinished forms and drafts locally before unloading when possible. Restore the text without submitting it.

**Memory.** Unload a background tab after more than five minutes away unless it is doing useful work, such as playing audio. Keep its place in the strip. A normal reload on return is acceptable.

**Study workflow.** Open local PDF files and use multiple ChatGPT tabs in one window. Restore the reading position after unloading.

Switch from a local PDF to ChatGPT. After more than five minutes away, save the file reference, page, zoom and navigation state. Check again that the PDF is still in the background and idle before releasing it. Selecting the tab opens the document at the saved position. If the file moved, offer to locate it.

**Unsent ChatGPT prompt.** Recovery saves a supported draft locally and confirms that it matches the current edit revision. Tabs rechecks that the page is still idle before release. On return, reload the conversation and offer the saved text if the editor is empty. Never send it automatically or overwrite newer text.

**Proposed failure rule.** Keep the page loaded if it has unsaved edits and capture fails, the editor is unsupported or the latest revision cannot be verified. Retry after conditions change. Report how often this prevents unloading. Crash recovery can only recover the last successful save.

**Proposed privacy rule.** Encrypt local drafts with a key protected by Keychain. Bind each draft to its site, account context, conversation and field. If the match is uncertain, withhold autofill. Exclude passwords, payment fields and authentication codes. Delete saved copies on confirmed submission, discard or site data removal.

## Integration boundaries

| From → To | Message and minimum data | Rule |
| --- | --- | --- |
| G → B → F → B → C | Idle candidate → save request → saved revision or failure → conditional release | B cancels on focus, activity, navigation or edit changes. C confirms release before B marks the tab unloaded. |

Related briefs include [B · Tabs and windows](B-tabs.md), [C · Engine](C-engine.md), [D · Identity and autofill](D-identity.md), [G · Memory](G-memory.md).

## Acceptance checks

- [ ] Interrupt a write and recover the last valid session. Restore a draft in the correct conversation only.
- [ ] A failed save returns failure to B and prevents automatic unloading.
- [ ] A changed conversation, account or edit revision cannot receive the wrong draft.
- [ ] Recovery never submits text or restores sensitive fields.

## Shared integration scenario

**Common test session.** In one window, open a local PDF, a ChatGPT conversation and a playing YouTube tab. Select ChatGPT, press ⌘T and expect the new tab between ChatGPT and YouTube. Close the new tab. Leave a draft in ChatGPT and select the PDF. After five minutes plus one second, only ChatGPT may unload, and only with a matching save. Returning to it must leave the recently closed entry intact.

## Handoff

List changed files, test commands and results. Distinguish checks run with simulated inputs from checks run on macOS with a real engine. Report any missing contracts, remaining failures and the next integration step. Mark unrun checks explicitly.
