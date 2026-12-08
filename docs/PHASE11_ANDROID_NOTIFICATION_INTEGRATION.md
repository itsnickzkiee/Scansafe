# Phase 11 — Android enrollment and delivery dashboard integration
Date: 2026-12-06 Asia/Manila. Staged contracts only; no live provider activation.

## Implemented
- Pinned Capacitor core 8.5.3 and push notifications 8.1.3 in frontend, matching existing native wrapper; package lock updated.
- notificationStagePolicy.ts requires explicit flag and matching stage project URL, rejects the current production project, rejects ordinary production web builds. Native enrollment requires Android Capacitor runtime.
- notificationStage.ts and StagedNotificationPanels.tsx provide combined SMS and push queue, validated provider receipt formats, current-account checks, explicit dispatch review, no automatic retry, optional Android push consent in evacuee overview.
- nativePushStage.ts requests native permission on explicit consent, enrolls registration token with expected owner, attempts rotation registration within enrolled runtime and server preference/local unregister cleanup on opt-out and logout. Logout remains available if cleanup fails, with warning; native unregister completion does not establish server/device token deletion. Physical device and cold-start/session-change/rotation races remain unverified.
- phase11-notification-contract.sql extends local candidate with expected-owner reviewed enrollment, profile serialization, idempotent repeated same-token consent (no pending cancellation), sanitized preference read, legacy setter revoked. No production RPC or schema changes.
- Backup: Desktop/ScanSafe-Before-Phase11-NotificationUI-20261206-230412.

## Verification
- TypeScript exit 0; six new policy tests, full regression 284/284 exit 0 (includes ten prior mock provider tests).
- phase11-notification-contract.py 13/13 local reconstructed database scenarios, exit 0, temp cluster cleaned. Includes prior 12 and new owner binding/idempotency/legacy setter denial.
- Android configuration tasks processDebugGoogleServices and processDebugMainManifest passed using installed JBR 21.0.11 (previous JDK 27 incompatible); no system Java change. Rebuilt native web assets and cap sync exit 0. Final assembleDebug exit 0, BUILD SUCCESSFUL; 126 actionable tasks, 73 executed. APK verified at android-app/android/app/build/outputs/apk/debug/app-debug.apk (27840239 bytes).
- Read-only live audit: 55 application tables, 0 without RLS, 0 private tables with direct SELECT/INSERT/UPDATE/DELETE privileges for anon/authenticated. Previous advisor warnings remain, including mutable search_path and callable SECURITY DEFINER routines; audit is not a proof of complete security.
- No provider requests, real resident modifications, migration, APK installation or cloud deployment. Flags must remain false. No full browser/device acceptance. Debug APK does not activate staged notification UI in production.

## Outstanding Phase 11 gates
Provision separate authorized staging Supabase project (no actual resident data); complete cloud Auth and PostgREST acceptance, token proof/rotation, logout/session revocation, shared-device and multi-device policy, opt-out versus in-flight dispatch, provider configuration verification, actual consenting test handset delivery and receipt reconciliation. Review and fix function-grant/search-path warnings, validate all split lifecycle acceptance requirements from Phase 10D and offline behavior from Phase 10E. Do not activate split or notifications until those gates pass. No claim that Phase 11 is complete.
