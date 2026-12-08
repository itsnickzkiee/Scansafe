# Phase 12 — Firebase push lifecycle and acceptance
Status: local candidate only. No live FCM calls, no cloud migration, no push activation.

Confirmed Android config: Firebase project scansafe-8e558, application ID com.scansafe.evacuee. Existing stage-only gate remains; production project cannot enable staged push. Server sends generic notification text without private details.

Native lifecycle improvements: serialize consent changes and rotation updates; invalidate pending enrollment when disabling or signing out; suppress old-owner token callbacks after account changes; attempt both server revoke and local unregister; report cleanup uncertainty rather than promise success. Existing platform permission and explicit consent remain required. This is in-process protection, not proof of safe cold-start, device transfer, OS-level receipt or server-side token deletion. A native plugin call that hangs can still delay cleanup. In-flight FCM delivery may finish after revocation.

Acceptance checklist:
1. Dedicated nonproduction ScanSafe Supabase project with synthetic accounts; existing Phase 10F/11 notification candidates reviewed, flags disabled by default.
2. Confirm Firebase Console Android registration and Cloud Messaging API; review dedicated service-account permissions and credentials only in server secrets. No private keys in client or chat.
3. Build a staging Android APK against exact authorized staging project. Use a consenting test handset with Google Play services and Android notification permission. Check adb device and install only after approval.
4. Test enable/deny permission, token registration, one admin-reviewed generic notification, foreground/background/closed-app receipt, tap behavior and duplicate handling. Check provider acceptance separately from actual device receipt.
5. Test token refresh, account switching, logout, opt-out, reinstall, offline revocation, cold start and shared device. Reconcile ambiguous outcomes; never blindly resend.
6. Check production-specific authorization and rate controls, logs, credentials and deployment review before go-live. Push requires internet; SMS and in-app remain separate.

Local tests: native-push-lifecycle.test.cjs, notification-stage-policy.test.cjs, notification-dispatch.test.cjs. All 24 focused tests passed. Actual device not connected via ADB at time of validation. 
