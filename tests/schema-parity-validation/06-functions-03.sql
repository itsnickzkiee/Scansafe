CREATE OR REPLACE FUNCTION public.get_scansafe_space_occupants()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_result jsonb;
begin
  if auth.uid() is null or not coalesce(public.is_staff(),false) then
    raise exception using errcode='42501',message='Staff access is required';
  end if;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'space_code',q.space_code,
        'space_name',q.space_name,
        'group_id',q.group_id,
        'evacuee_id',q.evacuee_id,
        'full_name',q.full_name,
        'group_size',q.group_size,
        'arrival_time',q.arrival_time,
        'current_status',q.current_status,
        'map_status',case when q.arrival_time is not null then 'checked_in' else 'assigned' end
      )
      order by q.space_code,q.full_name,q.group_id
    ),
    '[]'::jsonb
  )
  into v_result
  from (
    select
      s.space_code,
      coalesce(s.space_name,s.space_code) as space_name,
      a.group_id,
      e.evacuee_id,
      e.full_name,
      coalesce(g.group_size,a.occupant_count,1) as group_size,
      st.checked_in_at as arrival_time,
      e.current_status
    from public.accommodation_assignments a
    join public.accommodation_spaces s
      on s.space_id=a.space_id
    join public.evacuee_groups g
      on g.group_id=a.group_id
    join lateral(
      select ev.*
      from public.evacuees ev
      where ev.group_id=a.group_id
      order by ev.evacuee_id
      limit 1
    ) e on true
    left join lateral(
      select x.checked_in_at
      from public.scansafe_operation_stays x
      where x.group_id=a.group_id
        and x.status='assigned'
      order by coalesce(x.checked_in_at,x.admitted_at) desc,x.stay_id desc
      limit 1
    ) st on true
    where a.assignment_status='active'
  ) q;

  return v_result;
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_split_proposal_options(p_group_id bigint)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$select scansafe_private.split_proposal_packet(p_group_id)$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_staff_group_stay(p_group_id bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_current jsonb;
  v_previous jsonb;
  v_departure timestamptz;
  v_remaining bigint:=0;
  v_ready boolean:=false;
begin
  if auth.uid() is null or not coalesce(public.is_staff(),false) then
    raise exception using errcode='42501',message='Staff access is required';
  end if;
  v_current:=public.scansafe_readmission_staff_stay_base(p_group_id);
  select jsonb_build_object(
    'history_id',h.history_id,'operation_id',h.operation_id,'arrival_time',h.arrival_time,
    'departure_time',h.departure_time,'stay_duration_seconds',h.duration_seconds,
    'space_name',coalesce(h.space_name,h.space_code),'shelter_name',h.shelter_name,
    'release_reason',h.release_reason,'status','completed'
  ) into v_previous from public.scansafe_stay_history h
  where h.group_id=p_group_id order by h.departure_time desc,h.history_id desc limit 1;
  if v_current is not null and v_current->>'stay_status'='released' and v_current->>'departure_time' is not null then
    v_departure:=(v_current->>'departure_time')::timestamptz;
    v_remaining:=greatest(0,43200-extract(epoch from (now()-v_departure))::bigint);
    v_ready:=v_remaining=0;
  end if;
  return coalesce(v_current,'{}'::jsonb) || jsonb_build_object(
    'readmission_ready',v_ready,'cooldown_hours',12,'cooldown_remaining_seconds',v_remaining,
    'cooldown_until',case when v_departure is null then null else v_departure+interval '12 hours' end,
    'display_status',case when v_ready then 'ready_for_readmission'
      when v_current->>'stay_status'='released' then 'released_cooldown'
      when v_current->>'arrival_time' is not null then 'accommodated' else 'approved_ready' end,
    'previous_stay',v_previous
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_stay_history(p_limit integer DEFAULT 500)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v_result jsonb;
begin
  if auth.uid() is null or not coalesce(public.is_staff(),false) then
    raise exception using errcode='42501',message='Staff access is required';
  end if;

  select coalesce(jsonb_agg(to_jsonb(q) order by q.time_in desc,q.stay_id desc),'[]'::jsonb)
  into v_result
  from (
    select
      st.stay_id,
      st.operation_id,
      op.name as operation_name,
      st.group_id,
      st.full_name,
      st.group_size,
      st.status,
      st.admitted_at as time_in,
      st.released_at as departure_time,
      case when st.released_at is not null
        then extract(epoch from (st.released_at-st.admitted_at))::bigint
        else null end as duration_seconds,
      coalesce(a.space_snapshot->>'space_code',s.space_code) as space_code,
      coalesce(a.space_snapshot->>'space_name',s.space_name) as space_name,
      coalesce(a.space_snapshot->>'shelter_name',sh.shelter_name) as shelter_name,
      a.assignment_id,
      a.assigned_at,
      a.completed_at
    from public.scansafe_operation_stays st
    left join public.scansafe_operations op on op.operation_id=st.operation_id
    left join lateral (
      select aa.*
      from public.accommodation_assignments aa
      where aa.operation_id=st.operation_id and aa.group_id=st.group_id
      order by aa.assignment_id desc limit 1
    ) a on true
    left join public.accommodation_spaces s on s.space_id=a.space_id
    left join public.shelters sh on sh.shelter_id=s.shelter_id
    order by st.admitted_at desc
    limit greatest(1,least(coalesce(p_limit,500),2000))
  ) q;

  return v_result;
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_support_contact()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$select scansafe_private.support_contact_packet()$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_transfer_options(p_group_id bigint)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$select scansafe_private.transfer_options(p_group_id)$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_verified_members(p_evacuee_id bigint DEFAULT NULL::bigint)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$ select scansafe_private.read_verified_members(p_evacuee_id); $function$;

CREATE OR REPLACE FUNCTION public.get_staff_message_contacts()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  result jsonb;
begin
  if not public.is_staff() then
    raise exception 'Only authorized staff may access conversations';
  end if;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'user_id',q.user_id,
        'full_name',q.full_name,
        'last_message',q.last_message,
        'last_at',q.last_at,
        'unread_count',q.unread_count
      )
      order by q.last_at desc nulls last, q.full_name
    ),
    '[]'::jsonb
  )
  into result
  from (
    select
      p.id as user_id,
      p.full_name,
      lm.message_text as last_message,
      lm.sent_at as last_at,
      (
        select count(*)
        from public.messages um
        where um.sender_id=p.id
          and um.receiver_id=auth.uid()
          and um.read_at is null
      ) as unread_count
    from public.profiles p
    left join lateral (
      select m.message_text,m.sent_at
      from public.messages m
      where (
        m.sender_id=auth.uid() and m.receiver_id=p.id
      ) or (
        m.sender_id=p.id and m.receiver_id=auth.uid()
      )
      order by m.sent_at desc
      limit 1
    ) lm on true
    where p.role='evacuee'
    limit 100
  ) q;

  return result;
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_staff_message_contacts_v2()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_result jsonb;
begin
  if auth.uid() is null or not coalesce(public.is_staff(),false) then
    raise exception using errcode='42501',message='Only authorized staff may access conversations';
  end if;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'user_id',q.user_id,
        'evacuee_id',q.evacuee_id,
        'full_name',q.full_name,
        'last_message',q.last_message,
        'last_at',q.last_at,
        'unread_count',q.unread_count,
        'profile_path',q.profile_path,
        'profile_uploaded_at',q.profile_uploaded_at
      )
      order by q.last_at desc nulls last,q.full_name
    ),
    '[]'::jsonb
  )
  into v_result
  from (
    select
      p.id as user_id,
      e.evacuee_id,
      p.full_name,
      lm.message_text as last_message,
      lm.sent_at as last_at,
      (
        select count(*)
        from public.messages um
        where um.sender_id=p.id
          and um.receiver_id=auth.uid()
          and um.read_at is null
      ) as unread_count,
      media.object_path as profile_path,
      media.uploaded_at as profile_uploaded_at
    from public.profiles p
    left join lateral (
      select ev.evacuee_id
      from public.evacuees ev
      where ev.auth_user_id=p.id
      order by ev.evacuee_id desc
      limit 1
    ) e on true
    left join lateral (
      select m.message_text,m.sent_at
      from public.messages m
      where (m.sender_id=auth.uid() and m.receiver_id=p.id)
         or (m.sender_id=p.id and m.receiver_id=auth.uid())
      order by m.sent_at desc,m.message_id desc
      limit 1
    ) lm on true
    left join lateral (
      select am.object_path,am.uploaded_at
      from public.scansafe_account_media am
      where am.owner_id=p.id
        and am.kind='profile'
        and (e.evacuee_id is null or am.evacuee_id=e.evacuee_id)
      order by am.uploaded_at desc
      limit 1
    ) media on true
    where p.role='evacuee'
    order by lm.sent_at desc nulls last,p.full_name
    limit 100
  ) q;

  return v_result;
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_staff_message_contacts_v3()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v_result jsonb;
begin
  if auth.uid() is null or not coalesce(public.is_staff(),false) then
    raise exception using errcode='42501',message='Only authorized staff may access conversations';
  end if;

  select coalesce(jsonb_agg(to_jsonb(q) order by q.last_at desc nulls last,q.full_name),'[]'::jsonb)
  into v_result
  from (
    select
      p.id as user_id,
      e.evacuee_id,
      p.full_name,
      lm.message_text as last_message,
      lm.sent_at as last_at,
      (
        select count(*)
        from public.messages um
        where um.sender_id=p.id and um.receiver_id=auth.uid() and um.read_at is null
      ) as unread_count,
      media.object_path as profile_path,
      media.uploaded_at as profile_uploaded_at
    from public.profiles p
    left join lateral (
      select ev.evacuee_id
      from public.evacuees ev
      where ev.auth_user_id=p.id
      order by ev.evacuee_id desc limit 1
    ) e on true
    left join lateral (
      select m.message_text,m.sent_at
      from public.messages m
      where (m.sender_id=auth.uid() and m.receiver_id=p.id)
         or (m.sender_id=p.id and m.receiver_id=auth.uid())
      order by m.sent_at desc,m.message_id desc limit 1
    ) lm on true
    left join lateral (
      select am.object_path,am.uploaded_at
      from public.scansafe_account_media am
      where am.owner_id=p.id and am.kind='profile'
      order by am.uploaded_at desc limit 1
    ) media on true
    where p.role='evacuee'
      and not exists (
        select 1 from public.scansafe_conversation_archives a
        where a.evacuee_user_id=p.id
      )
    limit 100
  ) q;

  return v_result;
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_staff_message_contacts_v4()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v_result jsonb;
begin
  if auth.uid() is null or not coalesce(public.is_staff(),false) then
    raise exception using errcode='42501',message='Only authorized staff may access conversations';
  end if;

  select coalesce(jsonb_agg(to_jsonb(q) order by q.last_at desc nulls last,q.full_name),'[]'::jsonb)
  into v_result
  from (
    select
      p.id as user_id,
      e.evacuee_id,
      p.full_name,
      lm.message_text as last_message,
      lm.sent_at as last_at,
      (
        select count(*)
        from public.messages um
        where um.sender_id=p.id
          and um.receiver_id=auth.uid()
          and um.read_at is null
          and (clr.cleared_at is null or um.sent_at>clr.cleared_at)
      ) as unread_count,
      media.object_path as profile_path,
      media.uploaded_at as profile_uploaded_at,
      clr.cleared_at
    from public.profiles p
    left join lateral (
      select ev.evacuee_id
      from public.evacuees ev
      where ev.auth_user_id=p.id
      order by ev.evacuee_id desc limit 1
    ) e on true
    left join public.scansafe_conversation_clears clr
      on clr.evacuee_user_id=p.id
    left join lateral (
      select m.message_text,m.sent_at
      from public.messages m
      where ((m.sender_id=auth.uid() and m.receiver_id=p.id)
          or (m.sender_id=p.id and m.receiver_id=auth.uid()))
        and (clr.cleared_at is null or m.sent_at>clr.cleared_at)
      order by m.sent_at desc,m.message_id desc limit 1
    ) lm on true
    left join lateral (
      select am.object_path,am.uploaded_at
      from public.scansafe_account_media am
      where am.owner_id=p.id and am.kind='profile'
      order by am.uploaded_at desc limit 1
    ) media on true
    where p.role='evacuee'
      and not exists (
        select 1
        from public.scansafe_conversation_archives a
        where a.evacuee_user_id=p.id
      )
    limit 100
  ) q;

  return v_result;
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_staff_thread(p_user_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  result jsonb;
begin
  if not public.is_staff() then
    raise exception 'Only authorized staff may access conversations';
  end if;

  update public.messages
  set read_at=coalesce(read_at,now())
  where sender_id=p_user_id
    and receiver_id=auth.uid();

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'message_id',q.message_id,
        'sender_id',q.sender_id,
        'receiver_id',q.receiver_id,
        'message_text',q.message_text,
        'sent_at',q.sent_at,
        'read_at',q.read_at,
        'sender_name',q.sender_name
      )
      order by q.sent_at
    ),
    '[]'::jsonb
  )
  into result
  from (
    select m.*,coalesce(p.full_name,'ScanSafe User') as sender_name
    from public.messages m
    left join public.profiles p on p.id=m.sender_id
    where (
      m.sender_id=auth.uid() and m.receiver_id=p_user_id
    ) or (
      m.sender_id=p_user_id and m.receiver_id=auth.uid()
    )
  ) q;

  return result;
