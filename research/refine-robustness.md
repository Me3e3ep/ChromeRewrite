# Robustness and bug audit

Audited `origin/main` at `88c2120` on 2026-12-22. This pass changed no code. Repro patches and scratch tests are in the shared notes folder under `refine-robustness/`. They apply cleanly to `88c2120` with `patch -p1`.

The audit covered every crate in `crates/*`, `app/src` and the native shell (`app/native`, `crates/shell/native`). It skips gaps already reported in `study-gaps`, `desktop-gaps`, `menu-keyboard` and `menu-layout`, such as the two-second draft window, missing automatic session saves, stale background activity flags and the quit warning for downloads, except where a new finding makes one of them worse.

**Legend.** *Confirmed* means reproduced, either with a patched smoke run or a scratch test, or proven by a deterministic code path plus a reproduced primitive. *Suspected* means found by reading the code but not reproduced.

## Top 10

| # | Severity | Status | Finding | Owner |
| --- | --- | --- | --- | --- |
| R1 | **Critical** | Confirmed | Any web page can crash the browser by setting `document.title` to a lone UTF-16 surrogate. Every open tab is lost. | app (`Browser.m`, `macos.rs`) |
| R2 | **High** | Confirmed | Draft backup reports success without saving when the prompt has a lone surrogate. Automatic backup then stops retrying. | app (`Browser.m`, `macos.rs`) |
| R3 | **Medium** | Confirmed | One unreadable `live.enc` or a missing Keychain key permanently disables PDF positions, draft backup and web unloading, and **blocks history deletion**. Nothing can repair it. | F `recovery`, app `services.rs` |
| R4 | **Medium** | Confirmed (intermittent, 1 in 11 runs) | Two downloads whose names differ only in case can pick the same file. Failure cleanup then deletes both. | app (`Transfers.h`) |
| R5 | **Medium** | Confirmed | Quitting or crashing mid-download leaves a truncated file under the final name, with no record of it. | app (`Transfers.h`) |
| R6 | Low | Suspected | A denied Keychain request is retried on every PDF tab switch and draft action, so the prompt keeps reappearing. | app `services.rs` |
| R7 | Low | Confirmed | Web checkpoints left by a quit or crash are never pruned. They share the 64 MiB cap that also protects drafts. | F `recovery`, app |
| R8 | Low | Suspected | Every page title change re-renders every window. A page that updates its title rapidly can flood the main thread. | app `macos.rs`, A `shell` |
| R9 | Low | Confirmed (code) | Download names keep bidi and other invisible format characters, so the extension can be spoofed. | app (`Transfers.h`) |
| R10 | Low | Confirmed (code) | Pasting text with a lone surrogate into the address bar turns the tab into a New Tab and destroys its back/forward history. | A `shell` (`Shell.m`), app |

Eight more Low and Info findings follow the top 10 (R11–R18).

