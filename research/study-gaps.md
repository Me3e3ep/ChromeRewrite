# Study sessions and memory · CG01–CG05

Checked 2026-12-20. This report answers the P0 questions [CG01–CG05](chrome-feature-gaps.md) for the study workload: local PDFs, chat tabs and a YouTube tab in a low-memory macOS browser. It is research only. Nothing here has been implemented or tested.

**Baseline.** This branch began at `c3292c1`. Since then `origin/main` has merged Control-Tab, Control-Shift-Tab, Globe-F fullscreen requests and local address suggestions (`ff5b500`, head `46f9521`). Those changes touch the shell and three lines of `app/native/Browser.m`. They do not change the code cited below, apart from Globe-F, which requests *window* fullscreen and is relevant to CG04. Line references are to `c3292c1`. They match `origin/main` except in `Browser.m`, where they may be off by up to three lines.

**How to read this.** Each section separates three kinds of statement:

- **Observed** means a primary source or repository file says so. Sources are listed by number in [Sources](#sources).
- **Proposed** means a recommendation from this report. A proposed check is not a passing test.
- **Assumption** means a claim that is not verified. Each one is flagged ⚠ where it appears.

Chromium source was read at `refs/heads/main` on 2026-12-20. It describes the current tree, not necessarily the shipping Chrome version. No personal profiles, cookies, credentials or live signed-in sessions were used.

## Summary

| ID | Main finding | First proposed step |
| --- | --- | --- |
| CG01 | Our idle policy fails closed for the current passive classes. Background tabs' media and response flags are not refreshed after detachment. There is no signal for downloads or screen sharing. Chrome blocks discarding for 24 reasons, including a one-minute grace period after audio. | Track how fresh each signal is and treat a stale signal as busy. Add download tracking and an audio grace period before allowing any new page classes to unload. |
| CG02 | Chrome's viewer keeps each tab's position only in memory and never proactively discards PDF tabs (`kPdf`). We store one position per file URL, so a second tab of the same file stays loaded and per-tab positions are lost on restart. | Key positions by tab and file identity. Classify file changes into tiers and never silently apply a position to a changed file. |
| CG03 | Chrome avoids discarding pages with form interaction or user edits. Blink restores form-control state but not rich editors. Our opt-in backup polls every two seconds, depends on a manual account label and never inserts text. | Capture on input events and flush on tab close and quit. Bind drafts to the conversation and a site-data generation. Keep recovery copy-only. |
| CG04 | Chrome protects audible tabs, tabs that were audible in the last minute and picture-in-picture. It does not protect paused video. WebKit exposes playing, paused and suspended states, element fullscreen and closing PiP, but no public PiP state. | Keep YouTube loaded. Add PiP and fullscreen vetoes and a one-minute audio grace period. Consider releasing paused video only after the watch position is saved. |
| CG05 | Chrome saves session commands 2.5 seconds after a change, marks unclean exits and loads restored background tabs gradually with memory limits. We only save sessions manually, but saves are atomic and restore already loads one tab per window. | Save window snapshots automatically with a debounce. Add a clean-exit marker and a restore prompt, and keep restore lazy. |

---

## CG01 · Which signals should prevent unloading after five idle minutes?

### Chrome behavior (observed)

- The Memory Saver help page lists what prevents deactivation: audio or video playback or calls, screen sharing, page notifications, active downloads, partially filled forms, pinned tabs, and connected USB or Bluetooth devices. Users can also exclude sites. The page gives no durations for the Moderate, Balanced and Maximum levels. A deactivated tab reloads when selected [S1].
- In Chromium the reasons a tab cannot be discarded are listed in `CannotDiscardReason` [S4], and `DiscardEligibilityPolicy` checks them [S2]. The list covers `kVisible`, `kRecentlyVisible`, `kAudible`, `kRecentlyAudible`, `kPictureInPicture`, `kPdf`, `kCapturingVideo`, `kCapturingAudio`, `kBeingMirrored`, `kCapturingWindow`, `kCapturingDisplay`, `kConnectedToBluetooth`, `kConnectedToUSB`, `kActiveTab` (the selected tab of any window, even a hidden one), `kPinnedTab`, `kDevToolsOpen`, `kNotificationsEnabled`, `kBackgroundActivity` (title or favicon changed in the background), `kFormInteractions`, `kUserEdits`, `kExtensionProtected`, `kOptedOut` and a few internal ones [S2][S4].
- Timing constants on desktop [S3]:
  - `kTabAudioProtectionTime` is one minute, so a tab stays protected for a minute after it stops playing sound.
  - `kNonVisiblePagesUrgentProtectionTime` is ten minutes. It protects recently hidden tabs from urgent discards.
- Notifications and background title updates only block proactive discards, not urgent ones [S2].
- A discard requested by an extension (`EXTERNAL`) skips every check [S2].
- `WillDiscardBePerceptible()` returns true for audio, PiP, granted notifications, capture, mirroring and device connections [S2].
- ⚠ The help page lists active downloads, but the three eligibility files contain no download check. The check may live elsewhere in Chromium. This was not verified.
- Discarded pages must reload. `document.wasDiscarded` lets a page detect this. The Page Lifecycle guide tells pages to save their own state instead of relying on the browser [S5].

### Project evidence (observed)

- **Policy.** `MemoryPolicy` in [memory/src/lib.rs](../crates/memory/src/lib.rs#L63) proposes a tab only when it has been hidden for more than 300 seconds and was not busy at the last observation. `Activity::busy` covers `playing`, `call`, `sharing`, `transferring` and `streaming` ([contracts](../crates/contracts/src/lib.rs)). Candidates are advisory. `Tabs::request_save` rejects a selected or busy tab ([tabs/src/lib.rs:578](../crates/tabs/src/lib.rs#L578)).
- **How native state maps to `Activity`** ([macos.rs:52](../app/src/macos.rs#L52), [Browser.m:311](../app/native/Browser.m#L311)):
  - `playing` is a cached `WKMediaPlaybackStatePlaying`.
  - `call` means camera or microphone capture is not `None` (macOS 12+), so muted capture counts.
  - `transferring` is `WKWebView.loading`. That is page loading, not downloads.
  - `streaming` means a ChatGPT stop button exists.
  - `sharing` is never set.
- **Background tabs keep stale flags.** The five-second timer samples media and response state only for attached, foreground views ([Browser.m:967](../app/native/Browser.m#L967)). A background view keeps the last value it had while it was visible. The README calls the ChatGPT response check approximate.
- **Release classes.**
  - Web release requires a passive HTTPS page outside ChatGPT, OpenAI, YouTube and Google ([services.rs:68](../app/src/services.rs#L68)).
  - The page must also pass the isolated-world probe in [passive.js](../app/native/passive.js). The probe permanently vetoes scripts, forms, editors, media, frames, input events, `play`, fullscreen, PiP, service workers and history.
  - It must also pass a fresh `requestMediaPlaybackState` of `None` ([Browser.m:342](../app/native/Browser.m#L342)).
  - PDF release requires a read-only, unencrypted document with only link annotations, no search in progress and an unchanged file ([Browser.m:258](../app/native/Browser.m#L258)).
- **Race guards.**
  - A per-page `generation` increments on a navigation decision, commit, URL change and reattachment ([Browser.m:101](../app/native/Browser.m#L101), [124](../app/native/Browser.m#L124), [498](../app/native/Browser.m#L498)).
  - Each hidden document gets one probe.
  - Certification only holds within the synchronous callback.
  - `release_web` checks candidacy and the URL again ([macos.rs:179](../app/src/macos.rs#L179)).
  - The checkpoint is read back before release is confirmed ([services.rs:315](../app/src/services.rs#L315)).
  - Tests cover protected activity and stale observations ([memory/tests/policy.rs](../crates/memory/tests/policy.rs), [engine/tests/lifecycle.rs](../crates/engine/tests/lifecycle.rs)), and the smoke test covers media removed before idle.
- **Downloads.** A navigation with `shouldPerformDownload` only marks the page unsafe ([Browser.m:156](../app/native/Browser.m#L156)). No `WKDownload` delegate exists, which matches the CG10 note in the index.
- **Web process termination** replaces the tab with an error label and asks the user to enter the address again ([Browser.m:148](../app/native/Browser.m#L148)). This works like a discard nobody planned, without a checkpoint.

### Gaps

1. **Stale activity in background tabs.** This is safe today only because the release classes exclude media and ChatGPT. It becomes unsafe as soon as unloading covers more pages.
2. **No signal at all** for downloads, screen sharing, uploads started by script, WebSocket or WebRTC data, notifications, or background title and favicon updates (Chrome's `kBackgroundActivity`).
3. **No audio grace period.** The [memory README](../crates/memory/README.md) says a tab becomes eligible immediately when playback ends after the threshold. Chrome waits one minute.
4. **`transferring` is misnamed.** It means page loading, so it does not cover downloads.
5. **Probe-to-release race.** It is only safe because candidates are passive. For richer pages, media could start between the web process reply and release.
6. **Process termination by the system** loses state silently and offers no reload.

### Proposed implementation path

1. **Signal ledger (G, B, contracts).** Give each signal a source, a timestamp and a default. A signal with no fresh sample counts as busy. Proposed contract change for the B owner: add `downloading`, `pip`, `fullscreen`, `audible_until` (a grace deadline), `edited` and `unknown` to `Activity`, or replace the struct with a bitset plus a sample time. G treats `unknown` as busy.
2. **Refresh background views (C).** Ask for the media state of hidden web views before they become candidates, not only for visible ones. `requestMediaPlaybackState` is one asynchronous call per view, available on macOS 12+ [S19]. Alternatively, an isolated-world script can report `play`, `pause` and `ended` events through a script message handler as they happen. A sample older than one timer period counts as unknown.
3. **Audio grace period (G).** Keep a tab busy for 60 seconds after `playing` ends, to match `kTabAudioProtectionTime` [S3]. Add tests at 59 and 61 seconds to [memory/tests/policy.rs](../crates/memory/tests/policy.rs).
4. **Downloads (C, coordinated with CG10 in `research/desktop-gaps.md`).** Implement `webView:navigationAction:didBecomeDownload:` and `navigationResponse:didBecomeDownload:` [S26]. Count active `WKDownload` objects per tab and set `downloading` until each one finishes, fails or is cancelled.
5. **Screen sharing (C).** ⚠ No public display-capture state was found on `WKWebView` [S23]. `WKMediaCaptureState` covers camera and microphone, with the cases `none`, `active` and `muted` [S23]. Until a signal exists, keep any tab that has ever asked for capture permission loaded while its page lives ([S26] lists the permission delegate). ⚠ It was not verified whether `getDisplayMedia` is available in third-party `WKWebView` on macOS.
6. **Close the race before releasing (C).** For any class beyond passive pages:
   1. Call `setAllMediaPlaybackSuspended:YES` [S21].
   2. Check media state, the generation and the activity bridge again.
   3. If anything changed, resume playback and cancel.
   4. Otherwise release.

   Suspension stops the page and the user from starting media during that window.
7. **Process termination (C, F).** When a web process terminates, mark the tab `Unloaded` and keep its last checkpoint. The tab then reloads on selection instead of showing an error [S27]. Count these events in diagnostics.
8. **Keep the current exclusions** for ChatGPT, YouTube and Google until items 1–4 are tested. CG03 and CG04 cover those sites.

### Trade-offs

- **Memory.** Every extra veto keeps more tabs loaded. The passive-only rule already means no web tab in the study workload qualified (see [web-idle-study.md](../crates/benchmarks/web-idle-study.md)). The PDF release is where the savings come from.
- **CPU.** Sampling hidden views costs one IPC per view every five seconds. That is negligible for about ten tabs.
- **Privacy.** Download tracking needs only counts per tab, not URLs or filenames. Measurements must keep following the rule against logging URLs.

### Acceptance check (proposed)

Extend the offline smoke test (`cargo run --locked -p browser -- --smoke-test`) with a local `WKURLSchemeHandler` that streams a 20 MiB attachment at 1 MiB/s.

1. Start the download in tab A, then select tab B.
2. Advance the simulated clock past 300 seconds twice. Diagnostics must show A as busy and loaded.
3. Let the download finish and advance once more. A must now be released if it is otherwise passive, or stay loaded with the reason "not passive".

Run the same steps with a looping local `<audio>` element. A must stay loaded while it plays and for 60 seconds after it pauses.

### Open questions

- Should tabs with notification permission be protected? WebKit's notification support in `WKWebView` was not checked.
- Is a background title or favicon change a useful activity signal for chat sites, or too noisy?
- Where does Chrome implement its download protection?

---

## CG02 · Two tabs viewing one local PDF

### Chrome behavior (observed)

- The desktop help page covers zooming, fitting, rotating, highlighting, annotating and filling forms. Download offers the file with or without your changes. It says nothing about remembering position [S13].
- The viewer reads open parameters from the URL fragment: `#page=`, `#zoom=` with an optional left and top offset, `#view=`, `#nameddest=` and `#search=` [S14].
- `viewport.ts` and `pdf_viewer.ts` keep zoom, scroll and fitting in memory. They never write the position back to the URL or history [S15][S16].
- Two tabs of the same file are independent documents. There is no per-file store. `localStorage` holds only global preferences: the sidebar state and two-page view [S16].
- No detection of changed files was found. A `beforeunload` prompt protects unsaved annotation edits [S16].
- Chrome never proactively discards PDF tabs (`kPdf`, protected) [S2]. In practice Chrome sidesteps restoring PDFs after a discard by keeping them loaded.
- ⚠ Whether back and forward or session restore return a Chrome PDF tab to the same viewport was not verified. The browser-side code was not read.

### Project evidence (observed)

- **Position record.** `ReadingPosition` stores the page, the point in PDF space from `PDFView.currentDestination` [S29], zoom and file identity: device, inode, size and modification time in nanoseconds ([recovery/src/lib.rs](../crates/recovery/src/lib.rs), [Browser.m:17](../app/native/Browser.m#L17), [241](../app/native/Browser.m#L241)).
- **Storage.** Positions are stored per file URL in encrypted `live.enc` ([recovery lib.rs:362](../crates/recovery/src/lib.rs#L362), [374](../crates/recovery/src/lib.rs#L374)). Each running tab also keeps a copy in memory, keyed by tab ID ([macos.rs:85](../app/src/macos.rs#L85)).
- **When a second tab blocks release.** Release requires the stored record for the URL to equal this tab's position ([macos.rs:118](../app/src/macos.rs#L118)). If another tab saved the same file later, the older tab stays loaded. That is safe but costs memory.
- **Changed files.** If the live file's identity differs from the one recorded at open, capture fails and the tab stays loaded ([Browser.m:246](../app/native/Browser.m#L246)). On restore, a position recorded for a different file is ignored.
- **Parking.** A recently hidden PDF drops its rendering surfaces but keeps the `PDFDocument` until the deadline ([Browser.m:278](../app/native/Browser.m#L278)). This is what cut the host's footprint on revisit in [study-followup.md](../crates/benchmarks/study-followup.md).
- **Tests.** [app/tests/checkpoint.rs](../app/tests/checkpoint.rs) and the smoke test cover unloading, restoring, form protection and file replacement. All five benchmark PDFs came back at page 15 and 125% zoom in every trial ([web-idle-study.md](../crates/benchmarks/web-idle-study.md)).

### Gaps

1. **Per-tab positions are lost** on restart and after the other tab saves. Session restore assigns fresh tab IDs ([tabs/src/lib.rs:624](../crates/tabs/src/lib.rs#L624)), and only one record exists per URL.
2. **Atomic saves look like a different file.** Editors that save atomically create a new inode, so the saved position is dropped even when the content is unchanged.
3. **Moved or renamed files** cannot be found again. The README says so.
4. **Changes are silent.** The user gets no notice that a file changed or why the position was not applied.
5. **The `autoScales` flag** is only kept in memory while parked. It is not part of `ReadingPosition`.
6. **No page-count guard.** A replaced file with fewer pages is only protected by the `page < pageCount` check.

### Proposed implementation path

1. **Per-tab key (F, B; contract change).** Give each tab a random `restore_token: u64` that is stored in the window snapshot and kept when the session is restored. Store positions as `(file URL, restore_token)` mapped to `ReadingPosition`, plus a per-URL "last used" record for new tabs. Remove a tab's entry when the tab closes. Two tabs of one file then release independently, which removes the memory cost of today's rule. Add `auto_scales: bool` to `ReadingPosition`.
2. **Follow the file (C).** At open, store URL bookmark data [S30] next to the identity. Resolve it on restore to follow a move or rename. Use `NSURLFileResourceIdentifierKey` [S31] only within one run, because Apple notes it is not persistent across restarts. While a document is loaded, an `NSFilePresenter` [S32] can report `presentedItemDidChange` and `presentedItemDidMove(to:)`.
3. **Changed-file tiers (C).** Never apply a position to a changed file silently.
   - **Same identity:** restore exactly, as today.
   - **Moved, same identity:** restore and update the URL.
   - **Same path, new identity, same document ID:** restore with the page clamped and show a short notice saying the file changed since you last read it. ⚠ This uses the first element of the PDF trailer `/ID` array, read through `CGPDFDocumentGetID`. It assumes that element stays the same across edits while the second element changes, as ISO 32000 describes. Neither the spec nor the Apple page was fetched for this report.
   - **Otherwise:** open at page 1 and say the saved position could not be applied.
4. **Keep the existing fail-closed rules.** Do not release a tab whose capture failed, or whose live file changed while loaded.

### Trade-offs

- **Memory.** Each per-tab entry is under 200 bytes. Bookmark data is a few hundred bytes to about 1 KiB per file. ⚠ That size is an estimate, not measured. Letting duplicate tabs release saves one full `PDFView` per duplicate.
- **Privacy.** Bookmark data contains the path and volume details. Keep it only in encrypted `live.enc`, delete it with the tab, and never log it.
- **Reliability.** File presenters add a callback queue. Keep them only on loaded tabs.

### Acceptance check (proposed)

Generate a synthetic 60-page PDF.

1. Open it in tab A at page 10 and 125% zoom, and in tab B at page 40 with fit-width.
2. Hide both tabs and run `simulate-idle`. Both must be released.
3. Select each tab. A must be at page 10 and 125%, B at page 40 with fit-width.
4. Save the session, quit, restore and repeat step 3.
5. Replace the file atomically with identical bytes. The position must be restored and the notice shown.
6. Replace it with a different 30-page PDF. The tab must open at page 1 with the notice.
7. Move the file. The position must be restored from the bookmark.

### Open questions

- Should "different file" reuse the position for the same file name, as some readers do? This report recommends no.
- Does PDFKit keep reading a replaced file through an open handle or a memory map? ⚠ Not verified. This decides whether a file change while the document is loaded needs a reload prompt.

---

## CG03 · Draft recovery: last edit, account binding and no automatic submission

### Chrome behavior (observed)

- Chrome blocks discarding for tabs with `kFormInteractions` or `kUserEdits`. A code comment calls user edits a superset of form interaction [S2]. The help page phrases this as "partially filled forms" [S1]. Chrome's main defence is not to discard edited pages.
- Blink's `FormController` saves the state of listed form controls into the history entry. It restores that state on back and forward and on session restore, and it skips a control the user has already edited (`IsDirtyControl`) [S17]. That skip is the Chrome equivalent of "never overwrite newer text".
- ⚠ `contenteditable` editors are not listed elements. That suggests they are not saved, but it is an inference, not read directly.
- ⚠ Password and `autocomplete=off` handling lives in element classes that were not read. The HTML specification leaves persisted user state to the browser and says browsers should not remember `autocomplete=off` values [S18].
- `PageState` holds partially entered form data per entry, and Chromium persists it so tabs can come back after a restart [S7].
- ⚠ Restoring a form fills values only. No source read for this report shows Chrome submitting a restored form, but absence was not proven.
- No first-party Chrome feature recovers rich chat-editor drafts. The index makes the same point.

### Project evidence (observed)

- **Opt-in and labelling.** Backup is opt-in for each conversation, under a local account label the user types ([README](../README.md#live-services-on-macos)).
- **Polling.** Automatic backup polls every two seconds ([Browser.m:964](../app/native/Browser.m#L964), [644](../app/native/Browser.m#L644)).
- **Reading the editor.** The read script requires exactly one visible `#prompt-textarea` on the expected `https://chatgpt.com/c/<id>` URL. It rejects editors inside an `[autocomplete]` scope (except `off`) and editors containing other controls. The text is limited to 256 KiB ([Browser.m:605](../app/native/Browser.m#L605)).
- **When saving stops or skips.** An empty result never deletes a saved draft. Navigation, an error or a label mismatch stops backup.
- **Storage.** Drafts are keyed by origin, label, conversation and field in `live.enc` ([recovery lib.rs:391](../crates/recovery/src/lib.rs#L391)). They are stored only for `FieldKind::SupportedDraft`, and [services.rs:280](../app/src/services.rs#L280) checks origin and field again.
- **Review.** Review copies the text into a read-only native panel and never touches the page ([Browser.m](../app/native/Browser.m), `reviewPrompt`). [recovery lib.rs:406](../crates/recovery/src/lib.rs#L406) states the rule: never inject.
- **A safer path exists but is not wired up.** `offer_draft`, `save_draft`, revision checks and discard tombstones are in the recovery crate ([recovery lib.rs:491](../crates/recovery/src/lib.rs#L491)–[527](../crates/recovery/src/lib.rs#L527)). The live path uses `update_composer` instead.
- **ChatGPT is never unloaded** ([services.rs:68](../app/src/services.rs#L68)), so drafts guard against crashes and closing, not against unloading.

### Gaps

1. **Last edit.** Up to two seconds of typing, plus anything typed after a tab or window closes, is lost. The README says closing immediately can miss the last edit. Quit does not flush.
2. **Cross-account restoration.** The label is the only account binding. If the user switches ChatGPT accounts and keeps the label, a draft can be offered for the same conversation ID under the wrong identity. ⚠ Conversation IDs probably fail to load for another account, which would limit the exposure. Not verified.
3. **Retention.** Sending does not delete the backup, so stale drafts stay on disk until deleted by hand.
4. **No revision.** The live path has no revision number, so a delayed save could replace newer text. The single writer and the `lastBackup` comparison reduce this risk.

### Proposed implementation path

1. **Capture on events (C).**
   1. In a `WKContentWorld` isolated from page scripts, listen for `input`, `compositionend` and `paste` on the verified editor.
   2. Post the text after a 300 ms debounce, with a monotonic revision, through a script message handler.
   3. Keep the two-second poll as a backstop.
   4. Flush synchronously when the tab is hidden or closed, when the window closes and on `pagehide`. `applicationShouldTerminate` [S34] should return `terminateLater` until the flush finishes or one second passes.
   5. Hold `disableAutomaticTermination` [S35] while a flush is pending.

   A force-quit or crash can still lose up to the debounce interval. Say so in the UI.
2. **Use the revisioned store (F).** Switch the live path from `update_composer` to `save_draft` and `offer_draft` so stale and reordered saves are rejected and tombstones survive a restart. This uses existing crate code and needs no contract change for the copy-only flow.
3. **Account binding (C, F, D).** No supported way exists to read the signed-in website account from WebKit (see [google-account-profile.md](google-account-profile.md)), and page-supplied identity must not be trusted ([recovery README](../crates/recovery/README.md)). Instead:
   1. Keep the user's label.
   2. Add a **site-data generation**: an opaque counter that increases whenever cookies for the origin change in a way that suggests a sign-out or sign-in (`WKHTTPCookieStoreObserver`) or when site data is cleared. ⚠ That observer was not fetched for this report.
   3. Store the generation with each draft. If it differs at review, show "The account may have changed" and require an extra confirmation.
   4. Delete drafts when site data for the origin is cleared.
4. **Never submit (C).** Keep recovery copy-only by default. If insertion is added later, insert only into a verified, empty editor through the isolated world after an explicit click. Never synthesize Enter, never call `submit()` or `requestSubmit()`, and check the revision and emptiness again right before inserting, as the recovery README already requires.
5. **Retention (F, A).**
   - Delete a draft automatically after the editor is seen empty following a stop-button cycle. ⚠ This is a heuristic.
   - Add a seven-day expiry and a "Saved drafts" list with delete controls.

### Trade-offs

- **Memory.** Event capture adds one small script per opted-in tab and short strings over IPC. Each save rewrites the whole encrypted file, which is acceptable at the current size of a few KiB. An append log is needed only if `live.enc` grows.
- **Privacy.** Draft text is the most sensitive data the app stores. Keep it opt-in, encrypted and limited in size and age, out of logs and metrics, and never offered across labels.

### Acceptance check (proposed)

Use the offline fixture at `https://chatgpt.com/c/offline-test`, already loaded by the smoke test.

1. Turn on backup under label `test-a`.
2. Dispatch `input` events that type "draft v2", then close the tab within 100 ms.
3. Reopen. Review under `test-a` must return "draft v2". Review under `test-b` must return nothing.
4. Clear site data for the origin. Review must return nothing.

Throughout, a page-side listener counts `submit`, `keydown Enter` and DOM mutations to the editor during review. It must report zero.

### Open questions

- Is a cookie-change heuristic reliable enough for chat sites, or too noisy for an account signal?
- Should backup turn on by default for conversations the user has opted in before?

---

## CG04 · Background audio, paused video, picture-in-picture and fullscreen

### Chrome behavior (observed)

- **Audio.** Audible tabs are protected, and so are tabs that were audible within `kTabAudioProtectionTime`, one minute on desktop [S2][S3].
- **Picture-in-picture** is protected (`kPictureInPicture`) [S2].
- **Fullscreen.** A fullscreen tab is visible, so `kVisible` protects it. The selected tab of every window is protected (`kActiveTab`) [S2].
- **Paused video.** No reason covers silent or paused media, so a paused background video can be discarded after the timeout. It reloads on return [S1][S2].
- **Energy Saver** freezes eligible CPU-heavy background tabs but leaves audio and video conferencing alone [S1].

### WebKit capabilities (observed)

- **Playback state.** `requestMediaPlaybackState` (macOS 12+) reports `none`, `playing`, `paused` or `suspended` [S19][S20]. It does not say whether the media is audible.
- **Controls.**
  - `pauseAllMediaPlayback` pauses everything [S38].
  - `setAllMediaPlaybackSuspended` stops playback until it is called again [S21].
  - `closeAllMediaPresentations` closes picture-in-picture and fullscreen video [S22].
- **Element fullscreen.** `WKWebView.fullscreenState` (macOS 13+) reports `notInFullscreen`, `enteringFullscreen`, `inFullscreen` and `exitingFullscreen` [S24].
- **Picture-in-picture.** `allowsPictureInPictureMediaPlayback` is not available on macOS [S28]. No public native PiP state was found.
- **Web APIs.** Safari supports `requestPictureInPicture` from version 13.1 [S36] and Media Session from version 15 [S37]. ⚠ Support for `document.pictureInPictureElement` came from a summary, not the verbatim data.

### Project evidence (observed)

- **YouTube is never unloaded** ([services.rs:68](../app/src/services.rs#L68)). Its script leaves the player alone and lazy-loads thumbnails ([youtube.js](../app/native/youtube.js)).
- **It is the biggest process.** The YouTube content process was about 465–586 MiB, the largest single process in the study ([study-followup.md](../crates/benchmarks/study-followup.md)).
- **Pausing from the site card** uses `setAllMediaPlaybackSuspended` ([Browser.m:446](../app/native/Browser.m#L446)). Suspension is cleared on the next commit.
- **Passive-page vetoes.** `passive.js` vetoes `video` and `audio` elements, `play` events, `document.fullscreenElement` and `document.pictureInPictureElement`, but only for passive candidates.
- **Fullscreen.** Window fullscreen through Globe-F is on main (`ff5b500`). It is separate from element fullscreen, and the selected tab of a fullscreen window is already treated as visible ([services.rs:345](../app/src/services.rs#L345)).
- **Stale background state.** Media state for background tabs is not refreshed (CG01, gap 1). Continuous playback, signed-in YouTube and PiP were never tested ([web-idle-study.md](../crates/benchmarks/web-idle-study.md)).

### Proposed policy

| State | Proposal | Reason |
| --- | --- | --- |
| Playing, any page | Never release. Stay protected for 60 seconds after it stops. | Matches Chrome [S3]. WebKit cannot tell audible from muted, so treat all playback as protected. |
| Paused or `suspended` | Keep YouTube loaded in phase 1. In phase 2, allow release after five minutes plus the grace period, but only with a saved checkpoint of the watch position and an opt-in setting. | Chrome discards paused tabs [S2]. For us a reload loses buffered video and possibly the position. Measure revisit latency first. |
| Picture-in-picture | Never release. Count it as visible. | Chrome `kPictureInPicture` [S2]. |
| Element fullscreen | Count it as visible while `fullscreenState` is anything other than `notInFullscreen` [S24]. | It is on screen. |
| Window fullscreen | No special rule. The selected tab is visible and other tabs follow the normal rules. | Matches Chrome `kActiveTab` and `kVisible` [S2]. |
| Camera or microphone | Never release. Muted capture counts. | Already in place. Matches Chrome [S2]. |

### Implementation path

1. **Activity bridge (C).** Add an isolated-world script for all pages that reports media `play`, `pause` and `ended` events, `enterpictureinpicture` and `leavepictureinpicture`, and `fullscreenchange`, together with `document.pictureInPictureElement`. ⚠ WebKit also has a legacy `webkitpresentationmode` API. Whether YouTube uses the standard PiP API or that one in WebKit was not verified, so listen for both. Also observe `fullscreenState` with KVO. This fixes the stale background state from CG01.
2. **Contract and policy (G, B).** Add `pip`, `fullscreen` and `audible_until` to `Activity` (CG01, step 1). Treat `pip` and `fullscreen` as visible.
3. **Watch-position checkpoint for phase 2 only (C, F).** Before releasing a paused video, read `video.currentTime` from the isolated world. Store it in the encrypted navigation checkpoint and seek to it on reload. ⚠ YouTube's `t=` parameter could seek instead. It is site-specific and not verified for embedded WebKit.
4. **Release short of unloading (C, I).** ⚠ Whether WebKit drops decoded frames and buffers for paused background media is unknown. Measure the YouTube process footprint while playing, paused for one minute and paused for ten minutes before building phase 2.

### Trade-offs

- **Memory.** Keeping YouTube loaded costs about 0.5 GiB, the largest single item in the workload. Phase 2 could reclaim it at the price of a reload. That includes ads and player start-up, so it could take several seconds; ⚠ not measured.
- **Privacy.** A watch position is low-sensitivity browsing data. Keep it in `live.enc` and delete it on close.

### Acceptance check (proposed)

The offline part uses a local page with a generated looping WAV in an `<audio>` element, loaded in a background tab.

1. Advance the simulated clock past 300 seconds while it plays. The tab must stay loaded.
2. Pause through `pauseAllMediaPlayback`. The tab must stay loaded for 59 seconds after pausing and become eligible at 61 seconds, or stay loaded for YouTube in phase 1.
3. Suspend through the site card. The tab must keep the `suspended` state and the same timing.

PiP and element fullscreen need a user gesture, so check them by hand: start PiP on a local video, switch tabs, wait more than six minutes on an accelerated clock, and confirm the PiP window keeps playing and the tab stays loaded.

### Open questions

- Should a paused YouTube tab ever be unloaded during a study session, or should it stay pinned?
- Should background audio from a non-YouTube page be allowed to start when it was not playing before the tab was hidden?

---

## CG05 · Recovering windows, groups and selection after interrupted saves and crashes

### Chrome behavior (observed)

- **Startup setting.** "Continue where you left off" reopens the previous pages, and sign-in cookies are kept [S6].
- **Per-tab history.** Each tab persists its navigation entries, including scroll and form state in `PageState`, so tabs can be restored after a restart [S7].
- **Saving.** `SessionService` queues commands for tabs, windows, groups and closing, and writes them 2.5 seconds after a change (`kSaveDelay`) [S8][S10]. A rebuild writes a fresh snapshot file after write errors and after history deletion. A reader keeps every command up to a truncated last chunk [S9].
- **Crash marker.** The exit type is set to `Crashed` at launch and to `Normal` on a clean exit. After a crash, session saving stays off until the user acknowledges the crash, so the crashed session is not overwritten [S12]. ⚠ The text of the restore bubble was not read, because its source path returned 404.
- **Restoring background tabs.** Restored background tabs are loaded gradually [S11]:
  - Up to 20 tabs are loaded (`kMaxTabsToLoad`), but at least 4 (`kMinTabsToLoad`).
  - Loading pauses below 150 MB of free memory (`kDesiredAmountOfFreeMemoryMb`) and stops under moderate memory pressure.
  - Tabs unused for 30 days are skipped (`kMaxTimeSinceLastUseToLoad`).
  - One tab loads at a time per two CPU cores, between 1 and 4.
  - Tabs that communicate in the background and recently used tabs go first.
  - The selected tab loads through the normal path.

### Project evidence (observed)

- **Manual saving.** File → Save Tab Session saves on demand. It first saves PDF positions, then writes addresses, titles, groups and selection to encrypted `windows.enc` ([macos.rs:318](../app/src/macos.rs#L318), [services.rs:233](../app/src/services.rs#L233)).
- **One unfinished tab blocks the save.** If any tab is still navigating, the whole save fails.
- **Atomic writes.** `RecoveryStore::write` writes a private temporary file, syncs it, renames it and syncs the directory. A crash before the rename keeps the previous file ([recovery lib.rs:300](../crates/recovery/src/lib.rs#L300), [README](../crates/recovery/README.md)). The tests cover partial writes, tampering and missing keys ([recovery/tests/recovery.rs](../crates/recovery/tests/recovery.rs)).
- **Lazy restore.** Restore Saved Tabs adds windows with fresh IDs and loads only each window's selected tab. Other tabs stay `Unloaded` until selected ([tabs/src/lib.rs:624](../crates/tabs/src/lib.rs#L624)).
- **Not covered.** There is no automatic saving, no crash marker and no restore prompt. Back and forward lists and drafts are not restored. PDF positions are shared per URL (CG02). `NavigationState` with back and forward lists exists in the recovery crate but is used only for passive-page checkpoints.

### Gaps

1. **Crashes.** A crash loses everything since the last manual save, possibly the whole session.
2. **Mid-navigation tabs.** One tab that is still navigating makes the whole save fail.
3. **No restore offer** after an unclean exit, and nothing protects the last good session from being overwritten by a new, empty one.
4. **No back and forward history.** Public WebKit can restore it only through the opaque `interactionState` (macOS 12+) [S25].

### Proposed implementation path

1. **Automatic snapshots (B, F).** On every window effect, schedule a `windows.enc` write 2.5 seconds later, matching Chrome's `kSaveDelay` [S8]. Flush on quit from `applicationShouldTerminate` [S34]. Rewriting the whole file stays cheap at this size: ⚠ about 300 bytes per tab before encryption, estimated, not measured. Switch to an append log only if measurements demand it.
2. **Tolerate unfinished tabs (B, F).** For a tab that is still navigating, store its last committed URL and title instead of failing the save.
3. **Clean-exit marker and two generations (F, app).**
   - At launch, write `running` with a timestamp. Write `clean` after the final flush on quit.
   - Keep `windows.enc` (current) and `windows.prev.enc` (the last session).
   - On a launch after an unclean exit, rotate the files without writing, then show "Restore N windows from <time>?".
   - Keep automatic saving off until the user answers, as Chrome does [S12], so a fresh empty window cannot overwrite the crashed session.
4. **Keep restore lazy (B).** Keep loading only each window's selected tab, as now. Unselected tabs reload when clicked. This is stricter than Chrome's 4–20 background loads [S11] and matches the memory goal. Show "Not loaded" in the tab strip so the slower first click makes sense.
5. **Report what was not recovered (A, F).** After restoring, list tabs that had opted-in drafts newer than the snapshot. Point to Review Draft, or say what could not be recovered.
6. **Back and forward history, deferred (C, F).** Consider storing `interactionState` encrypted, only for tabs that are unloaded or included in a snapshot. ⚠ Apple documents it as an opaque object without describing its contents or size [S25]. It may contain form data, so measure its size and treat it as sensitive before adopting it. Otherwise restore the current URL only, as today.

### Trade-offs

- **Memory.** Lazy restore keeps start-up memory to one web or PDF view per window. The cost is a full load on first selection.
- **Disk.** Two small encrypted files.
- **Privacy.** Automatic snapshots write full URLs more often. They are already encrypted with the Keychain key. Respect history clearing by rebuilding snapshots without cleared URLs, as Chrome rebuilds after history deletion [S8].

### Acceptance check (proposed)

Add a test-only fault hook, an environment variable read only in smoke mode, that pauses `RecoveryStore::write` between `sync_all` and `rename`.

1. In an isolated profile, open two windows with three groups (one collapsed) and different selected tabs.
2. Wait 3 seconds, then make a structural change so a write pauses at the hook.
3. Send `kill -9` to the process.
4. Relaunch. The app must offer the restore prompt.
5. Accept. Window order, group membership, names, colours and collapsed state, and selection must match the state before the interrupted change.
6. Diagnostics must report loaded tabs equal to the number of windows.
7. Repeat with the kill after the rename. The newer state must be restored.

### Open questions

- Should crash restore replace the current windows or add to them? Manual restore adds to them today.
- Should an unloaded tab's last scroll point be stored in the snapshot to reduce reload cost when it is first selected?

---

## Proposed comparison against Chrome

**Workload.** Five generated 60-page local PDFs, three chat tabs in one window and one YouTube watch page, as in the [earlier studies](../crates/benchmarks/web-idle-study.md) on the same 24 GiB Mac.

**Setup.**

- Each browser uses a fresh disposable profile. Chrome runs without extensions.
- Run Chrome twice per trial set: with Memory Saver Balanced, and with Memory Saver off. Record the effective setting. Chrome protects PDF tabs (`kPdf`) [S2], so expect Chrome to discard none of the five PDFs. Report that as a behavior difference, not a measurement error.
- Do three paired trials and alternate which browser starts first.

### Memory

- Measure the grouped footprint with macOS `footprint` over the app and its WebKit helpers, and over Chrome and its descendants, as in [study-pilot.md](../crates/benchmarks/study-pilot.md).
- Sample in these windows:
  - settled (60–90 s);
  - before the deadline (290–300 s);
  - after the deadline (320–335 s);
  - ten minutes idle (600–620 s);
  - after revisiting every tab.
- Report the median of each window and peaks. Separately, report the YouTube process and the host process with PDFKit.

### Revisit latency

- Our browser: record `Measurement::Reload { until_interactive }` (already in [contracts](../crates/contracts/src/services.rs)) from the select command to the restored PDF page, or to `didFinishNavigation` plus restored scroll for web pages.
- Chrome: use the automation pipe to time from activation to `load` plus the first animation frame, and record `document.wasDiscarded` [S5].
- Both: use screen-recording frame differences as a method that does not depend on either engine.
- Report kept-alive and reloaded tabs separately.

### Data-loss checks

Run all checks in every trial.

- PDF page, point and zoom for each tab, including two tabs of one file (CG02).
- Draft text present after closing the tab within 100 ms and after `kill -9` (CG03). No submission events.
- A streaming response still running after switching tabs for six minutes. Checked live only.
- Video `currentTime` keeps advancing while in the background. Audio is not interrupted. PiP survives (CG04).
- After `kill -9`: windows, groups, selection and the number of loaded tabs (CG05).

### What can be simulated offline and what needs live validation

| Item | Offline (local fixtures, accelerated clock, isolated profile) | Live validation needed |
| --- | --- | --- |
| PDF unloading, per-tab positions, file changes | Fully: generated PDFs, `simulate-idle`, atomic replacement and moves | None |
| Idle signals: audio, grace period, downloads | Local `<audio>`, a `WKURLSchemeHandler` throttled download, activity bridge events | Real sites' download flows |
| Draft capture, account generation, no submission | `chatgpt.com/c/offline-test` fixture with synthetic `input` events and cookie changes | The real signed-in editor's selector and behavior, the stop button during a real response, account switching with a dedicated test account |
| YouTube playback, PiP, fullscreen | Local video for playback and pause timing. PiP and fullscreen need a manual gesture. | Signed-in and signed-out YouTube, ads, continuous playback for more than ten minutes, YouTube's PiP API path |
| Crash and interrupted save | `kill -9` plus the write fault hook | Real power loss, which cannot be automated, and Keychain prompts on a fresh install |
| Memory comparison | Only rough. Fixtures do not represent real site memory. | Paired runs against live sites, as above |
| Chrome behavior | No | All Chrome measurements, Memory Saver's effective setting and whether Chrome reloads PDF tabs |

**Pass criteria (proposed).**

- No data-loss check fails in any trial.
- Our median grouped footprint is lower than Chrome's in every phase, with the margin above the spread between trials.
- Report revisit latency for PDFs released by our browser next to Chrome's figures for PDFs it kept loaded. That way the memory saving is weighed against the reload cost.

---

## Limitations

- Chromium sources are `main` as of 2026-12-20, not a pinned stable release. Several Chromium files could not be read: `tab_loader.cc` and `session_crashed_bubble.cc` returned 404, and `session_constants.h` and `session_service_base.cc` were not fetched. The parts of `session_restore.cc` and the Page Lifecycle guide beyond the fetch limit came from summaries.
- Apple documentation was read through its public JSON. The `PDFView.go(to:)` page, PDFView notification pages and the `ProcessInfo.disableSuddenTermination` page returned 404 at the slugs tried. These APIs are not central to any recommendation.
- No code was run for this report. All acceptance checks are proposals. The repository checks were run only to confirm this report does not affect the build.
- Statements marked ⚠ need verification before implementation.

## Sources

All sources were checked 2026-12-20. Chromium paths are at `refs/heads/main`.

| # | Source |
| --- | --- |
| S1 | [Chrome Help · Memory Saver and performance settings](https://support.google.com/chrome/answer/12929150?hl=en) |
| S2 | [Chromium `discard_eligibility_policy.cc`](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/chrome/browser/performance_manager/policies/discard_eligibility_policy.cc) |
| S3 | [Chromium `discard_eligibility_policy.h`](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/chrome/browser/performance_manager/policies/discard_eligibility_policy.h) |
| S4 | [Chromium `cannot_discard_reason.h`](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/chrome/browser/performance_manager/policies/cannot_discard_reason.h) |
| S5 | [Chrome for Developers · Page Lifecycle API](https://developer.chrome.com/docs/web-platform/page-lifecycle-api) |
| S6 | [Chrome Help · Choose your startup page](https://support.google.com/chrome/answer/95314?hl=en) |
| S7 | [Chromium docs · Session history](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/docs/session_history.md) |
| S8 | [Chromium `command_storage_manager.cc`](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/components/sessions/core/command_storage_manager.cc) |
| S9 | [Chromium `command_storage_backend.cc`](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/components/sessions/core/command_storage_backend.cc) |
| S10 | [Chromium `session_service.cc`](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/chrome/browser/sessions/session_service.cc) |
| S11 | [Chromium `background_tab_loading_policy.h`](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/chrome/browser/performance_manager/policies/background_tab_loading_policy.h) and [`.cc`](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/chrome/browser/performance_manager/policies/background_tab_loading_policy.cc) |
| S12 | [Chromium `exit_type_service.cc`](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/chrome/browser/sessions/exit_type_service.cc) |
| S13 | [Chrome Help · Manage PDFs (desktop)](https://support.google.com/chrome/answer/16215622?hl=en&co=GENIE.Platform%3DDesktop) |
| S14 | [Chromium PDF `open_pdf_params_parser.ts`](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/chrome/browser/resources/pdf/open_pdf_params_parser.ts) |
| S15 | [Chromium PDF `viewport.ts`](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/chrome/browser/resources/pdf/viewport.ts) |
| S16 | [Chromium PDF `pdf_viewer.ts`](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/chrome/browser/resources/pdf/pdf_viewer.ts) |
| S17 | [Blink `form_controller.cc`](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/third_party/blink/renderer/core/html/forms/form_controller.cc) |
| S18 | [HTML Standard · Session history entries (persisted user state)](https://html.spec.whatwg.org/multipage/browsing-the-web.html) and [Autofill](https://html.spec.whatwg.org/multipage/form-control-infrastructure.html) |
| S19 | [Apple · `requestMediaPlaybackState(completionHandler:)`](https://developer.apple.com/documentation/webkit/wkwebview/requestmediaplaybackstate(completionhandler:)) |
| S20 | [Apple · `WKMediaPlaybackState`](https://developer.apple.com/documentation/webkit/wkmediaplaybackstate) |
| S21 | [Apple · `setAllMediaPlaybackSuspended(_:completionHandler:)`](https://developer.apple.com/documentation/webkit/wkwebview/setallmediaplaybacksuspended(_:completionhandler:)) |
| S22 | [Apple · `closeAllMediaPresentations(completionHandler:)`](https://developer.apple.com/documentation/webkit/wkwebview/closeallmediapresentations(completionhandler:)) |
| S23 | [Apple · `cameraCaptureState`](https://developer.apple.com/documentation/webkit/wkwebview/cameracapturestate) and [`WKMediaCaptureState`](https://developer.apple.com/documentation/webkit/wkmediacapturestate) |
| S24 | [Apple · `fullscreenState`](https://developer.apple.com/documentation/webkit/wkwebview/fullscreenstate-swift.property) and [`WKWebView.FullscreenState`](https://developer.apple.com/documentation/webkit/wkwebview/fullscreenstate-swift.enum) |
| S25 | [Apple · `interactionState`](https://developer.apple.com/documentation/webkit/wkwebview/interactionstate) |
| S26 | [Apple · `WKDownload`](https://developer.apple.com/documentation/webkit/wkdownload), [`webView(_:navigationAction:didBecome:)`](https://developer.apple.com/documentation/webkit/wknavigationdelegate/webview(_:navigationaction:didbecome:)), [`webView(_:navigationResponse:didBecome:)`](https://developer.apple.com/documentation/webkit/wknavigationdelegate/webview(_:navigationresponse:didbecome:)) and [media capture permission delegate](https://developer.apple.com/documentation/webkit/wkuidelegate/webview(_:requestmediacapturepermissionfor:initiatedbyframe:type:decisionhandler:)) |
| S27 | [Apple · `webViewWebContentProcessDidTerminate(_:)`](https://developer.apple.com/documentation/webkit/wknavigationdelegate/webviewwebcontentprocessdidterminate(_:)) |
| S28 | [Apple · `allowsPictureInPictureMediaPlayback`](https://developer.apple.com/documentation/webkit/wkwebviewconfiguration/allowspictureinpicturemediaplayback) |
| S29 | [Apple · `PDFView.currentDestination`](https://developer.apple.com/documentation/pdfkit/pdfview/currentdestination) and [`PDFDocument.documentURL`](https://developer.apple.com/documentation/pdfkit/pdfdocument/documenturl) |
| S30 | [Apple · `URL.bookmarkData(options:includingResourceValuesForKeys:relativeTo:)`](https://developer.apple.com/documentation/foundation/url/bookmarkdata(options:includingresourcevaluesforkeys:relativeto:)) |
| S31 | [Apple · `URLResourceKey.fileResourceIdentifierKey`](https://developer.apple.com/documentation/foundation/urlresourcekey/fileresourceidentifierkey) |
| S32 | [Apple · `NSFilePresenter`](https://developer.apple.com/documentation/foundation/nsfilepresenter) and [`presentedItemDidMove(to:)`](https://developer.apple.com/documentation/foundation/nsfilepresenter/presenteditemdidmove(to:)) |
| S33 | [Apple · `DispatchSource.makeMemoryPressureSource`](https://developer.apple.com/documentation/dispatch/dispatchsource/makememorypressuresource(eventmask:queue:)) and [`MemoryPressureEvent`](https://developer.apple.com/documentation/dispatch/dispatchsource/memorypressureevent) |
| S34 | [Apple · `applicationShouldTerminate(_:)`](https://developer.apple.com/documentation/appkit/nsapplicationdelegate/applicationshouldterminate(_:)) |
| S35 | [Apple · `ProcessInfo.disableAutomaticTermination(_:)`](https://developer.apple.com/documentation/foundation/processinfo/disableautomatictermination(_:)) |
| S36 | [MDN browser-compat-data · `HTMLVideoElement`](https://github.com/mdn/browser-compat-data/blob/main/api/HTMLVideoElement.json) (Safari `requestPictureInPicture` 13.1) |
| S37 | [MDN browser-compat-data · `MediaSession`](https://github.com/mdn/browser-compat-data/blob/main/api/MediaSession.json) (Safari 15) |
| S38 | [Apple · `pauseAllMediaPlayback(completionHandler:)`](https://developer.apple.com/documentation/webkit/wkwebview/pauseallmediaplayback(completionhandler:)) |

S29 and S33 support background API choices: PDF capture uses `currentDestination` and `documentURL` [S29], and macOS reports normal, warning and critical memory pressure [S33]. They are listed for whoever implements this, though no proposal above depends on memory-pressure events. ⚠ A memory-pressure trigger that releases eligible tabs before five minutes is a possible follow-up that this report does not evaluate.
