# Phase 14D.1 - Isolated ILP backend transaction candidate

Status: local schema-parity proof passed, NOT deployed or ready for cloud activation. Immediate verified whole-household arrival only. Production GBEAA and all public RPCs remain unchanged.

## Design
Private owner-only SECURITY INVOKER functions in phase14d-ilp-candidate.sql explicitly revoke execute from PUBLIC, anon, authenticated and service_role. They additionally require a verified staff identity through auth.uid and is_staff. No browser-facing privileged endpoint, grant, credential, or public RPC was added. The local harness uses synthetic actor configuration; never use that identity mechanism in production. Future authenticated trusted service design must establish a genuine verified actor, narrowly scoped database access and an outer request deadline before this can become a deployable migration.

Snapshot validates review token, selected unarrived member IDs, active operation, verified roster suitability, absence of existing reservation and reconciled ledger. It returns only opaque group/space IDs, capacity, reservation counts, flags, demand and a revision bound to actor, operation, review and selected members. The actual CP-SAT solver runs outside the database. Commit uses the existing global operation lock before row locks, regenerates the snapshot, rejects stale revisions, independently verifies the exact single-household objective ordering (not a second allocation heuristic), and updates reservation, assignment and attendance in one transaction. Existing assignment/operation/audit/notification triggers remain active. The existing attendance function is called only after the full reservation is created, so its legacy allocation branch is not invoked for this path. Late arrivals continue through existing attendance logic. No suitable space returns no assignment and no attendance confirmation. Split allocation is deliberately excluded. This candidate does not yet implement batch allocation, readmission-specific tests, production role provisioning, an HTTP service, or full replacement of legacy endpoints.

## Evidence
Local PostgreSQL 17 disposable schema reconstruction: 55 tables, 274 pre-candidate functions, 35 triggers, 47 RLS policies. Synthetic Auth/Storage stubs, fictional records, historical catalog snapshot; not actual cloud parity. The harness restores the existing checked-in schema and creates the private candidate functions only in the temporary database.
17/17 checks passed (includes seven existing baseline/registration checks):
- API-role snapshot denial, including authenticated staff and service_role; trusted invoker still requires staff.
- Actual ILP solution for household size two, one selected arrival.
- Tampered destination rejected; changed capacity invalidates snapshot.
- Atomic reservation of two slots with exactly one actual arrival; duplicate commit rejected.
- Stale attendance review rejected, second arrival through existing attendance function, release blocked while present, final departure/release preserves two historical visits and zero remaining reservations.
Cluster stopped and cleaned; no production data or credentials used.

## Remaining gates
Add explicit commit-role denial checks, no-space/accessibility/rollback test cases, actual concurrent lock contention, distinct household races, operation/capacity changes and late-arrival/readmission/transfer compatibility. Reconcile against current cloud schema before staging, review the function ACLs and security advisors, design trusted identity propagation without exposing service secrets, and test real Supabase Auth/PostgREST in an isolated environment. No migration applied, no production advisor run, no cloud deployment. The public legacy endpoints can still allocate via GBEAA until the later approved cutover. Phase 14D is still in progress.

## Reproduce
With the dedicated ILP Python environment and local PostgreSQL 17 binaries, run python -u tests/schema-parity-validation/phase14d-ilp.py. It initializes a disposable loopback cluster with random fixture password and removes the cluster when stopped. The SQL candidate is test-only; do not run it against a live database.