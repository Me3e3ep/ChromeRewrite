# Google account profile on new tabs

## Finding

There is no documented Google or WebKit API that returns the active Google website account, its name, email or avatar from a WKWebView session. Google account selection can differ by page, tab and time. A separately authorized ChromeRewrite account can supply profile data with consent, but cannot reliably establish which account a Google website is using. Do not present it as the website identity.

## Evidence

- [Apple WKWebViewConfiguration.websiteDataStore](https://developer.apple.com/documentation/webkit/wkwebviewconfiguration/websitedatastore) describes the default persistent store and nonpersistent stores. Sharing a store is intended to allow website data continuity. Actual Google session persistence and selection in this app remain unverified. The store supplies no Google identity contract.
- [Google OpenID Connect](https://developers.google.com/identity/openid-connect/openid-connect) describes an authorization request for the requesting client, including account selection with `prompt=select_account`. It does not identify the account selected in an unrelated website tab.
- [Google OIDC API reference](https://developers.google.com/identity/openid-connect/reference) documents `sub`, email, name and picture claims and the authorized UserInfo endpoint. Name and picture may be absent. Use `sub` as the stable identifier, since email can change. UserInfo requires authorization for the client.
- [Google desktop OAuth guidance](https://developers.google.com/identity/protocols/oauth2/native-app) describes native authorization and the embedded user-agent restriction, including WKWebView. Use a supported external authorization flow and PKCE for a native OAuth client.
- [Google macOS Sign-In integration](https://developers.google.com/identity/sign-in/ios/sign-in) documents restoring the app's previous sign-in and app-local sign-out. Signing out of the app does not sign out other services.
- [Apple ASWebAuthenticationSession](https://developer.apple.com/documentation/authenticationservices/aswebauthenticationsession) uses the system browser on macOS. [Ephemeral preference](https://developer.apple.com/documentation/authenticationservices/aswebauthenticationsession/prefersephemeralwebbrowsersession) requests isolated browsing and may vary by default browser. Neither establishes identity equivalence with the app's WKWebsiteDataStore.
- [Apple browser SSO support](https://developer.apple.com/documentation/authenticationservices/supporting-single-sign-on-in-a-web-browser-app) lets a browser handle authentication requests from other apps. It is a separate browser integration, with ephemeral-session obligations, and provides no Google account enumeration API.

## Options

| Approach | What it establishes | Trade-offs |
| --- | --- | --- |
| Generic avatar and Google account chooser | Navigates to Google’s chooser URL in the current web session, if Google permits it | No native name or photo. No additional consent or stored identity. Best-effort navigation for unknown, signed-out and multiple-account states. The chooser may redirect, reject embedded login or behave differently in live WebKit. |
| Explicit Google Sign-In for ChromeRewrite | The account selected and authorized for this app | Requires a Google Cloud OAuth client, consent configuration, supported macOS SDK or native OAuth integration, callback handling and secure credential storage if restoring sessions. Profile can differ from the website. Label it as the app account. |
| User-selected local label or image | User's preference for the browser UI | No verification of Google identity. Label as a local profile and allow removal. No Google consent needed. |
| Google Identity Services on a page we own | A credential issued to our registered web client after the supported flow | Cannot query Google website session state. Embedded sign-in is unsupported. Adds web origin and consent setup and does not solve account matching. |

## Recommendation

Keep the generic avatar and chooser for the website account button. Use the existing shared WebKit store for normal tabs and avoid hidden views, cookie or token inspection, private-page scraping and account inference from URLs. Offer navigation to Google’s account page so Google can handle selection if available. Live chooser behavior and embedded sign-in acceptance remain unverified. Do not assert signed-in or signed-out status without a supported signal.

If a browser account becomes a product requirement, offer explicit optional Sign in with Google for ChromeRewrite in settings. Use the supported Google macOS integration or native external authorization flow with only openid, email and profile. ChromeRewrite OAuth uses external system authorization and is independent of website login in WKWebView. Google may reject website sign-in in an embedded browser under its user-agent policy. Show a clearly labeled app account in browser settings or a separate browser-profile control. Never copy its identity into the website account button as if verified. Validate the ID token according to Google's guidance when a backend relies on it, including issuer, audience and expiry. Use subject as the key. Keep credentials in Keychain if needed and exclude them and personal data from logs. Account switching should explicitly select an account and replace the app profile only after successful authorization. Cancellation leaves the prior app state intact. App sign-out clears app credentials and cached profile data. Explain that Google website sign-out remains managed by Google.

Treat pictures as optional and potentially stale. Prefer an initial or generic icon when missing or expired. If fetching an authorized profile picture, disclose the network request, restrict it to trusted HTTPS URLs, bound response size and time, and cache only as needed. Clear cached images on app sign-out or switch and discard late responses for previous accounts. Avoid per-tab polling and additional WebViews. Share a small in-memory profile image across new tabs and release it with app profile state. A restored app account does not prove a live website session.

## Offline verification

Use synthetic fixtures and mocked authorization callbacks without real accounts. Cover no profile, missing name or photo, invalid or expired credentials, consent denied, cancellation, offline image loading, oversized images and stale callbacks after switching or sign-out. Test two distinct subjects with the same display name, changed email, multiple website accounts and app/website disagreement. Verify generic chooser behavior in unknown website state, no automatic sign-out claims, and no private information in logs. Check narrow and full layouts with long labels, keyboard access and accessibility labels. Check tab closure and unloading release view resources and that profile handling creates no hidden web views. The command sink can verify account clicks and every menu destination after selecting different tabs. Website sign-out and multiple-account behavior require future authorized integration checks because the offline shell cannot observe those states.

## Authorized integration checks

These require explicit authorization and a designated test account environment. None were performed here.

- Check whether Google accepts ordinary website navigation and the chooser URL in WKWebView, including redirects and any embedded-browser rejection. Record only sanitized outcomes.
- With designated test accounts, check chooser selection, switching between accounts, sign-out and differences between tabs. Do not infer native identity from the results.
- Check website session persistence across tabs, view release and application restart using the intended data store. Avoid inspecting cookies or tokens. Verify private or nonpersistent sessions separately.
- If app OAuth is later implemented, test external authorization, consent denial, cancellation, callback routing and app-local sign-out separately. Confirm the app account can differ from the website account. Google acceptance of either flow must be checked independently.

This research uses documentation only. No account was accessed and no implementation or live authentication was tested.
