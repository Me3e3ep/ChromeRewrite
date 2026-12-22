# Recovery

RecoveryStore persists a versioned AES-256-GCM authenticated session file. Each update writes a new private temporary file, syncs it, renames it over the previous file and syncs the parent directory. A crash before rename leaves the previous file usable. Abandoned temporary files contain ciphertext. A directory sync failure reports failure even if rename already occurred. The caller must provide a private application directory and serialize all access to each file through a single writer. There is no interprocess lock. Use a persistent random 256-bit Keychain key via KeyProvider. Missing, locked or incorrect keys fail closed. Never generate a replacement key on a failed lookup. Keychain provisioning and rotation are application responsibilities.

Window snapshots preserve order, selection, groups and IDs. NavigationState carries back and forward entries, current URL, scroll, zoom, PDF page and optional opaque engine session history (`interaction`, hex-encoded, at most 1 MiB, fewer than 100 entries). Records written before that field existed still load. The engine must supply sanitized URLs without credentials or sensitive query data and validate file access on restore. Store windows on every structural change and navigation and supported edits as they change. Recovery is limited to the last successful write. The whole file is encrypted, including URLs and titles. This implementation rewrites the full file per change and is intended for the prototype.

PDF reading positions are keyed by `file:///` URL. `save_readings` stores a batch with one decrypt and at most one write, and writes nothing when every position is already stored. At most 500 positions are kept (`MAX_READING_ENTRIES`), evicting the least recently saved. Files written before this cap still load, and their entries evict first. Its `keep` callback drops stored entries the caller reports as gone, such as files that no longer exist. Entries in the batch are never dropped. Callers that batch writes must flush before releasing anything that depends on the saved position and before quitting.

## Handoff

* B owns live window state and calls save_windows after structural changes. On startup, restore_windows returns snapshots for B to validate and reopen. Preserve the original PageKey to retrieve saved data before assigning a fresh load ID. Reopen and crash restore require B to maintain its own closed-entry ordering.
* C supplies verified navigation state and a Draft with a canonical HTTPS origin, stable account context, conversation and field identifier. Only explicitly supported draft editors may use SupportedDraft. Never classify passwords, payment data or authentication codes as drafts. Do not trust page-supplied identity. Call save on the CheckpointStore with the matching live revision, and send its SaveResult to B. save_draft provides a specific Error when needed. The shared SaveResult currently loses the error detail.
* B and C must recheck page/load identity, revision, visibility and activity after saving and immediately before any release. A failure or uncertain capture must keep the page loaded. No unloading is enabled here.
* On restore C obtains live verified identity and current editor text, then calls offer_draft with the original key and matching saved revision. Offer returned text to the user only in the matching empty editor. Recheck identity, revision and emptiness immediately before insertion. Never submit. The generic CheckpointStore::restore deliberately returns Identity because its signature cannot carry verified live identity or editor contents. Extend the shared contract with a verified restore context if a generic adapter is needed.
* G proposes candidates only. B retains the final decision and cancels on changed activity or edits. Call discard on confirmed submission, discard or site-data removal. For site-wide removal, the coordinator must enumerate affected page keys; the current API has no origin-wide deletion.

## Checks

Run cargo test -p recovery --locked and cargo clippy -p recovery --all-targets --locked -- -D warnings. Tests use synthetic identities, keys and temporary directories. They cover restart, abandoned partial writes, ciphertext tampering, missing keys, unsupported fields, changed accounts and conversations, stale revisions and newer editor text. Real Keychain, WebKit editor capture, native navigation restoration and power-loss testing remain integration work.

Navigation may change while the draft revision stays constant. For asynchronous
engine callbacks use save_navigation_sequenced with a monotonically increasing
sequence per PageKey. The unsequenced API accepts equal revisions in arrival
order and cannot detect reordered callbacks at the same revision. Once a
sequenced record exists, unsequenced writes to it are rejected.

Discard persists the last saved draft revision as a tombstone. Delayed saves
at or below that revision are rejected after restart. The engine must advance
the revision for genuinely new edits. A discard without a saved draft has no
known revision to tombstone.
