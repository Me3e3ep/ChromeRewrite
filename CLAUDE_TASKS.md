# Claude Code handoff · Chrome feature gaps

When the user asks you to run this handoff, coordinate two parallel research chats. Give each worker the shared brief and its own assignment below. If you cannot create chats, return the two assignments as separate prompts for the user. Check existing sessions first. A no-folder Claude Code session titled **Chrome feature gaps research** already started public research for CG01–CG05. Reuse its findings if available. Only one worker should write each report.

## Shared brief

Read [AGENTS.md](AGENTS.md), [progress.md](progress.md), the [feature index](research/chrome-feature-gaps.md) and the [module map](README.md#starting-a-parallel-session). Use the index IDs throughout. The goal is a low-memory macOS browser with familiar Chrome behavior. Prioritize protecting work in progress and uninterrupted playback.

The main chat has already created the two local worktrees and recorded ownership. Use the assigned directory directly. Run `git fetch origin`, `git status -sb` and `git rev-parse --short HEAD`. Confirm the branch, check for existing work and compare with current main before starting. Both directories began at `c3292c1`. If the handoff is missing there, read it from the main checkout. Do not recreate worktrees, reset branches or edit the main checkout.

**Research and documentation only.** Write just the assigned report. Leave implementation, reviews, merges, the feature index and progress tracker to their owners. Codex is already implementing Control-Tab, Control-Shift-Tab, Globe-F and local address suggestions on `codex/shortcuts-suggestions`. Distinguish that work from shipped behavior. Do not access personal profiles, cookies, credentials or live sessions. Use public sources and synthetic examples. Keep private project material out of web searches.

## Chat 1 — Study sessions and memory

- Worktree `~/.claude/worktrees/chrome_rewrite-study-gaps`
- Branch `claude/study-gaps`
- Deliverable `research/study-gaps.md`

| ID | Question to resolve |
| --- | --- |
| CG01 | Which signals should prevent unloading after five idle minutes? Cover activity races, transfers and missing signals. |
| CG02 | How can two tabs viewing one local PDF restore different pages, scroll points and zoom safely after file changes? |
| CG03 | How can draft recovery protect the last edit, prevent cross-account restoration and avoid automatic submission? |
| CG04 | How should background audio, paused video, picture-in-picture and fullscreen affect memory release? |
| CG05 | How can interrupted saves and crashes recover windows, groups and selection without eagerly reloading every tab? |

End with a proposed comparison against Chrome using five local PDFs, three chat tabs in one window and one YouTube tab. Include memory measurements, revisit latency and data-loss checks. Identify what can be simulated offline and what needs live validation.

## Chat 2 — Everyday desktop browsing

- Worktree `~/.claude/worktrees/chrome_rewrite-desktop-gaps`
- Branch `claude/desktop-gaps`
- Deliverable `research/desktop-gaps.md`

| ID | Question to resolve |
| --- | --- |
| CG06 | What remains for keyboard focus, tab search, groups and moving tabs between windows? |
| CG07 | How can address entry preserve back and forward history? Include redirects and failed navigation. |
| CG08 | What is missing for adding, editing and removing new-tab shortcuts and customization? |
| CG09 | How should bookmark import, duplicate handling, folder order and deletion work? |
| CG10 | Distinguish history search and clearing, file transfers, download history and opening the Downloads folder. |
| CG11 | How could consent-based Keychain autofill handle origins, account selection and cancellation? |
| CG12 | What controls are needed for per-site permissions, clearing data and tracker blocking? |
| CG13 | How should keyboard navigation, VoiceOver, zoom and narrow layouts be tested? |
| CG14 | Document profile isolation and sync trade-offs. Keep sync deferred. |
| CG15 | Compare built-in features with extension support. Keep full extension compatibility deferred. |
| CG16 | What developer inspection tools can public WebKit APIs provide on macOS? |

End with the three most useful follow-up tasks, their dependencies and which can proceed in parallel.

## Definition of done for each chat

For each ID, cite current primary sources with date checked, describe Chrome behavior, identify existing project evidence and gaps, and recommend a practical implementation path. Include affected modules, memory and privacy trade-offs, one reproducible acceptance check and open questions. Separate observations from proposals and flag unsupported assumptions.

Check links, ID coverage and the staged diff. Follow the repository checks in [README](README.md#run-checks). Commit only your report and push only your assigned branch. Return the branch, commit, report path, checks, limitations and recommended next task to the user for the independent review chat. Do not merge.
