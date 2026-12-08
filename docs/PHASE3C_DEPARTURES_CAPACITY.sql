-- Phase 3C: per-member departure records; existing reservation arithmetic remains unchanged.
create table scansafe_private.member_departures(
 stay_id bigint not null,
 person_id uuid not null,
 departed_at timestamptz not null default now(),
 recorded_by uuid not null,
 reason text not null check(length(btrim(reason)) between 1 and 500),
 primary key(stay_id,person_id),
 foreign key(stay_id,person_id) references scansafe_private.member_arrivals(stay_id,person_id)
);
alter table scansafe_private.member_departures enable row level security;
revoke all on scansafe_private.member_departures from public,anon,authenticated;

create function scansafe_private.household_attendance_packet(p_barcode_value text) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare d jsonb; sid bigint; people jsonb;
begin
 d:=scansafe_private.household_scan_packet(p_barcode_value);
 if d->>'mode' is distinct from 'members' then return d; end if;
 select stay_id into sid from public.scansafe_operation_stays where operation_id=(d->>'operation_id')::bigint and group_id=(d->>'group_id')::bigint;
 select coalesce(jsonb_agg(m.value||jsonb_build_object('departed_at',x.departed_at) order by m.ordinality),'[]'::jsonb) into people
 from jsonb_array_elements(d->'members') with ordinality m(value,ordinality)
 left join scansafe_private.member_departures x on x.stay_id=sid and x.person_id=(m.value->>'person_id')::uuid;
 return d||jsonb_build_object('members',people,'review_token',md5((d->>'review_token')||people::text));
end $$;
revoke all on function scansafe_private.household_attendance_packet(text) from public,anon,authenticated;
grant execute on function scansafe_private.household_attendance_packet(text) to authenticated;
create function public.lookup_scansafe_household_attendance(p_barcode_value text) returns jsonb language sql stable security invoker set search_path='' as $$select scansafe_private.household_attendance_packet(p_barcode_value)$$;
revoke all on function public.lookup_scansafe_household_attendance(text) from public,anon,authenticated;
grant execute on function public.lookup_scansafe_household_attendance(text) to authenticated;

