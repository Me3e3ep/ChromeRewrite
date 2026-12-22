# Shortcut, menu bar and context menu parity audit

Checked 2026-12-22 against `origin/main` at `88c2120`. This is an audit only. No production code, tests or other reports changed. Line numbers refer to `88c2120`.

**Sources (read 2026-12-22).**
- [Chrome keyboard shortcuts, Mac section](https://support.google.com/chrome/answer/157179?hl=en&co=GENIE.Platform%3DDesktop). The page shows no "last updated" date. The Mac section was read in full. Rows cite it as **Help**.
- Chromium `main` sources, read through the GitHub mirror: [`chrome/browser/ui/cocoa/main_menu_builder.mm`](https://source.chromium.org/chromium/chromium/src/+/main:chrome/browser/ui/cocoa/main_menu_builder.mm) (menu bar, cited as **MMB**) and [`chrome/browser/ui/tabs/tab_menu_model.cc`](https://source.chromium.org/chromium/chromium/src/+/main:chrome/browser/ui/tabs/tab_menu_model.cc) (tab context menu, cited as **TMM**). Both were read in full. Page context menu item names come from a summary of [`render_view_context_menu.cc`](https://source.chromium.org/chromium/chromium/src/+/main:chrome/browser/renderer_context_menu/render_view_context_menu.cc) and are cited as **RVCM (summary)**. Check them against that source before quoting exact strings.
- Rows marked **Assumption** rest on observed Chrome behavior with no source read in this pass.

**Known gaps not repeated in detail.** [desktop-gaps.md](https://github.com/Me3e3ep/ChromeRewrite/blob/8f973d5/research/desktop-gaps.md) CG06 already lists ⌥⌘←/→, ⌘1–9, ⇧⌘W, ⌘[ and ⌘], ⌘R, ⇧⌘R, zoom, ⇧⌘J, ⇧⌘B, ⌥⌘I, ⌃←/→ and "Move to another window". CG13 covers zoom and VoiceOver, and CG16 covers developer tools. These rows say **known (CG06)** and are still open at `88c2120`. The keyboard and accessibility gaps inside the dropdown menus are in [menu-keyboard.md](https://github.com/Me3e3ep/ChromeRewrite/blob/fccfbe8/research/menu-keyboard.md) and are not repeated.

**Owners.** Module letters follow the [module table](../README.md#starting-a-parallel-session). A is `crates/shell`. `app/` and `crates/contracts` belong to the B owner (the main chat). Fixes that add a `Command` variant are marked **contract**.

## Top 10 by value

| # | Gap | Severity | Status | Owner |
|---|---|---|---|---|
| 1 | **Links never open new tabs or windows.** ⌘-click, ⇧⌘-click, ⇧-click, middle-click and `target=_blank` all load in the current tab or do nothing. WebKit's own "Open Link in New Window" item takes the same path. | High | New, verified | app, B, contract |
| 2 | **⌘Z and ⇧⌘Z do nothing anywhere.** The Edit menu has no Undo or Redo item, so typing cannot be undone in the address field, web forms, ChatGPT prompts, Find or Library fields. | High | New, verified | app |
| 3 | **The page loses keyboard focus after a tab click or an address entry.** Space, Page Down, the arrow keys, Home and End then do nothing until the user clicks the page. | High | New, verified | A, app |
| 4 | **Core navigation keys are still missing:** ⌘R, ⇧⌘R, Esc to stop loading, ⌘[ and ⌘], ⌘1–9, ⌥⌘←/→ and ⇧⌘W. None of them has a menu item. | High | Known (CG06) except Esc, still open | app, A |
| 5 | **⌘Q quits at once and loses every tab.** There is no confirm-to-quit option and no automatic restore. ⌘Q sits next to ⌘W. | High | New (makes CG05 worse) | app, F |
| 6 | **Standard Mac menus are missing:** no Window menu (⌘M, Zoom, window list, Bring All to Front), no Hide (⌘H, ⌥⌘H) and no Help menu search. ⌘W cannot close the Bookmark Manager, History or Downloads windows. | Medium-High | New, verified | app |
| 7 | **The tab context menu has 3 of Chrome's ~12 items.** Reload, Duplicate, Close Other Tabs, Close Tabs to the Right, New Tab to the Right, Pin, Mute and Move to New Window are missing. Dragging a tab out of the strip does nothing. | Medium | Partly known (CG06 "move to window") | A, B, contract |
| 8 | **Find has no ⌘G, ⇧⌘G, ⌘E or ⌘J** and is not in the Edit menu. Repeating a search needs the mouse or Return inside the find field. | Medium | New | A, app |
| 9 | **Double-clicking empty tab-strip space does nothing.** Chrome and macOS zoom or minimize the window, following the system "double-click a window's title bar" setting. | Medium | New, verified by hit test | A |
| 10 | **Bookmarks and history entries open only in the current tab.** ⌘-click and middle-click do not open a new tab, bookmark bar buttons have no right-click menu, and History menu entries ignore ⌘. | Medium | New | A, app |

Also worth fixing soon:
- ⇧⌘⌫ may not match its menu item on a real Delete key. In a text field it would then delete to the start of the line. See [S-32](#s-32).
- Every window is titled "Rust Browser". See [I-07](#interactions).
- ⌘Return in the address field does nothing.
- Tab does not move between links by default.
- The Back and Forward buttons have no history menu.

## How this was checked

- **Code reading:** `app/native/Browser.m` (main menu, WebKit policy, window creation), `app/native/Transfers.h` (WKUIDelegate), `crates/shell/native/Shell.m` (key monitor `-key:`, tab, group and strip mouse handling, menus) and `crates/shell/native/Library.m`.
- **Synthetic key fixture** (`shell_keys.m`, scratch only). It embeds `Shell.m` from a `git archive` of `88c2120`, as `crates/shell/tests/native/omnibox.m` does, and installs a copy of the main menu from `Browser.m:1213-1256` whose items record their actions. Each key is posted to the AppKit queue and dispatched with `-[NSApp sendEvent:]`, so the shell's local key monitor, the menu key equivalents and the first responder each see it in the real order. A `PageStub` view stands in for the WKWebView. It records the selectors `interpretKeyEvents:` produces, which shows what would fall through to WebKit. 72 keys were checked with the page focused, plus focus, address field, strip and second-window checks.
- **WebKit fixture** (`webkit_audit.m`, scratch only). It uses an ephemeral data store and a synthetic HTML string with a `https://base.test/` base URL. It cancels every navigation and records each `WKNavigationAction`'s modifiers, button and target frame. The outcome column applies the policy from `Browser.m:226-246` and `Transfers.h:296-307`. Context menus were captured in `willOpenMenu:withEvent:` and cancelled. Nothing loaded from the network.
- **Undo probes** (`undo_probe.m`, `undo_web.m`): an NSTextField and a WKWebView textarea, each run with and without an Undo menu item.
- **Delete-key probe** (`del_probe.m`): matches a ⇧⌘⌫ menu item against a synthetic Delete key event.
- Fixtures, run logs and build commands are in the shared side-session notes folder under `refine-shortcuts/`, outside Git. None were added to the repo.

Nothing in this pass ran the real app, a profile, the user's browser or a live site.

**Needs a physical keyboard or mouse:**
- Globe/Fn-F, which was tested synthetically before
- ⌘` window cycling, which macOS delivers as a system hot key
- ⌃F2, ⌃←/→ (which Mission Control takes by default) and holding Esc
- the ⇧⌘⌫ match on a real Delete key
- a hardware middle click on a web link
- double-click zoom, dragging a tab out and dragging links to the strip

## Legend

- **W:** implemented and working (synthetic or code evidence)
- **D:** implemented but different from Chrome
- **M:** missing
- **N/A:** deliberately out of scope (profiles, incognito, extensions)

Every M or D row carries a severity: **H** high, **M** medium, **L** low.

## 1. Keyboard shortcuts (Chrome Help, Mac section)

"Fixture" quotes what `shell_keys.m` recorded with the page focused. "No handler" means no shell command, no menu action and a `noop:` fall-through, which is a beep in AppKit.

### Tabs and windows

| ID | Chrome (Help) | Status | Evidence at 88c2120 | Sev | Minimal fix | Owner |
|---|---|---|---|---|---|---|
| S-01 | ⌘N new window | W | Monitor `Shell.m:1817` sends `window`. A File ▸ New Window ⌘N item also exists (`Browser.m:1219`). The monitor runs first, so the command fires once. | | | |
| S-02 | ⇧⌘N new Incognito window | N/A | Fixture: no handler. | L | Out of scope (CG14). A `nonPersistentDataStore` window could cover it later. | app |
| S-03 | ⌘T new tab and jump to it | W | `Shell.m:1815`. PLAN overrides the position (the new tab goes next to the current one). | | | |
| S-04 | ⇧⌘T reopen closed tabs in order | W | `Shell.m:1828`, `tabs/src/lib.rs:222`. | | | |
| S-05 | ⌥⌘→ / ⌥⌘← next or previous tab | M | Fixture: no handler. Known (CG06). | H | Tab ▸ Next Tab and Previous Tab items with ⌥⌘→/⌥⌘← whose action sends `select` for the neighbouring tab, reusing the wraparound in `Shell.m:1772-1782`. Chrome also accepts ⇧⌘] and ⇧⌘[ (Assumption). | app, A |
| S-06 | ⌘1–⌘8 jump to tab N | M | Fixture: ⌘1, ⌘2 no handler. Known (CG06). | H | In `-key:` (or as hidden menu items), ⌘1–8 sends `select` for `tabs[n-1]` and ⌘9 for the last tab. Count tabs inside collapsed groups too, as Chrome does (Assumption). | A |
| S-07 | ⌘9 last tab | M | Fixture: no handler. Known (CG06). | H | As S-06. | A |
| S-08 | ⌘[ or ⌘← back | M | ⌘[ has no handler. ⌘← falls through as `moveToLeftEndOfLine:`, which does nothing on a non-editable page. Known (CG06). | H | History ▸ Back ⌘[ item targeting the key ShellView and sending `back` (the same path as `pageControl:`, `Shell.m:1345`). Add ⌘← only when the first responder is not editable. | app, A |
| S-09 | ⌘] or ⌘→ forward | M | As S-08. | H | History ▸ Forward ⌘]. | app, A |
| S-10 | ⌘W close tab or pop-up | D | Closes the tab in browser windows (`Shell.m:1816`). The monitor handles only events for its own window (`Shell.m:858`), and the main menu has no ⌘W item. Fixture: ⌘W in a second plain window left it open, so ⌘W does not close the Bookmark Manager, History or Downloads windows, or the Tab Search popover. | M | File ▸ Close Tab ⌘W as a menu item. Its validation returns NO for non-browser windows so ⌘W falls to File ▸ Close Window (`performClose:`). | app |
| S-11 | ⇧⌘W close window | M | Fixture: no handler. Known (CG06). | M | File ▸ Close Window ⇧⌘W with `performClose:` and a nil target. | app |
| S-12 | ⌘M minimize | M | Fixture: no handler. There is no Window menu (`windowsMenu=nil`). | M | Standard Window menu: Minimize ⌘M (`performMiniaturize:`), Zoom, Bring All to Front, and `NSApp.windowsMenu`. | app |
| S-13 | ⌘H hide app | M | Fixture: no handler. The app menu has only Tab Diagnostics and Quit (`Browser.m:1214-1216,1239`). | M | App menu: Hide ⌘H (`hide:`), Hide Others ⌥⌘H (`hideOtherApplications:`), Show All. | app |
| S-14 | ⌘Q quit | D | Works (`Browser.m:1216`). It quits with no confirmation and loses every tab (no automatic restore, CG05). | H | See I-05. | app, F |
| S-15 | ⌃⇧PgUp / ⌃⇧PgDn move tab | M | Fixture: no handler. | L | Map them to the existing `move` command, as ⇧⌘←/→ already does (`Shell.m:1829-1838`), but without requiring strip focus. They don't conflict with text editing. | A |
| S-16 | Fn-F full screen | W | `Shell.m:1784-1786`. The synthetic test passed (`ff5b500`). The physical Globe key is unverified. | | | |
| S-17 | Fn-F or hold Esc to leave full screen | D | Fn-F toggles. Holding Esc does nothing (it reaches WebKit as `cancelOperation:`). There is no View ▸ Enter Full Screen ⌃⌘F item (MMB). Fixture: ⌃⌘F no handler. | L | View ▸ Enter Full Screen ⌃⌘F (`toggleFullScreen:`). AppKit then retitles the item itself. | app |
| S-18 | Space or Return on a focused group header | W | `Shell.m:1795-1797`. | | | |
| S-19 | ⌃←/→ move focused tab or group | D | PLAN overrides this with ⇧⌘←/→ under strip focus (`Shell.m:1829-1838`, fixture `move 1 2 2`). ⌃→ has no handler. By default macOS Mission Control takes ⌃←/→, so most users can't use Chrome's key anyway. Known (CG06). | L | Keep the override. Optionally accept ⌃←/→ under strip focus as well. | A |
| S-20 | ⌃Tab / ⌃⇧Tab cycle tabs (not on the Mac Help page) | W | `Shell.m:1772-1782`. Fixture: `select 1 3`. After it the first responder is the window (`makeFirstResponder:nil`), and the page gets focus back only through `present_window` (see I-01). | | | |

### Chrome feature shortcuts

| ID | Chrome (Help) | Status | Evidence | Sev | Minimal fix | Owner |
|---|---|---|---|---|---|---|
| S-21 | ⇧⌘B show/hide bookmarks bar | M | Fixture: no handler. The bar is drawn whenever bookmarks exist. Known (CG06). | L | View ▸ Always Show Bookmarks Bar ⇧⌘B, a checkmark item backed by a user default that `layoutBookmarks` reads. | app, A |
| S-22 | ⌥⌘B Bookmark Manager | W | `Browser.m:1253-1255`. Fixture: menu action fired. | | | |
| S-23 | ⌘, Settings | M | Fixture: no handler. The app has no settings surface. | L | Defer until settings exist. Then App ▸ Settings… ⌘,. | app |
| S-24 | ⌘Y History | D | Opens a native History window (`Browser.m:1244`), where Chrome opens a page in a new tab. | L | Keep, since it's a native design choice. Make sure ⌘W closes it (S-10). | |
| S-25 | ⇧⌘J Downloads | M | Fixture: no handler. The toolbar button and the three-dot item open the list. Known (CG06). | M | Window ▸ Downloads ⇧⌘J calling `openDownloadsFolder:` on the key ShellView. Chrome's Mac menu places Downloads under Window (MMB). | app |
| S-26 | ⌘F Find | W | `Shell.m:1814`. Not in any menu. | | Add Edit ▸ Find ▸ Find… ⌘F for discoverability (S-27). | app |
| S-27 | ⌘G next match | M | Fixture: no handler. `findNext:` exists (`Shell.m:1759`), but no menu item or key reaches it. Return in the find field works (`Shell.m:1612`). | M | Edit ▸ Find submenu (MMB): Find ⌘F, Find Next ⌘G, Find Previous ⇧⌘G, Use Selection for Find ⌘E, Jump to Selection ⌘J. Each targets the key ShellView. ⌘G opens Find when it is closed. | app, A |
| S-28 | ⇧⌘G previous match | M | As S-27. | M | As S-27. | app, A |
| S-29 | ⌘E search for the selected text | M | Fixture: no handler. | L | As S-27. Put the selection on the find pasteboard and run Find. | app, A |
| S-30 | ⌥⌘I Developer Tools | M | Known (CG16). | L | See CG16 (per-tab `inspectable`). | app, C |
| S-31 | ⇧⌘M switch profile or guest | N/A | Profiles are deferred (CG14). | | | |
| <a id="s-32"></a>S-32 | ⇧⌘⌫ Delete Browsing Data | D | The item exists, with key equivalent `NSBackspaceCharacter` (`Browser.m:1245-1247`). **In the fixture a synthetic Delete key (0x7F, key code 51) did not match it.** It fell through as `deleteToBeginningOfLine:`. `del_probe.m` reproduces this: a 0x08 item matches only 0x08 events, and a 0x7F item matches 0x7F events. If real hardware behaves the same, ⇧⌘⌫ in the address field or a web editor deletes text instead. In the History or Bookmarks window, `LibraryOutline/LibraryTable keyDown:` (`Library.m:201-215`) ignore modifiers, so ⇧⌘⌫ would delete the selected rows. | M (verify) | Check on a physical keyboard first. If confirmed, set the key equivalent to `NSDeleteCharacter`, or add a hidden alternate item with 0x7F, and limit the Library delete handlers to plain Delete and ⌘⌫. | app, A |
| S-33 | ⌃F2 focus the menu bar | W (system) | macOS handles it when keyboard navigation is on. Not tested. | | Physical check. | |
| S-34 | ⌥⌘↑/↓ cycle focus between toolbars and dialogs | M | Fixture: ⌥⌘↑ no handler. | L | Cycle the first responder: page → address → strip focus. | A |
| S-35 | F7 caret browsing, ⌥⇧⌘A inactive dialogs, ⌥⇧⌘I feedback, ⌥⌘N split view | M / N/A | Not implemented. WebKit has no public caret-browsing switch, and the others are Chrome services. | L | None proposed. | |

### Address bar ("Search shortcuts" on the Help page)

| ID | Chrome (Help) | Status | Evidence | Sev | Minimal fix | Owner |
|---|---|---|---|---|---|---|
| S-36 | Type text and press Return to search | W | `Shell.m:1635-1645`, `Browser.m:248-258`. | | | |
| S-37 | Keyword + Tab for a different engine | M | There is only one engine. | L | None. Chrome-specific. | |
| S-38 | site name + ⌃Return adds www. and .com | M | Fixture: ⌃Return sent no command. | L | In `control:textView:doCommandBySelector:`, handle `insertNewline:` with ⌃ and rewrite a bare word to `www.<word>.com`. | A |
| S-39 | ⌃⇧Return opens that in a new window | M | No command. | L | As S-38, plus a new window (needs the contract from #1). | A, contract |
| S-40 | ⌘Return opens in a new background tab | M | Fixture: ⌘Return in the address field sent **no command at all**, so it doesn't even navigate. | M | On ⌘Return, send the background-tab variant of `opentab` (see #1). Until then, treat it like Return. | A, contract |
| S-41 | ⌘L jump to the address bar | W | `Shell.m:1818-1823`, omnibox native test. | | | |
| S-42 | ↑/↓ through suggestions, Return to accept, Esc to restore | W | `Shell.m:1614-1632`. | | | |
| S-43 | Tab / ⇧Tab through suggestion actions | D | Not handled. Tab leaves the field. | L | Optional. The suggestions have no action buttons. | A |
| S-44 | ⇧Fn⌫ removes a highlighted prediction | M | Not handled. | L | With a history suggestion highlighted, send `deleteForward:` with ⇧ to library deletion of that visit. | A, E |
| S-45 | ⌥⌘F search the web | M | Fixture: no handler. | L | Focus the address field with its text selected, as ⌘L does. | A |

### Webpage shortcuts

| ID | Chrome (Help) | Status | Evidence | Sev | Minimal fix | Owner |
|---|---|---|---|---|---|---|
| S-46 | ⌘P print | M | Fixture: no handler. | M | File ▸ Print… ⌘P: `-[WKWebView printOperationWithPrintInfo:]` for web pages, `-[PDFView print:]` for PDFs. | app, C |
| S-47 | ⌘S save page | M | Fixture: no handler. | L | File ▸ Save Page As… ⌘S: `createWebArchiveDataWithCompletionHandler:` or `createPDF` for web pages, copy the file for PDFs. | app, C |
| S-48 | ⌥⌘P page setup, ⇧⌘I email page link | M | No handler. | L | `runPageLayout:`, and a `mailto:` link through NSSharingService. | app |
| S-49 | ⌘R reload (MMB View ▸ Reload, not on the Mac Help list) | M | Fixture: no handler. The toolbar button works (`Shell.m:1345-1349`). Known (CG06). | H | View ▸ Reload ⌘R sending `reload`. | app, A |
| S-50 | ⇧⌘R reload ignoring cache | M | Fixture: no handler. Known (CG06). | M | View ▸ Reload Ignoring Cache ⇧⌘R (an alternate item, per MMB). Needs `reloadFromOrigin` in C, a new `reload-hard` page control. | app, C |
| S-51 | Esc stops loading | M | Fixture: Esc reaches the page as `cancelOperation:`. WKWebView ignores it, and the shell checks no loading state. Only the toolbar Stop button calls `stopNavigation` (`Shell.m:1347`, `Browser.m:641-643`). | M | View ▸ Stop ⌘. item. While the page is loading and the page or strip is focused, have Esc call `stopNavigation`. Let WebKit see Esc first when a page element is focused (Assumption: Chrome passes Esc to the page first). | A |
| S-52 | Tab / ⇧Tab through clickable items | D | WebKit's default `tabFocusesLinks` is NO. Tab skips links unless macOS keyboard navigation is on. Chrome tabs through links by default. Code: no preference is set. | M | Set `WKPreferences.tabFocusesLinks = YES` in the page configuration (macOS 12.3+). | app, C |
| S-53 | ⌘O open a file | D | Opens PDFs only (`Browser.m:1381-1389`, `allowedContentTypes = @[UTTypePDF]`). Chrome opens HTML, text and images too. | L | Accept `public.html`, `public.plain-text` and `public.image` as `file:` URLs in a WKWebView with read access granted to that file only. | app, C |
| S-54 | ⌥⌘U view source, ⌥⌘J console | M | Fixture: no handler. | L | View ▸ Developer submenu. View Source can open `view-source:`… WebKit doesn't support it, so use Web Inspector (CG16). | app |
| S-55 | ⌘D bookmark | W | `Browser.m:1252`. Fixture: menu action fired. | | | |
| S-56 | ⇧⌘D bookmark all tabs | M | Fixture: no handler. | L | Bookmarks ▸ Bookmark All Tabs… ⇧⌘D: library creates a folder holding the window's tab URLs. | app, E |
| S-57 | ⌘+ / ⌘− / ⌘0 zoom | M | Fixture: all three have no handler. Known (CG13). | M | See CG13. View ▸ Zoom In/Out/Actual Size. | app, C |
| S-58 | Space / ⇧Space scroll one screen | D | It works when the WKWebView is the first responder (WebKit fixture: one Space gave `scrollY=660`). **After clicking a tab or submitting the address field, the page is not first responder, so Space does nothing** (I-01, I-02). | H | See I-01 and I-02. | A, app |
| S-59 | Home / End, Page Up / Page Down, ⌘↑ / ⌘↓ | D | WebKit binds them (fixture: `scrollToBeginningOfDocument:`, `scrollPageDown:`, `moveToBeginningOfDocument:`). Same focus caveat as S-58. | H | As S-58. | A, app |
| S-60 | ⌥←/→, ⌥⌫ in text fields | W | AppKit and WebKit text system. | | | |
| S-61 | ⇧⌘H home page | M | No handler. There is no home page setting. | L | Open the new tab page in the current tab (History ▸ Home, MMB). | app, A |
| S-62 | ⌘Z / ⇧⌘Z undo and redo (MMB Edit, not on the Help list) | M | **The Edit menu has no Undo or Redo item** (`Browser.m:1221-1226`). `interpretKeyEvents` maps ⌘Z to `noop:` (fixture). Probes: NSTextField typed `abc`, ⌘Z still left `abc`, and with an Undo item it became empty. A WKWebView textarea typed `xy`, ⌘Z still left `xy`, and with an Undo item it became empty. | H | Add Undo ⌘Z and Redo ⇧⌘Z (nil target, `undo:` / `redo:`) at the top of Edit, plus Delete and Paste and Match Style ⌥⇧⌘V (MMB). | app |

### Mouse shortcuts (Help "Mouse shortcuts")

| ID | Chrome (Help) | Status | Evidence | Sev | Minimal fix | Owner |
|---|---|---|---|---|---|---|
| S-63 | ⌘-click a link: new background tab | M | WebKit fixture: real NSEvent ⌘-click reports `cmd=1 button=1 targetFrame` set. `decidePolicyForNavigationAction` (`Browser.m:226-246`) never reads `modifierFlags`, so the link **loads in the current tab**. | H | In `decidePolicy…`, for `WKNavigationTypeLinkActivated` with ⌘, or `buttonNumber==2`, cancel and send `opentab <wid> <tid> <hexurl> bg`. **Contract:** `Command::OpenTab(WindowId, TabId /*after*/, String, bool /*background*/)`. tabs inserts it after the opener, and after the opener's earlier opened tabs for Chrome's ordering (Assumption). | app, B, contract |
| S-64 | ⇧⌘-click a link: new tab, jump to it | M | Fixture: `cmd=1 shift=1`, same tab. | H | As S-63 with `fg`. | app, B |
| S-65 | ⇧-click a link: new window | M | Fixture: `shift=1`, same tab. | M | Send `window` followed by the URL, or add a `Command::OpenWindow(String)`. | app, B, contract |
| S-66 | ⌥-click a link: download | W | `Transfers.h:303-305`. Fixture: `opt=1 -> download`. | | | |
| S-67 | Middle-click a link: background tab (Assumption: on the Windows/Linux Help list, standard Chrome behavior on Mac) | M | Fixture: a middle-button `otherMouseDown:` on a link produced **no navigation action**. Hardware check pending. | H | Implement S-63. If WebKit doesn't produce a navigation action for a middle click, use an `auxclick` user script that posts the link href to a script message handler. | app, C |
| S-68 | `target=_blank` and `window.open` | D | Fixture: `targetFrameNil=1`. `Browser.m:240-243` cancels and `loadRequest`s it in the **same view**. `Transfers.h` implements no `createWebViewWithConfiguration`, so script-opened windows such as OAuth pop-ups get null (Assumption from the code, not run). Chrome opens a foreground tab, or a pop-up window for `window.open` with features. | H | Implement `webView:createWebViewWithConfiguration:…` that creates the page through the coordinator with the supplied configuration (WebKit requires that configuration). For plain `_blank` without features, use `opentab fg`. | app, C, B, contract |
| S-69 | Drag a link to a tab, or to blank strip space | M | `registerForDraggedTypes` appears nowhere in `crates/shell` or `app`. | M | Register the strip for `NSPasteboardTypeURL`. Dropping on a tab sends `nav` to that tab, and dropping on blank space sends `opentab fg` at the drop index. | A, contract |
| S-70 | Drag a tab out of the strip: new window | M | `TabButton mouseDown:` stops (`Shell.m:247`, `break`) when the drop lands outside any window's strip. | M | When no destination strip exists, send a new `Command::Detach(WindowId, TabId, Point)`. tabs creates a window and moves the tab, and the shell places the window at the drop point. **Contract.** | A, B, contract |
| S-71 | Drag a tab into another window | W | `moveto` (`Shell.m:257`). The `group_drag` and `drag` native tests cover it. | | | |
| S-72 | Esc while dragging puts the tab back | M | The drag loop ignores key events (`Shell.m:235`). | L | Add `NSEventMaskKeyDown` to the mask and abort on Esc. | A |
| S-73 | Drag the address to the bookmarks bar | M | The site button is not a drag source. | L | Make the site button an `NSDraggingSource` for the URL, and accept drops on the bookmarks bar (library `add` at an index). | A, E |
| S-74 | Right-click or hold Back/Forward for history | M | `pageControl:` handles a plain click only (`Shell.m:1345`). | M | On right-click or a 0.5 s hold, pop up an `NSMenu` built from `web.backForwardList.backList` and call `goToBackForwardListItem:` (an engine-side page control). | A, C |
| S-75 | Double-click blank tab-strip space: maximize or zoom | M | The fixture hit test shows `TabStripView` covering the top edge. Its `mouseDown:` always calls `performWindowDragWithEvent:` (`Shell.m:115`) with no `clickCount` check, so a double click does nothing. | M | If `event.clickCount==2`, read `AppleActionOnDoubleClick` from `NSGlobalDomain` (`Maximize` → `performZoom:`, `Minimize` → `performMiniaturize:`, `None` → nothing). Otherwise drag. | A |
| S-76 | Middle-click a tab: close | W | `Shell.m:271-273`. | | | |
| S-77 | ⌘-click or ⇧-click tabs: multi-select (Assumption) | M | Not implemented. Every click selects one tab. | L | Later, with group and close actions on a selection. | A, B |
| S-78 | ⌘` cycle windows | W (system, unverified) | Windows are standard NSWindows, and macOS delivers ⌘` as a system hot key. It can't be synthesized through `sendEvent:`. | | Physical check. With every window titled "Rust Browser", the windows are hard to tell apart (I-07). | |

## 2. Menu bar (Chrome MMB order: App, File, Edit, View, History, Bookmarks, Profiles, Tab, Window, Help)

The app's menu bar after `finishLaunching`, from the fixture, is below. AppKit adds AutoFill, Start Dictation… and Emoji & Symbols to the Edit menu by itself. `windowsMenu`, `servicesMenu` and `helpMenu` are all nil.

```
Browser:   Tab Diagnostics · Quit Browser ⌘Q
File:      New Window ⌘N · Open PDF… ⌘O · Import Bookmarks… · — · Save/Review/Delete ChatGPT Draft… ·
           Start/Stop Automatic ChatGPT Backup · — · Save Tab Session… · Restore Saved Tabs
Edit:      Cut ⌘X · Copy ⌘C · Paste ⌘V · Select All ⌘A · — · AutoFill ▸ · Start Dictation… · Emoji & Symbols
History:   Show All History ⌘Y · Clear Browsing Data… ⇧⌘⌫ · — · (25 recent visits)
Bookmarks: Bookmark This Tab… ⌘D · Bookmark Manager ⌥⌘B
```

| Menu | Chrome items (MMB, in order) | App today | Status | Sev | Minimal fix |
|---|---|---|---|---|---|
| App | About · Settings… ⌘, · Clear Browsing Data… · Import Settings… · Services ▸ · Hide ⌘H · Hide Others ⌥⌘H · Show All · Warn Before Quitting · Quit ⌘Q | Tab Diagnostics, Quit | M (About, Services, Hide ×3, Confirm to Quit) | M | Add About (`orderFrontStandardAboutPanel:`), Services (`NSApp.servicesMenu`), Hide, Hide Others, Show All and a Warn Before Quitting toggle (I-05). Move Tab Diagnostics under Window or Help to keep the app menu standard. |
| File | New Tab ⌘T · New Window ⌘N · New Incognito Window ⇧⌘N · Reopen Closed Tab ⇧⌘T · Open File… ⌘O · Open Location… ⌘L · — · Close Window ⇧⌘W · Close Tab ⌘W · Save Page As… ⌘S · — · Share ▸ · — · Print… ⌘P | New Window, Open PDF…, Import Bookmarks…, ChatGPT items, session items | D/M: New Tab, Reopen, Open Location, Close Window, Close Tab, Save, Share and Print are missing. ⌘T, ⇧⌘T, ⌘L and ⌘W work only through the key monitor and don't appear in the menu bar. | M | Add the missing items. For items already in the monitor, give the menu item the key equivalent and remove the monitor branch, or keep the monitor and give the menu item a display-only key equivalent while `validateMenuItem` stops double firing (the menu-keyboard test guards ⌘N against double firing). Chrome puts Import under the App menu. Optionally move the ChatGPT and session items into a "Study" submenu. |
| Edit | Undo ⌘Z · Redo ⇧⌘Z · — · Cut · Copy · Paste · Paste and Match Style ⌥⇧⌘V · Delete · Select All · — · Find ▸ (Search the Web ⌥⌘F, Find ⌘F, Find Next ⌘G, Find Previous ⇧⌘G, Use Selection for Find ⌘E, Jump to Selection ⌘J) · Spelling and Grammar ▸ · Substitutions ▸ · Transformations ▸ · Speech ▸ · (AppKit: Dictation, Emoji) | Cut, Copy, Paste, Select All (+ AppKit items) | M: Undo, Redo, Paste and Match Style, Delete, Find ▸, Spelling ▸, Substitutions ▸, Transformations ▸, Speech ▸ | H | Undo and Redo first (S-62). Then the Find submenu (S-27). The Spelling, Substitutions, Transformations and Speech submenus use standard nil-target selectors and work in WKWebView and the field editor at no cost. |
| View | Always Show Bookmarks Bar ⇧⌘B · … · Stop ⌘. · Reload ⌘R · (alt) Reload Ignoring Cache ⇧⌘R · — · Enter Full Screen ⌃⌘F · Actual Size ⌘0 · Zoom In ⌘+ · Zoom Out ⌘− · — · Developer ▸ (View Source ⌥⌘U, Developer Tools ⌥⌘I, Console ⌥⌘J) | **None** | M | H | Add View with Stop, Reload, Reload Ignoring Cache, Enter Full Screen and zoom (CG13). Bookmarks bar and Developer can come later. |
| History | Home ⇧⌘H · Back ⌘[ · Forward ⌘] · — · Recently Closed (dynamic) · — · Visited (dynamic) · — · Show Full History ⌘Y | Show All History ⌘Y · Clear Browsing Data… ⇧⌘⌫ · — · recent visits | D: Back, Forward, Home and Recently Closed are missing. Chrome's Clear Browsing Data sits under App. Recent visits always open in the current tab (`Browser.m:1372-1379`) and ignore ⌘. | M | Add Back and Forward (S-08, S-09). Add a "Recently Closed" section from the tabs `closed` stack (needs a snapshot of closed titles). In `openRecent:`, open a new tab when `NSApp.currentEvent` has ⌘. |
| Bookmarks | Bookmark Manager ⌥⌘B · — · Bookmark This Tab… ⌘D · Bookmark All Tabs… ⇧⌘D · — · (bookmark tree) | Bookmark This Tab… ⌘D · Bookmark Manager ⌥⌘B | D: order reversed, Bookmark All Tabs and the bookmark tree are missing | L | Reorder. Add Bookmark All Tabs (S-56). Append the bar and folder tree from `bookmarkTree` (the shell's `bookmarkMenu:` already builds one, `Shell.m:1441`). |
| Profiles | Runtime list | None | N/A | | Deferred (CG14). |
| Tab | New Tab to the Right · Next Tab · Previous Tab · Duplicate Tab · Mute Site · Pin Tab · Group Tab · Close Other Tabs · Close Tabs to the Right · Move Tab to New Window · Search Tabs · (Option alternates for "Target" tab) | **None** | M | M | Add a Tab menu acting on the selected tab: Next and Previous (S-05), Duplicate, Group Tab (⌃⌘P, already in the monitor), Close Other Tabs, Close Tabs to the Right, Move Tab to New Window (S-70) and Search Tabs ⇧⌘A (already in the monitor). |
| Window | Minimize ⌘M · Zoom · — · Show as Tab · Name Window… · — · Downloads ⇧⌘J · Extensions · Task Manager · — · Bring All to Front · (AppKit window list) | **None** | M | M | Add Minimize, Zoom, Downloads, Bring All to Front and `NSApp.windowsMenu = …` so AppKit lists the windows. Tab Diagnostics fits here as this app's "Task Manager". |
| Help | Feedback (branded builds) · Report Unsafe Site · Chrome Help | **None** | M | L | An empty Help menu with `NSApp.helpMenu = …` gets the macOS menu search field. Users can then type to find any command, which matters with this many items. |

**Validation.** Enabled state isn't validated today. `bookmark:` silently does nothing without a browser window (`Browser.m:1290-1293`), and the ChatGPT items show an error notice afterward. Chrome greys out unavailable items (Back without history, Close Tab without a browser window).
- **Proposal:** implement `validateMenuItem:` in `BrowserHost`, based on `NSApp.keyWindow.contentView isKindOfClass:ShellView.class` and the selected page's `canGoBack`, `canGoForward` and `loading`.
- **Discoverability:** shortcuts that live only in the key monitor (⌘T, ⌘W, ⌘L, ⌘F, ⇧⌘T, ⇧⌘A, ⌃⌘P, ⌃Tab) are invisible in the menu bar and to Help search.

## 3. Context menus

WebKit's default menus come from the fixture (`webkit_audit.m`) in a synthetic page with no back history.

| Target | Chrome (source) | App today (evidence) | Status | Sev | Minimal fix | Owner |
|---|---|---|---|---|---|---|
| Tab | New Tab to the Right · Add Tab to (New) Group ▸ · Remove Tab from Group · Move Tab to New/Another Window ▸ · — · Reload · Duplicate · Pin Tab · Mute Site · — · Add to Reading List · Copy Links · Send Tab to Self · — · Close Tab · Close Other Tabs · Close Tabs to the Right (TMM) | Add Tab to Group ▸ (New Group, groups by name), Remove Tab from Group, Close Tab (`Shell.m:279-300`) | D | M | Add New Tab to the Right (`select` then `new`), Reload (`reload`), Duplicate (`opentab fg` with the tab URL), Close Other Tabs and Close Tabs to the Right (a new batch `Command::CloseTabs(WindowId, Vec<TabId>)` so ⇧⌘T restores them as one batch, **contract**) and Move Tab to New Window (S-70). Pin and Mute can wait. Duplicate group names are indistinguishable (menu-keyboard INFO). | A, B, contract |
| Tab strip (empty space) | Assumption: Chrome Mac shows New Tab, Reopen Closed Tab, Bookmark All Tabs… and Name Window…. No source was read. | Nothing. `TabStripView` has no `rightMouseDown:` or `menuForEvent:`. | M | L | `menuForEvent:` with New Tab, Reopen Closed Tab and Bookmark All Tabs…. | A |
| Group chip | Chrome's group editor bubble: name, color, New Tab in Group, Ungroup, Close Group, Delete Group, Move Group to New Window (Assumption from Chrome UI; not in TMM) | Edit Group…, New Tab in Group, Ungroup, Close Group (`Shell.m:737-746`). Edit uses a modal NSAlert. | D | L | Add Move Group to New Window (after S-70). An inline popover editor would be more Chrome-like than a modal alert. Chips have no accessibility label (menu-keyboard INFO). | A |
| Link | Open Link in New Tab · Open Link in New Window · Open Link in Incognito Window · — · Save Link As… · Copy Link Address (RVCM summary) | WebKit default: Open Link · Open Link in New Window · Download Linked File · Copy Link · — · Share… | D | H | "Open Link in New Window" goes through the new-window policy. `Browser.m:240-243` loads it in the current view instead (inferred from the `target=_blank` result, which also had a nil target frame). **Not run**, so verify. Use `webView:contextMenu…`. On macOS there's no public context-menu delegate, so subclass WKWebView and edit the menu in `willOpenMenu:withEvent:`: insert "Open Link in New Tab" (send `opentab bg` with the link from a hit-test user script or `_WKContextMenuElementInfo`; public route: a `contextmenu` event listener that records the href) and retarget "Open Link in New Window". Confirm "Download Linked File" reaches `TransferCenter`. It was not run. | app, C |
| Image | Open Image in New Tab · Save Image As… · Copy Image · Copy Image Address · Search Image with Google (RVCM summary) | WebKit default: Open Image in New Window · Download Image · Copy Image · Copy Subject · Look Up · — · Share… | D | M | Same mechanism as for links: "Open Image in New Tab" and "Copy Image Address". Verify that Download Image lands in `~/Downloads` through `TransferCenter`. | app, C |
| Selected text | Search Google for "…" · Print… · Copy · Translate · Look Up (macOS) (RVCM summary) | WebKit default: Look Up "…" · Translate "…" · Search with Google · — · Copy · — · Share… · — · Speech ▸ | D (good Mac coverage) | M | **Check where "Search with Google" opens.** WebKit routes it through the system service, which normally opens the *default browser*. It may launch the user's real Chrome or Safari rather than a tab here. It was not clicked in this audit for that reason. Replace it with an item that sends `opentab fg` with a Google search URL. | app |
| Page | Back · Forward · Reload · — · Save As… · Print… · Cast… · Translate · — · View Page Source · Inspect (RVCM summary) | WebKit default: Reload (Back and Forward appear when history exists) | D | L | Add Print… and Save Page As… (S-46, S-47) through `willOpenMenu:`. Inspect after CG16. | app |
| Editable field (web) | Emoji · Undo · Redo · — · Cut · Copy · Paste · Paste and Match Style · Select All · — · Spelling ▸ · Writing Direction ▸ (RVCM summary) | WebKit default: Cut · Copy · Paste · — · Spelling and Grammar ▸ · Substitutions ▸ · Transformations ▸ · Font ▸ · Speech ▸ · Paragraph Direction ▸ | D | M | Fix S-62 first. WebKit may then add Undo/Redo by itself (Assumption). Otherwise insert them in `willOpenMenu:`. | app |
| Address field | Undo · — · Cut · Copy · Paste · Paste and Go/Search · Delete · — · Select All · — · Always Show Full URLs (Assumption from Chrome UI; not in a source read) | AppKit field-editor default (no custom `menu`, `Shell.m:921-927`): Cut, Copy, Paste, Spelling, Substitutions, Speech, Services (not run; standard NSTextView menu) | D | M | Override `textView:menu:forEvent:atIndex:` in the address field delegate to add "Paste and Go" (paste then `navigate:`). Undo comes with S-62. | A |
| PDF | Chrome PDF viewer: browser page menu plus Rotate Clockwise/Counterclockwise (Assumption) | PDFKit default menu (zoom, page layout, next and previous page, Look Up, Copy). Not run. | D | L | Acceptable native behavior. Optionally add Print… and Rotate through `PDFView menuForEvent:`. | C |
| Bookmark bar button | Open in New Tab · Open in New Window · Open in Incognito · — · Edit… · Delete · — · Add Page… · Add Folder… · — · Bookmark Manager · Show Bookmarks Bar (Assumption from Chrome UI) | Nothing. `BookmarkButton` is an empty NSButton subclass (`Shell.m:86-89`). Clicking opens in the current tab (`Shell.m:1401-1409`), with no ⌘-click or middle-click handling. Folder menu items open in the current tab (`Shell.m:1458-1460`). | M | M | Add `menuForEvent:` with Open in New Tab, Open in New Window, Edit… (`LibraryShowEditor`) and Delete. In `bookmarkClicked:` and `openBookmark:`, open a background tab on ⌘ or a middle click (`NSApp.currentEvent`). | A, E, contract |
| macOS services (Look Up, Speech, Share) | Chrome includes Look Up and Speech in selection menus | WebKit supplies Look Up, Translate, Share… and Speech ▸ for selections and Look Up for images. There's no Services submenu, because `NSApp.servicesMenu` is nil. | D | L | Set `NSApp.servicesMenu` (App ▸ Services). WebKit and the field editor then show the Services submenu. | app |

## 4. Everyday interactions

| ID | Interaction | Chrome | App today (evidence) | Status | Sev | Minimal fix | Owner |
|---|---|---|---|---|---|---|---|
| I-01 | Keyboard focus after clicking a tab | Focus goes to the tab's page, or to the omnibox on the New Tab page (Assumption) | `TabButton mouseDown:` sets `stripFocus=YES` and makes the ShellView first responder (`Shell.m:262-265`). `present_window` focuses the page only when `!shell.stripFocus` (`Browser.m:732-734`). Fixture: after a click, `firstResponder=ShellView`, `stripFocus=1`, and the next Space never reached the page. The same happens after choosing a tab in the groups menu (`Shell.m:1327`). After ⌃Tab the first responder is nil (`Shell.m:1778`) until `present_window` runs. | D | H | Set `stripFocus` only for keyboard-initiated strip focus (the existing arrow-key path). On a mouse click, make the new page first responder after `select`. Keep ⇧⌘←/→ moves working for the strip keyboard path. | A, app |
| I-02 | Keyboard focus after Return in the address field | Focus moves to the page (Assumption) | Fixture: after Return, `nav` was sent and the first responder became the **window** (`acceptSuggestion` calls `makeFirstResponder:nil`, `Shell.m:1597`). Typed navigation reuses the same WKWebView (CG07), so `present_window` doesn't refocus it. | D | H | After `navigate:`, make `self.content.subviews.firstObject` first responder. | A |
| I-03 | Close the last tab | The window closes. The app stays running on Mac. | `dismiss_window` runs when the window empties (`app/src/macos.rs:309-312`). `BrowserHost` doesn't implement `applicationShouldTerminateAfterLastWindowClosed`, so the app keeps running. A Dock click opens a new window (`Browser.m:1395-1398`). | W | | | |
| I-04 | Window restore on relaunch | With "Continue where you left off" (opt-in), windows and tabs restore. Otherwise one new window opens. | One fresh window. Restoring is manual (File ▸ Restore Saved Tabs). Known (CG05). | D | M | CG05. | F, B |
| I-05 | Quit confirmation | App ▸ Warn Before Quitting (MMB `toggleConfirmToQuit:`): hold ⌘Q to quit. Chrome also warns when downloads are in progress (Assumption). | No `applicationShouldTerminate:`. ⌘Q quits at once and, with no automatic restore, loses every tab. README notes there is no warning when quitting during a download. | M | H | Add App ▸ Warn Before Quitting (⌘Q), on by default until automatic restore exists. `applicationShouldTerminate:` returns `NSTerminateLater` and shows a "Hold ⌘Q to quit" overlay, quitting if ⌘Q is still held after about 1 s. Also confirm when `TransferCenter` has active downloads. | app |
| I-06 | ⌘` cycle windows | System behavior | Standard NSWindows. Needs a physical keyboard check (S-78). | W (unverified) | | | |
| I-07 | Window titles (Window menu, Mission Control, Dock, ⌘`, VoiceOver) | The window title is the active tab's title | `w.title = @"Rust Browser"` for every window (`Browser.m:736`), with the title hidden. The app menu says "Browser" and the project is "ChromeRewrite". | D | M | Set `w.title` to the selected tab's title (the snapshot already carries it). Pick one product name for the app menu and windows. | app |
| I-08 | New window placement | Cascades from the last window and remembers its size (Assumption) | Every window is `center`ed at 1100×760 (`Browser.m:692-701`), so a second window exactly covers the first. | D | L | Use `cascadeTopLeftFromPoint:` from the key window. Save the last window frame with `setFrameAutosaveName:` on the first window only. | app |
| I-09 | Double-click the title bar or blank strip | Zoom or minimize, following `AppleActionOnDoubleClick` | Nothing happens (S-75). | M | M | S-75. | A |
| I-10 | Drag a tab out to make a window | Creates a window at the drop point | Nothing happens (S-70). | M | M | S-70. | A, B |
| I-11 | Dock menu | New Window, New Incognito Window (Assumption) | `applicationDockMenu:` isn't implemented. macOS shows only its window list. | M | L | Return an NSMenu with New Window. | app |
| I-12 | ⌘W in non-browser windows and popovers | Closes the window or pop-up | Does nothing (S-10). | D | M | S-10. | app |

## Counts

Counted across sections 1–4, in rows. N/A rows are excluded, and rows marked "(system, unverified)" count as working.

| | Shortcuts (78) | Menu bar (10 menus) | Context menus (12) | Interactions (12) | Total |
|---|---|---|---|---|---|
| Working | 18 | 0 | 0 | 2 | **20** |
| Different | 12 | 3 | 10 | 6 | **31** |
| Missing | 46 | 6 | 2 | 4 | **58** |
| N/A | 2 | 1 | 0 | 0 | 3 |

S-35 groups four minor Chrome shortcuts and counts as one M. The two "W (system)" rows (S-33, S-78) count as working but are unverified. In the menu-bar column, File, History and Bookmarks count as D because they exist with missing or reordered items. App, Edit, View, Tab, Window and Help count as M, because they are absent or lack their core items (Edit lacks Undo, Redo and Find). I-01 and I-02 count as D: the page can take focus, but not after these actions.

## Proposed contract additions (for the B owner)

Each comes with a `parse_command` verb in `crates/shell/src/lib.rs`. They are listed in the order that unblocks the most rows.

1. `Command::OpenTab(WindowId, TabId, String, bool)`: open a URL after the given tab, in the background or the foreground. It unblocks S-40, S-63, S-64, S-67, S-68, S-69, Duplicate, bookmark and history ⌘-click and the link context menu.
2. `Command::Detach(WindowId, TabId)`, or a `MoveTo` that creates a window: S-70, "Move Tab to New Window" and "Move Group to New Window".
3. `Command::CloseTabs(WindowId, Vec<TabId>)`, stored as one `Closed::Batch`: Close Other Tabs and Close Tabs to the Right. ⇧⌘T restores them together, as `Closed::Batch` already does for groups.
4. Page controls `stop` and `reload-hard`, alongside `back`, `forward` and `reload` (`parse_page_control`, `crates/shell/src/lib.rs:150`): S-50 and S-51.

## Suggested order

1. **Menu-only changes in `Browser.m`.** These need no contract change and close about 25 rows:
   - Edit: Undo, Redo, Delete, Paste and Match Style, and the Find submenu
   - View: Stop, Reload, Full Screen
   - History: Back, Forward
   - File: Close Window
   - The Window menu, the App menu Hide items, Services and Help
   - Tab: Next and Previous Tab; Select Tab 1–9 can be hidden items
   - `validateMenuItem:`
2. **Focus fixes in the shell** (I-01, I-02) and double-click zoom (S-75). Each is a few lines and can be checked with the existing native fixture style.
3. **`OpenTab` contract and WebKit policy** (#1). It is the largest single parity gain.
4. **Tab context menu and drag-out**, with `CloseTabs` and `Detach`.
5. **Quit confirmation.** It can land before CG05 restore.

## Remaining risks and open questions

- S-32 depends on how a hardware Delete key is matched. Verify on a physical keyboard before changing it.
- The fixture did not run WebKit's context-menu actions. That covers "Open Link in New Window", "Download Linked File", "Download Image" and "Search with Google". The last may open the user's default browser, so test it only with a disposable account or a dummy default browser.
- Middle-click on a link was tested by calling `otherMouseDown:` directly with a CGEvent-made center-button event. A hardware middle button through the event queue may behave differently.
- `window.open` without `createWebViewWithConfiguration` was reasoned from code, not run. Sign-in pop-ups (Google OAuth) depend on it, so test with a local fixture page that calls `window.open`.
- The Chrome items marked Assumption (empty-strip menu, group editor contents, address field menu, bookmark button menu, focus after a tab click, middle-click on Mac) should be confirmed in a current Chrome build, without signing in or using a personal profile.
