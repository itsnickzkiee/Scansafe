# Phase 9B — System integration validation
Scope: built React web application in isolated headless Chrome; fixture RPC responses, synthetic records, no production writes. The fixture launches a separate temporary browser profile, serves dist on loopback, blocks non-loopback traffic using its existing proxy configuration, and intercepts requests. This is browser UI-to-service-contract testing, not a live Supabase E2E test.

## Completed browser checks
| Suite | Final result | Coverage |
|---|---:|---|
| operations-notifications-browser-fixtures.cjs | 4/4 | operation page, closure review confirmation gate, notification detail, synchronized unread indicator |
| phase9-scanner-browser-fixtures.cjs | 12/12 | scanner page, offline capture, deduplication, no auto-replay, online read-only lookup, explicit selection, partial arrival, departure reason, departure reservation retention, reentry, stale connection invalidation, no-space gating (12 checks including page load) |
| messages-browser-fixtures.cjs | 5/5 | announcement screen, selected conversation, simulated send, thread persistence, compose picker |
| phase9-reports-users-browser-fixtures.cjs | 6/6 | reports overview, shelter tab, utilization rendering, personnel page, personnel details, roles guide |
| phase9-registration-browser-fixtures.cjs | 9/9 | mobile guest registration, account-last sequence, coverage required, household expansion, required roster validation, identity review, missing-ID gate, retained draft |
| Total | 36/36 | Final runs only |

Initial scanner test failures were caused by test selectors expecting a hyphen where the built button label used an em dash. Diagnostic rerun confirmed lookup returned correctly with no writes. Updated selector then passed all 12 checks. Original reports/users test returned 5/6 because its mock omitted get_scansafe_admin_personnel; a separate updated fixture with a valid synthetic directory response passed 6/6. Original fixture files preserved. No application functionality or production schema changed in Phase 9B.

## Earlier verified evidence
Phase 9A: 195/195 frontend/service regression tests, 9/9 benchmark unit tests, 400 datasets x 3 algorithms. Phase 8: successful web production build and Android debug package build; current APK file exists at android-app/dist/ScanSafe-Evacuee-React-debug.apk (23,600,075 bytes). Those are previous-run results, not fresh build or device installation evidence.

## Remaining integration tests (not executed)
Use an isolated, authorized staging Supabase project with fictional household records. Do not write test households or alerts to the real deployment.
- Real signup, email confirmation/continuation, image capture and private upload, approval/rejection, verified identity issuance, representative CODE128 generation and scan. Test orphan account recovery and corrections.
- Complete household lifecycle: partial arrivals, actual database reservations, departure and re-entry, release, 12-hour readmission, transfer, audit history, operation closure. Verify capacity and attendance invariants before and after each action.
- Concurrent allocation: two staff attempting same group and competing for last slots, stale recommendation/attendance tokens, retry after interrupted response; assert no overcapacity or duplicate active assignments. Use separate clients/sessions; fixture tests do not simulate database locking.
- Needs requests, staff review/assignment, handover and stock ledger atomicity, incident/referral tracking, announcement acknowledgment and support contact routing via real authenticated staging clients.
- Full modern report tabs, exports, duty scheduling and role access in browser with staging data; actual PDF output verification.
- Physical Android device: install debug APK, sign-in, camera ID capture, CODE128 display/scanning through staff web module, network loss, rotation, storage and recovery, accessibility. No device installation performed.
- Real usability and accessibility review, security review, backup/restore and deployment readiness signoff.

## Known deferred functionality
Actual split reservation and reunification; full persistent offline synchronization and offline verification; external push/SMS; staff provisioning/deactivation and role editing; shelter/floor CRUD and shared map thresholds; complete roster correction/reconciliation and legacy data migration. No field validation, live concurrency test, or production-readiness certification. The original GBEAA policy is unchanged.

## Reproduce
From frontend after a successful production build, run:
node tests/operations-notifications-browser-fixtures.cjs
node tests/phase9-scanner-browser-fixtures.cjs
node tests/messages-browser-fixtures.cjs
node tests/phase9-reports-users-browser-fixtures.cjs
node tests/phase9-registration-browser-fixtures.cjs
Requires installed Node.js (24 tested), Chrome and the current built dist. Test fixture records are not production data.

