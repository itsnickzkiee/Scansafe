
-- Experimental split reservation ledger, isolated fixture only.
create schema split_fixture;
create table split_fixture.members(group_id bigint references public.evacuee_groups,person_id bigint primary key,known_adult boolean not null);
create table split_fixture.reservations(reservation_id bigint generated always as identity primary key,group_id bigint not null references public.evacuee_groups,operation_id bigint not null references public.scansafe_operations,reason text not null,actor uuid not null,status text not null default 'active' check(status in ('active','completed')));
create unique index split_one_active_group on split_fixture.reservations(group_id) where status='active';
create table split_fixture.placements(reservation_id bigint references split_fixture.reservations,person_id bigint references split_fixture.members,space_id bigint references public.accommodation_spaces,primary key(reservation_id,person_id));
-- Fixture only: model the future invariant that occupancy includes both reservation types.
create or replace function scansafe_private.assert_space_reservations(p_space bigint) returns void language plpgsql security definer set search_path='' as $$
declare s public.accommodation_spaces%rowtype; reserved bigint;
begin
 select * into s from public.accommodation_spaces where space_id=p_space for update;
 if not found then raise exception 'Fixture space missing';end if;
 select (select coalesce(sum(occupant_count),0) from public.accommodation_assignments where space_id=p_space and assignment_status='active')+(select count(*) from split_fixture.placements p join split_fixture.reservations r using(reservation_id) where p.space_id=p_space and r.status='active') into reserved;
 if s.current_occupancy<>reserved or reserved>s.capacity or (s.status='inactive' and reserved<>0) then raise exception using errcode='23514',message='Combined reservation ledger mismatch';end if;
end$$;
create function split_fixture.guard_whole() returns trigger language plpgsql set search_path='' as $$
begin
 if new.assignment_status='active' and exists(select 1 from split_fixture.reservations where group_id=new.group_id and status='active') then raise exception using errcode='23505',message='Active split reservation exists';end if;
 return new;
