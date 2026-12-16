# NEST v0.7 — deployment and acceptance

The v0.7 branch is staged. Production main remains v0.5 until the existing reminder issue is diagnosed. No user data or VAPID/cron secrets were changed.

## First: diagnose the existing reminder issue
Run supabase/diagnose-reminders.sql in Nest Family SQL Editor. It is read-only. Inspect the single diagnosis result:
- cron_jobs: active schedule exists.
- cron_runs: recent successful launches; this alone does not prove HTTP success.
- http_responses: HTTP 200 expected; 401 means authentication mismatch or gateway rejection; 500 means inspect Edge Function logs and RPC error.
- latest_task: original due calculation should be 1 for an unfinished one-off task with valid reminder time; matching_devices should be at least 1.
- log: accepted is push provider acceptance, not guaranteed device display.

If the ten-minute delivery window has elapsed, do not interpret due_now=0 as an error. Use original-time calculation. Create a new test after diagnosing. Do not claim a reminder manually from SQL: doing so reserves it without sending.

## Next: install v0.6 health RPC
Execute supabase/migrations/20261216_nest_health.sql. Expected result: NEST health migration OK.
It is a family-scoped authenticated read-only function; no device endpoints, access tokens or secrets are returned. Existing tables and tasks remain unchanged.

## Publish v0.7
Merge release-v0.7 into main only after existing reminder delivery is verified. Do not reinstall or clear local storage. Restart PWA after Pages deployment; Mac hard refresh if necessary. Version: 0.7.

## Acceptance
1. Existing v0.5 features and data remain available.
2. Settings > Diagnostics: family device counts and recent dispatch history.
3. Settings > Appearance: switch light/dark/system; compact cards; collapse completed tasks; preferences are device-local.
4. Edit task/event > Copy: new draft, new ID on save, cleared reminders and completed state; original untouched.
5. Edit incomplete one-off task > Tomorrow: confirmation, date changes, reminder time stays.
6. Today > Next 7 days: upcoming tasks/events including repeats, honors owner filter.
7. Settings > Backups: manual snapshot, export; first daily write or incoming update saves prior state when possible. Up to 7 snapshots, capped at 750,000 JSON characters. These are device-local, not a cloud disaster-recovery solution. Export important snapshots. Import/automatic restore not included.
8. Test offline, conflicts, completed/deleted task notification cancellation, multiple offsets, recurring tasks, and two different family accounts.

## Checks
39 client smoke assertions passed in an isolated JS environment, plus app and service worker syntax checks. Run node tests/smoke.cjs locally. SQL and live iPhone testing are still required. Automatic notification retry and confirmed delivery remain unresolved until actual server diagnostics are available.
