# Claude Code handoff for the browser menus

When the user gives you this file, start two Claude Code workers in parallel. This assignment is separate from the older CLAUDE_TASKS.md research. Codex owns the live dropdown implementation and mouse click tests. Your workers own complementary automated checks and actionable findings. Leave the user's browser, profile, Desktop app and main checkout unchanged.

Read AGENTS.md, progress.md and the README checks. Fetch origin and create each worker's own worktree from origin/main as described in AGENTS.md. The main chat has reserved these tasks. Do not switch another session's branch. Check for an existing assignment before starting duplicate work.

## Which build to check

Use the latest reviewed dropdown revision identified in the local main checkout's progress.md. If the UI is still being developed, prepare the fixtures against main first. When the commit is available, use git archive of that exact commit in a temporary directory for verification, copying in only your test files. Do not merge the feature into your branch. Record the tested SHA. If the commit is unavailable, report the pending checks separately from completed results.

## Worker 1 — Keyboard and accessibility

- Branch `claude/menu-keyboard` in `~/.claude/worktrees/chrome_rewrite-menu-keyboard`.
- Own only `crates/shell/tests/MenuKeyboard.m` and `research/menu-keyboard.md`.
- Build a repeatable macOS native test using the existing shell test conventions and a synthetic window. Verify keyboard activation of the group launcher and three-dot button, arrow navigation, Enter, Escape, focus restoration and switching menus. Exercise Control-Command-P once per keypress with the address field focused and with a tab focused. Check for conflicts with existing shortcuts. Verify the accessibility names, roles and enabled states of launchers and items, including groups differentiated by name rather than color alone.
- Record observed commands with a test callback. Check for double activation and stale targets after a group changes. Provide exact steps for anything that requires VoiceOver or a physical keyboard.

## Worker 2 — Menu layout stress tests

- Branch `claude/menu-layout` in `~/.claude/worktrees/chrome_rewrite-menu-layout`.
- Own only `crates/shell/tests/MenuLayout.m` and `research/menu-layout.md`.
- Add a standalone AppKit fixture with zero, one, six and forty groups. Include duplicate names, unnamed groups, long names, emoji, CJK and right-to-left text. Test the minimum supported window size, 800 and 1440 point widths, and a window near the screen edge. Check that the last group is reachable, labels truncate without covering shortcut hints, and the three-dot menu stays onscreen. Capture sanitized examples and document measured gaps, clipping and hit targets.
- The user's reference at 2× suggests a dark rounded menu about 241 points wide, a 49-point create row with stacked-plus icon and ⌃⌘P, a thin divider, then 28-point rows. Color dots are about 13 points across, centered 28 points from the left. Text starts about 48 points from the left. Hover fills the row. Use these as visual targets, allowing for accessibility and available space.

## Handoff

Use only synthetic data. Keep test outputs outside Git. Each worker should document the exact compile and run commands, run applicable README checks, commit and push only their assigned branch. Send back branch, commit, tested browser SHA, pass/fail/untested counts, reproducible findings with file references, and sanitized preview paths. Report failures honestly and propose minimal fixes for Codex. Do not change production files, merge, publish a release or edit progress.md.
