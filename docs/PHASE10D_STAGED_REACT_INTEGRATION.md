# Phase 10D — Staged React integration and native UI RPC validation
Date: 2026-12-06 Asia/Manila.

## Implemented
- React local-staging controls mounted in Accommodation, Scanner, Reports and PublicPortal; existing SplitProposalPanel retains proposal-only production behavior and adds local staging reservation button. Uses existing Card/Table/form styling.
- New managedStagePolicy.ts requires Vite DEV, explicit VITE_SCANSAFE_MANAGED_STAGE=true, local page hostname and loopback-only VITE_SUPABASE_URL. Production and remote URLs rejected; no live feature activation. Existing managedReservationStage.ts packet extended with optional member display name and prior-arrival indicator.
- managedStageActions.ts validates reviewed split, destination and final release receipts, exact viewer/group/operation/revision and member placements; server must recheck suitability and capacity. ManagedStagePanels.tsx supports explicit member attendance, reviewed reunion, release, owner placement view and managed report. Managed report is not total attendance. UI is source/typecheck-tested, not browser end-to-end.
- tests/schema-parity-validation/native-ui-api.sql extends native staging packet with actual verified member names and prior-arrival state, adds restricted staff write RPC facades for reserve, reunify and release. SQL remains isolated candidate, not deployed to live Supabase.
- Backup of original modified frontend files: Desktop/ScanSafe-Before-Phase10D-StageUI-20261206-200137.

## Verification
- Frontend typecheck passed, 258/258 full regression tests passed including two new stage policy tests. Production build exit 0; existing dynamic/static import and chunk size warnings remain. First combined build logging command interrupted by PowerShell treating Vite warning stderr as an error; direct rerun succeeded.
- native-ui.py loaded reconstructed application schema, native candidate, prior adapters and native-ui-api.sql; 18/18 scenarios passed, including six repeated schema baseline checks and prior native cases. Authenticated staging reserve/release RPC and native packet exercised; two independent sessions for same synthetic staff actor raced reunion, lock wait observed and stale second request rejected 40001. Native attendance visits retained, final zero reserved/present. Temporary cluster stopped and cleaned.
- Live read-only postcheck: 22 spaces, recorded capacity 516 (not physical verification), stored/ledger 1, split slots 0, discrepancies 0, split_stage absent. Original GBEAA recommendation/base hashes b0477ae44b2ea19858bb1424a52fcd0f and 18f81439ce65628236c5b01989259857 unchanged.
- Supabase changelog fetch returned internal error; connector documentation search was not directly relevant. No new Supabase library or API-version-specific feature introduced.
- No cloud migration, deployment, APK rebuild, or real notification/record mutation.

## Remaining gate
No running local Supabase Auth/PostgREST browser environment confirmed. Actual React interaction and device tests are pending. Reconstructed PostgreSQL tests are not full cloud API/RLS integration. Still validate mixed-mode ordinary household regression and contention in full schema, actual close-operation RPC, readmission, needs/relief, report export and notification delivery/recipient handling. Verify all legacy mutation/read paths and physical capacity, and finalize a deployable migration plus coordinated client rollout before live split activation. Stage-only UI is deliberately inaccessible in production. Do not enable split writes or treat Phase 10D as fully complete.

## Reproduction
Run python.exe -u native-ui.py in tests/schema-parity-validation; uses schema snapshot and preceding native/staging SQL. Results in native-ui-results.json. Frontend node --test tests/*.test.cjs and npm.cmd run build. Do not run fixture SQL against production.
