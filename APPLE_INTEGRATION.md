# NEST — Apple integration (planned)
 
## Goal
Keep the existing web/PWA and Supabase as the common family system. Add a native iOS companion and a watchOS app; widgets are not available directly from a PWA. Preserve existing accounts, task IDs, permissions and offline data. Do not expose service_role keys or family data in the repository.

## v1.1 — iPhone and widgets
- SwiftUI app using the existing family auth and API; Keychain for session secrets; shared, minimal widget snapshot in an App Group.
- Home Screen widgets: small Today/progress and Next event; medium interactive task list; optional large family agenda. Lock Screen compact count/next event. Per-widget filters: mine, spouse, shared, all.
- App Intents: explicit task completion and quick add; repeated occurrence date and revision checked, stable nonce for retries; show pending/error rather than false success.
- Adaptive native appearance (light/dark/tinted), clear typography, accessible labels and tap targets. No sensitive titles on Lock Screen by default; user can opt in. Demo fixtures only in screenshots.
- Timeline refresh under WidgetKit budget: refresh on local changes, app launch and supported system opportunities; no promise of real-time remote updates. Show snapshot timestamp and stale/offline state.

## v1.2 — Apple Watch
- watchOS SwiftUI companion: Today, Next, quick complete, quick add by dictation; use same account and server contract. WatchConnectivity for sync when available; test independent connectivity separately.
- WidgetKit Smart Stack widget and complications (circular remaining count, rectangular next item, inline when supported). Respect complication size, privacy and refresh limits.
- Test on actual paired devices, offline and reconnect, two-account simultaneous changes, repeated tasks, timezone transitions, stale snapshots, and revoked sessions.
- Investigate native APNs separately; existing PWA push subscription does not automatically transfer to a native app. Avoid double notifications.

## Delivery prerequisites
Xcode on a supported macOS, device signing, app and widget extension targets, App Groups, Watch target, appropriate provisioning and distribution. Apple Developer Program is normally USD 99/year for distribution; verify enrollment eligibility and supported capabilities before purchase. Do not publish to App Store without explicit user approval. No native app or widget implementation is claimed by this plan.

Apple documentation:
- https://developer.apple.com/documentation/widgetkit/
- https://developer.apple.com/documentation/widgetkit/creating-accessory-widgets-and-watch-complications
- https://developer.apple.com/documentation/widgetkit/keeping-a-widget-up-to-date/
- https://developer.apple.com/programs/whats-included/
