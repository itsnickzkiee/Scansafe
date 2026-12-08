# ScanSafe v0.3 — Complete React + TypeScript frontend

Standalone development UI for Barangay Abangan Norte. The approved design is based on ScanSafe_Colleague_Preview_Clean.html. The actual server repository is not available, so this is not a live operational deployment. All records are fictional/sample; edits are local component state and may reset when navigating (messages and bulletin entries persist in module memory until refresh). The login is a demo entry point, not authentication. Do not enter actual credentials or evacuee data.

## Run (Windows / VS Code)
Use Node.js 22.12+ or 24 LTS. Extract the ZIP, open the ScanSafe-Frontend folder in VS Code, then in Terminal:

```sh
npm install
npm run dev
```
Open the localhost address printed by Vite (usually http://localhost:5173). Click Sign In for the local demo. For validation: `npm run typecheck` and `npm run build`. Build output: `dist/`. Hash routing works with static hosting. The package versions are compatibility ranges, not a tested lockfile.

## Project structure
- `src/main.tsx` application entry and router
- `src/components/Layout.tsx` categorized responsive navigation, header
- `src/components/UI.tsx` reusable cards, table, filters, dialog, brand
- `src/pages/Auth.tsx` login
- `src/pages/RegistrationForm.tsx` three-stage registration
- `src/pages/modules/` individual staff screens, loaded on demand
- `src/services/demo.ts` data models and mock fixtures
- `src/services/api.ts` typed fetch helper for future integration (not wired)
- `src/styles.css` Tailwind CSS v4 and design tokens, custom layout and transitions
- `public/assets/` existing seal crop and provided hall photo crop

## Backend handoff
Agree on API contracts and actual Supabase session handling first. Replace local demo session with server-validated auth; do not trust frontend role or demo route guard. Replace per-page demo state with authorized API calls and shared query/cache state; enforce permissions, validation, concurrency, occupancy checks and audit trails on server. Use `createApi` only with a trusted base URL and real access-token provider. Do not expose service-role keys. Define registration review, barcode issuance/check-in, space assignment, request lifecycle, messaging and report endpoints together with the backend developer. The mock approval, scan and messaging controls do not carry out real operations. Add loading/error/retry states for every connected action. The floor plan is deliberately deferred; use a verified official floor plan and approved capacity data later. Replace extracted logo with the original high-resolution asset without altering it. The provided photo is a Street View screenshot crop; obtain a client-owned photo or confirm permitted use before public deployment.

## Scope and validation
All 12 staff pages and public registration have UI scaffolding. Demo workflow controls are illustrative and not synchronized across modules. Camera access, real barcode issuance, actual PDF export, account recovery, APK distribution, real messages, actual operation closure/readmission, persistent data and server integration are deferred. Browser and dependency tests require installed packages. Accessibility and responsive behavior should be tested with actual beneficiaries before launch.

## Client revisions — v0.2
- Cleaned the edge-connected dark screenshot background from the existing seal crop; internal artwork was not redrawn. The original high-resolution seal remains needed.
- Password visibility button is inside the input field.
- Registration is grouped into three stages: Personal information, Household & assistance, Review & submit. The labels and grouping are proposed; confirm against actual backend field requirements.
- Sidebar toggle is on the navigation panel’s right edge and remains available when the panel is fully hidden. It uses accessible labels and mobile drawer focus handling.
- Each staff module and registration page uses a separate React.lazy dynamic import. A Suspense skeleton is shown while the chunk is pending. In development only, the first import has a 650 ms minimum preview duration (unless reduced motion is enabled). Production has no artificial import delay. Revisits reuse the loaded code (data fetching will need its own states).
- Messenger-inspired desktop layout: searchable chat list, conversation, announcement bulletin. On narrow workspaces, use Chats / Conversation / Bulletin controls. Sample announcements support categories, audiences, preview, local publish, pinning and unread state. No alerts or messages are sent outside the demo.
- The announcement bulletin requires authorized announcement creation, audience enforcement, and real-time updates on the backend; connect the corresponding public/evacuee portal to the same authorized bulletin feed.

## Validation
TypeScript source transpilation was checked; dependency installation and full typecheck/build/browser testing are not verified because the npm registry could not be reached in this environment. Run the commands above locally.

## Consolidated update — v0.3
This archive combines v0.2 with the loading and sidebar updates. No patch ZIPs are required. The startup screen uses the original seal and one rotating ring, no horizontal progress bar, a 1.4-second development-only minimum, and a short fade. The shared Layout handles all nested staff pages. To avoid conflicts, open this extracted project as a separate folder; migrate any local edits you made to older versions manually. Run `npm install`, then `npm run dev` in the folder containing package.json.
