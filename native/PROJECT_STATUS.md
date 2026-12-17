# NEST — native project status
Updated: 2026-12-16

## Stable web client
- main: PWA v1.0 RC3 (settings close and update controls).
- Native development stays in native/v1.1-foundation; no web code, deployment or Supabase schema changes in this phase.

## Native v1.1 alpha
- SwiftUI read-only dashboard and in-memory password-authenticated session, existing nest_read RPC.
- iOS 17+ targets, XcodeGen specification and WidgetKit extension.
- Small/medium home screen and circular/rectangular lock screen widgets; medium adds remaining counts for Alexey, Diana and shared tasks.
- Widget snapshot contains counts, day and timestamp only. Validates counts and expires at 30 minutes or midnight, whichever comes first. WidgetKit scheduling can delay rendering.
- GitHub Actions configuration: Swift tests on Linux/macOS, unsigned iOS simulator compilation and embedded widget verification.

## Verification
- 2026-12-16: Swift 6.2.1 Linux, 10 XCTest methods passed, zero failures. Exact Git blob hashes verified against branch: Package.swift cc5a246496b00139f88d42a66eeea6489b693efe; Cloud.swift 59fa440ff53ce31735d887e59c072ae040903fee; Models.swift 98238721bdbfdb8e85a7ad72bd26098db0014401; NestCoreTests.swift a25c63183c7c12b5003a3f8e7b126decc06f1652.
- GitHub Actions run and Apple SDK build not yet confirmed. No simulator or device test, signing, live cloud authentication or native writes attempted.
- Do not publish or merge as a finished iOS release.

## Next acceptance gates
1. Confirm GitHub Actions runs, fix compilation errors, verify widget embedding.
2. Simulator fixture UI and real-device signing with a test account; check App Group behavior.
3. Harden auth with Keychain and safe refresh, test offline read cache and account isolation.
4. Implement non-destructive native writes only after contract tests for revisions, nonces, conflicts and preservation of unknown JSON fields.
5. Improve navigation and configurable widgets; add interactive actions after writes are safe.
6. watchOS companion and complications; test paired-device synchronization and privacy.
7. Keep PWA operational throughout. No production data migrations without a separate reviewed plan.

Resume from this file if a development chat is interrupted.

## Auth foundation branch: native/v1.1-auth
- Adds refresh-token response validation, expiry/refresh threshold model, refresh RPC, private device-only Keychain vault, two portable tests (12 total expected).
- Vault not yet wired to FamilyStore: no persistent sessions or automatic refresh in the running app yet. Next: integrate rotation, logout, single-flight refresh, transient failures, and mock HTTP tests; then verify on Apple SDK and device. No live cloud requests or production changes.
- Foundation CI run 49863456803: portable core passed; iOS queued at last check. Auth branch requires its own CI.

## Auth integration checkpoint
- FamilyStore now restores opted-in Keychain sessions on launch; serializes operations with a busy gate; renews on expiry/one unauthorized read; persists rotated tokens before further requests; generation guards discard late results after logout.
- Explicit refresh rejection clears local credentials and widget; transient or ambiguous errors retain in-memory rows and session. Local logout does not revoke the independent PWA session. If Keychain persistence fails, automatic restore is disabled and UI warns; no disk task cache yet.
- 13 portable test methods expected; added explicit refresh-error classification tests. App integration, Keychain operations, refresh HTTP contract and device tests not yet verified. The previous foundation run still has iOS queued; no auth workflow run visible before this commit.
- Next: verify CI; test mock HTTP exchanges and UI lifecycle; then implement protected account-scoped offline cache. Do not merge into main or touch production data.

## Offline read checkpoint — native/v1.1-offline
- Auth CI run 49865165370: core successful; iOS queued at last check. Separate offline branch preserves auth CI.
- Adds device-private, protected atomic read cache (20 MiB limit, 7-day cold-restore window), bound to random per-login scope in Keychain, retained across token rotation. Previous Keychain format is readable but has no cache scope until renewal or fresh login. Scope validation prevents reuse by another login even if file removal fails.
- Displays last sync date/time and stale/offline status. Foreground and network reconnect trigger read refresh; pending refresh while busy is coalesced. Cached reads do not update WidgetKit timestamps or write to cloud.
- Three additional portable test methods (16 expected total). Actual iOS cache protection, network lifecycle and UI tests remain outstanding; no offline editing or upload queue yet. Cache directory may be purged by iOS; not a backup. PWA and production database untouched.
- Next: confirm CI, test Apple SDK, mock refresh/read HTTP and cache lifecycle; design write contract and durable outbox without production writes.

## Durable write queue checkpoint — native/v1.1-sync
- Write contract and in-memory outbox preserve unknown payload fields, immutable nonce and base revision; conflicts and malformed replies do not remove pending writes.
- Core CI on 1e0314e5: successful (run 49868108679); iOS was queued at last observation. Previous cancelled iOS jobs do not establish a compilation failure or success.
- Added NestOutboxFile (07c00c10): actor-serialized atomic persistence per login scope, bounded storage, complete file protection on iOS/watchOS, fail-closed decoding. Use one actor per scope in private Application Support; not yet wired into FamilyStore. Separate scope files are not shared across accounts. Logout/re-login recovery and cleanup policy still need design before enabling edits.
- Added three synthetic storage tests (e55fe070): restart and acknowledgement, scope isolation/corruption, concurrent enqueue. CI results for these new tests are not yet verified.
- Next: verify storage CI, implement mock-transport synchronization coordinator with immutable retries and explicit conflicts, then protected offline edit UI. Live write transport remains disabled; no Supabase changes, PWA changes, or real family data access. Test with Diana only after all features and local-device checks.

