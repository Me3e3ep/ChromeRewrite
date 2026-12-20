# H · Blocking

[Project plan](../PLAN.md) · Rust crate `blocking` · macOS first

Compile ad and tracker rules for C before navigation. Expose per-site controls to A.

## Session assignment

Start with a small test list of allowed and blocked requests. Supply rules to C before the first navigation. Propose a per-site exception and retain the last working rules if an update fails. Check blocked third-party trackers, allowed first-party requests, video playback, Google sign-in and rule memory cost. Document list sources and licenses before distribution.

Own the `blocking` crate and its tests. B coordinates shared contracts and workspace registration. If a dependency is missing, use a local test double and report the required interface to B. Keep changes to other crates with their owners.

## Requirements and design notes

**Built-in tools.** Implement adjacent tabs and keyboard rearrangement directly. The four named Chrome extensions need not run. Include native ad and tracker blocking from the first release.

Test the daily workflows before committing to an engine. Reject candidates that require weaker security, fail essential Google sign-in or cannot reliably run the study workload. Use supported login paths only. Include ad and tracker blocking in the initial comparison. Check whether each engine can enforce rules before page requests leave the browser and report enough information to protect active work.

Compare [WebKit through Wry](https://docs.rs/wry/latest/src/wry/lib.rs.html) and [Chromium through CEF](https://github.com/tauri-apps/cef-rs) on macOS. Check PDF navigation, video playback, ChatGPT streaming, Google Docs edits and recovery. Test whether the adapter exposes enough state, including [WebKit interaction state](https://developer.apple.com/documentation/webkit/wkwebview/interactionstate). Verify each site separately. Neither engine guarantees lower RAM or full Chrome extension support.

## Integration boundaries

| From → To | Message and minimum data | Rule |
| --- | --- | --- |
| C ↔ D and H | Verified page origin for credentials and request context for filtering | D decides whether to offer a fill. H supplies rules. C enforces both at the engine boundary. |

Related briefs include [A · Interface](A-shell.md), [C · Engine](C-engine.md), [I · Benchmarks](I-benchmarks.md).

## Acceptance checks

- [ ] Verify blocking and site exceptions without breaking sign-in or video.
- [ ] The first navigation uses the active rules. A broken update preserves the last working set.
- [ ] Exceptions apply only to the chosen site.
- [ ] Report rule memory separately so I can compare equivalent filtering.

## Shared integration scenario

**Common test session.** In one window, open a local PDF, a ChatGPT conversation and a playing YouTube tab. Select ChatGPT, press ⌘T and expect the new tab between ChatGPT and YouTube. Close the new tab. Leave a draft in ChatGPT and select the PDF. After five minutes plus one second, only ChatGPT may unload, and only with a matching save. Returning to it must leave the recently closed entry intact.

## Handoff

List changed files, test commands and results. Distinguish checks run with simulated inputs from checks run on macOS with a real engine. Report any missing contracts, remaining failures and the next integration step. Mark unrun checks explicitly.
