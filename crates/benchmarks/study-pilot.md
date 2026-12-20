# Study workload pilot · macOS

Tested the [merged browser](https://github.com/Me3e3ep/ChromeRewrite/commit/a2bd31da6a56ee0ae213bb1a3b22c994899a5363) on December 19, 2026, local time. This is an initial estimate for signed-out windows. **The results do not establish a sustained RAM advantage.**

![Grouped memory footprint over the first paired run](study-footprint.svg)

## First paired run

Each entry is the median grouped physical footprint in MiB. Differences use unrounded values. Positive differences mean Chrome used more.

| Phase | Rust + WebKit | Chrome | Chrome minus Rust | Paired samples |
|---|---:|---:|---:|---:|
| Settled, all nine tabs | 1,144.4 | 1,390.5 | +246.2 | 5 |
| Before PDF unloading | 1,065.4 | 1,293.6 | +228.1 | 5 |
| After PDF unloading | 1,068.1 | 1,271.0 | +202.9 | 8 |
| Around ten minutes | 1,142.3 | 1,111.7 | −30.6 | 8 |
| After revisiting all five PDFs | 1,222.9 | 1,208.0 | −14.9 | 8 |

The Rust browser released all five PDF views over three timer checks. Four web views remained. Selecting the five PDFs brought each back to page 15 at 125% zoom. The test checked page number and scale, without checking exact scroll offsets or measuring time to interactive.

### What changed

- The Rust host, including PDFKit, fell from 37.4 to 36.8 MiB around unloading. The full browser rose by 2.7 MiB. Other processes were changing concurrently. The run does not isolate the effect of PDF unloading.
- The WebKit content process launched alongside YouTube grew from about 453 MiB in the early sample to 575 MiB near ten minutes. The three processes launched alongside ChatGPT were each around 107 MiB by then. These attributions use launch timing.
- Near ten minutes a Chrome helper fell from about 284 to 120 MiB and rose again on revisit. This explains most of the late reversal. Its cause was not established.
- The Rust host reached about 178 MiB after the PDFs were revisited. Setup moved away immediately after changing the page and zoom. Revisit allowed a second per document for rendering. A follow-up should hold the same page on screen for the same duration in both phases before investigating retained PDFKit allocations.

## Repeated settled measurements

The two shorter paired trials used the same workload and fresh profiles. They revisited PDFs before the timer could fire. They only replicate the initial comparison.

| Trial | Rust + WebKit (MiB) | Chrome (MiB) | Rust footprint reduction |
|---|---:|---:|---:|
| 1 | 1,144.4 | 1,390.5 | 17.7% |
| 2 | 1,101.5 | 1,425.5 | 22.7% |
| 3 | 1,183.0 | 1,420.7 | 16.7% |
| Median of run medians | 1,144.4 | 1,420.7 | 19.5% |

The shorter runs sampled the settled phase six times each. On revisit, the Rust host alone reached about 437 MiB in both trials. The full browser used 1,409 versus Chrome’s 1,446 MiB in the second trial and 1,480 versus 1,431 MiB in the third at seconds 96–99. This growth occurred even with no PDF reload. Investigate rendering and caching costs before crediting or blaming the timer.

## Workload and measurement

- Mac14,2, 24 GiB RAM, macOS 14.8.3, system WebKit 19618.3.11.11.5, Chrome 159.0.8154.110. Both browsers ran together in separate 1100 × 760 windows. Foreground scheduling, live content, network variability and resource competition can affect the comparison.
- An instrumented release build from a temporary copy used a disposable database, a test key, an ephemeral WebKit data store and the normal filtering rules and five-minute timer. The driver opened tabs and logged counts and numeric checks. Chrome ran with a fresh user-data directory, muted audio, default settings and no added extensions. A private automation pipe controlled only this test instance. Chrome Memory Saver was left at its profile default and its effective status was not verified.
- Five generated 60-page local PDFs with text and vector plots, about 0.9 MiB each, then three signed-out ChatGPT homepages and one YouTube watch page. Tabs opened two seconds apart, with YouTube selected last. Chrome received page and zoom parameters via PDF fragments. Its resulting zoom and page were not verified. No personal documents, signed-in threads, prompts or account credentials were used.
- The shorter runs confirmed five PDF MIME types in Chrome and 60 pages per document in PDFKit. Both engines exposed generic editable controls on ChatGPT and loaded video data on YouTube. No test found the exact ChatGPT prompt selector used by the backup feature. Signed-in editing, response generation, draft safety and continuous playback remain unverified.
- macOS `footprint` grouped each browser with its helpers and reported a total accounting for sharing within that set. Chrome descendants were identified by parent PID. The Rust set included the host and new WebKit content, GPU and networking services identified by process lifetimes. These XPC services can have launchd as parent, so assignment has some uncertainty. Cross-application sharing is not attributed uniquely. Per-process physical footprint was sampled separately to investigate changes.
- First run windows in seconds since launch were 63–87, 290–303, 322–335, 602–623 and 635–648. The nine-tab setup finished near second 20. Revisit began at second 624. The first run's grouped maxima during sampling were 1,235 MiB for Rust and 1,413 MiB for Chrome. These exclude startup. During the first run the sampler warned about iterating image segments for the Rust host after the instrumented binary was rebuilt in the temporary directory. It continued to report the host's physical footprint, which matched the separate process counter in a spot check. Treat late measurements as provisional.
- Raw process records and disposable profiles are excluded from this report. The browser source on main was unchanged by the test driver.

## Next comparison

Repeat the full idle and revisit sequence with a dedicated study account, a prompt left unsent, a streaming response and controlled playback. Verify the prompt selector on the actual signed-in editor first. Match document render time, alternate which browser runs first, and compare unloading on and off. Measure the normal extension configuration separately from clean profiles.
