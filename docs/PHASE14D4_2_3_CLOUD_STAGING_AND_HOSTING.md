# Phase 14D.4.2 and 14D.4.3 - Cloud staging schema and Python hosting candidate

Date: 2026-12-12. Cloud-first route supersedes the optional local Supabase runtime. Existing production ScanSafe remains unchanged. No production database connection or credentials were used for this work.

## 14D.4.2 Cloud schema baseline
Target: ScanSafe-Staging (qclklacqlsoemzrxbryc), Tokyo, existing Free organization. Verified empty before migration (zero application tables, Auth users, and Storage objects). Restored the historical tracked schema archive from tests/schema-parity-validation in controlled staging-only migrations:
- scansafe_staging_quarantined_tables
- scansafe_staging_quarantined_functions_01
- scansafe_staging_quarantined_functions_02
- scansafe_staging_quarantined_functions_03
- scansafe_staging_quarantined_constraints_policies_triggers
- scansafe_staging_sync_space_status_fixed_path

Reused only application schema definitions from 02-tables.sql, 06-functions-00 through 10, 03-constraints.sql, 04-indexes.sql, 05-views.sql, 07-policies.sql, 08-triggers.sql. Created private schema and necessary extensions. Did not import local bootstrap stubs, fake fixture.actor Auth, managed Auth/Storage definitions, historical relation/function/schema grants, real resident data, tokens, or production settings. RLS was enabled on all application tables and API role privileges explicitly revoked in the same migrations. No application API access is enabled yet.

Verified actual cloud catalog: 55 tables, 55 RLS tables, 274 application functions, 47 policies, 35 noninternal triggers, 293 constraints, 40 sequences, 1 view, 0 evacuees, 0 Auth users, 0 application functions executable by anon/authenticated/service_role and 0 application relations accessible to those roles by the checked SELECT/INSERT/UPDATE/DELETE/TRUNCATE privileges. The prior historical replica reported 290 constraints; difference of three requires reconciliation before claiming exact parity. No current live schema snapshot was taken in this turn.

Security advisor initially found 32 RLS-enabled/no-policy INFO notices and one mutable search-path WARN for public.sync_space_status(). Inspected its trigger body (only NEW fields and builtin ceil), fixed the search path to pg_catalog in staging, reran advisor, and confirmed only the 32 INFO notices remained. No-policy tables remain default-deny and quarantined; these informational findings are not evidence of comprehensive security certification. Review intended grants and policies before exposing any API. References:
https://supabase.com/docs/guides/database/database-linter?lint=0008_rls_enabled_no_policy
https://supabase.com/docs/guides/database/database-linter?lint=0011_function_search_path_mutable

Remaining: reconcile current schema and constraint differences; audit managed Auth/Storage and expected roles, grants, RLS, session and identity handling; create synthetic test accounts and fixtures; adapt and validate isolated ILP transaction/retirement candidates for real cloud Auth; build restricted service adapter. Neither GBEAA retirement nor ILP allocation SQL has been applied to this cloud schema. Do not use quarantined staging as the operational system.

## 14D.4.3 Python cloud hosting preparation
Prepared a standalone Vercel project root cloud/ilp-staging, separate from production frontend. Includes fixed synthetic GET /api/health, mirrored current ILP 14C.2 solver and subprocess deadline supervisor, Python 3.12 version declaration, pinned dependency lock, Vercel function configuration. No database connection or secrets and no real arrival endpoint; arbitrary optimization requests and writes are not accepted. The smoke case validates full five-slot demand from three selected arrivals, rejecting a three-slot space and selecting the five-slot space. Initial smoke test failed under 3-second worker startup budget, subsequent HTTP check succeeded; diagnostic-only budget raised to 10 seconds, function configured for 15 seconds. Actual arrival-service deadline unchanged. Local three-test suite passed twice, including byte-for-byte solver and lock matching, actual solver result, no-store HTTP response, and rejection of POST/query requests. Vercel Linux dependency build, cold start, subprocess and function limits not yet verified. No hosted endpoint was created.

Vercel connector was not connected; no authorized CLI was installed. User must authorize Vercel connection or import separate project using cloud/ilp-staging root. Confirm account plan and project isolation before deployment. Vercel documentation:
https://vercel.com/docs/functions/runtimes/python
https://vercel.com/docs/functions/limitations

Reproduce local hosting candidate test with the existing ILP Python environment: python -B tests/ilp-service/test_cloud_smoke.py.

## Release decision
Cloud schema baseline completed in quarantine; hosting package prepared and tested locally, deployment pending authorization. Secure integration, cloud end-to-end validation, manual/split/readmission exceptions, concurrency and operation rollover, old client protection, and production activation remain pending. Production GBEAA remains active. No new paid resources created.