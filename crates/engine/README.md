# Engine prototype

The Rust lifecycle uses a synchronous backend boundary and generation-tagged callbacks. The standalone macOS example opens HTTPS pages in WKWebView and local PDFs in PDFKit. It is not wired to the Rust backend yet.

Run on macOS with a matching Xcode toolchain:

```sh
swift crates/engine/examples/macos.swift https://example.org
swift crates/engine/examples/macos.swift /absolute/path/document.pdf
```

## Candidate comparison

| Capability | WebKit / Wry | Chromium / CEF |
| --- | --- | --- |
| Rendering | Native WKWebView example; Wry integration pending | cef-rs integration and distribution pending |
| Local PDF | PDFKit example; page and scale checkpoint plumbing pending | Built-in viewer needs validation |
| Isolation | WebKit manages web processes; crash isolation untested | Chromium subprocess sandbox requires packaging and verification |
| Blocking | WK content rule lists can block requests before network access; compilation and enforcement untested | CEF request handlers can intercept requests; integration untested |
| Updates | System WebKit updates with OS | Application must ship and update CEF |
| Google, ChatGPT, media | Login, streaming, playback and Docs edits untested | Same checks untested |
| Recovery | WK interaction state requires native integration and validation; drafts need site-specific support | Navigation and form restoration require validation |

The Rust tests simulate missing files, close failure, activity changes and stale callbacks. They do not establish renderer crash isolation or actual PDF restoration. No accounts were used. Memory and security acceptance remain unmeasured.

## Integration

Implement Backend on the main UI thread with private native ownership and deliver callbacks to Engine using the original page key. Route visibility, activity, revisions and PDF positions through observe. Persist checkpoint data through the recovery service and issue Release only after durable save confirmation. Save requests require the caller to use checkpoint and the recovery store directly because the shared event enum has no save payload. Ensure native activity and revision are rechecked at release time. Native view embedding, reliable edit detection, session storage and filtering remain to be implemented. Never enable automatic unloading until these checks are reliable.
