# Phase 14F.1 - GBEAA dependency audit and cutover plan

Status: read-only dependency discovery and cutover planning completed. No active code, RPC, grant, migration, APK, deployment, or resident record changed. Baseline source commit d566fa5. Live Supabase inspection on 2026-12-12 read system catalogs and selected function-body excerpts only. This is not a full security audit, formal call graph, or proof of runtime usage.

## Repository evidence
- 14 frontend source files contain literal GBEAA references (including current dual-mode scanner).
- 11 watched literal frontend RPC call sites include both allocation dependencies and retained lifecycle operations.
- 24 function candidates in the historical schema-parity SQL match allocation/attendance references or assignment inserts/updates. Historical SQL is not necessarily current production.
- The historical migration database/migrations/SUPABASE_GBEAA_ALGORITHM.sql, old benchmark reports, fixtures and audit history are historical evidence, not files to rename or delete.
- Both Staff Scanner APK download locations still exist in tracked files; PWA and older installed clients must be considered independently.

Reproduce: node tests/ilp-cutover/inventory.cjs from repository root. Saved baseline: inventory-baseline.json. The script matches textual names and literal RPC calls, so dynamic calls, external clients, indirect functions and triggers require separate review.

## Live catalog evidence
The initial read-only catalog filter returned 15 function candidates; 10 of those function bodies contain the literal GBEAA token. A follow-up expanded inspection confirmed additional indirect callers. The following dependency chains were confirmed through actual function-body references, not just filenames:

| Workflow | Current dependency | Required target |
|---|---|---|
| Standalone automatic assignment | assign_group_gbeaa -> scansafe_ops_gbeaa_base | Retire unreviewed automatic writer; first arrival uses verified ILP service |
| Recommendation | gbeaa_current_recommendations -> gbeaa_recommend_space | Replace with scoped ILP service review, or disable if outside approved arrival scope |
| Member arrival | record_scansafe_household_attendance -> record_household_attendance -> confirm_member_arrivals -> assign_group_gbeaa when new reservation needed | New arrival through ILP; existing reservation attendance retained; guard old RPC against fresh allocation |
| Compatibility arrival | confirm_scansafe_household_arrivals -> confirm_member_arrivals | Same guard, including stale clients |
| Legacy scan/readmission | scan_and_assign_evacuee / confirm_scansafe_readmission -> scansafe_readmission_scan_base -> scansafe_ops_scan_base -> canonical scan path | Preserve verified history; block unsupported legacy allocation and require staff review until tested replacement |
| Reviewed manual override | assign_scansafe_reviewed_manual -> reviewed_manual_assignment -> gbeaa_recommend_space, scansafe_ops_manual_base | Review policy and revised transaction contract; no silent algorithm fallback or unaudited override |
| Split proposal | get_scansafe_split_proposal_options / save_split_proposal -> split_proposal_packet -> gbeaa_recommend_space | Replace eligibility proof with independently validated no-whole-space ILP result or hold proposal flow; no automatic split |
| Transfer | transfer_scansafe_household -> transfer_household (direct assignment insert in catalog) | Preserve reviewed transfer transaction and test ILP coexistence; not automatic allocation |
| Release and closure | Historical assignment-status updates and reviewed release | Preserve ledger and history; test before cutover |

The live catalog also confirmed scansafe_ops_gbeaa_base, scansafe_ops_manual_base and private transfer_household directly insert assignment rows. Authenticated role has EXECUTE on several legacy public wrappers including assign_group_gbeaa, gbeaa_recommend_space, gbeaa_current_recommendations, scan_and_assign_evacuee, confirm_scansafe_household_arrivals, confirm_scansafe_readmission, record_scansafe_household_attendance, assign_scansafe_reviewed_manual and get_scansafe_split_proposal_options. Authenticated does not have direct EXECUTE on assign_group_to_space or the private-to-public base allocation functions scansafe_ops_gbeaa_base and scansafe_ops_manual_base. Function EXECUTE is not proof of staff authorization bypass; internal checks and schema exposure must also be evaluated. RLS is enabled and authenticated has no direct INSERT/UPDATE/DELETE table privilege for public.accommodation_assignments, public.accommodation_spaces, and scansafe_private.household_split_proposals. These limited checks do not establish complete RLS correctness. No ilp_arrival_snapshot or ilp_commit_arrival function was returned by the specific live lookup, consistent with ILP not deployed.

## UI dependency disposition
- Functional: services/assignment.ts, services/scannerAllocation.ts, AssignmentPanel.tsx, Scanner.tsx, mobileScannerMain.tsx. Inspect indirect services scanner.ts, householdAttendance.ts and splitProposal.ts as well.
- Workflow and copy: AccommodationCatalogPanel, CapacityAdvisoryPanel, HouseholdPanel, ManagementPanel, MobileScannerPairing, Accommodation, Dashboard, Reports, SettingsPage. Update only after the operational behavior matches the label. Verify no GBEAA recommendation is presented as ILP.
- Historical: keep original GBEAA audit event types, stored assignments, old benchmark artifacts, old schema fixtures and migration history; never retroactively relabel algorithm provenance.

## Phase 14F.2 cutover gates (not executed)
1. Complete 14D.4 isolated staging environment, secure service and least-privilege production-grade adapter. Obtain policy acceptance for objective priorities and allowed exceptions.
2. Extend authoritative household lookup to return verified destination ID; validate actual Auth/session and both scanner entrypoints on synthetic staging data.
3. Build a staged backend cutover that blocks new GBEAA allocation through every public/indirect legacy route while preserving existing reservations, departure/re-entry, release, transfer and historical reads. Verify direct RPC calls and old clients, not just React buttons.
4. Replace or explicitly disable pre-arrival automatic assignment, reviewed manual recommendation and split proposal paths until their respective policy/transaction contracts are validated. Never silently infer physical arrival. No automatic fallback to GBEAA or BFD in ILP mode.
5. Test operation changes, readmission, stale requests, concurrent mixed writers, no-space, service timeout, reconciliation and rollback on isolated staging. Review ACLs, RLS and advisors there.
6. Prepare coordinated server and frontend deployment, refresh PWA, review obsolete APK download/compatibility strategy, and verify cached/older clients cannot invoke retired allocation. Do not assume removing an APK link prevents installed clients from calling old endpoints.
7. Preserve reservations and existing ledger throughout. Recovery plan must stop new automatic allocation and use authorized review rather than silently re-enable retired GBEAA; reconcile uncertain writes before retry.
8. After explicit acceptance and validated deployment, retire unused executable legacy functions/grants in a reviewed migration. Preserve historical provenance and test evidence. Do not delete historical SQL simply to reach zero grep matches.

The current Phase 14E.2 build remains production legacy by design. Phase 14F.2 actual removal is blocked on staging and full lifecycle acceptance. No cloud resources were created, no advisors or migration applied in this audit.