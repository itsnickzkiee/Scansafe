-- Local candidate only. Never apply to production.
CREATE OR REPLACE FUNCTION public.scansafe_operations_summary(p_operation_id bigint)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select jsonb_build_object(
    'groups',(select count(distinct group_id) from scansafe_private.active_reservation_ledger where operation_id=p_operation_id),
    'people',(select coalesce(sum(reserved_slots),0) from scansafe_private.active_reservation_ledger where operation_id=p_operation_id),
    'evacuees',(select count(*) from public.evacuees e where exists(select 1 from public.scansafe_operation_stays st
      where st.operation_id=p_operation_id and st.group_id=e.group_id and st.status in ('admitted','assigned'))),
    'pending_requests',(select count(*) from public.need_requests where operation_id=p_operation_id and status in ('pending','preparing','ready_for_pickup','for_delivery')),
    'occupied',(select coalesce(sum(current_occupancy),0) from public.accommodation_spaces),
    'capacity',(select coalesce(sum(capacity),0) from public.accommodation_spaces where status<>'inactive'),
    'spaces',(select count(*) from public.accommodation_spaces),
    'discrepancies',(select count(*) from public.accommodation_spaces s where s.current_occupancy is distinct from
      (select coalesce(sum(a.reserved_slots),0)::integer from scansafe_private.active_reservation_ledger a where a.space_id=s.space_id))
  );
$function$;
CREATE OR REPLACE FUNCTION public.scansafe_operations_revision(p_operation_id bigint)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select md5(jsonb_build_object('operation',(select to_jsonb(o) from public.scansafe_operations o where operation_id=p_operation_id),
    'managed_reservations',(select jsonb_agg(to_jsonb(r) order by r.reservation_id) from split_stage.reservations r where r.operation_id=p_operation_id),
    'assignments',(select jsonb_agg(to_jsonb(a) order by a.assignment_id) from public.accommodation_assignments a where operation_id=p_operation_id),
    'stays',(select jsonb_agg(to_jsonb(st) order by st.stay_id) from public.scansafe_operation_stays st where operation_id=p_operation_id),
    'requests',(select jsonb_agg(jsonb_build_array(r.request_id,r.status,r.version,r.updated_at) order by r.request_id) from public.need_requests r where operation_id=p_operation_id),
    'members',(select jsonb_agg(jsonb_build_array(e.evacuee_id,e.group_id,e.current_status,e.approval_status) order by e.evacuee_id)
      from public.evacuees e where exists(select 1 from public.scansafe_operation_stays st where st.operation_id=p_operation_id and st.group_id=e.group_id)),
    'occupancy',(select jsonb_agg(jsonb_build_array(s.space_id,s.capacity,s.current_occupancy,s.status) order by s.space_id) from public.accommodation_spaces s))::text);
