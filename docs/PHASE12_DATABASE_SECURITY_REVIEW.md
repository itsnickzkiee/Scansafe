# Phase 12 database security review (2026-12-08)
Production read-only catalog: public 25 tables, scansafe_private 30 tables; all 55 RLS enabled. 13 public tables have some direct client grant; zero private tables directly granted SELECT/INSERT/UPDATE/DELETE to anon/authenticated. Public SECURITY DEFINER: 111 total, 19 anon-executable, 73 authenticated-executable. Private SECURITY DEFINER: 96 total, zero anon-executable, 63 authenticated-executable. One mutable search path, sync_space_status. Advisor reports leaked-password protection disabled and 32 RLS-enabled tables without policies (reviewed private RPC-only pattern must not be weakened merely to silence advisory).

Candidates: phase11-security-candidate.sql fixes search path and revokes direct trigger-function execution. phase12-security-candidate.sql removes anonymous EXECUTE from 10 explicit application RPCs while retaining existing authenticated/service-role grants. Preserve current_user_role and is_staff pending policy dependency audit. Do not blanket-revoke required internal RPC helpers or grant policies to private tables.

Remaining gates: review each callable privileged routine and role/owner guard (including nested wrappers), check public relation and storage policies with two distinct synthetic owners, check session revocation and suspended staff, enable leaked-password protection if supported by plan, review current Auth settings, rerun advisors after actual staging deployment. Review candidate SMS/push/chat/split schemas separately. Local fixture stubs are not real Auth/Storage/PostgREST acceptance. No live permissions or database records changed.

Official remediation: https://supabase.com/docs/guides/database/database-linter?lint=0011_function_search_path_mutable
https://supabase.com/docs/guides/database/database-linter?lint=0028_anon_security_definer_function_executable
https://supabase.com/docs/guides/auth/password-security#password-strength-and-leaked-password-protection
