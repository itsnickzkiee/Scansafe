# Phase 10D.4 and 10D.5 — Transfer/release conflicts and split reservation prototype
Date: 2026-12-06 (Asia/Manila).
Scope: isolated PostgreSQL 17.11 validation; not a production deployment.

## Actual results
11/11 expected scenario outcomes, 7 observed database lock waits. One successful reproduction of the existing defect is NOT a passing safety safeguard. Ten candidate/prototype safety cases passed. No production writes. Temporary password-protected loopback PostgreSQL cluster stopped and cleaned; exit 0. Initial fixture reset failed on FK truncation; corrected reset truncates all related synthetic tables together. Existing PostgreSQL service unchanged.

### 10D.4 — Actual reproduced legacy defect
Copied five additional deployed transfer/release functions into the existing synthetic fixture. Existing release RPC identifies household only. Transfer commits first; stale release then releases the new assignment, despite staff having reviewed the prior assignment. Both return success. Occupancy balance is correct but staff intent is violated.
Candidate fixture_release_reviewed obtains the operation lock before group/assignment locks, checks expected assignment ID and operation ID, then invokes existing release logic. Tested:
- Transfer wins: stale release rejected 40001, household remains assigned to destination, 4 slots reserved.
- Release wins: stale transfer rejected 40001; stay released, zero reserved.
- Duplicate reviewed release rejected 40001.
- Duplicate transfer rejected 40001.
All four safety scenarios had real observed lock waits, no committed occupancy mismatches.
Production rollout pending: design reviewed release RPC with appropriate permissions; require the assignment ID from the displayed review (not a fresh lookup that silently accepts a changed assignment); validate exact assignment ID in response. Inventory existing React/legacy/scanner release call paths and deployed client versions before revoking unsafe old entry points. Test notifications, history, partial attendance, closure lock ordering and role permissions. Candidate remains fixture-only.

### 10D.5 — Split reservation prototype
New synthetic split_fixture schema models one active reservation header per household and unique person placement within the reservation. Uses existing GBEAA whole-household recommendation first. Validates complete synthetic verified roster, reviewed capacity snapshot, same shelter, eligible/accessibility constraints, guardian confirmation, known adult in each room and all-member placement. Group and sorted destination row locks; atomic insert and combined occupancy updates. Fixture-only guard against inserting a whole assignment for a household with an active split reservation. Original production unique whole-household index retained, not bypassed. A known adult is not proof of guardianship; staff must verify consent and actual guardianship before any operational split.
Six tests passed:
- Concurrent different households competing for two two-slot spaces: one split header/four person placements/four occupied slots; loser 40001.
- Duplicate split household: loser 23505, same committed totals.
- Adultless space rejected 22023.
- Missing guardian confirmation rejected 22023.
- Whole-household recommendation takes precedence: split rejected 22023.
- Overcapacity placement rejected 22023; zero partial reservations.
Two split scenarios observed actual lock waits. No mismatches in committed fixture states.

## Next integration gate
Do NOT apply fixture.sql or split-prototype.sql to production. Production proposal-only workflow remains non-reserving. The prototype uses synthetic identities and fixture role helpers, not complete Supabase auth/RLS or verified-roster relations. Full implementation requires unified whole/split reservation read model, per-member verified IDs and revision token, staff/guardian review, private RLS and RPC authorization, database invariants for all mutation paths, consistent release/transfer/check-in/absence/readmission/closure behavior, audit and notification ownership, map/dashboard/reports/needs integration, historical migration/backfill compatibility and reunification. In particular, legacy release recalculates occupancy using only whole assignments and transfer eligibility similarly assumes only whole assignments; these must be redesigned before shared-space split reservations can go live. No actual split release/reunification, UI integration, full cross-mode contention, cross-shelter/accessibility negative tests, or production deployment completed. Continue Phase 10D before Phase 10E.

## Production read-only postcheck
22 spaces, recorded active capacity 516, one reserved slot, one active assignment, zero occupancy mismatches. Physical capacity still unverified. Recommendation hash b0477ae44b2ea19858bb1424a52fcd0f; GBEAA base hash 18f81439ce65628236c5b01989259857 unchanged. Previous frontend tests 240/240 and benchmark tests 9/9 not rerun (no production frontend changes).

## Reproduce
tests/transfer-split-validation/fixture.sql (isolated fixture, 19 copied deployed functions plus candidate and synthetic helpers), split-prototype.sql (experimental ledger), run.py, results.json. From test directory: python.exe -u run.py. New test directory only; no pre-existing production file overwritten.
