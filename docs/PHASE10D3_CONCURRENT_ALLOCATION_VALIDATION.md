# Phase 10D.3 — Isolated PostgreSQL allocation concurrency validation
Date: 2026-12-06 (Asia/Manila). Original roadmap: Phase 10D before Phase 10E.

## Production read-only verification
Supabase connection restored. Before and after: 22 spaces, 516 recorded active capacity, 1 reserved slot, 1 active assignment, zero occupancy mismatches and zero duplicate active groups. This does not verify physical capacity. Both deferred constraints scansafe_space_balance and scansafe_assignment_balance are enabled, deferrable and initially deferred. Unique partial index ux_one_active_assignment_per_group present. Old unreviewed manual RPC and internal GBEAA base cannot be executed by authenticated/anon roles; reviewed public RPC is executable by authenticated only. Authorization behavior still requires full integration testing.
GBEAA recommendation hash b0477ae44b2ea19858bb1424a52fcd0f and assignment base hash 18f81439ce65628236c5b01989259857 matched previous Phase 10D documentation and remained identical after testing. No production writes performed.

## Reproducible isolated test
Found installed PostgreSQL 17.11 (not on PATH). tests/allocation-concurrency/fixture.sql contains 14 selected verbatim deployed functions and synthetic minimal schema, unique index, reservation/suitability/operation/notification triggers. Auth identity, staff permissions, group suitability, roster and audit helpers are fixture stubs. No real residents or production credentials. No full Supabase schema, RLS, network API, or actual SMS tested.
tests/allocation-concurrency/run.py initializes a new password-protected temporary cluster bound only to loopback, random local port, and uses independent psql processes with distinct synthetic actor identities. First transaction holds locks; an observer connection confirms the second session actually waits on a database lock before commit. Each case verifies committed counts and invariants. Existing installed PostgreSQL service is not used or changed. Initial Windows launcher pipe issue fixed; initial temporary cluster stopped and removed. Successful run exited 0 and temporary cluster stopped and cleaned. results.json preserves the test observations.

## Actual results
9/9 passed; seven observed concurrent lock-wait cases and two single-transaction negative tests. No duplicate active reservations, overcapacity or occupancy mismatch in committed fixture state.
- Same household assigned concurrently, both staff orders: one committed assignment, second rejected as already assigned.
- Distinct households (4 members each) competing for 5 slots, both orders: one assignment, 4 slots reserved, second rejected P5501.
- Automatic vs stale reviewed manual: second rejected 40001, no manual review or override retained.
- Reviewed manual vs automatic: one manual assignment, one audit review, one override flag, second rejected P5501.
- Deliberately inconsistent occupancy update: transaction rejected at commit (23514), no residual occupancy.
- Fragmentation (two 2-slot spaces and household of 4): whole-household GBEAA rejected P5501, no partial reservation.
- Simulated operation closure under the real advisory lock: waiting allocation rejected P5503. This is a synthetic closure transaction, not a full test of the actual closure RPC.
Earlier Phase 10D.2 frontend tests 240/240, benchmark tests 9/9 and production build passed; not rerun in this phase because no production frontend source changed.

## Next gate in Phase 10D
Not fully production-ready. Need full transfer vs release concurrency, actual operation closure and deactivation RPC races in a representative staging schema, staff authorization and lifecycle end-to-end validation, then split household architecture and reunification. Current release RPC targets group ID, not an expected assignment ID; inspect and test stale release review after transfer before deciding on a fix. Live split reservations and reunification remain unimplemented; do not bypass current single-active-household uniqueness. Preserve original GBEAA ranking methodology. No deployment, APK rebuild, new cloud project or paid branch created. No user data modified.

Reproduce on Windows: from tests/allocation-concurrency run python.exe -u run.py (optional --pg-bin path). Creates and removes isolated cluster; do not execute fixture.sql on a real database.
