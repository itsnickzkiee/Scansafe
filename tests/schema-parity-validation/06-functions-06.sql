CREATE OR REPLACE FUNCTION public.scansafe_readmission_scan_base(p_barcode_value text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_input text := btrim(coalesce(p_barcode_value,''));
  v_canonical text;
  v_operation bigint;
  v_barcode_id bigint;
  v_evacuee_id bigint;
  v_group_id bigint;
  v_stay public.scansafe_operation_stays%rowtype;
  v_result jsonb;
  v_assignment jsonb;
  v_evacuee public.evacuees%rowtype;
  v_barcode public.barcodes%rowtype;
  v_duration bigint;
begin
  if auth.uid() is null or not coalesce(public.is_staff(),false) then
    raise exception using errcode='42501', message='Staff access is required';
  end if;

  if v_input='' then
    raise exception 'A barcode value is required';
  end if;

  v_operation := public.scansafe_operations_current();

  -- Resolve direct/current barcode first.
  select b.barcode_value,b.barcode_id,e.evacuee_id,e.group_id
    into v_canonical,v_barcode_id,v_evacuee_id,v_group_id
  from public.barcodes b
  join public.evacuees e on e.evacuee_id=b.evacuee_id
  where b.barcode_value=v_input
    and b.status='active'
    and e.approval_status='approved'
  limit 1;

  -- Resolve short-barcode alias when installed.
  if not found and to_regclass('public.scansafe_barcode_aliases') is not null then
    execute
      'select b.barcode_value,b.barcode_id,e.evacuee_id,e.group_id
         from public.scansafe_barcode_aliases a
         join public.barcodes b on b.barcode_id=a.barcode_id
         join public.evacuees e on e.evacuee_id=b.evacuee_id
        where a.barcode_value=$1
          and b.status=''active''
          and e.approval_status=''approved''
        limit 1'
    into v_canonical,v_barcode_id,v_evacuee_id,v_group_id
    using v_input;
  end if;

  -- Unknown/invalid values continue through the installed verifier so its
  -- normal invalid-barcode response remains intact.
  if v_group_id is null then
    return public.scansafe_ops_scan_base(v_input)
      || jsonb_build_object(
        'duplicate_scan',false,
        'scan_state','not_checked_in',
        'arrival_time',null,
        'departure_time',null
      );
  end if;

  -- Serialize all scans for the same registration group.
  perform 1
  from public.evacuee_groups
  where group_id=v_group_id
  for update;

  select *
    into v_stay
  from public.scansafe_operation_stays
  where operation_id=v_operation
    and group_id=v_group_id
  for update;

  -- If already assigned in this operation, DO NOT call the legacy scan base.
  -- That prevents duplicate verification/assignment/occupancy.
  if found and v_stay.status='assigned' and v_stay.checked_in_at is not null then
    select e.* into v_evacuee
    from public.evacuees e
    where e.evacuee_id=v_evacuee_id;

    select b.* into v_barcode
    from public.barcodes b
    where b.barcode_id=v_barcode_id;

    select jsonb_build_object(
      'assignment_id',a.assignment_id,
      'group_id',a.group_id,
      'space_id',s.space_id,
      'space_code',s.space_code,
      'space_name',coalesce(s.space_name,s.space_code),
      'shelter_name',sh.shelter_name,
      'capacity',s.capacity,
      'current_occupancy',s.current_occupancy,
      'available',greatest(0,s.capacity-s.current_occupancy),
      'assigned_at',a.assigned_at
    )
    into v_assignment
    from public.accommodation_assignments a
    join public.accommodation_spaces s on s.space_id=a.space_id
    left join public.shelters sh on sh.shelter_id=s.shelter_id
    where a.group_id=v_group_id
      and a.assignment_status='active'
      and a.operation_id=v_operation
    order by a.assigned_at desc,a.assignment_id desc
    limit 1;

    perform public.log_scansafe_audit(
      'duplicate_checkin_blocked',
      'group',
      v_group_id::text,
      jsonb_build_object(
        'operation_id',v_operation,
        'evacuee_id',v_evacuee_id,
        'arrival_time',v_stay.checked_in_at,
        'barcode_input',v_input
      )
    );

    return jsonb_build_object(
      'valid',true,
      'result','duplicate',
      'duplicate_scan',true,
      'scan_state','already_checked_in',
      'message','Already checked in. Duplicate scan blocked; no new assignment or occupancy was created.',
      'evacuee_id',v_evacuee.evacuee_id,
      'group_id',v_group_id,
      'full_name',v_evacuee.full_name,
      'age',v_evacuee.age,
      'gender',v_evacuee.gender,
      'group_size',coalesce((select group_size from public.evacuee_groups where group_id=v_group_id),1),
      'approval_status',v_evacuee.approval_status,
      'current_status',v_evacuee.current_status,
      'needs_summary',to_jsonb(v_evacuee)->>'needs_summary',
      'address',v_evacuee.address,
      'contact_number',v_evacuee.contact_number,
      'qr_value',v_barcode.barcode_value,
      'scanned_barcode_value',v_input,
      'assignment_state','already_assigned',
      'assignment_message','Existing accommodation retained. This barcode is check-in only once per evacuation.',
      'assignment',v_assignment,
      'space_code',v_assignment->>'space_code',
      'space_name',v_assignment->>'space_name',
      'shelter_name',v_assignment->>'shelter_name',
      'arrival_time',v_stay.checked_in_at,
      'departure_time',null,
      'stay_status','assigned',
      'operation_id',v_operation
    );
  end if;

  if found and v_stay.status='released' then
    v_duration := case
      when v_stay.checked_in_at is null then null
      else greatest(0,extract(epoch from (coalesce(v_stay.released_at,now())-v_stay.checked_in_at))::bigint)
    end;

    select e.* into v_evacuee
    from public.evacuees e
    where e.evacuee_id=v_evacuee_id;

    perform public.log_scansafe_audit(
      'released_barcode_scan_blocked',
      'group',
      v_group_id::text,
      jsonb_build_object(
        'operation_id',v_operation,
        'arrival_time',v_stay.checked_in_at,
        'departure_time',v_stay.released_at,
        'barcode_input',v_input
      )
    );

    return jsonb_build_object(
      'valid',true,
      'result','released',
      'duplicate_scan',true,
      'scan_state','released',
      'message','This shelter stay has already been released. A released stay cannot be checked in again automatically.',
      'evacuee_id',v_evacuee.evacuee_id,
      'group_id',v_group_id,
      'full_name',v_evacuee.full_name,
      'age',v_evacuee.age,
      'gender',v_evacuee.gender,
      'approval_status',v_evacuee.approval_status,
      'current_status','released',
      'scanned_barcode_value',v_input,
      'assignment_state','released',
      'assignment',null,
      'arrival_time',v_stay.checked_in_at,
      'departure_time',v_stay.released_at,
      'stay_duration_seconds',v_duration,
      'stay_status','released',
      'operation_id',v_operation
    );
  end if;

  -- First scan: use the installed secure scanner + GBEAA logic.
  v_result := public.scansafe_ops_scan_base(v_input);

  -- Read the operation stay created by the assignment trigger.
  if coalesce((v_result->>'valid')::boolean,false)
     and (v_result->>'group_id') is not null then
    select *
      into v_stay
    from public.scansafe_operation_stays
    where operation_id=v_operation
      and group_id=(v_result->>'group_id')::bigint
    limit 1;

    if found and v_stay.status='assigned' then
      update public.scansafe_operation_stays
      set checked_in_at=coalesce(checked_in_at,now())
      where stay_id=v_stay.stay_id
      returning * into v_stay;

      update public.evacuees
      set current_status='accommodated'
      where group_id=v_stay.group_id
        and approval_status='approved'
        and current_status<>'released';

      perform public.log_scansafe_audit(
        'evacuee_checked_in',
        'group',
        v_stay.group_id::text,
        jsonb_build_object(
          'operation_id',v_operation,
          'arrival_time',v_stay.checked_in_at,
          'assignment_state',v_result->>'assignment_state'
        )
      );

      v_result := v_result || jsonb_build_object(
        'duplicate_scan',false,
        'scan_state','checked_in',
        'arrival_time',v_stay.checked_in_at,
        'departure_time',null,
        'stay_status','assigned',
        'operation_id',v_operation,
        'current_status','accommodated'
      );
    else
      v_result := v_result || jsonb_build_object(
        'duplicate_scan',false,
        'scan_state','verified',
        'arrival_time',null,
        'departure_time',null,
        'operation_id',v_operation
      );
    end if;
  end if;

  return v_result;
end;
$function$;

CREATE OR REPLACE FUNCTION public.scansafe_readmission_staff_stay_base(p_group_id bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_row public.scansafe_operation_stays%rowtype;
  v_space text;
  v_shelter text;
  v_duration bigint;
begin
  if auth.uid() is null or not coalesce(public.is_staff(),false) then
    raise exception using errcode='42501',message='Staff access is required';
  end if;

  select st.*
    into v_row
  from public.scansafe_operation_stays st
  where st.group_id=p_group_id
  order by st.admitted_at desc,st.stay_id desc
  limit 1;

  if not found then
    return null;
  end if;

  select coalesce(s.space_name,s.space_code),sh.shelter_name
    into v_space,v_shelter
  from public.accommodation_assignments a
  join public.accommodation_spaces s on s.space_id=a.space_id
  left join public.shelters sh on sh.shelter_id=s.shelter_id
  where a.operation_id=v_row.operation_id
    and a.group_id=p_group_id
  order by a.assigned_at desc,a.assignment_id desc
  limit 1;

  v_duration := case
    when v_row.checked_in_at is null then null
    else greatest(
      0,
      extract(epoch from (coalesce(v_row.released_at,now())-v_row.checked_in_at))::bigint
    )
  end;

  return jsonb_build_object(
    'operation_id',v_row.operation_id,
    'group_id',p_group_id,
    'stay_status',v_row.status,
    'arrival_time',v_row.checked_in_at,
    'departure_time',v_row.released_at,
    'stay_duration_seconds',v_duration,
    'space_name',v_space,
    'shelter_name',v_shelter
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.scansafe_record_registration_approval()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
begin
  if new.approval_status='approved'
     and old.approval_status is distinct from 'approved' then
    insert into public.scansafe_registration_review_history(
      evacuee_id,action,actor_id,revision,snapshot
    )
    values(
      new.evacuee_id,'approved',new.approved_by,
      coalesce(new.registration_revision,1),
      public.scansafe_registration_snapshot(new.evacuee_id)
    );
  end if;
  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.scansafe_record_registration_submission()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_snapshot jsonb;
begin
  v_snapshot:=public.scansafe_registration_snapshot(new.evacuee_id);

  insert into public.scansafe_registration_review_history(
    evacuee_id,action,actor_id,revision,snapshot,created_at
  )
  values(
    new.evacuee_id,'submitted',new.auth_user_id,
    coalesce(new.registration_revision,1),v_snapshot,
    coalesce(new.registered_at,now())
  );

  insert into public.audit_events(
    event_type,actor_id,target_type,target_id,details,created_at
  )
  values(
    'registration_submitted',
    new.auth_user_id,
    'evacuee',
    new.evacuee_id::text,
    public.scansafe_registration_audit_details(new.evacuee_id),
    coalesce(new.registered_at,now())
  );

  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.scansafe_registration_audit_details(p_evacuee_id bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v jsonb:=public.scansafe_registration_snapshot(p_evacuee_id);
  v_id text:=coalesce(v->>'valid_id_number','');
begin
  if v_id<>'' then
    v:=v||jsonb_build_object(
      'valid_id_number',
      case when length(v_id)<=4 then repeat('*',length(v_id))
           else repeat('*',greatest(0,length(v_id)-4))||right(v_id,4) end
    );
  end if;
  return v;
end;
$function$;

CREATE OR REPLACE FUNCTION public.scansafe_registration_snapshot(p_evacuee_id bigint)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select coalesce(
    (
      select jsonb_build_object(
        'registration_code',e.registration_code,
        'full_name',e.full_name,
        'email',e.email,
        'age',e.age,
        'gender',e.gender,
        'group_size',e.group_size,
        'needs',coalesce(e.needs_summary,'None'),
        'contact_number',e.contact_number,
        'emergency_contact',e.emergency_contact,
        'address',e.address,
        'barangay',e.barangay,
        'city',e.city,
        'valid_id_type',e.valid_id_type,
        'valid_id_number',e.valid_id_number,
        'approval_status',e.approval_status,
        'current_status',e.current_status
      )
      from public.evacuees e
      where e.evacuee_id=p_evacuee_id
    ),
    '{}'::jsonb
  );
$function$;

CREATE OR REPLACE FUNCTION public.scansafe_repair_my_registration_link()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'auth'
AS $function$
declare
  v_uid uuid := auth.uid();
  v_email text;
  v_name text;
  v_role text;
  v_eid bigint;
  v_code text;
  v_has_id boolean := true;
  v_status text := 'linked';
begin
  if v_uid is null then raise exception using errcode='42501', message='Sign in to repair your ScanSafe registration'; end if;
  select lower(trim(u.email)), nullif(trim(coalesce(u.raw_user_meta_data->>'full_name','')),'')
    into v_email,v_name from auth.users u where u.id=v_uid;
  if v_email is null then raise exception 'Authenticated account email was not found'; end if;

  select p.role into v_role from public.profiles p where p.id=v_uid;
  if v_role is not null and v_role<>'evacuee' then
    raise exception using errcode='42501', message='Only evacuee accounts can repair an evacuee registration';
  end if;

  insert into public.profiles(id,full_name,role)
  values(v_uid,coalesce(v_name,split_part(v_email,'@',1)),'evacuee')
  on conflict(id) do update set full_name=case
    when public.profiles.role='evacuee' then coalesce(nullif(excluded.full_name,''),public.profiles.full_name)
    else public.profiles.full_name end;

  select e.evacuee_id,e.registration_code into v_eid,v_code
  from public.evacuees e where e.auth_user_id=v_uid
  order by e.evacuee_id desc limit 1;

  if not found then
    select e.evacuee_id,e.registration_code into v_eid,v_code
    from public.evacuees e
    where e.auth_user_id is null
      and lower(trim(coalesce(e.email,'')))=v_email
      and v_name is not null
      and lower(trim(coalesce(e.full_name,'')))=lower(v_name)
    order by e.evacuee_id desc limit 1 for update;

    if found then
      update public.evacuees set auth_user_id=v_uid
      where evacuee_id=v_eid and auth_user_id is null;
      v_status:='repaired';
    else
      if exists(select 1 from public.evacuees e
        where lower(trim(coalesce(e.email,'')))=v_email
          and e.auth_user_id is not null and e.auth_user_id<>v_uid) then
        raise exception using errcode='23505', message='This registration email is already linked to another ScanSafe account';
      end if;
      return jsonb_build_object('status','completion_required','evacuee_id',null,'registration_code',null,'needs_registration_id',true);
    end if;
  end if;

  if to_regclass('public.scansafe_account_media') is not null then
    execute 'select exists(select 1 from public.scansafe_account_media where owner_id=$1 and evacuee_id=$2 and kind=''valid-id'')'
      into v_has_id using v_uid,v_eid;
  end if;

  return jsonb_build_object('status',v_status,'evacuee_id',v_eid,'registration_code',v_code,'needs_registration_id',not coalesce(v_has_id,false));
end;
$function$;

CREATE OR REPLACE FUNCTION public.scansafe_scan_and_assign_canonical(p_barcode_value text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_value text := btrim(coalesce(p_barcode_value, ''));
  v_evacuee_id bigint;
  v_group_id bigint;
  v_barcode_id bigint;
  v_evacuee public.evacuees%rowtype;
  v_barcode public.barcodes%rowtype;
  v_verified jsonb;
  v_details jsonb;
  v_assignment jsonb := null;
  v_state text := 'not_eligible';
  v_message text;
  v_group_size integer;
  v_current_status text;
begin
  if auth.uid() is null or not coalesce(public.is_staff(), false) then
    raise exception using errcode = '42501', message = 'Staff access is required';
  end if;

  select e.evacuee_id, e.group_id, b.barcode_id
    into v_evacuee_id, v_group_id, v_barcode_id
  from public.barcodes b
  join public.evacuees e on e.evacuee_id = b.evacuee_id
  where b.barcode_value = v_value limit 1;

  -- Group -> evacuee -> barcode is the same order used by assignment/approval.
  -- A scan cannot allocate with an approval or barcode revoked midway through.
  if found then
    if v_group_id is not null then
      select g.group_size into v_group_size
      from public.evacuee_groups g where g.group_id = v_group_id for update;
    end if;
    select e.* into v_evacuee from public.evacuees e
    where e.evacuee_id = v_evacuee_id for update;
    select b.* into v_barcode from public.barcodes b
    where b.barcode_id = v_barcode_id for update;
    if v_evacuee.evacuee_id is null or v_barcode.barcode_id is null
       or v_evacuee.group_id is distinct from v_group_id
       or v_barcode.evacuee_id is distinct from v_evacuee_id
       or v_barcode.barcode_value is distinct from v_value then
      raise exception using errcode = '40001', message = 'The registration changed. Scan the barcode again.';
    end if;
  end if;

  -- Reuse the existing verification/logging rules; do not approve registrations.
  v_verified := public.verify_qr_code(v_value);
  if coalesce((v_verified ->> 'valid')::boolean, false) = false then
    return v_verified || jsonb_build_object('group_id', v_group_id,
      'assignment_state', 'not_eligible', 'assignment', null,
      'assignment_message', 'A valid, active, approved barcode is required before assignment.');
  end if;
  if v_evacuee.evacuee_id is null then
    raise exception 'The verified barcode has no linked evacuee record';
  end if;
  -- Do not trust a legacy verifier that treats a NULL status as approved/active.
  -- Raising rolls back its scan log/status update as well as blocking allocation.
  if v_barcode.status is distinct from 'active'
     or v_evacuee.approval_status is distinct from 'approved' then
    raise exception 'The barcode or registration status is incomplete. An administrator must review this record.';
  end if;

  v_details := to_jsonb(v_evacuee);
  v_verified := v_verified || jsonb_build_object(
    'group_id', v_group_id, 'group_size', coalesce(v_group_size, v_evacuee.group_size, 1),
    'needs_summary', v_details ->> 'needs_summary', 'address', v_details ->> 'address',
    'contact_number', coalesce(v_details ->> 'contact_number', v_details ->> 'phone'));

  if v_group_id is null or coalesce(v_group_size, 0) < 1 then
    v_message := 'This registration has no valid group. An administrator must repair its group details.';
  elsif v_evacuee.current_status = 'released' then
    v_message := 'This evacuee has been released. Staff must review the record before assigning again.';
  else
    -- Serialize repeat scans using the group lock. Lock an existing assignment
    -- too so a concurrent transfer/release cannot return an obsolete location.
    perform 1 from public.accommodation_assignments a
    where a.group_id = v_group_id and a.assignment_status = 'active'
    order by a.assigned_at desc nulls last, a.assignment_id desc
    limit 1 for update of a;
    if found then
      v_state := 'already_assigned';
      v_message := 'This group is already assigned. Its current space has been kept.';
    else
      begin
        perform public.assign_group_gbeaa(v_group_id);
        v_state := 'assigned';
        v_message := 'GBEAA assigned an available space. Check-in is still pending.';
      exception when sqlstate 'P5501' then
        v_state := 'unavailable';
        get stacked diagnostics v_message = message_text;
      end;
    end if;

    if v_state in ('assigned', 'already_assigned') then
      select jsonb_build_object(
        'assignment_id', a.assignment_id, 'group_id', a.group_id, 'group_size', v_group_size,
        'space_id', s.space_id, 'space_code', s.space_code,
        'space_name', coalesce(s.space_name, s.space_code), 'space_type', s.space_type,
        'shelter_name', sh.shelter_name, 'capacity', s.capacity,
        'current_occupancy', coalesce(s.current_occupancy, 0),
        'available', greatest(0, s.capacity - coalesce(s.current_occupancy, 0)),
        'assigned_at', a.assigned_at
      ) into v_assignment
      from public.accommodation_assignments a
      join public.accommodation_spaces s on s.space_id = a.space_id
      left join public.shelters sh on sh.shelter_id = s.shelter_id
      where a.group_id = v_group_id and a.assignment_status = 'active'
      order by a.assigned_at desc nulls last, a.assignment_id desc limit 1;
      if v_assignment is null then raise exception 'The accommodation assignment could not be read'; end if;
    end if;
  end if;

  select e.current_status into v_current_status
  from public.evacuees e where e.evacuee_id = v_evacuee_id;

  return v_verified || jsonb_build_object('assignment_state', v_state,
    'assignment_message', v_message, 'assignment', v_assignment,
    'space_code', v_assignment ->> 'space_code', 'space_name', v_assignment ->> 'space_name',
    'shelter_name', v_assignment ->> 'shelter_name', 'current_status', v_current_status);
end;
$function$;

CREATE OR REPLACE FUNCTION public.schedule_scansafe_personnel_duty(p_staff uuid, p_shelter bigint, p_duty text, p_start timestamp with time zone, p_end timestamp with time zone, p_reason text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$select scansafe_private.schedule_personnel_duty(p_staff,p_shelter,p_duty,p_start,p_end,p_reason)$function$;

CREATE OR REPLACE FUNCTION public.send_message_to_scansafe_admin(p_message text)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare d jsonb; c jsonb;
begin
 c:=scansafe_private.support_contact_packet()->'contact';
 d:=scansafe_private.send_support_message((c->>'user_id')::uuid,p_message,gen_random_uuid());
 return (d->>'message_id')::bigint;
end$function$;

CREATE OR REPLACE FUNCTION public.send_scansafe_announcement(p_title text, p_message text, p_audience text DEFAULT 'evacuees'::text, p_level text DEFAULT 'info'::text, p_category text DEFAULT 'announcement'::text)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare nid bigint; t text:=btrim(coalesce(p_title,'')); m text:=btrim(coalesce(p_message,''));
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Authorized staff required';end if;
 if length(t) not between 1 and 100 or length(m) not between 1 and 1500 or p_audience is null or p_audience not in ('all','evacuees','staff') or p_level is null or p_level not in ('info','warning','urgent') or p_category is null or p_category not in ('announcement','emergency','accommodation','system') or (p_category='emergency' and p_level<>'urgent') then raise exception using errcode='22023',message='Invalid announcement title, body, audience or severity';end if;
 insert into public.notifications(created_by,recipient_id,title,message,notification_level,status,audience,category) values(auth.uid(),null,t,m,p_level,'active',p_audience,p_category) returning notification_id into nid;
 insert into scansafe_private.announcement_publications(notification_id,requires_ack) values(nid,p_level='urgent');
 insert into scansafe_private.announcement_recipients(notification_id,user_id)
 select nid,p.id from public.profiles p where p.role in ('admin','staff','evacuee') and (p_audience='all' or p_audience='evacuees' and p.role='evacuee' or p_audience='staff' and p.role in ('admin','staff'));
 perform public.log_scansafe_audit('announcement_published','notification',nid::text,jsonb_build_object('audience',p_audience,'severity',p_level,'requires_ack',p_level='urgent'));
 return nid;
end$function$;

CREATE OR REPLACE FUNCTION public.send_scansafe_support_message(p_receiver uuid, p_message text, p_token uuid)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$select scansafe_private.send_support_message(p_receiver,p_message,p_token)$function$;

CREATE OR REPLACE FUNCTION public.set_scansafe_sms_preference(p_enabled boolean, p_confirmed boolean)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$select scansafe_private.set_sms_preference(p_enabled,p_confirmed)$function$;

CREATE OR REPLACE FUNCTION public.staff_send_scansafe_message(p_receiver uuid, p_message text)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  mid bigint;
begin
  if not public.is_staff() then
    raise exception 'Only authorized staff may send this message';
  end if;

  if trim(coalesce(p_message,''))='' then
    raise exception 'Message cannot be empty';
  end if;

  if not exists (
    select 1 from public.profiles
    where id=p_receiver and role='evacuee'
  ) then
    raise exception 'Evacuee account not found';
  end if;

  insert into public.messages(sender_id,receiver_id,message_text,sent_at)
  values(auth.uid(),p_receiver,trim(p_message),now())
  returning message_id into mid;

  return mid;
end;
$function$;

CREATE OR REPLACE FUNCTION public.staff_send_scansafe_message_v2(p_receiver uuid, p_message text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_message_id bigint;
  v_sent_at timestamptz;
  v_receiver_name text;
begin
  if auth.uid() is null or not coalesce(public.is_staff(),false) then
    raise exception using errcode='42501',message='Only authorized staff may send this message';
  end if;
  if p_receiver is null then raise exception 'Select an evacuee first'; end if;
  if btrim(coalesce(p_message,''))='' then raise exception 'Message cannot be empty'; end if;

  select p.full_name into v_receiver_name
  from public.profiles p
  where p.id=p_receiver and p.role='evacuee';

  if v_receiver_name is null then raise exception 'Evacuee account not found'; end if;

  insert into public.messages(sender_id,receiver_id,message_text,sent_at)
  values(auth.uid(),p_receiver,btrim(p_message),now())
  returning message_id,sent_at into v_message_id,v_sent_at;

  return jsonb_build_object(
    'message_id',v_message_id,
    'receiver_id',p_receiver,
    'receiver_name',v_receiver_name,
    'sent_at',v_sent_at
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.start_scansafe_operation(p_name text, p_client_token uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v_operation public.scansafe_operations%rowtype; v_name text:=btrim(coalesce(p_name,'')); v_reconciled integer;
begin
  perform public.scansafe_operations_admin();
  if length(v_name) not between 1 and 120 or p_client_token is null then raise exception 'An operation name (1-120 characters) and retry token are required'; end if;
  perform pg_advisory_xact_lock(1363433499::bigint);
  select * into v_operation from public.scansafe_operations where start_token=p_client_token;
  if found then
    if v_operation.opened_by is distinct from auth.uid() or v_operation.name<>v_name then raise exception 'This retry token belongs to another operation'; end if;
    return to_jsonb(v_operation)-'start_token'-'close_revision';
  end if;
  if exists(select 1 from public.scansafe_operations where status='active') then raise exception 'Close the current evacuation operation before starting another'; end if;
  if exists(select 1 from public.accommodation_assignments where assignment_status='active') then raise exception 'There are unclosed active assignments. Review the existing operation first'; end if;
  v_reconciled:=public.scansafe_operations_recalculate();
  insert into public.scansafe_operations(name,opened_by,start_token) values(v_name,auth.uid(),p_client_token) returning * into v_operation;
  perform public.log_scansafe_audit('evacuation_started','operation',v_operation.operation_id::text,jsonb_build_object('name',v_name,'spaces_reconciled',v_reconciled));
  return to_jsonb(v_operation)-'start_token'-'close_revision';
end;
$function$;

CREATE OR REPLACE FUNCTION public.submit_public_registration(p_full_name text, p_email text, p_age integer, p_gender text, p_group_size integer, p_needs text, p_address text, p_barangay text, p_city text, p_valid_id_type text, p_valid_id_number text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  gid bigint;
  eid bigint;
  req text;
begin
  if trim(coalesce(p_full_name,'')) = '' then raise exception 'Full name is required'; end if;
  if trim(coalesce(p_email,'')) = '' then raise exception 'Email is required'; end if;
  if coalesce(p_group_size,0) < 1 then raise exception 'Group size must be at least 1'; end if;

  req := 'REQ-' || upper(substr(replace(gen_random_uuid()::text,'-',''),1,8));

  insert into public.evacuee_groups(group_name,group_size)
  values (p_full_name || ' Group', p_group_size)
  returning group_id into gid;

  insert into public.evacuees(
    group_id, registration_code, full_name, email, age, gender,
    group_size, needs_summary, address, barangay, city,
    valid_id_type, valid_id_number, approval_status, current_status
  ) values (
    gid, req, p_full_name, lower(trim(p_email)), p_age, p_gender,
    p_group_size, nullif(trim(coalesce(p_needs,'')),''), p_address, p_barangay, p_city,
    p_valid_id_type, p_valid_id_number, 'pending', 'registered'
  ) returning evacuee_id into eid;

  if nullif(trim(coalesce(p_needs,'')),'') is not null and lower(trim(p_needs)) <> 'none' then
    insert into public.evacuee_needs(evacuee_id,need_type,description,priority_level,status)
    values (eid,'Reported Need',p_needs,'medium','pending');
  end if;

  return req;
end;
$function$;

CREATE OR REPLACE FUNCTION public.submit_public_registration_account(p_auth_user_id uuid, p_full_name text, p_email text, p_age integer, p_gender text, p_group_size integer, p_needs text, p_address text, p_barangay text, p_city text, p_valid_id_type text, p_valid_id_number text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
declare
  gid bigint;
  eid bigint;
  req text;
  auth_email text;
  auth_created_at timestamptz;
begin
  if p_auth_user_id is null then raise exception 'Auth user is required'; end if;
  if trim(coalesce(p_full_name,'')) = '' then raise exception 'Full name is required'; end if;
  if trim(coalesce(p_email,'')) = '' then raise exception 'Email is required'; end if;
  if coalesce(p_group_size,0) < 1 then raise exception 'Group size must be at least 1'; end if;

  select lower(email), created_at
    into auth_email, auth_created_at
  from auth.users
  where id = p_auth_user_id;

  if auth_email is null then raise exception 'Auth account not found'; end if;
  if auth_email <> lower(trim(p_email)) then raise exception 'Auth email does not match registration email'; end if;

  -- Public registration may link only a newly created account. This limits
  -- anonymous callers from attaching registrations to older accounts.
  if auth_created_at < now() - interval '15 minutes' then
    raise exception 'Registration link window expired. Please sign in and contact the administrator.';
  end if;

  if exists(select 1 from public.evacuees where auth_user_id=p_auth_user_id) then
    raise exception 'This account already has an evacuee registration';
  end if;

  if exists(select 1 from public.evacuees where lower(email)=lower(trim(p_email))) then
    raise exception 'This email already has an evacuee registration';
  end if;

  insert into public.profiles(id, full_name, role)
  values (p_auth_user_id, p_full_name, 'evacuee')
  on conflict (id) do update
     set full_name=excluded.full_name,
         role='evacuee';

  req := 'REQ-' || upper(substr(replace(gen_random_uuid()::text,'-',''),1,8));

  insert into public.evacuee_groups(group_name,group_size)
  values (p_full_name || ' Group', p_group_size)
  returning group_id into gid;

  insert into public.evacuees(
    auth_user_id, group_id, registration_code, full_name, email, age, gender,
    group_size, needs_summary, address, barangay, city,
    valid_id_type, valid_id_number, approval_status, current_status
  ) values (
    p_auth_user_id, gid, req, p_full_name, lower(trim(p_email)), p_age, p_gender,
    p_group_size, nullif(trim(coalesce(p_needs,'')),''), p_address, p_barangay, p_city,
    p_valid_id_type, p_valid_id_number, 'pending', 'registered'
  ) returning evacuee_id into eid;

  if nullif(trim(coalesce(p_needs,'')),'') is not null
     and lower(trim(p_needs)) <> 'none' then
    insert into public.evacuee_needs(evacuee_id,need_type,description,priority_level,status)
    values (eid,'Reported Need',p_needs,'medium','pending');
  end if;

  -- IMPORTANT: no barcode is inserted here.
  -- The existing approval trigger/RPC creates it only when approval_status
  -- changes from pending to approved.
  return req;
end;
$function$;

CREATE OR REPLACE FUNCTION public.submit_scansafe_household(p_expected_revision integer, p_members jsonb, p_contact jsonb)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select scansafe_private.submit_household(p_expected_revision,p_members,p_contact); $function$;

CREATE OR REPLACE FUNCTION public.submit_scansafe_need_request(p_items jsonb, p_notes text, p_priority text, p_client_token uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
begin
  perform pg_advisory_xact_lock_shared(1363433499::bigint);
  return public.scansafe_ops_submit_base(p_items,p_notes,p_priority,p_client_token);
end;
$function$;

CREATE OR REPLACE FUNCTION public.submit_scansafe_need_request_v2(p_items jsonb, p_notes text, p_priority text, p_client_token uuid, p_recipient_scope text, p_recipient_person_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$select scansafe_private.submit_need_recipient_locked(p_items,p_notes,p_priority,p_client_token,p_recipient_scope,p_recipient_person_id)$function$;

CREATE OR REPLACE FUNCTION public.sync_space_status()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
begin
  if new.current_occupancy >= new.capacity then
    new.status := 'full';
  elsif new.current_occupancy >= ceil(new.capacity * 0.8) then
    new.status := 'near_full';
  elsif new.status <> 'inactive' then
    new.status := 'available';
  end if;
  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.transfer_scansafe_household(p_group_id bigint, p_expected_assignment bigint, p_destination_id bigint, p_reason text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$select scansafe_private.transfer_household(p_group_id,p_expected_assignment,p_destination_id,p_reason)$function$;

CREATE OR REPLACE FUNCTION public.unarchive_scansafe_conversation(p_user_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_name text;
  v_deleted boolean:=false;
begin
  if auth.uid() is null or not coalesce(public.is_staff(),false) then
    raise exception using errcode='42501',message='Staff access is required';
  end if;

  select full_name into v_name from public.profiles where id=p_user_id;

  delete from public.scansafe_conversation_archives
  where evacuee_user_id=p_user_id;
  v_deleted:=found;

  if v_deleted then
    perform public.log_scansafe_audit(
      'conversation_unarchived','evacuee_account',p_user_id::text,
      jsonb_build_object('evacuee_name',coalesce(v_name,'Evacuee'))
    );
  end if;

  return jsonb_build_object('unarchived',v_deleted,'user_id',p_user_id);
end;
$function$;

CREATE OR REPLACE FUNCTION public.update_scansafe_household_contact(p_revision integer, p_roster_revision integer, p_number text, p_confirmed boolean)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$select scansafe_private.update_household_contact(p_revision,p_roster_revision,p_number,p_confirmed)$function$;