## Synchronization coordinator checkpoint
- Storage checkpoint cb6ff78: Core CI successful, run 49868951045; iOS queued at observation.
- Added NestSyncCoordinator (886ba01), injected transport only. Single-flight drain of a bounded initial queue snapshot, sequential acknowledgement persisted atomically; errors or cancellation before acknowledgement retain operation and nonce. First conflict stops drain and returns raw server response and pending operation. Actual duplicate suppression depends on verified server nonce semantics; no production writes enabled.
- Four synthetic tests (23415a4): exact replay after network failure/reopen, conflict preserving remaining queue, malformed response retention, concurrent drain and cancellation.
- New test results not yet confirmed. Explicit conflict resolution, account recovery, scheduling on network/foreground, lossless editable record projection, HTTP transport integration and UI remain pending. Choose conservative stop-on-conflict behavior for now; no automatic overwrite or discard.
- Next: verify Core CI and implement explicit conflict resolution with atomic replacement/discard, preserving the local draft and remote revision; confirm server contract from existing SQL. PWA and Supabase unchanged; Diana test remains last.

## Persistent conflict resolution checkpoint
- Coordinator checkpoint 4fa023e: Core successful, iOS cancelled (run 49869484221).
- Conflict snapshots now stored atomically with pending queue, validated against exact first operation. Subsequent drain returns persisted conflict without sending. Explicit choice is bound to nonce and exact reviewed raw response; resolution is serialized against network drain.
- Use remote archives the local payload and raw remote reply; submit reviewed full JSON archives both and creates a new nonce at the reviewed remote revision. Missing remote cannot be implicitly recreated. Both choices retain originals; no automatic merge or overwrite. Legacy queues remain readable.
- Archive capped at 20 conflicts, fails closed rather than deleting older history; archive export/cleanup UI and account recovery required before production use. Actual server contract search returned no matches; nonce semantics remain unverified.
- Four new synthetic tests added (beebd7f); new CI unconfirmed. Next: verify tests, add lossless read/write projection and fixture-based edit flow, archive handling and verified mock HTTP contract. No live write, PWA/Supabase change or Diana test.

## Lossless offline editing checkpoint
- Conflict checkpoint 0483568: Core successful (run 49869863106), iOS queued at observation.
- Added NestEditableRecord (53c4af6), raw read projection that preserves unknown JSON value bytes and rejects duplicate top-level keys, title/notes edits for tasks/events, occurrence-specific completion for recurring tasks. Existing production read cache remains read-only.
- Four synthetic tests (3b9f309) cover opaque fields, recurring dates, invalid source and durable offline edit.
- Added isolated SwiftUI debug fixture (0e492b2, 7b1f480), launched only via --offline-edit-fixture in DEBUG. Synthetic record and separate application-support directory; no cloud calls or family data. Save then restart/reload restores pending title/notes. Apple SDK compilation and simulator test not yet confirmed. One pending write per record: repeated offline editing requires additional staged-draft design.
- Inspected existing app.js lines 420–421: PWA calls nest_write with p_id, p_base, p_data, p_nonce, and nest_read rows carry id/rev/data. Server SQL and nonce deduplication still require direct verification; no live transport enabled.
- Next: validate latest CI, add durable editable snapshot and pending overlay, staged drafts/recovery, and mock-transport integration. Then connect the normal native editor only after safety gates, modernize iPhone dashboard/widgets/watchOS. Production PWA and Supabase untouched, Diana test last.

## Repeated offline edit checkpoint
- Previous lossless edit run 49871629273: Core and iOS cancelled; no verified result for that checkpoint.
- Added durable latest follow-up draft per pending record (b033e4e, e8c7e56). Compare-and-set against latest nonce rejects stale editors; in-flight bytes stay immutable. Acknowledgement atomically promotes the latest draft using confirmed revision and its previously unsent nonce, appending to the next drain. Intermediate unsent drafts are superseded by explicit newer saves, not separately archived.
- Conflicts freeze and archive latest staged draft as well as sent payload and server reply. Resolution must review the latest local version. Existing archive limit remains; no automatic deletion.
- DEBUG-only isolated fixture now allows repeated saves and restores latest local draft (cec88b2). Three synthetic tests added (da794e3). New CI pending; Apple SDK and real-device verification remain outstanding. Full payload promotion assumes server preserves submitted content; must verify SQL/nonce semantics and server transformations before enabling actual writes.
- Next: confirm Core on latest head, build durable lossless read snapshot and pending overlay, verify account recovery and mock HTTP integration. Main app remains read-only; no PWA or Supabase changes; Diana test at final acceptance.

## Unified offline projection checkpoint
- Repeated edit checkpoint 0073a5c: Core successful, iOS queued at observation (run 49871951493).
- Added full raw editable snapshot and scoped atomic protected storage (55bce2e). Rejects timestamp/known-row revision regression and wrong scope; freshness separately reported. Existing live read-only cache unchanged.
- Offline projection overlays newest local draft, identifies newer remote revisions and persisted conflicts as review-needed, retains pending records even if absent from snapshot. This is display-only, not an automatic merge.
- Accepted writes remain in durable receipts until a persisted validated cloud read reaches their acknowledged revision (b171149, 421ac38). Prevents immediate stale-cache rollback after acknowledgement. Receipts bounded at 200 distinct records, storage fails closed if full. Missing rows do not clear receipts.
- Three synthetic tests (d44c5f4) cover overlay, acknowledgement/read gap, scope and revision regression. Latest CI not confirmed.
- Remaining: wire snapshot/receipt reconciliation into mock workspace flow, review missing-row semantics and conflict-choice display, stable authenticated account recovery, confirmed server SQL/nonce behavior, normal editor integration, Apple SDK validation. No PWA/Supabase changes, no real data writes, Diana acceptance remains last.

