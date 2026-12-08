
-- Phase 10D.6 isolated prototype. Do not deploy to production.
-- This converts a split ledger to one whole-household reservation in a single transaction.
create function split_fixture.reunify(p_group bigint,p_expected_reservation bigint,p_expected_operation bigint,p_destination bigint,p_capacity integer,p_reserved integer,p_reason text,p_confirmed boolean) returns jsonb
language plpgsql set search_path='' as $$
declare r split_fixture.reservations%rowtype; target public.accommodation_spaces%rowtype; op bigint; n integer; needs boolean; own_target integer; sid bigint; aid bigint; shelter bigint;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 if p_confirmed is distinct from true or length(btrim(coalesce(p_reason,''))) not between 1 and 500 or p_expected_reservation is null or p_expected_operation is null or p_destination is null or p_capacity is null or p_reserved is null then raise exception using errcode='22023',message='Reviewed destination and household agreement required';end if;
 op:=public.scansafe_operations_current();
 perform 1 from public.evacuee_groups where group_id=p_group for update;
 select * into r from split_fixture.reservations where group_id=p_group and status='active' for update;
 if not found or r.reservation_id is distinct from p_expected_reservation or r.operation_id is distinct from p_expected_operation or r.operation_id is distinct from op then raise exception using errcode='40001',message='Split reservation changed; review again';end if;
 perform public.scansafe_operations_group(p_group);
 select group_size,needs_access into n,needs from public.evacuee_groups where group_id=p_group;
 if n is null or n<2 or (select count(*) from split_fixture.placements where reservation_id=r.reservation_id)<>n or (select count(*) from split_fixture.members where group_id=p_group)<>n or exists(select 1 from split_fixture.placements p join split_fixture.members m using(person_id) where p.reservation_id=r.reservation_id and m.group_id<>p_group) or exists(select 1 from public.accommodation_assignments where group_id=p_group and assignment_status='active') then raise exception using errcode='23514',message='Household reservation requires reconciliation';end if;
 -- Lock source and destination in ascending order, preserving the shared lock order.
 perform 1 from public.accommodation_spaces s where s.space_id=p_destination or s.space_id in (select p.space_id from split_fixture.placements p where p.reservation_id=r.reservation_id) order by s.space_id for update;
 select * into target from public.accommodation_spaces where space_id=p_destination;
 if not found or target.capacity is distinct from p_capacity or target.current_occupancy is distinct from p_reserved then raise exception using errcode='40001',message='Destination changed; review again';end if;
 select min(s.shelter_id) into shelter from split_fixture.placements p join public.accommodation_spaces s using(space_id) where p.reservation_id=r.reservation_id;
 if shelter is null or (select count(distinct s.shelter_id) from split_fixture.placements p join public.accommodation_spaces s using(space_id) where p.reservation_id=r.reservation_id)<>1 or target.shelter_id is distinct from shelter or target.status='inactive' or not exists(select 1 from public.shelters sh where sh.shelter_id=target.shelter_id and sh.status='active') or not ((target.is_primary and target.space_type in ('hallway','corridor','other')) or (not target.is_primary and target.space_type='overflow_room')) or (needs and not target.accessible) then raise exception using errcode='22023',message='Destination must be eligible, accessible when required, and within the same active shelter';end if;
 select count(*) into own_target from split_fixture.placements where reservation_id=r.reservation_id and space_id=p_destination;
 if target.capacity-target.current_occupancy+own_target<n then raise exception using errcode='22023',message='Destination cannot accommodate the entire household';end if;
 for sid in select s.space_id from public.accommodation_spaces s where s.space_id=p_destination or s.space_id in (select p.space_id from split_fixture.placements p where p.reservation_id=r.reservation_id) order by s.space_id loop perform scansafe_private.assert_space_reservations(sid);end loop;
 -- Close the split header but retain all person placements as immutable history.
 update split_fixture.reservations set status='completed' where reservation_id=r.reservation_id;
 update public.accommodation_spaces s set current_occupancy=s.current_occupancy-x.n from (select space_id,count(*) n from split_fixture.placements where reservation_id=r.reservation_id group by space_id) x where s.space_id=x.space_id;
 update public.accommodation_spaces set current_occupancy=current_occupancy+n where space_id=p_destination;
 insert into public.accommodation_assignments(group_id,space_id,assigned_by,assignment_status,override_flag,operation_id) values(p_group,p_destination,auth.uid(),'active',true,op) returning assignment_id into aid;
 perform public.log_scansafe_audit('household_reunified_fixture','group',p_group::text,jsonb_build_object('operation_id',op,'split_reservation_id',r.reservation_id,'assignment_id',aid,'member_count',n,'destination_id',p_destination,'reason',btrim(p_reason)));
 for sid in select s.space_id from public.accommodation_spaces s where s.space_id=p_destination or s.space_id in (select p.space_id from split_fixture.placements p where p.reservation_id=r.reservation_id) order by s.space_id loop perform scansafe_private.assert_space_reservations(sid);end loop;
 return jsonb_build_object('reunified',true,'group_id',p_group,'split_reservation_id',r.reservation_id,'assignment_id',aid,'operation_id',op,'space_id',p_destination,'reserved_slots',n);
end$$;
