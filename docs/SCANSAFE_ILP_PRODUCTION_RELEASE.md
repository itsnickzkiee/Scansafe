# ScanSafe ? ILP production release

Release date: 2026-12-13. The deployed production allocator is ILP (Integer Linear Programming). The active frontend allocation workflow uses ILP exclusively; previous allocator history remains in version control.

## Verified release evidence

- Supabase migration: scansafe_coordinated_ilp_cutover. Production preflight: 63/63. A production transaction rehearsal rolled back successfully before the committed migration.
- Local empty-database committed reversal: 51 affected production routine definitions and 62 object ACLs matched; catalog comparison passed across seven categories. This is not a complete production backup or proof of recovery after new operational writes.
- Production post-commit: 10 legacy allocation entrypoints fail closed, ILP recommendation available to authenticated staff via the guarded RPC, four restricted ILP service entrypoints, no unprotected public/split tables. The admin account, one shelter and 22 accommodation spaces were preserved. Evacuee, assignment, visit and need counts were zero at cutover.
- Vercel release candidate dpl_7cbyLcVr9wGNHznd2suDRmyz9vqq was promoted. GitHub main commit cbee675d4d20e40ec6b441ab6d2adc3d3646753a subsequently built deployment dpl_8cvb73KgQfoC6hLiqNrhan3EB8Qb, which was verified active.
- Public homepage returned HTTP 200. Both /v1/ilp/arrival and /v1/ilp/reservation returned HTTP 405 for GET and HTTP 401 for unauthenticated POST. These confirm routing and rejection, not positive allocation.
- Production project configuration has SCANSAFE_ILP_ACTIVATED=true and VITE_ILP_PRODUCTION_ENABLED=true. Do not publish backend credentials or enable legacy fallback.

## Operational workflow

1. Staff reviews a verified household and suitability requirements.
2. A reviewed whole-household ILP recommendation may be explicitly reserved without recording arrival.
3. On first confirmed arrival, ILP evaluates the household if no reservation exists; confirmed members are recorded separately from reserved capacity.
4. Existing whole or split reservation attendance uses the verified attendance transaction. Staff reviews exceptions and approved manual assignments; automatic split allocation is not represented as an automatic decision by the whole-household solver.
5. Capacity and stay records are refreshed from the server after a confirmed transaction. Do not retry an uncertain outcome without refreshing.

## Compatibility and final checks

- The current frontend removes the previous allocation service, recommendation UI, direct scan-and-assign calls and fallback routing. Unconfigured deployments block allocation; verified attendance on an existing reservation and household reconciliation remain supported. Historical migrations and disabled database compatibility entrypoints remain until a separate dependency-safe database retirement review.
- The post-cutover UI cleanup makes blocked allocation states explicit, disables unsupported assignment controls and limits the GBEAA recommendation panel to legacy mode.
- Owner requested no further fictional evacuee records, no additional readmission test and no full database backup. Positive authenticated production allocation, split and lifecycle acceptance are not established by the endpoint rejection checks. Before real emergency use, authorized operators must complete a controlled acceptance test and approve the continuity plan.
- A Vercel-only rollback to a pre-ILP deployment does not restore database compatibility. Use a coordinated database and deployment recovery plan; the reviewed targeted reversal assumes an empty operational baseline. Do not execute guarded local review scripts directly on production.
- Historical audit records and previous migrations are retained.
