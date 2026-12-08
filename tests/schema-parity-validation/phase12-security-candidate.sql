-- Staging review only. Apply phase11-security-candidate.sql first.
begin;
-- Preserve authenticated and service-role access; remove anonymous entry points.
revoke execute on function public.get_my_admin_thread(),public.get_recent_report_exports(integer),public.get_recent_scan_history(integer),public.get_scansafe_evacuee_report_rows(),public.get_scansafe_report_summary(),public.get_staff_message_contacts(),public.get_staff_thread(uuid),public.log_scansafe_report_export(text,text),public.staff_send_scansafe_message(uuid,text),public.verify_qr_code(text) from public,anon;
-- current_user_role() and is_staff() retained pending policy dependency review.
commit;
