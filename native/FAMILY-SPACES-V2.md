# NEST 2.0 — family spaces, development milestone 1

This branch is based on the installed native/v1.1-sync line. Do not deploy or merge until tests and household acceptance pass. No SQL migrations, app identifiers, signing, production data, PWA deployment or Apple Watch changes in milestone 1.

## Implemented
- Five family folders on the Day screen, available to both parents: Лёша, Диана, Варя, Эля, Общие.
- The agreed 28 starter categories. Stable category IDs; titles can change in future migrations.
- Multiple checklist lists per category, using existing list/entry types, local workspace and revision/nonce-based sync.
- Optional list-entry notes, HTTP(S) links and duration. Old unfiled lists remain in Lists. Existing unknown JSON fields and tombstones retained. Both parents can edit all family folders.
- Shared iOS/macOS folder and list UI.
- Core schedule model: one-time or weekly blocks, excluded dates, start/end, full or busy-only visibility, overlap detection. No third hidden option.
- Nine new core tests.

## Not yet implemented or deployed
- Editable categories and moving existing lists.
- Account-aware personal/common Day filtering, calendar markers and task/list linking.
- A deployed schedule endpoint and UI. Busy-only titles must be redacted on the server before sending to the other parent. Do not store these blocks as ordinary family events; those are visible through legacy reads and can trigger creation notifications. Bind ownership to authenticated account IDs, not a client-selected profile.
- Real timer start/pause, persistence and local notification.
- Private Supabase Storage for PDFs/photos, authenticated family-only access, attachment metadata and cleanup.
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
The existing worktree remains on the installed release branch. Do not install this development build merely to run tests. Check expected total of 131 core tests if the baseline is 122. No cloud calls should occur during these unit tests.

Before release: check both parent accounts, folder creation, checklist, edit, delete/restore, restart/offline, existing data and widgets. Confirm native builds and signed-device installation. Additive migrations only and never apply without checking the production schema.
