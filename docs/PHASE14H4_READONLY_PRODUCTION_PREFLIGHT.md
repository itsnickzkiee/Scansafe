# Phase 14H.4 — read-only production capacity preflight

2026-12-12. Production project qsqcicxryimijulkcgkq; management SQL read only, no real household identity retrieved and no reservation/attendance mutation. Capacity rows were read from accommodation spaces, active shelter status and active reservation ledger. 22 spaces matched the candidate active-space predicate; 1 accessible; 2 slots reserved; 0 capacity ledger mismatches; 0 active split ledger rows; 1 active operation. This is a point-in-time aggregate check, not a complete transaction consistency proof.

Actual repository CP-SAT engine run against those capacity values with synthetic household sizes and attendance counts (not actual resident records). Independently checked each optimal placement against the single-household objective. Results:
- 1 member / 1 present, ordinary: optimal; eligible space found.
- 5 members / 3 present, ordinary: optimal; eligible space found.
- 5 members / 3 present, accessibility required: optimal; eligible space found.
- 10 members / 4 present, ordinary: optimal; eligible space found.
- 50 members / 1 present, accessibility required: optimal; no eligible whole space found.

Five of five read-only scenario checks passed. No real DB assignment was made. The secure production login and authenticated transaction remain unverified.

## Legacy dependency inventory
Live SQL catalog contains ten functions with GBEAA name/body references:
- public.assign_group_gbeaa, public.scansafe_ops_gbeaa_base: legacy automatic writer.
- public.gbeaa_recommend_space, public.gbeaa_current_recommendations: recommendation and dashboard consumers.
- public.scan_and_assign_evacuee, public.scansafe_scan_and_assign_canonical, public.scansafe_readmission_scan_base: legacy scan/readmission references; audit actual transitive call paths before retirement (a textual match can be a comment).
- scansafe_private.confirm_member_arrivals: first-arrival branch still invokes legacy writer when no active reservation; existing full-reservation branch must remain.
- scansafe_private.reviewed_manual_assignment: live stale-recommendation check calls GBEAA. Must use the replacement objective consistently, retain explicit destination confirmation, lock and ledger validation, capacity and accessibility checks, reason and audit trail.
- scansafe_private.split_proposal_packet: whole-household feasibility gate calls GBEAA. Must use equivalent ILP feasibility rules, retain verified roster, adult/same-shelter and placement review rules. Existing candidate globally rejects split ledger occupancy; mixed-mode compatibility needs validation before activation.

13 frontend files contain GBEAA references. Some are descriptive/history labels, others call recommendations; distinguish them before removing. Do not relabel a GBEAA result as ILP or delete historical audit records. No dependency retirement or production application code edits in this step.

## Release gate
Secure credential provisioning was blocked in previous step; role remains NOLOGIN and production activation has not been authorized as validated. Production pooler TLS handshake succeeded using the downloaded certificate, but this does not prove the production project login. The authorized project owner/backend developer must configure the restricted production credential via approved account controls, with no secret sent in chat, before the real cloud transaction can be validated. Keep actual writer activation disabled; no user-facing test mode. Do not retire GBEAA while manual, readmission, split and legacy-client compatibility remain unvalidated.