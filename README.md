# ScanSafe
## Project layout
- frontend/ - React + TypeScript development UI. Existing backend integration is not yet migrated; demo data only.
- database/migrations/ - Original SQL scripts, moved without changes. No SQL has been executed. Filenames do not establish a safe execution order.
- database/diagnostics/ - Original diagnostic SQL.
- docs/ - Original setup guides, revision notes and phase documentation. References to old root filenames now point to these organized folders.
- android-app/ - Existing Capacitor wrapper, unchanged.
- Root HTML, service worker, manifest, robots.txt and vercel.json - legacy runtime/deployment paths retained until migration is validated.

## React preview
From the repository root, run:
```powershell
cd frontend
npm ci
npm run dev
```

Existing legacy tracked files are missing in this working tree; do not deploy or stage all changes blindly.
Do not execute the SQL scripts against the live database without reviewing migration order and compatibility.
No backend changes or Git commits were made during this organization.

## Phase 0 progress
- Recovered 80 missing runtime files from local commit 356a11d.
- Fetched origin/main at 6f28fdb; newer source is a separate reference, not merged.
- React uses the existing Supabase public configuration in frontend/.env.local (ignored by Git).
- Admin/staff sign-in, profile lookup, sign-out, session persistence, read-only dashboard totals and accommodation records are implemented. Real account and database behavior still require validation.
- Other React modules are deliberately disabled pending migration; original legacy source remains in place.
- TypeScript/Vite build passed. All 26 recovered legacy fixture tests passed, not live tests.
- No SQL was executed and no Git commit, push or deployment occurred.
- Preview: cd frontend; npm run dev -- --host 127.0.0.1 --port 5174

## Registration migration
- Registration queue and evacuee directory now read existing database records.
- Registration detail/media and review history use the existing staff RPCs.
- Administrator approval and structured rejection invoke existing backend procedures only on explicit confirmation.
- No live decisions were executed during development. Validate with authorized test accounts and a test database before operational use.
- Missing review RPCs are shown as unavailable, not replaced with demo success or legacy rejection.
- Public registration and evacuee correction/resubmission UI remain pending.

## Scanner and accommodation migration
- React scanner reuses the original CODE128 camera engine and vendored libraries from 6f28fdb, unchanged. Captured codes require explicit submission rather than automatically writing to the live database.
- Scan, history, readmission, recommendations, GBEAA/manual assignment and release are wired to existing RPC contracts.
- Assignment requires an eligible approved group, active barcode, recommendation, and explicit confirmation; manual override of accessibility is restricted.
- Scan status is taken from the server; assignment alone is not labeled physical check-in.
- Release requires departure confirmation and reason; live backend still controls occupancy and cooldown.
- Tests use simulated backend responses. Physical camera, live RPC compatibility, transfers and end-to-end operations are not yet verified.
- No SQL executed or Git commit, push, or deployment made.

## Needs, evacuation operations, and transfer migration
- Staff needs queue, filters, status transitions, replies and review history use existing RPCs; draft replies are preserved on conflict. Refresh runs every 15 seconds while visible and no review is open.
- Admin operations, start tokens, reviewed closure revision, departure confirmation, cancellation of unresolved requests, archived stays, occupancy reconciliation, and returning-group readmission use existing RPCs.
- Transfer preview checks current assignment, group count, capacity, and accessibility before calling existing transfer RPC. Whole-group transfers only.
- No production mutations were invoked in development. Actual backend RPC availability and browser behavior still require authorized staging tests.
- No SQL, commit, push or deployment performed.

## Communications and reports migration
- Admin/staff contact list, conversation history, send, archive, restore and retained-history clear use existing RPCs; polling every 15 seconds. No hard deletion.
- Announcement preview and audience/severity confirmation; account-owned notification center and unread count use existing RPCs. In-app only.
- Live reporting, current capacity, registration date and shelter filtering, needs and stay history, administrator audit, CSV exports and print/PDF dialog. Audit exports omit raw audit detail payloads; generated report history retains backend fixed seven-day metadata.
- Report route is lazy-loaded. Backend limits remain: active contacts 100, stay history 1000, audit 1500, latest export log 10. No historical capacity reconstruction or shelter-specific needs history is assumed.
- All 49 React service fixture tests passed, including 12 new tests. Live RPC and browser validation pending. No actual messages, alerts, exports of live data, SQL, commit, push or deployment were executed during development.