create function scansafe_private.record_household_attendance(p_barcode_value text,p_review_token text,p_person_ids uuid[],p_action text,p_reason text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare d jsonb; base jsonb; op bigint; gid bigint; eid bigint; sid bigint; n integer; reason text:=btrim(coalesce(p_reason,''));
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required'; end if;
 if p_action is null or p_action not in ('arrival','departure') or coalesce(cardinality(p_person_ids),0) not between 1 and 50 or array_position(p_person_ids,null) is not null or (select count(distinct x) from unnest(p_person_ids) x)<>cardinality(p_person_ids) then raise exception using errcode='22023',message='Select unique members and a valid attendance action'; end if;
 if p_action='departure' and length(reason) not between 1 and 500 then raise exception using errcode='22023',message='Departure reason required (1-500 characters)'; end if;
 op:=public.scansafe_operations_current();
 d:=scansafe_private.household_attendance_packet(p_barcode_value);
 if d->>'mode' is distinct from 'members' then raise exception using errcode='22023',message='Household attendance requires reconciliation'; end if;
 gid:=(d->>'group_id')::bigint; eid:=(d->>'evacuee_id')::bigint;
 perform 1 from public.evacuee_groups where group_id=gid for update;
 perform 1 from public.evacuees where evacuee_id=eid for update;
 perform 1 from public.barcodes where evacuee_id=eid for update;
 d:=scansafe_private.household_attendance_packet(p_barcode_value);
 if d->>'mode' is distinct from 'members' or d->>'review_token' is distinct from p_review_token or (d->>'operation_id')::bigint is distinct from op then raise exception using errcode='40001',message='Attendance changed. Scan again.'; end if;
 if p_action='arrival' then
  base:=scansafe_private.household_scan_packet(p_barcode_value);
  perform scansafe_private.confirm_member_arrivals(p_barcode_value,base->>'review_token',p_person_ids);
 else
  select stay_id into sid from public.scansafe_operation_stays where group_id=gid and operation_id=op and status='assigned' and released_at is null for update;
  if sid is null or not exists(select 1 from public.accommodation_assignments where group_id=gid and operation_id=op and assignment_status='active') then raise exception 'Active reservation required'; end if;
  if exists(select 1 from unnest(p_person_ids) id where not exists(select 1 from jsonb_array_elements(d->'members') m where m->>'person_id'=id::text and m->>'arrived_at' is not null and m->>'departed_at' is null)) then raise exception using errcode='22023',message='Select only members currently recorded present'; end if;
  insert into scansafe_private.member_departures(stay_id,person_id,recorded_by,reason) select sid,id,auth.uid(),reason from unnest(p_person_ids) id;
  perform public.log_scansafe_audit('household_member_departures','group',gid::text,jsonb_build_object('operation_id',op,'stay_id',sid,'departures',cardinality(p_person_ids),'reason',reason));
 end if;
 return scansafe_private.household_attendance_packet(p_barcode_value)||jsonb_build_object('confirmed',true,'recorded_count',cardinality(p_person_ids),'action',p_action);
end $$;
revoke all on function scansafe_private.record_household_attendance(text,text,uuid[],text,text) from public,anon,authenticated;
grant execute on function scansafe_private.record_household_attendance(text,text,uuid[],text,text) to authenticated;
create function public.record_scansafe_household_attendance(p_barcode_value text,p_review_token text,p_person_ids uuid[],p_action text,p_reason text default null) returns jsonb language sql security invoker set search_path='' as $$select scansafe_private.record_household_attendance(p_barcode_value,p_review_token,p_person_ids,p_action,p_reason)$$;
revoke all on function public.record_scansafe_household_attendance(text,text,uuid[],text,text) from public,anon,authenticated;
grant execute on function public.record_scansafe_household_attendance(text,text,uuid[],text,text) to authenticated;

-- Never infer departures when a group or operation is released.
create function scansafe_private.require_member_departures_before_release() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if (new.status='released' or new.released_at is not null) and old.status<>'released' and exists(select 1 from scansafe_private.member_arrivals a where a.stay_id=old.stay_id and not exists(select 1 from scansafe_private.member_departures d where d.stay_id=a.stay_id and d.person_id=a.person_id)) then raise exception using errcode='22023',message='Record all present member departures before releasing this household or closing the operation'; end if;
 return new;
end $$;
revoke all on function scansafe_private.require_member_departures_before_release() from public,anon,authenticated;
create trigger scansafe_require_member_departures_before_release before update of status,released_at on public.scansafe_operation_stays for each row execute function scansafe_private.require_member_departures_before_release();

create function scansafe_private.attendance_capacity_summary() returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare op bigint; rows jsonb; reserved integer; present integer; unknown integer;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required'; end if;
 select operation_id into op from public.scansafe_operations where status='active';
 with by_assignment as (
 select a.space_id,coalesce(a.occupant_count,0) slots,
 case when st.stay_id is not null and st.status='assigned' and st.released_at is null and exists(select 1 from scansafe_private.member_arrivals r where r.stay_id=st.stay_id) then (select count(*) from scansafe_private.member_arrivals r where r.stay_id=st.stay_id and not exists(select 1 from scansafe_private.member_departures d where d.stay_id=r.stay_id and d.person_id=r.person_id))::integer else 0 end as present,
 case when st.stay_id is not null and st.status='assigned' and st.released_at is null and (exists(select 1 from scansafe_private.member_arrivals r where r.stay_id=st.stay_id) or (st.checked_in_at is null and exists(select 1 from scansafe_private.verified_household_members x where x.group_id=a.group_id))) then 0 else coalesce(a.occupant_count,0) end as unknown
 from public.accommodation_assignments a left join public.scansafe_operation_stays st on st.group_id=a.group_id and st.operation_id=a.operation_id
 where a.assignment_status='active' and a.operation_id=op
 ), per_space as (
 select s.space_id,s.space_code,coalesce(s.space_name,s.space_code) space_name,s.capacity,s.current_occupancy reserved_capacity,coalesce(sum(b.present),0)::integer confirmed_present,
 (coalesce(sum(b.unknown),0)+greatest(0,s.current_occupancy-coalesce(sum(b.slots),0)))::integer unknown_reserved_slots,
 s.current_occupancy<>coalesce(sum(b.slots),0) as reservation_mismatch
 from public.accommodation_spaces s left join by_assignment b on b.space_id=s.space_id group by s.space_id
 )
 select coalesce(jsonb_agg(to_jsonb(p) order by p.space_code),'[]'::jsonb),coalesce(sum(p.reserved_capacity),0),coalesce(sum(p.confirmed_present),0),coalesce(sum(p.unknown_reserved_slots),0) into rows,reserved,present,unknown from per_space p;
 return jsonb_build_object('viewer_id',auth.uid(),'operation_id',op,'reserved_capacity',reserved,'confirmed_present',present,'unknown_reserved_slots',unknown,'spaces',rows);
end $$;
revoke all on function scansafe_private.attendance_capacity_summary() from public,anon,authenticated;
grant execute on function scansafe_private.attendance_capacity_summary() to authenticated;
create function public.get_scansafe_attendance_capacity() returns jsonb language sql stable security invoker set search_path='' as $$select scansafe_private.attendance_capacity_summary()$$;
revoke all on function public.get_scansafe_attendance_capacity() from public,anon,authenticated;
grant execute on function public.get_scansafe_attendance_capacity() to authenticated;
notify pgrst,'reload schema';
