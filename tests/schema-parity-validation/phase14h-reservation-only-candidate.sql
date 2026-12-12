-- Reservation-only CP-SAT integration candidate. Never auto-apply.
-- Requires reviewed phase14h-ilp-review-candidate.sql. No service grants here.
begin;
create function scansafe_private.ilp_reservation_snapshot(p_group bigint,p_expected_operation bigint,p_expected_space bigint)
returns jsonb language plpgsql security invoker set search_path='' as $f$
declare r jsonb; l jsonb; h jsonb; spaces jsonb; revision text; n integer; op bigint;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 if p_group is null or p_expected_operation is null or p_expected_space is null then raise exception using errcode='22023',message='Reviewed household and recommendation required';end if;
 r:=scansafe_private.ilp_review_whole_space(p_group);
 if r->>'recommended' is distinct from 'true' or (r->>'operation_id')::bigint is distinct from p_expected_operation or (r->>'space_id')::bigint is distinct from p_expected_space then raise exception using errcode='40001',message='Reservation recommendation changed';end if;
 l:=scansafe_private.reservation_snapshot();
 op:=(l->>'operation_id')::bigint;
 n:=(r->>'group_size')::integer;
 if l->>'consistent' is distinct from 'true' or op is distinct from p_expected_operation or (l->>'split_reserved')::bigint<>0 then raise exception using errcode='23514',message='Reconciled whole-mode ledger required';end if;
 if exists(select 1 from public.scansafe_operation_stays st where st.operation_id=op and st.group_id=p_group and (st.status<>'admitted' or st.checked_in_at is not null))
 or exists(select 1 from scansafe_private.member_visits v join public.scansafe_operation_stays st on st.stay_id=v.stay_id where st.operation_id=op and st.group_id=p_group and v.departed_at is null) then raise exception using errcode='22023',message='Household stay requires review';end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',s.space_id::text,'capacity',s.capacity,'reserved',(v->>'reserved_slots')::integer,'accessible',coalesce(s.accessible,false),'overflow',not s.is_primary,'active',coalesce(s.status<>'inactive' and sh.status='active' and ((s.is_primary and s.space_type in ('hallway','corridor','other')) or (not s.is_primary and s.space_type='overflow_room')),false)) order by s.space_id),'[]'::jsonb)
 into spaces from jsonb_array_elements(l->'spaces') v join public.accommodation_spaces s on s.space_id=(v->>'space_id')::bigint join public.shelters sh on sh.shelter_id=s.shelter_id;
 h:=jsonb_build_array(jsonb_build_object('id',p_group::text,'size',n,'arrivals',0,'accessible',(r->>'requires_accessibility')::boolean,'eligible',true,'reserved',0));
 revision:=md5(jsonb_build_object('purpose','reservation_only','actor',auth.uid(),'operation',op,'expected_space',p_expected_space,'households',h,'spaces',spaces)::text);
 return jsonb_build_object('revision',revision,'households',h,'spaces',spaces);
end$f$;

create function scansafe_private.ilp_commit_reservation(p_group bigint,p_expected_operation bigint,p_expected_space bigint,p_revision text,p_space bigint,p_version text)
returns jsonb language plpgsql security invoker set search_path='' as $f$
declare snap jsonb; h jsonb; n integer; expected bigint; q boolean; s public.accommodation_spaces%rowtype; chosen jsonb; aid bigint;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 if p_version is distinct from '14C.2' or p_revision is null then raise exception using errcode='22023',message='Unsupported solver result';end if;
 perform pg_advisory_xact_lock(1363433499::bigint);
 if public.scansafe_operations_group(p_group) is distinct from p_expected_operation then raise exception using errcode='40001',message='Operation changed';end if;
 perform 1 from public.evacuee_groups where group_id=p_group for update;
 perform 1 from public.evacuees where group_id=p_group for update;
 perform 1 from public.barcodes where evacuee_id in (select evacuee_id from public.evacuees where group_id=p_group) for update;
 snap:=scansafe_private.ilp_reservation_snapshot(p_group,p_expected_operation,p_expected_space);
 if snap->>'revision' is distinct from p_revision then raise exception using errcode='40001',message='Capacity or household changed';end if;
 h:=snap->'households'->0;n:=(h->>'size')::integer;q:=(h->>'accessible')::boolean;
 select (j->>'id')::bigint into expected from jsonb_array_elements(snap->'spaces') j
 where (j->>'active')::boolean and (j->>'capacity')::integer-(j->>'reserved')::integer>=n and (not q or (j->>'accessible')::boolean)
 order by (j->>'overflow')::boolean,(not q and (j->>'accessible')::boolean),(j->>'id') collate "C" limit 1;
 if expected is null or p_space is distinct from expected or p_space is distinct from p_expected_space then raise exception using errcode='40001',message='Reviewed ILP destination changed';end if;
 select * into s from public.accommodation_spaces where space_id=p_space for update;
 perform scansafe_private.assert_space_reservations(p_space);
 select j into chosen from jsonb_array_elements(snap->'spaces') j where j->>'id'=p_space::text;
 if s.capacity is distinct from (chosen->>'capacity')::integer or s.current_occupancy is distinct from (chosen->>'reserved')::integer then raise exception using errcode='40001',message='Capacity changed';end if;
 update public.accommodation_spaces set current_occupancy=current_occupancy+n where space_id=p_space and status<>'inactive' and capacity-current_occupancy>=n;
 if not found then raise exception using errcode='40001',message='Capacity changed';end if;
 insert into public.accommodation_assignments(group_id,space_id,operation_id,assigned_by,assignment_status,override_flag) values(p_group,p_space,p_expected_operation,auth.uid(),'active',false) returning assignment_id into aid;
 update public.evacuees set current_status='accommodated' where group_id=p_group and approval_status='approved' and current_status not in ('released','checked_in','checkedin');
 perform scansafe_private.assert_space_reservations(p_space);
 if exists(select 1 from public.scansafe_operation_stays where operation_id=p_expected_operation and group_id=p_group and checked_in_at is not null) then raise exception 'Reservation must not mark arrivals';end if;
 perform public.log_scansafe_audit('ilp_assignment','group',p_group::text,jsonb_build_object('algorithm','ILP','solver_version',p_version,'purpose','reservation_only','operation_id',p_expected_operation,'assignment_id',aid,'space_id',p_space,'group_size',n,'selected_arrivals',0));
 return jsonb_build_object('algorithm','ILP','assigned',true,'group_id',p_group,'operation_id',p_expected_operation,'space_id',p_space,'assignment_id',aid,'reserved_capacity',n,'recorded_count',0,'purpose','reservation_only');
end$f$;
revoke all on function scansafe_private.ilp_reservation_snapshot(bigint,bigint,bigint) from public,anon,authenticated,service_role,scansafe_ilp_service;
revoke all on function scansafe_private.ilp_commit_reservation(bigint,bigint,bigint,text,bigint,text) from public,anon,authenticated,service_role,scansafe_ilp_service;
commit;