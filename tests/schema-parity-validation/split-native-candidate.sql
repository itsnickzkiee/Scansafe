-- Phase 10D.7B-E: STAGING-ONLY lifecycle candidate.
-- Uses real UUID identity shape, selected deployed functions and a synthetic roster.
-- Do not apply to production: existing member_visits and legacy consumers still require migration.
create schema split_stage;
alter table scansafe_private.verified_household_members add constraint native_verified_group_person unique(group_id,person_id);
create view split_stage.verified_members with(security_invoker=true) as
select x.person_id,x.group_id,coalesce(case when m.relationship='Representative' then e.age>=18 else m.birth_date<=((now() at time zone 'Asia/Manila')::date-interval '18 years')::date end,false) known_adult
from scansafe_private.verified_household_members x join scansafe_private.household_roster_members m on m.member_id=x.source_member_id join public.evacuees e on e.evacuee_id=x.evacuee_id;
create table split_stage.reservations(
 reservation_id bigint generated always as identity primary key, group_id bigint not null references public.evacuee_groups,
 operation_id bigint not null references public.scansafe_operations, group_size integer not null check(group_size between 2 and 50),
 status text not null default 'split' check(status in ('split','reunified','released')),
 whole_assignment_id bigint references public.accommodation_assignments,
 revision integer not null default 1, actor uuid not null, reason text not null check(length(btrim(reason)) between 1 and 500),
 created_at timestamptz not null default now(), closed_at timestamptz,
 unique(reservation_id,group_id), check((status='split' and whole_assignment_id is null and closed_at is null) or (status='reunified' and whole_assignment_id is not null and closed_at is null) or (status='released' and closed_at is not null)));
create unique index one_active_stage_group on split_stage.reservations(group_id) where status<>'released';
create table split_stage.placements(
 reservation_id bigint not null, group_id bigint not null, person_id uuid not null, space_id bigint not null references public.accommodation_spaces,
 primary key(reservation_id,person_id),
 foreign key(reservation_id,group_id) references split_stage.reservations(reservation_id,group_id),
 foreign key(group_id,person_id) references scansafe_private.verified_household_members(group_id,person_id));

-- Preserve native member arrivals/departures and visit history; extend rather than replace.
alter table scansafe_private.member_arrivals alter column assignment_id drop not null, add column split_reservation_id bigint;
alter table scansafe_private.member_visits alter column assignment_id drop not null, add column split_reservation_id bigint;
alter table scansafe_private.member_arrivals add constraint native_arrival_reservation_kind check ((assignment_id is not null) <> (split_reservation_id is not null)), add foreign key(split_reservation_id,person_id) references split_stage.placements(reservation_id,person_id);
alter table scansafe_private.member_visits add constraint native_visit_reservation_kind check ((assignment_id is not null) <> (split_reservation_id is not null)), add foreign key(split_reservation_id,person_id) references split_stage.placements(reservation_id,person_id);
create view split_stage.visits with(security_invoker=true) as select visit_id,split_reservation_id reservation_id,person_id,arrived_at,departed_at,arrived_by,departed_by,departure_reason from scansafe_private.member_visits where split_reservation_id is not null;
CREATE OR REPLACE FUNCTION scansafe_private.log_member_visit()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare epoch timestamptz; n integer;
begin
 if tg_table_name='member_arrivals' then
  select admitted_at into epoch from public.scansafe_operation_stays where stay_id=new.stay_id and status='assigned' and released_at is null;
  if epoch is null then raise exception 'Active stay required for member visit'; end if;
  insert into scansafe_private.member_visits(stay_id,admission_started_at,person_id,assignment_id,split_reservation_id,arrived_at,arrived_by) values(new.stay_id,epoch,new.person_id,new.assignment_id,new.split_reservation_id,new.arrived_at,new.recorded_by);
 else
  update scansafe_private.member_visits set departed_at=new.departed_at,departed_by=new.recorded_by,departure_reason=new.reason where stay_id=new.stay_id and person_id=new.person_id and departed_at is null;
  get diagnostics n=row_count;
  if n<>1 then raise exception 'Exactly one open visit required for departure'; end if;
 end if;
 return new;
end$function$;


create table split_stage.events(
 event_id bigint generated always as identity primary key,reservation_id bigint not null references split_stage.reservations,
 revision integer not null, event_type text not null,actor uuid not null, occurred_at timestamptz not null default now(), details jsonb not null,
 unique(reservation_id,revision));