end;
$function$;

CREATE OR REPLACE FUNCTION public.handle_new_scansafe_auth_user()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
declare
  v_name text;
begin
  v_name := coalesce(
    nullif(trim(new.raw_user_meta_data ->> 'full_name'),''),
    nullif(split_part(coalesce(new.email,''),'@',1),''),
    'ScanSafe User'
  );

  insert into public.profiles(id, full_name, role)
  values(new.id, v_name, 'evacuee')
  on conflict(id) do nothing;

  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.is_staff()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce(public.current_user_role() in ('admin','staff'), false);
$function$;

CREATE OR REPLACE FUNCTION public.log_scansafe_audit(p_event_type text, p_target_type text, p_target_id text, p_details jsonb DEFAULT '{}'::jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
      begin
        insert into public.audit_events(
          event_type, actor_id, target_type, target_id, details
        )
        values (
          p_event_type, auth.uid(), p_target_type, p_target_id,
          coalesce(p_details, '{}'::jsonb)
        );
      end;
      $function$;

CREATE OR REPLACE FUNCTION public.log_scansafe_report_export(p_report_type text, p_format text)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  rid bigint;
  fmt text;
begin
  if not public.is_staff() then
    raise exception 'Only authorized staff may generate reports';
  end if;

  fmt:=lower(coalesce(p_format,'screen'));
  if fmt not in ('pdf','csv','screen') then
    fmt:='screen';
  end if;

  insert into public.report_exports(
    report_name,report_type,format,
    date_start,date_end,generated_by
  )
  values(
    coalesce(nullif(trim(p_report_type),''),'ScanSafe Report'),
    coalesce(nullif(trim(p_report_type),''),'Summary'),
    fmt,current_date-6,current_date,auth.uid()
  )
  returning report_id into rid;

  return rid;
end;
$function$;

CREATE OR REPLACE FUNCTION public.log_scansafe_report_export_v2(p_report_type text, p_format text, p_start date, p_end date, p_shelter text, p_snapshot boolean)
 RETURNS bigint
 LANGUAGE sql
 SET search_path TO ''
AS $function$select scansafe_private.log_report_filters(p_report_type,p_format,p_start,p_end,p_shelter,p_snapshot)$function$;

CREATE OR REPLACE FUNCTION public.lookup_scansafe_household_attendance(p_barcode_value text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$select scansafe_private.household_attendance_packet(p_barcode_value)$function$;

CREATE OR REPLACE FUNCTION public.lookup_scansafe_household_barcode(p_barcode_value text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$select scansafe_private.household_scan_packet(p_barcode_value)$function$;

CREATE OR REPLACE FUNCTION public.mark_scansafe_center_notification_read(p_notification_id bigint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_uid uuid := auth.uid();
  v_role text;
begin
  if v_uid is null then
    raise exception using errcode='42501',message='Sign in to read this notification';
  end if;
  select p.role into v_role from public.profiles p where p.id=v_uid;
  if v_role is null or v_role not in ('admin','staff','evacuee') then
    raise exception using errcode='42501',message='A ScanSafe account is required';
  end if;
  -- The same visibility rule is checked again when opening an item, so stale
  -- clients cannot mark a withdrawn alert or another account's private alert.
  perform n.notification_id from public.notifications n
  where n.notification_id=p_notification_id and n.status='active' and (
    n.recipient_id=v_uid
    or (n.recipient_id is null and (
      n.audience='all'
      or (n.audience='evacuees' and v_role='evacuee')
      or (n.audience='staff' and v_role in ('admin','staff'))
    ))
  ) for share;
  if not found then
    raise exception using errcode='42501',message='This notification is no longer available to your account';
  end if;
  insert into public.notification_reads(notification_id,user_id,read_at)
  values(p_notification_id,v_uid,now())
  on conflict(notification_id,user_id) do nothing;
end;
$function$;

CREATE OR REPLACE FUNCTION public.mark_scansafe_notification_read(p_notification_id bigint)
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$select public.mark_scansafe_center_notification_read(p_notification_id)$function$;

CREATE OR REPLACE FUNCTION public.move_scansafe_relief_stock(p_stock bigint, p_version integer, p_delta numeric, p_type text, p_reason text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$select scansafe_private.move_relief_stock(p_stock,p_version,p_delta,p_type,p_reason)$function$;

CREATE OR REPLACE FUNCTION public.notify_scansafe_approval()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if new.approval_status='approved'
     and old.approval_status is distinct from 'approved'
     and new.auth_user_id is not null then

    insert into public.notifications(
      created_by,recipient_id,title,message,notification_level,
      status,audience,category
    )
    values(
      new.approved_by,new.auth_user_id,
      'Registration Approved',
      'Your ScanSafe registration has been approved. Your QR code is now available in your account.',
      'info','active','specific','system'
    );
  end if;

  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.notify_scansafe_assignment()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  sname text;
begin
  if new.assignment_status='active' then
    select coalesce(space_name,space_code)
      into sname
    from public.accommodation_spaces
    where space_id=new.space_id;

    insert into public.notifications(
      created_by,recipient_id,title,message,notification_level,
      status,audience,category
    )
    select
      new.assigned_by,e.auth_user_id,
      'Accommodation Assignment',
      'Your group has been assigned to ' || coalesce(sname,'an accommodation space') || '.',
      'info','active','specific','accommodation'
    from public.evacuees e
    where e.group_id=new.group_id
      and e.auth_user_id is not null;
  end if;

  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.preview_close_scansafe_operation(p_operation_id bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v_operation public.scansafe_operations%rowtype;
begin
  perform public.scansafe_operations_admin();
  perform pg_advisory_xact_lock(1363433499::bigint);
  select * into v_operation from public.scansafe_operations where operation_id=p_operation_id and status='active';
  if not found then raise exception 'The active evacuation operation could not be found'; end if;
  return jsonb_build_object('operation_id',p_operation_id,'name',v_operation.name,
    'revision',public.scansafe_operations_revision(p_operation_id),'summary',public.scansafe_operations_summary(p_operation_id));
end;
$function$;
