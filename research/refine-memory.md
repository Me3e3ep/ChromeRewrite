# Memory and performance refinements

Audited `origin/main` at `88c2120` on 2026-12-22. This pass changed no production code. The measurement kit (sources, fixture generators and raw outputs) is in the shared notes folder under `refine-memory/`. The measurement scratch builds live outside the repository.

**How to read this.** Each finding is labelled with how it was established:

- **Measured**: a command ran and produced the numbers quoted. Raw output is in `refine-memory/raw/`.
- **Code-reading**: shown by the code path, not run.
- **Estimate**: derived from measured numbers plus an assumption. The assumption is stated.

Severity reflects the expected saving: **High** is tens of MiB or more per tab or window. **Medium** is a visible latency or CPU cost. **Low** is small or rare. **Info** is a checked hypothesis that needs no change.

This report builds on [study-gaps](https://github.com/Me3e3ep/ChromeRewrite/blob/claude/study-gaps/research/study-gaps.md) (CG01–CG05) and does not repeat its safety signals, draft capture or session-restore proposals. Where a finding overlaps [refine-robustness.md](refine-robustness.md), it says so and adds the measurements.

## Top 10, ranked by saving versus effort

| Rank | ID | Sev | Finding | Expected gain | Effort | Evidence | Owner |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | [M1](#m1) | High | Interactive PDFs, PDFs with a selection and PDFs whose position save failed never park, so they keep their rendering surfaces indefinitely | 28 MiB per hidden form PDF. Up to 53 MiB per hidden 60-page PDF | S | Measured | app `Browser.m`, `macos.rs` |
| 2 | [M3](#m3) | High | The selected tab of a minimized window or a hidden app stays fully resident | 52–78 MiB per minimized window or hidden app (synthetic image page) | S–M | Measured | app `Browser.m` |
| 3 | [M5](#m5) | Medium | Every switch away from a PDF rewrites `live.enc` with two full fsyncs on the main thread, and the file never shrinks | 8 ms per switch today. 41 ms at 10,000 saved files | S | Measured | F `recovery`, app `services.rs` |
| 4 | [M4](#m4) | Medium | Every engine report rebuilds every window's tab strip from scratch (confirms R8) | About 15 ms per update at 100 tabs now. Estimated 5 ms, and none for windows that did not change | M | Measured | app `macos.rs`, A `shell` |
| 5 | [M2](#m2) | High | There is no response to macOS memory pressure | All eligible tabs released at once under pressure instead of after 5 minutes. Basis for M3 and M6 | M | Code-reading | app, G `memory` |
| 6 | [M7](#m7) | Low | Startup waits in 50 ms slices for a rule list that compiles in 1–2 ms | 50–60 ms per launch | XS | Measured | app `Browser.m` |
| 7 | [M8](#m8) | Medium | Parked scanned and very long PDFs keep 8–30 MiB until the 5-minute deadline. Releasing a parked small PDF frees almost nothing | 8–30 MiB per scanned or long PDF, about 4 minutes sooner | S | Measured | G `memory`, app |
| 8 | [M6](#m6) | High | No real web tab ever qualifies for unloading. Hidden web tabs keep 10–263 MiB (synthetic) and 107–586 MiB (study) | 10–586 MiB per hidden web tab | L | Measured | C, G, app |
| 9 | [M9](#m9) | Low | The 2 s backup timer and 5 s idle timer run all the time, including when nothing needs them | About 2 host wakeups per second | XS | Measured | app `Browser.m` |
| 10 | [M10](#m10) | Low | History never expires. A History search that matches nothing takes 88 ms per keystroke at 200,000 visits (extends R15) | A bounded database and responsive search | S | Measured | E `library` |

**Counts.** High 4 (M1, M2, M3, M6). Medium 3 (M4, M5, M8). Low 5 (M7, M9, M10, M11, M12). Info 7 (I1–I7). That makes 19 findings. By evidence: measured 16 (M1, M3–M11, I1–I6; M4's gain and M11's leak check are partly estimate and code-reading), code-reading 2 (M2, I7), estimate 1 (M12).

---

## What one tab costs

Measured with the scratch harness, which mirrors `page_open`, `pdf_park` and `page_close` in [Browser.m](../app/native/Browser.m). Values are physical footprint from `proc_pid_rusage`, cross-checked with `footprint`. Mac14,2, Apple M2, 24 GiB, macOS 14.8.3. The harness uses a non-persistent WebKit store. The app uses the default store.

| Tab | Visible | Hidden (view detached) | Unloaded |
| --- | ---: | ---: | ---: |
| Light article, 43 KB HTML | 45 MiB WebContent, of which 36 MiB is IOSurface | 10.4–10.7 MiB | 0. The process exits within 30 ms |
| Heavy synthetic page: 40k DOM nodes, 40/80/120 MB JS heap, 3000² canvas | 261 / 303 / 344 MiB | 181 / 223 / 263 at +5 s. 154 / 221 / 235 at +125 s | 0 |
| 24-image page | 80–99 MiB. 140 MiB after reattaching | 45 MiB at +5 s. 10.4 MiB at +30 s | 0 |
| The same image page, selected in a **minimized** window | 88 MiB at +10 s and +40 s | – | – |
| The same page, selected while the **app is hidden** | 62.5 MiB at +30 s | – | – |
| 60-page text PDF (host process) | Shown at 125%: 25 MiB of IOSurface per view | Kept: about 53 MiB each. Parked: about 3.5 MiB each | About 3.6 MiB each. No difference from parked |
| 1,500-page text PDF (host total) | 67–80 MiB | Kept 112 MiB. Parked 43 MiB | 33–35 MiB |
| 40-page scanned PDF, 12 pages viewed (host total) | 157 MiB | Kept 161 MiB. Parked 85 MiB | 51–55 MiB |
| PDF with one filled form field (host total) | 42 MiB | Kept 58 MiB. Parked 30 MiB | – |
| Shared once: WebKit GPU and Networking processes | 19–31 MiB and 5–7 MiB | | |

Points that matter for the policy:

- Every loaded web tab costs a whole WebContent process, at least 10.4 MiB even when hidden and idle. WebKit gave each `WKWebView` its own process in every run. GPU and Networking are shared.
- Detaching a view already releases most rendering memory. WebKit dropped the image page from 99 to 10.4 MiB within 30 seconds. Over two minutes it trimmed the heavy pages only slightly, by 0 to 27 MiB each.
- For PDFs, **parking is where the saving is**. Five 60-page PDFs used 294 MiB when kept, 28 MiB when parked and 29 MiB when released (`raw/pdf-*.txt`). This matches the 304 → 16 MiB IOSurface drop in [study-followup.md](../crates/benchmarks/study-followup.md).
- Detaching a `PDFView` without parking *raises* the footprint by about 30 MiB at first (`raw/large.txt`). The cause was not found.

**Revisit latency (measured, local fixtures).** These are local times, with no network.

| Case | Time |
| --- | --- |
| Kept PDF reattached | 0.2–2 ms |
| Parked PDF restored | 1.6–6.6 ms |
| Released PDF reopened with a new `PDFDocument` and view, page 15 at 125% | 4–23 ms |
| Web view reattached | 0.5 ms |
| New web view, light page | 60–90 ms |
| New web view, heavy page | 140–167 ms |
| First web view after launch (GPU, Networking and WebContent cold) | 206 ms |

Real sites add network time to the web cases.

---

## Findings

### <a id="m1"></a>M1 · Interactive and unsaved PDFs never park · High · Measured

**Evidence.**

- `pdf_park` returns early when the document is not passive (forms, non-link annotations, encrypted), when there is a selection, or when the file changed ([Browser.m:389–398](../app/native/Browser.m#L389)).
- It is only called after `save_pdf` succeeds ([macos.rs:127–137](../app/src/macos.rs#L127)). If the Keychain or `live.enc` fails (R3, R6 in refine-robustness), no PDF parks.
- Such a tab stays detached with the document attached forever, because `pdf_eligible` uses the same passive check ([Browser.m:369–387](../app/native/Browser.m#L369)).
- Parking keeps the `PDFDocument` object, so in-memory edits survive. `formpark2.m` filled a widget, detached the view, set `pdf.document = nil`, then reattached the view:
  - The footprint went 58 → 30 MiB. IOSurface went from 7 surfaces (20 MB) to 2 (8 MB).
  - The field still read `"unsaved synthetic answer"`, on the same annotation object.
  - The selection was lost.
- For plain 60-page PDFs, kept versus parked is 53 versus 3.5 MiB per document (`raw/pdf-keep.txt`, `raw/pdf-park.txt`).

**Expected gain.** 28 MiB per hidden form or annotated PDF in the synthetic test. Up to about 50 MiB per hidden PDF that today cannot park because of a selection or a failed position save. Worksheets and annotated readings are common in study sessions.

**Risks to work in progress.**

- Form edits are safe, because the document object is kept. Nothing is written or released.
- End field editing first, because an active widget editor holds uncommitted text. Make the window's first responder resign before parking.
- Without care, the selection is lost. Store the selection's pages and ranges with `PDFSelection` page and range accessors, and restore them on return. Alternatively, keep today's selection veto and park everything else.
- Release (unloading) must keep today's passive-only rule. This change is about parking only.

**Minimal change.**

1. Split the guard in `pdf_park`. Parking needs only `attachedPDF`, no running Find and an ended field edit. Release keeps `passivePage`.
2. For a non-passive document, save the reading position in memory (`Browser.positions`) and let `pdf_restore` use it.
3. Park even when `save_pdf` fails, using the in-memory position. The durable save matters only for release and restart.

**Reproduce.** Run `refine-memory/src/formpark2.m` with `<fixtures> 1` and with `<fixtures> 0`. As a smoke-test extension, open the form PDF already used by the PDF form protection stage, switch away and assert that the view's `document` is nil while the tab stays loaded. Then switch back and assert the field value.

**Owner.** app (`Browser.m`, `macos.rs`), with C for the PDFKit behaviour.

---

### <a id="m3"></a>M3 · Minimized windows and a hidden app keep the selected tab fully resident · High · Measured

**Evidence.**

- The idle policy treats each window's selected tab as visible ([services.rs:428](../app/src/services.rs#L428)). This matches Chrome's `kActiveTab` [C3], so such a tab is never a candidate.
- Its view also stays attached, so WebKit keeps its tiles and decoded images. In `raw/occlusion.txt`:
  - Image page, visible: 80 MiB.
  - The same page, window minimized: 88 MiB at +10 s and at +40 s.
  - App hidden: 62.5 MiB at +30 s.
  - Detached: 10.4 MiB.
- A minimized PDF tab dropped only from 55 to 49 MiB on its own, and parking it added nothing measurable.
- The browser registers no miniaturize, occlusion or hide notifications (`grep` found none in `app/` or `crates/shell`).

**Expected gain.** 52–78 MiB per minimized window or hidden app with a web tab selected, from the synthetic page. Heavier real pages will differ. CPU is already throttled in both states (I1).

**Risks to playback and work in progress.**

- Detaching affects media and capture. Skip the detach when the page is playing, capturing camera or microphone, in element fullscreen, in picture-in-picture or downloading. Use the same flags as `page_activity` ([Browser.m:422](../app/native/Browser.m#L422)) plus CG04's fullscreen and PiP signals.
- ⚠ Whether WebKit keeps audio playing in a detached view was not tested. Keep the media skip until it is.
- Detaching is reversible and keeps the page and its DOM. Forms and drafts are unaffected.
- The Dock thumbnail is captured at minimize, so detaching afterwards does not change it.

**Minimal change.**

1. Observe `NSWindowDidMiniaturizeNotification` and `NSApplicationDidHideNotification`.
2. If the selected page is a `WKWebView` with no activity, remove it from `shell.content`. Park passive PDFs.
3. Reattach on `NSWindowWillDeminiaturizeNotification` and `NSApplicationWillUnhideNotification`, through the same code path as `present_window`.
4. Bump `page.generation` so outstanding probes are invalidated, as `present_window` already does.

No change to the idle policy. The tab stays protected from unloading, as in Chrome.

**Reproduce.** Run `harness occlusion <fixtures> http://127.0.0.1:8765/`. Add a smoke step that miniaturizes the window and asserts the web view's `superview` is nil, then deminiaturizes and asserts the view is back with the same back/forward list.

**Owner.** app (`Browser.m`), with A for window notifications if preferred.

---

### <a id="m5"></a>M5 · Switching away from a PDF fsyncs `live.enc` twice on the main thread · Medium · Measured

**Evidence.**

- `dispatch` calls `save_positions(previous, true)` on every command ([macos.rs:299–315](../app/src/macos.rs#L299)). It saves the outgoing PDF's position through `save_pdf` ([macos.rs:130](../app/src/macos.rs#L130)).
- `save_reading` reads, decrypts and parses the whole `live.enc`. It skips the write only if the position is unchanged ([recovery/src/lib.rs:418–428](../crates/recovery/src/lib.rs#L418)).
- `write` re-encrypts, calls `sync_all` on the file and again on the directory ([recovery/src/lib.rs:356–410](../crates/recovery/src/lib.rs#L356)). On macOS, Rust's `sync_all` issues `F_FULLFSYNC`.
- `reading` holds one entry per file URL ever opened and is never pruned. Drafts and stale web checkpoints (R7) share the file.
- `livebench` (`raw/livebench.txt`):

| Saved PDF files | `live.enc` size | `save_reading` | `reading` |
| ---: | ---: | ---: | ---: |
| 10 | 1.8 KB | 7.8 ms | 0.18 ms |
| 100 | 17 KB | 8.5 ms | 0.37 ms |
| 1,000 | 173 KB | 11.4 ms | 2.1 ms |
| 10,000 | 1.7 MB | 41.4 ms | 16.3 ms |

**Expected gain.** 8 ms off every switch away from a moved PDF today, before the new tab renders. That is half a 60 Hz frame. Growth is bounded.

**Risks.**

- A crash could lose up to the debounce interval of reading-position changes.
- Release stays fail-closed if the durable save and read-back still happen right before release, as in `sweep` today ([macos.rs:186–193](../app/src/macos.rs#L186)).

**Minimal change.**

1. On switch-away, update only `Browser.positions` in memory. It already holds the position, and `pdf_park` can use it.
2. Schedule one durable `save_reading` 2.5 s later, matching Chrome's session `kSaveDelay` (CG05).
3. Flush synchronously before a release and in `applicationWillTerminate` ([Browser.m:1344](../app/native/Browser.m#L1344)).
4. In `recovery`, cap `reading` at about 500 entries, evicting the least recently saved. Drop entries whose file no longer exists when they are next read.

**Reproduce.** Copy `refine-memory/src/livebench_*` into an empty folder and run it with `cargo run --release`. It uses a path dependency on `crates/recovery` and a fixed test key.

**Owner.** F `recovery` (pruning), app `macos.rs` and `services.rs` (debounce).

---

### <a id="m4"></a>M4 · Each engine report rebuilds every tab strip · Medium · Measured (gain estimated)

This confirms refine-robustness **R8** with numbers.

**Evidence.**

- `report` calls `app.render()` after every committed URL or title event ([macos.rs:633–641](../app/src/macos.rs#L633)). `Engine::committed` always returns an event ([engine/src/lib.rs:188](../crates/engine/src/lib.rs#L188)).
- `render` clones all window snapshots and calls `present_window` for **every** window ([macos.rs:264–296](../app/src/macos.rs#L264)).
- `apply:` then calls `rebuild`, which removes every tab and group button and allocates new ones ([Shell.m:1092–1150](../crates/shell/native/Shell.m#L1092)). It then relays out the bookmark bar ([Shell.m:1251](../crates/shell/native/Shell.m#L1251), [1350](../crates/shell/native/Shell.m#L1350)).
- Tab strip timing from `strip.m`, with a title-only change of one background tab and groups every 10 tabs (`raw/strip.txt`):

| Tabs | `apply:` plus layout | Strip draw |
| ---: | ---: | ---: |
| 10 | 2.4 ms | 3.0 ms |
| 50 | 7.8 ms | 3.4 ms |
| 100 | 14.7 ms | 5.6 ms |
| 200 | 29.6 ms | 10.1 ms |

- `sample` attributes 541 of 838 `apply:` samples (65%) to `-[NSButton initWithFrame:]` inside `rebuild`.
- Compiling Shell.m at `-O2` instead of the `-O0` that [app/build.rs](../app/build.rs) uses changed nothing (I3).
- Background pages can trigger this every second. The detached timer fixture kept updating `document.title` once per second (`raw/web-marks.txt`), and each update reaches `report`.
- Side effect: `rebuild` calls `dismissHover`, so a background title change closes an open hover card.

**Expected gain (estimate).**

- Reusing buttons should remove most of the 65%: about 5 ms instead of 15 ms per update at 100 tabs.
- Skipping unchanged windows removes the cost for every other window entirely.
- One background tab ticking its title in a setup of 3 windows × 100 tabs costs about 60 ms of main-thread time per second today (6%). It would fall to about 0.5%.

**Risks.** None to data. Reusing views must keep the drag, animation-ghost and chip-visibility logic in `apply:` correct. The shell's native drag and layout fixtures cover that.

**Minimal change, in order of value.**

1. In `render`, remember the last `render_line` and selected load per window. Skip `present_window` when both are unchanged (Rust only).
2. Coalesce title-only reports per tab to one render per runloop turn or per 100 ms, as R8 proposes.
3. In `rebuild`, reuse `TabButton` and `GroupButton` instances keyed by tab and group ID. Update their title, site icon, colour and frame in place.

**Reproduce.** Build `refine-memory/src/strip.m` with `clang -fobjc-arc -fblocks -I crates/shell/native -framework AppKit strip.m -o strip` and run `./strip`. It prints the same lines as `raw/strip.txt`.

**Owner.** app `macos.rs` (steps 1 and 2), A `shell` (step 3).

---

### <a id="m2"></a>M2 · No response to memory pressure · High · Code-reading

**Evidence.**

- The app installs no `DISPATCH_SOURCE_TYPE_MEMORYPRESSURE` source and no `NSProcessInfo` thermal or low-power observers (`grep` found none).
- The only trigger for releasing memory is the fixed 300 s threshold ([memory/src/lib.rs:9](../crates/memory/src/lib.rs#L9)), checked every 5 s ([Browser.m:1281](../app/native/Browser.m#L1281)).
- CG01 lists memory pressure as an unevaluated follow-up.

**Chrome.** Urgent discarding starts at critical pressure. On macOS it discards one tab per event, then one more every 5 s while pressure is sustained (`urgent_page_discarding_policy.cc`) [C4]. Urgent discards ignore some proactive-only protections, such as notifications and background title updates (CG01).

**Expected gain.** Under pressure, everything that is already eligible is released at once instead of up to 5 minutes later. That includes parked PDFs, which hold 3.5–30 MiB each (M8), passive pages, and minimized-window views through M3. M6 can later extend the urgent class. This matters most on 8 GiB Macs. The 24 GiB test Mac rarely reaches pressure.

**Risks.** None beyond today's classes, if the same eligibility and checkpoint checks run. The only change is the waiting time.

**Minimal change.**

1. Add a main-queue memory-pressure dispatch source in `browser_run` that sends `pressure\twarn` or `pressure\tcritical`.
2. In `Services`, add an inherent `MemoryPolicy::candidates_after(now, threshold)`. No `contracts` change is needed, because `Services` owns a concrete `MemoryPolicy`.
3. On warn, sweep with a 60 s threshold.
4. On critical, sweep with a 10 s threshold, one release per event, and repeat every 5 s while the level stays critical, as Chrome does. Also apply M3 detaching to every minimized window.

**Reproduce.**

- Add a smoke-only `pressure` command, like `simulate-idle`, and assert that a PDF hidden for 61 simulated seconds is released on `pressure\twarn`.
- Do not use `memory_pressure -S` on a shared machine. It signals every process, including other browsers.

**Owner.** app (`Browser.m`, `macos.rs`, `services.rs`), G `memory`.

---

### <a id="m7"></a>M7 · Startup waits in 50 ms slices for the rule list · Low · Measured

**Evidence.**

- `browser_run` compiles the content rule list on every launch. It then waits with `runUntilDate:` for 0.05 s per loop ([Browser.m:1421–1431](../app/native/Browser.m#L1421)).
- `runUntilDate:` does not return when a source fires. `startup.m` replicates the loop (`raw/startup.txt`):
  - Compilation finished after 1.2–2.0 ms.
  - The loop returned after 53.5–60.2 ms.
  - With `runMode:beforeDate:` the loop returned after 1.2–2.7 ms.
- In `raw/rules.txt`, compiling took 12 ms the first time and under 1 ms later. A lookup took 0.1 ms.

**Expected gain.** 50–60 ms off every launch. A few more ms come from looking up the compiled list before compiling.

**Risks.** None.

**Minimal change.**

1. Replace the loop body with `[NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:deadline]`.
2. Call `lookUpContentRuleListForIdentifier:` first. Compile only if the lookup fails or the encoded rules changed. Store a hash next to the identifier, for example `starter-1-<hash>`.

**Reproduce.** `refine-memory/src/startup.m`.

**Owner.** app `Browser.m`, H `blocking` for the identifier.

---

### <a id="m8"></a>M8 · Release timing is the same for every PDF · Medium · Measured

**Evidence.**

- Releasing a parked PDF freed different amounts by document type (`raw/large.txt`, `raw/pdf-*.txt`):

| PDF | Freed by release after parking |
| --- | ---: |
| 60-page text | 0–1.3 MiB |
| 1,500-page text | 8–10 MiB |
| 40-page scanned, 12 pages viewed | 30–34 MiB |

- Reopening a released PDF took 4–23 ms, against 1.6–6.6 ms for a parked one.
- The policy uses a single 300 s threshold for everything ([memory/src/lib.rs:9](../crates/memory/src/lib.rs#L9)).

**Expected gain.** 8–30 MiB per scanned or long PDF, freed about 4 minutes sooner, at a revisit cost of about 10 ms. For ordinary text PDFs, releasing earlier gains nothing. The current threshold is fine for them.

**Risks.** None new. Release keeps every existing check: saved position, unchanged file, passive document.

**Minimal change.**

1. Let `MemoryPolicy` take a per-page threshold. For example, B passes a `release_after` hint on observe through an inherent method on the concrete type.
2. Set 60 s for parked PDFs whose `PDFDocument` holds images or has more than 500 pages. Detect image streams by checking each page's `/Resources /XObject` during the existing `passivePDF` walk, which costs 7 ms for 1,500 pages (I5).

**Reproduce.** `harness large <fixtures>`.

**Owner.** G `memory`, app `Browser.m`.

---

### <a id="m6"></a>M6 · Hidden web tabs are never unloaded in practice · High · Measured

**Evidence.**

- `passive.js` vetoes any page containing `script`, `canvas`, `svg`, `iframe` or a form control. It also vetoes after the first click or input ([passive.js](../app/native/passive.js)).
- `web_candidate` excludes ChatGPT, YouTube and Google ([services.rs:76](../app/src/services.rs#L76)).
- No study web tab qualified ([web-idle-study.md](../crates/benchmarks/web-idle-study.md)).
- Measured hidden costs: 10.4 MiB for a light page, 154–263 MiB for the heavy synthetic pages and 10.4 MiB for the image page after 30 s. The study measured about 107 MiB per signed-out ChatGPT page and 465–586 MiB for YouTube ([study-followup.md](../crates/benchmarks/study-followup.md)).
- A release really frees the memory. In a clean harness the heavy page's WebContent process (223 MiB) exited 20–30 ms after the last reference was dropped (`raw/release.txt`).

**Chrome.** Proactive Memory Saver discards wait much longer than our 5 minutes. `memory_saver_mode_policy.cc` uses 6, 4 and 2 hours for its conservative, medium and aggressive modes [C2]. ⚠ The mapping of those names to Moderate, Balanced and Maximum is an inference. Chrome does discard pages with scripts. It blocks discarding on form interaction, user edits, audio, PiP and the other `CannotDiscardReason` values (CG01).

**Expected gain.** 10–586 MiB per hidden web tab that becomes eligible. This is the largest remaining lever for the study workload, but it carries the most risk to work in progress.

**Risks.** Unsent text, streaming responses and playback. CG01, CG03 and CG04 define the signals required first.

**Minimal change (staged).**

1. Build CG01's signal ledger.
2. Add an "untouched page" class: hidden more than 5 minutes, no `beforeinput`, `input`, `change`, `paste` or `drop` ever, no editable focus, no media, no capture and no downloads. Scripts are allowed. ChatGPT, YouTube and Google stay excluded.
3. Enable it first **only for urgent releases under critical pressure** (M2). That limits exposure while the signals are validated.
4. Then consider the proactive threshold. Revisit costs 60–167 ms locally, plus the network.

**Reproduce.**

- Run `harness web <fixtures> http://127.0.0.1:8765/ <repo>` for per-tab costs.
- Run `harness release …` for process exit and revisit times.
- Extend the smoke loopback server with a scripted read-only page, and assert release under `simulate-idle` together with the CG01 vetoes.

**Owner.** C `engine` for the signals and probe, G `memory`, app.

---

### <a id="m9"></a>M9 · Always-on timers · Low · Measured

**Evidence.**

- The 2 s backup timer runs whether or not any backup is enabled. The 5 s timer runs even when no tab is hidden and when the app is hidden. Neither sets a tolerance ([Browser.m:1278–1285](../app/native/Browser.m#L1278)).
- `timers.m` replicates both timers under `[NSApp run]` with 9 web views (`raw/timers2.txt`):
  - Without timers, the host made 1.0 interrupt wakeups per second and used 0.015% CPU.
  - With them, 2.9–3.1 wakeups per second and 0.03% CPU.
  - With the app hidden, 3.9 wakeups per second.
  - Adding a tolerance alone did not reduce wakeups.
- The 5 s tick also sends one `requestMediaPlaybackState` IPC per attached view. That wakes the visible WebContent process, which was not measured. It also runs a Rust `sweep`, which clones every window snapshot.

**Expected gain.** About 2 host wakeups per second, plus one WebContent wakeup every 5 s per window. This is small, but it is free on battery.

**Risks.** None if the 5 s timer still runs while any loaded tab is hidden, so the deadline is still checked.

**Minimal change.**

- Create the 2 s timer only while some page has `backupChat` set. Invalidate it when the last backup stops. `Transfers.h` already does this for its 0.5 s timer ([Transfers.h:196–202](../app/native/Transfers.h#L196)).
- Skip `command(@"idle")` when no loaded tab is hidden.
- Give both timers a 10% tolerance.

**Reproduce.** `refine-memory/src/timers.m`, with variants 0 to 3.

**Owner.** app `Browser.m`.

---

### <a id="m10"></a>M10 · History grows without bound · Low · Measured

This extends refine-robustness **R15**.

**Evidence.**

- `visits` is never expired, and every committed navigation inserts a row ([library/src/lib.rs:97](../crates/library/src/lib.rs#L97)).
- History search uses `instr(lower(title), …)` over every row ([library/src/lib.rs:227](../crates/library/src/lib.rs#L227)). The library window calls it synchronously on the main thread for each search change.
- With a synthetic database of the same schema (`raw/history-sqlite.txt`):
  - The History menu's recent-25 query takes 0.04 ms at any size, using `visits_time`.
  - A search that matches nothing takes 3.5 ms at 10,000 visits and 88 ms at 200,000. The 200,000-visit file is 54 MB.

**Chrome.** Chrome keeps 90 days of history (Chrome Help, not re-checked in this pass).

**Expected gain.** Search stays under a frame, and the database stays bounded.

**Risks.** Expiry deletes old history. It must not touch bookmarks.

**Minimal change.**

1. At launch, run `DELETE FROM visits WHERE time_us < now - 90 days` in batches.
2. Debounce search by 150 ms.
3. Later, add an FTS5 table if search becomes the bottleneck.

**Reproduce.** Run `python3 -I refine-memory/src/history_bench.py` from an empty folder. It creates the schema from [library/src/lib.rs:66–71](../crates/library/src/lib.rs#L66) with synthetic rows.

**Owner.** E `library`.

---

### <a id="m11"></a>M11 · No guard that a released view really frees its process · Low · Measured and code-reading

**Evidence.**

- In the clean harness, dropping the last reference ended the WebContent process within 20–30 ms (`raw/release.txt`).
- In the first harness run, a single autoreleased reference at function scope kept three released heavy processes alive for over 40 s, at 154–235 MiB each (`raw/web-marks.txt`, marks after `RELEASE`).
- In the app, strong references are limited to `pages` and to the selected tab's `NavigationObserver` ([Browser.m:601–652](../app/native/Browser.m#L601)). `SiteInfo` and `TransferCenter` hold weak or weak-keyed references. Code reading found no leak.
- Nothing tests this, and a future strong reference would silently cancel every web-unload saving.

**Minimal change.** In the smoke test's passive-page unload stage, read the WebContent PID before release. Use `-[WKWebView _webProcessIdentifier]`, which is private, so smoke-only. Assert that the process has exited within 2 s after release.

**Owner.** app (smoke), C.

---

### <a id="m12"></a>M12 · The first web page after launch pays the WebKit cold start · Low · Estimate

**Evidence.**

- The first web view took 206 ms to `didFinishNavigation`. Later ones took 60–90 ms for the same local page (`raw/web-marks.txt`).
- Startup shows the native New Tab page, so no WebKit process exists until the first navigation.

**Proposal.** Do not prewarm at launch. It would cost about 40 MiB of GPU, Networking and WebContent processes for users who only read PDFs. If wanted, prewarm when the address field gains focus, by creating the tab's `WKWebView` early. ⚠ The saving on real sites is an estimate: about 120 ms, assuming the local difference carries over.

**Owner.** app.

---

### Info: checked hypotheses that need no change

- **I1 · Background JavaScript is already throttled (measured).**
  - The 16 ms timer and requestAnimationFrame fixture used 5.5–9.8% CPU and 75–80 wakeups per second when visible.
  - When detached it used 0.2% and 5–6 wakeups per second, in a window minimized 0.4% and with the app hidden 0.3% (`raw/web-marks.txt`).
  - This is roughly Chrome's basic one-second alignment for hidden pages.
  - Chrome also has intensive throttling: once per minute after 5 minutes hidden, 30 s silent and a timer chain of 5 or more [C5]. Energy Saver freezes eligible CPU-heavy background tabs on battery [C1]. WebKit offers no public API for either. Unloading (M6) is the only further lever.
- **I2 · Process model (measured).** Every `WKWebView` got its own WebContent process. One GPU process and one Networking process were shared. Creating a new `WKWebViewConfiguration` per tab ([Browser.m:325](../app/native/Browser.m#L325)) costs nothing extra: the store, rule list and user scripts are shared objects. ⚠ Apple's `WKProcessPool` page did not render for this pass. Whether multiple pools have any effect on macOS 12+ is unverified, and nothing here depends on it.
- **I3 · Native optimisation level (measured).** `app/build.rs` compiles Shell.m and Browser.m without `-O`. Rebuilding the strip benchmark at `-O2` changed nothing (`raw/strip.txt`). The time is spent inside AppKit.
- **I4 · Purging WebKit's memory cache (measured).** `removeDataOfTypes:[WKWebsiteDataTypeMemoryCache]` on a detached image page changed nothing (10.4 → 10.4 MiB). WebKit had already dropped the decoded images (`raw/images.txt`).
- **I5 · The PDF page-tree walk (measured).** `passivePDF` took 7.3 ms for 1,500 pages, once per load (`raw/large.txt`).
- **I6 · Leaks (measured).**
  - `leaks --atExit -- browser --smoke-test` reported 2 leaks totalling 64 bytes, both inside WebKit's `runJavaScriptInFrameInScriptWorld` reply path.
  - The physical footprint was 137 MiB at exit, with a peak of 274 MiB (`raw/leaks-summary.txt`).
  - The smoke run passed in 7.8 s with a 240 MB peak footprint (`raw/smoke-time.txt`).
- **I7 · Design note for refine-visual #3 (code-reading).** A loading throbber and an unloaded-tab cue add a `state` field to `render_line`. That makes `render` fire more often. Land M4 first. Draw the throbber with a `CALayer` animation on the one button, not by re-rendering the strip, and stop it when the window is minimized or occluded.

---

## Chrome comparison

All checked 2026-12-22. Chromium paths are at `refs/heads/main`.

| Topic | Chrome | ChromeRewrite today |
| --- | --- | --- |
| Proactive discard delay | 6, 4 or 2 hours hidden, by mode. No discard timer after 5 or 15 revisits [C2] | 5 minutes, for passive pages and read-only PDFs only |
| PDFs | Never proactively discarded (`kPdf`, CG01) | Parked at once, released after 5 minutes |
| Memory pressure | Critical pressure: one tab per event, plus one every 5 s while sustained, on macOS [C4] | None (M2) |
| Hidden selected tab | Protected (`kActiveTab`) [C3] | Protected, but the view stays attached and resident (M3) |
| Background timers | 1 s alignment. 1 per minute after 5 minutes hidden, 30 s silent and a chain of 5 or more [C5] | WebKit's own throttling: 0.2% CPU, 5–6 wakeups per second for a detached busy page (I1) |
| Energy Saver | When unplugged or on low battery: reduces background activity and freezes eligible CPU-heavy background tabs, not audio or calls [C1] | No equivalent. The host itself is quiet (M9) |
| Memory Saver UI | Moderate, Balanced and Maximum levels. Exclusions for audio and video, screen share, downloads, partly filled forms, pinned tabs and USB or Bluetooth [C1] | No user setting |

Chrome's memory was not measured in this pass. The paired Chrome numbers remain those in [web-idle-study.md](../crates/benchmarks/web-idle-study.md): 1,414.8 MiB settled median, against 1,130.1 MiB for ChromeRewrite.

## Method and commands

Machine: Mac14,2 (Apple M2), 24 GiB, macOS 14.8.3 (23J220). The build was `cargo build --locked --release -p browser` with `CARGO_TARGET_DIR` set to a scratch folder. It finished in 9.4 s on a warm cache. Fixtures are synthetic: generated PDFs and HTML served by `python3 -m http.server 8765 --bind 127.0.0.1`. No personal profile, Keychain item, real site or the user's Chrome was opened.

The real binary was run only in `--smoke-test` mode, which uses a temporary profile, a non-persistent WebKit store and a test key. Normal mode would open the default WebKit store and the login Keychain, so longer scenarios used `harness.m`, which reproduces the app's WebKit and PDFKit calls.

| Measurement | Command |
| --- | --- |
| Smoke time and peak | `/usr/bin/time -l target/release/browser --smoke-test` |
| Leaks | `MallocStackLogging=lite leaks --atExit -- target/release/browser --smoke-test` |
| Fixtures | `clang -fobjc-arc -framework AppKit -framework CoreGraphics -framework ImageIO mkfixtures.m -o mkfixtures && ./mkfixtures <fx>` and `python3 -I mkweb.py <fx>/web` |
| Harness | `clang -fobjc-arc -fblocks -framework AppKit -framework WebKit -framework PDFKit harness.m -o harness`, then `./harness <mode> <fx> [base-url] [repo]`. Modes: `rules`, `pdf keep\|park\|release`, `large`, `web`, `release`, `images`, `occlusion`, `timers` |
| Grouped check | `footprint -f bytes -p <host> -p <webkit pids>`, called by the harness at key marks |
| Tab strip | `strip.m` (see M4). CPU profile: `sample <pid> 3` |
| Timers | `timers.m` variants 0–3, each run alone for 60 s under `[NSApp run]` |
| Startup loop | `startup.m` |
| Form parking | `formpark2.m <fx> 1` and `formpark2.m <fx> 0` |
| `live.enc` scaling | `livebench`, a scratch crate with a path dependency on `crates/recovery` |
| History scaling | `history_bench.py`: Python `sqlite3` on the `visits` schema from `library/src/lib.rs` |

`powermetrics` needs sudo, and `xctrace` was not needed, so neither was used. Energy is approximated by wakeups and CPU time from `proc_pid_rusage`.

## Limitations

- Synthetic pages do not represent real sites. Absolute web numbers are a guide to the policy, not a forecast for ChatGPT or YouTube.
- Other audit sessions ran smoke tests at the same time. Their short-lived WebKit processes appear in some harness `sum=` columns. The per-process numbers quoted above use only PIDs the harness owned, through `_webProcessIdentifier` or launch order. The responsible-PID API could not separate them, because all were launched from the same host.
- The harness uses a non-persistent data store and a 1100 × 680 content view at 2× scale. The app's default store and real window sizes may change IOSurface sizes.
- My first harness version did not drain autorelease pools while spinning the run loop, and its numbers were discarded. The lingering-process observation in M11 comes from that kind of artifact and is used only to show the size of the risk.
- Not tested: audio continuity in detached views (M3), memory-pressure behaviour of the real app (M2), signed-in sites, battery power.

## Sources

| # | Source |
| --- | --- |
| C1 | [Chrome Help · Customize Chrome performance](https://support.google.com/chrome/answer/12929150?hl=en) (Memory Saver levels, exclusions, Energy Saver) |
| C2 | [Chromium `memory_saver_mode_policy.cc`](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/chrome/browser/performance_manager/policies/memory_saver_mode_policy.cc) (`GetTimeBeforeDiscardForCurrentMode`, `GetMaxNumRevisitsForCurrentMode`) |
| C3 | [Chromium `discard_eligibility_policy.cc`](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/chrome/browser/performance_manager/policies/discard_eligibility_policy.cc) (`kActiveTab`, `kPdf`), as summarised in CG01 |
| C4 | [Chromium `urgent_page_discarding_policy.cc`](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/chrome/browser/performance_manager/policies/urgent_page_discarding_policy.cc) |
| C5 | [Chrome for Developers · Heavy throttling of chained JS timers (Chrome 88)](https://developer.chrome.com/blog/timer-throttling-in-chrome-88) |