-- Transactional notification intent only: no external SMS/push or delivery worker.
create table split_stage.notice_outbox(
 event_id bigint primary key references split_stage.events, group_id bigint not null references public.evacuee_groups,
 event_type text not null, status text not null default 'queued_not_sent' check(status='queued_not_sent'));

alter table split_stage.reservations enable row level security;
alter table split_stage.placements enable row level security;

alter table split_stage.events enable row level security;
alter table split_stage.notice_outbox enable row level security;
revoke all on schema split_stage from public,anon,authenticated;
revoke all on all tables in schema split_stage from public,anon,authenticated;
-- Canonical active capacity; reunited headers are represented by the original whole assignment only.
create or replace view scansafe_private.active_reservation_ledger with(security_invoker=true) as
select 'whole'::text reservation_mode,a.assignment_id reservation_id,a.group_id,a.operation_id,a.space_id,a.occupant_count::bigint reserved_slots
from public.accommodation_assignments a where a.assignment_status='active'
union all
select 'split'::text,r.reservation_id,r.group_id,r.operation_id,p.space_id,count(*)::bigint
from split_stage.reservations r join split_stage.placements p using(reservation_id) where r.status='split'
group by r.reservation_id,r.group_id,r.operation_id,p.space_id;
create or replace function scansafe_private.assert_space_reservations(p_space bigint) returns void language plpgsql security definer set search_path='' as $$
declare s public.accommodation_spaces%rowtype; n bigint;
begin
 select * into s from public.accommodation_spaces where space_id=p_space for update;
 if not found then raise exception 'Space missing';end if;
 select coalesce(sum(reserved_slots),0) into n from scansafe_private.active_reservation_ledger where space_id=p_space;
 if s.current_occupancy<>n or n>s.capacity or n<0 or (s.status='inactive' and n<>0) then raise exception using errcode='23514',message='Combined reservation mismatch';end if;
end$$;
create function split_stage.guard_whole() returns trigger language plpgsql set search_path='' as $$
begin
 if new.assignment_status='active' and exists(select 1 from split_stage.reservations where group_id=new.group_id and status='split') then raise exception using errcode='23505',message='Active split reservation exists';end if;
 return new;
end$$;
create trigger aa_stage_guard_whole before insert on public.accommodation_assignments for each row execute function split_stage.guard_whole();
-- A legacy transfer/release must never bypass the staged presence lifecycle.
create function split_stage.guard_managed_whole() returns trigger language plpgsql set search_path='' as $$
begin
 if old.assignment_status='active' and new.assignment_status<>'active' and exists(select 1 from split_stage.reservations where whole_assignment_id=old.assignment_id and status='reunified') then raise exception using errcode='22023',message='Managed reservation requires unified lifecycle action';end if;
 return new;
end$$;
create trigger aa_stage_guard_managed_whole before update on public.accommodation_assignments for each row execute function split_stage.guard_managed_whole();
-- All write functions run only inside the isolated owner harness; no API grants.
create function split_stage.staff() returns void language plpgsql set search_path='' as $$
begin if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff required';end if;end$$;
create function split_stage.audit(p_id bigint,p_type text,p_details jsonb,p_notice boolean) returns void language plpgsql set search_path='' as $$
declare eid bigint; r split_stage.reservations%rowtype;
begin
 select * into strict r from split_stage.reservations where reservation_id=p_id;
 insert into split_stage.events(reservation_id,revision,event_type,actor,details) values(p_id,r.revision,p_type,auth.uid(),p_details) returning event_id into eid;
 if p_notice then insert into split_stage.notice_outbox(event_id,group_id,event_type) values(eid,r.group_id,p_type);end if;
