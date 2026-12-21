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
`reorder`, move across folders with `move_bookmark(id, parent, index)` and
edit with `update_bookmark`. `remove_bookmark` deletes a subtree and returns
a `DeletedBookmarks` snapshot; `restore_bookmarks` puts it back at the same
position, reusing IDs where free. `delete_bookmark` discards the snapshot.
`bookmarks_for_url` finds existing bookmarks by normalized URL (lowercase
scheme and host, no fragment, query kept) for the ⌘D edit flow.

Native windows send JSON requests to `api::Session::handle`, which keeps one
undo snapshot and one pending import per process. Replies to requests that
change data carry `"changed": true`; the host then refreshes menus.

History UI reads `history(query, limit)`, which returns `HistoryEntry` rows
with database IDs and timestamps, and deletes rows with `delete_visit` or
`delete_visits`.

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

The shell supplies explicitly selected files to `preview_bookmark_file`
(Chrome JSON or Netscape HTML from Chrome, Safari, Firefox and Edge, detected
by content), `preview_bookmarks` and `preview_history`. Show the returned
trees, visits and warnings with the counts from `plan_import` before calling
`import_with`. `ImportOptions` choose the destination (top level, a new folder
created only if something is added, or an existing folder), whether to skip
URLs that are already bookmarked or repeat in the file, and whether to restore
items deleted after an earlier import. Combine the two preview fields as appropriate and use the same
stable source namespace for retries. Imports are atomic and retain existing
records. Imported bookmark IDs and visit IDs are scoped to that namespace.
Repeated imports skip existing IDs and do not overwrite local edits. Deleting
an imported item records a tombstone for its source key, so a later import
skips it unless `restore_deleted` is set. `import` keeps its original meaning:
top level, duplicates kept, tombstones respected. HTML exports carry no IDs, so
their source IDs derive from folder titles and URLs. Renaming a folder in the
source browser makes its contents look new.

History requires a checkpointed offline SQLite snapshot with Chrome's urls and
visits tables. A nonempty WAL is rejected. The caller must ensure the source
is offline and stable for the entire preview. The reader opens it immutable
and read-only. Bookmark roots are processed in bar, other, synced order.
Unsupported entries are reported. Only HTTP, HTTPS and file URLs are imported.
No personal profiles are discovered or accessed automatically.

Tests create synthetic files in temporary directories. The shared History
search returns Visit, so imported results currently have zero page IDs.
Search uses SQLite's built-in ASCII case folding.

## Clearing history in the desktop host

The desktop clears the selected history interval in SQLite and refreshes its
history-backed menus and suggestions. Open tabs retain their live Back/Forward
lists and current pages. Explicitly saved sessions, bookmarks and draft
backups remain. Reopening or navigating can create new visits.

The host removes cached Back/Forward data and opaque WebKit interaction state
from its unloaded-tab checkpoints. Existing WebKit views are excluded from
automatic unloading after a clear, since their opaque state may still contain
cleared URLs. Closing those tabs releases their live lists. The host first atomically rewrites the encrypted live recovery file with its
navigation records removed. This applies to all checkpoints even for a
selected history interval because opaque WebKit data cannot be selectively
redacted. PDF positions, draft backups and saved window snapshots remain.
If authentication or rewriting fails, the history deletion is refused.
This is not a secure erasure guarantee
for previously written database or recovery-file bytes.
