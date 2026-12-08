# Phase 10D — Combined native needs, mixed-mode and readmission validation
Date: 2026-12-06 Asia/Manila. Isolated local database candidate only.

## Changes
native-needs-candidate.sql adds nullable whole assignment and split_reservation_id with XOR check, composite group and recipient-placement foreign keys, and member-only constraint for split requests. Reuses native request validation, owner and verified-recipient checks, idempotent retry and overlapping request checks. Derives split request room from verified member placement, never a fabricated assignment. Native insert trigger accepts only current matching split reservation/placement or existing whole assignment. No live migration.
The tested split request uses category other; stock deduction and actual fulfillment were not implemented or tested. Existing account eligibility, current assignment display, household-wide split requests, need fulfillment/stock and recipient/location reconciliation after reunion/readmission still require integration. Pending requests across admission epochs require explicit policy. Existing personnel guard was initially triggered during attempted unassigned status update; final suite correctly asserts the denial and explicitly cancels the pending request during authorized operation closure. No guard weakened.

## Evidence
native-needs-readmission.py: 24/24, native-combined.py: 26/26, native-combined-readmission.py: final 28/28 expected outcomes (includes previous 21 closure checks, not additive).
New cases: split member request and exact retry, foreign recipient denial; existing unassigned staff mutation denied; ordinary GBEAA household shares 3-slot room with split placement (2 whole plus 1 split), ordinary release leaves 1 split slot and both split placements intact; readmission denied during existing 12-hour cooldown; eligible readmission preserves 3 native historical visits and clears current arrivals; readmitted household receives normal GBEAA reservation and releases. Positive readmission test uses synthetic historical timestamps shifted 13 hours only in disposable fixture. Actual closure cancels pending request on explicit confirmation and frees all reservations. Previous native concurrent reunion lock wait remains covered. Mixed-mode sharing/release tested sequentially, not simultaneous mixed-mode contention.
No production frontend changes; previous 258/258 frontend suite and build not rerun. Full reconstructed app schema with synthetic Auth/Storage, not real cloud or browser/device environment.

## Production
Read-only postcheck: 22 spaces, 516 recorded capacity (not physical verification), stored and ledger reservations 1, split slots 0, discrepancies 0, split_stage absent. GBEAA recommendation b0477ae44b2ea19858bb1424a52fcd0f and base 18f81439ce65628236c5b01989259857 unchanged. No live SQL migration, real resident records, notification delivery or deployment. Temporary clusters cleaned.

## Remaining activation gate
Complete needs eligibility/UI, current recipient room and request history, whole-household assistance, actual assigned-personnel fulfillment and relief-stock accounting, request admission-epoch handling, mixed-mode concurrency, all legacy mutation and reporting paths, full cloud Auth/PostgREST/browser/device tests. Candidate not suitable for live activation yet.

## Reproduce
From tests/schema-parity-validation run python.exe -u native-combined-readmission.py. Final results native-combined-readmission-results.json. Never run fixture SQL on production.
