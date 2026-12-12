-- INTEGRATION CANDIDATE for the existing isolated split lifecycle schema.
-- NOT a production migration. Requires all native split lifecycle/read/report
-- compatibility candidates and 14H advisory/reservation candidates first.
-- Preserve the production whole-only guards until the prerequisites are verified.
begin;
DO $gate$ BEGIN
 IF to_regclass('split_stage.reservations') IS NULL OR to_regclass('split_stage.placements') IS NULL
 OR to_regprocedure('split_stage.guard_whole()') IS NULL
 OR to_regprocedure('scansafe_private.ilp_review_whole_space(bigint)') IS NULL
 OR to_regprocedure('scansafe_private.ilp_reservation_snapshot(bigint,bigint,bigint)') IS NULL THEN
  RAISE EXCEPTION 'Native split lifecycle and ILP review prerequisites missing';
 END IF;
 IF position('split_stage.reservations' in pg_get_viewdef('scansafe_private.active_reservation_ledger'::regclass,true))=0
 OR position('active_reservation_ledger' in pg_get_functiondef('scansafe_private.assert_space_reservations(bigint)'::regprocedure))=0
 OR NOT EXISTS(select 1 from pg_trigger where tgrelid='public.accommodation_assignments'::regclass and tgfoid='split_stage.guard_whole()'::regprocedure and tgenabled in ('O','A')) THEN
  RAISE EXCEPTION 'Combined ledger, balance assertion, and whole/split duplicate guard required';
 END IF;
END $gate$;
create function scansafe_private.ilp_assert_mixed_ledger()
returns void language plpgsql stable security invoker set search_path='' as $f$
declare l jsonb; op bigint;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 l:=scansafe_private.reservation_snapshot();op:=(l->>'operation_id')::bigint;
 if l->>'consistent' is distinct from 'true' or (l->>'active_operation_count')::integer is distinct from 1 or op is null then raise exception using errcode='23514',message='Combined ledger reconciliation required';end if;
 -- Validate split header coverage rather than trusting occupancy sums alone.
 if exists(select 1 from split_stage.reservations r left join public.evacuee_groups g on g.group_id=r.group_id
  where r.status='split' and (r.operation_id is distinct from op or g.group_size is distinct from r.group_size
   or (select count(*) from split_stage.placements p where p.reservation_id=r.reservation_id)<>r.group_size
   or (select count(distinct p.space_id) from split_stage.placements p where p.reservation_id=r.reservation_id)<2
   or (select coalesce(sum(x.reserved_slots),0) from scansafe_private.active_reservation_ledger x where x.reservation_mode='split' and x.reservation_id=r.reservation_id and x.group_id=r.group_id and x.operation_id=op)<>r.group_size
   or exists(select 1 from public.accommodation_assignments a where a.group_id=r.group_id and a.assignment_status='active'))) then
  raise exception using errcode='23514',message='Split household reservation reconciliation required';
 end if;
end$f$;
revoke all on function scansafe_private.ilp_assert_mixed_ledger() from public,anon,authenticated,service_role;