## Account-bound workspace recovery checkpoint
- Unified projection checkpoint 34b1ead: run 49872849018, observed core success, ios cancelled.
- Session decoder now retains optional authenticated user.id (a632939); legacy sessions still decode, but cannot establish editable identity without verified user ID.
- Added project/user-scoped local workspace (1e577e8). Same authenticated user and project regain latest durable draft after re-login; different user/project resolves to a separate directory. Identity must originate from successful auth response or verified private session, never from email or unverified JWT. Refresh identity mismatch must block editable workspace in future app integration.
- Local workspace serializes restore, injected raw read reconciliation and compare-and-set title/notes saves. Newer cloud revisions do not silently overwrite drafts. No credentials or network calls inside workspace. Only one active workspace instance per identity; app must release on logout and guard late UI results.
- Three synthetic tests added (e588cfd); new CI not confirmed. This is not yet wired into FamilyStore or real auth lifecycle. Existing random read-cache scope untouched. Logout privacy, protected storage lifecycle, mock full-cycle synchronization, archive export and actual SQL/nonce semantics remain acceptance gates.
- Next: integrate injected sync coordinator in workspace, verify offline-save/re-login/retry/conflict/ack/read end-to-end with synthetic accounts, then implement normal iPhone UI and native feature integration. PWA and Supabase unchanged; Diana acceptance last.

## Synthetic end-to-end sync checkpoint
- Account-bound checkpoint 76b71e3: Core successful, iOS cancelled (run 49873168784). Workflow-level failure does not establish an iOS compilation error.
- Workspace now supports injected coordinator, bounded sync pass, persistent conflict inspection and explicit resolution (2eb59f4, 0f1d63c2). Selecting remote requires a fresh durable read at the exact reviewed revision. Missing remote and remote revision changed since review fail closed; dedicated resolution path remains pending.
- Added two end-to-end synthetic tests (7ac02ac): offline edit/repeated save/reopen, lost response after server commit, exact nonce replay, follow-up draft promotion and confirmed read; persisted conflict/reopen, stale-cache rejection, fresh remote choice and preserved archive. Synthetic server models expected nonce semantics, not deployed SQL. Latest test execution not yet confirmed.
- Next: confirm new Core run, examine iOS CI cancellation/runner availability, expand conflict flow and actual SQL contract verification, then build modern fixture-based iPhone UI. Normal app still read-only; no PWA/Supabase changes or real family data writes. Diana test last.

## Modern iPhone dashboard fixture checkpoint
- Synthetic sync checkpoint d5a4d57: Core successful, iOS queued at last observation (run 49879110414).
- Added isolated SwiftUI prototype, explicit DEBUG launch argument --modern-ui-fixture (79091e5, 662bd1d). Four functioning tabs: day, calendar, undated tasks and settings. Shared owner filter, day navigation, progress, events/tasks, collapsible completed section, semantic light/dark colors and theme selection, accessible controls. Synthetic local workspace only; no real cloud or widget calls.
- Title/notes editor saves through durable workspace and asks before discarding unsaved changes. Separate completion/undo control saves through workspace and preserves selected occurrence date (b24f1f6, 7d5642f, 758113f). Added one portable completion/undo test (01629b2).
- No new task creation, full field editor, list/entry UI, notification controls or real account integration yet. Theme is session-only in fixture. Seed data uses initial fixture launch date. New CI and visual Apple SDK/device tests unconfirmed.
- Next: confirm latest Core, investigate macOS/iOS runner cancellations, add task creation and full editor with durable base-zero records, then lists/notifications and reusable dashboard integration. Keep main app read-only until actual SQL/nonce and auth/backup safety gates; PWA and Supabase unchanged. Diana test last.

## Expanded task and event editor checkpoint
- Modern dashboard checkpoint e01ea33: Core successful, iOS queued at observation (run 49880175480).
- Added durable creation using base revision zero and a permanent UUID, with separate display revision for local records; cloud reads still reject revision zero (73fb4ff). Repeated edits retain the original base until acknowledgement.
- Added validated title, notes, owner, date, recurrence/end date, task priority and event start/end fields, preserving untouched PWA JSON fields (b48cdc8). Existing reminders and subtasks remain preserved; invalid combinations and recurrence changes that reinterpret existing completion are blocked.
- Workspace create/edit operations persist atomically, and the isolated DEBUG dashboard now has an add button and expanded task/event editor (fd45b91, 5b3b309, c36a239). Reminder/checklist editing, deletion and actual cloud writes are not yet enabled.
- Three new portable tests (2086a8a) cover durable base-zero creation/editing, validation, and field preservation. Latest Core and Apple SDK compilation not yet verified.
- Next: verify CI, add lists/checklists and reminders on synthetic data; test iOS build and actual SQL contract before enabling production editing. PWA/Supabase unchanged; Diana test last.

