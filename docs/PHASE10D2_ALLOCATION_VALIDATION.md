# Phase 10D.2 - Allocation reliability verification (2026-12-06)

## Scope
Recovered the active React project and Phase 10D documentation; preserved all production allocation code, existing GBEAA ranking rules, and live records. This phase adds regression coverage only.

## Verified locally
- Baseline frontend suite: 236/236 passed.
- TypeScript and Vite production build: passed (npm.cmd run build). Existing mixed-import and chunk-size warnings remain. PowerShell script execution policy was not changed.
- Added four service regression tests to frontend/tests/scanner-assignment.test.cjs: fragmented capacity without whole-household recommendation; stale server reservation rejection without retry/fallback; wrong manual override receipt destination/recommendation; duplicate eligible household directory rows.
- Focused scanner/assignment tests: 27/27 passed.
- Final frontend suite: 240/240 passed; 0 failures, skipped or cancelled.
- Existing synthetic GBEAA benchmark unit tests: 9/9 passed (separate suite; not live SQL or physical shelter testing).
- Backup: Desktop/ScanSafe-Before-Phase10D2-20261206-121244/tests/scanner-assignment.test.cjs.
- No production source or SQL migration changed; no deployment, APK rebuild, or database write performed.

## Recovered SQL review
Phase 10D source contains deferred occupancy consistency triggers and reviewed manual assignment guards with operation advisory lock and group/space row locks. Phase 3D transfer source locks group, active assignment, and spaces in ID order. These are source observations, not confirmation of deployed definitions. The frontend release lookup confirms one active assignment but does not submit the expected assignment ID to the release RPC; confirm live release semantics under transfer/release races before deciding whether a stale-assignment guard is needed.

## Isolated staging acceptance matrix (not executed)
Use fictional, verified households and separate authenticated staff sessions, with SMS/notification delivery disabled. Never run these write tests against production. Capture before/after assignment and occupancy totals and SQLSTATEs; commit successful requests in staging and verify invariants from a third independent connection. Repeat with reversed arrival order.
1. Same household, concurrent automatic/manual allocation: at most one active assignment; losing request rejected or idempotently reports existing assignment.
2. Distinct households competing for last eligible capacity: no overbooking; only feasible allocations commit; loser gets a clear failure or valid alternate placement.
3. Manual review followed by competing occupancy/capacity change: stale snapshot rejected; no partial assignment or audit success for failed request.
4. Transfer versus release, transfer versus allocation, and reversed simultaneous transfers: no stale assignment mutation, negative occupancy, duplicate active assignment, or unhandled deadlock; verify stay and attendance state.
5. Space deactivation versus allocation and operation closure versus allocation: no active reservation in inactive space or closed operation; verify committed state.
6. Fragmented free capacity: aggregate capacity does not authorize a whole-household placement; proposal must remain non-reserving.
7. Reunification and split reservations: design review only until per-person assignment/guardian/lifecycle constraints are defined; never bypass unique active-household assignment index.
8. After each race verify stored occupancy equals total active reservation occupants, capacity bounds, operation eligibility, and expected audit records. Record latency, contention, SQLSTATE and reproducible fixture IDs.

## Blockers and next gate
Supabase connector returned an internal error twice; live database verification not performed. No separate staging database was confirmed; docker, psql, supabase, pg_ctl and initdb were not available on PATH on the connected Windows machine. Mocked tests do not prove transaction isolation or concurrent behavior. Phase 10D.2 is locally verified but not fully accepted until staging race tests and browser/device lifecycle testing pass. Physical layout/capacity verification, split allocation, family reunification, APK rebuild and deployment remain pending.