end$$;
create trigger aa_fixture_no_whole_with_split before insert on public.accommodation_assignments for each row execute function split_fixture.guard_whole();
-- This prototype only accepts a verified synthetic roster and reviewed person->space placements.
create function split_fixture.reserve(p_group bigint,p_placements jsonb,p_reason text,p_guardian_confirmed boolean,p_expected jsonb) returns bigint language plpgsql set search_path='' as $$
declare op bigint; n integer; rid bigint; dest_count integer; sid bigint; needs boolean; snapshot jsonb; row_count integer;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff required';end if;
 if p_guardian_confirmed is distinct from true or length(btrim(coalesce(p_reason,''))) not between 1 and 500 or jsonb_typeof(p_placements) is distinct from 'array' or jsonb_typeof(p_expected) is distinct from 'object' then raise exception using errcode='22023',message='Reviewed placements, reason and guardian confirmation required';end if;
 op:=public.scansafe_operations_current();
 perform 1 from public.evacuee_groups where group_id=p_group for update;
 perform public.scansafe_operations_group(p_group);
 select group_size,needs_access into n,needs from public.evacuee_groups where group_id=p_group;
 if n is null or n not between 2 and 50 or (select count(*) from split_fixture.members where group_id=p_group)<>n then raise exception using errcode='22023',message='Complete verified roster required';end if;
 if exists(select 1 from public.accommodation_assignments where group_id=p_group and assignment_status='active') or exists(select 1 from split_fixture.reservations where group_id=p_group and status='active') then raise exception using errcode='23505',message='Household already reserved';end if;
 if jsonb_array_length(p_placements)<>n or exists(select 1 from jsonb_array_elements(p_placements) p where jsonb_typeof(p) is distinct from 'object' or coalesce(p->>'person_id','') !~ '^[1-9][0-9]{0,17}$' or coalesce(p->>'space_id','') !~ '^[1-9][0-9]{0,17}$') then raise exception using errcode='22023',message='Invalid placements';end if;
 if (select count(distinct (p->>'person_id')::bigint) from jsonb_array_elements(p_placements) p)<>n or exists(select 1 from jsonb_array_elements(p_placements) p where not exists(select 1 from split_fixture.members m where m.group_id=p_group and m.person_id=(p->>'person_id')::bigint)) then raise exception using errcode='22023',message='Each verified member exactly once';end if;
 -- Serialize candidate changes using the same space row ordering as transfers.
 perform 1 from public.accommodation_spaces s where s.space_id in (select (p->>'space_id')::bigint from jsonb_array_elements(p_placements) p) order by s.space_id for update;
 select count(distinct (p->>'space_id')::bigint) into dest_count from jsonb_array_elements(p_placements) p;
 select jsonb_object_agg(s.space_id::text,jsonb_build_array(s.capacity,s.current_occupancy)) into snapshot from public.accommodation_spaces s where s.space_id in (select (p->>'space_id')::bigint from jsonb_array_elements(p_placements) p);
 if snapshot is distinct from p_expected then raise exception using errcode='40001',message='Destination snapshot changed';end if;
 if dest_count<2 or (select count(*) from public.accommodation_spaces s where s.space_id in (select (p->>'space_id')::bigint from jsonb_array_elements(p_placements) p))<>dest_count then raise exception using errcode='22023',message='At least two valid spaces required';end if;
 if (select count(distinct s.shelter_id) from public.accommodation_spaces s where s.space_id in (select (p->>'space_id')::bigint from jsonb_array_elements(p_placements) p))<>1 then raise exception using errcode='22023',message='Same shelter required';end if;
 if (public.gbeaa_recommend_space(p_group)->>'recommended') is distinct from 'false' then raise exception using errcode='22023',message='Whole-household recommendation takes precedence';end if;
 if exists(select 1 from jsonb_array_elements(p_placements) p join public.accommodation_spaces s on s.space_id=(p->>'space_id')::bigint join public.shelters sh using(shelter_id) where s.status='inactive' or sh.status<>'active' or not ((s.is_primary and s.space_type in ('hallway','corridor','other')) or (not s.is_primary and s.space_type='overflow_room')) or (needs and not s.accessible)) then raise exception using errcode='22023',message='Ineligible or inaccessible destination';end if;
 if exists(select 1 from jsonb_array_elements(p_placements) p join public.accommodation_spaces s on s.space_id=(p->>'space_id')::bigint group by s.space_id,s.capacity,s.current_occupancy having count(*)>s.capacity-s.current_occupancy) then raise exception using errcode='22023',message='Insufficient space capacity';end if;
 if exists(select 1 from jsonb_array_elements(p_placements) p join split_fixture.members m on m.person_id=(p->>'person_id')::bigint group by (p->>'space_id')::bigint having not bool_or(m.known_adult)) then raise exception using errcode='22023',message='Known adult in each space required';end if;
 for sid in select distinct (p->>'space_id')::bigint from jsonb_array_elements(p_placements) p order by 1 loop perform scansafe_private.assert_space_reservations(sid);end loop;
 insert into split_fixture.reservations(group_id,operation_id,reason,actor) values(p_group,op,btrim(p_reason),auth.uid()) returning reservation_id into rid;
 insert into split_fixture.placements select rid,(p->>'person_id')::bigint,(p->>'space_id')::bigint from jsonb_array_elements(p_placements) p;
 get diagnostics row_count = ROW_COUNT;
 if row_count<>n then raise exception 'Placement count mismatch';end if;
 update public.accommodation_spaces s set current_occupancy=s.current_occupancy+x.n from (select space_id,count(*) n from split_fixture.placements where reservation_id=rid group by space_id) x where s.space_id=x.space_id;
 for sid in select distinct space_id from split_fixture.placements where reservation_id=rid order by 1 loop perform scansafe_private.assert_space_reservations(sid);end loop;
 return rid;
end$$;
