# D · Identity and autofill

[Project plan](../PLAN.md) · Rust crate `identity` · macOS first

Connect C to persistent site sessions and macOS Keychain. Keep secrets out of visit records.

## Session assignment

Use a fake credential store before connecting Keychain. Keep site cookies in the engine’s persistent session. Offer password save, update and fill for verified sites. Verify a locked Keychain, sign-out, a lookalike domain and a restart. Document unsupported login flows.

Own the `identity` crate and its tests. B coordinates shared contracts and workspace registration. If a dependency is missing, use a local test double and report the required interface to B. Keep changes to other crates with their owners.

## Requirements and design notes

**Google.** Keep one main session for Gmail, YouTube, Drive and Docs. Extra Google accounts within the session are optional. Separate work and personal profiles and bookmark sync are unnecessary. Use a local password manager with macOS Keychain and browser autofill.

Test the daily workflows before committing to an engine. Reject candidates that require weaker security, fail essential Google sign-in or cannot reliably run the study workload. Use supported login paths only. Include ad and tracker blocking in the initial comparison. Check whether each engine can enforce rules before page requests leave the browser and report enough information to protect active work.

[Google may block embedded sign-in](https://support.google.com/accounts/answer/7675428?hl=en). Test Google websites independently of autofill. [Apple Keychain Services](https://developer.apple.com/documentation/security/keychain-services) provides secure local storage. The browser must still identify login fields, verify the site and offer to save or fill credentials. Propose optional one-time password import with a [plaintext export warning](https://support.google.com/chrome/answer/13068232?hl=en). Never include secrets in logs, history or recovery files.

**Proposed privacy rule.** Encrypt local drafts with a key protected by Keychain. Bind each draft to its site, account context, conversation and field. If the match is uncertain, withhold autofill. Exclude passwords, payment fields and authentication codes. Delete saved copies on confirmed submission, discard or site data removal.

## Integration boundaries

| From → To | Message and minimum data | Rule |
| --- | --- | --- |
| C ↔ D and H | Verified page origin for credentials and request context for filtering | D decides whether to offer a fill. H supplies rules. C enforces both at the engine boundary. |

Related briefs include [C · Engine](C-engine.md), [F · Recovery](F-recovery.md).

## Acceptance checks

- [ ] Sign in, restart and sign out. Never fill a lookalike origin.
- [ ] Credentials remain out of session files, history and logs.
- [ ] Declining a save or locking Keychain leaves browsing usable.
- [ ] Verify Google website sign-in independently of local autofill.

## Shared integration scenario

**Common test session.** In one window, open a local PDF, a ChatGPT conversation and a playing YouTube tab. Select ChatGPT, press ⌘T and expect the new tab between ChatGPT and YouTube. Close the new tab. Leave a draft in ChatGPT and select the PDF. After five minutes plus one second, only ChatGPT may unload, and only with a matching save. Returning to it must leave the recently closed entry intact.

## Handoff

List changed files, test commands and results. Distinguish checks run with simulated inputs from checks run on macOS with a real engine. Report any missing contracts, remaining failures and the next integration step. Mark unrun checks explicitly.
