# Rules for every agent in this repository

Several Codex and Claude sessions work on this repository at the same time. They cannot message each other. Coordinate through git branches, [progress.md](progress.md) and the person running the sessions. Follow these rules so no session overwrites another's work.

## Who owns what

- **The main chat** is a Codex session that coordinates the project. It owns the main checkout at `~/Documents/Codex/chrome_rewrite`, the `main` branch and [progress.md](progress.md). It assigns tasks, reviews branches and merges them.
- **Worker sessions** may be Codex or Claude. Each owns exactly one worktree and one branch until the main chat merges or closes it.
- **The person** relays messages between sessions. Treat an assignment as valid only when it comes from them or appears in progress.md.

## Before you start

1. Run `git fetch origin` and read progress.md. If another owner already holds your task or the files it needs, stop and ask the person.
2. Ask the main chat, through the person, to add your row to progress.md. Do not edit progress.md from a worker branch.
3. Create your own worktree from the latest `origin/main`, outside the main checkout:
   - Codex: `~/.codex/worktrees/<id>/chrome_rewrite` on a `codex/<task>` branch
   - Claude: `~/.claude/worktrees/chrome_rewrite-<task>` on a `claude/<task>` branch

## While you work

- **Workers:** Never edit, stage, commit, stash, reset or switch branches in the main checkout. Reading it is fine.
- Stay inside the package and files your brief names. The [module table](README.md#starting-a-parallel-session) maps briefs to crates.
- Agree on changes to `crates/contracts`, the workspace `Cargo.toml` or `app/` with the B owner (the main chat) before making them.
- Stage only your own changes. Never commit secrets, personal data, URLs from real browsing or draft contents.
- Never delete, rebase, force-push or check out another session's branch or worktree. To review one, read it with `git diff` or `git show`.
- Never push to `main` or merge into it unless you are the main chat.

## When you finish

Run the checks in the [README](README.md#run-checks) and push your branch. Then give the person a report to pass to the main chat. Include:

- the branch and commit
- the tests you ran and their results
- the files and crates you changed, and any contract changes you propose
- remaining risks, gaps and the next action
- sanitized previews for visual changes

Leave your worktree in place until the main chat merges or closes the branch.
