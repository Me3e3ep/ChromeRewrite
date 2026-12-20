# Library

Open `Library::open(path)` at an application-owned database path. SQLite uses
WAL and full synchronous commits. Keep the database and its sidecars together.
The application should restrict filesystem access and obtain user consent for
migration. URLs and titles are stored in plaintext. Avoid logging them.

## Shell integration

Route each `Effect::Visit(visit)` to `History::record_visit(&mut library, &visit)`
once B confirms a commit. Replay is safe across restarts for the same tab, load
and URL. Search with `History::search(&library, query, limit)`. Receipt time is
Unix microseconds. `delete_range(start,end)` uses a half-open interval.
`delete_site` accepts a hostname and includes its subdomains. Bookmark UI can
read `bookmarks()`, append with `add_bookmark`, reorder siblings with
`reorder`, and remove a subtree with `delete_bookmark`.

For precise durable replay, the host should persist a unique navigation ID
and commit timestamp with each visit envelope before delivery. Call
`library.record_event(id, &visit, time_us)` on delivery and reuse the same ID
on retries, including after restart. Generate a fresh ID for each genuine
navigation even if the page key and URL repeat. `record_at` alternatively
uses the page key, URL and supplied timestamp as identity. Replays must retain
the original timestamp. The existing `History::record_visit` interface lacks
an ID and timestamp, so its adapter retains page-key and URL deduplication
and receipt time. Use the explicit API when page keys can repeat.
Restores should emit no visit unless navigation actually commits.

## Migration

The shell supplies explicitly selected files to `preview_bookmarks` and
`preview_history`. Show the returned trees, visits and warnings before calling
`import`. Combine the two preview fields as appropriate and use the same
stable source namespace for retries. Imports are atomic and retain existing
records. Imported bookmark IDs and visit IDs are scoped to that namespace.
Repeated imports skip existing IDs and do not overwrite local edits. Deleting
an imported item allows a later import to recreate it.

History requires a checkpointed offline SQLite snapshot with Chrome's urls and
visits tables. A nonempty WAL is rejected. The caller must ensure the source
is offline and stable for the entire preview. The reader opens it immutable
and read-only. Bookmark roots are processed in bar, other, synced order.
Unsupported entries are reported. Only HTTP, HTTPS and file URLs are imported.
No personal profiles are discovered or accessed automatically.

Tests create synthetic files in temporary directories. The shared History
search returns Visit, so imported results currently have zero page IDs.
Search uses SQLite's built-in ASCII case folding.
