# NEST native — foundation (v1.1 alpha)
 
This is an initial source-only iOS companion, not an installable or signed release. Existing PWA and Supabase schema remain unchanged. The app reads existing nest_read RPC after password sign-in; it contains only the already public Supabase project URL and publishable key. No native writes, password persistence, refresh-token persistence, push, Siri, or watchOS app yet. Reauthenticate when the in-memory session expires or the process terminates. No offline record cache yet. The summary widget shares only counts, date and timestamp through App Groups, no titles, credentials or record IDs. It marks stale summaries after 30 minutes at timeline entry time; system scheduling can delay this. Sign-out clears the snapshot.

## Build on Mac
Requires a compatible Xcode with iOS 17 SDK or later, XcodeGen, and Apple signing team with App Groups support. Check Mac compatibility before installing or buying a developer membership.
From this directory: swift test; xcodegen generate; open NEST.xcodeproj. Select your own team and unique bundle identifiers if needed; update both entitlements and WidgetSnapshot.group to match the registered App Group. Select a simulator first; use only a test account, and then a signed real iPhone. Xcode project generation, compilation, signing and device tests have not yet run in this environment.
 
## Next
Core unit tests; native build and fixture UI; real read-only connection; account/session hardening with Keychain and safe refresh; local queue and conflict-safe writes preserving full JSON; interactive App Intents; next-event and family filter widgets; native notifications and watchOS companion. Do not claim full iOS parity or installability before tests. Do not merge native sources into the PWA publication branch until reviewing whether Pages would expose build-only files; no credentials or family data in source control.