create or replace function scansafe_private.ilp_arrival_snapshot(p_barcode text,p_review text,p_people uuid[])
returns jsonb language plpgsql security invoker set search_path='' as $f$
declare d jsonb; ledger jsonb; suitability jsonb; gid bigint; op bigint; n integer; q boolean; spaces jsonb; hs jsonb; rev text;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 if coalesce(cardinality(p_people),0) not between 1 and 50 or array_position(p_people,null) is not null or (select count(distinct x) from unnest(p_people) x)<>cardinality(p_people) then raise exception using errcode='22023',message='Select unique present members';end if;
 d:=scansafe_private.household_attendance_packet(p_barcode);
 if d->>'mode' is distinct from 'members' or d->>'review_token' is distinct from p_review then raise exception using errcode='40001',message='Review changed';end if;
 if (d->>'reserved_capacity')::integer<>0 then raise exception using errcode='22023',message='Existing reservation uses attendance workflow';end if;
 if exists(select 1 from unnest(p_people) id where not exists(select 1 from jsonb_array_elements(d->'members') m where m->>'person_id'=id::text and m->>'arrived_at' is null)) then raise exception using errcode='22023',message='Only eligible arrivals';end if;
 gid:=(d->>'group_id')::bigint; op:=(d->>'operation_id')::bigint; n:=(d->>'group_size')::integer;
 suitability:=scansafe_private.group_suitability(gid);
 if suitability->>'roster_state' is distinct from 'verified' or jsonb_typeof(suitability->'requires_accessibility') is distinct from 'boolean' then raise exception using errcode='22023',message='Verified suitability required';end if;
 q:=(suitability->>'requires_accessibility')::boolean;
 perform scansafe_private.ilp_assert_mixed_ledger();
 ledger:=scansafe_private.reservation_snapshot();
 if ledger->>'consistent' is distinct from 'true' or (ledger->>'operation_id')::bigint is distinct from op then raise exception using errcode='23514',message='Reconcile combined reservation ledger';end if;
 if exists(select 1 from scansafe_private.active_reservation_ledger where group_id=gid) then raise exception using errcode='22023',message='Existing reservation';end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',s.space_id::text,'capacity',s.capacity,'reserved',(r->>'reserved_slots')::integer,'accessible',coalesce(s.accessible,false),'overflow',not s.is_primary,'active',coalesce(s.status<>'inactive' and sh.status='active' and ((s.is_primary and s.space_type in ('hallway','corridor','other')) or (not s.is_primary and s.space_type='overflow_room')),false)) order by s.space_id),'[]'::jsonb)
 into spaces from jsonb_array_elements(ledger->'spaces') r join public.accommodation_spaces s on s.space_id=(r->>'space_id')::bigint join public.shelters sh on sh.shelter_id=s.shelter_id;
 hs:=jsonb_build_array(jsonb_build_object('id',gid::text,'size',n,'arrivals',cardinality(p_people),'accessible',q,'eligible',true,'reserved',0));
 rev:=md5(jsonb_build_object('actor',auth.uid(),'operation',op,'review',p_review,'people',(select jsonb_agg(x order by x) from unnest(p_people) x),'households',hs,'spaces',spaces)::text);
 return jsonb_build_object('revision',rev,'households',hs,'spaces',spaces);
end$f$;

create or replace function scansafe_private.ilp_reservation_snapshot(p_group bigint,p_expected_operation bigint,p_expected_space bigint)
returns jsonb language plpgsql security invoker set search_path='' as $f$
declare r jsonb; l jsonb; h jsonb; spaces jsonb; revision text; n integer; op bigint;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 if p_group is null or p_expected_operation is null or p_expected_space is null then raise exception using errcode='22023',message='Reviewed household and recommendation required';end if;
 r:=scansafe_private.ilp_review_whole_space(p_group);
 if r->>'recommended' is distinct from 'true' or (r->>'operation_id')::bigint is distinct from p_expected_operation or (r->>'space_id')::bigint is distinct from p_expected_space then raise exception using errcode='40001',message='Reservation recommendation changed';end if;
 perform scansafe_private.ilp_assert_mixed_ledger();
 l:=scansafe_private.reservation_snapshot();
 op:=(l->>'operation_id')::bigint;
 n:=(r->>'group_size')::integer;
 if exists(select 1 from scansafe_private.active_reservation_ledger where group_id=p_group) then raise exception using errcode='23505',message='Existing whole or split reservation';end if;
 if l->>'consistent' is distinct from 'true' or op is distinct from p_expected_operation then raise exception using errcode='23514',message='Reconciled combined ledger required';end if;
 if exists(select 1 from public.scansafe_operation_stays st where st.operation_id=op and st.group_id=p_group and (st.status<>'admitted' or st.checked_in_at is not null))
 or exists(select 1 from scansafe_private.member_visits v join public.scansafe_operation_stays st on st.stay_id=v.stay_id where st.operation_id=op and st.group_id=p_group and v.departed_at is null) then raise exception using errcode='22023',message='Household stay requires review';end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',s.space_id::text,'capacity',s.capacity,'reserved',(v->>'reserved_slots')::integer,'accessible',coalesce(s.accessible,false),'overflow',not s.is_primary,'active',coalesce(s.status<>'inactive' and sh.status='active' and ((s.is_primary and s.space_type in ('hallway','corridor','other')) or (not s.is_primary and s.space_type='overflow_room')),false)) order by s.space_id),'[]'::jsonb)
 into spaces from jsonb_array_elements(l->'spaces') v join public.accommodation_spaces s on s.space_id=(v->>'space_id')::bigint join public.shelters sh on sh.shelter_id=s.shelter_id;
 h:=jsonb_build_array(jsonb_build_object('id',p_group::text,'size',n,'arrivals',0,'accessible',(r->>'requires_accessibility')::boolean,'eligible',true,'reserved',0));
 revision:=md5(jsonb_build_object('purpose','reservation_only','actor',auth.uid(),'operation',op,'expected_space',p_expected_space,'households',h,'spaces',spaces)::text);
 return jsonb_build_object('revision',revision,'households',h,'spaces',spaces);
