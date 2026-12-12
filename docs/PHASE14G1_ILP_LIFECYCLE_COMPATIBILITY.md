# Phase 14G.1 - Existing reservation and lifecycle compatibility

Status: local lifecycle validation passed. No production database, frontend, deployment, or existing resident changes. The retirement SQL and ILP candidate are unchanged from earlier phases.

## Evidence
19/19 recorded checks passed, including seven baseline schema/registration checks and twelve lifecycle checks. A new disposable PostgreSQL 17 cluster restored the historical application schema (55 tables, 274 functions before candidates, 35 triggers, 47 policies). Auth and storage are synthetic stubs.

- A real GBEAA allocation was created before applying the retirement candidate, reserving two slots while recording one actual arrival.
- The same assignment ID and reservation survived retirement unchanged; the late second member joined without reallocation.
- A reviewed transfer to another suitable space preserved two reserved slots and two present members, restored source occupancy to zero and returned the new authoritative destination ID. Nonstaff transfer and stale transfer replay were rejected.
- Individual departure and re-entry retained the reservation. Release while members were present was rejected; final release after departure preserved three historical visits.
- Verified readmission during cooldown was rejected. After shifting fictional historical timestamps by 13 hours, the existing verified readmission RPC reopened the household without assigning space or recording presence. Old first-arrival RPC was blocked by P5504; actual CP-SAT ILP then reserved two slots and recorded one selected member.
- Final departure, release and operation closure succeeded. Four historical visits remained, no active operation or reservation remained, and an old ILP commit request was rejected after closure. The original GBEAA audit row was compared byte-for-byte as serialized JSON throughout the lifecycle and retained.
- Disposable cluster stopped and cleaned.

## Scope limitations
One fictional verified household, two spaces, one operation, same-operation verified readmission. This is not real Supabase Auth, staging, physical scanner, old installed APK, or full live workflow evidence. No concurrent mixed-writer race in this run; no new-operation readmission or stale-plan-across-operation-reopening test yet. The verified readmission RPC works locally but the current ILP staging scanner intentionally disables its UI action; legacy group scan/readmission, manual override and split proposal paths remain held by the conservative retirement candidate. The candidate must not be deployed as-is. No history was retroactively relabeled. Existing GBEAA-created reservations were tested without migration/reassignment.

## Next
Phase 14G.2: full local regression and release-readiness checks, then actual isolated staging acceptance once Phase 14D.4 is unblocked. Complete trusted database adapter, Auth, hosting, frontend readmission policy, exception workflows, mixed writer and operation transition checks and staging advisors before production activation. Keep current production allocation unchanged.

## Reproduce
Use the dedicated ILP Python environment and PostgreSQL 17. Run python -u tests/schema-parity-validation/phase14g1-lifecycle.py. It writes phase14g1-lifecycle-results.json and stops and removes its disposable loopback cluster.