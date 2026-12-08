# Phase 11 — Mixed allocation concurrency and physical acceptance gate
Date: 2026-12-06 (Asia/Manila)

## Verification
- phase11-mixed-race.py executed twice on separate disposable PostgreSQL replicas of the application schema, with fictional reviewed households, real staged allocation functions, and authenticated-role competing transactions.
- Split first: 12/12 checks, observed lock wait, split slots 2 and whole slots 0.
- Whole first: 12/12 checks, observed lock wait, whole slots 1 and split slots 0.
- Both runs verified a saved proposal does not reserve on its own, missing guardian review rejected, stale capacity rejected, no overbooked room, one saved proposal, and consistent reservation ledger.
- Result files: phase11-mixed-race-results.json and phase11-mixed-race-reverse-results.json. Both temporary clusters cleaned. Original GBEAA hashes unchanged. No live database migration.
- These scenarios test reviewed proposal persistence, replay and revalidation; they do not establish independent resident consent or a finalized consumed-proposal lifecycle.

## Physical and cloud acceptance blockers
- Supabase project inspection: no separate active ScanSafe staging project/branch. Other projects are unrelated; do not repurpose them. No project created and no paid resource provisioned.
- ADB installed, devices list empty. No APK installation or physical device test.
- Existing APK: android-app/android/app/build/outputs/apk/debug/app-debug.apk, debug build verified previously. Production-target APK has staged notification controls disabled; ordinary UI smoke testing only.
- To perform staged notification tests, need separate approved test environment with fictional accounts, provider credentials kept in server secrets, both sending flags disabled until explicit test approval, and consenting test handset. Do not use actual evacuee data, real emergency alerts or mass sends.
- Offline acceptance: pending physical/browser reconnection and account isolation tests. Remaining permissions and password-protection audit, stored proposal consent/consumption, and deployment gates from earlier Phase 11 handoffs remain open.
- Prior verified suites: frontend 286/286, notification worker 12/12, notification DB 13/13, allocation lifecycle/security 36/36, debug APK built. Not additive unique counts; overlapping baselines.
