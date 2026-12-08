-- Phase 3E: persistent visit history, member re-entry and reservation-only readmission.
-- The Phase 3B/3C tables are current-visit projections; prior visits remain in member_visits.
do $$begin
 if exists(select 1 from scansafe_private.member_arrivals) or exists(select 1 from scansafe_private.member_departures) then
  raise exception 'Existing member attendance requires explicit historical migration before enabling visits';
 end if;
end$$;
create table scansafe_private.member_visits(
 visit_id bigint generated always as identity primary key,
 stay_id bigint not null references public.scansafe_operation_stays(stay_id),
 admission_started_at timestamptz not null,
 person_id uuid not null references scansafe_private.verified_household_members(person_id),
 assignment_id bigint not null references public.accommodation_assignments(assignment_id),
 arrived_at timestamptz not null,
 arrived_by uuid not null,
 departed_at timestamptz,
 departed_by uuid,
 departure_reason text,
 check((departed_at is null and departed_by is null and departure_reason is null) or (departed_at>=arrived_at and departed_by is not null and length(btrim(departure_reason)) between 1 and 500))
);
create unique index scansafe_one_open_member_visit on scansafe_private.member_visits(stay_id,person_id) where departed_at is null;
alter table scansafe_private.member_visits enable row level security;
revoke all on scansafe_private.member_visits from public,anon,authenticated;
create function scansafe_private.log_member_visit() returns trigger language plpgsql security definer set search_path='' as $$
declare epoch timestamptz; n integer;
begin
 if tg_table_name='member_arrivals' then
  select admitted_at into epoch from public.scansafe_operation_stays where stay_id=new.stay_id and status='assigned' and released_at is null;
  if epoch is null then raise exception 'Active stay required for member visit'; end if;
  insert into scansafe_private.member_visits(stay_id,admission_started_at,person_id,assignment_id,arrived_at,arrived_by) values(new.stay_id,epoch,new.person_id,new.assignment_id,new.arrived_at,new.recorded_by);
 else
  update scansafe_private.member_visits set departed_at=new.departed_at,departed_by=new.recorded_by,departure_reason=new.reason where stay_id=new.stay_id and person_id=new.person_id and departed_at is null;
  get diagnostics n=row_count;
  if n<>1 then raise exception 'Exactly one open visit required for departure'; end if;
 end if;
 return new;
end$$;
revoke all on function scansafe_private.log_member_visit() from public,anon,authenticated;
create trigger scansafe_log_member_visit after insert or update on scansafe_private.member_arrivals for each row execute function scansafe_private.log_member_visit();
create trigger scansafe_close_member_visit after insert on scansafe_private.member_departures for each row execute function scansafe_private.log_member_visit();

-- The projections are cleared only on readmission after every visit is closed.
create function scansafe_private.prepare_member_readmission() returns trigger language plpgsql security definer set search_path='' as $$
declare last_release timestamptz;
begin
 if new.status<>'admitted' or (tg_op='UPDATE' and old.status<>'released') or not exists(select 1 from public.evacuees where group_id=new.group_id and registration_require_roster) then return new; end if;
 select max(released_at) into last_release from public.scansafe_operation_stays where group_id=new.group_id and status='released';
 if last_release is not null and now()<last_release+interval '12 hours' then raise exception '12-hour automatic readmission cooldown is active'; end if;
 if tg_op='UPDATE' then
  if exists(select 1 from scansafe_private.member_visits where stay_id=old.stay_id and departed_at is null) then raise exception 'Record all departures before readmission'; end if;
  if new.admitted_at<=old.admitted_at then raise exception 'New admission timestamp required'; end if;
  delete from scansafe_private.member_departures where stay_id=old.stay_id;
  delete from scansafe_private.member_arrivals where stay_id=old.stay_id;
 end if;
 return new;
end$$;
revoke all on function scansafe_private.prepare_member_readmission() from public,anon,authenticated;
create trigger scansafe_prepare_member_readmission before insert or update of status on public.scansafe_operation_stays for each row execute function scansafe_private.prepare_member_readmission();

