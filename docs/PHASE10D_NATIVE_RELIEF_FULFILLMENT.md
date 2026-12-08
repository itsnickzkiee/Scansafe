# Phase 10D — Native relief stock and needs fulfillment validation
Date: 2026-12-06 Asia/Manila. Local isolated candidate only; not a production migration.

## Changes
native-fulfillment-candidate.sql adds a private split request handover space resolver. It checks staff authorization, original split reservation, current operation/stay and exact verified recipient room. Locks the group and reservation, and rejects moved, reunited or released split requests for reconciliation rather than silently following another stay. Existing ordinary-household fulfillment path retained. Native record_need_fulfillment and deduct_relief_on_handover functions extended to resolve the split room and shelter; original version, assigned personnel, confirmed quantity, exact catalog match, stock locks, fulfillment event, stock movement and completion checks retained. No new API grants.

## Evidence
native-fulfillment.py extends the prior 28-case suite with three scenarios. Final 31/31 expected outcomes, exit 0. Synthetic request of three bottles: no confirmation and missing catalog rejected with zero fulfillment; receipt of two bottles, one handed over, balance one; stale retry and attempt to hand over remaining two with only one in stock rejected, no extra movement; replenishment of two, final two handed over; status provided, total three bottles fulfilled in two movements, balance one. Native reunion concurrent race, mixed-mode sequential allocation/release, readmission, closure and baseline checks also passed. Temporary database cleanup confirmed. Frontend 258/258 is prior run, not rerun.

## Limits / activation
No live migration or frontend modification this turn. Split requests after room changes/reunion intentionally fail closed until reviewed reconciliation is implemented; no dedicated negative regression for changed-room handover yet. Remaining work: household-wide split assistance, needs eligibility/current room UI projection, explicit pending request handling after moves/reunion/readmission, mixed-mode contention tests, complete report/notification compatibility and cloud Auth/PostgREST/browser/device acceptance. Ordinary handover regression and simultaneous stock contention remain untested in this new suite. Real stock/household records untouched. Do not enable live split writes or apply local candidate SQL to production. Supabase changelog fetch unavailable; no new version-specific Supabase feature introduced.

## Reproduce
From tests/schema-parity-validation run python.exe -u native-fulfillment.py. Results native-fulfillment-results.json. Uses disposable local cluster, synthetic records, reconstructed application schema and Auth/Storage stubs.
