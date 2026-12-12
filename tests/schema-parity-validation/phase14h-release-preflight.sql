-- Read-only release preflight. Run in the intended project's SQL editor.
-- No user identities, credentials or record-level details returned.
with checks as (
 select
  (select count(*) from public.scansafe_operations where status='active') active_operations,
  (select count(*) from scansafe_private.active_reservation_ledger where reservation_mode='whole') active_whole_rows,
  (select count(*) from scansafe_private.active_reservation_ledger where reservation_mode='split') active_split_rows,
  (select count(*) from public.accommodation_spaces s where s.current_occupancy is distinct from
   (select coalesce(sum(l.reserved_slots),0) from scansafe_private.active_reservation_ledger l where l.space_id=s.space_id)
   or s.current_occupancy>s.capacity or (s.status='inactive' and s.current_occupancy<>0)) ledger_mismatches,
  exists(select 1 from pg_namespace where nspname='split_stage') native_split_installed,
  to_regprocedure('scansafe_private.ilp_review_whole_space(bigint)') is not null advisory_installed,
  to_regprocedure('scansafe_private.ilp_reservation_snapshot(bigint,bigint,bigint)') is not null reservation_snapshot_installed,
  to_regprocedure('scansafe_private.ilp_commit_reservation(bigint,bigint,bigint,text,bigint,text)') is not null reservation_commit_installed,
  to_regprocedure('scansafe_private.ilp_service_reservation_commit(uuid,uuid,bigint,bigint,bigint,text,bigint,text)') is not null reservation_bridge_installed,
  to_regprocedure('scansafe_private.ilp_assert_mixed_ledger()') is not null mixed_guard_installed,
  to_regprocedure('split_stage.validate_lifecycle_event()') is not null lifecycle_guard_installed,
  coalesce((select rolcanlogin from pg_roles where rolname='scansafe_ilp_service'),false) production_role_login_enabled,
  position('P5504' in pg_get_functiondef('public.scansafe_ops_manual_base(bigint,text)'::regprocedure))=0 manual_base_available
) select * from checks;