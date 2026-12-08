# Phase 8 — Connection loss and Android refresh
- Scanner capture queue is volatile, max 20 unique raw barcode values; no names or attendance payloads persisted.
- Capture only when navigator.onLine is false. Reachability hints are not server verification.
- On connection changes discard stale verification and require a new lookup. A failed write is not automatically repeated; inspect server history.
- No offline check-in, assignment, release, readmission, or replay. No persistent sync queue. Existing static offline landing page retained.
- Android build remains evacuee-only; staff scanner is web-only. No push provider configured.
- Build using installed lockfile dependencies, existing SDK, JDK 21 and Gradle wrapper. Debug signing, not Play Store release.
