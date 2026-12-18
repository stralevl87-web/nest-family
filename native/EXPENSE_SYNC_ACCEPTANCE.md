# Expense sync acceptance — isolated first
Do not execute expense-sync-draft.sql in the existing family project. No production RPC is enabled by the new client yet. The draft requires an isolated Supabase project with the reviewed nest_members(user_id, family_id) contract and test accounts.
 
## Local verification
1. Run scripts/check-expense-demo.sh, then scripts/check-mac-expense.sh. The former runs all Core tests, including ExpenseSyncTests.
2. Verify both CSV buttons on Mac and iPhone, with populated and empty filters. Full CSV includes every active booked operation across dates and currencies; JSON remains the backup format.
3. No real data or credentials in test logs. Do not reset previous demo ledgers.
 
## Backend verification before any real family connection
- Confirm the deployed membership schema, function ownership, fixed search_path, direct table denial and grants in the isolated database. Test two authenticated members of one test family, a member of a different family, anonymous and removed membership.
- Assert revision zero read, first write, identical nonce replay even after another write, nonce/payload mismatch, stale revision conflict, concurrent first writes, auth renewal and revocation. Test malformed/oversized payloads. Verify no access to another household even with a forged p_family.
- The draft currently checks envelope/shape/size, not full domain invariants against malicious authenticated clients. Add server validation for record IDs, recurrence uniqueness, refund references/caps, budgets, tombstones, category records, dates and bounds before production. Review payload sizing, receipts retention, backup retention, rate limits, family lifecycle and privacy.
- Current client journal holds snapshots plus immutable pending write. One instance per account/family directory, no multiprocess writer. A network interruption leaves pending data on disk. Independent changes merge, equal new recurring occurrences without references converge, incompatible edits preserve both versions. No automatic initial merge of two independently populated ledgers with unknown common base.
 
## UI integration gate
After passing Core and isolated RPC tests, wire the existing expense editor to the scoped journal as the single durable source, not two competing files. Add sign-in/renewal, logout and family-switch protection on both devices; expose pending count/status, explicit first sync, and reviewed conflict screen with recovery export. Do not migrate demo entries automatically. Validate account isolation, offline edits, retry after reboot, recurrence, conflict resolution, backups and CSV on real devices using synthetic records only. Enable automatic sync only after these gates. Diana final. No Watch or PWA changes.

## In-app isolated lab (implemented; build/device check pending)
- Open Expenses > Проверка синхронизации on either iPhone or Mac. Each device runs its own persisted synthetic server and client journal. They do NOT communicate with one another; do not enter real amounts or credentials. Normal demo ledger remains separate.
- Establish the common base by pressing Sync. Turn off the simulated cloud connection, add a local test purchase, expand the peer controls and add 7.77 BYN remotely. Enable the simulated connection; the two purchases should converge. If a pending write remains, press Sync again.
- Create an ordinary purchase, sync it, switch simulated connection off, edit it locally, select the same expense in the peer picker and change it remotely. Reconnect; inspect both versions, cancel or confirm whole-ledger choice (the pre-resolution journal is preserved in a recovery file). Send explicitly if keeping local. A stale server version is never overwritten blindly.
- Add a purchase, arm "Потерять ответ следующей отправки", sync; expect pending confirmation. Quit/relaunch, open lab and sync again. Exactly one purchase and a clean journal; the synthetic server receipts survive relaunch. Synthetic online state resets on restart; no actual network path monitoring.
- Check normal Expenses after leaving lab; no lab records should appear. Verify both CSV buttons on normal Mac/iPhone. The synthetic server is bounded to 500 receipts / 32 MB and is not a production backend.
- Core tests now include the persistent synthetic server and transient editor / single durable journal cases. Need actual Apple build and acceptance. Real auth, network transport integration, backend authorization/domain hardening and physical cross-device sync remain separate gates.
