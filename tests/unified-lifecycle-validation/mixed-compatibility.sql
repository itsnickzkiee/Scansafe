-- Isolated compatibility candidate only. Copies deployed functions with ledger aggregation changes.
CREATE OR REPLACE FUNCTION public.scansafe_lifecycle_release_base(p_group_id bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v_assignment public.accommodation_assignments%rowtype;
begin
  if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access is required'; end if;
  perform public.scansafe_operations_current();
  perform 1 from public.evacuee_groups where group_id=p_group_id for update;
  select * into v_assignment from public.accommodation_assignments where group_id=p_group_id and assignment_status='active' for update;
  if not found then raise exception 'Active assignment not found'; end if;
  update public.accommodation_assignments set assignment_status='completed',completed_at=now() where assignment_id=v_assignment.assignment_id;
  update public.evacuees set current_status='released' where group_id=p_group_id;
  update public.scansafe_operation_stays set status='released',released_at=now()
    where operation_id=v_assignment.operation_id and group_id=p_group_id;
  -- Limit recalculation to this locked space so unrelated normal assignments
  -- remain concurrent and cannot be overwritten by an old aggregate snapshot.
  perform 1 from public.accommodation_spaces where space_id=v_assignment.space_id for update;
  update public.accommodation_spaces s set current_occupancy=coalesce((select sum(a.reserved_slots) from scansafe_private.active_reservation_ledger a where a.space_id=s.space_id),0)
  where s.space_id=v_assignment.space_id;
  perform public.log_scansafe_audit('accommodation_released','group',p_group_id::text,
    jsonb_build_object('assignment_id',v_assignment.assignment_id,'operation_id',v_assignment.operation_id,'group_size',v_assignment.occupant_count));
  return jsonb_build_object('released',true,'group_id',p_group_id,'assignment_id',v_assignment.assignment_id);
end;
$function$;

CREATE OR REPLACE FUNCTION public.scansafe_operations_recalculate()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v_changed integer;
begin
  if exists(select 1 from public.accommodation_assignments where assignment_status='active'
    and (occupant_count is null or occupant_count<1)) then
    raise exception 'An active assignment has an invalid occupancy snapshot. Staff must repair it.';
  end if;
  with expected as (
    select s.space_id,coalesce(sum(a.reserved_slots),0)::integer as occupied from public.accommodation_spaces s left join scansafe_private.active_reservation_ledger a on a.space_id=s.space_id
    group by s.space_id
  ), changed as (
    update public.accommodation_spaces s set current_occupancy=e.occupied from expected e
    where s.space_id=e.space_id and s.current_occupancy is distinct from e.occupied returning s.space_id
  ) select count(*) into v_changed from changed;
  return v_changed;
end;
$function$;

CREATE OR REPLACE FUNCTION scansafe_private.transfer_options(p_group_id bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
 if src.current_occupancy is distinct from (select coalesce(sum(x.reserved_slots),0) from scansafe_private.active_reservation_ledger x where x.space_id=src.space_id) then raise exception 'Source reservation totals require reconciliation'; end if;
 need_access:=(scansafe_private.group_suitability(p_group_id)->>'requires_accessibility')::boolean;
 select coalesce(jsonb_agg(to_jsonb(s) order by s.is_primary desc,s.space_code,s.space_id),'[]'::jsonb) into options from public.accommodation_spaces s where s.space_id<>src.space_id and s.shelter_id=src.shelter_id and s.status<>'inactive' and ((s.is_primary and s.space_type in ('hallway','corridor','other')) or (not s.is_primary and s.space_type='overflow_room')) and s.capacity-s.current_occupancy>=sz and (not need_access or s.accessible) and s.current_occupancy=(select coalesce(sum(x.reserved_slots),0) from scansafe_private.active_reservation_ledger x where x.space_id=s.space_id);
 return jsonb_build_object('viewer_id',auth.uid(),'group_id',p_group_id,'assignmentId',a.assignment_id,'size',sz,'source',to_jsonb(src),'destinations',options,'requiresAccessibility',need_access);
end $function$;

create function split_stage.guard_operation_close() returns trigger language plpgsql set search_path='' as $$
begin
 if old.status='active' and new.status<>'active' and exists(select 1 from split_stage.reservations where operation_id=old.operation_id and status<>'released') then raise exception using errcode='22023',message='Release managed reservations before closing operation';end if;
 return new;
end$$;
create trigger aa_stage_operation_close before update of status on public.scansafe_operations for each row execute function split_stage.guard_operation_close();
create function split_stage.guard_stay_release() returns trigger language plpgsql set search_path='' as $$
begin
 if old.status<>'released' and new.status='released' and exists(select 1 from split_stage.reservations where operation_id=old.operation_id and group_id=old.group_id and status<>'released') then raise exception using errcode='22023',message='Use managed release before closing stay';end if;
 return new;
end$$;
create trigger aa_stage_stay_release before update of status on public.scansafe_operation_stays for each row execute function split_stage.guard_stay_release();
revoke all on function split_stage.guard_operation_close(),split_stage.guard_stay_release() from public,anon,authenticated;
