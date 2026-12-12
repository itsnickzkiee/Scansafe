# Phase 14F.2 - Isolated GBEAA retirement candidate

Status: local cutover proof completed for verified whole-household first arrivals. NOT a production migration or deployable cutover. No live database access or change, no active frontend change, no deployment activation. Production remains GBEAA until staging and full validation are accepted.

## Candidate
The test-only phase14f2-retirement-candidate.sql replaces ten historical legacy function bodies with fail-closed SECURITY INVOKER stubs raising P5504. Existing signatures and ACLs are retained. The affected functions are assign_group_gbeaa, scansafe_ops_gbeaa_base, gbeaa_recommend_space, gbeaa_current_recommendations, scansafe_ops_manual_base, scan_and_assign_evacuee, confirm_scansafe_readmission, scansafe_scan_and_assign_canonical, scansafe_readmission_scan_base and scansafe_ops_scan_base. No new grants, no table changes, no new algorithm fallback. Direct automatic allocation and recommendation calls fail, as do indirect new-assignment paths through old member arrival RPCs. Existing full-reservation individual attendance remains available via the retained attendance functions. Unsupported legacy scanner/readmission routes are blocked wholesale, and reviewed manual and split-proposal recommendation-dependent flows are held until policy and replacement validation. This is intentionally conservative; it is not complete functional parity and must not be activated during actual shelter operations as-is.

The existing staff-authorized household_attendance_packet function is extended to return an authoritative space_id for a complete active whole-household assignment in the same operation and snapshot. Unassigned packets return null. Existing review token semantics are unchanged. This addresses the destination-ID requirement in Phase 14E.2 locally. No resident record, historical assignment, historical GBEAA audit event, or historical migration is rewritten.

## Evidence
31/31 recorded checks passed in a disposable local PostgreSQL 17 application-schema replica (55 tables, 274 pre-candidate functions, 35 triggers, 47 policies; synthetic Auth/Storage stubs).
- Nine old public route calls rejected with P5504 and assignment, occupancy, visit, audit and notification counts unchanged.
- Five direct internal base calls rejected with P5504, also unchanged.
- Unassigned destination ID null; private ILP snapshot denied to API roles and nonstaff trusted actor.
- Actual CP-SAT ILP solution committed two reserved slots and exactly one selected member arrival; fresh staff lookup returned matching destination ID.
- Tampered destination, changed capacity, duplicate ILP commit and stale attendance review rejected.
- Subsequent second member arrival, departure/re-entry, release protection and final release succeeded; three historical visits retained, zero remaining reservation, ledger consistent.
- Zero legacy gbeaa_assignment audit events in this fixture. Cluster stopped and cleaned.
No real residents, real authentication, live service, real SMS, or production database were involved. This run is not evidence of all possible RPC routes or historical GBEAA-assignment compatibility: its successful existing-reservation lifecycle uses an ILP-created fixture reservation. Full transfer, readmission, manual exception, pre-cutover existing GBEAA records, split proposal save, operation changes, mixed writer contention, grants/role parity, old-client behavior and full staging browser/service validation remain gates. The ten stubs are a test-only stop mechanism, not actual deletion of the legacy functions. The existing application would still request GBEAA recommendations in its default production configuration; coordinated frontend/backend deployment remains necessary.

## Reproduce
With the existing dedicated ILP Python environment and local PostgreSQL 17, run python -u tests/schema-parity-validation/phase14f2-retirement.py. This runner restores the historical schema and applies both ILP and retirement candidates only to a new loopback cluster. It writes phase14f2-retirement-results.json and cleans up the temporary cluster. Do not execute the candidate directly against live Supabase.

## Next gate
Phase 14G.1 can extend isolated lifecycle validation and compare actual pre-cutover GBEAA reservations against the candidate. Phase 14D.4 remains blocked by lack of a separate staging environment, verified production-grade adapter, real Auth and hosting. Before 14H, review operational policy and unsupported paths, verify current schema, staging ACLs and advisors, complete actual service integration, ensure no old cached client can create a new GBEAA assignment, and agree the coordinated deployment and recovery procedure. No production removal until these gates pass.