-- Use the current open visit count for whole-group check-in and release protection.
create or replace function scansafe_private.guard_household_group_checkin() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.checked_in_at is not null and (tg_op='INSERT' or old.checked_in_at is null) and exists(select 1 from public.evacuees e where e.group_id=new.group_id and e.registration_require_roster) then
  if (select count(*) from scansafe_private.member_visits v join scansafe_private.verified_household_members x on x.person_id=v.person_id where v.stay_id=new.stay_id and v.admission_started_at=new.admitted_at and v.departed_at is null and x.group_id=new.group_id)<>new.group_size then raise exception using errcode='22023',message='Use household member attendance selection before group check-in'; end if;
 end if;
 return new;
end$$;
create or replace function scansafe_private.require_member_departures_before_release() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if (new.status='released' or new.released_at is not null) and old.status<>'released' and exists(select 1 from scansafe_private.member_visits v where v.stay_id=old.stay_id and v.departed_at is null) then raise exception using errcode='22023',message='Record all present member departures before releasing this household or closing the operation'; end if;
 return new;
end$$;
-- Preserve the existing first-arrival/GBeAA routine; count present rather than ever-arrived.
do $$
declare d text; old_text text:='select count(*) into n from scansafe_private.member_arrivals where stay_id=st.stay_id;';new_text text:='select count(*) into n from scansafe_private.member_visits where stay_id=st.stay_id and admission_started_at=st.admitted_at and departed_at is null;';
begin
 select pg_get_functiondef('scansafe_private.confirm_member_arrivals(text,text,uuid[])'::regprocedure) into d;
 if strpos(d,old_text)=0 then raise exception 'Existing arrival procedure differs from expected version'; end if;
 execute replace(d,old_text,new_text);
end$$;
create or replace function scansafe_private.household_attendance_packet(p_barcode_value text) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare d jsonb; sid bigint; people jsonb; latest public.scansafe_operation_stays%rowtype; roster jsonb; ready boolean;
begin
 d:=scansafe_private.household_scan_packet(p_barcode_value);
 if d->>'mode'='blocked' and d->>'valid'='true' and d->>'operation_id' is not null then
  roster:=scansafe_private.read_verified_members((d->>'evacuee_id')::bigint);
  select * into latest from public.scansafe_operation_stays where group_id=(d->>'group_id')::bigint and status='released' and released_at is not null order by released_at desc,stay_id desc limit 1;
  if roster->>'state'='verified' and latest.stay_id is not null and exists(select 1 from public.evacuees where evacuee_id=(d->>'evacuee_id')::bigint and current_status='released') and not exists(select 1 from public.accommodation_assignments where group_id=latest.group_id and assignment_status='active') and not exists(select 1 from scansafe_private.member_visits v join public.scansafe_operation_stays s on s.stay_id=v.stay_id where s.group_id=latest.group_id and v.departed_at is null) then
   ready:=now()>=latest.released_at+interval '12 hours';
   return d||jsonb_build_object('readmission_ready',ready,'cooldown_until',latest.released_at+interval '12 hours','review_token',md5((d->>'review_token')||latest.stay_id::text||latest.released_at::text||ready::text),'message',case when ready then 'Eligible for confirmed household readmission. No member arrival is inferred.' else 'Automatic readmission cooldown is active. Refer urgent shelter needs to authorized personnel.' end);
  end if;
 end if;
 if d->>'mode' is distinct from 'members' then return d; end if;
 select stay_id into sid from public.scansafe_operation_stays where operation_id=(d->>'operation_id')::bigint and group_id=(d->>'group_id')::bigint;
 select coalesce(jsonb_agg(m.value||jsonb_build_object('departed_at',x.departed_at) order by m.ordinality),'[]'::jsonb) into people
 from jsonb_array_elements(d->'members') with ordinality m(value,ordinality)
 left join scansafe_private.member_departures x on x.stay_id=sid and x.person_id=(m.value->>'person_id')::uuid;
 return d||jsonb_build_object('members',people,'review_token',md5((d->>'review_token')||people::text));