end$$;
create function split_stage.reserve(p_group bigint,p_expected_operation bigint,p_placements jsonb,p_snapshot jsonb,p_reason text,p_guardian boolean) returns bigint language plpgsql set search_path='' as $$
declare op bigint;n integer;rid bigint;need_access boolean;destinations integer;actual jsonb;sid bigint;
begin
 perform split_stage.staff();
 if p_guardian is distinct from true or length(btrim(coalesce(p_reason,''))) not between 1 and 500 or jsonb_typeof(p_placements) is distinct from 'array' or jsonb_typeof(p_snapshot) is distinct from 'object' then raise exception using errcode='22023',message='Reviewed placements and guardianship required';end if;
 op:=public.scansafe_operations_current();
 if op is distinct from p_expected_operation then raise exception using errcode='40001',message='Operation changed';end if;
 perform 1 from public.evacuee_groups where group_id=p_group for update;
 perform public.scansafe_operations_group(p_group);
 select group_size into n from public.evacuee_groups where group_id=p_group;
 if n is null or n not between 2 and 50 or (select count(*) from split_stage.verified_members where group_id=p_group)<>n or (scansafe_private.group_suitability(p_group)->>'roster_state') is distinct from 'verified' then raise exception using errcode='22023',message='Verified roster required';end if;
 if exists(select 1 from scansafe_private.active_reservation_ledger where group_id=p_group) or exists(select 1 from split_stage.reservations where group_id=p_group and status<>'released') then raise exception using errcode='23505',message='Already reserved';end if;
 if jsonb_array_length(p_placements)<>n or exists(select 1 from jsonb_array_elements(p_placements) p where jsonb_typeof(p) is distinct from 'object' or coalesce(p->>'person_id','') !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' or coalesce(p->>'space_id','') !~ '^[1-9][0-9]{0,17}$') then raise exception using errcode='22023',message='Invalid placements';end if;
 if (select count(distinct (p->>'person_id')::uuid) from jsonb_array_elements(p_placements) p)<>n or exists(select 1 from jsonb_array_elements(p_placements) p where not exists(select 1 from split_stage.verified_members m where m.group_id=p_group and m.person_id=(p->>'person_id')::uuid)) then raise exception using errcode='22023',message='Every verified member exactly once';end if;
 perform 1 from public.accommodation_spaces s where s.space_id in (select (p->>'space_id')::bigint from jsonb_array_elements(p_placements) p) order by s.space_id for update;
 select count(distinct (p->>'space_id')::bigint) into destinations from jsonb_array_elements(p_placements) p;
 select jsonb_object_agg(s.space_id::text,jsonb_build_array(s.capacity,s.current_occupancy)) into actual from public.accommodation_spaces s where s.space_id in (select (p->>'space_id')::bigint from jsonb_array_elements(p_placements) p);
 if actual is distinct from p_snapshot then raise exception using errcode='40001',message='Space snapshot changed';end if;
 if destinations<2 or (select count(*) from public.accommodation_spaces s where s.space_id in (select (p->>'space_id')::bigint from jsonb_array_elements(p_placements) p))<>destinations or (select count(distinct s.shelter_id) from public.accommodation_spaces s where s.space_id in (select (p->>'space_id')::bigint from jsonb_array_elements(p_placements) p))<>1 then raise exception using errcode='22023',message='Two or more valid spaces in same shelter required';end if;
 if (public.gbeaa_recommend_space(p_group)->>'recommended') is distinct from 'false' then raise exception using errcode='22023',message='Whole-household recommendation takes precedence';end if;
 need_access:=(scansafe_private.group_suitability(p_group)->>'requires_accessibility')::boolean;
 if exists(select 1 from jsonb_array_elements(p_placements) p join public.accommodation_spaces s on s.space_id=(p->>'space_id')::bigint join public.shelters sh using(shelter_id) where s.status='inactive' or sh.status<>'active' or not ((s.is_primary and s.space_type in ('hallway','corridor','other')) or (not s.is_primary and s.space_type='overflow_room')) or (need_access and not s.accessible)) then raise exception using errcode='22023',message='Ineligible destination';end if;
 if exists(select 1 from jsonb_array_elements(p_placements) p join public.accommodation_spaces s on s.space_id=(p->>'space_id')::bigint group by s.space_id,s.capacity,s.current_occupancy having count(*)>s.capacity-s.current_occupancy) then raise exception using errcode='22023',message='Insufficient capacity';end if;
 if exists(select 1 from jsonb_array_elements(p_placements) p join split_stage.verified_members m on m.person_id=(p->>'person_id')::uuid group by (p->>'space_id')::bigint having not bool_or(m.known_adult)) then raise exception using errcode='22023',message='Known adult in every space required';end if;
 for sid in select distinct (p->>'space_id')::bigint from jsonb_array_elements(p_placements) p order by 1 loop perform scansafe_private.assert_space_reservations(sid);end loop;
 insert into split_stage.reservations(group_id,operation_id,group_size,actor,reason) values(p_group,op,n,auth.uid(),btrim(p_reason)) returning reservation_id into rid;
 insert into split_stage.placements select rid,p_group,(p->>'person_id')::uuid,(p->>'space_id')::bigint from jsonb_array_elements(p_placements) p;
 update public.accommodation_spaces s set current_occupancy=s.current_occupancy+x.n from (select space_id,count(*) n from split_stage.placements where reservation_id=rid group by space_id) x where s.space_id=x.space_id;
 insert into public.scansafe_operation_stays(operation_id,group_id,group_size,full_name,members,status) values(op,p_group,n,(select full_name from public.evacuees where group_id=p_group order by evacuee_id limit 1),public.scansafe_operations_members(p_group),'assigned') on conflict(operation_id,group_id) do update set status='assigned' where scansafe_operation_stays.status='admitted' and scansafe_operation_stays.group_size=excluded.group_size;
 update public.evacuees set current_status='accommodated' where group_id=p_group and current_status='registered';
 perform split_stage.audit(rid,'split_reserved',jsonb_build_object('slots',n),true);
 return rid;
end$$;
create function split_stage.lock_review(p_id bigint,p_revision integer) returns split_stage.reservations language plpgsql set search_path='' as $$
declare op bigint; gid bigint; r split_stage.reservations%rowtype;
begin
 perform split_stage.staff();op:=public.scansafe_operations_current();
 select group_id into gid from split_stage.reservations where reservation_id=p_id;
 perform 1 from public.evacuee_groups where group_id=gid for update;
 select * into r from split_stage.reservations where reservation_id=p_id for update;
 if not found or r.status='released' or r.operation_id is distinct from op or r.revision is distinct from p_revision or (scansafe_private.group_suitability(r.group_id)->>'roster_state') is distinct from 'verified' or exists(select 1 from split_stage.placements p where p.reservation_id=p_id and not exists(select 1 from split_stage.verified_members m where m.group_id=r.group_id and m.person_id=p.person_id)) then raise exception using errcode='40001',message='Reservation review changed';end if;
 return r;
end$$;
create function split_stage.attendance(p_id bigint,p_revision integer,p_people uuid[],p_action text,p_reason text default '') returns integer language plpgsql set search_path='' as $$
declare r split_stage.reservations%rowtype; st public.scansafe_operation_stays%rowtype; n integer;
begin
 r:=split_stage.lock_review(p_id,p_revision);
 select * into st from public.scansafe_operation_stays where group_id=r.group_id and operation_id=r.operation_id and status='assigned' and released_at is null for update;
 if st.stay_id is null or st.group_size<>r.group_size then raise exception using errcode='40001',message='Stay changed';end if;
 if p_action is null or p_action not in ('arrival','departure','reentry') or coalesce(cardinality(p_people),0) not between 1 and 50 or array_position(p_people,null) is not null or (select count(distinct x) from unnest(p_people) x)<>cardinality(p_people) or exists(select 1 from unnest(p_people) x where not exists(select 1 from split_stage.placements p where p.reservation_id=p_id and p.person_id=x)) then raise exception using errcode='22023',message='Invalid member selection';end if;
 if p_action='departure' then
  if length(btrim(coalesce(p_reason,''))) not between 1 and 500 or exists(select 1 from unnest(p_people) x where not exists(select 1 from split_stage.visits v where v.reservation_id=p_id and v.person_id=x and departed_at is null)) then raise exception using errcode='22023',message='Present members and reason required';end if;
  insert into scansafe_private.member_departures(stay_id,person_id,recorded_by,reason) select st.stay_id,x,auth.uid(),btrim(p_reason) from unnest(p_people) x;
 elsif p_action='arrival' then
  if exists(select 1 from scansafe_private.member_arrivals where stay_id=st.stay_id and person_id=any(p_people)) then raise exception using errcode='22023',message='Arrival already recorded';end if;
  insert into scansafe_private.member_arrivals(stay_id,person_id,assignment_id,split_reservation_id,recorded_by) select st.stay_id,x,null,p_id,auth.uid() from unnest(p_people) x;
 else
  if exists(select 1 from unnest(p_people) x where not exists(select 1 from scansafe_private.member_departures d where d.stay_id=st.stay_id and d.person_id=x)) then raise exception using errcode='22023',message='Prior departure required';end if;
  delete from scansafe_private.member_departures where stay_id=st.stay_id and person_id=any(p_people);
  update scansafe_private.member_arrivals set arrived_at=now(),recorded_by=auth.uid() where stay_id=st.stay_id and person_id=any(p_people) and split_reservation_id=p_id;
 end if;
 if (select count(*) from scansafe_private.member_visits where stay_id=st.stay_id and admission_started_at=st.admitted_at and departed_at is null)=st.group_size then update public.scansafe_operation_stays set checked_in_at=coalesce(checked_in_at,now()) where stay_id=st.stay_id;end if;
 update split_stage.reservations set revision=revision+1 where reservation_id=p_id returning revision into n;
 perform split_stage.audit(p_id,'member_'||p_action,jsonb_build_object('count',cardinality(p_people)),false);
 return n;
end$$;

-- Staff projection and owner portal projection share current physical placement.
create view split_stage.member_current with(security_invoker=true) as
select r.reservation_id,r.group_id,r.operation_id,r.status,r.revision,p.person_id,
 case when r.status='reunified' then a.space_id else p.space_id end space_id,
 exists(select 1 from split_stage.visits v where v.reservation_id=r.reservation_id and v.person_id=p.person_id and v.departed_at is null) present
from split_stage.reservations r join split_stage.placements p using(reservation_id)
left join public.accommodation_assignments a on a.assignment_id=r.whole_assignment_id
where r.status<>'released';
create function split_stage.packet(p_id bigint,p_owner boolean default false) returns jsonb language plpgsql stable set search_path='' as $$
declare r split_stage.reservations%rowtype; rows jsonb;
begin
 select * into r from split_stage.reservations where reservation_id=p_id;
 if p_owner then
  if auth.uid() is null or not exists(select 1 from public.evacuees where group_id=r.group_id and auth_user_id=auth.uid() and approval_status='approved') then raise exception using errcode='42501',message='Household ownership required';end if;
 else perform split_stage.staff();end if;
 if r.reservation_id is null then raise exception 'Reservation missing';end if;
 select coalesce(jsonb_agg(jsonb_build_object('person_id',m.person_id,'space_id',m.space_id,'space_name',coalesce(s.space_name,s.space_code),'present',m.present) order by m.person_id),'[]'::jsonb) into rows from split_stage.member_current m join public.accommodation_spaces s using(space_id) where m.reservation_id=p_id;
 return jsonb_build_object('viewer_id',auth.uid(),'reservation_id',p_id,'group_id',r.group_id,'operation_id',r.operation_id,'revision',r.revision,'status',r.status,'reserved_slots',case when r.status='released' then 0 else r.group_size end,'members',rows);
end$$;
create function split_stage.report() returns jsonb language plpgsql stable set search_path='' as $$
begin
 perform split_stage.staff();
 return coalesce((select jsonb_agg(to_jsonb(x) order by x.space_id) from (
 select s.space_id,coalesce((select sum(reserved_slots) from scansafe_private.active_reservation_ledger l where l.space_id=s.space_id),0) reserved_slots,
 (select count(*) from split_stage.member_current m where m.space_id=s.space_id and m.present) managed_confirmed_present
 from public.accommodation_spaces s) x),'[]'::jsonb);
end$$;
-- Reunion preserves canonical visit history and original verified person identities.
create function split_stage.reunify(p_id bigint,p_revision integer,p_destination bigint,p_capacity integer,p_reserved integer,p_reason text,p_confirmed boolean) returns bigint language plpgsql set search_path='' as $$
declare r split_stage.reservations%rowtype;t public.accommodation_spaces%rowtype; own integer;aid bigint;sid bigint;
begin
 r:=split_stage.lock_review(p_id,p_revision);
 if r.status<>'split' or p_confirmed is distinct from true or length(btrim(coalesce(p_reason,''))) not between 1 and 500 then raise exception using errcode='22023',message='Reviewed reunion required';end if;
 perform 1 from public.accommodation_spaces s where s.space_id=p_destination or s.space_id in (select space_id from split_stage.placements where reservation_id=p_id) order by s.space_id for update;
 select * into t from public.accommodation_spaces where space_id=p_destination;
 if not found or t.capacity is distinct from p_capacity or t.current_occupancy is distinct from p_reserved then raise exception using errcode='40001',message='Destination changed';end if;
 select count(*) into own from split_stage.placements where reservation_id=p_id and space_id=p_destination;
 if t.status='inactive' or t.capacity-t.current_occupancy+own<r.group_size or not exists(select 1 from public.shelters where shelter_id=t.shelter_id and status='active') or not ((t.is_primary and t.space_type in ('hallway','corridor','other')) or (not t.is_primary and t.space_type='overflow_room')) or exists(select 1 from split_stage.placements p join public.accommodation_spaces s using(space_id) where p.reservation_id=p_id and s.shelter_id<>t.shelter_id) or ((scansafe_private.group_suitability(r.group_id)->>'requires_accessibility')::boolean and not t.accessible) then raise exception using errcode='22023',message='Ineligible reunion destination';end if;
 for sid in select s.space_id from public.accommodation_spaces s where s.space_id=p_destination or s.space_id in (select space_id from split_stage.placements where reservation_id=p_id) order by s.space_id loop perform scansafe_private.assert_space_reservations(sid);end loop;
 -- Temporarily close the header inside this transaction to permit original whole assignment insertion.
 update split_stage.reservations set status='released',closed_at=now() where reservation_id=p_id;
 update public.accommodation_spaces s set current_occupancy=s.current_occupancy-x.n from (select space_id,count(*) n from split_stage.placements where reservation_id=p_id group by space_id) x where s.space_id=x.space_id;
 update public.accommodation_spaces set current_occupancy=current_occupancy+r.group_size where space_id=p_destination;
 insert into public.accommodation_assignments(group_id,space_id,assigned_by,assignment_status,override_flag,operation_id) values(r.group_id,p_destination,auth.uid(),'active',true,r.operation_id) returning assignment_id into aid;
 update split_stage.reservations set status='reunified',whole_assignment_id=aid,closed_at=null,revision=revision+1 where reservation_id=p_id;
 perform split_stage.audit(p_id,'reunified',jsonb_build_object('assignment_id',aid,'space_id',p_destination,'reason',btrim(p_reason)),true);
 return aid;
end$$;
create function split_stage.release(p_id bigint,p_revision integer,p_reason text) returns integer language plpgsql set search_path='' as $$
declare r split_stage.reservations%rowtype;n integer;sid bigint; a public.accommodation_assignments%rowtype;
begin
 r:=split_stage.lock_review(p_id,p_revision);
 if length(btrim(coalesce(p_reason,''))) not between 1 and 500 or exists(select 1 from split_stage.visits where reservation_id=p_id and departed_at is null) then raise exception using errcode='22023',message='Record all present member departures and reason first';end if;
 if r.status='reunified' then
  select * into a from public.accommodation_assignments where assignment_id=r.whole_assignment_id and assignment_status='active' for update;
  if not found then raise exception 'Managed whole assignment missing';end if;
  perform 1 from public.accommodation_spaces where space_id=a.space_id for update;
  perform scansafe_private.assert_space_reservations(a.space_id);
 else
  perform 1 from public.accommodation_spaces s where s.space_id in (select space_id from split_stage.placements where reservation_id=p_id) order by s.space_id for update;
  for sid in select distinct space_id from split_stage.placements where reservation_id=p_id order by 1 loop perform scansafe_private.assert_space_reservations(sid);end loop;
 end if;
 update split_stage.reservations set status='released',closed_at=now(),revision=revision+1 where reservation_id=p_id returning revision into n;
 if r.status='reunified' then
  -- Preserve existing historical assignment row and free its current capacity.
  update public.accommodation_assignments set assignment_status='completed',completed_at=now() where assignment_id=a.assignment_id;
  update public.accommodation_spaces set current_occupancy=current_occupancy-a.occupant_count where space_id=a.space_id;
 else
  update public.accommodation_spaces s set current_occupancy=s.current_occupancy-x.n from (select space_id,count(*) n from split_stage.placements where reservation_id=p_id group by space_id) x where s.space_id=x.space_id;
 end if;
 update public.scansafe_operation_stays set status='released',released_at=now() where operation_id=r.operation_id and group_id=r.group_id;
 update public.evacuees set current_status='released' where group_id=r.group_id;
 perform split_stage.audit(p_id,'released',jsonb_build_object('reason',btrim(p_reason)),true);
 return n;
end$$;
revoke all on all functions in schema split_stage from public,anon,authenticated;
revoke all on all tables in schema split_stage from public,anon,authenticated;

-- Staging-only representative barcode facade. Mirrors the deployed barcode/alias lookup shape.
-- These adapters are intentionally not granted to production clients.
create function split_stage.lookup_barcode(p_barcode text) returns jsonb language plpgsql stable set search_path='' as $$
declare ids bigint[]; b public.barcodes%rowtype; e public.evacuees%rowtype; rid bigint;
begin
 perform split_stage.staff();
 if length(btrim(coalesce(p_barcode,''))) not between 1 and 200 then raise exception using errcode='22023',message='Invalid barcode';end if;
 select array_agg(distinct x.barcode_id) into ids from (select barcode_id from public.barcodes where barcode_value=btrim(p_barcode) union select barcode_id from public.scansafe_barcode_aliases where barcode_value=btrim(p_barcode)) x;
 if coalesce(cardinality(ids),0)<>1 then raise exception using errcode='22023',message='Barcode not found or ambiguous';end if;
 select * into b from public.barcodes where barcode_id=ids[1];
 select * into e from public.evacuees where evacuee_id=b.evacuee_id;
 if b.status is distinct from 'active' or e.approval_status is distinct from 'approved' or e.group_id is null then raise exception using errcode='22023',message='Approved representative and active barcode required';end if;
 select r.reservation_id into rid from split_stage.reservations r join public.scansafe_operations o using(operation_id) where r.group_id=e.group_id and r.status<>'released' and o.status='active';
 if rid is null then raise exception using errcode='22023',message='No managed reservation in current operation';end if;
 return split_stage.packet(rid,false)||jsonb_build_object('evacuee_id',e.evacuee_id,'barcode_id',b.barcode_id);
end$$;
create function split_stage.record_barcode(p_barcode text,p_reservation bigint,p_revision integer,p_people uuid[],p_action text,p_reason text) returns jsonb language plpgsql set search_path='' as $$
declare d jsonb; n integer; r split_stage.reservations%rowtype;
begin
 -- Resolve, take common operation/group lock, then lock representative and barcode and resolve again.
 d:=split_stage.lookup_barcode(p_barcode);
 if (d->>'reservation_id')::bigint is distinct from p_reservation or (d->>'revision')::integer is distinct from p_revision then raise exception using errcode='40001',message='Barcode review changed';end if;
 r:=split_stage.lock_review(p_reservation,p_revision);
 perform 1 from public.evacuees where evacuee_id=(d->>'evacuee_id')::bigint for update;
 perform 1 from public.barcodes where barcode_id=(d->>'barcode_id')::bigint for update;
 d:=split_stage.lookup_barcode(p_barcode);
 if (d->>'reservation_id')::bigint is distinct from p_reservation or (d->>'revision')::integer is distinct from p_revision or (d->>'group_id')::bigint is distinct from r.group_id then raise exception using errcode='40001',message='Barcode review changed';end if;
 n:=split_stage.attendance(p_reservation,p_revision,p_people,p_action,p_reason);
 return split_stage.lookup_barcode(p_barcode)||jsonb_build_object('confirmed',true,'recorded_count',cardinality(p_people),'action',p_action);
end$$;
revoke all on function split_stage.lookup_barcode(text),split_stage.record_barcode(text,bigint,integer,uuid[],text,text) from public,anon,authenticated;

-- Staff review token includes actual roster and eligibility; existing proposal validator reused.
create function split_stage.reserve_reviewed(p_group bigint,p_token text,p_placements jsonb,p_reason text,p_guardian boolean) returns bigint language plpgsql set search_path='' as $$
declare d jsonb; snap jsonb; op bigint;
begin
 perform split_stage.staff();
 d:=scansafe_private.save_split_proposal(p_group,p_token,p_placements,p_reason,p_guardian);
 op:=(d->>'operation_id')::bigint;
 select jsonb_object_agg(s.space_id::text,jsonb_build_array(s.capacity,s.current_occupancy)) into snap from public.accommodation_spaces s where s.space_id in(select (p->>'space_id')::bigint from jsonb_array_elements(p_placements) p);
 return split_stage.reserve(p_group,op,p_placements,snap,p_reason,p_guardian);
end$$;
revoke all on function split_stage.attendance(bigint,integer,uuid[],text,text),split_stage.reserve_reviewed(bigint,text,jsonb,text,boolean) from public,anon,authenticated;
revoke all on split_stage.visits from public,anon,authenticated;
