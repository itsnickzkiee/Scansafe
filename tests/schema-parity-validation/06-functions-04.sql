CREATE OR REPLACE FUNCTION public.readmit_scansafe_group(p_group_id bigint, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v_operation bigint; v_size integer; v_reason text:=btrim(coalesce(p_reason,''));
begin
  perform public.scansafe_operations_admin();
  if length(v_reason) not between 1 and 1000 then raise exception 'A readmission reason is required (1-1000 characters)'; end if;
  v_operation:=public.scansafe_operations_current();
  select group_size into v_size from public.evacuee_groups where group_id=p_group_id for update;
  if not found or coalesce(v_size,0)<1 then raise exception 'A valid group is required'; end if;
  if exists(select 1 from public.scansafe_operation_stays where operation_id=v_operation and group_id=p_group_id) then
    raise exception 'This group has already been admitted or released in this operation';
  end if;
  if not exists(select 1 from public.scansafe_operation_stays st join public.scansafe_operations o on o.operation_id=st.operation_id
    where st.group_id=p_group_id and o.status='closed') then raise exception 'This group has no previous closed evacuation stay'; end if;
  if not exists(select 1 from public.evacuees e join public.barcodes b on b.evacuee_id=e.evacuee_id
    where e.group_id=p_group_id and e.approval_status='approved' and e.current_status='released' and b.status='active') then
    raise exception 'A released approved registration with an active barcode is required';
  end if;
  if exists(select 1 from public.accommodation_assignments where group_id=p_group_id and assignment_status='active') then
    raise exception 'This group already has an active assignment';
  end if;
  insert into public.scansafe_operation_stays(operation_id,group_id,group_size,full_name,members,status)
    values(v_operation,p_group_id,v_size,
      coalesce((select full_name from public.evacuees where group_id=p_group_id order by evacuee_id limit 1),'Evacuee group'),
      public.scansafe_operations_members(p_group_id),'admitted');
  update public.evacuees set current_status='registered' where group_id=p_group_id and approval_status='approved' and current_status='released';
  perform public.log_scansafe_audit('evacuation_group_readmitted','group',p_group_id::text,
    jsonb_build_object('operation_id',v_operation,'reason',v_reason,'group_size',v_size));
  return jsonb_build_object('readmitted',true,'group_id',p_group_id,'operation_id',v_operation);
end;
$function$;

CREATE OR REPLACE FUNCTION public.readmit_scansafe_verified_household(p_barcode_value text, p_review_token text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$select scansafe_private.readmit_verified_household(p_barcode_value,p_review_token)$function$;

CREATE OR REPLACE FUNCTION public.reconcile_scansafe_occupancy()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v_changed integer;
begin
  perform public.scansafe_operations_admin();
  perform pg_advisory_xact_lock(1363433499::bigint);
  v_changed:=public.scansafe_operations_recalculate();
  perform public.log_scansafe_audit('occupancy_reconciled','system','accommodation_spaces',jsonb_build_object('spaces_updated',v_changed));
  return jsonb_build_object('reconciled',true,'spaces_updated',v_changed,'reconciled_at',now());
end;
$function$;

CREATE OR REPLACE FUNCTION public.record_scansafe_household_attendance(p_barcode_value text, p_review_token text, p_person_ids uuid[], p_action text, p_reason text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$select scansafe_private.record_household_attendance(p_barcode_value,p_review_token,p_person_ids,p_action,p_reason)$function$;

CREATE OR REPLACE FUNCTION public.record_scansafe_need_fulfillment(p_request_id bigint, p_expected_version integer, p_item_id bigint, p_quantity numeric, p_note text, p_confirmed boolean)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$select scansafe_private.record_need_fulfillment(p_request_id,p_expected_version,p_item_id,p_quantity,p_note,p_confirmed)$function$;

CREATE OR REPLACE FUNCTION public.reject_evacuee_registration(p_evacuee_id bigint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
begin
  perform public.reject_evacuee_registration_v2(
    p_evacuee_id,array['other']::text[],'Registration requires correction.'
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.reject_evacuee_registration_v2(p_evacuee_id bigint, p_issues text[], p_note text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_uid uuid;
  v_name text;
  v_status text;
  v_issues text[];
  v_note text:=nullif(btrim(coalesce(p_note,'')),'');
  v_snapshot jsonb;
  v_message text;
begin
  if auth.uid() is null or not exists(
    select 1 from public.profiles p where p.id=auth.uid() and p.role='admin'
  ) then
    raise exception using errcode='42501',message='Administrator approval is required';
  end if;

  v_issues:=array(
    select distinct x
    from unnest(coalesce(p_issues,'{}'::text[])) x
    where x in ('invalid_id','id_unreadable','id_mismatch','missing_information','address_verification','other')
  );

  if coalesce(array_length(v_issues,1),0)=0 then
    raise exception 'Select at least one review issue before rejecting the registration';
  end if;

  select e.auth_user_id,e.full_name,e.approval_status
    into v_uid,v_name,v_status
  from public.evacuees e
  where e.evacuee_id=p_evacuee_id
  for update;

  if not found then raise exception 'Evacuee not found'; end if;
  if v_status='approved' then raise exception 'An approved registration cannot be rejected directly'; end if;
  if v_uid is null then raise exception 'This registration is not linked to an evacuee account'; end if;

  update public.evacuees
  set approval_status='rejected',
      approved_at=null,
      approved_by=null,
      review_issues=v_issues,
      review_note=v_note,
      rejected_at=now(),
      rejected_by=auth.uid(),
      resubmitted_at=null
  where evacuee_id=p_evacuee_id;

  v_snapshot:=public.scansafe_registration_snapshot(p_evacuee_id);

  insert into public.scansafe_registration_review_history(
    evacuee_id,action,actor_id,issues,note,revision,snapshot
  )
  select e.evacuee_id,'rejected',auth.uid(),v_issues,v_note,e.registration_revision,v_snapshot
  from public.evacuees e where e.evacuee_id=p_evacuee_id;

  v_message:='Your registration needs correction before it can be approved. Open Profile to review the requested changes and resubmit.';
  if v_note is not null then v_message:=v_message||' Admin note: '||v_note; end if;

  insert into public.notifications(
    created_by,recipient_id,title,message,notification_level,status,audience,category
  )
  values(
    auth.uid(),v_uid,
    'Registration Needs Correction',
    v_message,
    'warning','active','specific','system'
  );

  perform public.log_scansafe_audit(
    'registration_rejected','evacuee',p_evacuee_id::text,
    public.scansafe_registration_audit_details(p_evacuee_id)
      || jsonb_build_object('issues',to_jsonb(v_issues),'note',v_note)
  );

  return jsonb_build_object(
    'rejected',true,
    'evacuee_id',p_evacuee_id,
    'full_name',v_name,
    'issues',to_jsonb(v_issues),
    'note',v_note
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.release_group_assignment(p_group_id bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
begin
  return public.release_scansafe_group(
    p_group_id,
    'Released by authorized shelter staff.'
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.release_scansafe_group(p_group_id bigint, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_result jsonb;
  v_stay public.scansafe_operation_stays%rowtype;
  v_assignment public.accommodation_assignments%rowtype;
  v_duration bigint;
  v_space_code text;
  v_space_name text;
  v_shelter text;
begin
  v_result:=public.scansafe_readmission_release_base(p_group_id,p_reason);

  select * into v_stay from public.scansafe_operation_stays
  where group_id=p_group_id and status='released' and released_at is not null
  order by released_at desc,stay_id desc limit 1;
  if not found then return v_result; end if;

  select * into v_assignment from public.accommodation_assignments
  where operation_id=v_stay.operation_id and group_id=p_group_id
  order by coalesce(completed_at,assigned_at) desc,assignment_id desc limit 1;
  if found then
    select s.space_code,coalesce(s.space_name,s.space_code),sh.shelter_name
      into v_space_code,v_space_name,v_shelter
    from public.accommodation_spaces s left join public.shelters sh on sh.shelter_id=s.shelter_id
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
    v_stay.checked_in_at,v_stay.released_at,v_duration,v_space_code,v_space_name,v_shelter,btrim(coalesce(p_reason,''))
  ) on conflict(source_stay_id,departure_time) do update
      set release_reason=excluded.release_reason,space_code=excluded.space_code,
          space_name=excluded.space_name,shelter_name=excluded.shelter_name,
          duration_seconds=excluded.duration_seconds;

  return coalesce(v_result,'{}'::jsonb) || jsonb_build_object(
    'cooldown_hours',12,
    'cooldown_until',v_stay.released_at+interval '12 hours',
    'readmission_ready',false,
    'cooldown_remaining_seconds',43200
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.release_scansafe_reviewed(p_group_id bigint, p_expected_assignment bigint, p_expected_operation bigint, p_reason text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$select scansafe_private.release_reviewed(p_group_id,p_expected_assignment,p_expected_operation,p_reason)$function$;

CREATE OR REPLACE FUNCTION public.repair_my_evacuee_profile()
 RETURNS TABLE(id uuid, full_name text, role text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
declare
  v_uid uuid := auth.uid();
  v_name text;
begin
  if v_uid is null then
    return;
  end if;

  -- Existing profile: return it unchanged.
  if exists(select 1 from public.profiles p where p.id=v_uid) then
    return query
      select p.id,p.full_name,p.role
      from public.profiles p
      where p.id=v_uid
      limit 1;
    return;
  end if;

  -- Repair only a real linked evacuee registration.
  select e.full_name
    into v_name
  from public.evacuees e
  where e.auth_user_id=v_uid
  order by e.evacuee_id
  limit 1;

  if v_name is null then
    return;
  end if;

  insert into public.profiles(id,full_name,role)
  values(v_uid,v_name,'evacuee')
  on conflict(id) do nothing;

  return query
    select p.id,p.full_name,p.role
    from public.profiles p
    where p.id=v_uid
    limit 1;
end;
$function$;

CREATE OR REPLACE FUNCTION public.request_scansafe_household_correction(p_roster_revision integer, p_category text, p_reason text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$select scansafe_private.request_household_correction(p_roster_revision,p_category,p_reason)$function$;

CREATE OR REPLACE FUNCTION public.resubmit_my_registration_correction(p_full_name text, p_age integer, p_gender text, p_group_size integer, p_needs text, p_contact_number text, p_emergency_contact text, p_address text, p_barangay text, p_city text, p_valid_id_type text, p_valid_id_number text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_uid uuid:=auth.uid();
  v_e public.evacuees%rowtype;
  v_requires_id boolean:=false;
  v_id_uploaded_at timestamptz;
  v_snapshot jsonb;
begin
  if v_uid is null then
    raise exception using errcode='42501',message='Sign in before resubmitting your registration';
  end if;

  select e.* into v_e
  from public.evacuees e
  where e.auth_user_id=v_uid
  order by e.evacuee_id desc
  limit 1
  for update;

  if not found then raise exception 'Registration not found'; end if;
  if v_e.approval_status<>'rejected' then
    raise exception 'Corrections are available only when the registration was rejected for review';
  end if;

  if btrim(coalesce(p_full_name,''))='' then raise exception 'Full name is required'; end if;
  if p_age is null or p_age<1 or p_age>120 then raise exception 'Enter a valid age'; end if;
  if coalesce(p_group_size,0)<1 or p_group_size>50 then raise exception 'Group size must be between 1 and 50'; end if;
  if btrim(coalesce(p_address,''))='' or btrim(coalesce(p_barangay,''))='' or btrim(coalesce(p_city,''))='' then
    raise exception 'Complete address, barangay and city are required';
  end if;
  if btrim(coalesce(p_valid_id_type,''))='' or btrim(coalesce(p_valid_id_number,''))='' then
    raise exception 'Valid ID type and ID number are required';
  end if;

  v_requires_id:=coalesce(v_e.review_issues,'{}'::text[])
    && array['invalid_id','id_unreadable','id_mismatch']::text[];

  if v_requires_id then
    select m.uploaded_at into v_id_uploaded_at
    from public.scansafe_account_media m
    where m.owner_id=v_uid and m.evacuee_id=v_e.evacuee_id and m.kind='valid-id';

    if v_id_uploaded_at is null
       or v_e.rejected_at is null
       or v_id_uploaded_at<=v_e.rejected_at then
      raise exception 'Upload a new valid ID image before resubmitting this registration';
    end if;
  end if;

  update public.evacuees
  set full_name=btrim(p_full_name),
      age=p_age,
      gender=nullif(btrim(coalesce(p_gender,'')),''),
      group_size=p_group_size,
      needs_summary=coalesce(nullif(btrim(coalesce(p_needs,'')),''),'None'),
      contact_number=nullif(btrim(coalesce(p_contact_number,'')),''),
      emergency_contact=nullif(btrim(coalesce(p_emergency_contact,'')),''),
      address=btrim(p_address),
      barangay=btrim(p_barangay),
      city=btrim(p_city),
      valid_id_type=btrim(p_valid_id_type),
      valid_id_number=btrim(p_valid_id_number),
      approval_status='pending',
      approved_at=null,
      approved_by=null,
      resubmitted_at=now(),
      registration_revision=coalesce(registration_revision,1)+1,
      review_issues='{}'::text[],
      review_note=null,
      rejected_at=null,
      rejected_by=null
  where evacuee_id=v_e.evacuee_id;

  update public.profiles
  set full_name=btrim(p_full_name)
  where id=v_uid and role='evacuee';

  update public.evacuee_groups
  set group_name=btrim(p_full_name)||' Group',
      group_size=p_group_size
  where group_id=v_e.group_id;

  v_snapshot:=public.scansafe_registration_snapshot(v_e.evacuee_id);

  insert into public.scansafe_registration_review_history(
    evacuee_id,action,actor_id,revision,snapshot
  )
  select e.evacuee_id,'resubmitted',v_uid,e.registration_revision,v_snapshot
  from public.evacuees e where e.evacuee_id=v_e.evacuee_id;

  insert into public.notifications(
    created_by,recipient_id,title,message,notification_level,status,audience,category
  )
  values(
    v_uid,null,
    'Registration Resubmitted',
    btrim(p_full_name)||' corrected and resubmitted registration '
      ||coalesce(v_e.registration_code,'')||'. Open Registration Requests to review the updated information.',
    'info','active','staff','system'
  );

  perform public.log_scansafe_audit(
    'registration_resubmitted','evacuee',v_e.evacuee_id::text,
    public.scansafe_registration_audit_details(v_e.evacuee_id)
  );

  return jsonb_build_object(
    'resubmitted',true,
    'evacuee_id',v_e.evacuee_id,
    'approval_status','pending',
    'revision',(select e.registration_revision from public.evacuees e where e.evacuee_id=v_e.evacuee_id)
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.review_scansafe_need_priority(p_request_id bigint, p_expected_version integer, p_staff_priority text, p_reason text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$select scansafe_private.review_need_priority(p_request_id,p_expected_version,p_staff_priority,p_reason)$function$;

CREATE OR REPLACE FUNCTION public.save_scansafe_accommodation_plan(p_id bigint, p_version integer, p_kind text, p_parent bigint, p_shelter bigint, p_code text, p_name text, p_location text, p_capacity integer, p_type text, p_accessible boolean, p_reason text, p_archive boolean)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$select scansafe_private.save_accommodation_plan(p_id,p_version,p_kind,p_parent,p_shelter,p_code,p_name,p_location,p_capacity,p_type,p_accessible,p_reason,p_archive)$function$;

CREATE OR REPLACE FUNCTION public.save_scansafe_account_media(p_kind text, p_path text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_uid uuid:=auth.uid(); v_eid bigint; v_meta jsonb; v_type text; v_size bigint; v_previous text;
begin
  if v_uid is null or not exists(select 1 from public.profiles p where p.id=v_uid and p.role='evacuee') then
    raise exception using errcode='42501',message='An authenticated evacuee account is required to upload images';
  end if;
  if p_kind is null or p_kind not in ('profile','valid-id') or p_path is null
    or p_path !~ ('^'||v_uid::text||'/'||p_kind||'/[0-9a-fA-F-]{36}\.(jpg|png|webp)$') then
    raise exception using errcode='42501',message='The image path does not belong to your account';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('scansafe-media:'||v_uid::text||':'||p_kind,0));
  select e.evacuee_id into v_eid from public.evacuees e where e.auth_user_id=v_uid
    order by e.evacuee_id desc limit 1 for update;
  if not found then raise exception 'Complete your registration before uploading account images'; end if;
  select o.metadata into v_meta from storage.objects o
    where o.bucket_id='scansafe-account-media' and o.name=p_path for share;
  if not found then raise exception 'The image has not finished uploading. Try again'; end if;
  v_type:=lower(coalesce(v_meta->>'mimetype',''));
  if coalesce(v_meta->>'size','') !~ '^[0-9]+$' then raise exception 'The uploaded image size is invalid'; end if;
  v_size:=(v_meta->>'size')::bigint;
  if v_type not in ('image/jpeg','image/png','image/webp') or v_size not between 1 and 2097152
     or (v_type='image/jpeg' and p_path !~ '\.jpg$')
     or (v_type='image/png' and p_path !~ '\.png$')
     or (v_type='image/webp' and p_path !~ '\.webp$') then
    raise exception 'Upload a JPG, PNG or WebP image up to 2 MB';
  end if;
  select m.object_path into v_previous from public.scansafe_account_media m where m.owner_id=v_uid and m.kind=p_kind;
  insert into public.scansafe_account_media(owner_id,kind,evacuee_id,object_path,content_type,byte_size)
    values(v_uid,p_kind,v_eid,p_path,v_type,v_size)
  on conflict(owner_id,kind) do update set evacuee_id=excluded.evacuee_id,object_path=excluded.object_path,
    content_type=excluded.content_type,byte_size=excluded.byte_size,uploaded_at=now();
  perform public.log_scansafe_audit('account_image_uploaded','evacuee',v_eid::text,jsonb_build_object('kind',p_kind));
  return public.get_my_scansafe_media()||jsonb_build_object('previous_path',v_previous);
end;
$function$;

CREATE OR REPLACE FUNCTION public.save_scansafe_capacity_advisory(p_version integer, p_percent integer, p_reason text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$select scansafe_private.save_advisory(p_version,p_percent,p_reason)$function$;

CREATE OR REPLACE FUNCTION public.save_scansafe_split_proposal(p_group_id bigint, p_review_token text, p_placements jsonb, p_reason text, p_guardian_review boolean)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$select scansafe_private.save_split_proposal(p_group_id,p_review_token,p_placements,p_reason,p_guardian_review)$function$;

CREATE OR REPLACE FUNCTION public.scan_and_assign_evacuee(p_barcode_value text)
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
  v_history public.scansafe_stay_history%rowtype;
  v_remaining bigint;
  v_duration bigint;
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

  if v_barcode_id is not null then
    select * into v_barcode
    from public.barcodes
    where barcode_id=v_barcode_id;

    select * into v_evacuee
    from public.evacuees
    where evacuee_id=v_barcode.evacuee_id;
  end if;

  if found and lower(coalesce(v_evacuee.current_status,''))='released' then
    select * into v_stay
    from public.scansafe_operation_stays
    where group_id=v_evacuee.group_id and status='released' and released_at is not null
    order by released_at desc,stay_id desc
    limit 1;

    if found then
      v_remaining:=greatest(0,43200-extract(epoch from (now()-v_stay.released_at))::bigint);
      v_duration:=case when v_stay.checked_in_at is null then null
        else greatest(0,extract(epoch from (v_stay.released_at-v_stay.checked_in_at))::bigint) end;

      select * into v_history
      from public.scansafe_stay_history
      where group_id=v_evacuee.group_id
      order by departure_time desc,history_id desc
      limit 1;

      perform public.log_scansafe_audit(
        case when v_remaining=0 then 'readmission_ready_scan' else 'released_cooldown_scan' end,
        'group',v_evacuee.group_id::text,
        jsonb_build_object('evacuee_id',v_evacuee.evacuee_id,'barcode_input',v_input,
          'departure_time',v_stay.released_at,'cooldown_remaining_seconds',v_remaining)
      );

      return jsonb_build_object(
        'valid',true,
        'result',case when v_remaining=0 then 'ready_for_readmission' else 'recently_released' end,
        'duplicate_scan',true,
        'scan_state',case when v_remaining=0 then 'ready_for_readmission' else 'recently_released' end,
        'message',case when v_remaining=0
          then 'Previous shelter stay completed. Staff may confirm a new shelter stay.'
          else 'Previous shelter stay was released recently. Readmission becomes available after the 12-hour cooldown.' end,
        'evacuee_id',v_evacuee.evacuee_id,
        'group_id',v_evacuee.group_id,
        'full_name',v_evacuee.full_name,
        'age',v_evacuee.age,
        'gender',v_evacuee.gender,
        'group_size',coalesce(v_evacuee.group_size,1),
        'approval_status',v_evacuee.approval_status,
        'current_status',case when v_remaining=0 then 'ready_for_readmission' else 'released' end,
        'needs_summary',to_jsonb(v_evacuee)->>'needs_summary',
        'address',v_evacuee.address,
        'contact_number',v_evacuee.contact_number,
        'qr_value',v_barcode.barcode_value,
        'scanned_barcode_value',v_input,
        'assignment_state','released',
        'assignment',null,
        'arrival_time',v_stay.checked_in_at,
        'departure_time',v_stay.released_at,
        'stay_duration_seconds',v_duration,
        'stay_status','released',
        'readmission_ready',(v_remaining=0),
        'cooldown_hours',12,
        'cooldown_remaining_seconds',v_remaining,
        'cooldown_until',v_stay.released_at+interval '12 hours',
        'previous_space',coalesce(v_history.space_name,v_history.space_code),
        'operation_id',v_stay.operation_id
      );
    end if;
  end if;

  v_result:=public.scansafe_readmission_scan_base(v_input);
  if v_result ? 'assignment_message' then
    v_result:=jsonb_set(v_result,'{assignment_message}',
      to_jsonb(replace(coalesce(v_result->>'assignment_message',''),'GBEAA','Automatic accommodation assignment')),
      true);
  end if;
  return v_result;
end;
$function$;

CREATE OR REPLACE FUNCTION public.scansafe_admin_dashboard_snapshot()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
declare
  v_result jsonb;
begin
  if not public.is_staff() then
    raise exception 'Not authorized';
  end if;

  with
  evac as (
    select
      e.evacuee_id,
      e.auth_user_id,
      e.group_id,
      'REQ-' || lpad(e.evacuee_id::text,4,'0') as registration_code,
      e.full_name,
      u.email,
      e.age,
      e.gender,
      e.contact_number,
      e.address,
      e.accessibility_required,
      e.approval_status,
      e.current_status,
      e.registered_at,
      e.approved_at,
      coalesce(g.group_size,1) as group_size,
      coalesce(
        (
          select string_agg(
            coalesce(n.need_type,'') ||
            case when coalesce(n.description,'')<>'' then ': '||n.description else '' end,
            '; ' order by n.need_id
          )
          from public.evacuee_needs n
          where n.evacuee_id=e.evacuee_id
        ),
        'None'
      ) as needs_summary,
      (
        select b.barcode_value
        from public.barcodes b
        where b.evacuee_id=e.evacuee_id
          and b.status='active'
        order by b.generated_at desc
        limit 1
      ) as barcode_value,
      (
        select s.space_code
        from public.accommodation_assignments a
        join public.accommodation_spaces s on s.space_id=a.space_id
        where a.group_id=e.group_id
          and a.assignment_status='active'
        order by a.assigned_at desc
        limit 1
      ) as assigned_space_code,
      (
        select s.space_name
        from public.accommodation_assignments a
        join public.accommodation_spaces s on s.space_id=a.space_id
        where a.group_id=e.group_id
          and a.assignment_status='active'
        order by a.assigned_at desc
        limit 1
      ) as assigned_space_name
    from public.evacuees e
    left join auth.users u on u.id=e.auth_user_id
    left join public.evacuee_groups g on g.group_id=e.group_id
  ),
  space_stats as (
    select
      coalesce(sum(capacity) filter(where status<>'inactive'),0)::integer as total_capacity,
      coalesce(sum(current_occupancy) filter(where status<>'inactive'),0)::integer as current_occupancy,
      count(*) filter(
        where status<>'inactive'
          and is_primary=true
          and current_occupancy < capacity
      )::integer as available_primary_spaces
    from public.accommodation_spaces
  ),
  activity as (
    select * from (
      select
        e.registered_at as happened_at,
        'registration_submitted'::text as event_type,
        ('Registration submitted')::text as title,
        (e.full_name || ' registered as an evacuee.')::text as description,
        '+'::text as icon
      from public.evacuees e

      union all

      select
        e.approved_at,
        'evacuee_approved',
        'Registration approved',
        e.full_name || ' was approved and a barcode was issued.',
        '✓'
      from public.evacuees e
      where e.approved_at is not null
        and e.approval_status='approved'

      union all

      select
        a.assigned_at,
        'accommodation_assigned',
        'Accommodation assigned',
        coalesce(g.group_name,'Evacuee group') || ' assigned to ' || coalesce(s.space_name,s.space_code) || '.',
        coalesce(s.space_code,'A')
      from public.accommodation_assignments a
      join public.evacuee_groups g on g.group_id=a.group_id
      join public.accommodation_spaces s on s.space_id=a.space_id
      where a.assignment_status='active'

      union all

      select
        sl.scanned_at,
        'barcode_scanned',
        'Barcode scanned',
        coalesce(e.full_name,'Evacuee') || ' barcode verification: ' || sl.scan_result || '.',
        '▥'
      from public.scan_logs sl
      join public.barcodes b on b.barcode_id=sl.barcode_id
      join public.evacuees e on e.evacuee_id=b.evacuee_id
    ) x
    where happened_at is not null
    order by happened_at desc
    limit 10
  )
  select jsonb_build_object(
    'stats', jsonb_build_object(
      'pending_registrations', (select count(*) from evac where approval_status='pending'),
      'approved_evacuees', (select count(*) from evac where approval_status='approved'),
      'total_evacuees', (select count(*) from evac),
      'current_occupancy', ss.current_occupancy,
      'total_capacity', ss.total_capacity,
      'occupancy_percent',
        case
          when ss.total_capacity>0
          then round((ss.current_occupancy::numeric/ss.total_capacity::numeric)*100,1)
          else 0
        end,
      'available_spaces', ss.available_primary_spaces
    ),
    'evacuees', coalesce(
      (
        select jsonb_agg(to_jsonb(e) order by e.registered_at desc)
        from evac e
      ),
      '[]'::jsonb
    ),
    'spaces', coalesce(
      (
        select jsonb_agg(
          jsonb_build_object(
            'space_id',s.space_id,
            'space_code',s.space_code,
            'space_name',s.space_name,
            'space_type',s.space_type,
            'capacity',s.capacity,
            'current_occupancy',s.current_occupancy,
            'accessible',s.accessible,
            'is_primary',s.is_primary,
            'status',s.status,
            'shelter_id',s.shelter_id
          )
          order by s.is_primary desc,s.space_code
        )
        from public.accommodation_spaces s
        where s.status<>'inactive'
      ),
      '[]'::jsonb
    ),
    'activity', coalesce(
      (
        select jsonb_agg(
          jsonb_build_object(
            'event_type',a.event_type,
            'title',a.title,
            'description',a.description,
            'icon',a.icon,
            'created_at',a.happened_at
          )
          order by a.happened_at desc
        )
        from activity a
      ),
      '[]'::jsonb
    )
  )
  into v_result
  from space_stats ss;

  return v_result;
end;
$function$;

CREATE OR REPLACE FUNCTION public.scansafe_auto_unarchive_conversation()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_evacuee uuid;
  v_archived_at timestamptz;
begin
  select p.id into v_evacuee
  from public.profiles p
  where p.id in (new.sender_id,new.receiver_id)
    and p.role='evacuee'
  limit 1;

  if v_evacuee is null then return new; end if;

  delete from public.scansafe_conversation_archives
  where evacuee_user_id=v_evacuee
  returning archived_at into v_archived_at;

  if v_archived_at is not null then
    insert into public.audit_events(event_type,actor_id,target_type,target_id,details,created_at)
    values(
      'conversation_unarchived_new_message',
      new.sender_id,
      'evacuee_account',
      v_evacuee::text,
      jsonb_build_object('message_id',new.message_id,'previously_archived_at',v_archived_at),
      now()
    );
  end if;

  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.scansafe_can_access_account_media(p_path text, p_action text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v_uid uuid:=auth.uid(); v_own boolean;
begin
  if v_uid is null then return false; end if;
  v_own:=p_path ~ ('^'||v_uid::text||'/(profile|valid-id)/[0-9a-fA-F-]{36}\.(jpg|png|webp)$')
    and exists(select 1 from public.profiles p where p.id=v_uid and p.role='evacuee')
    and exists(select 1 from public.evacuees e where e.auth_user_id=v_uid);
  if p_action='insert' then return v_own; end if;
  if p_action='delete' then
    return v_own and not exists(select 1 from public.scansafe_account_media m where m.object_path=p_path);
  end if;
  if p_action='select' then
    return v_own or (coalesce(public.is_staff(),false)
      and exists(select 1 from public.scansafe_account_media m where m.object_path=p_path));
  end if;
  return false;
end;
$function$;

CREATE OR REPLACE FUNCTION public.scansafe_compact_active_barcode()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_original text := new.barcode_value;
  v_alias_owner bigint;
begin
  perform pg_advisory_xact_lock(1363433432);
  select a.barcode_id into v_alias_owner
  from public.scansafe_barcode_aliases a where a.barcode_value = new.barcode_value;
  if found and v_alias_owner is distinct from new.barcode_id then
    raise exception 'This barcode value is already reserved by another registration';
  end if;

  if new.status = 'active'
     and nullif(btrim(new.barcode_value), '') is not null
     and new.barcode_value !~ '^[0-9]{12}$'
     and exists (select 1 from public.evacuees e
       where e.evacuee_id = new.evacuee_id and e.approval_status = 'approved') then
    if exists (select 1 from public.barcodes b
      where b.barcode_value = v_original and b.barcode_id is distinct from new.barcode_id) then
      raise exception 'This barcode value already belongs to another registration';
    end if;
    new.barcode_value := public.scansafe_new_short_barcode();
    insert into public.scansafe_barcode_aliases(barcode_value, barcode_id)
    values (v_original, new.barcode_id)
    on conflict (barcode_value) do nothing;
  end if;
  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.scansafe_complete_my_registration(p_full_name text, p_email text, p_age integer, p_gender text, p_group_size integer, p_needs text, p_address text, p_barangay text, p_city text, p_valid_id_type text, p_valid_id_number text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid:=auth.uid(); v_email text; v_gid bigint; v_eid bigint; v_code text;
begin
 if uid is null then raise exception using errcode='42501',message='Sign in before completing registration'; end if;
 select lower(btrim(u.email)) into v_email from auth.users u where u.id=uid;
 if v_email is null or v_email is distinct from lower(btrim(p_email)) then raise exception using errcode='42501',message='Registration email must match the signed-in account'; end if;
 if not exists(select 1 from public.profiles p where p.id=uid and p.role='evacuee') then raise exception using errcode='42501',message='Evacuee account required'; end if;
 perform pg_advisory_xact_lock(hashtext(v_email));
 if exists(select 1 from public.evacuees e where e.auth_user_id=uid or lower(btrim(e.email))=v_email) then raise exception using errcode='23505',message='Existing registration found. Resume or request authorized correction.'; end if;
 v_code:='REQ-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,8));
 insert into public.evacuee_groups(group_name,group_size) values(btrim(p_full_name)||' Group',p_group_size) returning group_id into v_gid;
 insert into public.evacuees(auth_user_id,group_id,registration_code,full_name,email,age,gender,group_size,needs_summary,address,barangay,city,valid_id_type,valid_id_number,approval_status,current_status)
 values(uid,v_gid,v_code,btrim(p_full_name),v_email,p_age,btrim(p_gender),p_group_size,coalesce(nullif(btrim(p_needs),''),'None'),btrim(p_address),btrim(p_barangay),btrim(p_city),btrim(p_valid_id_type),btrim(p_valid_id_number),'pending','registered') returning evacuee_id into v_eid;
 update public.profiles set full_name=btrim(p_full_name) where id=uid and role='evacuee';
 if nullif(btrim(p_needs),'') is not null and lower(btrim(p_needs))<>'none' then
  insert into public.evacuee_needs(evacuee_id,need_type,description,priority_level,status) values(v_eid,'Reported Need',btrim(p_needs),'medium','pending');
 end if;
 return jsonb_build_object('status','created','evacuee_id',v_eid,'registration_code',v_code);
end $function$;

CREATE OR REPLACE FUNCTION public.scansafe_ensure_approved_barcode(p_evacuee_id bigint)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_approval text;
  v_barcode text;
  v_barcode_id bigint;
begin
  select e.approval_status into v_approval from public.evacuees e
  where e.evacuee_id = p_evacuee_id for update;
  if not found then raise exception 'Evacuee not found'; end if;
  if v_approval is distinct from 'approved' then
    raise exception 'An approved registration is required before barcode issuance';
  end if;

  select b.barcode_id, b.barcode_value into v_barcode_id, v_barcode
  from public.barcodes b where b.evacuee_id = p_evacuee_id and b.status = 'active'
  order by b.barcode_id limit 1 for update;
  if found then
    if nullif(btrim(v_barcode), '') is null then
      raise exception 'The existing active barcode has no value; an administrator must repair it';
    end if;
    if v_barcode !~ '^[0-9]{12}$' then
      update public.barcodes set barcode_value = barcode_value
      where barcode_id = v_barcode_id returning barcode_value into v_barcode;
    end if;
    return v_barcode;
  end if;
  if exists (select 1 from public.barcodes b where b.evacuee_id = p_evacuee_id) then
    raise exception 'The existing barcode is not active; an administrator must review it before approval';
  end if;

  insert into public.barcodes(evacuee_id, barcode_value, status)
  values (p_evacuee_id, public.scansafe_new_short_barcode(), 'active')
  returning barcode_value into v_barcode;
  return v_barcode;
end;
$function$;