end$$;
create or replace function scansafe_private.record_household_attendance(p_barcode_value text,p_review_token text,p_person_ids uuid[],p_action text,p_reason text) returns jsonb language plpgsql security definer set search_path='' as $$
declare d jsonb; base jsonb; op bigint; gid bigint; eid bigint; st public.scansafe_operation_stays%rowtype; a public.accommodation_assignments%rowtype; reason text:=btrim(coalesce(p_reason,''));
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required'; end if;
 if p_action is null or p_action not in ('arrival','departure','reentry') or coalesce(cardinality(p_person_ids),0) not between 1 and 50 or array_position(p_person_ids,null) is not null or (select count(distinct x) from unnest(p_person_ids) x)<>cardinality(p_person_ids) then raise exception using errcode='22023',message='Select unique members and valid action'; end if;
 if p_action='departure' and length(reason) not between 1 and 500 then raise exception using errcode='22023',message='Departure reason required'; end if;
 op:=public.scansafe_operations_current();d:=scansafe_private.household_attendance_packet(p_barcode_value);
 if d->>'mode' is distinct from 'members' then raise exception 'Household attendance requires reconciliation'; end if;
 gid:=(d->>'group_id')::bigint;eid:=(d->>'evacuee_id')::bigint;
 perform 1 from public.evacuee_groups where group_id=gid for update;
 perform 1 from public.evacuees where evacuee_id=eid for update;
 perform 1 from public.barcodes where evacuee_id=eid for update;
 d:=scansafe_private.household_attendance_packet(p_barcode_value);
 if d->>'mode' is distinct from 'members' or d->>'review_token' is distinct from p_review_token or (d->>'operation_id')::bigint is distinct from op then raise exception using errcode='40001',message='Attendance changed. Scan again.'; end if;
 if p_action='arrival' then
  base:=scansafe_private.household_scan_packet(p_barcode_value);
  perform scansafe_private.confirm_member_arrivals(p_barcode_value,base->>'review_token',p_person_ids);
 else
  select * into a from public.accommodation_assignments where group_id=gid and operation_id=op and assignment_status='active' for update;
  select * into st from public.scansafe_operation_stays where group_id=gid and operation_id=op and status='assigned' and released_at is null for update;
  if st.stay_id is null or a.assignment_id is null or a.occupant_count<>st.group_size then raise exception 'Active reservation required'; end if;
  if exists(select 1 from unnest(p_person_ids) id where not exists(select 1 from jsonb_array_elements(d->'members') m where m->>'person_id'=id::text and m->>'arrived_at' is not null and (case when p_action='departure' then m->>'departed_at' is null else m->>'departed_at' is not null end))) then raise exception using errcode='22023',message='Select eligible household members'; end if;
  if p_action='departure' then
   insert into scansafe_private.member_departures(stay_id,person_id,recorded_by,reason) select st.stay_id,id,auth.uid(),reason from unnest(p_person_ids) id;
  else
   delete from scansafe_private.member_departures where stay_id=st.stay_id and person_id=any(p_person_ids);
   update scansafe_private.member_arrivals set assignment_id=a.assignment_id,arrived_at=now(),recorded_by=auth.uid() where stay_id=st.stay_id and person_id=any(p_person_ids);
   if (select count(*) from scansafe_private.member_visits where stay_id=st.stay_id and admission_started_at=st.admitted_at and departed_at is null)=st.group_size then update public.scansafe_operation_stays set checked_in_at=coalesce(checked_in_at,now()) where stay_id=st.stay_id; end if;
  end if;
  perform public.log_scansafe_audit('household_member_'||p_action,'group',gid::text,jsonb_build_object('operation_id',op,'stay_id',st.stay_id,'count',cardinality(p_person_ids),'reason',nullif(reason,'')));
 end if;
 return scansafe_private.household_attendance_packet(p_barcode_value)||jsonb_build_object('confirmed',true,'recorded_count',cardinality(p_person_ids),'action',p_action);
