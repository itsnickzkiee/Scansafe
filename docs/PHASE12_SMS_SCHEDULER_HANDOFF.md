# Phase 12 — bounded automatic SMS scheduling (staging only)

The worker and DB gates are prepared, but no cron job is installed and no provider is enabled. Do not run the activation steps against the existing ScanSafe production database.

## Preconditions
- A dedicated nonproduction ScanSafe Supabase project, synthetic accounts only.
- Apply and review existing notification, automation, broadcast, transaction, monitor and scheduler SQL candidates in dependency order. Run local tests and staging security advisors.
- The authorized gateway phone must pass ordinary carrier SMS and TextBee manual receipt tests. The latest outgoing carrier test failed; sending remains disabled.
- Configure server-only TextBee API key/device ID, exact staging URL, supervisor ID, service role key and separate worker secret. Never store secrets in frontend environment files.
- Keep SCANSAFE_AUTO_SMS_ENABLED and SCANSAFE_TEXTBEE_ENABLED false until acceptance. DB control starts disabled.

## Proposed schedule
Use Supabase Cron once per minute to POST an empty JSON object to the staging worker. Supabase supports pg_cron and pg_net; use Vault for the secrets and a restricted server-side invocation (no publishable client credential). The worker also validates its dedicated secret and exact staging project URL. Review pg_net queue grants; decrypted credentials are temporarily present in net.http_request_queue. Do not configure cron until the authorized staging project exists.

Suggested cron cadence: * * * * *
Function: scansafe-auto-sms-dispatch
Body: {}
Worker authentication: dedicated x-scansafe-worker-secret plus platform authentication as configured for the stage. Do not expose the secret in cron commands or logs.

## Controls
DB singleton sms_auto_control is owner-managed, initially paused. Explicitly approve only a consenting test account and its exact representative number in sms_auto_test_recipients. Set enabled_at to the current time when enabling. Jobs before this time or before recipient approval are excluded. Daily automatic claim budget defaults to 10 (maximum 10), one processing claim per minute. Limits count automatic claims, not provider billing, manual messages or received messages. Check actual TextBee allowance and carrier balance separately. Existing provider acceptance is not handset delivery. Any processing/uncertain automatic claim blocks new automatic claims pending reconciliation; no blind reset or resend.

To stop: disable database control, disable both worker flags, disable the cron job. A provider request already in flight may still finish; reconcile it. Do not reset a processing/uncertain job to queued.

## Acceptance order
1. Confirm one manual carrier SMS and one TextBee SMS reaches the consenting test handset.
2. Confirm isolated staging database and authorized test-account allowlist.
3. Enable stage for one reviewed test event; invoke manually once, inspect provider status and actual receipt.
4. Verify rate limit, pause, and ambiguity handling; review credentials/grants and cron run logs.
5. Only then enable bounded cron. Production migration, real recipients, capacity/plan review and go-live are separate approval gates.

Official docs: https://supabase.com/docs/guides/functions/schedule-functions ; https://supabase.com/docs/guides/cron/quickstart