## Lists, checklists and reminder configuration checkpoint
- Expanded editor checkpoint 27f9c90: Core successful, iOS queued at observation (run 49880909532).
- Added list/entry creation, rename, completion and undo; parent validation and queue order preserve offline list relationships (688f1c0, 10844a4). Added lists tab in isolated DEBUG dashboard (2f58d62, c19c198).
- Task extras support task reminder time, event offsets 0/5/15/30/60/1440 minutes, timezone and up to 30 subtasks with completion. Untouched fields preserved; existing matching subtasks retain opaque values. Recurring-task checklist and missing-date reminder restrictions follow PWA. Extras editor reachable via task/event context menu (fe8ee6c).
- Added three portable tests (1287d92); latest CI and Apple SDK compilation unconfirmed. Actual notification scheduling/delivery, list deletion, reminder authorization and account integration not enabled. Existing production push service unchanged.
- Next: validate Core and Apple CI; implement notification occurrence planning and deduplication (avoid duplicate native/PWA pushes), widget/watch interaction with synthetic data, then full integration. Production PWA and Supabase untouched; Diana acceptance last.

## Reminder planning checkpoint
- Lists checkpoint 47c4c93: CI run 49882865526, observed core cancelled, ios cancelled.
- Added pure reminder planner and reconciliation (1b19d30): explicit recipient, recurring occurrence date, completed/deleted filtering, timezone, DST policy, event lead times, stable identifiers, bounded earliest-first pending schedule (48), removal/update delta preserving unrelated requests.
- Delivery defaults to existing PWA push or unavailable (no local schedules). Native local delivery only in isolated fixtures or after independently verified exclusive delivery handoff. No actual UNUserNotificationCenter scheduling, APNs registration, Supabase or production PWA changes. Avoid claiming cross-channel deduplication has been verified: actual subscription handoff and server delivery contract still required.
- Four synthetic tests (a5279ef), latest CI unconfirmed. Planner accepts confirmed records only by caller contract; never feed pending/conflicted projections. Seven-day default horizon requires refresh; DST and horizon policies need further device validation.
- Next: verify CI, add native widget interaction and watchOS fixture with privacy-safe snapshot and authenticated app handoff; complete production notification integration only after verified subscription handoff. Diana test last.

## Widget navigation and watchOS prototype checkpoint
- Reminder checkpoint fa4be0a: Core successful, iOS queued at observation (run 49883226922).
- WidgetKit medium summary links open corresponding family filter; small and lock-screen widgets open today's screen. Strict navigation-only URL validation, no IDs, credentials or write commands. Registered URL scheme in native project and added authenticated app navigation handler (6144fa2, a74e924, fbd2046, 6dd4937). Existing count-only snapshot stays privacy-sensitive.
- Account-bound completion review and workspace confirmation reject stale revisions, nonces, raw payload, other accounts and outdated days (66de153). No direct widget write action or live companion transport yet.
- Standalone watchOS synthetic agenda prototype and separate XcodeGen spec (d47f2ad, f2c134b). Family filters, progress, task completion/undo persisted locally, example event. Not embedded in iPhone app; no phone pairing, real data or complication target yet.
- Added two portable tests (714b1fe); new CI and Apple SDK builds unconfirmed. Next: validate latest Core and iOS/watchOS build, implement watch complication and privacy-safe phone/watch transfer fixture; direct interactive completion requires authenticated handoff and production safety gates. PWA/Supabase unchanged; Diana acceptance last.

## watchOS complication and companion protocol checkpoint
- Widget navigation checkpoint 56eaa56: Core and iOS cancelled in run 49883863528; new validation still required.
- Added count-only companion packet and channel-bound receiver (48e6c2c). Sequence rejects duplicate/reordered packets, newer clear packet prevents old summary restoration, expired summaries hidden, foreign channel refused. No credentials, task titles or IDs in packet. Trusted pairing and persistent receiver lifecycle still required; this is not yet a WatchConnectivity connection.
- Standalone watch fixture now publishes synthetic counts to its isolated app group and reloads WidgetKit complication timelines. Circular, rectangular, inline complications with expiry (79cc932, 1bcf463); isolated app group entitlements and embedded watch extension XcodeGen spec (a6e78ce, 0cafa98, 40e4e61). Not embedded in iPhone production target.
- Two new portable tests (6ea4e7f). Latest Core and Apple SDK builds not verified. Next priority: stop creating new components until latest CI results and actual iOS/watchOS build status established; configure companion pairing/transport in separate fixture, then interactive widget action with explicit authenticated review. Existing PWA and Supabase unchanged; Diana acceptance last.

## CI stabilization
- Core at 2549b47: 63 tests, zero failures (run 49884225461, job 153731153794, verified logs).
- 5c8a719 changes CI to cancel-in-progress: false, excludes status/README-only commits and adds unsigned watchOS build and embedded complication verification. Pending runs can still be replaced. New run 49886777129 pending at observation. No verified Apple build yet.
- Stop source changes until Apple compilation results are available. Production PWA/Supabase untouched; Diana acceptance last.

## First local Apple SDK build
- 2026-12-16: Alexey supplied successful local unsigned iOS Simulator Debug build log, Xcode 27.3 (27C47), Apple Silicon Mac. BUILD SUCCEEDED; ValidateEmbeddedBinary completed for NestWidgets.appex. Local checkout obtained from native/v1.1-sync after acd52b4; exact local HEAD not yet reported.
- Local macOS Core test output not yet supplied. iOS runtime, widget behavior, device signing, watchOS build and pairing remain unverified. Next: compile watch fixture, then run isolated synthetic UI fixtures. No production writes or Diana acceptance yet.