**Counts.** Critical 1, High 1, Medium 3, Low 10, Info 3, for 18 findings. Confirmed 13: 6 reproduced (R1–R5, R7) and 7 by code proof or direct observation (R9–R12, R15, R17, R18). Suspected 5 (R6, R8, R13, R14, R16). One hypothesis was refuted; see [Checked and not a problem](#checked-and-not-a-problem).

---

## R1 · A lone surrogate in a page title crashes the browser (Critical, confirmed)

**Observed**

- `-[NSString UTF8String]` returns `NULL` when the string has an unpaired UTF-16 surrogate. A standalone Foundation check confirmed this.
- WebKit passes such a title through unchanged. A standalone `WKWebView` with `document.title = '\uD800 lone'` produced `web.title` of length 6 whose first unit is `0xD800`, and `UTF8String` returned `NULL`.
- The title KVO handler ([Browser.m:117](../app/native/Browser.m#L117)) calls `publish:`, which sends `title.UTF8String` to Rust ([Browser.m:129](../app/native/Browser.m#L129)). `report` then calls `CStr::from_ptr(title)` with no null check ([macos.rs:612](../app/src/macos.rs#L612)).
- **Repro:** apply `01-lone-surrogate-title-crash.patch`, which makes the offline smoke page set that title after 50 ms. Then run `cargo run --locked -p browser -- --smoke-test`. The process exits with code 139 (SIGSEGV). The crash report shows `EXC_BAD_ACCESS at 0x0`: `_platform_strlen` ← `CStr::from_ptr` ← `browser::macos::report` ← `-[BrowserPage publish:failed:visit:]_block_invoke`.
- **Impact:** a single script line on any site, ad frame or bookmarked page kills the whole app. There is no automatic session save or crash recovery (CG05), so every open tab, its unsaved text and the address-bar drafts are lost. Only a manually saved session comes back.
- Other native-to-Rust strings checked: page addresses (from `NSURL`) and history lists are percent-encoded ASCII and safe. The draft text and account label are not safe (see R2). `emit` and `command` lines are hex or numeric.

**Proposed fix (smallest first)**

1. Rust: treat a null pointer as empty in every `extern "C"` entry point. A helper such as `fn lossy(p: *const c_char) -> String { if p.is_null() { String::new() } else { CStr::from_ptr(p).to_string_lossy().into_owned() } }` covers `report`, `web_ready`, `draft`, `command` and `library_call`.
2. Native: add `static const char *CRUTF8(NSString *s)`, which replaces unpaired surrogates with U+FFFD before converting, for example through `CFStringGetBytes` with a lossByte or a manual scan. Use it in `publish:` and `transferDraft`.
3. Regression check: keep patch 01 as a permanent smoke step that asserts the tab title becomes `"\u{FFFD} lone surrogate"`.

## R2 · Draft backup claims success but saves nothing (High, confirmed)

**Observed**

- `transferDraft` passes `text.UTF8String` ([Browser.m:862](../app/native/Browser.m#L862)). The Rust `draft` handler treats a null `text` as a **review** request, not a save ([macos.rs:482](../app/src/macos.rs#L482)). Review returns `true` whenever the read succeeds.
- `readPrompt` takes `true` to mean saved ([Browser.m:895](../app/native/Browser.m#L895)). Automatic backup sets `lastBackup = value`, so later ticks with the same text skip saving. A manual save shows "Prompt text saved locally." ([Browser.m:1337](../app/native/Browser.m#L1337)).
- **Repro:** apply `02-draft-surrogate-false-success.patch`, which types `Updated \uD800 draft` into the smoke editor. The output was `REPRO backupTick reported saved=1; stored draft now: 'Offline draft'; lastBackup set=1`.
- **Impact:** the browser tells the user the prompt is protected while the backup still holds older text. It never retries until the text changes again. Lone surrogates are rare in typed text but can come from pasted content or an emoji split by an editor.
- An account label with a lone surrogate (only reachable by pasting) would make `account.UTF8String` null and crash in `CStr::from_ptr(account)` ([macos.rs:474](../app/src/macos.rs#L474)).

**Proposed fix**

- Split the overloaded entry point into `draft_save(account, chat, text)` and `draft_review(account, chat, ctx, reply)`, or pass an explicit operation code, so a null pointer can never change the meaning.
- Convert with `CRUTF8` (see R1). Alternatively, reject the save with a visible error.
- Rust should return `false` for a save whose text pointer is null.

## R3 · One unreadable `live.enc` disables recovery and blocks history clearing (Medium, confirmed)

**Observed**

- Every `RecoveryStore` write is a read-modify-write of the whole file ([recovery/src/lib.rs:323-354](../crates/recovery/src/lib.rs#L323), used by every save from line 412 onward). An authentication failure (`Error::Authentication`, line 351), invalid JSON or a key error therefore fails every later write forever. Nothing renames, repairs or offers to reset the file.
- The same lock-out happens when the Keychain item is gone but `live.enc` or `windows.enc` exists. Provisioning is refused ([services.rs:262](../app/src/services.rs#L262)) and `session_key` returns `Missing` ([keychain.rs:227](../crates/identity/src/keychain.rs#L227)). Realistic causes include a Keychain reset, a migrated or restored Mac without its login keychain, an ad-hoc re-signed build being denied, or bit rot.
- Consequences while the store is unreadable:
  - Every switch away from a PDF raises a modal "Could not save PDF reading position" alert ([macos.rs:130](../app/src/macos.rs#L130)).
  - PDFs and passive pages never unload, so the memory savings disappear.
  - Draft saves fail.
  - **History → Clear Browsing Data and the history deletions refuse to delete visits.** `clear_navigation` runs first and fails closed ([services.rs:354](../app/src/services.rs#L354), [macos.rs:357](../app/src/macos.rs#L357)). A privacy action is blocked by an unrelated cache.
- **Repro:** scratch test `undecryptable_live_store_blocks_everything_including_history_clearing` in `06-services-robustness-tests.rs`. Paste it into `app/src/services.rs` and run `cargo test -p browser robustness_repro`. It flips one bit of the GCM tag, then shows `save_pdf`, `draft` and `clear_navigation` failing across three simulated relaunches, with the file byte-for-byte unchanged. It passes on `88c2120`.

**Proposed fix**

1. On `Authentication` or `Invalid` from `read()`, rename the file to `live.enc.unreadable-<unix-time>` (0600), start an empty session and show one notice. The README already calls `live.enc` session-scoped. Drafts in the renamed file stay recoverable if the key returns.
2. Make `clear_navigation` succeed when the store is unreadable or the key is missing, by setting the file aside as in step 1. An unreadable checkpoint cannot leak cleared URLs.
3. Show the PDF save failure once per launch (or in the toolbar), not as a modal on every switch.
4. Longer term (F owner): store navigation checkpoints in their own file so a bad web checkpoint cannot take drafts down with it.

## R4 · Downloads that differ only in case can delete each other (Medium, confirmed, intermittent)

**Observed**

- `TransferDestination` reserves names by exact path string ([Transfers.h:92](../app/native/Transfers.h#L92)). APFS is case-insensitive and normalization-insensitive by default.
- If two downloads choose their destinations before WebKit creates the first file, `Case.txt` and `case.txt` both pass the `lstat` check. WebKit then fails one because the file exists. `finish:` deletes `r.file` for every failed or cancelled download ([Transfers.h:220-223](../app/native/Transfers.h#L220)), which unlinks the other download's file.
- **Repro:** apply `04-case-insensitive-download-race.patch`. A loopback page loads two iframes that serve attachments `Case.txt` and `case.txt`. In 1 of 11 runs both records ended `DownloadFailed` and the download folder was **empty**. The other runs produced `Case.txt` and `case (1).txt`.
- The same cleanup can delete a file the browser never created, if any other process creates that name in the window between `lstat` and WebKit's existence check.

**Proposed fix**

- Download into a private staging folder, for example `~/Downloads/.ChromeRewrite-partial/<uuid>/name`.
- On finish, move the file into `~/Downloads` with `renamex_np(..., RENAME_EXCL)`, retrying with ` (n)` on `EEXIST`.
- Only delete files inside the staging folder.
- Until then, compare reservations with `path.lowercaseString.decomposedStringWithCanonicalMapping`.

## R5 · Quitting mid-download leaves a truncated file under the final name (Medium, confirmed)

**Observed**

- WebKit writes straight to the final destination; the file exists at its final path while downloading. `applicationWillTerminate` only saves PDF positions ([Browser.m:1344](../app/native/Browser.m#L1344)). Nothing cancels or cleans up active downloads, and download history is not persisted.
- **Repro:** apply `03-quit-mid-download-partial.patch`, which calls `[NSApp terminate:nil]` while the 400 KB slow fixture is running. Afterwards `slow.bin` remained on disk at 80,000 bytes, carrying WebKit's quarantine flag. It looks like a finished download.
- This adds to the known "no quit warning" gap. That warning would not cover crashes, force quits or R1.

**Proposed fix:** use the staging folder from R4, so partial files never carry the final name. On launch, delete or offer to remove leftover staging folders. Also add the quit warning that is already planned.

## R6 · A denied Keychain request is retried on every action (Low, suspected)

**Observed:** `Services::live` caches the store only when it succeeds ([services.rs:301-306](../app/src/services.rs#L301)). After a denial or a locked keychain, every `save_pdf`, `pdf`, draft action and session action calls `SecKeychainFindGenericPassword` again. Ad-hoc-signed builds change their code signature on each release, so macOS may show the access prompt each time. *Not exercised*, because the audit must not touch the real Keychain.

**Proposed fix:** cache the failure for the rest of the session. Add a File → "Retry Recovery Access" item, or retry only on explicit user actions.

## R7 · Web checkpoints from earlier launches are never pruned (Low, confirmed)

**Observed**

- `release_web` writes a `tab:load` checkpoint, and only the in-memory `Browser.web` map knows to discard it ([macos.rs:259-275](../app/src/macos.rs#L259)). After a quit or crash with unloaded tabs, those records stay in `live.enc` forever. The README admits one interrupted-session checkpoint can remain; in fact they accumulate.
- Tab and load IDs restart at 1 each launch, so old keys collide with new tabs. Harmless today, because restore uses the in-memory state and the read-back equality check.
- Each record may hold up to 1 MiB of `interactionState`, written as hex (2 MiB). Everything shares the 64 MiB `MAX_BYTES` cap. Once the cap is hit, **every** write fails, including drafts (see R3).
- **Repro:** scratch test `web_checkpoints_survive_a_restart_without_cleanup` in `06-services-robustness-tests.rs` passes. The record is still readable after a simulated relaunch.

**Proposed fix:** write a random per-launch `session` ID into each `NavigationRecord`. Drop records from other sessions on the first write of a launch, and on `clear_navigation`.

## R8 · Rapid title changes flood the main thread (Low, suspected)

**Observed:** each title KVO event queues a `report` ([Browser.m:115-118](../app/native/Browser.m#L115)). Each report clones every window snapshot and calls `render()`, which runs `present_window` for **every** window ([macos.rs:615-641](../app/src/macos.rs#L615), [macos.rs:264-297](../app/src/macos.rs#L264)). That includes the strip rebuild, `bindNavigation` and the subview checks. A notification-style ticker (`setInterval(() => document.title = …, 0)`) in one background tab makes every window re-layout continuously. *Not measured.*

**Proposed fix:** coalesce title-only reports per tab, for example at 100 ms. Skip `present_window` for windows whose `render_line` has not changed since the last call.

## R9 · Download names keep bidi and format characters (Low, confirmed by code)

**Observed:** `TransferSafeName` replaces only control characters, `/` and `:` ([Transfers.h:56](../app/native/Transfers.h#L56)). For example, `report\u202Etxt.command` keeps its RIGHT-TO-LEFT OVERRIDE and displays with a reversed, misleading extension in the download list and Finder. Quarantine still applies, which limits the harm. Trailing dots and spaces inside the stem are also kept.

**Proposed fix:** remove Unicode format characters (category Cf: U+200B–U+200F, U+202A–U+202E, U+2066–U+2069, U+FEFF) and trim trailing dots before the existing checks.

## R10 · A lone surrogate in typed text destroys the tab's history (Low, confirmed by code)

**Observed:** `encode()` in `Shell.m` returns an empty string when `dataUsingEncoding:` fails ([Shell.m:12](../crates/shell/native/Shell.m#L12)), so `nav` carries an empty address. Rust accepts `Navigate(t, "")`. `page_navigate` treats an empty address as local ([Browser.m:557](../app/native/Browser.m#L557)), closes the `WKWebView` and opens a New Tab view. The back/forward list is lost without any error. The primitive (`dataUsingEncoding` returning nil for a lone surrogate) was confirmed, but the paste itself was not driven.

**Proposed fix:** encode lossily (see R1). Make `parse_command("nav", …)` reject an empty address, or have `Tabs` ignore `Navigate` with an empty URL.

## R11–R18 · Other findings

| # | Severity | Status | Observation | Proposed fix | Owner |
| --- | --- | --- | --- | --- | --- |
| R11 | Low | Confirmed (code) | `Tabs.closed` grows without bound. Each entry holds a full tab or window snapshot, and closed windows keep every tab ([tabs/src/lib.rs:203](../crates/tabs/src/lib.rs#L203), [219](../crates/tabs/src/lib.rs#L219)). Chrome keeps about 25 entries. | Cap at 25 entries, counting a batch as one. | B `tabs` |
| R12 | Low | Confirmed (code) | If `~/Library/Application Support/ChromeRewrite` exists with group or world permission bits (for example created by another tool), `Services::new` silently disables the library and recovery. The only message goes to stderr ([services.rs:120-134](../app/src/services.rs#L120)), which a Finder launch never shows. History stops recording without notice. | When the directory is owned by the user and is not a symlink, `chmod 0700` it. Otherwise show a one-time alert. | app `services.rs` |
| R13 | Low | Suspected | There is no single-instance lock, and `RecoveryStore` documents "single writer per file" ([recovery/src/lib.rs:309](../crates/recovery/src/lib.rs#L309)). Running `cargo run -p browser` next to the downloaded `.app` (both suggested in the README) gives two read-modify-write writers on `live.enc` and `windows.enc`. One instance's draft or PDF position can be overwritten by the other's stale copy. | Take an `flock` on `<profile>/lock` at startup. Refuse to start a second instance, or open it read-only. | app |
| R14 | Low | Suspected | `Engine::request(Navigate)` removes its page record when the backend fails ([engine/src/lib.rs:95](../crates/engine/src/lib.rs#L95)), for example `CString::new` failing on an interior NUL ([macos.rs:89-93](../app/src/macos.rs#L89)). The native `BrowserPage` and its `WKWebView` stay in `pages` with no owner, leaking a web process until quit. Typing a NUL is unlikely, but pasting one is possible. | Have `Native::navigate` validate the URL before any side effect, and close the old native page on error. | C `engine`, app |
| R15 | Low | Confirmed (code) | History visits are never expired ([library/src/lib.rs:97](../crates/library/src/lib.rs#L97)). The table and the `instr(lower(…))` scans grow without limit. The memory session may cover the performance side. | Add an optional 90-day retention sweep at startup. | E `library` |
| R16 | Info | Latent | The engine closes a page *before* `Tabs` decides whether to accept `Released` ([engine/src/lib.rs:115-134](../crates/engine/src/lib.rs#L115) vs [tabs/src/lib.rs:563-573](../crates/tabs/src/lib.rs#L563)). If `Tabs` rejects it, the tab stays `Ready` with no view, and selecting it never reopens it. This is unreachable today because both checks run synchronously with the same inputs, but any future asynchronous release breaks it. | On a rejected `Released`, set the state to `Unloaded` anyway, because the view is gone, or have `Tabs` confirm before the engine closes. | B, C |
| R17 | Info | Observed | Crashed or timed-out smoke runs leave `browser-test-*` profiles in `$TMPDIR`: nine from earlier sessions, plus one from this audit's R1 crash, which has been removed. They contain only synthetic data and the all-zero smoke key. | Use a `Drop` guard plus a sweep of profiles older than a day at smoke start. | app |
| R18 | Info | Observed | PDF and web unloading require exact `f64` equality after a JSON round trip (`services.pdf(url) != Some(*pos)`, `save_web` read-back). That holds only because `app/Cargo.toml` enables `serde_json/float_roundtrip`. The `recovery` crate does not enable it itself. | Enable `float_roundtrip` in `crates/recovery/Cargo.toml`, or compare with a tolerance. | F `recovery` |

---

## Checked and not a problem

- **Quarantine during the transfer (refuted).** I suspected the partial file was unquarantined until `finish:`. While the slow fixture was running, the file already had a 42-byte `com.apple.quarantine` xattr written by `com.apple.WebKit.Networking`. The app overwrites it with its own record when the download finishes.
- **`RefCell` re-entrancy panics.** `user_notice` dispatches its alert asynchronously. `library_call` uses `try_borrow_mut`, `LibraryRefresh` defers to the main queue, and `dismiss_window` clears the window delegate before closing. `page_close` removes KVO observers and the navigation delegate before releasing the view, and probe blocks keep `web` alive. No path re-enters Rust while state is borrowed.
- **Stale callbacks after close or navigation.** `publish:` checks `pages[@(load)] == self`. Probes check the generation and load, and media, response and prompt completions check the generation and conversation. `Tabs::event` drops mismatched `PageKey`s. ASan and zombie runs were clean.
- **Atomic recovery writes.** The store writes a temp file with `create_new`, sets 0600, writes, calls `sync_all`, renames, then syncs the directory, and removes the temp file on error. This is correct.
- **Bookmark manager.** `move_bookmark` rejects cycles. The HTML importer caps depth at 64 and its entity decoding is safe at byte boundaries. Chrome JSON import caps depth at 64, and restore falls back to the root when the original parent is gone.
- **FFI layout.** The Rust `#[repr(C)] ReadingPosition` matches the Objective-C struct field for field.

## Checks run

| Check | Result |
| --- | --- |
| `cargo fmt --all -- --check` | Pass |
| `cargo test --workspace --locked` | **80 passed, 0 failed** |
| `cargo clippy --workspace --all-targets --locked -- -D warnings` | Pass |
| Clippy `pedantic` plus `unwrap_used`, `expect_used`, `indexing_slicing`, `panic`, `cast_possible_truncation` and `arithmetic_side_effects` | 824 warnings, mostly docs, test code and guarded indexing. I triaged the non-test `unwrap`, `expect` and indexing sites and found no reachable panic. The crashes above come from null pointers, which Clippy cannot see. |
| `cargo run --locked -p browser -- --smoke-test` (baseline, isolated profile, loopback only) | Pass |
| Smoke run with AddressSanitizer on `Shell.m` and `Browser.m` (`05-asan-build.patch`) | Pass, no ASan reports |
| Smoke run with `NSZombieEnabled=YES MallocScribble=1 MallocGuardEdges=1` | Pass, no zombie messages |
| `clang --analyze` on `Browser.m` and `Shell.m` (`-Wall -Wextra`) | 1 warning, in smoke-only code (`Transfers.h:514`, nil `webView:` in a test probe) |
| Patched smoke repros 01–04 | R1 exit 139 (SIGSEGV); R2 false success; R5 truncated file left; R4 both downloads deleted in 1 of 11 runs |
| Scratch Rust tests (`06-services-robustness-tests.rs`) | 2 passed (R3, R7) |

All builds, repro copies and smoke profiles lived in the session scratchpad or `$TMPDIR`. The worktree, the main checkout, the real profile and the Keychain were not touched.

## Suggested next actions

1. **R1 and R2 together (app owner).** Add null-safe Rust FFI helpers and a lossy native UTF-8 helper, split the draft entry point, and turn patches 01 and 02 into permanent smoke steps. This is small and high value.
2. **R3 (F and app).** Set unreadable stores aside, make `clear_navigation` independent of the store, and show the save-failure notice once.
3. **R4 and R5 (transfers owner).** Add the staging folder with an exclusive rename. This one change closes both findings and gives the planned quit warning something to clean up.
4. Fold R7 (per-launch session ID) into the CG05 automatic session work, which touches the same records.
