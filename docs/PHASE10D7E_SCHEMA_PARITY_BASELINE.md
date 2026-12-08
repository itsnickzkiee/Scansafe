# Phase 10D.7E — Application schema parity and whole-household baseline
Date: 2026-12-06. Scope: isolated local PostgreSQL application-schema replica, not a cloud staging branch.

## Reconstructed environment
Read-only catalog export from deployed public and scansafe_private schemas. Restored on disposable PostgreSQL 17 cluster: 55 application tables, 40 sequences, 274 functions, 290 constraints, 22 standalone indexes, one view, 35 triggers, 47 RLS policies, 55 RLS-enabled tables; role grants for PUBLIC, anon, authenticated and service_role. Original GBEAA recommendation/base function MD5 fingerprints matched exactly. No resident rows, authentication credentials, storage files or production data exported. Local auth.uid and minimal auth.users/storage.objects are synthetic infrastructure stubs. Object counts and selected fingerprints match; not an assertion of complete cloud infrastructure parity or every object-definition hash. Function bodies loaded with check_function_bodies=false as part of restore; executed paths tested below, other runtime dependencies not yet validated.

## Verified baseline
- run.py: 6/6 schema/role/read-RPC checks passed.
- whole-lifecycle.py: 12/12 total, including the same six baseline checks plus six lifecycle checks; not 18 distinct tests. Actual deployed registration approval/checklist and verified-member issuance created two fictional member identities. Actual GBEAA assigned two slots. Actual scanner and member_visits triggers recorded selected arrivals, rejected stale revision (40001), blocked release while members present (22023), and preserved two historical visits after both departures and reviewed release. Final reservation total zero, reconciliation consistent. The fixture seeds synthetic account/roster/ID metadata, not real upload or physical verification.
- Both disposable clusters stopped and cleaned up. No outbound SMS/push, no production migration, no real records changed.
- Production read-only postcheck: 22 spaces, recorded active capacity 516, stored and ledger reserved 1, mismatches 0, split slots 0, split_stage absent. GBEAA hashes unchanged.

## Reproduction
tests/schema-parity-validation/ contains numbered schema-only SQL files, 00-bootstrap.sql, run.py, results.json, whole-lifecycle.py and whole-lifecycle-results.json. Use python.exe -u run.py or python.exe -u whole-lifecycle.py from this directory. Runner initializes its own password-protected loopback cluster and cleans it up. Never apply these SQL files to production; bootstrap is local-only. Catalog export is a snapshot, not a deployable migration.

## Remaining gate
Next: port the 10D.7B-E split lifecycle candidate to the reconstructed real application schema. Use actual verified UUID roster and visit/history semantics rather than fixture-only parallel membership. Test split/whole mixed capacity, scanner, readmission, transfers, closure, relief requests, reporting, owner visibility, notification outbox, concurrency and RLS. Wire React interfaces only after API contracts verified. Real Supabase Auth, Storage, PostgREST, mobile/browser and deployment tests remain pending. Live split reservation activation stays disabled; do not advance to Phase 10E as though Phase 10D were complete.
