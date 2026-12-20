# Blocking

`RuleSet` implements the shared request filter and exports WebKit content blocker JSON. Rules match HTTP(S) DNS hosts and their subdomains. Top-level document navigation is allowed. Site exceptions match the exact top-level host across schemes and ports. The reference parser allows unsupported authorities. This is a small domain filter, with no public suffix classification, path rules or third-party detection.

## Provenance

The bundled `synthetic-v1` rules and request fixture were authored for this module using reserved example domains. No external blocklists are bundled. The synthetic data is provided under the repository's terms. Before shipping, select a maintained list, review its license and redistribution terms, and record its source, version, license and checksum with each update. The fixture provides no real-world blocking coverage.

## Integration

1. Construct a validated rule set and apply persisted site exceptions before opening a page.
2. On the WebKit UI thread compile `webkit_json()` using `WKContentRuleListStore`. Wait for successful completion, add the list to the view's `WKUserContentController` and configure the view before its first navigation. Gate navigation on readiness.
3. For updates, compile under a fresh identifier. Install the new list and remove the old list only after compilation succeeds. Commit the candidate through `RuleStore::install` only after the engine confirms installation. Its callback is synchronous, so the adapter must coordinate asynchronous compilation outside the callback and serialize updates. Keep the prior list and store on failure. Persist the last successful source version and exceptions for restart.
4. Wire site controls to `set_exception` on a candidate clone, then compile and install as above. Recreate or reload affected views as needed and surface failures. Coordinate updates across all live view controllers.
5. For an engine with request callbacks, call `decide` with engine-provided top origin and resource kind before dispatch. Never log request URLs.

WebKit rules cover script, image, media, style-sheet, font and raw loads. The reference contract has coarser resource types. WebKit subframes, redirects, URL canonicalization and top URL behavior require engine testing. Native WebKit rule memory is separate from Rust payload size.

## Checks

Run `cargo test -p blocking --locked`. The export example prints JSON to stdout and approximate owned Rust string capacity to stderr. It excludes tree nodes, allocator overhead and native WebKit allocations. JSON size is reported separately. Measure WebKit process footprint separately with matched workloads and a no-filter baseline.

On macOS run `cargo run -q -p blocking --example export | swift crates/blocking/examples/compile.swift` to compile and remove a temporary native rule list. This probe does not navigate a page. Test real sites separately with blocking enabled and disabled, including Google sign-in, YouTube playback, ChatGPT streaming and Google Docs editing. Check first navigation, exception scope and failed updates. These live compatibility checks remain unverified.
