CREATE OR REPLACE FUNCTION public.finish_scansafe_sms(p_id bigint, p_token uuid, p_status text, p_provider_id text)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$select scansafe_private.finish_sms(p_id,p_token,p_status,p_provider_id)$function$;

CREATE OR REPLACE FUNCTION public.gbeaa_current_recommendations()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  result jsonb;
begin
  if not public.is_staff() then
    raise exception 'Not authorized';
  end if;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'group_id',q.group_id,
        'group_name',q.group_name,
        'group_size',q.group_size,
        'recommendation',public.gbeaa_recommend_space(q.group_id)
      )
      order by q.group_id
    ),
    '[]'::jsonb
  )
  into result
  from (
    select distinct g.group_id,g.group_name,g.group_size
    from public.evacuee_groups g
    join public.evacuees e on e.group_id=g.group_id
    join public.barcodes b
      on b.evacuee_id=e.evacuee_id
     and b.status='active'
    where e.approval_status='approved'
      and not exists(
        select 1
        from public.accommodation_assignments a
        where a.group_id=g.group_id
          and a.assignment_status='active'
      )
  ) q;

  return result;
end;
$function$;

CREATE OR REPLACE FUNCTION public.gbeaa_recommend_space(p_group_id bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_group_size integer;
  v_needs_access boolean := false;
  v_space record;
  v_candidate_count integer := 0;
  v_primary_count integer := 0;
  v_overflow_count integer := 0;
  v_reason text;
begin
  if not public.is_staff() then
    raise exception 'Not authorized';
  end if;

  select g.group_size
    into v_group_size
  from public.evacuee_groups g
  where g.group_id=p_group_id;

  if not found then
    raise exception 'Evacuee group not found';
  end if;

  if exists(
    select 1
    from public.accommodation_assignments a
    where a.group_id=p_group_id
      and a.assignment_status='active'
  ) then
    return jsonb_build_object(
      'algorithm','GBEAA',
      'recommended',false,
      'group_id',p_group_id,
      'group_size',v_group_size,
      'reason','This group already has an active accommodation assignment.'
    );
  end if;

  if not exists(
    select 1
    from public.evacuees e
    join public.barcodes b
      on b.evacuee_id=e.evacuee_id
     and b.status='active'
    where e.group_id=p_group_id
      and e.approval_status='approved'
  ) then
    return jsonb_build_object(
      'algorithm','GBEAA',
      'recommended',false,
      'group_id',p_group_id,
      'group_size',v_group_size,
      'reason','Admin approval and an active QR are required before accommodation assignment.'
    );
  end if;

  if scansafe_private.group_suitability(p_group_id)->>'roster_state'='reconciliation_required' then return jsonb_build_object('algorithm','GBEAA','recommended',false,'group_id',p_group_id,'group_size',v_group_size,'reason','Verified household roster requires reconciliation before assignment.');end if;
  v_needs_access:=(scansafe_private.group_suitability(p_group_id)->>'requires_accessibility')::boolean;

  with candidates as (
    select
      s.space_id,
      s.space_code,
      s.space_name,
      s.space_type,
      s.capacity,
      coalesce(s.current_occupancy,0) as current_occupancy,
      s.accessible,
      s.is_primary,
      greatest(0,s.capacity-coalesce(s.current_occupancy,0)) as available_before,
      greatest(0,s.capacity-coalesce(s.current_occupancy,0)-v_group_size) as remaining_after,
      case
        when s.is_primary=true
         and s.space_type in ('hallway','corridor','other') then 0
        when s.is_primary=false
         and s.space_type='overflow_room' then 1
        else 9
      end as tier
    from public.accommodation_spaces s
    where s.status<>'inactive'
      and s.capacity-coalesce(s.current_occupancy,0) >= v_group_size
      and (
        (s.is_primary=true and s.space_type in ('hallway','corridor','other'))
        or
        (s.is_primary=false and s.space_type='overflow_room')
      )
      and (not v_needs_access or s.accessible=true)
  )
  select
    count(*)::integer,
    count(*) filter(where tier=0)::integer,
    count(*) filter(where tier=1)::integer
  into v_candidate_count,v_primary_count,v_overflow_count
  from candidates;

  select *
  into v_space
  from (
    select
      s.space_id,
      s.space_code,
      s.space_name,
      s.space_type,
      s.capacity,
      coalesce(s.current_occupancy,0) as current_occupancy,
      s.accessible,
      s.is_primary,
      s.capacity-coalesce(s.current_occupancy,0) as available_before,
      s.capacity-coalesce(s.current_occupancy,0)-v_group_size as remaining_after,
      case
        when s.is_primary=true
         and s.space_type in ('hallway','corridor','other') then 0
        when s.is_primary=false
         and s.space_type='overflow_room' then 1
        else 9
      end as tier
    from public.accommodation_spaces s
    where s.status<>'inactive'
      and s.capacity-coalesce(s.current_occupancy,0) >= v_group_size
      and (
        (s.is_primary=true and s.space_type in ('hallway','corridor','other'))
        or
        (s.is_primary=false and s.space_type='overflow_room')
      )
      and (not v_needs_access or s.accessible=true)
  ) ranked
  where ranked.tier in (0,1)
  order by
    ranked.tier asc,
    ranked.remaining_after asc,
    case
      when v_needs_access then 0
      when ranked.accessible then 1
      else 0
    end asc,
    ranked.current_occupancy desc,
    ranked.space_code asc, ranked.space_id asc
  limit 1;

  if not found then
    v_reason :=
      case
        when v_needs_access then
          'No active accessible accommodation space currently has enough capacity for the group.'
        else
          'No active primary or approved overflow accommodation space currently has enough capacity for the group.'
      end;

    return jsonb_build_object(
      'algorithm','GBEAA',
      'recommended',false,
      'group_id',p_group_id,
      'group_size',v_group_size,
      'requires_accessibility',v_needs_access,
      'candidate_count',v_candidate_count,
      'primary_candidate_count',v_primary_count,
      'overflow_candidate_count',v_overflow_count,
      'reason',v_reason
    );
  end if;

  if v_space.tier=0 then
    v_reason :=
      'Primary accommodation selected first. Among valid primary spaces, GBEAA chose the greedy best-fit option with the least unused capacity after placing the whole group.';
  else
    v_reason :=
      'No primary hallway/corridor/Main Lobby space could fit the whole group. GBEAA used the approved overflow-room tier and selected the greedy best-fit option.';
  end if;

  return jsonb_build_object(
    'algorithm','GBEAA',
    'rule','Primary-first + accessibility constraint + greedy best-fit',
    'recommended',true,
    'group_id',p_group_id,
    'group_size',v_group_size,
    'requires_accessibility',v_needs_access,
    'candidate_count',v_candidate_count,
    'primary_candidate_count',v_primary_count,
    'overflow_candidate_count',v_overflow_count,
    'space_id',v_space.space_id,
    'space_code',v_space.space_code,
    'space_name',coalesce(v_space.space_name,v_space.space_code),
    'space_type',v_space.space_type,
    'is_primary',v_space.is_primary,
    'overflow_used',(v_space.tier=1),
    'accessible',v_space.accessible,
    'capacity',v_space.capacity,
    'current_occupancy',v_space.current_occupancy,
    'available_before',v_space.available_before,
    'remaining_after',v_space.remaining_after,
    'reason',v_reason
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.generate_barcode_after_approval()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if new.approval_status = 'approved'
     and (tg_op = 'INSERT' or old.approval_status is distinct from 'approved') then
    new.approved_at := coalesce(new.approved_at, now());
    insert into public.barcodes (evacuee_id, barcode_value, status)
    values (new.evacuee_id, 'SS-' || upper(replace(gen_random_uuid()::text, '-', '')), 'active')
    on conflict (evacuee_id) do nothing;
  end if;
  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_my_admin_thread()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  result jsonb;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;

  update public.messages m
  set read_at=coalesce(m.read_at,now())
  where m.receiver_id=auth.uid()
    and exists(
      select 1 from public.profiles p
      where p.id=m.sender_id
        and p.role in ('admin','staff')
    );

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
    select
      m.*,
      coalesce(p.full_name,'ScanSafe User') as sender_name
    from public.messages m
    left join public.profiles p on p.id=m.sender_id
    where (
      m.sender_id=auth.uid()
      and exists(
        select 1 from public.profiles op
        where op.id=m.receiver_id
          and op.role in ('admin','staff')
      )
    ) or (
      m.receiver_id=auth.uid()
      and exists(
        select 1 from public.profiles op
        where op.id=m.sender_id
          and op.role in ('admin','staff')
      )
    )
  ) q;

  return result;
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_my_profile()
 RETURNS TABLE(id uuid, full_name text, role text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select p.id, p.full_name, p.role
  from public.profiles p
  where p.id = auth.uid()
  limit 1;
$function$;

CREATE OR REPLACE FUNCTION public.get_my_registration_correction()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_uid uuid:=auth.uid();
  v_e public.evacuees%rowtype;
  v_requires_id boolean:=false;
begin
  if v_uid is null then
    raise exception using errcode='42501',message='Sign in to view your registration review';
  end if;

  select e.* into v_e
  from public.evacuees e
  where e.auth_user_id=v_uid
  order by e.evacuee_id desc
  limit 1;

  if not found then return jsonb_build_object('registration',null); end if;

  v_requires_id:=coalesce(v_e.review_issues,'{}'::text[])
    && array['invalid_id','id_unreadable','id_mismatch']::text[];

  return jsonb_build_object(
    'registration',public.scansafe_registration_snapshot(v_e.evacuee_id),
    'evacuee_id',v_e.evacuee_id,
    'approval_status',v_e.approval_status,
    'issues',to_jsonb(coalesce(v_e.review_issues,'{}'::text[])),
    'note',v_e.review_note,
    'rejected_at',v_e.rejected_at,
    'revision',v_e.registration_revision,
    'requires_new_id',v_requires_id,
    'valid_id_uploaded_at',(
      select m.uploaded_at
      from public.scansafe_account_media m
      where m.owner_id=v_uid and m.evacuee_id=v_e.evacuee_id and m.kind='valid-id'
    )
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_my_scansafe_account()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_uid uuid := auth.uid();
  v_evacuee public.evacuees%rowtype;
  v_barcode public.barcodes%rowtype;
  v_assignment public.accommodation_assignments%rowtype;
  v_space public.accommodation_spaces%rowtype;
  v_shelter public.shelters%rowtype;
  v_barcode_json jsonb := null;
  v_assignment_json jsonb := null;
  v_space_json jsonb := null;
  v_shelter_json jsonb := null;
begin
  if v_uid is null then
    raise exception using errcode = '42501', message = 'Sign in to view your ScanSafe account';
  end if;

  select e.* into v_evacuee
  from public.evacuees e
  where e.auth_user_id = v_uid
  order by e.evacuee_id desc
  limit 1;

  if not found then
    return jsonb_build_object(
      'evacuee', null, 'barcode', null, 'assignment', null,
      'space', null, 'shelter', null
    );
  end if;

  if v_evacuee.approval_status = 'approved' then
    select b.* into v_barcode
    from public.barcodes b
    where b.evacuee_id = v_evacuee.evacuee_id
      and b.status = 'active'
    limit 1;
    if found then v_barcode_json := to_jsonb(v_barcode); end if;
  end if;

  if v_evacuee.group_id is not null then
    select a.* into v_assignment
    from public.accommodation_assignments a
    where a.group_id = v_evacuee.group_id
      and a.assignment_status = 'active'
    order by a.assigned_at desc nulls last
    limit 1;

    if found then
      v_assignment_json := to_jsonb(v_assignment);
      select sp.* into v_space
      from public.accommodation_spaces sp
      where sp.space_id = v_assignment.space_id;
      if found then
        v_space_json := to_jsonb(v_space);
        select sh.* into v_shelter
        from public.shelters sh
        where sh.shelter_id = v_space.shelter_id;
        if found then v_shelter_json := to_jsonb(v_shelter); end if;
      end if;
    end if;
  end if;

  return jsonb_build_object(
    'evacuee', to_jsonb(v_evacuee), 'barcode', v_barcode_json,
    'assignment', v_assignment_json, 'space', v_space_json,
    'shelter', v_shelter_json
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_my_scansafe_media()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v_uid uuid:=auth.uid(); v_eid bigint;
begin
  if v_uid is null then raise exception using errcode='42501',message='Sign in to view your account images'; end if;
  select e.evacuee_id into v_eid from public.evacuees e
    where e.auth_user_id=v_uid order by e.evacuee_id desc limit 1;
  return jsonb_build_object('owner_id',v_uid,'evacuee_id',v_eid,
    'profile_photo',(select jsonb_build_object('path',m.object_path,'content_type',m.content_type,
      'byte_size',m.byte_size,'uploaded_at',m.uploaded_at) from public.scansafe_account_media m
      where m.owner_id=v_uid and m.evacuee_id=v_eid and m.kind='profile'),
    'valid_id',(select jsonb_build_object('path',m.object_path,'content_type',m.content_type,
      'byte_size',m.byte_size,'uploaded_at',m.uploaded_at) from public.scansafe_account_media m
      where m.owner_id=v_uid and m.evacuee_id=v_eid and m.kind='valid-id'));
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_my_scansafe_message_contact()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
select nullif(scansafe_private.support_contact_packet()->'contact','null'::jsonb)
$function$;

CREATE OR REPLACE FUNCTION public.get_my_scansafe_notifications()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$select public.get_scansafe_notification_center()->'items'$function$;

CREATE OR REPLACE FUNCTION public.get_my_scansafe_stay()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'auth'
AS $function$
declare
  v_uid uuid:=auth.uid();
  v_group bigint;
  v_current jsonb;
  v_previous jsonb;
  v_departure timestamptz;
  v_remaining bigint:=0;
  v_ready boolean:=false;
begin
  if v_uid is null then raise exception using errcode='42501',message='Sign in to view your shelter stay'; end if;
  select group_id into v_group from public.evacuees where auth_user_id=v_uid order by evacuee_id desc limit 1;
  if v_group is null then return null; end if;

  v_current:=public.scansafe_readmission_my_stay_base();
  select jsonb_build_object(
    'history_id',h.history_id,'operation_id',h.operation_id,'arrival_time',h.arrival_time,
    'departure_time',h.departure_time,'stay_duration_seconds',h.duration_seconds,
    'space_name',coalesce(h.space_name,h.space_code),'shelter_name',h.shelter_name,
    'release_reason',h.release_reason,'status','completed'
  ) into v_previous
  from public.scansafe_stay_history h
  where h.group_id=v_group
  order by h.departure_time desc,h.history_id desc limit 1;

  if v_current is not null and v_current->>'stay_status'='released' and v_current->>'departure_time' is not null then
    v_departure:=(v_current->>'departure_time')::timestamptz;
    v_remaining:=greatest(0,43200-extract(epoch from (now()-v_departure))::bigint);
    v_ready:=v_remaining=0;
  end if;

  return coalesce(v_current,'{}'::jsonb) || jsonb_build_object(
    'readmission_ready',v_ready,
    'cooldown_hours',12,
    'cooldown_remaining_seconds',v_remaining,
    'cooldown_until',case when v_departure is null then null else v_departure+interval '12 hours' end,
    'display_status',case
      when v_ready then 'ready_for_readmission'
      when v_current->>'stay_status'='released' then 'released_cooldown'
      when v_current->>'arrival_time' is not null then 'accommodated'
      else 'approved_ready' end,
    'previous_stay',v_previous
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_recent_report_exports(p_limit integer DEFAULT 10)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  result jsonb;
begin
  if not public.is_staff() then
    raise exception 'Only authorized staff may view report history';
  end if;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'report_id',q.report_id,
        'report_name',q.report_name,
        'report_type',q.report_type,
        'format',q.format,
        'date_range',
          case when not q.filters_verified then 'Legacy log (range unverified)' when q.snapshot_only then 'Current snapshot' else coalesce(to_char(q.date_start,'YYYY-MM-DD'),'All earlier dates')||' to '||coalesce(to_char(q.date_end,'YYYY-MM-DD'),'All later dates') end,
        'filters_verified',q.filters_verified,'shelter_filter',q.shelter_filter,'snapshot_only',q.snapshot_only,'generated_at',q.generated_at,
        'generated_by_name',q.generated_by_name
      )
      order by q.generated_at desc
    ),
    '[]'::jsonb
  )
  into result
  from (
    select
      r.*,
      coalesce(p.full_name,'Administrator') as generated_by_name
    from public.report_exports r
    left join public.profiles p on p.id=r.generated_by
    order by r.generated_at desc
    limit greatest(1,least(coalesce(p_limit,10),50))
  ) q;

  return result;
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_recent_scan_history(p_limit integer DEFAULT 10)
 RETURNS TABLE(scan_id bigint, scanned_at timestamp with time zone, scan_result text, qr_value text, full_name text, space_code text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.is_staff() then
    raise exception 'Not authorized';
  end if;

  return query
  select
    sl.scan_id,
    sl.scanned_at,
    sl.scan_result,
    b.barcode_value,
    e.full_name,
    sp.space_code
  from public.scan_logs sl
  join public.barcodes b on b.barcode_id = sl.barcode_id
  join public.evacuees e on e.evacuee_id = b.evacuee_id
  left join lateral (
    select s.space_code
    from public.accommodation_assignments a
    join public.accommodation_spaces s on s.space_id = a.space_id
    where a.group_id = e.group_id
      and a.assignment_status = 'active'
    order by a.assigned_at desc
    limit 1
  ) sp on true
  order by sl.scanned_at desc
  limit greatest(1,least(coalesce(p_limit,10),50));
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_accommodation_catalog()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$select scansafe_private.accommodation_catalog()$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_active_map_occupants()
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
        'assignment_id',x.assignment_id,
        'space_id',x.space_id,
        'space_code',x.space_code,
        'space_name',x.space_name,
        'group_id',x.group_id,
        'evacuee_id',x.evacuee_id,
        'full_name',x.full_name,
        'group_size',x.group_size,
        'current_status',x.current_status,
        'arrival_time',x.checked_in_at,
        'map_status',case when x.checked_in_at is not null then 'checked_in' else 'assigned' end
      )
      order by x.space_code,x.assignment_id
    ),
    '[]'::jsonb
  )
  into v_result
  from (
    select
      a.assignment_id,
      a.space_id,
      upper(btrim(s.space_code)) as space_code,
      coalesce(s.space_name,upper(btrim(s.space_code))) as space_name,
      a.group_id,
      e.evacuee_id,
      coalesce(nullif(btrim(e.full_name),''),'Evacuee') as full_name,
      coalesce(g.group_size,a.occupant_count,1) as group_size,
      e.current_status,
      st.checked_in_at
    from public.accommodation_assignments a
    join public.accommodation_spaces s
      on s.space_id=a.space_id
    left join public.evacuee_groups g
      on g.group_id=a.group_id
    left join lateral (
      select ev.evacuee_id,ev.full_name,ev.current_status
      from public.evacuees ev
      where ev.group_id=a.group_id
      order by ev.evacuee_id
      limit 1
    ) e on true
    left join lateral (
      select os.checked_in_at
      from public.scansafe_operation_stays os
      where os.group_id=a.group_id
        and os.status='assigned'
      order by coalesce(os.checked_in_at,os.admitted_at) desc,os.stay_id desc
      limit 1
    ) st on true
    where a.assignment_status='active'
  ) x;

  return v_result;
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_admin_audit(p_limit integer DEFAULT 1000)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v_result jsonb;
begin
  if auth.uid() is null or not exists(
    select 1 from public.profiles where id=auth.uid() and role='admin'
  ) then
    raise exception using errcode='42501',message='Administrator access is required';
  end if;

  select coalesce(jsonb_agg(to_jsonb(q) order by q.created_at desc),'[]'::jsonb)
  into v_result
  from (
    select
      ae.audit_id,
      ae.event_type,
      ae.actor_id,
      coalesce(p.full_name,'System') as actor_name,
      ae.target_type,
      ae.target_id,
      ae.details,
      ae.created_at
    from public.audit_events ae
    left join public.profiles p on p.id=ae.actor_id
    order by ae.created_at desc
    limit greatest(1,least(coalesce(p_limit,1000),5000))
  ) q;

  return v_result;
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_admin_personnel()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$ select scansafe_private.admin_personnel_directory(); $function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_advanced_report(p_start date, p_end date)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$select scansafe_private.advanced_report(p_start,p_end)$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_allocation_eligible_groups()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$select scansafe_private.allocation_eligible_groups()$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_announcement_tracking()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$select scansafe_private.announcement_tracking()$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_archived_conversations()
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

  select coalesce(jsonb_agg(to_jsonb(q) order by q.archived_at desc),'[]'::jsonb)
  into v_result
  from (
    select
      a.evacuee_user_id as user_id,
      p.full_name,
      a.archived_at,
      a.reason,
      actor.full_name as archived_by_name,
      lm.message_text as last_message,
      lm.sent_at as last_message_at
    from public.scansafe_conversation_archives a
    join public.profiles p on p.id=a.evacuee_user_id
    left join public.profiles actor on actor.id=a.archived_by
    left join lateral (
      select m.message_text,m.sent_at
      from public.messages m
      where (m.sender_id=auth.uid() and m.receiver_id=a.evacuee_user_id)
         or (m.sender_id=a.evacuee_user_id and m.receiver_id=auth.uid())
      order by m.sent_at desc,m.message_id desc limit 1
    ) lm on true
  ) q;

  return v_result;
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_attendance_capacity()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$select scansafe_private.attendance_capacity_summary()$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_attendance_report(p_start date, p_end date)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$select scansafe_private.attendance_report(p_start,p_end)$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_capacity_advisory()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$select scansafe_private.capacity_advisory_packet()$function$;