## First successful local watchOS build
- Alexey supplied Xcode 27.3 (27C47) watchOS simulator build log: BUILD SUCCEEDED; embedded NestWatchFixtureWidgets.appex validation completed with bundle version warning (extension 1.0 vs app 1.1.0). Both iOS and watchOS Apple SDK builds now confirmed for local checkout; exact SHA not supplied yet.
- c7ba998 and 65ba296 explicitly set generated plist CFBundleShortVersionString and CFBundleVersion from shared build settings in watchOS and iOS specs. Rebuild required to verify warning eliminated.
- Next: verify available simulator runtimes/devices, launch synthetic modern UI and watch fixture, test offline edits and local persistence. No paired transport or interactive widget completion verified. No production writes; Diana last.

## First iPhone simulator runtime checkpoint
- Local original successful build checkout confirmed acd52b4 by user's subsequent git pull. User installed iOS/watchOS 27.3 runtimes and generated both projects at 9fe9e0e. iPhone 18 Pro simulator launched com.stralevl87.nest with --modern-ui-fixture; screenshot confirms visible synthetic dashboard with family filters, daily progress, events, tasks and five tabs. Device Hub is the user's Xcode 27.3 simulator GUI. Exact rebuilt bundle revision and post-fix warning status not yet reported.
- Visual review: date/header appears partially obscured; secondary metadata contrast and family filter hit areas need review. Runtime functionality/persistence, watch launch, widget/complication behavior, and actual companion transport not yet confirmed. Next: consolidated synthetic UI smoke test, then watch runtime. No production data or Diana test yet.

## iPhone synthetic UI smoke test passed
- User explicitly confirmed 10/10 manual checks on iPhone 18 Pro simulator: family filters; task completion and undo; completed section; create task; edit title/date/notes; calendar/date navigation; undated section; list and entry creation; settings/theme switching; relaunch and persistence. This is synthetic UI acceptance, not production sync or real-device acceptance.
- Visual issues from prior screenshot remain: date/header legibility, secondary text contrast, family filter tap targets. Theme persistence, offline network isolation and reminder delivery not separately verified.
- Next: launch and test watch fixture, complication display, then address visual issues and implement isolated companion transport. Diana acceptance last.

## Watch runtime acceptance and first visual refinement
- User supplied Device Hub screenshot confirming standalone watch app launched on Apple Watch Series 12 (46mm) simulator. User confirmed 7/7 manual checks: scroll, owner filter, complete, counter/progress, undo, events, relaunch persistence. Combined synthetic UI manual checks: 17/17. Watch complication display and phone/watch pairing remain unverified.
- 23db8e6: modern iPhone fixture uses inline navigation titles, date strip before content, 44pt family filter buttons with selected accessibility traits, stronger row metadata, stored demo theme. Demo notice moved after day content; no live account code changed.
- f7b7c1d: watch fixture combines progress/count into one row, moves local demo label to footer, improves task title typography. No change to existing local completion storage.
- Rebuild and verify visual changes and post-version-fix warnings before continuing. Next: widget/complication runtime checks, isolated companion integration. No production writes; Diana last.

## Visual regression passed; isolated iPhone widget test package
- User confirmed both local Apple builds succeeded and grep showed no warnings/errors after version and visual fixes. All 7 visual/persistence regression checks passed (date, filters, contrast, prior records, theme persistence, watch compactness, watch completion). Total reported manual checks 24/24 across prior and regression suites.
- f5563ca adds debug-only NEST Demo small/medium WidgetKit configuration with separate summary key in the existing app group; production widget remains unchanged in release. d0c28aa publishes only synthetic count snapshots after fixture load/edit/foreground; demo widget links route to demo owner filter. 07d032b persists explicit modern demo selection in DEBUG builds across launcher opens. Explicit --normal-mode or --offline-edit-fixture clears demo selection and demo snapshot; release mode unchanged. App group permissions, compile, timeline refresh and routing must still be tested on simulator. No interactive completion yet.
- Previous simulator normal-mode launch showed HTTP 400 during session restore; not diagnosed, no real sign-in needed for synthetic testing. No changes to PWA/Supabase. Next: rebuild, test demo iPhone widget and watch complication, then isolated companion transport and interactive actions.

## Demo summary widget passed; interactive action fixture
- User confirmed 7/7 manual summary-widget tests: small/medium display, counts match, completion and undo update counts, owner links, demo launch without authentication. Total reported manual passes: 31 across suites.
- b3f77ad/054cec6: isolated three-task board with date and compare-and-set UUID version; two new portable tests for stale/duplicate actions, undo, invalid task/day and serialization.
- 9db0d7a: debug-only common AppIntent (openAppWhenRun false) and group file store with nonblocking advisory lock, atomic writes, fixed task IDs and day rollover. Separate from existing demo workspace and real account. Contention fails rather than overwriting. cf8953e/19676fd: matching demo settings screen. c10410b/68a379a/ef20b89: medium widget with direct completion/undo buttons; shared source in both targets. New UI and background execution not yet compiled/tested on Apple SDK. Tests not yet observed. This is an isolated action proof, not completion of existing family tasks or companion sync.
- Next: local iOS build, direct background widget action, repeated taps/undo and restart checks; watch complication and paired transport remain pending. No production changes; Diana last.