$function$;
CREATE OR REPLACE FUNCTION public.close_scansafe_operation(p_operation_id bigint, p_expected_revision text, p_confirm_text text, p_reason text, p_cancel_pending boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_operation public.scansafe_operations%rowtype;
  v_before jsonb; v_summary jsonb; v_request public.need_requests%rowtype;
  v_cancelled integer:=0; v_recipient uuid; v_actor text;
  v_reason text:=btrim(coalesce(p_reason,''));
begin
  perform public.scansafe_operations_admin();
  if btrim(coalesce(p_confirm_text,''))<>'CLOSE' then raise exception 'Type CLOSE to confirm that all assigned people have departed'; end if;
  if length(v_reason) not between 1 and 1000 then raise exception 'A closure reason (1-1000 characters) is required'; end if;
  perform pg_advisory_xact_lock(1363433499::bigint);
  select * into v_operation from public.scansafe_operations where operation_id=p_operation_id for update;
  if not found then raise exception 'Evacuation operation not found'; end if;
  if v_operation.status='closed' then
    if v_operation.close_revision=p_expected_revision then
      return to_jsonb(v_operation)-'start_token'-'close_revision';
    end if;
    raise exception using errcode='40001',message='This operation was already closed. Refresh its history.';
  end if;
  if p_expected_revision is null or p_expected_revision<>public.scansafe_operations_revision(p_operation_id) then
    raise exception using errcode='40001',message='Assignments, requests or occupancy changed. Review a new close summary before confirming.';
  end if;
  if exists(select 1 from split_stage.reservations where operation_id=p_operation_id and status<>'released') then raise exception using errcode='22023',message='Release managed households before closing the operation';end if;
  v_before:=public.scansafe_operations_summary(p_operation_id);
  if (v_before->>'pending_requests')::bigint>0 and not coalesce(p_cancel_pending,false) then
    raise exception 'Resolve pending needs first, or explicitly confirm cancellation with the closure reason';
  end if;
  select coalesce(nullif(full_name,''),'Administrator') into v_actor from public.profiles where id=auth.uid();
  for v_request in select r.* from public.need_requests r where r.operation_id=p_operation_id
    and r.status in ('pending','preparing','ready_for_pickup','for_delivery') order by r.request_id for update
  loop
    update public.need_requests set status='cancelled',response=v_reason,version=version+1,updated_at=now()
      where request_id=v_request.request_id;
    insert into public.need_request_events(request_id,from_status,to_status,response,actor_id,actor_name)
      values(v_request.request_id,v_request.status,'cancelled',v_reason,auth.uid(),coalesce(v_actor,'Administrator'));
    insert into public.notifications(created_by,recipient_id,title,message,notification_level,status,audience,category)
      values(auth.uid(),v_request.owner_id,'Needs Request #'||v_request.request_id||' Cancelled',
        'The evacuation operation has closed. Your unresolved request was cancelled: '||v_reason,'info','active','specific','system');
    perform public.log_scansafe_audit('need_request_cancelled','need_request',v_request.request_id::text,
      jsonb_build_object('operation_id',p_operation_id,'reason',v_reason,'from_status',v_request.status));
    v_cancelled:=v_cancelled+1;
  end loop;
  update public.accommodation_assignments set assignment_status='completed',completed_at=now()
    where operation_id=p_operation_id and assignment_status='active';
  update public.evacuees e set current_status='released'
    where exists(select 1 from public.scansafe_operation_stays st
      where st.operation_id=p_operation_id and st.group_id=e.group_id and st.status in ('admitted','assigned'));
  update public.scansafe_operation_stays set status='released',released_at=coalesce(released_at,now()) where operation_id=p_operation_id;
  perform public.scansafe_operations_recalculate();
  select jsonb_build_object('groups',count(*),'people',coalesce(sum(group_size),0),
    'evacuees',coalesce(sum(jsonb_array_length(members)),0),'cancelled_requests',v_cancelled,
    'released_groups',(v_before->>'groups')::bigint,'released_people',(v_before->>'people')::bigint,
    'occupied_after',(select coalesce(sum(current_occupancy),0) from public.accommodation_spaces))
    into v_summary from public.scansafe_operation_stays where operation_id=p_operation_id;
  update public.scansafe_operations set status='closed',closed_at=now(),closed_by=auth.uid(),
    close_reason=v_reason,close_revision=p_expected_revision,summary=v_summary
    where operation_id=p_operation_id returning * into v_operation;
  for v_recipient in select distinct e.auth_user_id from public.evacuees e join public.profiles p on p.id=e.auth_user_id
    where exists(select 1 from public.scansafe_operation_stays st where st.operation_id=p_operation_id and st.group_id=e.group_id)
  loop
    insert into public.notifications(created_by,recipient_id,title,message,notification_level,status,audience,category)
      values(auth.uid(),v_recipient,'Evacuation stay ended',
        v_operation.name||' has closed. Your accommodation assignment has ended. Your account and records have been kept.',
        'info','active','specific','accommodation');
  end loop;
  perform public.log_scansafe_audit('evacuation_closed','operation',p_operation_id::text,v_summary||jsonb_build_object('reason',v_reason));
  return to_jsonb(v_operation)-'start_token'-'close_revision';
end;
$function$;