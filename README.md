# Rust browser workspace

Check [current progress and next steps](progress.md) before starting work. See the [project plan](PLAN.md) and [sample session](examples/session.md) for context.

## Run the macOS prototype

On Apple silicon, [download ChromeRewrite v0.1.4](https://github.com/Me3e3ep/ChromeRewrite/releases/download/v0.1.4/ChromeRewrite-macOS-arm64.zip). Unzip it and move ChromeRewrite.app to Applications or the project folder. For a Desktop shortcut, select the app in Finder, press ⌘L to create an alias, then drag the alias to your Desktop.

This preview is a snapshot of `8203bad` and does not update with Git pulls. It is ad-hoc signed and lacks Apple notarization, so macOS may block it.

### Build from source

For macOS app bundles, copy [app/Info.plist](app/Info.plist) to `ChromeRewrite.app/Contents/Info.plist` and set the build version and `GitRevision` before signing. The template allows HTTP in WebKit pages through `NSAllowsArbitraryLoadsInWebContent`. App Transport Security still applies to native URLSession requests.

Use stable Rust and Apple's Command Line Tools. Run `source "$HOME/.cargo/env"` if needed, then run `cargo run --locked -p browser`. Other platforms retain the headless example.

Press ⌘L to enter an HTTP or HTTPS address. Bare domains use HTTPS and search terms go to Google. Press ⌘O to open a local PDF in a new tab. Try ⌘T, ⌘W, ⇧⌘T and ⌘N. Typing a web address loads it in the current WebKit view, so back and forward history is kept. A server redirect adds one entry. If a page cannot load or its web process stops, the view stays and shows an error page with Reload. Reload retries the failed address. Back returns to the previous page. Right-click Back or Forward, or hold it down, to pick from up to 12 earlier or later pages. Moving between a webpage, a PDF and the new tab page still starts a new history. Swiping with two fingers goes Back and Forward, as in Safari and Chrome. With natural scrolling on (the macOS default), move your fingers right for Back and left for Forward. The page slides with your fingers, and a swipe starts only once the page can't scroll further sideways. The browser follows System Settings → Trackpad → More Gestures → Swipe between pages, and the Magic Mouse setting. On an error page, an arrow appears at the edge instead of the slide. PDFs and the new tab page have no Back history, so swiping there does nothing. For the slide, WebKit keeps a snapshot of each page you leave, about 15.6 MB each in a 1280 × 800 Retina window. Snapshots are purgeable, so macOS can discard them under memory pressure. WebKit caps them at about 400 MiB for the whole app. Unloading or closing a tab frees its snapshots. Activity Monitor and the footprint measurements in the benchmarks count only about 0.37 MB per snapshot.

**Keyboard and menus.** The menu bar follows Chrome's order (Chromium `main_menu_builder.mm` and Chrome Help, checked 2026-12-22):
- **ChromeRewrite:** About, Hide ⌘H, Hide Others ⌥⌘H, Show All, Warn Before Quitting and Quit ⌘Q. There is no Settings window yet.
- **File:** Open File… ⌘O, Close Window ⇧⌘W, Save Page As… ⌘S, Print… ⌘P, Import Bookmarks… and the five ChatGPT Drafts items in their own submenu. ⌘W also closes the History, Bookmarks and Downloads windows.
- **Edit:** Undo ⌘Z and Redo ⇧⌘Z work in the address field, other native fields and web text boxes. Paste and Match Style ⌥⇧⌘V. Find ▸ adds Find Next ⌘G, Find Previous ⇧⌘G and Use Selection for Find ⌘E.
- **View:** Always Show Bookmarks Bar ⇧⌘B, Stop ⌘. (or Esc while a page loads), Reload ⌘R, Reload Ignoring Cache ⇧⌘R, Actual Size ⌘0, Zoom In ⌘+ (or ⌘=), Zoom Out ⌘− and Developer ▸ View Source ⌥⌘U and Developer Tools ⌥⌘I.
- **History:** Back ⌘[ and Forward ⌘].
- **Tab:** next and previous tab with ⌥⌘→ and ⌥⌘←, ⌘1–⌘8 for the first eight tabs, and ⌘9 for the last tab.
- **Window:** Downloads ⇧⌘J and Tab Diagnostics, then the windows macOS lists. macOS's own window tabs are off.
- **Help:** the standard search over every command.

The ⋮ menu has New Tab, New Window, History, Downloads, Bookmarks, Clear Browsing Data…, a Zoom row (− level + and full screen), Print…, Find and Edit, Save and Share, and More Tools (Search Tabs…, Tab Diagnostics, Developer Tools and View Source). The bookmarks bar choice and the last browser window's size and position are kept in the app's macOS preferences. New windows open down and to the right of the front window, at its size.

**Page full screen.** On macOS 13 and later, a page can fill the screen, as on YouTube and Netflix. WebKit shows it in a window of its own, and the browser window keeps its size, tab and toolbar underneath, whether or not it was already full screen. Escape, ⌃⌘F, Globe-F and the page's own button leave full screen. Closing, switching or moving the tab, opening a window, typing an address, printing, choosing files to upload, a camera or microphone request, a page crash and quitting leave it first. Tab and window shortcuts, such as ⌘W, ⌘T, ⌘1–⌘9 and ⌃Tab, leave full screen and then act. Leaving that way also closes a picture-in-picture video of the same page. A full screen page never unloads. The browser shows no "press Esc" hint.

**Page commands.** Zoom uses Chrome's levels from 25 % to 500 %. A web page's level applies to every tab on its host and is remembered for that host in `site-zoom.plist` (at most 200 hosts, mode 0600) in `~/Library/Application Support/ChromeRewrite`. The file holds host names in plain text and no times, so clearing browsing history for any time range resets every site's level, and Delete Site in History resets that site and its subdomains. Open tabs keep their level until they reload. A tab that unloaded returns at its site's current level, or 100 % if the site has none. A PDF zooms on its own and never changes a site's level. At Actual Size a local PDF fits its width again and a PDF opened from the web shows at 100 %. Pinching on a trackpad magnifies a web page around the pointer, from 100 % to 300 % as in Chrome on macOS, and a two-finger double tap zooms to the block under the pointer and back. Both follow the gesture switches in System Settings > Trackpad > Scroll & Zoom. The pinch belongs to the tab and is separate from the site's level, so the menu still shows the level. Actual Size (⌘0) resets both. A new page starts unpinched, and Back returns to the old pinch. A background tab left pinched stays loaded. On a pinched page a sideways swipe scrolls first and goes Back or Forward only when it starts at the page's edge. Print… and Save Page As… work for web pages (a web archive) and PDFs (the PDF's own bytes). A right-click on a page adds Save As…, Print… and View Page Source. View Source opens a read-only window with wrapped lines. It shows the bytes the server sent, read from the HTTP cache without a new request and decoded as the page was. After a POST, after the page changed its address with pushState, or when the page is not cached, it shows the page as it is now, marked as such. Sources are cut at 2 MB. Developer Tools lets Safari's Web Inspector attach to the tab; choose it again to stop, and it turns off when the tab moves to another host.

