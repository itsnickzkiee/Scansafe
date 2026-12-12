# Phase 14G.2 - Consolidated local regression and release readiness

Date: 2026-12-12. Tested source revision c6c1bd1. Local regression PASS; production release NO-GO. No production database changes, migrations, APK replacement, live service deployment, or activation of ILP.

## Observed rerun results

| Suite | Passed | Failed |
|---|---:|---:|
| All frontend *.test.cjs files | 332 | 0 |
| ILP formulation and engine test groups | 27 | 0 |
| Solver deadline supervisor | 4 | 0 |
| Trusted service unit tests | 16 | 0 |
| Staging security guard | 9 | 0 |
| Phase 14D.1 database integration | 17 | 0 |
| Phase 14D.2 database security and concurrency | 26 | 0 |
| Phase 14D.3 service/database integration | 15 | 0 |
| Phase 14F.2 retirement candidate | 31 | 0 |
| Phase 14G.1 lifecycle compatibility | 19 | 0 |
| Staff PWA browser fixtures | 14 | 0 |
| Admin scanner browser fixtures | 8 | 0 |
| ILP local preview browser fixtures | 22 | 0 |
| Total recorded test groups/checks | 540 | 0 |

All suite exit codes were zero. Database subtotal: 108 checks, including repeated baseline checks; all five isolated clusters reported successful cleanup. Browser subtotal: 44 synthetic checks. TypeScript and production Vite build also passed (not counted as a test). Counts are test groups and recorded checks, not 540 independent real-world scenarios or a coverage percentage. The refined solver test additionally reports 33 exact oracle comparisons, seven invalid snapshots and one deadline case within one test group. No fresh large-batch benchmark run was conducted.

## Reproduction
Use the dedicated ILP Python environment (SCANSAFE_ILP_PYTHON) and PostgreSQL 17. From repository root run node --test tests/ilp-formulation/model.test.cjs tests/ilp-engine/refinement.test.cjs tests/ilp-engine/engine.test.cjs, then the Python suites tests/ilp-benchmark/deadline_test.py, tests/ilp-service/test_service.py and tests/ilp-service/test_staging_guard.py. Rerun the phase14d-ilp.py, phase14d2-ilp-security.py, phase14d3-ilp-service.py, phase14f2-retirement.py and phase14g1-lifecycle.py database suites in tests/schema-parity-validation. This validation used temporary copies of the database runners with separate result filenames, preserving earlier committed test evidence; temporary runner/result files were removed. From frontend run node --test with all tests/*.test.cjs files, npm.cmd run build, node tests/phase13-mobile-scanner-phone.cjs --pwa, node tests/phase13-mobile-scanner-desktop.cjs and node tests/ilp-preview-browser.cjs.

## Production gates

- 14D.4 remains unresolved: separate staging Supabase/Auth environment, real restricted database adapter and trusted service hosting, real session authorization, TLS and deployment configuration.
- 14E.2: actual staging browser-to-service-to-database acceptance for both scanners remains unverified. The verified readmission RPC passed locally, but the staging scanner UI still disables readmission.
- 14F.2: the retirement candidate blocks unsupported legacy, manual and split paths. Operational policy and approved replacement or contingency workflows are required before activation. Current production still uses GBEAA.
- 14G: remaining mixed-writer concurrency, cross-operation readmission/operation rollover, current schema/ACL parity and staging advisors, physical-device tests and authorized operational acceptance. Large batch ILP is experimental; immediate verified whole-household scope is the tested candidate.
- 14H: no production activation until the above gates pass, a coordinated deployment and recovery plan is accepted, old clients cannot bypass the cutover and current reservations and audit history are preserved.

## Decision
Local regression selection passed. This is not live end-to-end certification or production readiness. Next action is to resolve the staging environment and integration blockers rather than remove GBEAA or deploy the test-only SQL. No paid cloud resource was created.