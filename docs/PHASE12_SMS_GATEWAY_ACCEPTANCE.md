# ScanSafe SMS: gateway acceptance checklist

Status: production unchanged; auto worker not deployed or scheduled. Do not repurpose another application's Supabase project. TextBee API key and device ID must remain server-side and must not be pasted into chat, frontend .env, or committed files.

1. On dedicated Android gateway, open TextBee, confirm correct account/device, Gateway Enabled, SMS permissions, working SIM and internet. In Device health send a fresh heartbeat. Check carrier load/plan and permission to use the SIM.
2. Run from project root: python tests/gateway-validation/textbee_readiness.py
   Enter credentials locally in hidden prompts if environment variables are absent. This sends only a GET request for the selected device; output contains no key, phone number, device identifier or raw provider response. HEALTH_FIELDS_OK is not proof of delivery.
3. Use TextBee's dashboard to send exactly one manually reviewed test message to your own/consenting test phone: "ScanSafe TEST ONLY: SMS gateway connectivity check. No action required." Review potential provider/carrier cost first. Never send to real evacuees. Record provider batch status and actual receipt separately. No resend if uncertain.
4. Create or authorize a dedicated ScanSafe staging Supabase project before applying reviewed candidate SQL. Keep provider flags false until authorization and all staging checks pass. Reconstruct schema with synthetic accounts, verify grants/RLS and stage URL. Existing production project and unrelated projects must not be changed.
5. Stage worker acceptance: test one synthetic opted-in representative, confirm a registered event queues exactly once, invoke one authenticated worker request, verify provider status and actual handset receipt. Check offline/disabled gateway with simulated requests first; do not queue obsolete alerts. Confirm expiry, consent revocation, role checks and no duplicate sends. Provider acceptance is not handset delivery.
6. Only after this, approve a bounded scheduler with secure server-side credentials, rate controls, monitoring, shutdown switch and reviewed test recipient scope. Production activation requires separate explicit review.

References: https://textbee.dev/docs/devices ; https://textbee.dev/docs/sending-sms/sending-sms ; https://textbee.dev/docs/troubleshooting/messages-not-sending
