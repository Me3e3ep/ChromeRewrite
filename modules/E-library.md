# E · History and bookmarks

[Project plan](../PLAN.md) · Rust crate `library` · macOS first

Import, deduplicate, search and delete local records. Consume committed visits and serve A.

## Session assignment

Use synthetic Chrome bookmark and history samples. Propose a local SQLite database for visits and bookmark folders. Preview a read-only import, report unsupported entries and keep the source untouched. Test repeated imports, title and URL search, removal by date or site and folder ordering.

Own the `library` crate and its tests. B coordinates shared contracts and workspace registration. If a dependency is missing, use a local test double and report the required interface to B. Keep changes to other crates with their owners.

## Requirements and design notes

**History and migration.** Import Chrome bookmarks and history, search visits and clear by date or site. Preserve folder order. Preview imports and avoid duplicates on a second import.

**⇧⌘T → Interface → Tabs → Engine → History**

Tabs takes the latest closed entry, restores its position and requests a fresh page under the original profile. The interface shows it loading. Only a successful page commit records a visit. On failure, keep the tab visible with a retry action. Restoring a URL alone may lose scroll position, form state and back navigation.

An unloaded tab stays in the tab strip. Selecting it resumes that tab without consuming a closed entry. This distinction keeps memory savings from changing what ⇧⌘T does.

## Integration boundaries

| From → To | Message and minimum data | Rule |
| --- | --- | --- |
| B → E → A | Committed visit with ID, URL, title and time → search results | Ignore duplicate events. Restoring a background snapshot alone creates no visit. |

Related briefs include [A · Interface](A-shell.md), [B · Tabs and windows](B-tabs.md).

## Acceptance checks

- [ ] Import twice, preserve folders and clear one domain without affecting others.
- [ ] Import preserves nested folders and reports unreadable records without altering source data.
- [ ] Duplicate visit events and session restoration create no duplicate history.
- [ ] Date and domain deletion leave unrelated records intact.

## Shared integration scenario

**Common test session.** In one window, open a local PDF, a ChatGPT conversation and a playing YouTube tab. Select ChatGPT, press ⌘T and expect the new tab between ChatGPT and YouTube. Close the new tab. Leave a draft in ChatGPT and select the PDF. After five minutes plus one second, only ChatGPT may unload, and only with a matching save. Returning to it must leave the recently closed entry intact.

## Handoff

List changed files, test commands and results. Distinguish checks run with simulated inputs from checks run on macOS with a real engine. Report any missing contracts, remaining failures and the next integration step. Mark unrun checks explicitly.
