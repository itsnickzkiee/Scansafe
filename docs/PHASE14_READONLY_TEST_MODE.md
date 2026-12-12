# ScanSafe ILP read-only test mode

This change integrates a temporary administrator-only ILP simulation in the existing desktop Barcode Scanner and web Staff Scanner (admin sign-in only). It does not activate a replacement allocation writer. GBEAA and the existing attendance and reservation workflow remain unchanged.

## Test modes

- Fictional capacity: two fictional spaces (three and five slots); configure a hypothetical household of 1–50 members, arrivals and accessibility requirement.
- Live capacity: the existing staff-authorized reconciled reservation snapshot and shelter status are read using the signed-in admin token. The household remains fictional. This mode requires one active reconciled operation, no split reservations, and at most 100 spaces/shelters. Capacity is a point-in-time preview, not an atomic or reserved assignment.

The new production-only same-origin endpoint /api/ilp-test verifies the authenticated account and its current admin profile before invoking the existing pinned OR-Tools solver. It accepts only four bounded fictional parameters and calls only fixed Auth/read endpoints. It uses the existing publishable/anon key, never service credentials. No database write or arrival endpoint is called. Existing Vercel header rules are preserved. Non-optimal or inconsistent results fail closed. The web UI verifies the response and account identity. No real household/barcode/ID information is submitted.

The in-process solver admission limit is not a distributed rate limit. The hosted authenticated positive path still requires an admin browser test, and the live snapshot and actual ILP transaction workflows remain unvalidated in this production environment. Do not treat a simulated recommendation as an assignment or evidence that GBEAA can be retired.

Verification: local actual-solver/read-only boundary unit groups 8/8; existing ILP arrival and scanner routing tests 25/25; TypeScript and Vite build passed. No production database migrations or fixture writes performed.