end$f$;

create or replace function split_stage.reserve(p_group bigint,p_expected_operation bigint,p_placements jsonb,p_snapshot jsonb,p_reason text,p_guardian boolean) returns bigint language plpgsql set search_path='' as $$
declare op bigint;n integer;rid bigint;need_access boolean;destinations integer;actual jsonb;sid bigint;
begin
 perform split_stage.staff();
 if p_guardian is distinct from true or length(btrim(coalesce(p_reason,''))) not between 1 and 500 or jsonb_typeof(p_placements) is distinct from 'array' or jsonb_typeof(p_snapshot) is distinct from 'object' then raise exception using errcode='22023',message='Reviewed placements and guardianship required';end if;
 perform pg_advisory_xact_lock(1363433499::bigint);
 perform scansafe_private.ilp_assert_mixed_ledger();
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
 if (scansafe_private.ilp_review_whole_space(p_group)->>'recommended') is distinct from 'false' then raise exception using errcode='22023',message='Whole-household recommendation takes precedence';end if;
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

create or replace function split_stage.reserve_reviewed(p_group bigint,p_token text,p_placements jsonb,p_reason text,p_guardian boolean) returns bigint language plpgsql set search_path='' as $$
declare d jsonb; snap jsonb; op bigint;
begin
 perform split_stage.staff();
 perform pg_advisory_xact_lock(1363433499::bigint);
 perform scansafe_private.ilp_assert_mixed_ledger();
 d:=scansafe_private.save_split_proposal(p_group,p_token,p_placements,p_reason,p_guardian);
 op:=(d->>'operation_id')::bigint;
 select jsonb_object_agg(s.space_id::text,jsonb_build_array(s.capacity,s.current_occupancy)) into snap from public.accommodation_spaces s where s.space_id in(select (p->>'space_id')::bigint from jsonb_array_elements(p_placements) p);
 return split_stage.reserve(p_group,op,p_placements,snap,p_reason,p_guardian);
end$$;

create or replace function split_stage.lock_review(p_id bigint,p_revision integer) returns split_stage.reservations language plpgsql set search_path='' as $$
declare op bigint; gid bigint; r split_stage.reservations%rowtype;
begin
 perform split_stage.staff();
 perform pg_advisory_xact_lock(1363433499::bigint);
 perform scansafe_private.ilp_assert_mixed_ledger();
 op:=public.scansafe_operations_current();
 select group_id into gid from split_stage.reservations where reservation_id=p_id;
 perform 1 from public.evacuee_groups where group_id=gid for update;
 select * into r from split_stage.reservations where reservation_id=p_id for update;
 if not found or r.status='released' or r.operation_id is distinct from op or r.revision is distinct from p_revision or (scansafe_private.group_suitability(r.group_id)->>'roster_state') is distinct from 'verified' or exists(select 1 from split_stage.placements p where p.reservation_id=p_id and not exists(select 1 from split_stage.verified_members m where m.group_id=r.group_id and m.person_id=p.person_id)) then raise exception using errcode='40001',message='Reservation review changed';end if;
 return r;
end$$;

-- The existing native lifecycle facade retains its existing grants; no new API
-- permissions or split activation flags are introduced by this overlay.
revoke all on function scansafe_private.ilp_arrival_snapshot(text,text,uuid[]) from public,anon,authenticated,service_role;
revoke all on function scansafe_private.ilp_reservation_snapshot(bigint,bigint,bigint) from public,anon,authenticated,service_role;
commit;