Clicking a tab, switching tabs or pressing Return in the address field gives the page keyboard focus, so Space, Page Down, the arrow keys, Home and End scroll it. A page keeps its focused text box when you switch away and back. Blank tabs, and tabs you left while typing an address, return to the address field.

**Quitting.** ChromeRewrite → Warn Before Quitting (⌘Q) is on by default. Hold ⌘Q for about a second, or press it again while the reminder shows. Choosing Quit from the menu or the Dock quits at once. On quit, the browser saves its windows, tabs and groups to a separate encrypted `last-session.enc`. At the next launch it offers to restore them once, and each tab loads when you select it. Unsupported addresses are skipped. If the previous session is unreadable, you can keep it for a later launch or explicitly delete it. A crash is not covered yet.

**Tab strip.** Tabs narrow together as you open more, down to Chrome's smallest widths. The selected tab always keeps its close button. When tabs no longer fit, scroll the strip or click the arrow at the side that hides some. After you close a tab with the mouse, the others keep their widths until the pointer leaves the strip, so the next close button is under the pointer. A middle click closes a tab. Right-click a tab for its menu: new tab to the right, groups, Reload (selected tab only for now), Duplicate, Pin, Close, Close Other Tabs and Close Tabs to the Right. Duplicate opens the address again without its Back history. Pinned tabs are icons at the left that stay in place while the rest scrolls, and Close Other Tabs keeps them. Right-click a group's name to rename it, change its color, add a tab, ungroup it or close it.

