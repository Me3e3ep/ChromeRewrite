# I · Benchmarks

[Project plan](../PLAN.md) · Rust crate `benchmarks` · macOS first

Own reproducible sessions, measurements and compatibility reports.

## Session assignment

Start with the Chrome baseline and the two workload scripts described above. Record machine, browser and engine versions, settings, run order and raw measurements. Deliver a comparison by workload and phase, including variation and failures. Flag runs where shared process memory cannot be attributed reliably.

Own the `benchmarks` crate and its tests. B coordinates shared contracts and workspace registration. If a dependency is missing, use a local test double and report the required interface to B. Keep changes to other crates with their owners.

## Requirements and design notes

**Memory.** Unload a background tab after more than five minutes away unless it is doing useful work, such as playing audio. Keep its place in the strip. A normal reload on return is acceptable.

**Study workflow.** Open local PDF files and use multiple ChatGPT tabs in one window. Restore the reading position after unloading.

| Session | Repeatable actions | What must survive |
| --- | --- | --- |
| Relaxing | Open four YouTube tabs. Play one, switch to another and return. | Audio continues while playing. Paused videos retain position. |
| Studying | Open four or five local PDFs, two or three ChatGPT tabs in one window and one YouTube page. Scroll a PDF, start a reply, leave another prompt unsent and return. | Check page, zoom, streamed response and playback. Record draft recovery separately. |
| Recovery | Repeat after closing a window, quitting and simulating a crash. | Correct window, group, order, selection, navigation and recoverable edits return. |

Repeat the same session three times per browser on one machine. Match versions of the sites, account state and extensions where possible. Record Chrome’s [Memory Saver setting](https://support.google.com/chrome/answer/12929150?hl=en). Include renderer, network and GPU processes, accounting for shared memory once. Sample just before and after five minutes. Confirm that memory falls when a page is released and that returning before the deadline resets the timer.

Compare median memory during active work, after ten minutes idle and after revisiting tabs. Report peaks, reloads and time until input works. Test Chrome as used and with comparable blocking in both browsers. Report each workload separately. A candidate should use less RAM consistently beyond run variation without disrupting work. If savings appear only while idle, investigate active page costs before choosing [Servo](https://doc.servo.org/).
**Decide whether the release meets the goal.** I repeats both workloads with unloading on and off. Compare results with Chrome, including active memory, blocking costs and reload delays. Reject silent data loss or interrupted playback. If results overlap normal run variation, repeat the tests and leave the savings claim unproven. Identify costly processes before evaluating a Rust engine.

## Integration boundaries

| From → To | Message and minimum data | Rule |
| --- | --- | --- |
| C and B → I | Timings, process identifiers and lifecycle counts | Exclude credentials, page text and draft contents from reports. |

Related briefs include [B · Tabs and windows](B-tabs.md), [C · Engine](C-engine.md), [H · Blocking](H-blocking.md).

## Acceptance checks

- [ ] Establish the Chrome baseline independently and repeat on each candidate.
- [ ] Report active, idle and restored memory separately for each workload.
- [ ] Separate Chrome as normally used from runs with comparable filtering.
- [ ] If variation obscures the difference, label the result inconclusive.

## Shared integration scenario

**Common test session.** In one window, open a local PDF, a ChatGPT conversation and a playing YouTube tab. Select ChatGPT, press ⌘T and expect the new tab between ChatGPT and YouTube. Close the new tab. Leave a draft in ChatGPT and select the PDF. After five minutes plus one second, only ChatGPT may unload, and only with a matching save. Returning to it must leave the recently closed entry intact.

## Handoff

List changed files, test commands and results. Distinguish checks run with simulated inputs from checks run on macOS with a real engine. Report any missing contracts, remaining failures and the next integration step. Mark unrun checks explicitly.
