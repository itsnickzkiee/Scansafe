CREATE OR REPLACE FUNCTION public.get_scansafe_contact_packet(p_evacuee_id bigint DEFAULT NULL::bigint)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$select scansafe_private.contact_packet(p_evacuee_id)$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_conversation_state(p_user_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_archived_at timestamptz;
  v_cleared_at timestamptz;
begin
  if auth.uid() is null or not coalesce(public.is_staff(),false) then
    raise exception using errcode='42501',message='Staff access is required';
  end if;

  select archived_at into v_archived_at
  from public.scansafe_conversation_archives
  where evacuee_user_id=p_user_id;

  select cleared_at into v_cleared_at
  from public.scansafe_conversation_clears
  where evacuee_user_id=p_user_id;

  return jsonb_build_object(
    'user_id',p_user_id,
    'archived_at',v_archived_at,
    'cleared_at',v_cleared_at
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_evacuee_report_rows()
 RETURNS TABLE(evacuee_id bigint, registration_code text, full_name text, age integer, gender text, group_size integer, approval_status text, current_status text, space_code text, shelter_name text, registered_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.is_staff() then
    raise exception 'Only authorized staff may export evacuee reports';
  end if;

  return query
  select
    e.evacuee_id,
    e.registration_code,
    e.full_name,
    e.age,
    e.gender,
    e.group_size,
    e.approval_status,
    e.current_status,
    sp.space_code,
    sh.shelter_name,
    e.registered_at
  from public.evacuees e
  left join lateral (
    select a.space_id
    from public.accommodation_assignments a
    where a.group_id=e.group_id
      and a.assignment_status='active'
    order by a.assigned_at desc
    limit 1
  ) aa on true
  left join public.accommodation_spaces sp on sp.space_id=aa.space_id
  left join public.shelters sh on sh.shelter_id=sp.shelter_id
  order by e.registered_at desc;
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_group_suitability(p_group_id bigint)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$select scansafe_private.staff_group_suitability(p_group_id)$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_household(p_evacuee_id bigint DEFAULT NULL::bigint)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$ select scansafe_private.read_household(p_evacuee_id); $function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_management()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$select scansafe_private.management_packet()$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_need_request_counts()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v_counts jsonb:=public.scansafe_ops_counts_base(); v_cancelled bigint;
begin
  select count(*) into v_cancelled from public.need_requests
    where status='cancelled' and (v_counts->>'mode'='staff' or owner_id=auth.uid());
  return v_counts||jsonb_build_object('cancelled',v_cancelled);
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_need_requests()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_counts jsonb:=public.get_scansafe_need_request_counts();
  v_staff boolean:=(v_counts->>'mode'='staff');
  v_requests jsonb;
  v_gate jsonb;
begin
  select coalesce(jsonb_agg(public.scansafe_need_request_json(r.request_id)
    order by r.created_at desc,r.request_id desc),'[]'::jsonb) into v_requests
  from public.need_requests r where v_staff or r.owner_id=auth.uid();
  v_gate:=case when v_staff then jsonb_build_object('eligible',false,'eligibility_reason',null,'account',null)
    else public.scansafe_need_account(auth.uid()) end;
  return v_gate || jsonb_build_object('owner_id',auth.uid(),'mode',v_counts->>'mode','requests',v_requests,
    'stats',v_counts-'mode'-'eligible'-'eligibility_reason');
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_need_staff_options()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$select scansafe_private.need_staff_options()$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_notification_center()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_uid uuid := auth.uid();
  v_role text;
  v_result jsonb;
begin
  if v_uid is null then
    raise exception using errcode='42501',message='Sign in to view your notifications';
  end if;
  select p.role into v_role from public.profiles p where p.id=v_uid;
  if v_role is null or v_role not in ('admin','staff','evacuee') then
    raise exception using errcode='42501',message='A ScanSafe account is required';
  end if;

  -- A staff bell shows notifications addressed to staff or that specific user.
  -- Administrative table access does not expose another user's private alerts.
  with visible as materialized (
    select n.notification_id,n.title,n.message,n.notification_level,n.category,
      n.audience,n.created_at,(r.user_id is not null) as is_read, coalesce(p.requires_ack and ar.user_id is not null,false) as requires_ack, ar.acknowledged_at
    from public.notifications n left join scansafe_private.announcement_publications p on p.notification_id=n.notification_id left join scansafe_private.announcement_recipients ar on ar.notification_id=n.notification_id and ar.user_id=v_uid
    left join public.notification_reads r
      on r.notification_id=n.notification_id and r.user_id=v_uid
    where n.status='active' and (
      n.recipient_id=v_uid
      or (n.recipient_id is null and (
        n.audience='all'
        or (n.audience='evacuees' and v_role='evacuee')
        or (n.audience='staff' and v_role in ('admin','staff'))
      ))
    )
  ), recent as (
    select * from visible order by (requires_ack and acknowledged_at is null) desc,is_read,created_at desc,notification_id desc limit 50
  )
  select jsonb_build_object(
    'owner_id',v_uid,'mode',case when v_role='evacuee' then 'evacuee' else 'staff' end,
    'pending_ack_count',(select count(*) from visible where requires_ack and acknowledged_at is null), 'unread_count',(select count(*) from visible where not is_read),
    'total_count',(select count(*) from visible),
    'has_more',(select count(*)>50 from visible),
    'items',coalesce((select jsonb_agg(to_jsonb(recent) order by (requires_ack and acknowledged_at is null) desc,is_read,created_at desc,notification_id desc) from recent),'[]'::jsonb)
  ) into v_result;
  return v_result;
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_operations()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v_operation public.scansafe_operations%rowtype; v_history jsonb; v_groups jsonb;
begin
  perform public.scansafe_operations_admin();
  perform pg_advisory_xact_lock_shared(1363433499::bigint);
  select * into v_operation from public.scansafe_operations where status='active';
  select coalesce(jsonb_agg((to_jsonb(o)-'start_token'-'close_revision')||jsonb_build_object('stays',
    (select coalesce(jsonb_agg(jsonb_build_object('group_id',st.group_id,'full_name',st.full_name,
      'group_size',st.group_size,'admitted_at',st.admitted_at,'released_at',st.released_at,'status',st.status,
      'assignments',(select coalesce(jsonb_agg(jsonb_build_object('assignment_id',a.assignment_id,
        'space_code',coalesce(a.space_snapshot->>'space_code',sp.space_code),
        'space_name',coalesce(a.space_snapshot->>'space_name',sp.space_name,sp.space_code),'assigned_at',a.assigned_at,
        'completed_at',a.completed_at,'assignment_status',a.assignment_status) order by a.assignment_id),'[]'::jsonb)
        from public.accommodation_assignments a join public.accommodation_spaces sp on sp.space_id=a.space_id
        where a.operation_id=o.operation_id and a.group_id=st.group_id),
      'requests',(select coalesce(jsonb_agg(jsonb_build_object('request_id',r.request_id,'status',r.status) order by r.request_id),'[]'::jsonb)
        from public.need_requests r where r.operation_id=o.operation_id and r.group_id=st.group_id)) order by st.stay_id),'[]'::jsonb)
     from public.scansafe_operation_stays st where st.operation_id=o.operation_id)) order by o.closed_at desc,o.operation_id desc),'[]'::jsonb)
    into v_history from public.scansafe_operations o where o.status='closed';
  select coalesce(jsonb_agg(jsonb_build_object('group_id',g.group_id,'group_name',st.full_name,
    'full_name',st.full_name,'group_size',g.group_size,'last_operation_name',o.name) order by st.full_name,g.group_id),'[]'::jsonb)
    into v_groups from public.evacuee_groups g
    join lateral(select s.* from public.scansafe_operation_stays s join public.scansafe_operations op on op.operation_id=s.operation_id
      where s.group_id=g.group_id and op.status='closed' order by op.closed_at desc,s.stay_id desc limit 1) st on true
    join public.scansafe_operations o on o.operation_id=st.operation_id
    where v_operation.operation_id is not null
      and not exists(select 1 from public.scansafe_operation_stays s where s.operation_id=v_operation.operation_id and s.group_id=g.group_id)
      and exists(select 1 from public.evacuees e join public.barcodes b on b.evacuee_id=e.evacuee_id
        where e.group_id=g.group_id and e.current_status='released' and e.approval_status='approved' and b.status='active');
  return jsonb_build_object('owner_id',auth.uid(),'mode','admin',
    'current_operation',case when v_operation.operation_id is null then null else to_jsonb(v_operation)-'start_token'-'close_revision' end,
    'history',v_history,'summary',public.scansafe_operations_summary(v_operation.operation_id),'readmission_groups',v_groups);
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_pending_household_corrections()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$select scansafe_private.pending_household_corrections()$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_personnel_account(p_account uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$select scansafe_private.personnel_account_packet(p_account)$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_personnel_lifecycle()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$select scansafe_private.personnel_lifecycle_directory()$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_reconciliation(p_evacuee_id bigint)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$select scansafe_private.reconciliation_packet(p_evacuee_id)$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_registration_details(p_evacuee_id bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v_e public.evacuees%rowtype;
begin
  if auth.uid() is null or not coalesce(public.is_staff(),false) then
    raise exception using errcode='42501',message='Staff access is required to review registration images';
  end if;
  select e.* into v_e from public.evacuees e where e.evacuee_id=p_evacuee_id;
  if not found then raise exception 'Registration not found'; end if;
  return jsonb_build_object('evacuee',to_jsonb(v_e),
    'group',(select to_jsonb(g) from public.evacuee_groups g where g.group_id=v_e.group_id),
    'needs',coalesce((select jsonb_agg(to_jsonb(n)) from public.evacuee_needs n where n.evacuee_id=p_evacuee_id),'[]'::jsonb),
    'profile_photo',(select jsonb_build_object('path',m.object_path,'uploaded_at',m.uploaded_at)
      from public.scansafe_account_media m where m.evacuee_id=p_evacuee_id and m.owner_id=v_e.auth_user_id and m.kind='profile'),
    'valid_id',(select jsonb_build_object('path',m.object_path,'uploaded_at',m.uploaded_at)
      from public.scansafe_account_media m where m.evacuee_id=p_evacuee_id and m.owner_id=v_e.auth_user_id and m.kind='valid-id'));
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_registration_review_history(p_evacuee_id bigint)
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
        'review_id',h.review_id,
        'action',h.action,
        'actor_name',coalesce(p.full_name,case when h.actor_id is null then 'System' else 'Evacuee' end),
        'issues',to_jsonb(h.issues),
        'note',h.note,
        'revision',h.revision,
        'snapshot',h.snapshot,
        'created_at',h.created_at
      )
      order by h.created_at desc,h.review_id desc
    ),
    '[]'::jsonb
  )
  into v_result
  from public.scansafe_registration_review_history h
  left join public.profiles p on p.id=h.actor_id
  where h.evacuee_id=p_evacuee_id;

  return v_result;
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_registration_verification(p_evacuee_id bigint)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$ select scansafe_private.registration_review_packet(p_evacuee_id); $function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_release_review(p_group_id bigint)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$select scansafe_private.release_review(p_group_id)$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_relief_operations()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$select scansafe_private.relief_operations_packet()$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_report_stay_episodes(p_limit integer DEFAULT 1000)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$select scansafe_private.report_stay_episodes(p_limit)$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_report_summary()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_total bigint;
  v_approved bigint;
  v_pending bigint;
  v_active_shelters bigint;
  v_total_shelters bigint;
  v_total_spaces bigint;
  v_capacity bigint;
  v_occupied bigint;
  v_demographics jsonb;
  v_groups jsonb;
  v_shelters jsonb;
  v_trend jsonb;
begin
  if not public.is_staff() then
    raise exception 'Only authorized staff may view reports';
  end if;

  select count(*) into v_total from public.evacuees;
  select count(*) into v_approved from public.evacuees where approval_status='approved';
  select count(*) into v_pending from public.evacuees where approval_status='pending';
  select count(*) into v_active_shelters from public.shelters where status='active';
  select count(*) into v_total_shelters from public.shelters;
  select count(*) into v_total_spaces from public.accommodation_spaces where status<>'inactive';

  select
    coalesce(sum(capacity),0),
    coalesce(sum(current_occupancy),0)
  into v_capacity,v_occupied
  from public.accommodation_spaces
  where status<>'inactive';

  select jsonb_build_object(
    'age_0_12',count(*) filter(where age between 0 and 12),
    'age_13_18',count(*) filter(where age between 13 and 18),
    'age_19_30',count(*) filter(where age between 19 and 30),
    'age_31_50',count(*) filter(where age between 31 and 50),
    'age_51_65',count(*) filter(where age between 51 and 65),
    'age_66_plus',count(*) filter(where age>=66)
  )
  into v_demographics
  from public.evacuees;

  select jsonb_build_object(
    'family_members',count(*) filter(where coalesce(group_size,1)>1),
    'individuals',count(*) filter(where coalesce(group_size,1)=1),
    'senior_citizens',count(*) filter(where age>=60)
  )
  into v_groups
  from public.evacuees;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'shelter_id',x.shelter_id,
        'shelter_name',x.shelter_name,
        'capacity',x.capacity,
        'occupied',x.occupied
      )
      order by x.shelter_name
    ),
    '[]'::jsonb
  )
  into v_shelters
  from (
    select
      sh.shelter_id,
      sh.shelter_name,
      coalesce(sum(sp.capacity) filter(where sp.status<>'inactive'),0) as capacity,
      coalesce(sum(sp.current_occupancy) filter(where sp.status<>'inactive'),0) as occupied
    from public.shelters sh
    left join public.accommodation_spaces sp on sp.shelter_id=sh.shelter_id
    group by sh.shelter_id,sh.shelter_name
  ) x;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'day',d.day::date,
        'label',to_char(d.day,'Mon DD'),
        'count',coalesce(a.cnt,0)
      )
      order by d.day
    ),
    '[]'::jsonb
  )
  into v_trend
  from generate_series(
    current_date-6,
    current_date,
    interval '1 day'
  ) d(day)
  left join (
    select approved_at::date as day,count(*) as cnt
    from public.evacuees
    where approved_at is not null
      and approved_at::date between current_date-6 and current_date
    group by approved_at::date
  ) a on a.day=d.day::date;

  return jsonb_build_object(
    'total_evacuees',v_total,
    'approved_evacuees',v_approved,
    'pending_evacuees',v_pending,
    'active_shelters',v_active_shelters,
    'total_shelters',v_total_shelters,
    'total_spaces',v_total_spaces,
    'total_capacity',v_capacity,
    'current_occupancy',v_occupied,
    'available_capacity',greatest(v_capacity-v_occupied,0),
    'occupancy_percent',
      case when v_capacity>0 then round((v_occupied::numeric/v_capacity::numeric)*100) else 0 end,
    'demographics',v_demographics,
    'group_stats',v_groups,
    'shelters',v_shelters,
    'verification_trend',v_trend
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_reservation_snapshot()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$select scansafe_private.reservation_snapshot()$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_sms_dashboard()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$select scansafe_private.sms_dashboard()$function$;

CREATE OR REPLACE FUNCTION public.get_scansafe_sms_preference()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$select scansafe_private.sms_preference()$function$;