The AppKit shell sends commands to the Rust tab coordinator. Switching tabs keeps existing views alive. Closing a tab releases its view. Reopening loads the URL again.

### Live services on macOS

- **Site icons.** Tabs, bookmarks, history and address suggestions show the icon of each site you have visited, or a globe. After a page loads, the app requests that page's icon. The request carries no cookies, follows the content filter, and never goes from a public site to a device on your network. An HTTPS page only gets HTTPS icons. Dark artwork on a clear background gets a white tile in Dark appearance, and white artwork a dark tile in Light, so both stay visible. Bookmarked or imported pages get no request until you visit them. The most recent icons are kept in `site-icons.plist` in the app's private folder, readable only by your account, together with the names of their sites. Clearing any time range of history, cookies or cached files removes all icons. Deleting a site from history, or its data from the site information panel, removes that site's icons. An icon returns when you next load a page of the site.
- **PDF titles.** A web PDF without a title shows its file name in the tab.
- **History and bookmarks.** The History menu lists the last 25 completed visits. Press ⌘D or the star to bookmark a page. A popover edits its name and folder or removes it, and warns when the page is already saved more than once. The star fills when the page is bookmarked. Pressing ⌘D again never adds a duplicate. Bookmarks → Bookmark Manager (⌥⌘B) searches, edits, creates folders, reorders and moves by drag, and deletes with Undo. File → Import Bookmarks… previews a Chrome `Bookmarks` file or an HTML export from Chrome, Safari, Firefox or Edge. The preview shows counts, skipped entries, pages that are already saved (skipped by default) and the destination before anything is written. Re-importing skips items you deleted unless you choose to restore them. History → Show All History (⌘Y) searches visits and deletes selected visits or a whole site. Deleted visits also leave the Back and Forward menus, although the Back button itself still works in tabs that are open. History → Clear Browsing Data… (⇧⌘⌫) deletes history for the last hour, day, week, four weeks or all time and forgets address suggestions in open windows. Cookies and site data and cached files can also be cleared there; both are off by default, and clearing cookies signs you out of most sites. Bookmarks, ChatGPT drafts and saved sessions are kept. The app stores titles, local PDF paths and addresses in a local, unencrypted SQLite library under `~/Library/Application Support/ChromeRewrite`. History omits fragments and query parameters except YouTube watch IDs. Some links may open differently. Bookmarks retain full URLs. Download history is not covered yet.
- **Session recovery.** File → Save Tab Session replaces one encrypted snapshot of tab addresses, titles, groups and selection. Restore Saved Tabs opens additional windows and loads each selected tab first. Other pages load when selected. The first recovery operation may request Keychain access for a dedicated encryption key. Session snapshots can include full URLs. They do not capture unsent text, PDF position or page contents. Automatic crash recovery and password autofill remain disconnected.
- **Local PDFs.** Switching away or closing keeps the last page, reading point and zoom for each local file URL in memory and writes them to encrypted `live.enc` in one batch about 2.5 seconds later. Saving a session, quitting and every unload write them first. A failed write is reported once and retried in the background, waiting longer after each failure, up to five minutes. A crash can lose position changes from the last few seconds, or since a failed write. `live.enc` keeps the 500 most recently saved files. Once per launch a background check drops entries for deleted files. Files on removable or network volumes, and files whose folder is missing, keep their entries. Reopening checks the file’s device, inode, size and modification time. Multiple tabs for one file share a single saved position. Switching away from a PDF releases its rendering surfaces while keeping the document open, including PDFs with forms, annotations or a selection. Unsaved form values and the selection stay in memory and return with the page, point and zoom. Switching away ends form-field editing first. Typed text stays in the field, but the caret does not return. A search in progress or a form field that will not end editing keeps the surfaces. PDF edits, annotations and selections are outside this backup, so only read-only PDFs without a selection ever unload.
- **ChatGPT drafts.** In an existing `https://chatgpt.com/c/<id>` conversation, use File → Save ChatGPT Draft and enter a local account label. Use Review ChatGPT Draft with the same label to copy the saved prompt from a native panel. The browser never pastes or submits it. The label organizes drafts and cannot verify who is signed in. Only plain text from a supported prompt editor up to 256 KiB is saved in encrypted `live.enc`. Saving replaces the previous backup for that label and conversation. Use Delete ChatGPT Draft after sending.
- **Automatic draft backup.** Choose File → Start Automatic ChatGPT Backup and supply the label for this conversation. While enabled, the browser checks the editor every two seconds and saves changed, nonempty text. Closing immediately can miss the last edit. Navigation, unsupported editors and save errors stop backup. Stop Automatic ChatGPT Backup leaves saved text available for review. Deleting a backup stops matching automatic saves. Sending or clearing a prompt does not delete its backup. The account label is manually supplied, so stop backup before switching accounts.
- **Filtering.** The app compiles WebKit rules before creating web views. The starter list covers subresources from doubleclick.net, google-analytics.com and googlesyndication.com and their subdomains. It is not a comprehensive blocklist.
- **Memory.** Every five seconds the browser checks for ready background tabs idle for more than five minutes. For local PDFs the browser verifies the saved reading position, current file identity and readability, and excludes encrypted documents, searches in progress, forms and non-link annotations. If another tab has saved a different position for the same URL, the older tab stays loaded. Under macOS memory pressure the five-minute wait shortens to one minute (warning) or ten seconds (critical). One eligible tab is released per pressure event, then one every five seconds while pressure lasts. The same checks apply, and busy and selected tabs are never released. Selecting an unloaded tab recreates its PDF view at the saved position. Moving or deleting the file after unloading can prevent restoration.
- **Webpage unloading.** On macOS 12 and later, a background tab can also unload after more than five minutes if its first HTTPS GET produced a fully loaded, passive HTML or plain-text page. A return to the tab resets the timer. The browser checks the live media state, visibility, load identity and URL before release and reads back an encrypted navigation checkpoint from `live.enc`. A tab that has shown a page or frame from more than one origin stays loaded, because unloading would drop what those sites kept in the tab's session storage. So does a page reached through a form submission, also after a redirect, until the tab opens an ordinary page. The checkpoint includes the tab's back and forward list as WebKit session history, about 1 KB for five short entries. On return the browser restores that list, reloads the address and attempts to restore the reading point and zoom on the same passive page. An internet connection and unchanged page content may be needed.
- **Protected pages.** This first version skips ChatGPT, YouTube and Google, URLs containing queries or fragments, pages with scripts, forms, frames, media or selections, and pages that receive input. A tab with back or forward history stays loaded unless WebKit returns its complete session history and every entry is an HTTP or HTTPS address without credentials. WebKit session history can include form state from earlier entries. It is stored only in the encrypted checkpoint. An unanswered or failed probe leaves the page loaded. A checkpoint is for the current session. An interrupted session may leave an encrypted checkpoint on disk. Apart from that session history, the browser never saves webpage content through this feature.
- **YouTube.** On the desktop YouTube site the browser asks WebKit to defer thumbnail loading and decode images asynchronously. On engines that support it, offscreen recommendations and comments can skip layout and paint. The script leaves the video source, playback, sound, explicit image loading preferences and player controls alone.
- **Uploads and downloads.** File inputs open a native panel, and only files the user picks are shared. Links with a `download` attribute (including page-made `blob:` and `data:` content), attachments, types WebKit cannot display and Option-clicked links download to `~/Downloads`. Names are sanitized and never overwrite an existing file, for example `notes (1).txt`. Finished files get the macOS quarantine flag with the site's address only. The toolbar ↓ button opens a session list with progress, Cancel, Open and Show in Finder. Clear List never deletes files. Cancelling removes the partial file. Downloads continue after their tab closes. Retry, pause, a persistent download history and a warning when quitting during a download are not implemented. Camera and microphone requests show an Allow / Don't Allow sheet. The answer lasts until the tab closes.
- **Activity.** Window → Tab Diagnostics (or ⋮ → More Tools) reports loaded and unloaded tabs, idle candidates and tabs reporting activity. WebKit signals include page loads, media playback and camera or microphone capture on macOS 12+. A tab is also busy while a download it started is unfinished, or after the user picked files to upload until the tab leaves that site. Files dropped or pasted into a page are not detected. ChatGPT response detection looks for a stop button and is approximate. Screen sharing and other streaming activity still need verification. Periodic media and response checks run on attached web views. Opening diagnostics also samples background tabs and waits up to one second for replies. Opted-in draft backup continues in background tabs. Tab counts do not measure RAM savings.

