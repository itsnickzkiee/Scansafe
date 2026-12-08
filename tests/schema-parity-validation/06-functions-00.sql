CREATE OR REPLACE FUNCTION public.ack_scansafe_household_correction(p_request_id bigint, p_note text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$select scansafe_private.ack_household_correction(p_request_id,p_note)$function$;

CREATE OR REPLACE FUNCTION public.acknowledge_scansafe_announcement(p_notification_id bigint)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$select scansafe_private.acknowledge_announcement(p_notification_id)$function$;

CREATE OR REPLACE FUNCTION public.advance_scansafe_shelter_incident(p_incident bigint, p_version integer, p_status text, p_note text, p_destination text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$select scansafe_private.advance_shelter_incident(p_incident,p_version,p_status,p_note,p_destination)$function$;

CREATE OR REPLACE FUNCTION public.apply_scansafe_roster_reconciliation(p_evacuee_id bigint, p_token text, p_checks jsonb, p_request_id bigint, p_person uuid, p_name text, p_categories text[], p_notes text, p_reason text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$select scansafe_private.apply_roster_reconciliation(p_evacuee_id,p_token,p_checks,p_request_id,p_person,p_name,p_categories,p_notes,p_reason)$function$;

CREATE OR REPLACE FUNCTION public.approve_evacuee_registration(p_evacuee_id bigint)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_approval text;
  v_barcode text;
begin
  if auth.uid() is null or not exists (
    select 1 from public.profiles p where p.id = auth.uid() and p.role = 'admin'
  ) then
    raise exception using errcode = '42501', message = 'Administrator approval is required';
  end if;

  select e.approval_status into v_approval
  from public.evacuees e
  where e.evacuee_id = p_evacuee_id
  for update;
  if not found then raise exception 'Evacuee not found'; end if;
  if v_approval = 'rejected' then
    raise exception 'Rejected registration must be corrected before approval';
  end if;

  -- Check before updating so a legacy trigger cannot replace a revoked code.
  if not exists (
    select 1 from public.barcodes b where b.evacuee_id = p_evacuee_id and b.status = 'active'
  ) and exists (
    select 1 from public.barcodes b where b.evacuee_id = p_evacuee_id
  ) then
    raise exception 'The existing barcode is not active; an administrator must review it before approval';
  end if;

  if v_approval is distinct from 'approved' then
    update public.evacuees
    set approval_status = 'approved',
        approved_at = coalesce(approved_at, now()), approved_by = auth.uid()
    where evacuee_id = p_evacuee_id;
  end if;

  -- Existing immediate issuance triggers have finished before this statement.
  v_barcode := public.scansafe_ensure_approved_barcode(p_evacuee_id);
  perform public.log_scansafe_audit(
    'evacuee_approved', 'evacuee', p_evacuee_id::text,
    jsonb_build_object('qr_issued', true)
  );
  return v_barcode;
end;
$function$;

CREATE OR REPLACE FUNCTION public.archive_scansafe_conversation(p_user_id uuid, p_reason text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_name text;
begin
  if auth.uid() is null or not coalesce(public.is_staff(),false) then
    raise exception using errcode='42501',message='Staff access is required';
  end if;

  select full_name into v_name
  from public.profiles
  where id=p_user_id and role='evacuee';

  if v_name is null then raise exception 'Evacuee account not found'; end if;

  insert into public.scansafe_conversation_archives(evacuee_user_id,archived_by,archived_at,reason)
  values(p_user_id,auth.uid(),now(),nullif(btrim(coalesce(p_reason,'')),''))
  on conflict(evacuee_user_id) do update
    set archived_by=excluded.archived_by,
        archived_at=excluded.archived_at,
        reason=excluded.reason;

  perform public.log_scansafe_audit(
    'conversation_archived','evacuee_account',p_user_id::text,
    jsonb_build_object('evacuee_name',v_name,'reason',nullif(btrim(coalesce(p_reason,'')),''))
  );

  return jsonb_build_object('archived',true,'user_id',p_user_id,'full_name',v_name,'archived_at',now());
end;
$function$;

CREATE OR REPLACE FUNCTION public.assign_group_gbeaa(p_group_id bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
begin
  if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access is required'; end if;
  perform public.scansafe_operations_group(p_group_id);
  return public.scansafe_ops_gbeaa_base(p_group_id);
end;
$function$;

CREATE OR REPLACE FUNCTION public.assign_group_to_space(p_group_id bigint, p_space_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access is required';end if;
 if (select count(*) from public.accommodation_spaces where upper(space_code)=upper(btrim(p_space_code)) and is_primary and status<>'inactive')<>1 then raise exception 'Space code not uniquely eligible';end if;
 perform public.scansafe_operations_group(p_group_id);
 return public.scansafe_ops_manual_base(p_group_id,p_space_code);
end$function$;

CREATE OR REPLACE FUNCTION public.assign_scansafe_need_staff(p_request_id bigint, p_expected_version integer, p_staff_id uuid, p_reason text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$select scansafe_private.assign_need_staff(p_request_id,p_expected_version,p_staff_id,p_reason)$function$;

CREATE OR REPLACE FUNCTION public.assign_scansafe_reviewed_manual(p_group bigint, p_space bigint, p_expected_recommendation bigint, p_expected_capacity integer, p_expected_reserved integer, p_reason text, p_confirmed boolean)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$select scansafe_private.reviewed_manual_assignment(p_group,p_space,p_expected_recommendation,p_expected_capacity,p_expected_reserved,p_reason,p_confirmed)$function$;

CREATE OR REPLACE FUNCTION public.cancel_scansafe_personnel_duty(p_id bigint, p_reason text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$select scansafe_private.cancel_personnel_duty(p_id,p_reason)$function$;

CREATE OR REPLACE FUNCTION public.change_scansafe_personnel_access(p_account uuid, p_expected_role text, p_revision bigint, p_action text, p_email text, p_reason text, p_confirmed boolean)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$select scansafe_private.change_personnel_access(p_account,p_expected_role,p_revision,p_action,p_email,p_reason,p_confirmed)$function$;

CREATE OR REPLACE FUNCTION public.change_scansafe_space_availability(p_space bigint, p_revision bigint, p_capacity integer, p_status text, p_enable boolean, p_reason text, p_confirmed boolean)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$select scansafe_private.change_live_space_availability(p_space,p_revision,p_capacity,p_status,p_enable,p_reason,p_confirmed)$function$;

CREATE OR REPLACE FUNCTION public.claim_scansafe_sms(p_id bigint, p_actor uuid)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$select scansafe_private.claim_sms(p_id,p_actor)$function$;

CREATE OR REPLACE FUNCTION public.clear_scansafe_conversation(p_user_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_name text;
  v_now timestamptz:=now();
begin
  if auth.uid() is null or not coalesce(public.is_staff(),false) then
    raise exception using errcode='42501',message='Staff access is required';
  end if;

  select full_name into v_name
  from public.profiles
  where id=p_user_id and role='evacuee';

  if v_name is null then raise exception 'Evacuee account not found'; end if;

  insert into public.scansafe_conversation_clears(evacuee_user_id,cleared_by,cleared_at)
  values(p_user_id,auth.uid(),v_now)
  on conflict(evacuee_user_id) do update
    set cleared_by=excluded.cleared_by,
        cleared_at=excluded.cleared_at;

  perform public.log_scansafe_audit(
    'conversation_cleared','evacuee_account',p_user_id::text,
    jsonb_build_object(
      'evacuee_name',v_name,
      'cleared_at',v_now,
      'retention','message records retained'
    )
  );

  return jsonb_build_object(
    'cleared',true,
    'user_id',p_user_id,
    'full_name',v_name,
    'cleared_at',v_now
  );
end;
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

CREATE OR REPLACE FUNCTION public.complete_scansafe_registration_v2(p_full_name text, p_email text, p_age integer, p_gender text, p_group_size integer, p_needs text, p_address text, p_barangay text, p_city text, p_valid_id_type text, p_valid_id_number text, p_members jsonb, p_contact jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare d jsonb; h jsonb;
begin
 d:=public.scansafe_complete_my_registration(p_full_name,p_email,p_age,p_gender,p_group_size,p_needs,p_address,p_barangay,p_city,p_valid_id_type,p_valid_id_number);
 h:=public.submit_scansafe_household(0,p_members,p_contact);
 if h->>'evacuee_id' is distinct from d->>'evacuee_id' or h->>'status' is distinct from 'reported' or h->>'revision' is distinct from '1' then raise exception 'Household submission could not be confirmed'; end if;
 return d||jsonb_build_object('roster_revision',1,'requires_id_upload',true);
end $function$;

CREATE OR REPLACE FUNCTION public.confirm_scansafe_household_arrivals(p_barcode_value text, p_review_token text, p_person_ids uuid[])
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$select scansafe_private.confirm_member_arrivals(p_barcode_value,p_review_token,p_person_ids)$function$;

CREATE OR REPLACE FUNCTION public.confirm_scansafe_readmission(p_barcode_value text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_input text:=btrim(coalesce(p_barcode_value,''));
  v_canonical text;
  v_barcode_id bigint;
  v_evacuee public.evacuees%rowtype;
  v_barcode public.barcodes%rowtype;
  v_stay public.scansafe_operation_stays%rowtype;
  v_assignment public.accommodation_assignments%rowtype;
  v_operation bigint;
  v_duration bigint;
  v_space_code text;
  v_space_name text;
  v_shelter text;
  v_result jsonb;
begin
  if auth.uid() is null or not coalesce(public.is_staff(),false) then
    raise exception using errcode='42501',message='Staff access is required';
  end if;
  if v_input='' then raise exception 'A barcode value is required'; end if;

  select b.barcode_id
    into v_barcode_id
  from public.barcodes b
  join public.evacuees e on e.evacuee_id=b.evacuee_id
  where b.barcode_value=v_input
    and b.status='active'
    and e.approval_status='approved'
  limit 1;

  if v_barcode_id is null
     and to_regclass('public.scansafe_barcode_aliases') is not null then
    execute
      'select b.barcode_id
         from public.scansafe_barcode_aliases a
         join public.barcodes b on b.barcode_id=a.barcode_id
         join public.evacuees e on e.evacuee_id=b.evacuee_id
        where a.barcode_value=$1
          and b.status=''active''
          and e.approval_status=''approved''
        limit 1'
      into v_barcode_id
      using v_input;
  end if;

  if v_barcode_id is null then
    raise exception 'Approved active barcode not found';
  end if;

  select * into v_barcode
  from public.barcodes
  where barcode_id=v_barcode_id;

  select * into v_evacuee
  from public.evacuees
  where evacuee_id=v_barcode.evacuee_id;

  perform 1 from public.evacuee_groups where group_id=v_evacuee.group_id for update;
  v_operation:=public.scansafe_operations_current();

  select * into v_stay
  from public.scansafe_operation_stays
  where group_id=v_evacuee.group_id and status='released' and released_at is not null
  order by released_at desc,stay_id desc
  limit 1
  for update;
  if not found then raise exception 'No released shelter stay was found for readmission'; end if;
  if now()<v_stay.released_at+interval '12 hours' then
    raise exception 'Readmission is not available until the 12-hour cooldown is complete';
  end if;
  if exists(select 1 from public.accommodation_assignments where group_id=v_evacuee.group_id and assignment_status='active') then
    raise exception 'This registration already has an active accommodation assignment';
  end if;

  select * into v_assignment
  from public.accommodation_assignments
  where operation_id=v_stay.operation_id and group_id=v_evacuee.group_id
  order by coalesce(completed_at,assigned_at) desc,assignment_id desc
  limit 1;
  if found then
    select s.space_code,coalesce(s.space_name,s.space_code),sh.shelter_name
      into v_space_code,v_space_name,v_shelter
    from public.accommodation_spaces s
    left join public.shelters sh on sh.shelter_id=s.shelter_id
    where s.space_id=v_assignment.space_id;
  end if;
  v_duration:=case when v_stay.checked_in_at is null then null
    else greatest(0,extract(epoch from (v_stay.released_at-v_stay.checked_in_at))::bigint) end;

  insert into public.scansafe_stay_history(
    source_stay_id,operation_id,group_id,group_size,full_name,members,
    arrival_time,departure_time,duration_seconds,space_code,space_name,shelter_name,
    release_reason
  ) values(
    v_stay.stay_id,v_stay.operation_id,v_stay.group_id,v_stay.group_size,v_stay.full_name,v_stay.members,
    v_stay.checked_in_at,v_stay.released_at,v_duration,v_space_code,v_space_name,v_shelter,
    'Completed before readmission'
  ) on conflict(source_stay_id,departure_time) do nothing;

  -- Same active evacuation: reuse the current operation row while preserving the
  -- completed stay in scansafe_stay_history. A different active evacuation uses
  -- the installed operation readmission function.
  if v_stay.operation_id=v_operation then
    update public.scansafe_operation_stays
    set status='admitted',admitted_at=now(),checked_in_at=null,released_at=null,
        group_size=coalesce((select group_size from public.evacuee_groups where group_id=v_evacuee.group_id),v_stay.group_size),
        full_name=coalesce((select full_name from public.evacuees where group_id=v_evacuee.group_id order by evacuee_id limit 1),v_stay.full_name),
        members=public.scansafe_operations_members(v_evacuee.group_id)
    where stay_id=v_stay.stay_id;
    update public.evacuees set current_status='registered'
      where group_id=v_evacuee.group_id and approval_status='approved';
  else
    perform public.readmit_scansafe_group(v_evacuee.group_id,'12-hour cooldown completed; readmission confirmed at barcode scanner.');
  end if;

  perform public.log_scansafe_audit('readmission_confirmed','group',v_evacuee.group_id::text,
    jsonb_build_object('previous_operation_id',v_stay.operation_id,'current_operation_id',v_operation,
      'previous_departure_time',v_stay.released_at,'barcode_input',v_input));

  v_canonical:=v_barcode.barcode_value;
  v_result:=public.scansafe_readmission_scan_base(v_canonical);
  return v_result || jsonb_build_object(
    'readmission_confirmed',true,
    'previous_departure_time',v_stay.released_at,
    'message','Readmission confirmed. A new shelter stay has started and accommodation was assigned automatically.'
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.create_scansafe_relief_stock(p_shelter bigint, p_category text, p_item text, p_unit text, p_low numeric)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$select scansafe_private.create_relief_stock(p_shelter,p_category,p_item,p_unit,p_low)$function$;

CREATE OR REPLACE FUNCTION public.create_scansafe_shelter_incident(p_shelter bigint, p_category text, p_summary text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$select scansafe_private.create_shelter_incident(p_shelter,p_category,p_summary)$function$;

CREATE OR REPLACE FUNCTION public.current_user_role()
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select role from public.profiles where id = auth.uid() limit 1;
$function$;

CREATE OR REPLACE FUNCTION public.decide_scansafe_registration_v3(p_evacuee_id bigint, p_review_token text, p_action text, p_checks jsonb, p_issues text[], p_note text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select scansafe_private.verify_registration_decision(p_evacuee_id,p_review_token,p_action,p_checks,p_issues,p_note); $function$;

CREATE OR REPLACE FUNCTION public.designate_scansafe_support_contact(p_staff_id uuid, p_hours integer, p_reason text, p_expected_duty bigint)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$select scansafe_private.designate_support(p_staff_id,p_hours,p_reason,p_expected_duty)$function$;

CREATE OR REPLACE FUNCTION public.edit_scansafe_empty_space_capacity(p_space bigint, p_expected_capacity integer, p_capacity integer, p_reason text, p_confirmed boolean)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$select scansafe_private.edit_empty_space_capacity(p_space,p_expected_capacity,p_capacity,p_reason,p_confirmed)$function$;
