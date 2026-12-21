# Everyday desktop browsing gaps (CG06–CG16)

Checked 2026-12-20. This is research and documentation only. It answers CG06–CG16 from the [feature index](chrome-feature-gaps.md) for stable desktop Chrome on macOS and recommends implementation paths. It does not change code, the index or [progress.md](../progress.md).

**Evidence baseline.** This branch began at `c3292c1`. Project evidence comes from `origin/main` at `46f9521`, which contains the reviewed browser build `ff5b500`. That merge brought in the Codex shortcuts work from `codex/shortcuts-suggestions`: Control-Tab, Control-Shift-Tab, Globe-F and local address suggestions. It is on main but not in this branch's base. Physical Globe-F delivery is still unverified on hardware; only the synthetic Fn-F test passed. File and line references below point to `46f9521` and may drift.

**How to read each section.** *Observed* covers what the sources or the code show. *Proposal* covers what this report recommends. *Assumption* marks a claim not confirmed by a source read in this pass. Source pages are public and were read on 2026-12-20. Apple developer pages were read through their documentation JSON. Some Chrome Help URLs without a platform parameter served the Android variant. The notes say where that happened. No personal profiles, cookies, credentials, Keychain contents or live sessions were accessed.

Module letters follow the [module table](../README.md#starting-a-parallel-session): A shell, B tabs, C engine, D identity, E library, F recovery, G memory, H blocking, I benchmarks. Changes to `crates/contracts`, the workspace manifest or `app/` need the B owner (the main chat).

## Summary

| ID | Status on main (this report's reading) | Most important gap | First step proposed |
| --- | --- | --- | --- |
| CG06 | Partial | No tab search across windows or by typing. No "move to another window" command. About a dozen common Chrome Mac shortcuts are missing. | A typed tab-search popover fed by `Tabs::search`, plus the missing menu shortcuts |
| CG07 | Partial | Each address entry closes the WKWebView, so back/forward history is lost. Failed loads discard the view. | Navigate the existing web view in place. Keep failed views and add a native error overlay. |
| CG08 | Partial | Shortcuts can be added but not edited, removed or reordered. Other open new tabs go stale. | Store shortcuts in the library and push updates through the existing menu refresh |
| CG09 | Missing in UI | The library already imports, reorders and deletes, but the app only appends at root. ⌘D creates duplicates. | Import preview sheet, bookmark manager window and URL-level duplicate warning |
| CG10 | Partial | No download handling. **File uploads are disabled** because no WKUIDelegate exists. History search and clearing are not wired. | WKDownload plus open-panel delegate, then history clearing |
| CG11 | Missing in UI | The identity crate is sound but uses the deprecated SecKeychain API, stores one account per origin and has no WebKit field bridge. | Move to SecItem internet passwords with an account chooser and cancellation states |
| CG12 | Partial | Camera, microphone and other permissions use WebKit defaults with nothing persisted. Site data is viewable but not deletable. Blocking uses three hard-coded domains with no exception UI. | Media-capture delegate with stored decisions, per-site data removal and blocking exception toggle |
| CG13 | Unverified | No VoiceOver or accessibility-tree checks. No ⌘+/⌘−/⌘0 web zoom. Some new-tab buttons lack labels. | Accessibility-tree assertions in native tests plus a scripted manual VoiceOver pass |
| CG14 | Deferred by plan | A single persistent WebKit store is used. No isolated store exists for live tests. | Keep one profile. Add an identified test-only data store for live checks. |
| CG15 | Deferred by plan | No extension support. WKWebExtension requires macOS 15.4. | Map extension needs to built-ins. Defer runtime. |
| CG16 | Unverified | WKWebView `inspectable` is never set, so Safari Web Inspector cannot attach. | Per-tab, off-by-default "Allow Web Inspector" toggle |

## CG06 · Keyboard focus, tab search, groups and moving tabs between windows

**Sources (checked 2026-12-20).** [Chrome keyboard shortcuts](https://support.google.com/chrome/answer/157179?hl=en) · [Tab groups, desktop](https://support.google.com/chrome/answer/2391819?hl=en&co=GENIE.Platform%3DDesktop) · [Full Keyboard Access on Mac](https://support.apple.com/guide/mac-help/use-full-keyboard-access-mchlc06d1059/mac) · [macOS text shortcuts](https://support.apple.com/en-us/102650)

**Chrome behavior (observed).**
- The Mac shortcut list includes ⌘L, ⌘T, ⌘W, ⇧⌘T, ⌘N and ⇧⌘W. ⌘⌥→ and ⌘⌥← select the next and previous tab. ⌘1–⌘8 select a tab and ⌘9 selects the last tab.
- ⌘[ or ⌘← goes back and ⌘] or ⌘→ goes forward. ⇧⌘R reloads without the cache.
- Other listed shortcuts: ⌘F find, ⌘= / ⌘− / ⌘0 zoom, fn-F full screen, ⌘Y history, ⇧⌘J downloads, ⌘⌥B bookmark manager, ⇧⌘B bookmarks bar, ⌘D bookmark, ⇧⌘D bookmark all tabs, ⌘⌥I developer tools and ⇧⌘Delete clear browsing data.
- The list says a focused tab or group moves with Control-← and Control-→. It also lists Control-Shift-PageUp and PageDown for moving tabs.
- Control-Tab does not appear in the Mac list read here.
- The desktop tab groups page describes Tab Search as a tab-strip button or ⇧⌘A, with a keyword field. Results can be opened or closed. The page describes open tabs only. It does not say whether recently closed tabs or other windows are included.
- Groups can be named, colored, collapsed, closed (saved, not deleted), reopened from the bookmarks bar or menu, ungrouped and deleted.
- "Move tab to another window" is a tab context-menu action, including for several highlighted tabs.

**Project evidence (observed).**
- `-[ShellView key:]` handles keys at [Shell.m:1278](../crates/shell/native/Shell.m):
  - ⌘T, ⌘W, ⌘N, ⌘L and ⇧⌘T.
  - ⇧⌘← and ⇧⌘→ move a tab, but only while the strip owns first responder. This is the plan's override.
  - Control-Tab and Control-Shift-Tab cycle tabs with wraparound (merged in `ff5b500`).
  - Globe or Fn-F requests full screen.
  - Arrow keys move strip focus across tabs and group headers. Return and Space toggle a focused group.
- The Browser menu adds ⌘N, ⌘O and ⌘D plus Edit commands ([Browser.m:917](../app/native/Browser.m)).
- Tab search is a plain NSMenu of the current window's tab titles (`searchTabs:`, [Shell.m:997](../crates/shell/native/Shell.m)). It has no text field and no other windows. `Tabs::search` already matches titles and URLs across all windows ([tabs/src/lib.rs:39](../crates/tabs/src/lib.rs)), but the shell does not call it.
- Cross-window moves work only by dragging (`moveto`, [Shell.m:237](../crates/shell/native/Shell.m)). `Command::MoveTo` carries the group into the destination ([tabs/src/lib.rs:274](../crates/tabs/src/lib.rs)).
- The tab context menu offers group actions and Close Tab, but not "Move to another window" ([Shell.m:261](../crates/shell/native/Shell.m)).
- Groups are tested in [acceptance.rs](../crates/tabs/tests/acceptance.rs) (`groups_move_windows_and_reopen_in_order`, `group_lifecycle_uses_ids_and_restores_as_a_batch`) and in the native [groups](../crates/shell/tests/native/groups.m) and [group_drag](../crates/shell/tests/native/group_drag.m) tests.

**Gaps.**
1. Missing Chrome Mac shortcuts:
   - Navigation: ⌘⌥←/→, ⌘1–9, ⇧⌘W, ⌘[ / ⌘], ⌘R and ⇧⌘R.
   - Page and panels: ⌘F, ⌘= / ⌘− / ⌘0, ⌘Y, ⇧⌘J, ⌘⌥B, ⇧⌘B, ⇧⌘A, ⇧⌘Delete and ⌘⌥I.
   - Moving: Control-←/→ to move a focused tab or group.
2. Tab search has no typing, no URL matching and no other windows.
3. There is no keyboard or menu path to move a tab or group to another window.
4. Strip focus is a private flag (`stripFocus`). Keyboard focus has no visible focus ring and assistive technology cannot see it. See CG13.
5. Closed groups are recoverable only through the ⇧⌘T stack. Chrome keeps a persistent saved-groups list.

**Proposal.**
- **A.** Add the missing shortcuts as main-menu key equivalents with matching menu items. Menu items make the shortcuts discoverable and let AppKit resolve conflicts with text editing.
  - Gate ⌘← and ⌘→ for back and forward on a non-editable first responder, as Chrome does in practice (Assumption). Prefer ⌘[ and ⌘] as the unconditional pair.
  - Keep ⇧⌘←/→ for tab moves only with strip focus, as the plan requires.
  - Add Control-←/→ to move the focused tab or group, matching Chrome.
- **A + B.** Replace the tab search menu with an NSPopover containing an NSSearchField and a list.
  - The host serves results from `Tabs::search`, grouped by window, with the current window first.
  - Selecting a result sends `Command::Select(window, tab)`, and the host makes that window key.
  - Bind ⇧⌘A and the existing strip button.
  - Recently closed entries are optional because the Chrome source read here does not establish them.
- **A.** Add "Move Tab to Window ▸" to the tab context menu with a submenu listing other windows and "New Window". It sends `moveto`, using index 0 or the end. Add "Move Group to Window ▸" by sending `MoveTo` for each member in order. B may prefer a `MoveGroupTo` command; that would be a contract proposal.
- **Saved groups:** defer. They depend on F (recovery) and are outside the current plan.

**Memory and privacy.** No memory impact beyond a small popover. Tab search must stay local. It must not record queries in history or suggestions.

**Acceptance check.**
1. Open two windows with three synthetic local-page tabs each.
2. Press ⇧⌘A, type a word from a tab title in the other window and press Return. That window becomes key with the tab selected.
3. Right-click a grouped tab and choose Move Tab to Window ▸ the first window. The tab arrives with its group color.
4. With the address bar focused, ⇧⌘← selects text and does not move a tab.
5. ⌘2 selects the second tab.

**Open questions.** Should ⌘⌥←/→ coexist with Control-Tab, given that Chrome Mac lists only the former? Should tab search include recently closed tabs?

**Unsupported assumptions.** Chrome's ⌘←/→ text-field gating is inferred from macOS conventions, not from the help page.

## CG07 · Address entry that preserves back and forward history

**Sources (checked 2026-12-20).** [Chromium session history](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/docs/session_history.md) · [Chromium navigation concepts](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/docs/navigation_concepts.md) · [Life of a navigation](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/docs/navigation.md) · [History manipulation intervention](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/docs/history_manipulation_intervention.md) · [WKBackForwardList](https://developer.apple.com/documentation/webkit/wkbackforwardlist) · [WKWebView.interactionState](https://developer.apple.com/documentation/webkit/wkwebview/interactionstate) · [WKNavigationDelegate](https://developer.apple.com/documentation/webkit/wknavigationdelegate)

**Chrome behavior (observed).**
- Each tab has one joint session history, a list of NavigationEntry objects in NavigationController.
- A new navigation after going back prunes the forward entries.
- These replace the current entry instead of adding one: `location.replace`, `history.replaceState`, client redirects, and the first real URL after the initial empty document.
- Server redirects are followed inside one navigation and produce one entry.
- HTTP 4xx/5xx responses commit as documents. Network failures commit an error page in a dedicated process. Interstitials are committed error pages.
- Back and forward buttons skip entries that were added without a user activation (history manipulation intervention). `history.back()` does not skip them.
- Session history is serialized with PageState for restore.
- The address bar is a browser-initiated navigation inside the same tab history. It is a new entry, not a new history.

**WebKit (observed).**
- WKBackForwardList (macOS 10.10) exposes back, forward and current items. `go(to:)` navigates to one.
- `interactionState` (macOS 12, type `Any?`) captures state that can be restored in another web view. The docs do not say what it contains.
- `didReceiveServerRedirectForProvisionalNavigation`, `didFailProvisionalNavigation` and `didFailNavigation` are available.

**Project evidence (observed).**
- Address entry sends `nav`, which becomes `Command::Navigate`.
- B closes the old page and opens a new `LoadId` ([tabs/src/lib.rs:301](../crates/tabs/src/lib.rs)).
- `page_open` builds a fresh WKWebView for every load ([Browser.m:186](../app/native/Browser.m)), so the back/forward list is discarded. README states this ("starts a fresh navigation history").
- Link navigation inside a live view keeps WebKit history. Back, forward and reload call the live view ([Browser.m:421](../app/native/Browser.m)).
- Failures call `fail:`, which detaches the web view and replaces it with a text label ([Browser.m:151](../app/native/Browser.m)). After that, page controls do nothing because the view is not a WKWebView. A web-process crash shows "Enter the address again to retry" ([Browser.m:148](../app/native/Browser.m)).
- Cancelled loads (`NSURLErrorCancelled`) are ignored, which is correct.
- Redirects are not observed explicitly. URL KVO updates `address`, and a visit is recorded on `didFinishNavigation` with the final URL.
- Pop-up targets (`targetFrame == nil`) are loaded into the same view ([Browser.m:163](../app/native/Browser.m)).
- Passive-page unloading requires `!canGoBack && !canGoForward` ([Browser.m:331](../app/native/Browser.m)). The checkpoint's `NavigationState.back` and `forward` exist in [recovery](../crates/recovery/src/lib.rs) but are always empty ([macos.rs:453](../app/src/macos.rs)).

**Gaps.**
1. Address entry resets history.
2. A failed navigation loses both the previous page and the history, and Reload cannot retry.
3. A web-process crash loses the view.
4. Moving between a web page and the new tab page or a PDF has no joint history.
5. Preserving history would block passive unloading unless the checkpoint carries the back/forward list.

**Proposal.** Phase in three steps.
1. **In-place navigation (C, B, app).**
   - When the selected tab holds a live WKWebView and the input resolves to HTTP(S), load the request into the existing view (`loadRequest:`). Do not close the page.
   - WebKit then adds an entry and prunes forward items itself.
   - B still needs to know the tab's new URL and to drop stale callbacks. Two options:
     - Keep `LoadId` as the page handle identity and rely on the existing `generation` counter in `BrowserPage`, together with B's `Revision`, to invalidate pending saves.
     - Add an explicit `Command::NavigateInPlace` or an engine event so B can cancel pending release.
   - Either option is a **contract proposal for B**. Visits remain one per committed main-frame navigation.
   - New-tab page, PDF and failed views keep today's replace path in phase 1.
2. **Failures and crashes (C, A).**
   - Keep the WKWebView on `didFailProvisionalNavigation`. Overlay a native error view that shows the failing URL (from `NSURLErrorFailingURLErrorKey`) with Retry.
   - Retry loads that URL. Back hides the overlay and leaves the still-committed previous page in place. This matches Chrome's visible result even though WebKit does not commit an error entry (Assumption to verify).
   - On `webViewWebContentProcessDidTerminate`, keep the view and offer Reload. The back/forward list should survive in the UI process (Assumption to verify).
   - Never retry POST navigations automatically.
3. **Unload compatibility (F, G, C).**
   - Fill `NavigationState.back` and `forward` from WKBackForwardList URLs, stripping fragments as visits do, and store them in encrypted `live.enc`.
   - On restore, rebuild a reduced history. Load the current URL. The back button then uses a host-managed list until the user reaches a WebKit item.
   - The alternative is to persist `interactionState` encrypted. It is opaque and may include form state, so treat it as sensitive and validate it on macOS 12+ first.
   - Until either works, keep tabs with history ineligible for unloading, as today. This is safe but saves less memory.

**Memory and privacy.**
- Reusing one view avoids a web-process churn per address entry. That may reduce peak memory, but WebKit's back-forward cache can retain previous pages. Measure both with module I's footprint sampler.
- Back and forward URLs can contain query tokens. They should stay encrypted and session-scoped, as web checkpoints already are.
- Do not add redirect sources to history. Chrome's handling of redirect chains in history was not checked in this pass.

**Acceptance check.**
1. Serve three synthetic local pages A, B and C (for example `python3 -m http.server`).
2. Type A, follow a link to B, then type C in the address bar. Back shows B, then A. Forward returns to B.
3. Type an unreachable address such as `http://127.0.0.1:9/`. An error overlay appears, Back returns to C and Retry re-attempts the failed URL.
4. Add a server 302 from `/old` to `/new`. Typing `/old` leaves one entry showing `/new`, and Back returns to the previous page.

**Open questions.**
- Should B treat in-place navigation as the same `LoadId`? This affects F checkpoints keyed by `PageKey`.
- Should the new tab page become a history entry, as in Chrome?
- How should the history-manipulation skip be handled, since WebKit offers no public equivalent?

**Unsupported assumptions.** WebKit's back-forward list surviving a web-process crash, and the absence of committed entries for provisional failures, need macOS verification.

## CG08 · Adding, editing and removing new-tab shortcuts and customization

**Sources (checked 2026-12-20).** [Customize the New Tab page](https://support.google.com/chrome/answer/11032183?hl=en) · Chromium [ntp_tiles constants](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/components/ntp_tiles/constants.cc) and [custom links manager](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/components/ntp_tiles/custom_links_manager.h)

**Chrome behavior (observed).**
- The Customize Chrome panel chooses between "My shortcuts" and "Most visited sites" and can hide shortcuts.
- Each tile's More menu offers Edit shortcut and Remove.
- Themes, colors and light, dark or device mode can be changed and reset.
- The help page says customization requires a signed-in Google Account and Google as the default search engine.
- In Chromium, `kMaxNumCustomLinks` is 10 on desktop, and the comment says this includes the Add button. A redesign flag can change the cap, so the cap is not guaranteed.
- `CustomLinksManager` supports add, update, delete and reorder, with a single-level `UndoAction`. Most-visited seeds are removed when their history is cleared.

**Project evidence (observed).**
- `addShortcut:` shows an NSAlert with Name and URL fields and appends `{name,url}` to `NSUserDefaults` key `ShellNewTabShortcuts` ([Shell.m:424](../crates/shell/native/Shell.m)). `openShortcut:` navigates to it, and `rebuildShortcuts` draws one first-letter button per item with the name as tooltip.
- Problems:
  - URLs are not validated on save. Invalid ones fail later at `webURL`.
  - There is no cap. Layout is centred by count, and overflow at 440 points is untested.
  - Buttons have no `accessibilityLabel`.
  - Only the NewTabView that added the shortcut rebuilds. Other open new tabs stay stale until recreated.
  - Shortcuts live in a preferences plist, outside the private `~/Library/Application Support/ChromeRewrite` directory that [services.rs:93](../app/src/services.rs) creates with mode 0700.
- The Google apps launcher and avatar are merged UI and should not be duplicated (feature index, "Ownership and limits").

**Gaps.** Editing, removal, reordering, undo, a cap, a "hide shortcuts" toggle, a refresh across windows, accessibility labels and site icons. There is no most-visited source. Themes are out of scope for now.

**Proposal.**
- **E.** Add a `shortcuts(id, position, title, url)` table to the library. Reuse the bookmark `add`/`reorder`/`delete` patterns and the `supported()` URL check.
- **App.** Migrate existing `ShellNewTabShortcuts` once.
- **App → A.** Include shortcuts in the `update_menus` JSON alongside bookmarks and recent pages ([Browser.m:544](../app/native/Browser.m)). Every NewTabView then refreshes on change, the same way bookmark menus already do.
- **A.**
  - Add a context menu and a hover "⋯" button per tile with Edit, Remove, Move Left and Move Right.
  - Show a transient "Shortcut removed · Undo" control backed by a one-level snapshot, mirroring Chromium.
  - Cap at 10 tiles including Add.
  - Set `accessibilityLabel` to the shortcut name and use `siteIcon` where available.
- Add a "Show shortcuts" toggle.
- Defer most-visited. If added later, derive it from local history, make it opt-in and clear it with history.
- Defer themes.

**Memory and privacy.** Negligible memory. Shortcut URLs reveal browsing interests. Keeping them in the 0700 profile directory is better than a world-readable preferences plist (Assumption: default plist permissions were not checked in this pass).

**Acceptance check.**
1. Add the synthetic shortcuts `Docs → https://example.org/a` and `Notes → https://example.org/b` in one new tab while a second window shows another new tab. Both update.
2. Edit Docs to `https://example.org/c`, restart, open it at a 440-point width and confirm the right page loads.
3. Remove Notes and undo. It returns at the same position.
4. Try to save `ftp://x`. The save is rejected.

**Open questions.** Should most-visited ever be shown, given the privacy trade-off? Should the app keep Chrome's sign-in dependency? Recommendation: no. Customization stays local.

## CG09 · Bookmark import, duplicates, folder order and deletion

**Sources (checked 2026-12-20).** [Bookmarks](https://support.google.com/chrome/answer/188842?hl=en) · [Import bookmarks and settings](https://support.google.com/chrome/answer/96816?hl=en)

**Chrome behavior (observed).**
- The star adds a bookmark. The Bookmark Manager (⌘⌥B) and side panel edit, delete, create folders and reorder by drag. Sorting by name and date is available.
- The help page says deletions cannot be undone. It does not mention duplicates.
- Import reads another browser's HTML export.
- Where imports land: on the bookmarks bar when Chrome has no bookmarks yet; otherwise in a folder at the end of the bookmarks bar (the page says "Other bookmarks").
- Export writes an HTML file.

**Project evidence (observed).**
- The library ([library/src/lib.rs](../crates/library/src/lib.rs)) provides:
  - `preview_bookmarks` for Chrome's JSON `Bookmarks` file. It processes roots in bar, other and synced order, limits depth to 64 and warns about unsupported entries.
  - `import(source, preview)`, which is atomic. A stable source namespace plus source ID makes re-imports skip existing items and leave local edits alone. Deleting an imported item lets a later import recreate it.
  - `add_bookmark`, which appends at max position + 1, so import preserves source order.
  - `reorder`, which requires the complete sibling set.
  - `delete_bookmark` ([line 162](../crates/library/src/lib.rs)), which deletes a subtree via a foreign key.
- The app uses only `add_bookmark(None, …)` from ⌘D ([services.rs:176](../app/src/services.rs)) and `bookmarks()` for menus.
- ⌘D does not check for an existing URL, so pressing it twice creates two root bookmarks.
- README: "Chrome import and deletion controls still need a UI." Bookmarks are stored unencrypted.

**Gaps.**
- No import UI and no HTML (Netscape) importer.
- No duplicate detection beyond source IDs: the same URL imported from two sources, or bookmarked locally and imported, is duplicated.
- No edit, move, folder or delete UI.
- No starred state for an already bookmarked page.
- No undo after delete.
- No tombstones, so deleted imports reappear on re-import.

**Proposal.**
1. **Import (A, E, app).**
   - File → Import Bookmarks… opens an NSOpenPanel for a user-chosen file. The app discovers no profiles automatically.
   - A preview sheet shows the folder tree, counts and warnings.
   - The default destination is a new folder "Imported – <source> – <date>" at the end of the bar. This is safer than Chrome's bar-if-empty rule because it never mixes into existing order. Offer "Bookmarks bar" as an option when the library is empty.
   - Add a Netscape HTML parser to E so Safari and Firefox exports work. Chrome's help directs those browsers to HTML export.
2. **Duplicates (E).**
   - Keep namespace deduplication.
   - Add a normalized-URL check: lowercase scheme and host, drop the fragment, keep the query.
   - The preview reports "N already bookmarked" and offers Skip or Import anyway. Skip is the default.
   - ⌘D on a bookmarked URL opens an edit popover (name, folder, Remove) instead of adding again, and the star appears filled.
3. **Order (E, A).** Preserve source order on import, as now. In the manager, drag-reorder calls `reorder` with the full sibling list. Moving across folders needs a new `move_bookmark(id, parent, index)` in E.
4. **Deletion (E, A).**
   - Deleting a folder shows a confirmation with the item count.
   - Provide single-level undo by snapshotting the subtree (titles, URLs, positions, source keys) before `delete_bookmark` and re-inserting on undo. This needs an E API.
   - Record tombstones for deleted imported source keys so re-import does not resurrect them. Offer "Restore deleted imports" in the preview.
5. **Manager window (A).** Use an NSOutlineView with search, edit, new folder, delete and undo. Bind ⌘⌥B.

**Memory and privacy.**
- The full bookmark tree is serialized to JSON and rebuilt into menus on every update. Large imports of thousands of items should use lazy NSMenu delegates (Assumption: today's eager build cost is unmeasured).
- Imported URLs may contain tokens. The preview should warn that bookmarks are stored unencrypted, matching README.

**Acceptance check.**
1. Create a synthetic Chrome `Bookmarks` JSON with bar/A/{x,y} and other/B/{z}.
2. Import it twice: the second import adds nothing.
3. Import a synthetic HTML file that also contains x. The preview flags one duplicate.
4. Reorder y before x and restart. The order holds.
5. Delete folder A and undo. It returns at the same position with the same children.
6. Delete z and re-import. z is not recreated unless "Restore deleted imports" is chosen.

**Open questions.** Should import also bring history? `preview_history` exists, but it needs an offline checkpointed copy of Chrome's `History` file, which is a heavier step for users. Should Chrome's "no undo" be matched or improved? Recommendation: improve it.

## CG10 · History search and clearing, file transfers, download history and the Downloads folder

These four are distinct features with different owners.

| Feature | Chrome (observed) | Project today (observed) | Owner |
| --- | --- | --- | --- |
| History search and clearing | History page with search, delete item, delete by time range. Desktop retention is not confirmed in this pass; the Android help variant says 90 days. Clear browsing data covers history, cookies and site data, cache, passwords, autofill and site settings. | History menu lists 25 visits with queries stripped except YouTube `v` ([services.rs:146](../app/src/services.rs)). The library has `search`, `delete_site` and `delete_range` ([library/src/lib.rs:91](../crates/library/src/lib.rs)), but the app calls neither delete. No search UI. | E, A |
| File transfers | Downloads go to `~/Downloads` by default, with optional "Ask where to save". The bubble offers pause, resume, cancel and Show in Folder. | No download handling. `decidePolicyForNavigationAction` allows actions with `shouldPerformDownload` (only marking them unsafe for unloading) and cancels non-HTTP(S) schemes such as `blob:` and `data:` ([Browser.m:156](../app/native/Browser.m)). No `WKDownloadDelegate` and no navigation-response policy. **No WKUIDelegate**, so file uploads are disabled on macOS per Apple's open-panel documentation. | C, app |
| Download history | A separate Downloads page (⇧⌘J). Removing an entry does not delete the file. Download history is a separate clearing type. | None. | E (or app) |
| Opening the Downloads folder | Show in Folder per item; Downloads page | Toolbar button `openDownloadsFolder:` opens `~/Downloads` in Finder ([Shell.m:1095](../crates/shell/native/Shell.m)). It is not linked to any transfer. | A |

**Sources (checked 2026-12-20).** [History](https://support.google.com/chrome/answer/95589?hl=en) (served the Android variant) · [Clear browsing data](https://support.google.com/chrome/answer/2392709?hl=en) (Android variant) · [Download a file](https://support.google.com/chrome/answer/95759?hl=en) · [WKDownload](https://developer.apple.com/documentation/webkit/wkdownload) (macOS 11.3) · [WKDownloadDelegate](https://developer.apple.com/documentation/webkit/wkdownloaddelegate) · [resumeDownload(fromResumeData:)](https://developer.apple.com/documentation/webkit/wkwebview/resumedownload(fromresumedata:completionhandler:)) (macOS 11.3) · [WKNavigationActionPolicy](https://developer.apple.com/documentation/webkit/wknavigationactionpolicy) (`.download`) · [runOpenPanel](https://developer.apple.com/documentation/webkit/wkuidelegate/webview(_:runopenpanelwith:initiatedbyframe:completionhandler:)) · [WKWebsiteDataStore](https://developer.apple.com/documentation/webkit/wkwebsitedatastore)

**Gaps.**
1. Uploading files is blocked. This includes attaching PDFs to ChatGPT, a study workflow (CG01–CG05 context).
2. Downloads either fail silently or never start. The exact WebKit default without a response policy was not verified.
3. No transfer activity reaches B or G. `Activity.transferring` exists in [contracts](../crates/contracts/src/lib.rs) but nothing sets it, so a downloading tab could become an unload candidate. Today's passive-page rules may already exclude it (Assumption).
4. No history search or clearing UI.
5. No download history.

**Proposal.**
1. **Uploads (C, app).**
   - Implement `WKUIDelegate` with `runOpenPanelWithParameters:` using NSOpenPanel. Honour `allowsMultipleSelection` and `allowsDirectories`.
   - The user picks every file explicitly.
   - Put this delegate in its own native file so it does not collide with CG07 work in `BrowserPage`.
2. **Downloads (C, app).**
   - Return `.download` for `shouldPerformDownload`. Return `.download` from a new navigation-response policy when `canShowMIMEType` is false or the response is an attachment. Allow `blob:` and `data:` downloads only through this path.
   - In `didBecomeDownload`, set a delegate. `decideDestinationUsingResponse` picks a unique name in `~/Downloads` and never overwrites.
   - Track `NSProgress`. Set the tab's `Activity.transferring` while active so G and B never release it.
   - Keep a strong reference to each WKDownload, independent of the tab. Whether closing the web view cancels the download is unverified.
   - Keep resume data in memory only, for Retry.
   - Add a small Downloads popover: progress, cancel, retry, and "Show in Finder" via NSWorkspace.
3. **Download history (E).**
   - Add a table `downloads(id, file_path, host, bytes, state, started_us, finished_us)`. Store the host, not the full source URL, by default.
   - "Remove from list" never deletes the file, matching Chrome.
   - ⇧⌘J opens the list.
4. **History UI and clearing (A, E, C, app).**
   - Add a History window (⌘Y) with a search field over `History::search`. E needs `delete_visit(id)`.
   - Add Clear Browsing Data… (⇧⌘Delete) with ranges Last hour, 24 hours, 7 days, 4 weeks and All time. Checkboxes:
     - Browsing history: `delete_range`, plus the window's `sessionSearches` and recent-page menus, refreshed in every window as the [shell README](../crates/shell/README.md) requires.
     - Download history.
     - Cookies and site data: `WKWebsiteDataStore removeDataOfTypes:modifiedSince:`.
     - Cached files: disk and memory cache types.
   - Exclude ChatGPT draft backups and session snapshots by default. They are the user's work. Offer them as separately labelled options.

**Memory and privacy.**
- Active downloads keep their tab alive, which reduces unloading. That is correct per the plan's activity rules.
- Download history adds a small table.
- Uploads expose only user-picked files.
- Clearing must also cover derived caches: address suggestions and History menus.
- Assumption to verify: whether macOS quarantine (`com.apple.quarantine`) applies automatically to files a non-sandboxed app writes. If not, set it explicitly with source metadata so Gatekeeper checks downloaded apps.

**Acceptance check.**
1. Serve a synthetic page with `<input type=file>`, a link with `download="a.txt"`, a `blob:` download button and a `Content-Disposition: attachment` response.
2. Uploading a temp file shows its name in the page.
3. Both downloads land in `~/Downloads` with unique names and appear in the Downloads list. Show in Finder selects them. Removing one from the list leaves the file.
4. While a slow download runs in a background tab, Tab Diagnostics never lists it as an idle candidate.
5. Clear "last hour" history. The synthetic visits disappear from search, the History menu and address suggestions in all windows. Older visits remain.

**Open questions.** Should "Ask where to save each file" be offered? Should download history store full URLs? Recommendation: no, to match the query-stripping policy for history.

## CG11 · Consent-based Keychain autofill: origins, account selection and cancellation

**Sources (checked 2026-12-20).** [Chrome password manager](https://support.google.com/chrome/answer/95606?hl=en) · [kSecClassInternetPassword](https://developer.apple.com/documentation/security/ksecclassinternetpassword) · [Searching for keychain items](https://developer.apple.com/documentation/security/searching-for-keychain-items) · [SecKeychainFindGenericPassword (deprecated)](https://developer.apple.com/documentation/security/seckeychainfindgenericpassword(_:_:_:_:_:_:_:_:)) · [kSecUseDataProtectionKeychain](https://developer.apple.com/documentation/security/ksecusedataprotectionkeychain) · [kSecUseAuthenticationContext](https://developer.apple.com/documentation/security/ksecuseauthenticationcontext) · [userPresence](https://developer.apple.com/documentation/security/secaccesscontrolcreateflags/userpresence) · [errSecUserCanceled](https://developer.apple.com/documentation/security/errsecusercanceled) · [errSecInteractionNotAllowed](https://developer.apple.com/documentation/security/errsecinteractionnotallowed) · [WKFrameInfo](https://developer.apple.com/documentation/webkit/wkframeinfo) · [WKContentWorld](https://developer.apple.com/documentation/webkit/wkcontentworld) · [Chromium form autofill design](https://www.chromium.org/developers/design-documents/form-autofill/)

**Chrome behavior (observed).**
- Chrome offers to save a new password, with editable username and password, and keeps a "Declined sites and apps" list.
- With one saved login it fills automatically. With several, the user picks from the username field.
- Showing, editing, deleting and exporting are in Google Password Manager. On Mac, "Use your screen lock when filling passwords" is off by default.
- Chromium's autofill design says not to write into script-readable fields until the user consents, for example by selecting a suggestion.

**Apple (observed).**
- Internet passwords are keyed by server, protocol, port, account, security domain, path and authentication type.
- `kSecMatchLimitAll` with attributes only lists accounts. Password data cannot be requested together with `kSecMatchLimitAll`. Fetch it only for the chosen item.
- `SecItemCopyMatching` blocks, so call it off the main thread.
- The SecKeychain APIs are deprecated since macOS 10.10.
- `kSecUseDataProtectionKeychain` (macOS 10.15) is recommended for new items.
- `userPresence` requires biometry or the device passcode.
- `errSecUserCanceled` and `errSecInteractionNotAllowed` distinguish cancellation from a non-interactive or locked state.
- `WKFrameInfo.securityOrigin` is engine-provided, but a WKFrameInfo is transient and does not uniquely identify a frame across calls.

**Project evidence (observed).**
- [identity/src/lib.rs](../crates/identity/src/lib.rs):
  - Stores one credential per origin.
  - A strict ASCII HTTPS origin parser rejects HTTP, IPv6 and default-port spellings ([line 75](../crates/identity/src/lib.rs)).
  - `verified` requires the frame origin to equal the top origin ([line 105](../crates/identity/src/lib.rs)).
  - Prompts are bound to a `PageKey` and rechecked before save or fill.
  - The error enum includes `Cancelled` and `Locked`. `Credential` lacks Debug and Clone.
- [keychain.rs](../crates/identity/src/keychain.rs) uses deprecated `SecKeychainFindGenericPassword` and `SecKeychainAddGenericPassword` with a fixed account name. The same API protects the session encryption key.
- The shared `Autofill::offer` returns only `Unavailable`, `Locked` or `AskUser` ([services.rs](../crates/contracts/src/services.rs)).
- The smoke test checks password-field rejection for draft backup.
- README: password autofill is disconnected. No WebKit field detection or fill bridge exists.

**Gaps.**
- Only one account per origin and no account chooser.
- Deprecated Keychain API.
- No field detection, save prompt, never-save list or management UI.
- Cancellation and locked states are not surfaced in UI.
- No frame or field identity in the shared context. The README already notes this.

**Proposal.**
1. **Store (D).**
   - Move to `SecItem*` with `kSecClassInternetPassword`: server = host, protocol = HTTPS, port only when non-default, account = username. This allows several accounts per origin.
   - List accounts with attributes only. Fetch the secret for the chosen account only, off the main thread.
   - Use `kSecUseDataProtectionKeychain` if the signed build has the needed entitlements. Otherwise keep the legacy keychain behind the SecItem API (open question).
   - Migrate the session key separately and carefully. Losing it makes `live.enc` unreadable.
2. **Engine bridge (C).**
   - Inject a detector `WKUserScript` into a named `WKContentWorld`, isolated from page scripts.
   - The detector reports login-form presence and field roles (`autocomplete=username`, `current-password` and `new-password`, or `type=password`), never values, through a script message handler.
   - Take the origin from the message's `frameInfo.securityOrigin`, never from script content.
   - Tie each report to a per-navigation token, because WKFrameInfo is not stable.
3. **Consent UI (A).**
   - On focus of a detected username or password field, show a native account chooser anchored below the address bar. It names the exact origin and lists usernames only.
   - Fill happens only after the user selects an account. Then `evaluateJavaScript:inFrame:inContentWorld:` targets the same frame after a fresh origin recheck.
   - Never fill on page load, even with a single account. This is stricter than Chrome and follows the Chromium consent principle.
   - Save and update prompts appear after a submission heuristic: form submit, or navigation after a password field was filled. Options are Save, Never for this site and Not now.
4. **Cancellation and locking.**
   - Map `errSecUserCanceled` to `Cancelled`: dismiss silently and do not prompt again for that field until the next focus.
   - Map `errSecInteractionNotAllowed` to `Locked`: show a non-modal "Keychain locked" note and keep browsing usable.
   - Map `errSecAuthFailed` to `Store`.
   - Optionally require `userPresence` with a reusable `LAContext`, matching Chrome's off-by-default screen-lock setting.
5. **Matching.**
   - Exact origin only at first. No HTTP, no public-suffix or affiliation matching.
   - Cross-origin iframes stay unsupported (the current `verified` rule), and login fails closed.
   - Google sign-in remains separate (feature index CG11 and the [account research](google-account-profile.md)).

**Memory and privacy.**
- Secrets exist only transiently in the D/C adapter and are never logged, checkpointed or sent to telemetry. The current `Credential` design supports this.
- The detector script runs on every page, a small CPU and memory cost. Limit it to pages with password inputs through a quick DOM check.
- The never-save list stores origins only.

**Acceptance check.**
1. Use a synthetic login page loaded at `https://login.example.test/` (offline `loadHTMLString` with that base URL, as the smoke test does). Use a mock store for automation and a dedicated test keychain for one manual run.
2. Save two accounts.
3. Restart. Focusing the username field lists both, and choosing one fills only that frame.
4. The same page at `https://login.examp1e.test/` offers nothing.
5. Cancelling the Keychain prompt leaves the fields empty with no repeat prompt.
6. Locking the keychain shows the locked note and the page still works.

**Open questions.**
- Is the distributed build signed with keychain-access-groups? This decides data-protection keychain use.
- Should a one-time CSV import be offered? The plan proposes it with a plaintext warning.
- How should Chrome's PSL and affiliation behavior be treated? It was not sourced in this pass.

**Unsupported assumptions.** Chrome's public-suffix and affiliated-site matching rules were not verified. Two candidate Chromium docs returned 404.

## CG12 · Per-site permissions, clearing data and tracker blocking

**Sources (checked 2026-12-20).** [Site settings](https://support.google.com/chrome/answer/114662?hl=en) · [Cookies](https://support.google.com/chrome/answer/95647?hl=en) · [Media capture permission delegate](https://developer.apple.com/documentation/webkit/wkuidelegate/webview(_:requestmediacapturepermissionfor:initiatedbyframe:type:decisionhandler:)) · [WKPermissionDecision](https://developer.apple.com/documentation/webkit/wkpermissiondecision) · [cameraCaptureState](https://developer.apple.com/documentation/webkit/wkwebview/cameracapturestate) · [WKWebsiteDataStore](https://developer.apple.com/documentation/webkit/wkwebsitedatastore) · [WKHTTPCookieStore](https://developer.apple.com/documentation/webkit/wkhttpcookiestore) · [WKContentRuleList](https://developer.apple.com/documentation/webkit/wkcontentrulelist) · [Creating a content blocker](https://developer.apple.com/documentation/safariservices/creating-a-content-blocker)

**Chrome behavior (observed).**
- More than thirty per-site permission types exist, including location, camera, microphone, notifications, pop-ups, JavaScript, sounds, automatic downloads, clipboard and zoom levels.
- Prompts offer "Allow this time", "Allow while visiting the site" and "Never allow".
- View site information ▸ Site settings changes one site. "Reset permissions" clears them. Chrome auto-removes permissions for unused sites.
- Third-party cookies can be allowed or blocked, with `[*.]domain` exceptions. A temporary site allowance lasts 90 days.
- One site's data can be deleted from "See all site data and permissions".

**WebKit (observed).**
- `requestMediaCapturePermissionForOrigin…` (macOS 12) returns `grant`, `deny` or `prompt`. If it is not implemented, WebKit uses `prompt`.
- `cameraCaptureState` and `microphoneCaptureState` with setters (macOS 12) can stop live capture.
- WKWebsiteDataStore fetches records and removes data by type, by record or by modified-since date. WKHTTPCookieStore lists and deletes cookies and has a cookie policy.
- Content rule lists support `if-domain`/`unless-domain`, `if-top-url`/`unless-top-url`, `load-type: third-party`, resource types including `fetch`, `ping` and `websocket`, and the actions `block`, `block-cookies`, `css-display-none`, `ignore-previous-rules` and `make-https`. No rule-count limit was stated in the pages read.

**Project evidence (observed).**
- The site card ([SiteInfo.h](../app/native/SiteInfo.h)) shows:
  - Connection security (`serverTrust` and `hasOnlySecureContent`).
  - Notification permission, read from page JavaScript.
  - A per-page sound toggle that suspends media playback. It is not persisted.
  - A "Reset permissions" button that only resets that playback toggle ([line 137](../app/native/SiteInfo.h)).
  - A read-only "Cookies and site data" list of stored data types for the host ([line 76](../app/native/SiteInfo.h)), with no delete action.
- No WKUIDelegate exists, so camera and microphone requests fall to WebKit's default prompt. Nothing is persisted or shown in the site card.
- Blocking:
  - `rules()` builds a hard-coded three-domain `starter-1` list compiled once before the first view ([services.rs:128](../app/src/services.rs)).
  - `RuleSet::set_exception` and `unless-top-url` output exist ([blocking/src/lib.rs:88](../crates/blocking/src/lib.rs)) but are not wired. There are no persisted exceptions and no list updates.
  - The emitted resource types are `script`, `image`, `media`, `style-sheet`, `font` and `raw`, so `fetch`, `ping` and `websocket` trackers may pass (Assumption: whether `raw` covers them in current WebKit).
- Real sites use the persistent default data store ([Browser.m:216](../app/native/Browser.m)). The smoke test uses a non-persistent store.

**Gaps.**
- No stored permission decisions and no revoke.
- No per-site data deletion.
- No blocking exception UI or persistence, and no maintained list.
- The "Reset permissions" label overstates what it does.
- Geolocation, pop-ups and notifications have no browser-level policy. Public macOS WebKit delegates for these were not confirmed in this pass.

**Proposal.**
1. **Permission store (D or E, decided by B).**
   - A small table `site_permissions(origin, kind, decision, expires_us)`.
   - Implement the media-capture delegate in the WKUIDelegate file from CG10: a stored `grant` or `deny` applies; otherwise show a native sheet with Allow this time, Allow on this site and Don't allow.
   - Show camera and microphone rows in the site card with live state. Revoking calls `setCameraCaptureState:WKMediaCaptureStateNone` and updates the store.
   - Rename the existing reset button to "Reset site settings" and make it clear stored decisions too.
2. **Per-site data (C, A).**
   - Add "Delete data" to the site card's data detail. Filter `fetchDataRecordsOfTypes` by the host and its registrable parent, as the card already does, then `removeDataOfTypes:forDataRecords:`, and reload the page.
   - This leaves history and Keychain passwords alone, as [identity README](../crates/identity/README.md) prescribes.
   - The Clear Browsing Data sheet from CG10 handles time ranges.
3. **Blocking controls (H, A, app).**
   - Add a "Tracker blocking on this site" toggle in the site card that calls `set_exception` on a candidate clone.
   - Compile the clone under a fresh identifier. Swap it into every live view's `WKUserContentController` (remove the old list, add the new), then reload the affected tab. Persist exceptions and the last good version, as the [blocking README](../crates/blocking/README.md) describes.
   - Add `fetch`, `ping` and `websocket` to the blocked resource types after testing.
   - Choose a maintained list with a reviewed license before expanding beyond the starter set.
   - Optionally add `block-cookies` for third-party loads.

**Memory and privacy.**
- Compiled rule lists add memory. Module I already records `FilterBytes`, but native WebKit memory must be measured separately. Larger lists raise compile time at launch, which matters because navigation is gated on the compile.
- Permission records reveal visited sites. Keep them in the 0700 profile directory and clear them with "site settings" in Clear Browsing Data.
- Deleting site data signs the user out of that site. Confirm first and name the site.

**Acceptance check.**
1. Use a synthetic local page that loads `https://tracker.example.test/pixel.png` and calls `getUserMedia`.
2. The pixel is blocked by default.
3. Toggle blocking off for the page's host. After reload the pixel loads, and other sites still block it.
4. Choose "Allow on this site" for the camera, reload, and confirm no prompt appears. Revoke it in the site card. Capture stops and the next request prompts.
5. Set a cookie on `a.example.test` and `b.example.test`, delete `a`'s data, and confirm only `b`'s cookie remains (WKHTTPCookieStore `getAllCookies`).

**Open questions.**
- Which owner holds permission storage, D or E?
- Should Chrome's 90-day third-party-cookie allowance be mirrored?
- Which list source and license should be used?

**Unsupported assumptions.** WebKit's macOS defaults for geolocation and notification prompts without delegates, and whether third-party cookies are blocked by default in WKWebView, were not verified here.

## CG13 · Testing keyboard navigation, VoiceOver, zoom and narrow layouts

**Sources (checked 2026-12-20).** [Page zoom](https://support.google.com/chrome/answer/96810?co=GENIE.Platform%3DDesktop&hl=en) · [Accessibility for AppKit](https://developer.apple.com/documentation/appkit/accessibility-for-appkit) · [Accessibility Inspector](https://developer.apple.com/documentation/accessibility/accessibility-inspector) · [Full Keyboard Access](https://support.apple.com/guide/mac-help/use-full-keyboard-access-mchlc06d1059/mac) · [VoiceOver commands](https://support.apple.com/guide/voiceover/control-your-mac-with-keyboard-commands-vo2681/mac) · [WKWebView.pageZoom](https://developer.apple.com/documentation/webkit/wkwebview/pagezoom) (macOS 11) · [allowsMagnification](https://developer.apple.com/documentation/webkit/wkwebview/allowsmagnification) · [WCAG 2.2](https://www.w3.org/TR/WCAG22/) · [Chromium accessibility overview](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/docs/accessibility/overview.md)

**Chrome and platform behavior (observed).**
- Chrome zoom: ⌘= / ⌘− / ⌘0. Zoom persists per site, can be reset per site in Site settings ▸ Zoom levels, and has a default zoom setting.
- Chromium exposes browser UI and web content through NSAccessibility on macOS. It debugs with `chrome://accessibility`, tree dumps and Accessibility Inspector.
- AppKit controls are accessible by default. Custom views need role protocols, or `NSAccessibilityElement` for non-view elements.
- Accessibility Inspector audits clipped text, missing labels, text size and contrast.
- macOS "Keyboard navigation" makes Tab move between controls. Full Keyboard Access adds broader keyboard control.
- VoiceOver uses VO = Control-Option (or Caps Lock). VO-arrows move, VO-Space activates and VO-Shift-Down/Up enter and exit groups.
- Useful WCAG 2.2 targets for browser chrome: 2.1.1 Keyboard, 2.4.7 Focus Visible, 2.4.11 Focus Not Obscured, 2.5.8 Target Size of 24 × 24 px, 1.4.4 Resize Text to 200%, and 1.4.10 Reflow at 320 CSS px. WCAG targets web content; here it is a yardstick, not a compliance claim.

**Project evidence (observed).**
- Many toolbar buttons set `accessibilityLabel` (for example [Shell.m:714](../crates/shell/native/Shell.m)).
- Gaps in labels and state:
  - New-tab shortcut buttons show a single letter with only a tooltip ([Shell.m:451](../crates/shell/native/Shell.m)).
  - The tab strip is made of custom `TabButton` and `GroupButton` views. Selected state and strip focus (`stripFocus`) are not exposed as accessibility attributes.
  - No focus ring is drawn for strip focus (Assumption from code reading).
- [layout.m](../crates/shell/tests/native/layout.m) checks geometry at 440 and 1470 points, command emission, Control-Tab, Fn-F and suggestion keyboard handling. It checks no accessibility attributes.
- Web pages have no zoom commands. `pageZoom` is used only to restore checkpoints ([Browser.m:372](../app/native/Browser.m)). PDFs keep PDFView's native zoom, and `scaleFactor` is checkpointed.
- The address placeholder shortens below 210 points ([Shell.m:824](../crates/shell/native/Shell.m)).

**Gaps.** No accessibility-tree tests, VoiceOver script, web zoom, per-site zoom, visible strip focus indicator, accessible tab selection state, or minimum-width policy.

**Proposal (testing layers).**
1. **Automated accessibility-tree assertions (A).** Extend the native tests:
   - Walk `accessibilityChildren` from the ShellView.
   - Every enabled actionable element has a non-empty `accessibilityLabel` and a role.
   - The selected tab reports `accessibilitySelected`.
   - Tabs are exposed as radio buttons in a tab group (`NSAccessibilityTabGroupRole`, Assumption on the best role mapping).
   - Run at 440 and 1470 points.
2. **Synthesized keyboard tests (A).**
   - Extend the existing NSEvent tests: Tab order across toolbar controls with keyboard navigation on, ⌘L focus, Escape, strip arrows and Control-←/→ moves.
   - The system Full Keyboard Access setting cannot be toggled from tests. Document it as a manual precondition.
3. **Zoom (A, C).**
   - Add View ▸ Zoom In / Zoom Out / Actual Size (⌘= / ⌘− / ⌘0).
   - Web tabs: step `pageZoom` through a fixed ladder such as 50–300%.
   - PDF tabs: `zoomIn:`/`zoomOut:` on PDFView.
   - Persist per-host zoom in the library (optional, matching Chrome). Respect it on restore and in checkpoints.
4. **Manual VoiceOver script (A, I).** A scripted pass, recorded per release with sanitized notes:
   - VO-Right through the toolbar, select a tab and edit the address.
   - Open a new-tab shortcut.
   - Zoom a PDF with ⌘= without a pointer.
   - Open the site card and close it with Escape.
5. **Accessibility Inspector audit** of the main window at 440 and 1470 points. Fix unlabeled, clipped and contrast findings.
6. **Narrow layouts.** Set and test a minimum window width. With every toolbar control visible at that width, confirm targets are at least 24 × 24 pt. At 200% text size (where AppKit allows), labels must not clip.

**Memory and privacy.** No memory impact. Test artifacts such as screenshots and accessibility dumps must use synthetic pages only.

**Acceptance check.**
1. With VoiceOver on and no pointer, VO-navigate to the second tab and activate it. VoiceOver announces it as selected.
2. Press ⌘L, type `example.org` and press Return.
3. Open a local test PDF with ⌘O and press ⌘= twice. The PDF scale increases.
4. Re-run the automated accessibility-tree test, which fails on any unlabeled actionable element.

**Open questions.** What minimum window width should the shell support? Should per-site zoom apply to local PDFs by file? Can `XCUIApplication.performAccessibilityAudit` run against the bundled app? Its availability could not be confirmed (doc URL returned 404).

## CG14 · Profile isolation and sync trade-offs (sync deferred)

**Sources (checked 2026-12-20).** [Chrome profiles](https://support.google.com/chrome/answer/2364824?hl=en) · [Chrome sign-in](https://support.google.com/chrome/answer/185277?hl=en) · [What Chrome syncs](https://support.google.com/chrome/answer/165139?hl=en) · [WKWebsiteDataStore init(forIdentifier:)](https://developer.apple.com/documentation/webkit/wkwebsitedatastore/init(foridentifier:)) (macOS 14) · [remove(forIdentifier:)](https://developer.apple.com/documentation/webkit/wkwebsitedatastore/remove(foridentifier:completionhandler:)) (macOS 14)

**Chrome behavior (observed).**
- Profiles keep separate bookmarks, history, passwords and settings, and each can sign in to a different account.
- The help page does not present profiles as a security boundary: anyone using the device can switch profiles and see browsing history.
- Sync covers bookmarks, reading list, passwords, payment and contact info, extensions, settings, and optionally tabs and history.
- An optional passphrase encrypts synced data with limits, such as no full history sync. Changing it deletes server data and signs devices out.

**Project evidence (observed).**
- [PLAN.md](../PLAN.md) keeps one main Google session and says separate profiles and bookmark sync are unnecessary.
- Real pages use WebKit's persistent default data store. The smoke test uses a non-persistent store ([Browser.m:216](../app/native/Browser.m)).
- The library and encrypted `live.enc` live in a 0700 directory ([services.rs:93](../app/src/services.rs)), and the session key is in Keychain.
- The toolbar "Local profile" menu offers session save, restore and diagnostics ([Shell.m:1099](../crates/shell/native/Shell.m)).
- The [account research](google-account-profile.md) keeps the generic avatar.

**Trade-offs.**

| Option | Isolation | Memory | Privacy and complexity |
| --- | --- | --- | --- |
| Single profile (current) | None between work and personal | Lowest: one data store, shared cache | Simplest. Matches the plan. |
| Identified WebKit stores, `init(forIdentifier:)` | Separate cookies, storage and cache per UUID | Higher: duplicated caches, likely more networking state (Assumption) | Requires macOS 14. Library, Keychain namespaces and recovery must also be split per profile. |
| Separate app instances or data directories | Full | Highest | Heavy. No clear benefit for the study goal. |
| Sync (any form) | — | Background work | Needs an account service and encryption design. Deferred by plan. |

**Proposal.**
- Keep one profile and defer sync.
- Use identified stores only as a **test fixture**: a hidden debug option creates a UUID store, runs a sign-in persistence check with a synthetic site, then calls `remove(forIdentifier:)`.
- This gives CG11 and CG12 an isolated live-test environment without touching the user's real store. The main README requires that live checks avoid personal accounts.
- If profiles are ever revisited, the library path, Keychain service names and `live.enc` must be keyed by profile ID first.

**Acceptance check.**
1. On macOS 14+, run a debug check that creates an identified store and sets a synthetic cookie for `https://session.example.test` through WKHTTPCookieStore.
2. Relaunch with the same UUID. `getAllCookies` returns it, and the default store does not contain it.
3. Remove the store. It is gone.

**Open questions.** Is macOS 14 an acceptable floor for the test fixture? README features target macOS 12+.

## CG15 · Built-in features versus extension support (full compatibility deferred)

**Sources (checked 2026-12-20).** [Chrome extensions](https://developer.chrome.com/docs/extensions) · [declarativeNetRequest](https://developer.chrome.com/docs/extensions/reference/api/declarativeNetRequest) · [WKWebExtension](https://developer.apple.com/documentation/webkit/wkwebextension) · [WKWebExtensionController](https://developer.apple.com/documentation/webkit/wkwebextensioncontroller) · [WKWebExtensionControllerDelegate](https://developer.apple.com/documentation/webkit/wkwebextensioncontrollerdelegate) · [WKWebExtensionContext](https://developer.apple.com/documentation/webkit/wkwebextensioncontext) · [Safari web extensions](https://developer.apple.com/documentation/safariservices/safari-web-extensions)

**Observed.**
- Chrome extensions use APIs such as tabs, downloads, bookmarks, cookies, webNavigation, sidePanel and content scripts.
- declarativeNetRequest guarantees at least 30,000 enabled static rules, 30,000 dynamic rules, 5,000 session rules and 1,000 regex rules. Its actions are block, redirect, allow, upgradeScheme, modifyHeaders and allowAllRequests.
- WebKit offers `WKWebExtension`, `WKWebExtensionController`, its delegate and `WKWebExtensionContext` on **macOS 15.4+**.
  - The host loads extensions from a directory, a ZIP or an app extension bundle.
  - It must report tab and window events (`didOpenTab`, `didActivateTab`, `didMoveTab` and others).
  - It must implement permission prompts (`promptForPermissions`, `promptForPermissionMatchPatterns`, `promptForPermissionToAccessURLs`) and new tab and window creation.
  - Grants are stored per context with optional expiry.
- Safari web extensions ship inside an app and need the Apple Developer Program for distribution.
- Nothing read here suggests that Chrome Web Store packages install directly.

**Project evidence (observed).** PLAN.md says the four named Chrome extensions need not run, adjacent tabs and keyboard rearrangement are built in, and ad and tracker blocking is native. No extension code exists. The plan does not name the four extensions, so the mapping below works by category.

| Typical extension need | Built-in coverage | Status |
| --- | --- | --- |
| Open new tab next to current | ⌘T adjacent insertion (B) | Shipped |
| Move tabs with keyboard | ⇧⌘←/→ with strip focus (A) | Shipped |
| Tab cycling | Control-Tab and Control-Shift-Tab (A) | Shipped in `ff5b500` |
| Ad and tracker blocking | WKContentRuleList (H) | Starter list only (CG12) |
| Session and tab managers | Save Tab Session, ⇧⌘T, groups (B, F) | Partial; automatic recovery is CG05 |
| Password manager | Keychain autofill (D) | Missing (CG11) |
| Tab search and switching | Tab search popover (A, B) | Partial (CG06) |
| Dark mode, readers, translators, page tools | None | Deferred |

**Proposal.** Keep full extension compatibility deferred. Close the built-in gaps first (CG06, CG11, CG12). If an extension runtime is reconsidered:
- Spike `WKWebExtensionController` behind a debug flag on macOS 15.4+ with one synthetic local extension (a content script plus a declarative rule).
- Measure memory per background context.
- Prototype permission UI.
- Wiring every B tab event into the controller is a contract-level change.

**Memory and privacy.**
- Each extension background context adds a WebKit process or worker cost. This works against the memory goal.
- Content scripts can read every page, including ChatGPT drafts, so the permission UI must be strict.
- WKWebExtension needs macOS 15.4, above the current macOS 12 floor.

**Acceptance check (built-in coverage, no extensions installed).**
1. In one window press ⌘T between two tabs. The new tab is adjacent.
2. Move it with ⇧⌘→ under strip focus, and cycle tabs with Control-Tab.
3. On a synthetic page, confirm the starter tracker domain is blocked. After the CG12 toggle exists, confirm a site exception unblocks it only on that site.

**Open questions.** Which four Chrome extensions does the plan mean? They should be listed so the mapping can be checked rather than inferred.

## CG16 · Developer inspection with public WebKit APIs on macOS

**Sources (checked 2026-12-20).** [WKWebView.isInspectable](https://developer.apple.com/documentation/webkit/wkwebview/isinspectable) (macOS 13.3) · [WebKit blog: Enabling the inspection of web content in apps](https://webkit.org/blog/13936/enabling-the-inspection-of-web-content-in-apps/) · [Chrome DevTools overview](https://developer.chrome.com/docs/devtools/overview) · [WKContentWorld](https://developer.apple.com/documentation/webkit/wkcontentworld)

**Observed.**
- Chrome DevTools panels include Elements, Console, Sources, Network, Recorder, Performance, Memory, Application and Security (⌘⌥I, ⌘⌥J, ⌘⌥C).
- `isInspectable` defaults to false. Setting it to true at any time lets Safari's Web Inspector attach from the Develop menu, under the Mac's name.
- Setting it back to false closes an attached inspector.
- Apps linked against SDKs older than macOS 13.3 keep the old rule, where debug builds are inspectable.
- The blog describes general Web Inspector capabilities and lists no app-specific restrictions.
- No public API in the pages read opens the inspector programmatically or exposes console and network logs to the host app.

**Project evidence (observed).**
- `inspectable` is never set. `grep` finds no use in `app/` or `crates/`.
- Browser ▸ Tab Diagnostics reports loaded and unloaded tabs and activity ([Browser.m:1031](../app/native/Browser.m)).
- PDFs use PDFKit, which has no web inspector.

**Gaps.** No way to inspect a page's DOM, console or network in the integrated app.

**Proposal (A, C).**
- Add Developer ▸ "Allow Web Inspector for This Tab" (⌘⌥I, matching Chrome). It sets `web.inspectable = YES` on that tab's WKWebView only, shows a check mark and tells the user to open Safari's Develop menu.
- It is off by default and never persisted, so each launch starts closed.
- Turning it off sets `inspectable = NO`.
- Do not build an in-app console or network panel:
  - Hooking `console` in the page world is visible to and alterable by the page.
  - Running it in an isolated `WKContentWorld` would not see page-world console calls.
  - Neither matches Web Inspector.
- "View Source" can be deferred. Fetching source again would repeat the request, and `outerHTML` is the live DOM, not the source.

**Memory and privacy.**
- No cost until Web Inspector attaches.
- While enabled, any local process able to drive Safari's Develop menu can read that page's DOM, storage and cookies. Keep it per tab, temporary and visibly indicated, for example a tab badge.
- Requires macOS 13.3 or later. Hide the item on older systems.

**Acceptance check.**
1. Open a synthetic local page that calls `console.error("probe")` and `fetch("/data.json")`.
2. Enable "Allow Web Inspector for This Tab". In Safari ▸ Develop ▸ (this Mac) the page appears. Console shows `probe` and Network shows `/data.json`.
3. Disable the item. The inspector closes and the page disappears from the menu.

**Open questions.** Should the item be hidden behind a hidden preference for non-developer users? Safari's developer-features setting must be on (Assumption: exact setting name not verified in this pass).

## Three most useful follow-up tasks

| # | Task | IDs | Modules and files | Depends on | Parallel? |
| --- | --- | --- | --- | --- | --- |
| 1 | **WebKit UI delegate: uploads, downloads and transfer protection.** Add a WKUIDelegate with an open panel, plus a WKDownload policy, delegate and Downloads popover. Set `Activity.transferring`. Optionally add the media-capture permission sheet from CG12. | CG10, CG12 (part) | C, app (new native file plus one-line hook in `page_open`), A (popover) | None to start. B's review for any `app/` wiring. | Yes, with 3. Shares `page_open` with task 2, so keep the code in a new file and merge first, or coordinate the one-line hook. |
| 2 | **In-place address navigation with error overlay.** Load typed URLs into the existing WKWebView, keep views on failure and crash, and add Retry. Then carry back/forward lists in web checkpoints so unloading still works. | CG07 | C, B (`Command::Navigate` semantics: **contract proposal**), app (`Browser.m`, `macos.rs`), F (NavigationState fields already exist) | B owner agreement on the contract. CG01 owner awareness, because unloading eligibility changes. | Partly. Touches `Browser.m` navigation code, so sequence its `page_open` changes after task 1's hook or coordinate. Independent of task 3. |
| 3 | **Library management UI: bookmarks and history.** Add the bookmark import preview (JSON and new HTML parser), URL-level duplicate warning, manager window with reorder, move, delete and undo with tombstones, ⌘D edit popover, a History window with search and delete, and Clear Browsing Data (history parts first). | CG09, CG10 (history), CG08 (shortcut table, optional) | E (`move_bookmark`, `delete_visit`, tombstones, HTML import), A (windows and sheets), app (`services.rs` wiring and menu refresh) | None for E. Cookie and site-data clearing needs C, which can come from task 1's owner later. | Yes. Fully parallel with tasks 1 and 2 (different files), except one menu-refresh path in `services.rs`. |

Why these three: task 1 removes a silent study blocker, since uploading a PDF to ChatGPT is impossible today, and it protects transfers from unloading. Task 2 fixes the most visible Chrome difference in daily navigation. Task 3 turns existing, tested library code into user-facing features with little engine risk. CG11 autofill is the next candidate after these. It needs the Keychain API migration and a signing decision first.

## Limitations

- No code was run against live sites, and no interactive macOS checks were made. All acceptance checks are proposals.
- Several Chrome Help URLs without a platform parameter served Android content (history, clear browsing data). Desktop retention and time-range details are therefore not confirmed.
- Chrome password origin-matching rules (public suffix, affiliation) and Tab Search's coverage of closed tabs and other windows were not confirmed from primary sources.
- Apple pages were read through the documentation JSON. Some long pages were partly summarized by the fetch tool. Claims rely on their verbatim sections where possible.
- The feature index is dated 2026-12-21, one day after this report's check date. Its content was used as-is.
