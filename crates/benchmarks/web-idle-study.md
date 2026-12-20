# Webpage unloading study check

Test build `f96f201` on the same 24 GiB Mac as the [previous run](study-followup.md). The separate UI branch is excluded. One real five-minute timer test succeeded on an eligible reading page. **None of the four web tabs in the study benchmark qualified.** The paired memory readings below describe the full workload and cannot be used to estimate savings from unloading web pages.

## Safety checks

- A plain-text RFC opened over HTTPS was selected at 125% zoom, then left in the background. At 299 seconds away the original view was present. At 307 seconds it was gone. The tab remained in the strip and a new view loaded at 125% when selected. The test did not read the final scroll coordinate on the live site.
- A separate public page expected to be static remained loaded after five minutes. Its HTML included a script. This was a conservative rejection.
- The offline WebKit test exercised an editor, removed media, an interrupted probe, and a read-only document. The latter reopened within two CSS pixels of the saved vertical scroll point at 125% zoom. Rust tests covered URL restrictions, navigation history, activity, invalid coordinates, checkpoint cleanup and corrupt storage.
- The browser saves the URL and reading position for eligible pages. It does not serialize page contents, arbitrary application state or form values. A reload can fail offline or after a site change. Normal Keychain prompts and signed-in site behavior were outside these tests.

## Paired grouped footprint in MiB

Positive percentages mean the Rust browser used less memory than Chrome.

| Phase | Rust + WebKit | Chrome | Reduction |
|---|---:|---:|---:|
| Settled 1 | 1,113.7 | 1,449.2 | 23.1% |
| Settled 2 | 1,130.1 | 1,414.8 | 20.1% |
| Settled 3 | 1,177.1 | 1,390.1 | 15.3% |
| Settled median | 1,130.1 | 1,414.8 | 20.1% |
| Before PDF release | 1,090.5 | 1,312.4 | 16.9% |
| After PDF release | 1,020.0 | 1,319.2 | 22.7% |
| Ten minutes idle | 1,108.6 | 1,142.1 | 2.9% |
| PDF revisit 1 | 1,026.3 | 1,267.9 | 19.1% |
| PDF revisit 2 | 1,082.1 | 1,409.1 | 23.2% |
| PDF revisit 3 | 1,092.1 | 1,389.3 | 21.4% |

## Method and limitations

Three paired trials used five generated local 60-page PDFs, three signed-out ChatGPT pages and a YouTube watch page. Chrome used a disposable profile without extensions. The instrumented release build used an isolated store, normal filters and timer, and a test key. The long trial released the five PDFs, leaving four web views. All five documents returned to page 15 at 125% zoom in all three trials. The short trials revisited PDFs before the threshold.

The timing windows and macOS grouped footprint method follow the previous run. The first trial tracked the app and seven WebKit helpers identified by second 45. This excluded unrelated processes from a separate static-page check on the same Mac. The test ran concurrently and may have affected scheduling. The shorter trials used new WebKit processes identified after launch. Each measured Rust group had eight processes, with no grouped sampler warnings. Chrome descendants were tracked by parent process. Shared memory across applications and live site variation remain sources of uncertainty.

The settled median compares the median of the three Rust runs to the median of the three Chrome runs. Only the first trial measured ten-minute idle behavior. No signed-in conversation, live generation, calls, downloads or continuous playback were tested. Those activities are outside the supported passive-page class.