## Interactive widget accepted; consolidated shared workspace + watch companion package
- User confirmed all 8 isolated AppIntent widget checks (display, direct background completion, app stays closed, progress, undo, repeated taps, agreement with app, restart persistence). Total manual passes across successive suites: 39/39. 07fc0f8 fixes Swift flock name resolution; e6eddd8 distinguishes local storage errors. Initial unsigned build lacked usable shared storage; user reported successful launch after ad-hoc signed simulator build. Continue with CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual for simulator only.
- 81da652/6b2c61b: shared DEBUG workspace under app group, verified one-time copy of prior private demo records and queue, original directory retained; app reads/edits serialized with cross-process file lock. No live transport or account credentials. 33ecace/7a51de6: medium/large NEST · Задачи widget uses today's actual demo records, exact version token (SHA256 of payload, revision, nonce, ID and day); completion and undo through existing durable outbox. a266eed disables shared demo widget when switching to normal mode. Summary widget refreshed on writes, dashboard reloads on foreground. New integration not yet built/tested.
- cebdfbe/8bf4edd: bounded Codable demo companion request/reply and 3 portable tests. b11d714/47b68b9: DEBUG iPhone WCSession endpoint, phone authoritative exact-version completion and reload notification. 8b6d621/0be3300: separate linked watch simulator target NESTWatchCompanion (NEST Link), original standalone watch retained. Current link supports foreground request/reply only, manual refresh and reachability; no offline queued watch edits, background push, embedded distribution, or guaranteed delivery. Pairing and SDK builds unverified. No watch app data migration needed.
- 6e385a1 adds native/scripts/test-next.sh: local Core tests, signed iOS and both watch builds, installs over existing apps, starts demo phone and linked watch, prints pairs and logs. Run after git pull from native checkout. Does not erase/unpair simulators. Exact latest build and all new tests remain pending. If linked watch is unreachable, inspect simctl list pairs before any pairing changes. Test task widget, original list/record preservation, watch complication, phone/watch refresh/complete/undo, stale request and unreachable phone. Do not test Diana until final; no production PWA/Supabase changes.

## Consolidated local build and simulator pairing checkpoint
- 2026-12-17: user supplied complete test-next.sh output at 803f635. Local Core 68 tests, zero failures. Signed iOS, standalone watchOS and linked watchOS builds all BUILD SUCCEEDED. Linked watch metadata extraction warning (no AppIntents framework dependency) is nonfatal. Installs and launches succeeded: iPhone 18 Pro PID 85835, NEST Watch Companion PID 85849.
- Simulator pair ADA0EF1B-BAB2-42EB-AB10-DB7EAC260C9D links watch Series 12 46mm A7A06594-C3EA-49E9-9DA3-B69F9365271B to iPhone Duo 4F4200FA-460D-4C53-9368-1F29DDB09AC3 (shutdown). iPhone 18 Pro 2395A2F7-8BBB-4F1A-A154-1D2CDC8BB287 is not the paired phone. Use existing iPhone Duo for isolated linked test rather than unpairing or erasing. Its demo data is separate from the original 18 Pro; preserve both. Actual integrated widget/migration and WCSession runtime still unverified. No production changes; Diana last.

## Watch session activation blocker; linked bundle experiment
- User screenshots show Device Hub correctly paired iPhone Duo/Series 12, watch WC activation 2 with companion installed and reachable, phone WC activation 0 and no requests received. Manual activation button did not resolve. Phone installation/pair booleans are not reliable until activation succeeds. Transport not accepted yet; no data sync claim.
- e72b939/7ac4759/5c8ab8b add activation diagnostics, 9e4e450/8fb42a7/20a3ab5 add 12-second request watchdog and reply lifecycle status; user screenshot confirms diagnostics running. f346783 creates separate combined NESTLinked project with embedded watch target, 3e804d activates DEBUG demo session from UIApplicationDelegate at launch. 64bffb8 adds scripts/test-linked.sh, which generates combined project, adjusts only legacy named watch embedding copy phase for newer Xcode, validates embedded product identifiers, and installs on existing Duo/watch pair without reset. New build and activation unverified; separate projects retained. No production or Diana changes.

## Linked simulator runtime remains blocked
- User reports no change after linked project experiment. Supplied output confirms paired simulators active/connected, linked XcodeGen project generation and one embedding phase processed; final linked build/install output was not supplied. Do not mark linked build or transfer as successful without log verification. Earlier phone activation 0 vs watch 2 persists by user report. Next: verify linked.log and actual installed bundle, restart only Duo and paired watch without erase/unpair; if activation still fails, defer actual WatchConnectivity runtime acceptance to physical paired devices and continue other native functionality. Simulator transport failure cause remains unconfirmed.

## Offline watch workstream (simulator transport deferred)
- User confirms reboot did not resolve WC connection. Defer physical bidirectional transport acceptance; no more pair reset/rebuild loops. Last verified total remains 68 Core tests, 39 manual passes, three successful separate builds; integrated widget runtime and linked exchange pending.
- 4507b4d/da1db38 add portable NestWatchOfflineState with validated last confirmed list, durable desired-state queue, explicit pending/attempted flags, local undo before send, exact version checks, day isolation, conflicts and explicit conflict discard. Lost reply resolved by fresh read; no blind toggle retries. 1da179b adds four regression tests. f426993 integrates atomic watch-local file persistence, pending badges, fresh-read-first drain, timeout preservation, conflict UI and independent --offline-companion-fixture with three synthetic records and separate cache file. Actual WC transport still unverified; offline fixture does not contact phone. No automatic background delivery guarantee. New tests/build not yet observed.
- scripts/test-watch-offline.sh runs Core and signed watch build, installs over existing linked watch app and launches isolated offline mode. Check complete/undo, pending counter, restart using same flag, no phone dependency. Continue reminders/backup after acceptance. Working PWA/Supabase untouched; Diana last.

