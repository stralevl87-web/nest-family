# NEST 2.0 — family acceptance candidate

This branch is based on the installed native/v1.1-sync line. Do not deploy or merge until tests and household acceptance pass. The user reported successful installation of the three additive cloud modules and their SQL smoke tests. Do not rerun the one-time installer. App identifiers, signing, PWA and Apple Watch are unchanged.

## Implemented
- Five family folders on the Day screen, available to both parents: Лёша, Диана, Варя, Эля, Общие.
- The agreed 28 starter categories. Stable category IDs; titles can change in future migrations.
- Multiple checklist lists per category, using existing list/entry types, local workspace and revision/nonce-based sync.
- Optional list-entry notes, HTTP(S) links and duration. Old unfiled lists remain in Lists. Existing unknown JSON fields and tombstones retained. Both parents can edit all family folders.
- Shared iOS/macOS folder and list UI.
- Core schedule model: one-time or weekly blocks, excluded dates, start/end, shared titles and times, overlap detection. No visibility setting.
- Recurrence-aware month calendar with family markers.
- Native checklist-to-task links with deterministic IDs and shared completion projection; one task per source, non-repeating. Native-only status projection until web client is updated; titles are copied at scheduling, not mirrored. Deleting a task does not delete its source entry. Restore deleted linked tasks in Trash rather than creating duplicates.
- Optional one-time local account-scoped profile selection for default personal + shared agenda. Full family access stays unchanged. Each device needs its own initial selection.
- Device-local rest timer with 36 preset activities in six collapsible groups, adjustable durations, optional custom quick activity, and personal list entries in Rest/Leisure categories. One active timer per account/device, persistent deadline, pause/resume/stop, compact Day panel and permission-dependent local notification. No automatic checklist completion or spouse alerts.
- Native attachment import from Photos and Files, in-memory PDF/photo preview, private Storage bucket and membership-scoped RPCs. 10 MiB per file; HEIC and oversized images are converted to JPEG where possible. Both parents can hide/restore attachments; no physical deletion or public URLs generated. Upload requires an already synchronized entry and network access; retries retain an immutable ID while the attachment sheet remains open.
- Shared revisioned category layouts: add, rename and reorder existing categories without changing identifiers; no category deletion. Category editor requires network. Known layouts are cached by account, and custom category IDs referenced by lists remain reachable if the server is unavailable. Move lists between spaces/categories or back to ordinary Lists using existing offline outbox; list/entry IDs and attachment references stay unchanged.
- Local-first ordinary tasks/events/lists: network waits no longer hold the local storage gate or disable the editor. Immutable writes, durable follow-up drafts and acknowledged receipts are kept distinct. New edits are projected from current durable state after exchange.
- Device/account-scoped atomic editor drafts, stable creation IDs, restored unfinished text, explicit handling of stale or unreadable drafts. Shared full task/event editor on Mac and iPhone.
- Foreground sync cadence: pending changes checked every second when permitted, ordinary cloud refresh after 12 seconds, bounded retry backoff and wake on connectivity/foreground. Cold offline reopening uses a private Keychain family binding verified online within the preceding seven days; first launch after upgrading must verify online.
- Compact Day screen and two-column schedule with editable recurrence exceptions.
- Thirty-four added core test methods (expected 156 total if baseline was 122); newest code not yet compiled or run on Xcode.

## Pending acceptance and known limits
- Verify actual two-parent category updates, conflict handling, and moves on devices.
- End-to-end acceptance of personal/common Day filtering and task/list linking; web client parity.
- Verify shared schedule on devices. Both parents see all schedule titles and times. Only the owner can edit their periods. Keep schedule separate from ordinary events and creation notifications.
- Verify timer builds and on-device notification delivery, including lock screen, permission denial and app restart.
- Verify with actual authenticated Storage upload/download, a second parent, and an unauthorized account before uploading personal documents. No automatic cleanup of hidden files or incomplete reservations yet; no persistent offline attachment cache.
- Tests of actual cloud synchronization between the two accounts; old PWA may display filed lists in its flat list view. No secret or private file data should be added to ordinary JSON list rows.
- Native push/Apple Watch unchanged.

## Local verification in a separate worktree
```sh
cd ~/NEST-native
git fetch origin
git worktree add --track -b native/v2.0-family-spaces ~/NEST-v2 origin/native/v2.0-family-spaces
cd ~/NEST-v2/native
bash scripts/check-family-release.sh
```
The existing worktree remains on the installed release branch. Do not install this development build merely to run tests. Check expected total of 156 core tests if the baseline is 122. No cloud calls should occur during these unit tests.

Before release, verify on the actual devices:
1. Successful full build and core test run, then install over the existing app without uninstalling or clearing data.
2. First launch online; correct account, profile and previous records.
3. While a cloud exchange is active, create an event, add a list entry and edit a pending task. Check that the latest edit remains visible and reaches the other device.
4. Turn off connectivity, type a draft and close/reopen; restore and save it. Reconnect and confirm exactly one new record. Verify remote concurrent edits retain an explicit conflict.
5. Both parents: folder creation, category ordering/rename, list moves, linked completion, schedule recurrence/exceptions, timer lock-screen alert, synthetic photo/PDF upload/preview/restore and widgets.
6. No actual health records until authenticated storage access and outsider denial have been verified. Attachments, category configuration and schedule changes currently require network access; ordinary task/event/list edits use the offline queue.
7. Keep stable worktree and signing unchanged; no Apple Watch build or PWA changes.
