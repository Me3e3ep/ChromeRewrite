# macOS shell

Run `cargo run -p shell --example standalone` on macOS with Clang and the AppKit SDK installed. The example records commands and maintains sample snapshots in memory. It does not load websites.

The Rust API encodes snapshots with `render_line` and decodes gestures with `parse_command`. The native host reads lines from stdin and writes commands to stdout.

For embedding, compile `native/Shell.m` with `-DSHELL_EMBEDDED -fobjc-arc -fblocks`, link AppKit, and include `native/Shell.h`. Create a ShellView on the main thread, call `apply:` with the tab-separated snapshot fields, and install a command callback using ShellSetCommandSink. The callback receives a borrowed UTF-8 string valid for the duration of the call. Mount the engine view in the shell's content view. The host must switch engine views when selection changes. Native view handles stay outside contracts.

The bookmark menu currently uses a sample folder. Connect it to the library service for real bookmarks and search. Tab search currently lists tabs. Engine navigation controls, full Chrome shortcut coverage and native end-to-end editor testing remain integration work.

The shell installs a window-scoped keyboard monitor when attached, including in embedded hosts. Move shortcuts are consumed only while the strip owns first responder. Text editors retain native handling.

Back, forward and reload use `parse_page_control` and require the host to call the engine. Supply library bookmark trees via `bookmarkNodes`, using dictionaries with `title`, optional `url` and optional `children`. The initial tree is sample data. The host should refresh it after library changes.

Drag insertion indices exclude the dragged tab in the same window. The native index test exercises both directions, edges and cross-window insertion. Fullscreen and real web editor keyboard handling still require interactive engine verification.

The toolbar Downloads button calls the handler installed with `ShellSetDownloadsHandler` and falls back to opening `~/Downloads`. `DownloadList` renders host-owned `DownloadItem`s with progress, Cancel, Open and Show in Finder, and never deletes files. Set `downloadsActive` on each window while a transfer runs. Run the native test with `clang -fobjc-arc -fblocks -framework AppKit crates/shell/tests/native/downloads.m -o /tmp/shell-downloads && /tmp/shell-downloads`.

`Omnibox.h` holds the rules for shortening and completing addresses, and `AddressField.h` the field and its editor. Read a committed address from the snapshot or `fullURL`, not from `stringValue`, which holds the short form while the field is unfocused. Time typing and memory with `cargo test -p shell --test native native_address_bench -- --ignored --nocapture`.

`NewTabLook.h` draws the new tab page's wordmark, search box and round buttons, and `newTabRows` places its rows. In a short window the rows move up, then the logo hides. Run the timing and memory benchmark with `cargo test -p shell --test native native_new_tab_bench -- --ignored --nocapture`.

Address suggestions use the current window's in-memory search submissions and
the app's local recent visits and bookmarks. Search submissions are bounded to
20 entries and disappear with the window. The app currently has no history
clearing UI or command. The library exposes site and time-range deletion for
visits, but the app does not call those methods. If a clear-history action is
introduced, it must also clear the window's session searches and refresh
suggestions in every window.
