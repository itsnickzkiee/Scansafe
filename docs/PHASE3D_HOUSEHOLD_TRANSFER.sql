-- Phase 3D: atomic whole-household transfer; preserve stay and member attendance history.
create function scansafe_private.transfer_options(p_group_id bigint) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a public.accommodation_assignments%rowtype; src public.accommodation_spaces%rowtype; sz integer; op bigint; need_access boolean; options jsonb;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required'; end if;
 select operation_id into op from public.scansafe_operations where status='active';
 if op is null then raise exception 'No active evacuation operation'; end if;
 select group_size into sz from public.evacuee_groups where group_id=p_group_id;
 select * into a from public.accommodation_assignments where group_id=p_group_id and assignment_status='active';
 if not found or a.operation_id is distinct from op or a.occupant_count is distinct from sz or sz is null or sz<1 then raise exception 'Active household reservation requires reconciliation'; end if;
 if not exists(select 1 from public.scansafe_operation_stays st where st.group_id=p_group_id and st.operation_id=op and st.status='assigned' and st.released_at is null and st.group_size=sz) then raise exception 'Active assigned stay required'; end if;
 if not exists(select 1 from public.evacuees e join public.barcodes b on b.evacuee_id=e.evacuee_id where e.group_id=p_group_id and e.approval_status='approved' and e.current_status<>'released' and b.status='active') or exists(select 1 from public.evacuees where group_id=p_group_id and (approval_status<>'approved' or current_status='released')) then raise exception 'Approved household and active barcode required'; end if;
 select * into src from public.accommodation_spaces where space_id=a.space_id;
 if not found then raise exception 'Source space unavailable'; end if;
 if src.current_occupancy is distinct from (select coalesce(sum(x.occupant_count),0) from public.accommodation_assignments x where x.space_id=src.space_id and x.assignment_status='active') then raise exception 'Source reservation totals require reconciliation'; end if;
 select exists(select 1 from public.evacuees e where e.group_id=p_group_id and (e.accessibility_required or lower(coalesce(e.needs_summary,'')) ~ '(wheelchair|mobility|accessible|accessibility|pwd|disab)' or exists(select 1 from public.evacuee_needs n where n.evacuee_id=e.evacuee_id and lower(coalesce(n.need_type,'')||' '||coalesce(n.description,'')) ~ '(wheelchair|mobility|accessible|accessibility|pwd|disab)'))) or exists(select 1 from scansafe_private.verified_household_members x join scansafe_private.household_roster_members m on m.member_id=x.source_member_id where x.group_id=p_group_id and 'mobility'=any(m.assistance_categories)) into need_access;
 select coalesce(jsonb_agg(to_jsonb(s) order by s.is_primary desc,s.space_code,s.space_id),'[]'::jsonb) into options from public.accommodation_spaces s where s.space_id<>src.space_id and s.shelter_id=src.shelter_id and s.status<>'inactive' and ((s.is_primary and s.space_type in ('hallway','corridor','other')) or (not s.is_primary and s.space_type='overflow_room')) and s.capacity-s.current_occupancy>=sz and (not need_access or s.accessible) and s.current_occupancy=(select coalesce(sum(x.occupant_count),0) from public.accommodation_assignments x where x.space_id=s.space_id and x.assignment_status='active');
 return jsonb_build_object('viewer_id',auth.uid(),'group_id',p_group_id,'assignmentId',a.assignment_id,'size',sz,'source',to_jsonb(src),'destinations',options,'requiresAccessibility',need_access);
end $$;
revoke all on function scansafe_private.transfer_options(bigint) from public,anon,authenticated;
grant execute on function scansafe_private.transfer_options(bigint) to authenticated;
create function public.get_scansafe_transfer_options(p_group_id bigint) returns jsonb language sql stable security invoker set search_path='' as $$select scansafe_private.transfer_options(p_group_id)$$;
revoke all on function public.get_scansafe_transfer_options(bigint) from public,anon,authenticated;
grant execute on function public.get_scansafe_transfer_options(bigint) to authenticated;
create function scansafe_private.transfer_household(p_group_id bigint,p_expected_assignment bigint,p_destination_id bigint,p_reason text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare op bigint; d jsonb; old_a public.accommodation_assignments%rowtype; new_id bigint; sz integer; reason text:=btrim(coalesce(p_reason,'')); target public.accommodation_spaces%rowtype;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required'; end if;
 if length(reason) not between 1 and 500 then raise exception using errcode='22023',message='Transfer reason required (1-500 characters)'; end if;
 op:=public.scansafe_operations_current();
 perform 1 from public.evacuee_groups where group_id=p_group_id for update;
 select * into old_a from public.accommodation_assignments where group_id=p_group_id and assignment_status='active' for update;
 if not found or old_a.assignment_id is distinct from p_expected_assignment or old_a.operation_id is distinct from op then raise exception using errcode='40001',message='Assignment changed; reload transfer options'; end if;
 perform 1 from public.accommodation_spaces where space_id in (old_a.space_id,p_destination_id) order by space_id for update;
 d:=scansafe_private.transfer_options(p_group_id);
 if (d->>'assignmentId')::bigint is distinct from p_expected_assignment or not exists(select 1 from jsonb_array_elements(d->'destinations') s where (s->>'space_id')::bigint=p_destination_id) then raise exception using errcode='40001',message='Destination is no longer eligible; reload transfer options'; end if;
 sz:=(d->>'size')::integer;
 select * into target from public.accommodation_spaces where space_id=p_destination_id;
 update public.accommodation_assignments set assignment_status='transferred',completed_at=now() where assignment_id=old_a.assignment_id;
 update public.accommodation_spaces set current_occupancy=current_occupancy-sz where space_id=old_a.space_id;
 update public.accommodation_spaces set current_occupancy=current_occupancy+sz where space_id=p_destination_id;
 insert into public.accommodation_assignments(group_id,space_id,assigned_by,assignment_status,override_flag,operation_id) values(p_group_id,p_destination_id,auth.uid(),'active',true,op) returning assignment_id into new_id;
 perform public.log_scansafe_audit('household_transferred','group',p_group_id::text,jsonb_build_object('operation_id',op,'old_assignment_id',old_a.assignment_id,'new_assignment_id',new_id,'source_space_id',old_a.space_id,'destination_space_id',p_destination_id,'reserved_slots',sz,'reason',reason));
 return jsonb_build_object('transferred',true,'viewer_id',auth.uid(),'group_id',p_group_id,'old_assignment_id',old_a.assignment_id,'assignment_id',new_id,'space_id',p_destination_id,'space_code',target.space_code,'reserved_slots',sz);
end $$;
revoke all on function scansafe_private.transfer_household(bigint,bigint,bigint,text) from public,anon,authenticated;
grant execute on function scansafe_private.transfer_household(bigint,bigint,bigint,text) to authenticated;
create function public.transfer_scansafe_household(p_group_id bigint,p_expected_assignment bigint,p_destination_id bigint,p_reason text) returns jsonb language sql security invoker set search_path='' as $$select scansafe_private.transfer_household(p_group_id,p_expected_assignment,p_destination_id,p_reason)$$;
revoke all on function public.transfer_scansafe_household(bigint,bigint,bigint,text) from public,anon,authenticated;
grant execute on function public.transfer_scansafe_household(bigint,bigint,bigint,text) to authenticated;
notify pgrst,'reload schema';
