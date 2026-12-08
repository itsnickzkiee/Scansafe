-- Candidate only: revoke direct invocation of verified trigger-only routines.
begin;
do $$
declare r record;
begin
 for r in select p.oid::regprocedure as signature,p.prorettype='trigger'::regtype as is_trigger
 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
 where n.nspname='public' and p.pronargs=0 and p.proname in
 ('sync_space_status','generate_barcode_after_approval','handle_new_scansafe_auth_user','notify_scansafe_approval','notify_scansafe_assignment','scansafe_auto_unarchive_conversation','scansafe_record_registration_approval','scansafe_record_registration_submission')
 loop
 if not r.is_trigger then raise exception 'Expected trigger-only routine'; end if;
 execute format('revoke execute on function %s from public,anon,authenticated',r.signature);
 end loop;
end $$;
alter function public.sync_space_status() set search_path=pg_catalog;
commit;
