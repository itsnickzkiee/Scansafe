-- 14H.4.4 lifecycle overlay candidate, not a migration.
-- Requires native split lifecycle, mixed overlay, native UI/report/needs/
-- closure compatibility. Install only in a reviewed coordinated release.
begin;
DO $gate$ BEGIN
 if to_regclass('split_stage.events') is null or to_regclass('split_stage.notice_outbox') is null
 or to_regprocedure('scansafe_private.ilp_assert_mixed_ledger()') is null
 or to_regprocedure('split_stage.lock_review(bigint,integer)') is null then
  raise exception 'Mixed lifecycle prerequisites missing';
 end if;
 if position('pg_advisory_xact_lock' in pg_get_functiondef('split_stage.lock_review(bigint,integer)'::regprocedure))=0
 or position('active_reservation_ledger' in pg_get_functiondef('scansafe_private.assert_space_reservations(bigint)'::regprocedure))=0 then
  raise exception 'Serialized combined-ledger lifecycle required';
 end if;
END $gate$;

-- Runs inside the originating transaction, after reserve/reunion/release/
-- attendance has updated its state and inserted the unique revision event.
create function split_stage.validate_lifecycle_event()
returns trigger language plpgsql security invoker set search_path='' as $f$
declare r split_stage.reservations%rowtype; n bigint; sid bigint; current_stay bigint;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) or new.actor is distinct from auth.uid() then
  raise exception using errcode='42501',message='Authorized staff event required';
 end if;
 select * into strict r from split_stage.reservations where reservation_id=new.reservation_id;
 if r.revision is distinct from new.revision then raise exception using errcode='40001',message='Lifecycle revision changed';end if;
 if (new.event_type='split_reserved' and r.status<>'split') or (new.event_type='reunified' and r.status<>'reunified') or (new.event_type='released' and r.status<>'released') then
  raise exception using errcode='23514',message='Event and reservation state disagree';
 end if;
 perform scansafe_private.ilp_assert_mixed_ledger();
 if r.status in ('split','reunified') then
  select stay_id into strict current_stay from public.scansafe_operation_stays where group_id=r.group_id and operation_id=r.operation_id and status='assigned' and released_at is null and group_size=r.group_size;
  select coalesce(sum(reserved_slots),0) into n from scansafe_private.active_reservation_ledger where group_id=r.group_id and operation_id=r.operation_id;
  if n<>r.group_size then raise exception using errcode='23514',message='Incomplete household reservation';end if;
  if r.status='reunified' and (
   not exists(select 1 from public.accommodation_assignments a where a.assignment_id=r.whole_assignment_id and a.group_id=r.group_id and a.operation_id=r.operation_id and a.assignment_status='active' and a.occupant_count=r.group_size)
   or exists(select 1 from scansafe_private.active_reservation_ledger l where l.group_id=r.group_id and l.reservation_mode='split')) then
   raise exception using errcode='23514',message='Reunion must have exactly one whole reservation';
  end if;
  if exists(select 1 from scansafe_private.member_visits v where v.split_reservation_id=r.reservation_id and v.departed_at is null and (v.stay_id<>current_stay or not exists(select 1 from split_stage.placements p where p.reservation_id=r.reservation_id and p.person_id=v.person_id))) then
   raise exception using errcode='23514',message='Open visit does not match household placement';
  end if;
 elsif r.status='released' then
  if exists(select 1 from scansafe_private.active_reservation_ledger where group_id=r.group_id)
   or exists(select 1 from scansafe_private.member_visits where split_reservation_id=r.reservation_id and departed_at is null)
   or not exists(select 1 from public.scansafe_operation_stays where group_id=r.group_id and operation_id=r.operation_id and status='released' and released_at is not null) then
   raise exception using errcode='23514',message='Released reservation still has active capacity or attendance';
  end if;
 end if;
 for sid in select distinct x.space_id from (
  select p.space_id from split_stage.placements p where p.reservation_id=r.reservation_id
  union select a.space_id from public.accommodation_assignments a where a.assignment_id=r.whole_assignment_id
 ) x order by 1 loop
  perform scansafe_private.assert_space_reservations(sid);
 end loop;
 return new;
end$f$;
create trigger aa_validate_managed_lifecycle after insert on split_stage.events
for each row execute function split_stage.validate_lifecycle_event();

-- In-app notifications only. The unique reservation/revision event prevents
-- duplicate notices on replay. Reunification already inserts a native whole
-- assignment which fires notify_scansafe_assignment; do not send a second one.
create function split_stage.notify_managed_lifecycle()
returns trigger language plpgsql security invoker set search_path='' as $f$
declare r split_stage.reservations%rowtype; title_text text; body_text text;
begin
 if new.event_type not in ('split_reserved','released') then return new;end if;
 if auth.uid() is null or not coalesce(public.is_staff(),false) or new.actor is distinct from auth.uid() then raise exception using errcode='42501',message='Staff required';end if;
 select * into strict r from split_stage.reservations where reservation_id=new.reservation_id;
 if new.event_type='split_reserved' then
  title_text:='Accommodation Assignment';body_text:='Your household has reviewed accommodation placements. Check your assigned spaces in ScanSafe. Reservation does not confirm attendance.';
 else
  title_text:='Accommodation Released';body_text:='Your household accommodation reservation has ended. Your stay history is retained.';
 end if;
 insert into public.notifications(created_by,recipient_id,title,message,notification_level,status,audience,category)
 select distinct new.actor,e.auth_user_id,title_text,body_text,'info','active','specific','accommodation'
 from public.evacuees e join public.profiles p on p.id=e.auth_user_id
 where e.group_id=r.group_id and e.approval_status='approved';
 return new;
end$f$;
create trigger zz_notify_managed_lifecycle after insert on split_stage.events
for each row execute function split_stage.notify_managed_lifecycle();
revoke all on function split_stage.validate_lifecycle_event(),split_stage.notify_managed_lifecycle() from public,anon,authenticated,service_role;
commit;