Run `cargo run --locked -p browser -- --smoke-test` from a logged-in macOS desktop session. The offscreen check uses local HTML, a temporary PDF, an isolated profile and a test key. It exercises rule compilation, navigation, history, bookmarks, diagnostics, window restoration, automatic prompt backup, password-field rejection, a simulated ChatGPT response, PDF unloading with an accelerated clock and under simulated memory pressure, batched position writes including the write on quit, position recovery, parking a form PDF with an unsaved value and selection, file replacement, protected web editors, transient media, tab-switch races, passive webpage restoration, and uploads and downloads against a loopback HTTP fixture saved to a temporary folder, without accessing personal credentials. Live websites, Keychain prompts and real-world filtering require separate checks.

The smoke test ends with address navigation against a loopback HTTP server it starts itself: typed history, a redirect, a refused connection, Reload, a stopped web process and history after unloading. Set `BROWSER_PREVIEW_DIR` to save the error page previews.

## Starting a parallel session

Use one Codex worktree per session from the latest reviewed local commit. Pick one row and give the session its brief. Each crate can compile against `contracts` without a live browser. Use local test doubles for other services.

| Brief | Package | Input or output |
| --- | --- | --- |
| [A](modules/A-shell.md) | shell | Send Command and render WindowSnapshot |
| [B](modules/B-tabs.md) | tabs | Apply commands and engine events, emit Effect |
| [C](modules/C-engine.md) | engine | Handle page operations and report EngineEvent |
| [D](modules/D-identity.md) | identity | Implement Autofill for engine-provided origins |
| [E](modules/E-library.md) | library | Implement History for committed visits and search |
| [F](modules/F-recovery.md) | recovery | Implement CheckpointStore and return SaveResult |
| [G](modules/G-memory.md) | memory | Implement IdlePolicy and propose PageKey candidates |
| [H](modules/H-blocking.md) | blocking | Implement RequestFilter for request decisions |
| [I](modules/I-benchmarks.md) | benchmarks | Implement MetricsSink and compare with Chrome |