end$$;
create function scansafe_private.readmit_verified_household(p_barcode_value text,p_review_token text) returns jsonb language plpgsql security definer set search_path='' as $$
declare d jsonb; op bigint; gid bigint; eid bigint; prev public.scansafe_operation_stays%rowtype; a public.accommodation_assignments%rowtype; sz integer; current_row bigint;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required'; end if;
 op:=public.scansafe_operations_current();d:=scansafe_private.household_attendance_packet(p_barcode_value);
 if d->>'readmission_ready' is distinct from 'true' then raise exception 'Readmission not eligible'; end if;
 gid:=(d->>'group_id')::bigint;eid:=(d->>'evacuee_id')::bigint;
 select group_size into sz from public.evacuee_groups where group_id=gid for update;
 perform 1 from public.evacuees where evacuee_id=eid for update;
 perform 1 from public.barcodes where evacuee_id=eid for update;
 d:=scansafe_private.household_attendance_packet(p_barcode_value);
 if d->>'readmission_ready' is distinct from 'true' or d->>'review_token' is distinct from p_review_token or (d->>'operation_id')::bigint is distinct from op or sz is distinct from (d->>'group_size')::integer then raise exception using errcode='40001',message='Readmission changed; scan again'; end if;
 select * into prev from public.scansafe_operation_stays where group_id=gid and status='released' and released_at is not null order by released_at desc,stay_id desc limit 1 for update;
 if prev.stay_id is null or now()<prev.released_at+interval '12 hours' then raise exception 'Readmission cooldown active'; end if;
 if prev.operation_id=op then
  select * into a from public.accommodation_assignments where group_id=gid and operation_id=op order by coalesce(completed_at,assigned_at) desc,assignment_id desc limit 1;
  insert into public.scansafe_stay_history(source_stay_id,operation_id,group_id,group_size,full_name,members,arrival_time,departure_time,duration_seconds,space_code,space_name,shelter_name,release_reason)
  values(prev.stay_id,op,gid,prev.group_size,prev.full_name,prev.members,prev.checked_in_at,prev.released_at,case when prev.checked_in_at is not null then greatest(0,extract(epoch from prev.released_at-prev.checked_in_at)::bigint) end,a.space_snapshot->>'space_code',a.space_snapshot->>'space_name',a.space_snapshot->>'shelter_name','Completed before verified household readmission') on conflict(source_stay_id,departure_time) do nothing;
  update public.scansafe_operation_stays set status='admitted',admitted_at=now(),checked_in_at=null,released_at=null,group_size=sz,members=public.scansafe_operations_members(gid) where stay_id=prev.stay_id;
 else
  if exists(select 1 from public.scansafe_operation_stays where operation_id=op and group_id=gid) then raise exception 'Current operation stay requires reconciliation'; end if;
  insert into public.scansafe_operation_stays(operation_id,group_id,group_size,full_name,members,status) values(op,gid,sz,d->>'full_name',public.scansafe_operations_members(gid),'admitted');
 end if;
 update public.evacuees set current_status='registered' where group_id=gid and approval_status='approved' and current_status='released';
 perform public.log_scansafe_audit('verified_household_readmitted','group',gid::text,jsonb_build_object('operation_id',op,'previous_stay_id',prev.stay_id,'previous_release',prev.released_at));
 return scansafe_private.household_attendance_packet(p_barcode_value)||jsonb_build_object('readmission_confirmed',true);
end$$;
revoke all on function scansafe_private.readmit_verified_household(text,text) from public,anon,authenticated;
grant execute on function scansafe_private.readmit_verified_household(text,text) to authenticated;
create function public.readmit_scansafe_verified_household(p_barcode_value text,p_review_token text) returns jsonb language sql security invoker set search_path='' as $$select scansafe_private.readmit_verified_household(p_barcode_value,p_review_token)$$;
revoke all on function public.readmit_scansafe_verified_household(text,text) from public,anon,authenticated;
grant execute on function public.readmit_scansafe_verified_household(text,text) to authenticated;
notify pgrst,'reload schema';
