# macOS shell

Run `cargo run -p shell --example standalone` on macOS with Clang and the AppKit SDK installed. The example records commands and maintains sample snapshots in memory. It does not load websites.

The Rust API encodes snapshots with `render_line` and decodes gestures with `parse_command`. The native host reads lines from stdin and writes commands to stdout.

For embedding, compile `native/Shell.m` with `-DSHELL_EMBEDDED -fobjc-arc -fblocks`, link AppKit, and include `native/Shell.h`. Create a ShellView on the main thread, call `apply:` with the tab-separated snapshot fields, and install a command callback using ShellSetCommandSink. The callback receives a borrowed UTF-8 string valid for the duration of the call. Mount the engine view in the shell's content view. The host must switch engine views when selection changes. Native view handles stay outside contracts.

The bookmark menu currently uses a sample folder. Connect it to the library service for real bookmarks and search. Tab search currently lists tabs. Engine navigation controls, full Chrome shortcut coverage and native end-to-end editor testing remain integration work.