The package name matches its folder under `crates/`. B coordinates [messages](crates/contracts/src/lib.rs), [service interfaces](crates/contracts/src/services.rs), the workspace manifest and `app/`. Keep native handles out of shared messages. Agree on interface changes with affected owners before integration.

## Run checks

Use stable Rust with rustfmt and Clippy. On this Mac, run `source "$HOME/.cargo/env"` if Cargo is missing from PATH.

```sh
cargo test -p tabs
cargo fmt --all -- --check
cargo test --workspace --locked
cargo clippy --workspace --all-targets --locked -- -D warnings
```

For a module check, substitute the package name in the first command. If you introduce dependencies, update Cargo.lock in your worktree before using locked checks. Stage only your changes. Return commit IDs, test results, unresolved dependencies and any proposed contract changes to the coordinating chat.

## How to connect a test double

The application routes commands to B. Route window effects to A and visits to E. C receives open, close and release requests. For a save request, capture the current page through C and persist it through F. Return the result to B. A failed checkpoint must never authorize release.

G observes visibility and activity. Before passing an idle candidate to B, verify both the tab and load IDs. C must recheck the matching page and revision before releasing. Keep the original checkpoint key for restore even though reopening allocates a new load ID.

The shared interfaces are a first version. Engine-specific checkpoint encoding, Keychain interaction, filtering backends and macOS process accounting belong in their respective modules. Never include URLs, credentials or draft contents in measurements.

## Check keyboard shortcuts in WebKit

