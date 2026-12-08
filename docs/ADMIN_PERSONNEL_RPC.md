# Administrator personnel directory

Applied Supabase migration: scansafe_admin_personnel_directory.
Public RPC: get_scansafe_admin_personnel(), SECURITY INVOKER.
Private helper: scansafe_private.admin_personnel_directory(), SECURITY DEFINER, empty search_path, current auth.uid() checked against profiles.role=admin.
Returns owner_id, personnel (id/full_name/role for admin and staff), and aggregate evacuee profile count only.
Public and anon execute revoked; authenticated execute permitted subject to server-side administrator check.
No grants on profiles changed. No account data changes. Do not expose scansafe_private through Data API schemas.
