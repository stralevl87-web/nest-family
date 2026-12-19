# NEST 2.0 — iPhone widgets, build 3

No SQL migration, no Watch changes and no new app permissions. Existing bundle ID and App Group are unchanged.

## Widgets
- Today: small/medium/large plus Lock Screen circular/rectangular; personal/common or all/adult selection, progress and next event. Schedule includes the ordinary recurring event/calendar stream, not independent availability blocks.
- Schedule: medium/large and rectangular Lock Screen widget; future occurrences with times. Event titles default to hidden; enable through Edit Widget. Lock Screen never shows event title.
- Quick actions: small opens in-app actions menu; medium links to task/event creation, expense form, and file-destination selection. The selected photo/PDF destination must be an existing file card (or create one inside a folder). No writes happen from the widget.
- Favorites: mark a subfolder favorite via its star in the app. Small shows the first match; medium/large shows several. Configure scope in Edit Widget; a tap opens the validated starred folder.
- Expenses: small/medium, pick BYN/USD/EUR/RUB and opt in to displaying month total. Open Expenses once to load the account-scoped ledger; it must have an initial acknowledged base. Small taps open add-expense form; medium widget background opens expenses and its button opens add form.

Widget data is local, read-only and periodically refreshed by the authenticated iPhone app. It contains bounded event/folder titles and dates, counts and currency totals but not credentials, notes, files or raw payloads. Sensitive widget contents use privacySensitive; shown titles and amounts are individually opt-in where relevant. Sign-out clears shared snapshots; iOS may delay WidgetKit refresh. Agenda/favorites display same-day cached data with stale timestamp; expense data expires after 24 hours or month change. WidgetKit controls update frequency; no continuously live guarantee.

## Verify
Run from native:
```sh
swift test
bash scripts/install-family-iphone.sh "DEVICE_ID"
```
The user must compile on Mac; no Swift/Xcode in this editing environment. The install script uses the same development team and installs over the app. If existing widgets do not pick up the new per-widget settings after updating, remove only those widgets and add again (do not uninstall NEST).

Open NEST, select a personal profile, create a synthetic upcoming event and favorite folder, open Expenses. Add five widgets using the iOS gallery. Long-press each widget to change filter, title visibility or currency. Check routes on cold and warm launch, separate accounts, dark/light appearance, lock screen, cached offline display and sign-out. The small quick widget is a launcher, not four independently tappable actions.

Not implemented: direct interactive completion from a widget, true background server sync while app is closed, camera import from the widget without opening NEST, availability blocks on the schedule widget, Apple Watch changes. No database writes or schema changes made by this update.