`cargo test --workspace` also builds `app/native/KeyboardTest.m`. It uses the real menu bar with synthetic keys against local HTML: Undo and Redo in a web textarea, shortcuts while a page has focus, the focused element after a tab switch and Space scrolling. `crates/shell/tests/native/keyboard.m` checks the same menu with native fields, focus rules and the ⌘Q guard. Holding a physical ⌘Q and the real Delete key still need a manual check.

## Check Find and typed addresses

Bare public domains with a known suffix try HTTPS first. A bare host without credentials can retry over HTTP after a connection refusal, reset, timeout or TLS handshake failure. Certificate errors block the retry. Non-loopback paths beyond the root, queries and fragments stay on HTTPS unless you type `http://` explicitly. Localhost, IP addresses, explicit ports and intranet hosts can use HTTP for a bare host. Loopback paths such as `localhost:3000/docs` also work over HTTP.

Type `?` to force a search. Ordinary words and phrases go to Google. The address bar treats `user:password@host` as a sensitive address and uses HTTPS when the scheme is omitted. Explicit HTTP is unencrypted. Avoid putting passwords in URLs.

While you are not editing it, the address bar leaves out `https://`, a trivial `www.` and a lone trailing slash, so `https://www.github.com/` reads `github.com`. Clicking it, ⌘L and copying use the whole address. Unlike Chrome, it never shortens an address with `http://`, a user name or password, a port, or a punycode or non-ASCII host.

As you type at the end of the text, the rest of a recently visited or bookmarked `https` host appears selected, then the rest of its path once you type past the host. The first suggestion always names what Return opens. Deleting, pasting, Undo, input-method composition and typing before the end never complete anything. `crates/shell/tests/native/address_display.m` checks this with synthetic hosts, along with the suggestion rows, new tab page and bookmarks bar in Light and Dark at 440, 640 and 1100 points. Real input methods and VoiceOver need a manual check.

HTTP pages show a grey "Not secure" chip, and certificate errors show a red one. The Find bar shows Chrome's "n/m" match count, matching letters as WebKit does, and each tab keeps its own Find bar. The text it counts is kept for at most 2 seconds and is dropped when Find closes.

The list of known top-level domains in `crates/shell/native/KnownTLDs.h` comes from the Public Suffix List, which is under the Mozilla Public License 2.0. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for its version and terms.

`cargo test --workspace` also builds `app/native/FindPageTest.m` (WebKit and PDFKit counts), `crates/shell/tests/native/find_bar.m` (count, icons, per-tab state and the security chip) and `crates/shell/tests/native/typed_input.m` (a table of typed inputs and search encodings). `--smoke-test` loads `localhost:PORT` and checks the HTTPS-to-HTTP fallback against a loopback server, including addresses WebKit rewrites, a redirect, Reload after both fail, the red chip and that typed credentials never reach an HTTP server.

## Check menus and page commands

`cargo test --workspace` runs `crates/shell/tests/native/main_menu.m`, which walks the menu bar and the ⋮ menu, the bookmarks bar preference, window titles and window placement with no key window. It also builds `app/native/PageCommandsTest.m`, which drives real WebKit and PDFKit views: zoom steps and the per-host store in a temporary 0700 folder, zoom for restored tabs, clearing zoom levels, printing to PDF, Save Page As data, the page right-click menu, Developer Tools and `present_window`. View Source reads pages from a loopback HTTP server through a throwaway WebKit data store, which the test removes. Its last part sends ⌘=, ⇧⌘=, ⌘− and ⌘0 from the page, a page text field and the address bar, runs the View menu's zoom items, and needs an unlocked desktop session.

`app/native/PinchTest.m` opens pages through `page_open` and hands synthetic pinch, smart zoom and scroll events straight to the view, so it needs no key window. It checks the pointer anchor, the 100–300 % range, Actual Size, navigation, swipes on a pinched page, Find, clicks, tab switches, unloading, error pages, and local and web PDFs. AppKit's swipe tracker is replaced by a stand-in. Real trackpad gestures and how they feel need a manual check.

## Check page full screen

