# Rust browser workspace

Start with [the project plan](PLAN.md) and the [sample session](examples/session.md). The current milestone is a headless workspace. The browser executable is a starting point for integration. It does not render websites yet.

## Starting a parallel session

Use one Codex worktree per session from the latest reviewed local commit. Pick one row and give the session its brief. Each crate can compile against `contracts` without a live browser. Use local test doubles for other services.

| Brief | Package | Input or output |
| --- | --- | --- |
| [A](modules/A-shell.md) | shell | Send Command and render WindowSnapshot |
| [B](modules/B-tabs.md) | tabs | Apply commands and engine events, emit Effect |
| [C](modules/C-engine.md) | engine | Handle page operations and report EngineEvent |
| [D](modules/D-identity.md) | identity | Implement Autofill for engine-provided origins |
| [E](modules/E-library.md) | library | Implement History for committed visits and search |
| [F](modules/F-recovery.md) | recovery | Implement CheckpointStore and return SaveResult |
| [G](modules/G-memory.md) | memory | Implement IdlePolicy and propose PageKey candidates |
| [H](modules/H-blocking.md) | blocking | Implement RequestFilter for request decisions |
| [I](modules/I-benchmarks.md) | benchmarks | Implement MetricsSink and compare with Chrome |

The package name matches its folder under `crates/`. B coordinates [messages](crates/contracts/src/lib.rs), [service interfaces](crates/contracts/src/services.rs), the workspace manifest and `app/`. Keep native handles out of shared messages. Agree on interface changes with affected owners before integration.

## Run checks

Use stable Rust with rustfmt and Clippy. On this Mac, run `source "$HOME/.cargo/env"` if Cargo is missing from PATH.

```sh
cargo test -p tabs
cargo fmt --all -- --check
cargo test --workspace --locked
cargo clippy --workspace --all-targets --locked -- -D warnings
```

For a module check, substitute the package name in the first command. If you introduce dependencies, update Cargo.lock in your worktree before using locked checks. Stage only your changes. Return commit IDs, test results, unresolved dependencies and any proposed contract changes to the coordinating chat.

## How to connect a test double

The application routes commands to B. Route window effects to A and visits to E. C receives open, close and release requests. For a save request, capture the current page through C and persist it through F. Return the result to B. A failed checkpoint must never authorize release.

G observes visibility and activity. Before passing an idle candidate to B, verify both the tab and load IDs. C must recheck the matching page and revision before releasing. Keep the original checkpoint key for restore even though reopening allocates a new load ID.

The shared interfaces are a first version. Engine-specific checkpoint encoding, Keychain interaction, filtering backends and macOS process accounting belong in their respective modules. Never include URLs, credentials or draft contents in measurements.
