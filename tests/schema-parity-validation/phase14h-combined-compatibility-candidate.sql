-- CUTOVER CANDIDATE ONLY. Do not execute before full validation/activation.
-- Requires phase14h-ilp-review-candidate.sql reviewed and installed in same cutover.
-- Preserves existing reservation attendance branch and reviewed manual audit.
begin;
DO $gate$ BEGIN
 IF to_regprocedure('scansafe_private.ilp_review_whole_space(bigint)') IS NULL THEN RAISE EXCEPTION 'ILP review helper not installed'; END IF;
 IF md5(pg_get_functiondef('scansafe_private.reviewed_manual_assignment(bigint,bigint,bigint,integer,integer,text,boolean)'::regprocedure))<>'7004779a266db13c06f760ce4b73ce23' OR md5(pg_get_functiondef('scansafe_private.split_proposal_packet(bigint)'::regprocedure))<>'ab0bf26350cfcee927f2b3ae5d08d2c6' OR md5(pg_get_functiondef('scansafe_private.confirm_member_arrivals(text,text,uuid[])'::regprocedure))<>'269049414d9d26eb0c78ed98b805d4be' THEN RAISE EXCEPTION 'Live compatibility dependencies changed'; END IF;
END $gate$;
CREATE OR REPLACE FUNCTION scansafe_private.reviewed_manual_assignment(p_group bigint, p_space bigint, p_expected_recommendation bigint, p_expected_capacity integer, p_expected_reserved integer, p_reason text, p_confirmed boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s public.accommodation_spaces%rowtype; r jsonb; d jsonb; why text:=btrim(coalesce(p_reason,'')); op bigint; aid bigint; n integer; suitability jsonb;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 if p_confirmed is distinct from true or length(why) not between 1 and 500 or p_space is null or p_expected_recommendation is null then raise exception using errcode='22023',message='Explicit reviewed destination and reason required';end if;
 -- Serialize reviewed overrides with normal operation writers and capacity changes.
 perform pg_advisory_xact_lock(1363433499::bigint);
 op:=public.scansafe_operations_group(p_group);
 select group_size into n from public.evacuee_groups where group_id=p_group for update;
 if n is null or n<1 then raise exception 'Invalid group';end if;
 select * into s from public.accommodation_spaces where space_id=p_space for update;
 if not found or s.capacity is distinct from p_expected_capacity or s.current_occupancy is distinct from p_expected_reserved then raise exception using errcode='40001',message='Destination changed; review again';end if;
 if s.status='inactive' or not s.is_primary or s.space_type not in ('hallway','corridor','other') or s.capacity-s.current_occupancy<n or not exists(select 1 from public.shelters where shelter_id=s.shelter_id and status='active') or (select count(*) from public.accommodation_spaces where upper(space_code)=upper(s.space_code) and is_primary and status<>'inactive')<>1 then raise exception using errcode='22023',message='Destination not uniquely eligible';end if;
 perform scansafe_private.assert_space_reservations(s.space_id);
 r:=scansafe_private.ilp_review_whole_space(p_group);
 if r->>'recommended' is distinct from 'true' or (r->>'space_id')::bigint is distinct from p_expected_recommendation or (r->>'group_size')::integer is distinct from n then raise exception using errcode='40001',message='ILP recommendation changed; review again';end if;
 suitability:=scansafe_private.group_suitability(p_group);
 if suitability->>'roster_state'='reconciliation_required' or (suitability->>'requires_accessibility')::boolean and not s.accessible then raise exception using errcode='22023',message='Destination does not meet household suitability';end if;
 d:=public.scansafe_ops_manual_base(p_group,s.space_code);
 aid:=(d->>'assignment_id')::bigint;
 if aid is null or (d->>'space_id')::bigint is distinct from s.space_id then raise exception 'Assignment result mismatch';end if;
 update public.accommodation_assignments set override_flag=true where assignment_id=aid and group_id=p_group and operation_id=op and assignment_status='active';
 if not found then raise exception 'Assignment audit not confirmed';end if;
 update public.evacuees set current_status='accommodated' where group_id=p_group and coalesce(lower(replace(current_status,'-','_')),'') not in ('released','checked_in','checkedin');
 insert into scansafe_private.manual_allocation_reviews(assignment_id,group_id,operation_id,space_id,actor_id,reason,reviewed_recommendation,reviewed_space) values(aid,p_group,op,s.space_id,auth.uid(),why,r,to_jsonb(s));
 perform public.log_scansafe_audit('manual_assignment_reviewed','group',p_group::text,jsonb_build_object('assignment_id',aid,'space_id',s.space_id,'recommended_space_id',p_expected_recommendation,'reason',why,'override_flag',true));
 perform scansafe_private.assert_space_reservations(s.space_id);
 return d||jsonb_build_object('viewer_id',auth.uid(),'assigned',true,'override_flag',true,'operation_id',op,'recommended_space_id',p_expected_recommendation);
end$function$;
CREATE OR REPLACE FUNCTION scansafe_private.split_proposal_packet(p_group_id bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare op bigint; e public.evacuees%rowtype; n integer; d jsonb; members jsonb; spaces jsonb; packet jsonb; latest jsonb;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 select operation_id into op from public.scansafe_operations where status='active';
 if op is null then raise exception 'No active evacuation operation';end if;
 select group_size into n from public.evacuee_groups where group_id=p_group_id;
 if n is null or n<2 or n>50 then raise exception 'Split planning requires a household of 2-50 members';end if;
 select * into e from public.evacuees where group_id=p_group_id and approval_status='approved' and current_status<>'released';
 if not found or e.group_size<>n or not exists(select 1 from public.barcodes b where b.evacuee_id=e.evacuee_id and b.status='active') or exists(select 1 from public.accommodation_assignments a where a.group_id=p_group_id and a.assignment_status='active') or exists(select 1 from public.scansafe_operation_stays st where st.group_id=p_group_id and st.operation_id=op and (st.status='released' or st.checked_in_at is not null)) then raise exception 'Unassigned approved household with active barcode required';end if;
 d:=scansafe_private.group_suitability(p_group_id);
 if d->>'roster_state' is distinct from 'verified' then raise exception 'Current verified roster required for split planning';end if;
 if (scansafe_private.ilp_review_whole_space(p_group_id)->>'recommended') is distinct from 'false' then raise exception 'Keep the household together: ILP has a whole-household recommendation';end if;
 select coalesce(jsonb_agg(jsonb_build_object('person_id',x.person_id,'full_name',m.full_name,'relationship',m.relationship,'known_adult',coalesce(case when m.relationship='Representative' then e.age>=18 else m.birth_date<=((now() at time zone 'Asia/Manila')::date-interval '18 years')::date end,false)) order by m.ordinal),'[]'::jsonb) into members
 from scansafe_private.verified_household_members x join scansafe_private.household_roster_members m on m.member_id=x.source_member_id where x.group_id=p_group_id;
 if jsonb_array_length(members)<>n then raise exception 'Verified member count differs from group size';end if;
 with candidates as (
 select s.space_id,s.shelter_id,s.space_code,coalesce(s.space_name,s.space_code) space_name,s.capacity-s.current_occupancy available,s.accessible,s.is_primary
 from public.accommodation_spaces s
 where s.status<>'inactive' and s.capacity>s.current_occupancy and s.capacity-s.current_occupancy<n
 and exists(select 1 from public.shelters sh where sh.shelter_id=s.shelter_id and sh.status='active')
 and ((s.is_primary and s.space_type in ('hallway','corridor','other')) or (not s.is_primary and s.space_type='overflow_room'))
 and (not (d->>'requires_accessibility')::boolean or s.accessible)
 and s.current_occupancy=(select coalesce(sum(a.reserved_slots),0) from scansafe_private.active_reservation_ledger a where a.space_id=s.space_id)
 ), eligible_shelters as (select shelter_id from candidates group by shelter_id having sum(available)>=n and count(*)>=2)
 select coalesce(jsonb_agg(to_jsonb(c) order by c.shelter_id,c.is_primary desc,c.space_code,c.space_id),'[]'::jsonb) into spaces from candidates c join eligible_shelters es using(shelter_id);
 packet:=jsonb_build_object('group_id',p_group_id,'operation_id',op,'group_size',n,'members',members,'spaces',spaces,'requires_accessibility',(d->>'requires_accessibility')::boolean,'reservations_changed',false);
 select jsonb_build_object('proposal_id',p.proposal_id,'created_at',p.created_at,'status',p.status,'snapshot_matches',p.snapshot_token=md5(packet::text),'placements',p.placements,'reason',p.reason) into latest from scansafe_private.household_split_proposals p where p.group_id=p_group_id and p.operation_id=op order by p.proposal_id desc limit 1;
 return packet||jsonb_build_object('viewer_id',auth.uid(),'review_token',md5(packet::text),'latest_proposal',latest);
end$function$;
CREATE OR REPLACE FUNCTION scansafe_private.confirm_member_arrivals(p_barcode_value text, p_review_token text, p_person_ids uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare packet jsonb; op bigint; gid bigint; eid bigint; a public.accommodation_assignments%rowtype; st public.scansafe_operation_stays%rowtype; n integer;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required'; end if;
 if coalesce(cardinality(p_person_ids),0) not between 1 and 50 or array_position(p_person_ids,null) is not null or (select count(distinct x) from unnest(p_person_ids) x)<>cardinality(p_person_ids) then raise exception using errcode='22023',message='Select unique present members'; end if;
 op:=public.scansafe_operations_current();
 packet:=scansafe_private.household_scan_packet(p_barcode_value);
 if packet->>'mode' is distinct from 'members' then raise exception using errcode='22023',message='Household not eligible for member arrivals'; end if;
 gid:=(packet->>'group_id')::bigint;eid:=(packet->>'evacuee_id')::bigint;
 perform 1 from public.evacuee_groups where group_id=gid for update;
 perform 1 from public.evacuees where evacuee_id=eid for update;
 perform 1 from public.barcodes where evacuee_id=eid for update;
 packet:=scansafe_private.household_scan_packet(p_barcode_value);
 if packet->>'mode' is distinct from 'members' or packet->>'review_token' is distinct from p_review_token or (packet->>'operation_id')::bigint is distinct from op then raise exception using errcode='40001',message='Household or attendance changed. Scan again.'; end if;
 if exists(select 1 from unnest(p_person_ids) id where not exists(select 1 from jsonb_array_elements(packet->'members') m where m->>'person_id'=id::text and m->>'arrived_at' is null)) then raise exception using errcode='22023',message='Select only not-yet-arrived members of this household'; end if;
 select * into a from public.accommodation_assignments where group_id=gid and operation_id=op and assignment_status='active' for update;
 if not found then
  raise exception using errcode='P5504',message='First arrival requires the ILP allocation endpoint. Refresh to the current ScanSafe client.';
 end if;
 if a.assignment_id is null or a.occupant_count is distinct from (packet->>'group_size')::integer then raise exception 'Confirmed full household reservation required'; end if;
 if (scansafe_private.group_suitability(gid)->>'requires_accessibility')::boolean and not exists(select 1 from public.accommodation_spaces s where s.space_id=a.space_id and s.accessible) then raise exception using errcode='22023',message='Verified mobility needs require an accessible space. Request staff assignment review.'; end if;
 select * into st from public.scansafe_operation_stays where group_id=gid and operation_id=op for update;
 if not found or st.status is distinct from 'assigned' or st.released_at is not null or st.group_size is distinct from a.occupant_count then raise exception 'Active assigned stay required'; end if;
 insert into scansafe_private.member_arrivals(stay_id,person_id,assignment_id,recorded_by) select st.stay_id,id,a.assignment_id,auth.uid() from unnest(p_person_ids) id;
 select count(*) into n from scansafe_private.member_visits where stay_id=st.stay_id and admission_started_at=st.admitted_at and departed_at is null;
 if n=st.group_size then update public.scansafe_operation_stays set checked_in_at=coalesce(checked_in_at,now()) where stay_id=st.stay_id; end if;
 perform public.log_scansafe_audit('household_member_arrivals','group',gid::text,jsonb_build_object('operation_id',op,'stay_id',st.stay_id,'new_arrivals',cardinality(p_person_ids),'total_arrived',n,'reserved_capacity',a.occupant_count));
 return scansafe_private.household_scan_packet(p_barcode_value)||jsonb_build_object('recorded_count',cardinality(p_person_ids),'confirmed',true);
end $function$;
-- Use a private security definer with staff guard and a public invoker wrapper.
CREATE FUNCTION public.ilp_recommend_space(p_group_id bigint)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $f$
 SELECT scansafe_private.ilp_review_whole_space(p_group_id)
$f$;
REVOKE ALL ON FUNCTION public.ilp_recommend_space(bigint) FROM PUBLIC,anon,authenticated,service_role,scansafe_ilp_service;
GRANT EXECUTE ON FUNCTION public.ilp_recommend_space(bigint) TO authenticated;
GRANT EXECUTE ON FUNCTION scansafe_private.ilp_review_whole_space(bigint) TO authenticated;
DO $gate$ BEGIN
 IF has_function_privilege('anon','public.ilp_recommend_space(bigint)','EXECUTE') OR has_function_privilege('scansafe_ilp_service','public.ilp_recommend_space(bigint)','EXECUTE') OR has_function_privilege('scansafe_ilp_service','scansafe_private.ilp_review_whole_space(bigint)','EXECUTE') THEN RAISE EXCEPTION 'Unexpected advisory grant'; END IF;
END $gate$;
commit;
