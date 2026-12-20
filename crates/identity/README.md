# Identity

Identity offers user-mediated save, update and fill for one credential per HTTPS origin. The mock store is intended for synthetic tests. On macOS, Keychain stores generic passwords under the serialized origin and a fixed account name. No credentials are written to browser state. The adapter uses the default Keychain and may trigger system authorization dialogs.

The engine must supply canonical origins from trusted native frame metadata and the current PageKey. Create a prompt for the focused login form, show the origin and the intended save, update or fill action in trusted UI, then call save or fill only after approval with a fresh context. Discard prompts on navigation or dismissal. The engine must recheck the live frame and field immediately before insertion, and deliver the credential only to that frame. Never use page-provided JavaScript origin claims. The current shared context lacks a frame ID and field ID, so the engine must retain and validate those separately. Exclude payment, OTP and unrelated fields. A prompt alone is not proof of user approval.

The origin parser accepts a conservative ASCII HTTPS subset with explicit nondefault ports. Cross-origin frames, HTTP, IPv6 literals and noncanonical origins are unsupported. Multiple accounts per origin, password change detection, federated login, passkeys, dynamic forms and import need further UI and engine support. The trusted UI must distinguish an update from a new save before calling save. Store errors leave browsing usable.

## Sessions and sign-out

Configure WebKit with the persistent default website data store and reuse its session across views and launches. Cookies belong to WebKit. Normal site sign-out uses the site's supported UI. For browser-level sign-out or clearing site data, ask the engine to remove the selected site's website data and await completion. This does not delete saved Keychain passwords. Provide a separate explicit password deletion flow when implemented. Never copy cookies into identity or recovery records.

## Verification

Run cargo test -p identity --locked. Tests use synthetic in-memory credentials and simulate restart with a new page load. No real Keychain items or accounts are accessed. Live Keychain authorization, WebKit form insertion, sign-out, Google sign-in and process restart require separate integration tests on macOS with a dedicated test account and isolated test Keychain. Embedded Google sign-in may be unsupported by the provider.
