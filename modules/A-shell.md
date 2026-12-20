# A · Interface

[Project plan](../PLAN.md) · Rust crate `shell` · macOS first

Render window snapshots. Map keys, clicks, menus and drag gestures to commands.

## Session assignment

Start with sample window snapshots and a command recorder. Draw the tab strip, group colors, toolbar, address bar, bookmarks and new tab page. Send menu, pointer and keyboard actions through one command path. Verify the same move shortcut in the tab strip, address bar, ChatGPT editor and Google Docs. Only the first should move a tab.

Own the `shell` crate and its tests. B coordinates shared contracts and workspace registration. If a dependency is missing, use a local test double and report the required interface to B. Keep changes to other crates with their owners.

## Requirements and design notes

**Chrome interface.** Match the tab strip, toolbar, new tab page, bookmarks bar and folders, context menus, middle clicks, multiple windows and full screen. Include tab search, colored groups, dragging, reordering and moving tabs between windows. Address suggestions are optional.

**Keyboard.** Follow [Chrome shortcuts](https://support.google.com/chrome/answer/157179?hl=en) with two overrides. ⌘T always inserts and selects a blank tab immediately to the right. ⇧⌘← and ⇧⌘→ move the current tab one position. Keep ⌘W for close and ⇧⌘T for reopen. When the address bar, a text field or an editable document has focus, preserve [macOS text selection](https://support.apple.com/en-us/102650) for ⇧⌘← and ⇧⌘→.

**Built-in tools.** Implement adjacent tabs and keyboard rearrangement directly. The four named Chrome extensions need not run. Include native ad and tracker blocking from the first release.

**Study workflow.** Open local PDF files and use multiple ChatGPT tabs in one window. Restore the reading position after unloading.

## Integration boundaries

| From → To | Message and minimum data | Rule |
| --- | --- | --- |
| A → B → A | Command with window, tab and action → updated window snapshot | Only B changes tab order, groups and selection. |
| B → E → A | Committed visit with ID, URL, title and time → search results | Ignore duplicate events. Restoring a background snapshot alone creates no visit. |

Related briefs include [B · Tabs and windows](B-tabs.md), [E · History and bookmarks](E-library.md), [H · Blocking](H-blocking.md).

## Acceptance checks

- [ ] Test ⌘T and both move commands in full screen and two windows.
- [ ] Each gesture emits one command for the intended window and tab.
- [ ] Text selection remains native in editable content.
- [ ] Rendering a new snapshot preserves focus and matches the supplied group order.

## Shared integration scenario

**Common test session.** In one window, open a local PDF, a ChatGPT conversation and a playing YouTube tab. Select ChatGPT, press ⌘T and expect the new tab between ChatGPT and YouTube. Close the new tab. Leave a draft in ChatGPT and select the PDF. After five minutes plus one second, only ChatGPT may unload, and only with a matching save. Returning to it must leave the recently closed entry intact.

## Handoff

List changed files, test commands and results. Distinguish checks run with simulated inputs from checks run on macOS with a real engine. Report any missing contracts, remaining failures and the next integration step. Mark unrun checks explicitly.
