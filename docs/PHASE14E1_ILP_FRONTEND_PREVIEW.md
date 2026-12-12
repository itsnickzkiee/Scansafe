# Phase 14E.1 - Admin and staff scanner ILP interface preview

Status: isolated frontend contract and preview complete. Not integrated into live Scanner.tsx or mobileScannerMain.tsx. Phase 14D.4 staging backend remains open; production GBEAA stays active. No live database, actual service calls, camera, APK or production scanner changes.

## Design
Shared ILPArrivalReview component supports desktop two-column admin layout and compact mobile staff layout. The local-only preview entry is not a production build input and checks Vite DEV and loopback hostname. It uses fictional household data and in-memory transport, with no Supabase runtime import, real tokens, network requests, storage or database writes. The six scenarios simulate success, no space, stale review, timeout, busy, and connection loss after a simulated commit.
The service contract helper sends only barcode, reviewToken and selected personIds through an injected transport. It rejects invalid/unassigned scope and ineligible selection, validates the ILP receipt and refreshes the household record before showing a confirmed reservation. It never automatically retries or falls back to GBEAA. Existing reservations are displayed as requiring the retained attendance workflow; late-arrival actions are not implemented in the preview. The existing household lookup contract exposes space_name but not space_id, so independent destination-ID reconciliation still needs a backend contract extension or authorized assignment lookup before live integration.

## Verification
27/27 Node tests passed: 11 new contract/preview checks and 16 retained scanner/attendance regression checks. Production TypeScript/Vite build passed and dist/ilp-preview.html was absent. 22/22 local Chromium browser checks passed: desktop selection, three selected without inferred presence, five reserved/three present after mock confirmation, no duplicate allocation, mobile viewport width 390, five error/recovery scenarios, and refresh reconciliation after a simulated commit with lost response. Browser blocks fetch; all outcomes are synthetic, not live service or database evidence.

## View locally
From frontend, run npm.cmd run dev -- --host 127.0.0.1 (Windows PowerShell). Open the loopback URL shown by Vite, adding /ilp-preview.html. Select Admin scanner or Staff scanner and a scenario. No real records. Stop the dev server with Ctrl+C. The actual host/port is printed by Vite.

## Remaining gate
Phase 14E.2 needs a real staging service adapter and authenticated transport, verified operation/actor/session checks, destination-ID reconciliation, safe refresh and uncertain outcome handling in both real scanner entrypoints. No live feature flag activation until Phase 14D.4 and full end-to-end tests pass. Do not replace existing allocation/attendance code yet. Production UI and deployment behavior are unchanged by this preview.

## Reproduce
From frontend: node --test tests/ilp-arrival.test.cjs tests/scanner-allocation.test.cjs tests/household-attendance.test.cjs ; node tests/ilp-preview-browser.cjs (local Chrome); npm.cmd run build.