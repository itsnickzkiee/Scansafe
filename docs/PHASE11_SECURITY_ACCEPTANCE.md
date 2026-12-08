# Phase 11 — Security hardening and acceptance
Date: 2026-12-06 (Asia/Manila)

## Changes
- Notification dispatcher validates TextBee's documented POST /api/v1/gateway/send-sms response: data.success must be true, recipientCount exactly 1, and smsBatchId a valid 24-hex identifier. Negative, malformed, or ambiguous receipts remain uncertain; no automatic retry. Provider redirects are rejected.
- phase11-security-candidate.sql removes direct PUBLIC/anon/authenticated EXECUTE grants from eight verified trigger-only routines and pins sync_space_status search_path to pg_catalog. Local candidate only; no production DDL.
- phase11-acceptance.py extends native-final.py with explicit ACL assertions and a competing-distinct-request last-unit stock test. Original GBEAA function hashes unchanged.

## Verification
- Notification worker tests 12/12 (mock HTTP; no provider contact). Initial patch syntax error corrected before final tests.
- Full frontend regression 286/286 (includes worker suite), TypeScript exit 0.
- Isolated PostgreSQL acceptance 36/36, observed three lock waits (duplicate handover, distinct requests competing for stock, reunion), temporary cluster stopped and cleaned. Synthetic fixtures; not cloud end-to-end acceptance.
- Previous separate notification database contract 13/13 and debug APK build successful. APK not installed or tested on a physical device in this batch.
- Production read-only catalog confirms eight functions return trigger and are associated with triggers. No production migration, sends, resident-data changes, credentials access, or deployment.
- Backup: Desktop/ScanSafe-Before-Phase11-Acceptance-20261206-232944.

## Remaining release gates
Separate approved staging environment; complete stored proposal/consent and mixed whole/split concurrent reservation acceptance; review remaining callable function authorization and leaked-password protection; verify TextBee and FCM actual credentials, token lifecycle, opt-out races and receipt reconciliation with consenting test device; physical Android and offline/reconnection tests; final production migration/deployment review. Keep both provider flags false and split writes disabled until acceptance. Phase 11 is not complete for production.
