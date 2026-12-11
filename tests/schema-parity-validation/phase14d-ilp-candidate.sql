-- ISOLATED SCHEMA-PARITY CANDIDATE ONLY. Not a production migration.
-- Private, owner-only invoker functions. Future trusted service authorization is pending.
begin;
create function scansafe_private.ilp_arrival_snapshot(p_barcode text,p_review text,p_people uuid[])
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
 ledger:=scansafe_private.reservation_snapshot();
 if ledger->>'consistent' is distinct from 'true' or (ledger->>'operation_id')::bigint is distinct from op or (ledger->>'split_reserved')::bigint<>0 then raise exception using errcode='23514',message='Reconcile reservation ledger; split scope not enabled';end if;
 if exists(select 1 from scansafe_private.active_reservation_ledger where group_id=gid) then raise exception using errcode='22023',message='Existing reservation';end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',s.space_id::text,'capacity',s.capacity,'reserved',(r->>'reserved_slots')::integer,'accessible',coalesce(s.accessible,false),'overflow',not s.is_primary,'active',coalesce(s.status<>'inactive' and sh.status='active' and ((s.is_primary and s.space_type in ('hallway','corridor','other')) or (not s.is_primary and s.space_type='overflow_room')),false)) order by s.space_id),'[]'::jsonb)
 into spaces from jsonb_array_elements(ledger->'spaces') r join public.accommodation_spaces s on s.space_id=(r->>'space_id')::bigint join public.shelters sh on sh.shelter_id=s.shelter_id;
 hs:=jsonb_build_array(jsonb_build_object('id',gid::text,'size',n,'arrivals',cardinality(p_people),'accessible',q,'eligible',true,'reserved',0));
 rev:=md5(jsonb_build_object('actor',auth.uid(),'operation',op,'review',p_review,'people',(select jsonb_agg(x order by x) from unnest(p_people) x),'households',hs,'spaces',spaces)::text);
 return jsonb_build_object('revision',rev,'households',hs,'spaces',spaces);
end$f$;

create function scansafe_private.ilp_commit_arrival(p_barcode text,p_review text,p_people uuid[],p_revision text,p_space bigint,p_version text)
returns jsonb language plpgsql security invoker set search_path='' as $f$
declare snap jsonb; d jsonb; h jsonb; chosen jsonb; gid bigint; op bigint; n integer; q boolean; s public.accommodation_spaces%rowtype; aid bigint; expected bigint;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 if p_version is distinct from '14C.2' or p_revision is null then raise exception using errcode='22023',message='Unsupported solver result';end if;
 -- Same global advisory namespace as operation/capacity writers, before row locks.
 perform pg_advisory_xact_lock(1363433499::bigint);
 d:=scansafe_private.household_attendance_packet(p_barcode);
 if d->>'mode' is distinct from 'members' or d->>'review_token' is distinct from p_review then raise exception using errcode='40001',message='Review changed';end if;
 gid:=(d->>'group_id')::bigint; op:=public.scansafe_operations_group(gid);
 perform 1 from public.evacuee_groups where group_id=gid for update;
 perform 1 from public.evacuees where evacuee_id=(d->>'evacuee_id')::bigint for update;
 perform 1 from public.barcodes where evacuee_id=(d->>'evacuee_id')::bigint for update;
 snap:=scansafe_private.ilp_arrival_snapshot(p_barcode,p_review,p_people);
 if snap->>'revision' is distinct from p_revision then raise exception using errcode='40001',message='ILP snapshot changed';end if;
 h:=snap->'households'->0; n:=(h->>'size')::integer; q:=(h->>'accessible')::boolean;
 -- Independent exact one-household optimality check. With one household the
 -- first three objectives agree for every feasible placement. Minimize overflow,
 -- ordinary use of accessible space, then the same lexical space ID as Python.
 select (j->>'id')::bigint into expected from jsonb_array_elements(snap->'spaces') j
 where (j->>'active')::boolean and (j->>'capacity')::integer-(j->>'reserved')::integer>=n
 and (not q or (j->>'accessible')::boolean)
 order by (j->>'overflow')::boolean, (not q and (j->>'accessible')::boolean), (j->>'id') collate "C" limit 1;
 if p_space is distinct from expected then raise exception using errcode='22023',message='Plan fails independent optimality check';end if;
 if p_space is null then return jsonb_build_object('algorithm','ILP','assigned',false,'confirmed',false,'reason','No eligible whole-household space');end if;
 select * into s from public.accommodation_spaces where space_id=p_space for update;
 perform scansafe_private.assert_space_reservations(p_space);
 select j into chosen from jsonb_array_elements(snap->'spaces') j where j->>'id'=p_space::text;
 if s.capacity is distinct from (chosen->>'capacity')::integer or s.current_occupancy is distinct from (chosen->>'reserved')::integer then raise exception using errcode='40001',message='Capacity changed';end if;
 update public.accommodation_spaces set current_occupancy=current_occupancy+n where space_id=p_space and status<>'inactive' and capacity-current_occupancy>=n;
 if not found then raise exception using errcode='40001',message='Capacity changed';end if;
 insert into public.accommodation_assignments(group_id,space_id,assigned_by,assignment_status,override_flag)
 values(gid,p_space,auth.uid(),'active',false) returning assignment_id into aid;
 update public.evacuees set current_status='accommodated' where group_id=gid and coalesce(lower(replace(current_status,'-','_')),'') not in ('released','checked_in','checkedin');
 perform scansafe_private.assert_space_reservations(p_space);
 perform public.log_scansafe_audit('ilp_assignment','group',gid::text,jsonb_build_object('algorithm','ILP','solver_version',p_version,'operation_id',op,'assignment_id',aid,'space_id',p_space,'group_size',n,'selected_arrivals',cardinality(p_people)));
 -- New reservation changes review token. Use original attendance function with
 -- fresh token; an existing assignment prevents the legacy allocation branch.
 d:=scansafe_private.household_attendance_packet(p_barcode);
 d:=scansafe_private.record_household_attendance(p_barcode,d->>'review_token',p_people,'arrival',null);
 if d->>'confirmed' is distinct from 'true' or (d->>'recorded_count')::integer is distinct from cardinality(p_people) or (d->>'reserved_capacity')::integer is distinct from n then raise exception 'ILP attendance result mismatch';end if;
 return d||jsonb_build_object('algorithm','ILP','assigned',true,'assignment_id',aid,'space_id',p_space,'solver_version',p_version);
end$f$;
revoke all on function scansafe_private.ilp_arrival_snapshot(text,text,uuid[]) from public,anon,authenticated,service_role;
revoke all on function scansafe_private.ilp_commit_arrival(text,text,uuid[],text,bigint,text) from public,anon,authenticated,service_role;
commit;