## Local notification and backup workstream
- User confirmed the isolated offline watch test runs and works (general confirmation, not an itemized 8/8 report); physical phone/watch exchange remains deferred. Do not increment individually verified manual total or claim new automated counts without logs.
- 961a21b/bda0452 allow base-zero tasks in isolated reminder previews only, with one regression test. 16dae95 adds iOS local notification authorization/status, a single 15-second test notification, prefix-limited cancellation and seven-day per-person plan preview. Actual task automatic delivery not enabled, including widget edits. Existing PWA push remains untouched.
- 5848921/3a27c87/991e21c capture full raw snapshot plus pending writes, staged drafts, receipts and conflicts in scope-bound JSON, no credentials. 975b58b restores only into a new isolated directory after staged validation, never replaces live data. d063e38/e688540/9fa49bb add demo export/import preview and recovery screens, 94ee7e1 adds two regression tests. No automatic merge of recovered records or production restore. New tests and iOS build not yet verified.
- scripts/test-iphone-data.sh runs Core tests and signed standalone iPhone build, installs on original 18 Pro without erasing. Next manual acceptance: existing data preserved, integrated task widget check, notification permission and 15-second delivery/cancellation, preview owner/completed filtering, JSON export/import, isolated recovery and rejection of malformed files. No Diana or production changes.


## Consolidated native demo package — 2026-12-17
- User explicitly passed all 12 iPhone regression checks: notifications 4/4 (authorization, 15-second home-screen delivery, cancellation, seven-day preview opens); backup 5/5 (export, import, preview, isolated recovery, unchanged originals); regression 3/3 (old tasks/lists retained, real demo task widget renders and completion reflects in app). Combined with prior 39 individually confirmed checks = 51; offline watch general acceptance separate. Latest exact automated test count still not supplied.
- User requests large batch, no intermediate manual testing; will test later. Keep Diana final, production PWA and Supabase unchanged.
- 8780b85/a62d863 add reversible deleted flag edits with existing raw payload/base/nonce guard. PWA app.js lines 210, 403 use same tombstone flag, repeated series deleted whole; list entries are hidden if parent deleted (line 36). c996717/0b3a4ae/555d3fc add confirmation, task/event/list/entry deletion, trash count and restore UI. No hard delete/cascade. e29a707 adds three tests (series, stale editor, durable restoration, child preservation).
- 6268dc4/85053a4/7db8644/1db7012/960a4ae add offline search by title, notes, subtasks, person, type, date/parent name; hidden/deleted records excluded. Existing task/list editors used. One regression test.
- 73b1196 prepares validated raw read API (not called by live writable UI). a0d74c7 rejects unexpected authenticated account change on refresh. PWA RPC request/reply verified from app.js 420–421; deployed SQL/nonce idempotence and metadata handling still unverified (repository SQL search returned no result). No live write transport enabled; production native screen remains read-only.
- 7fe2b52/14c8b50/9e91dfe add independent single-window native Mac demo with shared Core, separate private synthetic data, create/complete tasks, family filters, date, undated list, search, reversible trash. No cross-device sync or full Mac feature parity yet.
- 85ff484 adds scripts/test-full-demo.sh: Core + signed iPhone, both watch builds, Mac build; install original 18 Pro and watch offline fixture, launch Mac demo. No pairing modifications, real auth, cloud changes or data reset. Stop on first failure, logs retained. New package uncompiled locally by user; 4 newly added tests, runtime not yet verified.
- Next large acceptance: check complete build output; trash/cancel/restoration including repeat series and lists with children, search filters and hidden parent entries, previous notification/widget/backup regression; Mac add/complete/undo, date/owner, search, trash, restart persistence; offline watch regression. Physical WC transport still deferred. Actual reminder delivery from task schedule, cloud write contract, full authenticated editor/conflict review, native deployment and real Diana test remain outstanding.

## Local full demo build verification — 2026-12-17 17:35
- User supplied terminal output: ca2bf84 Core 75 tests, zero failures; iOS build/install/launch succeeded. At 59d8506, Core 79 tests, zero failures; all four signed local builds (iOS, standalone watch, companion watch, macOS) BUILD SUCCEEDED. Nonfatal AppIntents metadata extraction warnings on companion and Mac. iPhone 18 Pro and offline companion installed/launched (PIDs 97169 and 97180), full demo script completed, Mac open command returned successfully. Mac runtime/UI and trash/search manual acceptance still pending. 51 prior individually confirmed manual checks; offline watch general acceptance separate. No claim of paired transport success or production sync. Next: batch manual acceptance of new features, then safe cloud contract work. Diana last; no production changes.

## Priority ordering across native demos
- User asked whether important untimed tasks rise and stand out, approved unified native priority behavior. Existing PWA already sorts active tasks by high priority and displays 'Важно' (app.js 215–216); production PWA unchanged. Two priority levels normal/high retained.
- 093c508/56a86e7 centralize orderKey/precedes: active timed tasks/events chronological, then active untimed high tasks, then regular, completed tasks last; empty or invalid clocks treated as untimed; stable title/ID tie break. 5464104/9ac078c persist optional task time only with date and expose in editor, preserve existing raw data, clear time when date removed. b341c80 groups timed agenda, all-day events, untimed tasks and collapsible completed section; highlights important active tasks with orange flag, accent stripe, title emphasis; backlog uses same comparator.
- b55a1dd/c48d69a propagate priority in shared tasks widget; b3fcafa/bb14229/963b37f add backward-compatible optional priority/time wire fields, sort offline overlay without losing queue. 31f7db5/3f52582 update watch screens; existing offline fixture cache stays intact (old cached items without priority remain ordinary, fresh seed has one high). 2a145cc adds Mac create priority checkbox, toggle flag, sorted undated view; 898aa2e read-only iOS flags. Actual paired WC runtime remains unverified. Production web and cloud untouched; native task time semantics with PWA still require compatibility check before enabling writes.
- 7fb6087 adds 3 tests for order, task time/priority edits and watch cache. Prior verified full build 59d8506 79 tests passed; new code/build/test count not yet confirmed. Use existing scripts/test-full-demo.sh for one combined build. Previous 20-item manual checklist still pending; include priority/time regression and preserve existing data. Diana final.

