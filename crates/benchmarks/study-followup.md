# Study memory follow-up

Compared the [original pilot](study-pilot.md) with the optimized build at `5555ddc`. Memory figures are in MiB. The cleanest comparison is the PDF-only test, which used identical inputs and timing on the same Mac.

**The change helped most when revisiting PDFs.** The new browser footprint was 12.7% to 20.5% below Chrome on return. Its initial footprint was higher than in the pilot, and the ten-minute result was 3.4% above Chrome. The web process readings do not show RAM savings from the WebKit changes.

## PDF-only experiment

![Memory timeline for three passes through five PDFs](pdf-rendering.svg)

Five generated 60-page PDFs were opened in a release build. Each was shown at page 15 and 125% zoom for 1.5 seconds. A blank tab separated passes. Each build made three passes through the same documents. Both recorded page 15 and 125% on every visit. Neither test ran long enough for the five-minute timer to fire.

| Host measurement | Original | Optimized |
|---|---:|---:|
| At 8 seconds | 351.2 | 63.2 |
| At 17 seconds | 436.6 | 46.8 |
| At 25 seconds | 435.0 | 47.6 |
| Largest one-second sample | 475.2 | 63.2 |
| IOSurface at 25 seconds | 304 | 16 |

Removing a PDF view from the window left its document attached to the view. macOS attributed much of the footprint to IOSurface graphics buffers. Temporarily detaching the document after a successful position save brought those allocations down. Retaining the document object allows quick return before the normal idle deadline. This is evidence of retained rendering resources. It does not demonstrate an unbounded leak.

## Live nine-tab comparison

The paired windows used five local PDFs, three signed-out ChatGPT pages and a YouTube watch page. Both browsers opened the same sites two seconds apart in fresh disposable profiles. The original study pilot describes the machine, instrumentation, account limitations and filtering. Trial 1 ran for nearly eleven minutes and included actual automatic unloading. Trials 2 and 3 were 100 seconds each and exercised rapid return before the timeout. The last column compares the optimized browser with Chrome in the new runs.

| Phase | Original Rust | Optimized Rust | Chrome rerun | Rust vs Chrome |
|---|---:|---:|---:|---:|
| Settled 1 | 1,144.4 | 1,230.1 | 1,412.5 | 12.9% less |
| Settled 2 | 1,101.5 | 1,279.1 | 1,392.8 | 8.2% less |
| Settled 3 | 1,183.0 | 1,210.6 | 1,421.1 | 14.8% less |
| Before timeout 1 | 1,065.4 | 1,166.5 | 1,324.1 | 11.9% less |
| After timeout 1 | 1,068.1 | 1,086.0 | 1,320.2 | 17.7% less |
| Ten-minute idle 1 | 1,142.3 | 1,163.2 | 1,124.7 | 3.4% more |
| Revisit 1 | 1,222.9 | 1,067.2 | 1,222.7 | 12.7% less |
| Revisit 2 | 1,409.3 | 1,185.9 | 1,418.2 | 16.4% less |
| Revisit 3 | 1,480.1 | 1,139.8 | 1,434.5 | 20.5% less |

The following figures compare the median settled footprint across three runs.

| Original Rust | Optimized Rust | Chrome rerun | Rust vs Chrome |
|---:|---:|---:|---:|
| 1,144.4 | 1,230.1 | 1,412.5 | 12.9% less |

### Component checks

| Metric | Original | Optimized |
|---|---:|---:|
| Largest settled WebKit content process, median across trials | 465.3 | 483.6 |
| Other settled WebKit content processes combined, median across trials | 479.0 | 543.1 |
| Largest WebKit content process near ten minutes, trial 1 | 575.0 | 586.3 |
| Other WebKit content processes combined near ten minutes, trial 1 | 332.7 | 338.6 |
| Host after revisit, trial 1 | 178.5 | 48.4 |
| Host after revisit, trial 2 | 436.9 | 51.3 |
| Host after revisit, trial 3 | 436.9 | 50.5 |

The largest WebKit content process started with the YouTube navigation. Process timing is an approximation. Other content processes include three signed-out ChatGPT pages and a small spare renderer. Component figures are separate process counters, not a unique total. The group comparisons above use the system footprint summary with sharing handled within each group.

### Thumbnail request check

A separate WebKit fixture used a disposable 1,100 × 760 window with 100 vertically stacked thumbnails at 160-pixel intervals. A local handler supplied tiny placeholder GIFs and counted requests. Both builds loaded the first image and showed the last image after scrolling to it.

| How sources were supplied | Original initial requests | Optimized initial requests | Optimized after scrolling to end |
|---|---:|---:|---:|
| Sources already present in HTML | 100 | 100 | 100 |
| Sources assigned by script after 300 ms | 100 | 10 | 20 |

A mutation observer can mark placeholders before their source is assigned. It cannot reliably prevent requests WebKit has already started. The live watch pages showed 50 to 55 images with both lazy loading and asynchronous decoding. This does not establish how many network requests were avoided on YouTube.

### Interpretation and limits

- The unoptimized pilot already released idle PDFs. The new comparison tests the cost of keeping rendering surfaces between switches. The short revisits expose that cost most clearly.
- The YouTube script applies lazy image loading and asynchronous decoding to thumbnails. It also requests deferred rendering of offscreen cards on engines supporting CSS content visibility. The isolated WebKit test checked the thumbnail and player exclusions. The live run checked image attributes and the presence of loaded video data, without testing continuous playback or measuring each request.
- Periodic activity checks skip detached web views. Diagnostics still request activity on demand and opted-in prompt backups remain active. No web view was automatically unloaded. The test did not include authenticated chats, streaming responses or active draft backup.
- Sample windows in seconds since launch were 63–87 for settled, 290–303 before timeout, 322–335 after, 602–623 for idle, and 635–648 for the long revisit. Short revisits sampled at 96 and 99 seconds. Comparisons use medians within each window. The pilot and rerun used slightly different sampling intervals.
- Only one run per build crossed the idle deadline. Network content, scheduling and helper allocations changed between runs. All three new runs completed without grouped memory tool warnings. The original long run had a memory tool warning described in the pilot. Test signed-in sessions and controlled video playback separately before claiming sustained savings.