`cargo test --workspace` builds `app/native/FullscreenTest.m`. It opens, switches, moves, closes, navigates and crashes tabs around a full screen page, with hidden windows and a stand-in for WebKit's own full screen window. The same checks run against real WebKit full screen, with a synthetic video, Escape, menu shortcuts and a browser window that is already full screen, in a separate test. It covers the screen for about 40 seconds, ends by itself and needs an unlocked desktop session:

```sh
cargo test -p browser --test fullscreen -- --ignored
```

Protected video, such as Netflix, needs a manual check.

## Check the tab strip

`cargo test --workspace` runs `crates/shell/tests/native/tab_strip.m`. It covers tab widths, the arrows at the ends, widths kept while closing, pinned tabs, middle click, the tab menu, the group bubble and drags at the pinned border, in Light and Dark at 440, 640 and 1100 points with 1, 18 and 100 tabs. Set `SHELL_PREVIEW_DIR` to an existing folder to write previews. Events are synthetic, so a real mouse, trackpad scrolling and VoiceOver need a manual check. `native_strip_bench` times updates at 10, 40 and 100 tabs; run its program with `--memory 100` for the memory a second window with 100 tabs adds.

## Check site icons, the Back and Forward menus and pinned tabs

`cargo test --workspace` builds `app/native/SiteIconsTest.m` and `app/native/HistoryListTest.m`. The first checks which icons may be fetched, redirects, private addresses, oversized and broken images, the size and entry limits, the stored file and clearing during a fetch. Public sites are imitated inside the test process, and real pages come from a loopback server. The second checks the Back/Forward list against WebKit's own list, and file names as PDF titles. `crates/tabs/tests/pinned.rs` checks pinned tabs against moves, groups, links, windows and saved sessions.

`app/native/ConnectedTest.m` drives these parts as the app connects them: icon requests without cookies or for embedded frames and links, the filter, PDF titles, the menus' `go` command, an error page and every way to clear, on pages from `app/tests/native/connected_server.py`. `crates/shell/tests/native/site_icons.m` checks where icons are drawn, which icons get a tile, an appearance switch in open windows, and right-click, hold, drag and ⌃-click on Back and Forward. Set `SHELL_PREVIEW_DIR` to write previews. The smoke test chooses a page from the real Back menu and deletes a site. Real websites, holding a physical mouse button and VoiceOver need a manual check.

## Check webpage unloading

`cargo test --workspace` builds `app/native/ReleaseTest.m`. It opens pages through `page_open` from a loopback HTTPS server (`app/tests/native/release_server.py`, with a certificate made for the run) and asks the idle check about each: tab storage of other origins in pages, frames and pop-ups, and results of form submissions with and without redirects.

## Check website sign-in

Every web view, including `window.open` children and restored tabs, sends WebKit's user agent followed by `Version/17.6 Safari/605.1.15 ChromeRewrite/0.1.4`. The first number is the Safari release that matches the WebKit macOS gives this app, which can be older than the installed Safari. The last is the version in `app/Info.plist`. When you change it there, change `BROWSER_VERSION` in `app/native/UserAgent.h` too; a test compares them.

`cargo test --workspace` builds `app/native/SignInTest.m`. It checks the user agent, redirects and cookies across two loopback sites, pop-ups that report to their opener, forms that post to a new window, `blob:` and `data:` frames, a passkey request, the message for a sign-in Google refuses, and a session kept across a restart in a data store of its own. That last part needs macOS 14. Set `SIGN_IN_PREVIEW_DIR` to save previews of the message. The tests use synthetic data and never contact Google, so a real sign-in needs a manual check. WebKit reports no passkey support to pages here. Browsers need an entitlement from Apple for passkeys on any site, and this app does not have it.

## Check tab movement in WebKit

From a logged-in Mac desktop, run the isolated keyboard fixture from the project root. It checks ⇧⌘← and ⇧⌘→ in the page and an embedded frame, text selection in editors, and rejection of script-generated keyboard events.

```sh
mkdir -p target
xcrun clang -fobjc-arc -fblocks -DSHELL_EMBEDDED -Icrates/shell/native -framework AppKit -framework WebKit crates/shell/native/Shell.m app/native/TabMoveTest.m -o target/tabmove
target/tabmove
```
