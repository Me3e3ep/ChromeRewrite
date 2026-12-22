# Visual fidelity refinements versus Chrome on macOS

Checked 2026-12-22 against `origin/main` at `88c2120`. This is an audit only. It changes no production code, tests or other files.

**Scope.** It covers every visible browser surface except the tab-group and three-dot dropdown menus, which `claude/menu-keyboard` and `claude/menu-layout` cover. It does not repeat the functional gaps in `research/desktop-gaps.md` (CG06–CG16) on `origin/claude/desktop-gaps`. That report has no visual-appearance findings; its only "dark mode" row is about extensions.

**How to read it.** Each finding separates *Observed* (code, renders or Chromium sources) from *Proposal*. Severity: **H** is visible to every user and breaks the Chrome resemblance on its own. **M** is a clear mismatch on a common surface. **L** is polish. Owner letters follow the [module table](../README.md#starting-a-parallel-session): A = `shell` (`crates/shell`), B = tabs/contracts/`app` (the main chat), C = engine (`app/native/*.h` are integrated into `app/`, so B owns those edits).

**Chromium references.** These come from Chromium `main`, read on 2026-12-22 through the GitHub mirror (`raw.githubusercontent.com/chromium/chromium/main/…`). The files carry no commit SHA, so the values are "main as fetched on 2026-12-22". Files: `chrome/browser/ui/layout_constants.cc`, `chrome/browser/ui/tabs/tab_style.cc`, `chrome/browser/ui/views/tabs/{tab.cc,tab_strip_control_button.cc,tab_group_header.cc,tab_group_underline.cc,common/tab_group_style.cc,hovercard/tab_hover_card_bubble_view.{h,cc},hovercard/tab_hover_card_controller.cc}`, `chrome/browser/ui/views/omnibox/{omnibox_match_cell_view.{h,cc},omnibox_result_view.cc,omnibox_popup_view_views.cc,rounded_omnibox_results_frame.cc}`, `chrome/browser/ui/views/{find_bar_view.cc,find_bar_host.cc,chrome_layout_provider.cc,chrome_typography.cc}`, `chrome/browser/ui/views/location_bar/location_icon_view.cc`, `chrome/browser/ui/color/{material_chrome_color_mixer.cc,material_tab_strip_color_mixer.cc,material_omnibox_color_mixer.cc,material_new_tab_page_color_mixer.cc,omnibox_color_mixer.cc,chrome_color_mixer.cc}` and `ui/color/{sys_color_mixer.cc,ref_color_mixer.cc}`, `ui/views/layout/layout_provider.cc`.

Some values could not be resolved from source: the frame colors, the tab-group hex palette, the macOS tab-search button position, the toolbar icon size constant and the tab title font. The text marks these as *unverified*. Dark neutral reference colors depend on the `kChromeDarkNeutrals26` feature, so both candidates are listed, for example Neutral25 = `#3C3C3C` or `#363840`.

## Top 10

| # | Sev | Surface | Finding | Owner |
| --- | --- | --- | --- | --- |
| 1 | H | Whole window | No light mode: every shell color is hard-coded dark, so the browser looks identical under the light system appearance | A |
| 2 | H | Popovers and pages | Mixed appearances: site information, Downloads and the error page are forced light inside the dark chrome; Tab Search, hover cards, suggestions and Find are forced dark | A, B |
| 3 | H | Tab strip | No loading throbber, no audio or mute indicator and no unloaded-tab cue. The state exists in `TabSnapshot.state` and the engine but is dropped by the line protocol | A (protocol), B (audio) |
| 4 | M | Tab strip, Tab Search | Favicons exist only for 7 bundled hosts. Every other site shows the same drawn globe | A, C |
| 5 | M | Tab strip | Inactive tabs show a close button only while hovered. Chrome shows it on every tab above its minimum width | A |
| 6 | M | Toolbar, strip | Toolbar and strip buttons have no hover or pressed background, and four controls are text glyphs (`+ ⌄ ⋮ ×`) rather than icons | A |
| 7 | M | Frame, tabs, toolbar | The dark palette is far darker and higher contrast than Chrome's. The strip is `#050505`, and inactive tab titles use the same pure white as the active tab | A |
| 8 | M | Address bar | The suggestions panel floats 4 pt below the pill with 32 pt rows. Chrome merges it with the location bar and uses 40 pt rows, 16 pt corners and blue URLs | A |
| 9 | M | Address bar | The URL shows `https://` and `www.` when unfocused. At 440 pt only about 108 pt of text is left, so the path is never visible | A |
| 10 | M | Find bar | No `n/m` match count (only blank or "No results" at 10 pt), and the text field draws its own bezel inside the bar | A, C |

Counts: **H 3 · M 11 · L 10** (24 findings).

## What was run

| Check | Result |
| --- | --- |
| Built `crates/shell` and `app/native` from `git archive HEAD` into a scratch directory with `clang -fobjc-arc -fblocks -framework AppKit -framework WebKit` | 8/8 built |
| Existing fixtures `layout`, `hover`, `groups`, `tab_search`, `new_tab_shortcuts`, `omnibox`, `library`, `downloads` with `SHELL_PREVIEW_DIR` set to scratch | 8/8 exit 0 |
| New scratch harness `render.m`: `ShellView` at 440 × 600, 800 × 640 and 1440 × 900, with `NSApp.appearance` and the window set to Aqua, then DarkAqua. It covers the new-tab page, a web page with a hovered tab, the Find bar, an active download and the error page, plus a hover card, Tab Search, suggestions, the Downloads list and site information at 800 pt. Synthetic data only (`example.test`, `github.com`, a `/tmp/synthetic` PDF path) | 28 PNGs, no failures |
| Pixel and code comparison against the Chromium values above | See findings |

To reproduce: copy `render.m` from the notes folder below into an empty temporary directory, then extract `git archive HEAD crates/shell app/native` into `src/` there. Build with `clang -fobjc-arc -fblocks -framework AppKit -framework WebKit render.m -o render` and run `./render <out-dir>`. No Cargo checks were run, because nothing in the repository changed.

**Not covered:** live WebKit pages and real favicons, physical pointer hover timing, real full screen (the harness cannot enter it), Retina versus 1× rendering differences, VoiceOver, and the bookmark manager, History and Clear Browsing Data windows beyond the existing fixture previews. Those windows use standard AppKit controls and follow the system appearance, so they look native rather than Chrome-like by design. They are not scored here.

## Findings

### V1 · H · No light mode (whole window)

**Observed.**
- All chrome colors are fixed sRGB literals through `shade()` and `surface()` ([Shell.m:31–34](../crates/shell/native/Shell.m)). Examples: strip `shade(5,5,5)` and pill `shade(32,33,36)` ([Shell.m:991–992](../crates/shell/native/Shell.m)), all labels `NSColor.whiteColor`, and several controls pinned to `NSAppearanceNameDarkAqua`, such as the address field near [Shell.m:921](../crates/shell/native/Shell.m).
- Renders `ntp-800-light.png` and `ntp-800-dark.png` are pixel-identical in layout and color, and so are the `page-*` pairs.
- The tab-group palette is the dark-mode set only ([Shell.m:699](../crates/shell/native/Shell.m), blue `#8AB4F8`).

**Chrome.**
- Chrome follows the system appearance by default.
- Light values (`material_chrome_color_mixer.cc`, `sys_color_mixer.cc`):
  - toolbar and active tab `kColorSysBase` = `#FFFFFF`
  - inactive tab text `#474747`, active tab text `#1F1F1F`
  - toolbar icons `#474747`
  - omnibox background `#EFEDED` (grayscale) or about `#EDF2FA` (baseline)
- The header or frame is `kColorSysHeader`: `#E3E3E3` grayscale, `#D3E3FD` baseline. Which applies with no theme is *unverified*.
- Tab-group light hex values are *unverified*. `gfx::kTabGroup*LightMode` was not found.

**Check.** Run `render.m`, then compare `ntp-800-light.png` with `ntp-800-dark.png`.

**Proposal.**
- Add a small semantic palette in Shell.m: `ShellColor(@"frame")`, `@"toolbar"`, `@"tabText"`, `@"tabTextInactive"`, `@"icon"`, `@"omnibox"` and so on. Build each with `+[NSColor colorWithName:dynamicProvider:]`, choosing the light or dark value from `NSAppearance.currentDrawingAppearance`.
- Remove the per-control `DarkAqua` pins and `whiteColor` tints.
- Groups need a light palette too.
- This is the largest change in the list. If a dark-only browser is an intentional product choice (the user's menu references are dark), record that decision instead, and V2 becomes the priority.

**Owner.** A.

### V2 · H · Mixed appearances across popovers and pages

**Observed.**
- **Forced light (Aqua):**
  - site information `SiteInfo.h:26`, with a teal-tinted card `SiteInfo.h:7`
  - Downloads `DownloadList.m:59` (white fill at line 40)
  - error page `ErrorPage.h:61` (white fill at line 51)
- **Forced dark:**
  - Tab Search `TabSearch.h:164`
  - hover card, a dark layer at [Shell.m:1058](../crates/shell/native/Shell.m)
  - suggestions [Shell.m:1536](../crates/shell/native/Shell.m)
  - Find [Shell.m:1739](../crates/shell/native/Shell.m)
  - dropdowns [Shell.m:1300](../crates/shell/native/Shell.m)
- **Follows the system:** the bookmark editor popover (`Library.m:182`, no appearance set) and the library windows.
- So in a dark window the toolbar ↓ opens a white panel and a failed load paints a full white page (`suggest-dark.png`, `error-800-dark.png`, `downloads-dark.png`, `siteinfo-dark.png`).

**Chrome.**
- Every bubble (page info, downloads, bookmark, tab search, hover card, find) uses the same `kColorSysBase` / dialog colors as the window, in both modes.
- The network error page also follows `prefers-color-scheme`.

**Check.** View `previews/error-800-dark.png` and `previews/downloads-dark.png`.

**Proposal.**
- Delete the `appearance=` pins in `SiteInfo.h`, `DownloadList.m`, `ErrorPage.h`, `TabSearch.h` and the hover card, suggestions and Find bar.
- Draw backgrounds with `NSColor.windowBackgroundColor` or the V1 palette.
- In `ErrorPage`, swap `colorWithWhite:` for `labelColor`, `secondaryLabelColor` and `tertiaryLabelColor`.
- If V1 is declined, pin all of them to the same appearance as the window instead.

**Owner.** A for the shell files; B for `app/native/SiteInfo.h` and `ErrorPage.h`.

### V3 · H · No loading, audio or unloaded indicators in tabs

**Observed.**
- `TabButton` draws only a favicon or globe, a title and a close button ([Shell.m:186–231](../crates/shell/native/Shell.m)).
- `render_line` sends `id|title|url|group|color|gid|collapsed` and drops `TabSnapshot.state` ([crates/shell/src/lib.rs:47](../crates/shell/src/lib.rs)). `PageState` already has `Loading` and `Unloaded` ([contracts/src/lib.rs:40](../crates/contracts/src/lib.rs)).
- Playback is known in the engine (`page.playing`, `app/native/Browser.m:426,839`) but not in the snapshot.
- The only loading cue is the toolbar Reload→Stop swap for the *selected* tab.

**Chrome.**
- The favicon slot shows a throbber while loading.
- An alert indicator (16 pt, `TAB_ALERT_INDICATOR_ICON_WIDTH`, `layout_constants.cc`) sits left of the close button for audio, mute, recording and similar states (`tab.cc`: `right = close_x;`).
- Memory Saver marks discarded tabs. That last point comes from Chrome Help, *unverified* in source here, and fits this project's unloading goal.

**Check.** Load any page in the app and watch the tab while it loads. Play audio in a background tab: no tab cue appears.

**Proposal.**
- **A:** Append `state` as an 8th field in `render_line`, coded `l`, `r`, `f` or `u`. This is shell-crate only, with no contract change. Then draw a 16 pt spinning arc in the favicon slot while loading, and a dimmed favicon or dotted ring for unloaded tabs.
- **B:** For audio, the contract proposal is an `audible: bool` on `TabSnapshot`, fed from the existing activity event. Draw `speaker.wave.2` at 16 pt left of the close button. Muting can follow later.

**Owner.** A, plus B for the audio contract.

### V4 · M · Favicons limited to seven bundled hosts

**Observed.**
- `siteIcon()` returns a bundled PNG only for google, github, youtube, wikipedia, apple, microsoft and duckduckgo over HTTPS ([Shell.m:56–87](../crates/shell/native/Shell.m)).
- Everything else, including every local PDF, gets the same stroked globe ([Shell.m:208–214](../crates/shell/native/Shell.m)).
- In the renders, five of six tabs show identical globes (`page-800-dark.png`). Tab Search uses the same function (`TabSearch.h:194`).

**Chrome.**
- Chrome shows each site's favicon (`gfx::kFaviconSize` = 16) and a document icon for local PDFs.

**Check.** View `previews/page-1440-dark.png`.

**Proposal.**
- **C/B:** After `didFinishNavigation`, read `link[rel~=icon]` (or `/favicon.ico`) through WebKit's own session, decode it to 16 × 16 at 2×, and keep an in-memory LRU of 64 entries, about 64 × 4 KB. Pass it to the shell keyed by host. This adds no extra network fetch beyond the page's own icon request.
- **A:** Show `NSWorkspace iconForFileType:@"pdf"` for `file:` PDFs.
- Measure the memory before and after, given the project's goal.

**Owner.** C/B (fetch), A (draw).

### V5 · M · Inactive tabs hide the close button until hover

**Observed.**
- `closeRect` is empty unless the tab is hovered or selected, and also when it is narrower than 68 pt ([Shell.m:158–162](../crates/shell/native/Shell.m)).
- The hover hit area is a 22 × 24 *ellipse* ([Shell.m:161](../crates/shell/native/Shell.m)).
- The glyph is the text "×" at a fixed point ([Shell.m:230](../crates/shell/native/Shell.m)).

**Chrome.**
- `tab.cc` hides the close button on inactive tabs only below `GetMinimumInactiveWidth()` (32 pt by `tab_style.cc` arithmetic) and keeps it while the tab is hovered.
- The close button is 16 pt (14 with rounded icons), from `TAB_CLOSE_BUTTON_SIZE`, with a circular hover. (The `tab.cc` rule came from a truncated read, so confidence is medium.)

**Check.** View `previews/page-800-dark.png`. Only the active and hovered tabs show ×.

**Proposal.**
- Show the button whenever `w>=68` (keep the current threshold) regardless of hover.
- Make `closeRect` a 20 × 20 circle centered at `(w-21, 17)`.
- Draw the `xmark` SF Symbol at 10 pt semibold instead of text.

**Owner.** A.

### V6 · M · No hover or pressed states on toolbar and strip controls, and glyph-character icons

**Observed.**
- Back, Forward and Reload, the star, Downloads, the profile, the groups button, ⋮, `+` and `⌄` are all `bordered=NO` NSButtons with no tracking area and no background ([Shell.m:892–893, 925–971](../crates/shell/native/Shell.m)).
- `+` and `⌄` and `⋮` are literal text characters ([Shell.m:892, 893, 971](../crates/shell/native/Shell.m)), so their size and baseline depend on font metrics.
- Toolbar frames are 32 × 28 for navigation ([Shell.m:1022](../crates/shell/native/Shell.m)) and 28 × 28 for the others.

**Chrome.**
- Toolbar buttons are 34 × 34 (`TOOLBAR_BUTTON_HEIGHT`) with 7 pt insets, and their hover and pressed ink is a full pill (`toolbar_button.cc`: `min(w,h)/2`).
- New-tab and strip control buttons are 28 × 28 circles with 16 pt icons (`tab_strip_control_button.cc`).
- The hover color is `kColorSysStateHoverOnSubtle` (Neutral10 at `0x0F` light, Neutral99 at `0x1A` dark).

**Check.** Move the pointer over any toolbar button in the app: nothing changes. Physical hover needs a person to confirm.

**Proposal.**
- Add one `HoverButton : NSButton` subclass with a tracking area. It fills a pill (`MIN(w,h)/2` radius) at 10% white (dark) or 6% black (light) on hover, and 16% when `isHighlighted`.
- Use it for all toolbar and strip controls.
- Replace the text glyphs with `plus`, `chevron.down`, `ellipsis` (rotated 90°, or a vertical three-dot image) at 15–16 pt.
- Resize navigation buttons to 34 × 34.

**Owner.** A.

### V7 · M · Dark palette tones and contrast

**Observed (sRGB).**
- Strip: `#050505` ([Shell.m:991](../crates/shell/native/Shell.m)).
- Toolbar, active tab and new-tab page: `#353535` ([Shell.m:34](../crates/shell/native/Shell.m)).
- Omnibox: `#202124` ([Shell.m:992](../crates/shell/native/Shell.m)).
- Inactive hover pill: `#282828` ([Shell.m:194](../crates/shell/native/Shell.m)).
- Tab separator: `#464646`, 1 × 18 ([Shell.m:198](../crates/shell/native/Shell.m)).
- All tab titles are white ([Shell.m:216](../crates/shell/native/Shell.m)).

**Chrome dark, grayscale.**
- Header: Neutral12 `#1F2020` / `#1C1E22`.
- Toolbar and active tab: Neutral25 `#3C3C3C` / `#363840`.
- Omnibox: Neutral15 `#282828` / `#22242A`.
- Hovered inactive tab: Neutral30 `#474747` / `#42444D`.
- Tab divider: Neutral25, 2 × 16, radius 1 (`tab_style.cc`).
- Inactive tab text: Neutral80 `#C7C7C7` / `#C2C3CC`, held to a contrast of at least 7.98:1. Active text: Neutral90 `#E3E3E3` / `#DADBE5`.
- The non-grayscale baseline dark header is Secondary12 `#002238`. Which variant ships with no theme is *unverified*.

**Check.** Sample `page-800-dark.png` at (400, 20) and (400, 60). The strip-to-toolbar contrast ratio is about 1.7:1 (`#050505`/`#353535`), against about 1.5:1 for Chrome's `#1F2020`/`#3C3C3C`. The larger difference is the strip itself: near-black instead of dark grey, and every surface sits about 7–10 sRGB levels darker than Chrome's.

**Proposal.**
- Move to the grayscale values above: strip `#1F2020`, toolbar `#3C3C3C`, omnibox `#282828`, hover `#474747`, divider 2 × 16 radius 1 `#3C3C3C`, inactive text `#C7C7C7`.
- Hide the divider on *both* sides of a hovered tab. Today the left neighbour's divider stays.
- Have a person compare against a Chrome window side by side (see "Needs a human eye").

**Owner.** A.

### V8 · M · Address suggestions panel geometry and styling

**Observed.**
- A separate rounded panel sits 4 pt below the pill (`top=NSMinY(pill)-4`, [Shell.m:1532](../crates/shell/native/Shell.m)), with corner radius 12 and fill `#2D2E31` ([Shell.m:1536](../crates/shell/native/Shell.m)).
- Rows are 32 pt, and the selection is blue-grey `#424B5B` ([Shell.m:1548](../crates/shell/native/Shell.m)).
- Title and URL share one white run as `Title — URL`.
- The typed text is bold even inside URLs and on the "what you typed" row ([Shell.m:1558](../crates/shell/native/Shell.m)) (`suggest-dark.png`).

**Chrome.**
- The results frame merges with the location bar: a transparent cut-out lets the field show through (`rounded_omnibox_results_frame.cc`).
- Expanded radius is 16 (`kOmniboxExpandedRadius` → `kMedium` = 16) and rows are 40 pt (`kRowHeight = 40`).
- Icons sit in a 28 pt slot with text indented 52 pt (`omnibox_match_cell_view.cc`).
- Hovered and selected rows are a neutral overlay (`kColorSysStateHoverOnSubtle`) with a pill-shaped selection (radius = row/2).
- URLs use `kColorOmniboxResultsUrl` (`#0B57D0` light / `#A8C7FA` dark).
- The popup fades in over 82 ms.

**Check.** View `previews/suggest-dark.png`.

**Proposal.**
- Start the panel at the pill's top edge, filled like the pill, with radius 16 and the pill drawn inside it while suggestions show.
- Use 40 pt rows with 28 pt icon slots and text at x = 52.
- Draw the URL in a second run in `#A8C7FA` / `#0B57D0`, separated by " – ".
- Make the selection neutral at 10% white with a 20 pt radius.
- Don't bold the typed run on the first row.

**Owner.** A.

### V9 · M · Unfocused URL shows scheme and www.; narrow widths leave little room

**Observed.**
- `styleAddress` shows the full string, dims everything except the host, and keeps `https://` ([Shell.m:1646–1663](../crates/shell/native/Shell.m)).
- At 440 pt the text field is about 108 pt wide (pill 120…312 minus the chip and star), so `page-440-dark.png` reads "https://example" with no path.
- The address font is 15 pt ([Shell.m:921](../crates/shell/native/Shell.m)).

**Chrome.**
- The default (Always show full URLs off) hides `https://` and `www.` until focus.
- The omnibox font is 14 pt non-touch, bounded by the available height (`chrome_typography.cc`: `desired_font_size = is_touch_ui ? 15 : 14`).
- The page-info chip padding is VH(4,4) (`layout_constants.cc`).

**Check.** View `previews/page-440-dark.png`.

**Proposal.**
- When unfocused and the scheme is `https`, display the host without `www.` plus the path, with the path dimmed. Restore the full URL in `controlTextDidBeginEditing:` (draft handling already lives there).
- Use 14 pt.
- Keep `http://` hidden too, but pair it with the "Not secure" chip from V11.

**Owner.** A.

### V10 · M · Find bar: no match count, nested bezel

**Observed.**
- The status is blank or "No results" at 10 pt ([Shell.m:1722, 1743](../crates/shell/native/Shell.m)), because `findHandler` returns only `BOOL found`.
- The field is a bezeled DarkAqua `NSTextField` inside a `#2D2D2D` bar (`page-800-dark.png`).
- The bar is 342 × 34 with radius 8, which matches Chrome's 8, and is flush right at 8 pt.

**Chrome.**
- A count `IDS_FIND_IN_PAGE_COUNT` (ordinal/total, e.g. "3/12"), previous/next arrows and close.
- The field is borderless with `SetDefaultWidthInChars(30)`.
- The bar aligns its right edge with the location bar and slides in (`find_bar_host.cc`). Its radius is `kFindBarViewRadius` → 8.

**Check.** Press ⌘F on any page and type a word with several matches.

**Proposal.**
- **C/B:** Extend the find callback to `(NSInteger ordinal, NSInteger total)`. WebKit's `findString:withConfiguration:` gives only `matchFound`, so counting needs a JS pass or the PDFKit match array; the PDF path already counts up to 2,000.
- **A:** Show "3/12" in 12 pt secondary text, make the field borderless (`bezeled=NO, drawsBackground=NO`), and align the bar's right edge to `NSMaxX(addressPill)`.

**Owner.** A, plus C/B for the count.

### V11 · M · Security chip is the same icon for every scheme

**Observed.**
- Any non-blank URL gets `slider.horizontal.3` ([Shell.m:1189–1192](../crates/shell/native/Shell.m)), including `http:` and `file:`.
- The new-tab state is a bold white text "G" in a `#353535` circle.

**Chrome.**
- `location_icon_view.cc` uses `kPageInfoCustomIcon` (tune) for secure pages, and a security chip with text for insecure or dangerous pages (`kLocationBarPageInfoIconDangerousLeadingPadding`). The "Not secure" label comes from Chrome's UI strings and was not quoted here.
- Local files use a file icon.

**Check.** Type `http://127.0.0.1:9/` or open a PDF and compare the chip with an `https` page.

**Proposal.** Branch on the scheme:
- `https`: tune icon
- `http`: `exclamationmark.triangle` plus a 12 pt "Not secure" label, widening the chip to a 24 pt-high pill with radius 12
- `file`: `doc`

Keep the site-info action for all of them.

**Owner.** A.

### V12 · M · New-tab page in dark mode: white search box and a large gap

**Observed.**
- The search pill is `#FAFAFA` with dark text in the otherwise dark page ([Shell.m:361](../crates/shell/native/Shell.m)).
- The shortcut grid starts at `logoTop-300` ([Shell.m:588](../crates/shell/native/Shell.m)) while the pill ends at `logoTop-176`. That leaves a 124 pt gap (`ntp-1440-dark.png`).

**Chrome.**
- The new-tab background is `kColorSysBase` (`material_new_tab_page_color_mixer.cc`), so it is dark in dark mode.
- The search box token was not read. Chrome's dark new-tab search box is dark grey (*unverified* in source; see "Needs a human eye").
- Shortcuts follow the search box closely. The exact spacing was not read.

**Check.** View `previews/ntp-1440-dark.png`.

**Proposal.**
- In dark mode, fill the pill with `#282828` / Neutral15 and use `#E3E3E3` text and a `#C7C7C7` placeholder.
- Pull the grid up to about `NSMinY(searchRect)-40`, keeping the hide threshold at `top<379` consistent.

**Owner.** A.

### V13 · M · Full screen keeps the window-button inset and draws imitation traffic lights

**Observed.**
- The strip viewport always starts at x = 126 and Tab Search at x = 90 ([Shell.m:1007–1008](../crates/shell/native/Shell.m)).
- In full screen the shell shows three drawn 12 pt circles (red, dark grey, green) at x = 9, 29 and 49 ([Shell.m:895–907, 1010](../crates/shell/native/Shell.m)). They have no hover glyphs, and the middle one is disabled.

**Chrome.** In macOS full screen the system traffic lights appear only with the revealed title bar, and Chrome's strip reclaims the leading space. This is from observed Chrome behavior, *unverified* in source here.

**Check.** Enter full screen (Globe-F) on a real display.

**Proposal.**
- In full screen, remove the drawn buttons and shift Tab Search to x = 8 and the viewport to x = 44, keeping the custom close action only if user testing needs it.
- This needs a person to check, because the harness cannot enter full screen.

**Owner.** A.

### V14 · M · Tab Search field: icon overlaps placeholder when focused, text sits high

**Observed.**
- With the field editor active (window key, as after ⇧⌘A), the caret and placeholder start at x ≈ 24 pt and the magnifier is drawn over "Se" (`tabsearch-light.png`).
- The repository fixture renders without focus and looks correct (`fixture-tab-search-popover.png`).
- In both, the text centre sits about 5 pt above the pill centre (pill 41–75 pt from the top, text centre about 53).
- Cause: `CenteredSearchCell` (`TabSearch.h:9–24`) recentres vertically only. With `bezeled=NO` (`TabSearch.h:139`), the field editor frame no longer reserves the search button.

**Chrome.** Tab Search items use 40 pt rounded-square favicon containers with radius 8 (`tab_search_item.css`). Bubble width was not resolved.

**Check.** Run `render.m` with the KeyWindow subclass and view `previews/tabsearch-light.png`, then confirm on a real display.

**Proposal.**
- Inset `searchTextRectForBounds:` from `NSMaxX(searchButtonRect)+4`.
- Centre using the font's `capHeight` or `lineHeight` rather than `ascender-descender`, or drop the custom cell and use the standard rounded bezel.
- Optionally put the 20 pt row icons in a 40 pt, radius 8 container.

**Owner.** A.

### V15 · L · Active tab title switches to medium weight

**Observed.** Active is `NSFontWeightMedium`, inactive Regular ([Shell.m:216](../crates/shell/native/Shell.m)), so selecting a tab re-truncates its title.

**Chrome.** `tab_title.cc` and `tab.cc` set no weight. Active and inactive differ only by color (`kColorTabForegroundActiveFrameActive` versus `…Inactive…`).

**Proposal.** Use Regular for both, and differentiate with V7's text colors.

**Owner.** A.

### V16 · L · Bookmarks bar details

**Observed.**
- The two dividers are 2 × 16 in `#0F0F0F`, darker than the toolbar, with square ends ([Shell.m:1000–1001](../crates/shell/native/Shell.m)).
- Buttons are 24 pt tall ([Shell.m:1383](../crates/shell/native/Shell.m)).
- Link titles are white, but folder titles are `#D7DAE0` ([Shell.m:1381](../crates/shell/native/Shell.m)).
- URL bookmarks have no icon.

**Chrome.**
- Dividers are 2 × 16 with radius 1 (`TOOLBAR_DIVIDER_*`) in `kColorSysDivider` (Neutral40, lighter than the toolbar in dark).
- Buttons are 28 pt (`BOOKMARK_BAR_BUTTON_HEIGHT`) with 6 pt image-label padding.
- All text is `kColorBookmarkBarForeground` (`#474747` / Neutral80).
- Each URL bookmark shows its favicon.

**Proposal.**
- Draw the dividers with radius 1 in `#5E5E5E` (dark) and make the buttons 28 pt.
- Use one text color for links and folders.
- Use V4's favicon cache or a 16 pt globe for links.

**Owner.** A.

### V17 · L · Tab-group chip geometry

**Observed.**
- The chip is 20 pt tall (34 − 2×7) with radius 8 and 8 pt text inset ([Shell.m:714–722](../crates/shell/native/Shell.m)).
- Its width is text + 20, minimum 30, maximum 110 ([Shell.m:783](../crates/shell/native/Shell.m)).
- Text is always black.

**Chrome.**
- `tab_group_style.cc`: height 20, radius 6, horizontal insets 6. An empty title gives a 20 × 20 square.
- Text color is `GetColorWithMaxContrast(color)`, so black or white.

**Proposal.**
- Use radius 6 and width text + 12 (minimum 20).
- Pick the text color by contrast, which matters once V1 adds the darker light-mode palette.

**Owner.** A.

### V18 · L · Hover card geometry and timing

**Observed.**
- The card is 260 × 70 with radius 10 ([Shell.m:1055, 1059](../crates/shell/native/Shell.m)).
- The title is one line at 13 pt medium; the site line is 12 pt `#B9B9B9`.
- Delays are 650 ms first, then 100 ms within 0.6 s ([Shell.m:1048](../crates/shell/native/Shell.m)) (`hovercard-dark.png`).

**Chrome.**
- Width 256 (the standard tab width), radius 8 (`Emphasis::kHigh`).
- Title up to 2 lines (`kHoverCardTitleMaxLines = 2`), domain one line, 12 pt margins, 4 pt title-domain gap.
- Trigger delay 300–800 ms, scaled with tab width. Immediate within 300 ms of the last exit or with keyboard focus.
- Slide 200 ms.

**Proposal.**
- Use width 256, radius 8 and a 2-line title (height 70 → 88 when it wraps).
- Use a 300 ms window for the "warm" path.
- Leave the base delay, since physical timing is untested.

**Owner.** A.

### V19 · L · Popovers draw an arrow

**Observed.** Tab Search, Downloads, the bookmark editor and site information use `NSPopover`, which draws an anchor arrow.

**Chrome.** Chrome bubbles anchor by position (`BubbleBorder::TOP_LEFT` / `TOP_RIGHT` in `tab_search_bubble_host.cc`). Whether the arrow is painted on macOS is *unverified* here; see "Needs a human eye".

**Proposal.** If confirmed, host these views in a borderless child `NSPanel` like the hover card (radius 8–12, shadow), anchored to the button's bottom edge.

**Owner.** A.

### V20 · L · Error page details

**Observed.**
- The icon is the SF `exclamationmark.triangle` at 52 pt light.
- The title is 24 pt regular, and the Reload pill is `#0A57D1`, 88 × 32, radius 16 (`ErrorPage.h:62–91`).
- There is no Details button.

**Chrome.** The net error page uses its own icon and offers Details next to Reload. The blue matches GM3 primary `#0B57D0`.

**Proposal.** After V2, consider a Details disclosure that shows the error code. Low priority.

**Owner.** B (`app/native`).

### V21 · L · Site information accents

**Observed.**
- The card fill is `#F7FCFC`.
- The outline buttons are teal (`#54CCE6` / `#33A6B0` borders, `#006670` text) (`SiteInfo.h:7, 126, 288`).
- The panel is a fixed 320 × 444.

**Chrome.** Page info uses `kColorSysBase` and standard GM3 tonal or text buttons in the primary blue.

**Proposal.** Replace the teal with system accent or GM3 primary (`#0B57D0` / `#A8C7FA`), use the base fill, and drop the tint.

**Owner.** B.

### V22 · L · Downloads panel and button styling

**Observed.**
- The panel is 340 wide with 58 pt rows and push-button footers ("Open Downloads Folder", "Clear List").
- Progress is a thin bar.
- The toolbar shows `arrow.down.circle.fill` tinted blue while active ([Shell.m:1464](../crates/shell/native/Shell.m)).

**Chrome.** Download rows use VH(8,20) insets (`DOWNLOAD_ROW`) and a 20 pt icon (`DOWNLOAD_ICON_SIZE`). The toolbar icon shows a progress ring (from Chrome Help, *unverified* in source).

**Proposal.**
- Draw a 2 pt progress ring around the existing ↓ icon, using the aggregate fraction.
- Use text-style footer buttons.

**Owner.** A.

### V23 · L · Tab open and close animation and edge slivers

**Observed.**
- New tabs fade in over 0.15 s and closed tabs fade out over 0.12 s ([Shell.m:1216, 1246](../crates/shell/native/Shell.m)). Reduce Motion is respected.
- At 440 pt, the scrolled strip can leave a few-point sliver of a tab at the left edge (`page-440-dark.png`, `ntp-440-light.png`).

**Chrome.** Tabs animate their width open and closed. Slivers were not compared.

**Proposal.**
- Animate width from 0 for inserts, shrinking for closes, over 0.15–0.2 s.
- When scrolling to the selection, snap the viewport origin to a tab boundary.

**Owner.** A.

### V24 · L · Smaller toolbar values

**Observed.**
- Disabled icons are white at 55% ([Shell.m:1335](../crates/shell/native/Shell.m)).
- The focus ring is cyan `#71DAEB`, 2 pt ([Shell.m:997](../crates/shell/native/Shell.m)).
- The pill is 36 pt with radius 17 ([Shell.m:993](../crates/shell/native/Shell.m)).

**Chrome.**
- Disabled is Neutral90 at alpha `0x60` (about 38%).
- The focus ring is `kColorSysStateFocusRing`, Primary80 `#A8C7FA` (dark) or `#0B57D0` (light).
- `LOCATION_BAR_HEIGHT` is 34, fully rounded.

**Proposal.** Use 38% alpha, `#A8C7FA`, and a 34 pt pill with radius 17. Recentre the chip and star at the new height.

**Owner.** A.

## Values that match Chrome

These need no action:
- toolbar height of about 46 pt (34 + VH(6,6))
- bookmarks bar height of 34 pt
- strip top padding of 6 pt
- tab top corner radius of 10 and maximum tab width of 232
- page-info chip of 24 pt (`LOCATION_BAR_CHILD_CORNER_RADIUS` 12)
- Find bar radius 8
- error-page blue
- the 20 pt group-chip height

## Needs a human eye on a real display

- V7, V12: compare the dark strip, toolbar, omnibox and new-tab search box side by side with stable Chrome in dark and light, and settle the grayscale versus baseline (blue-tinted) default.
- V13: full-screen layout and traffic lights.
- V14: Tab Search caret and placeholder overlap with a physical ⇧⌘A.
- V6, V18: hover feel and hover-card timing with a real pointer.
- V19: whether Chrome's Mac bubbles show an arrow.
- Retina versus 1× sharpness of the drawn globe, separators and 1 pt lines.

## Sanitized previews (outside Git)

All previews use synthetic data. They are in the shared notes folder: `~/Library/Application Support/Claude/side-session-notes/local_47843700-0851-4b22-9fd4-afc252c8dab3/refine-visual/previews/`

| Surface | Files |
| --- | --- |
| New-tab page | `ntp-{440,800,1440}-{light,dark}.png` |
| Web page with hovered tab, Find bar and active download | `page-{440,800,1440}-{light,dark}.png` |
| Error page | `error-{440,800,1440}-{light,dark}.png` |
| Hover card, Tab Search, suggestions, Downloads list, site information (800 pt) | `hovercard-*.png`, `tabsearch-*.png`, `suggest-*.png`, `downloads-*.png`, `siteinfo-*.png` |
| Repository fixture output | `fixture-tab-search-popover.png` |

The harness is `refine-visual/render.m` in the same folder.
