# Phase 14D.2 - ILP backend security and concurrency validation

Status: local immediate whole-household transaction security/concurrency suite passed. No production migration, credential, endpoint, frontend, or resident record changed. Candidate SQL is unchanged from Phase 14D.1.

## Results
26/26 recorded checks passed, including the 17 prior baseline/lifecycle checks and nine additional checks. The disposable PostgreSQL 17 application-schema replica used synthetic Auth/Storage stubs, two verified fictional households and two fictional staff accounts. Both concurrency cases observed a real PostgreSQL lock wait in separate transactions (not simulated sequential requests).

- Private snapshot and commit functions denied to anon, authenticated (staff and evacuee), and service_role. Trusted owner-side invocation still required staff identity. Actor-bound revision, selected member IDs, unsupported solver version, duplicate or foreign member IDs rejected.
- Insufficient capacity produced an optimal unassigned plan and no reservation or attendance. Accessibility-incompatible destination rejected without changing counts.
- Injected a fixture-only failure at member_arrivals BEFORE INSERT after allocation writes. Transaction aborted with P5599; assignment, occupancy, stay, visit, audit, notification and SMS outbox counts were unchanged. Fixture trigger removed.
- Distinct two-member households competed for one two-slot space: first transaction committed; second waited on a lock then rejected the stale snapshot with 40001. Fresh ILP replan returned unassigned; no extra writes.
- After first household departed and released, two staff concurrently selected different members of the same second household: first transaction committed one arrival and a two-slot reservation; second waited then received 40001. No double reservation or inferred attendance. Ledger consistent, one active assignment.
- Existing late arrival and release behavior retained. Zero legacy gbeaa_assignment audit events observed in this ILP candidate test workflow.

## Limits and next gate
This is a historical schema reconstruction, not live Supabase Auth/PostgREST, and it does not establish production endpoint authorization. Legacy public allocation endpoints remain unchanged and active. Trusted-service identity propagation, restricted role design, service deadline, safe request retries, current schema verification, operation-change and mixed legacy/ILP contention, readmission/transfer-specific validation, and staging security advisors remain pending. Batch and split allocation remain outside this scope. No actual SMS/push or resident notifications were sent. The disposable cluster was stopped and cleaned.

Proceed to Phase 14D.3 trusted optimization service in isolation. Do not expose the private owner-only SQL candidate directly to the client or grant broad database privileges. Do not cut over live allocation until the full deployment gates pass.

## Reproduce
Using the Phase 14B Python environment and local PostgreSQL 17, run python -u tests/schema-parity-validation/phase14d2-ilp-security.py. Test-only runner initializes and removes a password-protected loopback cluster. Detailed results: phase14d2-ilp-security-results.json.