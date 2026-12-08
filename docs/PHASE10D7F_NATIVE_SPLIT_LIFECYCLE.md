# Phase 10D.7F — Native split lifecycle on reconstructed application schema
Date: 2026-12-06 Asia/Manila. Scope: local disposable PostgreSQL only.

## Implemented candidate
- tests/schema-parity-validation/split-native-candidate.sql ports the earlier split_stage candidate to the reconstructed 55-table application schema. Placement FK references actual verified_household_members group_id/person_id, and known adulthood derives from actual verified roster source and representative age. reserve_reviewed reuses deployed save_split_proposal review token, guardian, roster, capacity and eligibility validations. No synthetic parallel member table.
- Extends native member_arrivals/member_visits with nullable assignment_id plus split_reservation_id, XOR checks and placement FK. Native log_member_visit trigger copies split link and existing departure trigger closes native visits. Managed arrival, departure and reentry use original arrival/departure tables. Native group check-in guard counts actual open visits. Original identities retained through reunion and release. Candidate retains original split placement history; explicit visit-to-room historical snapshots still need review.
- native-read-compatibility.sql modifies actual attendance_capacity_summary to add active split placement rows and updates household_scan_packet to block legacy managed-household check-in (split/reunified). Existing whole reservation branch remains. Earlier mixed-compatibility.sql and API adapter loaded in isolated replica. No production SQL applied.

## Verified
- native-split.py: 14/14 checks (6 repeated schema/role baseline checks, 8 native lifecycle cases).
- native-compatibility.py: final 17/17 checks, including same 14 cases plus legacy scanner block, actual attendance capacity summary during split and after reunion. Do not add 14 and 17 as independent tests. Both runs exit 0, cleaned temp clusters.
- Fictional two-adult household went through actual deployed approval, two verified UUIDs, representative barcode, reviewed split into two one-slot spaces, native selected arrival and stale rejection, both arrivals and native check-in guard, release rejection while present, owner portal and staff report authorization, departure/reentry, reunion into two-slot room, final departures/release. Three native historical visits retained. Reservation ledger reconciled; zero reservations after release.
- Final production read-only postcheck: 22 spaces, 516 recorded active capacity, stored/ledger 1, mismatch 0, split slots 0, split_stage absent, native split column absent. GBEAA recommendation b0477ae44b2ea19858bb1424a52fcd0f and base 18f81439ce65628236c5b01989259857 unchanged.
- Previous frontend 256/256 and earlier staged 20/20 not rerun. No frontend source modifications this batch.

## Activation gate still open
No live migration, real resident records, external notifications, web deployment or APK rebuild. Actual Auth/Storage remain local stubs; full cloud API/UI test not performed. Candidate write interfaces remain isolated. Existing split proposal only is production behavior.
Remaining work: native candidate concurrent races and mixed-mode ordinary-household regression on the reconstructed schema; ensure all direct/legacy write paths, roster reconciliation/revision changes, split-only release and history, actual operation closure, readmission, transfers, needs/relief, map, full report exports, notification recipient/delivery semantics and portal consumers are safe; wire and test React scanner/accommodation/report/portal routes. Current snapshot flag deliberately remains false, and this candidate is not a drop-in deployment migration. Do not activate before these checks and production rollout readiness.

## Reproduce
From tests/schema-parity-validation run python.exe -u native-compatibility.py. Uses numbered schema exports and prior isolated SQL adapters. Results in native-compatibility-results.json, earlier native-split-results.json. Do not run candidate or bootstrap SQL on production.
