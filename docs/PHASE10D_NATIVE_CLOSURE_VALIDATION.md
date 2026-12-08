# Phase 10D — Native operation closure compatibility
Date: 2026-12-06 (Asia/Manila). Local candidate only.

## Changes
native-closure-compatibility.sql modifies reconstructed application functions scansafe_operations_summary, scansafe_operations_revision and close_scansafe_operation. Summary counts distinct groups and reserved slots from the canonical ledger; discrepancy calculation includes split placements. Revision includes managed reservation headers and their revisions. Closure rejects any active managed reservation before cancellation, release, occupancy recalculation or notification writes. Existing operation lock, administrator check and original closure flow retained. This is not a deployable production migration.

## Test results
native-closure.py extends native-ui.py with three tests: actual preview shows one split household/two slots/zero discrepancies and early closure rejected (22023); stale revision rejected (40001) following the lifecycle; actual close RPC succeeds after managed release, no active operation and zero reserved slots. Final 21/21 expected outcomes, including prior 18 native UI checks (six baseline), exit 0 and temporary database cleanup confirmed. Existing frontend 258/258 and build not rerun; no frontend changes.

## Remaining blockers
Inspection confirmed need_requests.assignment_id is NOT NULL and native submit_need_recipient requires a whole assignment. Split-only assistance cannot use that path without correct ownership, member placement and historical request migration. Do not invent assignment IDs or misreport eligibility. Larger combined test submission was blocked by the tool; mixed-mode and readmission tests were not executed this turn. Need compatibility, actual mixed-mode races, operation closure with pending needs, full cloud Auth/PostgREST and browser/device tests remain pending. No production activation, SQL migration, deployment or real records modified.
Production read-only postcheck: 22 spaces, 516 recorded capacity, one stored/ledger reservation, zero mismatches and split slots, split_stage absent. GBEAA recommendation and base fingerprints unchanged.

## Reproduce
From tests/schema-parity-validation run python.exe -u native-closure.py; results native-closure-results.json. Uses existing local schema export and fixture adapters. Never run candidate SQL on production.