## User management and settings migration
- Administrator-only personnel directory reads existing profiles, separates staff/admin from evacuees, supports role/search filters, and displays existing audit events.
- Original duty guide retained, but only admin, staff, and evacuee are actual backend roles. No invitations, role edits, account deletion or Auth admin keys in the browser.
- Account-specific local browser preferences control emergency highlighting, scanner confirmation tone, and 30-second dashboard refresh; emergency alerts and required occupancy updates are never disabled.
- Existing shelter configuration displayed read-only, with links to accommodation and evacuation operations.
- All 57 React fixture tests passed; browser audio, live account permissions and RPC compatibility remain unverified.
- No SQL, production data mutations, Git commit, push or deployment performed.

## Public registration and evacuee portal migration
- Public signup and existing authenticated registration-completion RPC are wired. Account setup precedes the three-stage details form; no new household tables or schema changes.
- Existing registration cannot be overwritten through the normal completion UI. Missing pending ID upload and rejected correction have separate flows.
- Evacuee portal reads owned account, media, barcode, current assignment, shared map availability, latest stay, own needs, messages and notifications through existing backend contracts.
- Existing CODE128 renderer is bundled locally. Original map and space directory retained; assigned-space map overlay remains pending.
- TypeScript/Vite build passed. Dedicated new portal service fixture tests were not completed; live account, upload, correction and portal browser tests remain pending.
- No live signup, media upload, request, message, SQL, Git commit, push or deployment was executed during development.

## Phase 0 Android and validation
- Existing Capacitor wrapper builds the new React frontend in Android mode, keeping the original app ID and evacuee-only route restriction. Admin scanner remains web-only.
- Android data backup disabled to protect local account data. No service worker included in native build. Web PWA manifest and static offline information page added; no offline writes or private response caching.
- Web and Android-mode builds passed, Capacitor sync passed, Gradle assembleDebug succeeded with JDK 21 and SDK 36, debug APK signature and bundled assets verified.
- All 57 existing React and 26 legacy fixture tests passed. Public browser smoke failed to render the expected page in Edge; Chrome timed out. This is a release blocker, not a confirmed application root cause. Dedicated portal tests, live backend validation, and physical device testing remain incomplete.
- Existing SQL contents unchanged. No live transactions, app install, Git commit, push or deployment. Keep legacy web files and deployment configuration until runtime parity passes.

## Stabilization pass 1
- Compared React contracts against GitHub reference 6f28fdb. Fixed operation opened_at display, registration/assignment ID normalization, independent dashboard metrics, and owned-account fallback for absent account RPC only. Added automatic account refresh on overview/barcode/accommodation tabs.
- Connection Diagnostics records REST endpoint names, HTTP status and sanitized error codes in memory; no credentials, bodies, personal records or URL query strings. Open failing modules, then use the sidebar diagnostics page to collect exact backend failure codes.
- Source issue: get_scansafe_stay_history selects admitted_at as time_in but the outer aggregate orders by q.admitted_at. Verify live deployed function before changing SQL.
- Public Portal placeholder sidebar entry replaced with Connection Diagnostics; public signup remains on login page. Android APK has not been rebuilt for these changes.
- Live authenticated validation is still required. No actual production mutation, SQL execution, commit, push or deployment performed.

## Legacy interaction parity: messaging and map
- Restored original typing topic protocol, filtered message realtime subscriptions and visible four-second polling, compose recipient picker, message-text search, contact photos, editable quick templates, Enter/Shift+Enter, scroll and message delivery indicators. Staff chat displays temporary sending bubble; actual live typing/delivery still need two-account verification.
- Original static floor-plan image and seven transparent hotspots shared across admin and evacuee maps. Red selection, current occupancy and active assigned occupants in details; no personal occupant records in evacuee map. Occupant avatars currently use initials. Mobile viewer supports scroll, zoom and reset, not identical native pinch gesture behavior.
- React build passed, 60/60 existing service fixtures and 52/52 isolated browser fixture checks passed. Reusable simulated browser audit: from frontend run npm run build, then node tests/interaction-browser-fixtures.cjs (Windows Chrome required). External network blocked by test browser proxy; fixture data only.
- No live message/assignment, SQL changes, commit, push or deployment. Existing Android APK not rebuilt.

## Accommodation map visual polish
- Original static 720x725 plan and seven transparent hotspots retained. Larger left map, right details and legend, full-width searchable directory following the React reference. Exceptional assignment controls remain available behind an explicit toggle.
- Evacuee mobile explorer uses fit/reset, zoom buttons, scroll, center on assigned space, and Done. Native pinch gestures and physical device testing remain pending.
- Build and 58/58 isolated browser checks passed (including six mobile viewport checks). No backend or original map modifications. No APK rebuild or deployment.