## Native-first synchronization preparation
- User confirmed final goal is native Apple ecosystem (iPhone, interactive widgets, Watch, Mac); PWA temporary until successful safe migration, not a parallel product. Do not remove working PWA before native acceptance or change deployed database without verifying contract. Diana final.
- bbb7e80 adds native/sql/inspect-native-contract.sql, a read-only PostgreSQL transaction returning function definitions/signatures and execution rights for nest_read/nest_write, nest-prefixed table RLS, policies and constraints. No data rows or mutations. User must run in Supabase SQL Editor; deployed SQL not accessible here. Review nonce idempotence, auth/household isolation, metadata normalization and revision rules before real write transport.
- 3187a7d/5e13a76 add NestWorkspaceTransport and guarded bounded syncCycle: one serialized drain and validated read from the same injected transport, durable snapshot/receipt reconciliation, report of accepted/remaining/conflict. No automatic unbounded retries. 25631ae adds an end-to-end two-device local conflict choice regression test.
- a2200b3/3366aec/cf9b68a add DEBUG isolated mock multi-record server and Settings > Тест двух устройств: two independent local workspaces, simulated offline, lost reply after commit with immutable nonce replay, conflict comparison and explicit server/local choice. This is a simulated server only, no production login or network writes. New lab runs use new isolated roots; existing demo and real data untouched. New code/build/test not yet verified; expected 83 tests if all compile. Previous confirmed 79/79 at 59d8506; priority package 8e22bfb not yet confirmed. Use test-full-demo.sh for consolidated build; verify earlier manual checklist plus priorities and sync lab. No physical Watch transport claim.


## Verified deployed Supabase contract (user CSV 2026-12-17)
- User supplied full native_contract export. public.nest_read returns id uuid, rev bigint, data jsonb for the family determined by nest_members.user_id=auth.uid(). nest_write takes p_id uuid, p_base bigint, p_data jsonb, p_nonce uuid, validates object/ID/type/title and jsonb text length <=24000, serializes family:item via advisory transaction lock, checks last nonce, checks base, increments exactly 1, upserts. Both SECURITY DEFINER, search_path empty, authenticated EXECUTE true and anon false. Six nest tables RLS enabled; no policies returned by query; not a complete grants/trigger/other RPC audit. No server modifications.
- Important limitation: only latest nonce per item, not historical receipts. Same nonce immediately replayed gets last revision; after another writer changes same item, old retry conflicts. Client must keep immutable payload/nonce and require explicit review. Server does not add modified/rev inside JSON; separate rev authoritative. Native metadata/alerts compatibility still needs review. RPC membership is resolved afresh; current API does not expose/pin family ID.
- 076e272/740905e require exact base+1 acknowledgement and bound reply size. a6a90cd/72c7cf0 adapt simulated servers to last-nonce semantics and add lost reply/intervening remote write regression. 4548955/a8dd991 prepare internal raw HTTP RPC transport with session expiry, project/user identity, rotation and logout generation guard; not instantiated by real app, no live writes. 6958de3 adds two URLProtocol stub tests, no external calls. New test count expected 86 (79 confirmed +3 priority +1 bounded sync +1 late replay +2 HTTP), not verified.
- bc3bed6 draft optional additive family-pinned RPCs (scope/read/write), lock membership row during request, invoke existing functions; no records/tables/old RPC modifications. Draft not applied, not wired to client. Recommended before live offline writes to prevent pending changes targeting a different family if membership is changed. Next: compile all, test sync lab, review/deploy scoped contract only with explicit user action, bind native workspace to family ID, integrate authenticated editor and sync lifecycle. PWA continues until native acceptance; Diana last.

## Family-scoped native preview preparation
- Re-read exported Supabase contract: nest_members PK user_id, nest_items PK (family_id,id); v1 functions resolve membership each call. Additive SQL draft uses membership row lock during delegated RPC, empty search_path, authenticated-only execute, no old functions or rows changed. a202471 switches to CREATE FUNCTION (fail if already exists) rather than replace; not applied. Review before executing once; user must explicitly run in own SQL Editor. No server writes from this session.
- a933a2c/b68a284 add optional family ID to account identity, separate project/user/family directory, storageScope family UUID (legacy demo remains user UUID), backup family/user binding. c070ef1/0c3c5e7 prepare scoped raw RPC read/write, including p_family in immutable wire envelope; prepared write actor remains internal, not used by app. 80cefaf adds stub integration and cross-family/user backup rejection test. New expected Core total 87; last confirmed 79. No claim build/tests passed yet.
- 52dfb82/a5552c5 add explicit DEBUG --family-preview read-only login/dashboard, server-derived pinned family ID, current-day calendar/undated/list/search/priority UI, refresh with session identity guard, no persisted credentials or records, no publication of real data to shared widget storage. Demo activation excluded; demo data retained. Existing normal legacy read-only view remains unchanged. Not full editable UI or production sync. Next: run full demo build, verify 87 tests, deploy additive SQL only after reviewing, launch --family-preview on original simulator, sign in locally (never send credentials to chat), compare actual data with working PWA. Then integrate scoped durable write lifecycle/conflict UI, notifications and actual widget/watch/Mac shared family access. Diana final; PWA temporary until acceptance.
