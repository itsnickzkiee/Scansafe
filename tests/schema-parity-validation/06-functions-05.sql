CREATE OR REPLACE FUNCTION public.scansafe_ensure_barcode_on_approval()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
begin
  if new.approval_status is distinct from 'approved' then return new; end if;
  if tg_op = 'UPDATE' then
    if old.approval_status is not distinct from 'approved' then return new; end if;
  end if;

  -- A later update in the same transaction may have changed the final status.
  perform 1 from public.evacuees e
  where e.evacuee_id = new.evacuee_id and e.approval_status = 'approved'
  for update;
  if found then
    perform public.scansafe_ensure_approved_barcode(new.evacuee_id);
  end if;
  return new;
end;
$function$;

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
  update public.accommodation_spaces s set current_occupancy=coalesce((select sum(a.occupant_count)
    from public.accommodation_assignments a where a.space_id=s.space_id and a.assignment_status='active'),0)
  where s.space_id=v_assignment.space_id;
  perform public.log_scansafe_audit('accommodation_released','group',p_group_id::text,
    jsonb_build_object('assignment_id',v_assignment.assignment_id,'operation_id',v_assignment.operation_id,'group_size',v_assignment.occupant_count));
  return jsonb_build_object('released',true,'group_id',p_group_id,'assignment_id',v_assignment.assignment_id);
end;
$function$;

CREATE OR REPLACE FUNCTION public.scansafe_need_account(p_owner uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_account jsonb;
  v_approval text;
  v_status text;
  v_group_size integer;
  v_reason text;
begin
  select jsonb_build_object('evacuee_id',e.evacuee_id,'full_name',e.full_name,
    'group_id',e.group_id,'group_size',coalesce(g.group_size,e.group_size,1),
    'assignment_id',a.assignment_id,'space_id',s.space_id,
    'space_code',s.space_code,'space_name',coalesce(s.space_name,s.space_code),
    'shelter_name',sh.shelter_name),e.approval_status,e.current_status,g.group_size
    into v_account,v_approval,v_status,v_group_size
  from public.evacuees e
  left join public.evacuee_groups g on g.group_id=e.group_id
  left join lateral (
    select aa.* from public.accommodation_assignments aa
    where aa.group_id=e.group_id and aa.assignment_status='active'
    order by aa.assigned_at desc nulls last,aa.assignment_id desc limit 1
  ) a on true
  left join public.accommodation_spaces s on s.space_id=a.space_id and s.status<>'inactive'
  left join public.shelters sh on sh.shelter_id=s.shelter_id
  where e.auth_user_id=p_owner order by e.evacuee_id desc limit 1;

  if v_account is null then v_reason:='No registration is linked to your signed-in account.';
  elsif v_approval is distinct from 'approved' then v_reason:='Your registration must be approved before requesting needs.';
  elsif lower(replace(coalesce(v_status,''),'-','_'))='released' then v_reason:='Your shelter stay has ended. Staff must review your record before new requests.';
  elsif v_account->>'assignment_id' is null or v_account->>'space_id' is null
     or coalesce(v_group_size,0)<1 then
    v_reason:='Waiting for accommodation assignment.';
  end if;
  return jsonb_build_object('eligible',v_reason is null,'eligibility_reason',v_reason,'account',v_account);
end;
$function$;

CREATE OR REPLACE FUNCTION public.scansafe_need_request_json(p_request_id bigint)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select (to_jsonb(r)-'client_token'-'submit_payload') || jsonb_build_object(
    'priority_reviews',coalesce((select jsonb_agg(to_jsonb(p)-'request_id'-'reviewed_by' order by p.review_id) from scansafe_private.need_priority_reviews p where p.request_id=r.request_id),'[]'::jsonb), 'staff_assignment_events',coalesce((select jsonb_agg(to_jsonb(x)-'request_id'-'assigned_by' order by x.event_id) from scansafe_private.need_staff_assignments x where x.request_id=r.request_id),'[]'::jsonb), 'fulfillment_events',coalesce((select jsonb_agg(to_jsonb(f)-'request_id'-'confirmed_by' order by f.fulfillment_id) from scansafe_private.need_item_fulfillments f where f.request_id=r.request_id),'[]'::jsonb), 'items',coalesce((select jsonb_agg((to_jsonb(i)-'request_id'-'normalized_item')||jsonb_build_object('fulfilled_quantity',case when r.fulfillment_tracking then coalesce((select sum(f.quantity) from scansafe_private.need_item_fulfillments f where f.item_id=i.item_id and f.request_id=r.request_id),0) else null end) order by i.item_id)
      from public.need_request_items i where i.request_id=r.request_id),'[]'::jsonb),
    'events',coalesce((select jsonb_agg(to_jsonb(ev)-'request_id' order by ev.event_id)
      from public.need_request_events ev where ev.request_id=r.request_id),'[]'::jsonb),
    'current_assignment',(select jsonb_build_object('assignment_id',a.assignment_id,'space_id',s.space_id,
      'space_code',s.space_code,'space_name',coalesce(s.space_name,s.space_code),'shelter_name',sh.shelter_name)
      from public.accommodation_assignments a
      join public.accommodation_spaces s on s.space_id=a.space_id
      left join public.shelters sh on sh.shelter_id=s.shelter_id
      where a.group_id=r.group_id and a.assignment_status='active'
      order by a.assigned_at desc nulls last,a.assignment_id desc limit 1))
  from public.need_requests r where r.request_id=p_request_id;
$function$;

CREATE OR REPLACE FUNCTION public.scansafe_new_short_barcode()
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_value text;
begin
  perform pg_advisory_xact_lock(1363433432);
  for v_attempt in 1..128 loop
    v_value := public.scansafe_random_barcode_candidate();
    if v_value ~ '^[0-9]{12}$'
       and not exists (select 1 from public.barcodes b where b.barcode_value = v_value)
       and not exists (select 1 from public.scansafe_barcode_aliases a where a.barcode_value = v_value) then
      return v_value;
    end if;
  end loop;
  raise exception 'Could not reserve a unique short barcode. Retry approval.';
end;
$function$;

CREATE OR REPLACE FUNCTION public.scansafe_notify_new_registration()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_record jsonb := to_jsonb(new);
  v_code text := nullif(v_record->>'registration_code','');
  v_name text := coalesce(nullif(btrim(v_record->>'full_name'),''),'An evacuee');
begin
  if new.approval_status is distinct from 'pending' then return new; end if;
  insert into public.notifications(created_by,recipient_id,title,message,
    notification_level,status,audience,category)
  values(null,null,'New Evacuee Registration',
    v_name || ' submitted a registration' || case when v_code is null then '' else ' (' || v_code || ')' end
      || '. Open Registration Requests to review their details and uploaded documents.',
    'info','active','staff','system');
  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.scansafe_operations_admin()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
begin
  if auth.uid() is null or not exists(select 1 from public.profiles where id=auth.uid() and role='admin') then
    raise exception using errcode='42501',message='Administrator access is required to manage evacuation operations';
  end if;
end;
$function$;

CREATE OR REPLACE FUNCTION public.scansafe_operations_assignment()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v_operation bigint; v_size integer;
begin
  if tg_op='UPDATE' then
    if new.operation_id is distinct from old.operation_id or new.occupant_count is distinct from old.occupant_count
      or new.space_snapshot is distinct from old.space_snapshot
      or new.group_id is distinct from old.group_id or new.space_id is distinct from old.space_id then
      raise exception 'Assignment history is immutable. Use a new assignment for a transfer.';
    end if;
    if new.assignment_status='active' and old.assignment_status is distinct from 'active' then
      raise exception 'A completed assignment cannot be reactivated. Create a new stay.';
    end if;
    if old.assignment_status='active' and new.assignment_status is distinct from 'active' then
      new.completed_at:=coalesce(new.completed_at,now());
    end if;
    return new;
  end if;
  if new.assignment_status is distinct from 'active' then return new; end if;
  v_operation:=public.scansafe_operations_group(new.group_id);
  select group_size into v_size from public.evacuee_groups where group_id=new.group_id;
  if coalesce(v_size,0)<1 then raise exception 'A positive group size is required'; end if;
  if new.operation_id is not null and new.operation_id<>v_operation then raise exception 'The operation changed. Refresh before assigning.'; end if;
  new.operation_id:=v_operation; new.occupant_count:=v_size;
  select jsonb_build_object('space_code',s.space_code,'space_name',coalesce(s.space_name,s.space_code),
    'shelter_name',sh.shelter_name) into new.space_snapshot
  from public.accommodation_spaces s left join public.shelters sh on sh.shelter_id=s.shelter_id where s.space_id=new.space_id;
  insert into public.scansafe_operation_stays(operation_id,group_id,group_size,full_name,members,status)
  values(v_operation,new.group_id,v_size,
    coalesce((select full_name from public.evacuees where group_id=new.group_id order by evacuee_id limit 1),'Evacuee group'),
    public.scansafe_operations_members(new.group_id),'assigned')
  on conflict(operation_id,group_id) do update set status='assigned',
    group_size=case when scansafe_operation_stays.status='admitted' then excluded.group_size else scansafe_operation_stays.group_size end,
    members=case when scansafe_operation_stays.status='admitted' then excluded.members else scansafe_operation_stays.members end
    where public.scansafe_operation_stays.status<>'released';
  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.scansafe_operations_current()
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v_id bigint;
begin
  perform pg_advisory_xact_lock_shared(1363433499::bigint);
  select operation_id into v_id from public.scansafe_operations where status='active';
  if v_id is null then
    raise exception using errcode='P5503',message='No active evacuation operation. An administrator must start an operation before assigning accommodation.';
  end if;
  return v_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.scansafe_operations_group(p_group_id bigint)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v_operation bigint:=public.scansafe_operations_current();
begin
  if exists(select 1 from public.scansafe_operation_stays
    where operation_id=v_operation and group_id=p_group_id and status='released')
    or exists(select 1 from public.evacuees where group_id=p_group_id
      and approval_status='approved' and lower(replace(coalesce(current_status,''),'-','_'))='released') then
    raise exception 'This group has been released. Use Readmit Group for a new operation before assigning again.';
  end if;
  if not exists(select 1 from public.evacuees e join public.barcodes b on b.evacuee_id=e.evacuee_id
    where e.group_id=p_group_id and e.approval_status='approved' and b.status='active') then
    raise exception 'An approved registration and active barcode are required for assignment';
  end if;
  return v_operation;
end;
$function$;

CREATE OR REPLACE FUNCTION public.scansafe_operations_is_admin()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select auth.uid() is not null and exists(select 1 from public.profiles p where p.id=auth.uid() and p.role='admin');
$function$;

CREATE OR REPLACE FUNCTION public.scansafe_operations_members(p_group_id bigint)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select coalesce(jsonb_agg(jsonb_build_object('evacuee_id',e.evacuee_id,
    'full_name',e.full_name,'auth_user_id',e.auth_user_id,'approval_status',e.approval_status,
    'current_status',e.current_status) order by e.evacuee_id),'[]'::jsonb)
  from public.evacuees e where e.group_id=p_group_id;
$function$;

CREATE OR REPLACE FUNCTION public.scansafe_operations_need()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v_operation bigint:=public.scansafe_operations_current();
begin
  if not exists(select 1 from public.accommodation_assignments a where a.assignment_id=new.assignment_id
    and a.group_id=new.group_id and a.assignment_status='active' and a.operation_id=v_operation) then
    raise exception 'A current active accommodation assignment is required to request needs';
  end if;
  new.operation_id:=v_operation;
  return new;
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
    select s.space_id,coalesce(sum(a.occupant_count) filter(where a.assignment_status='active'),0)::integer as occupied
    from public.accommodation_spaces s left join public.accommodation_assignments a on a.space_id=s.space_id
    group by s.space_id
  ), changed as (
    update public.accommodation_spaces s set current_occupancy=e.occupied from expected e
    where s.space_id=e.space_id and s.current_occupancy is distinct from e.occupied returning s.space_id
  ) select count(*) into v_changed from changed;
  return v_changed;
end;
$function$;

CREATE OR REPLACE FUNCTION public.scansafe_operations_revision(p_operation_id bigint)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select md5(jsonb_build_object('operation',(select to_jsonb(o) from public.scansafe_operations o where operation_id=p_operation_id),
    'assignments',(select jsonb_agg(to_jsonb(a) order by a.assignment_id) from public.accommodation_assignments a where operation_id=p_operation_id),
    'stays',(select jsonb_agg(to_jsonb(st) order by st.stay_id) from public.scansafe_operation_stays st where operation_id=p_operation_id),
    'requests',(select jsonb_agg(jsonb_build_array(r.request_id,r.status,r.version,r.updated_at) order by r.request_id) from public.need_requests r where operation_id=p_operation_id),
    'members',(select jsonb_agg(jsonb_build_array(e.evacuee_id,e.group_id,e.current_status,e.approval_status) order by e.evacuee_id)
      from public.evacuees e where exists(select 1 from public.scansafe_operation_stays st where st.operation_id=p_operation_id and st.group_id=e.group_id)),
    'occupancy',(select jsonb_agg(jsonb_build_array(s.space_id,s.capacity,s.current_occupancy,s.status) order by s.space_id) from public.accommodation_spaces s))::text);
$function$;

CREATE OR REPLACE FUNCTION public.scansafe_operations_summary(p_operation_id bigint)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select jsonb_build_object(
    'groups',(select count(*) from public.accommodation_assignments where operation_id=p_operation_id and assignment_status='active'),
    'people',(select coalesce(sum(occupant_count),0) from public.accommodation_assignments where operation_id=p_operation_id and assignment_status='active'),
    'evacuees',(select count(*) from public.evacuees e where exists(select 1 from public.scansafe_operation_stays st
      where st.operation_id=p_operation_id and st.group_id=e.group_id and st.status in ('admitted','assigned'))),
    'pending_requests',(select count(*) from public.need_requests where operation_id=p_operation_id and status in ('pending','preparing','ready_for_pickup','for_delivery')),
    'occupied',(select coalesce(sum(current_occupancy),0) from public.accommodation_spaces),
    'capacity',(select coalesce(sum(capacity),0) from public.accommodation_spaces where status<>'inactive'),
    'spaces',(select count(*) from public.accommodation_spaces),
    'discrepancies',(select count(*) from public.accommodation_spaces s where s.current_occupancy is distinct from
      (select coalesce(sum(a.occupant_count),0)::integer from public.accommodation_assignments a where a.space_id=s.space_id and a.assignment_status='active'))
  );
$function$;

CREATE OR REPLACE FUNCTION public.scansafe_ops_counts_base()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_staff boolean;
  v_gate jsonb;
  v_counts jsonb;
begin
  if auth.uid() is null then raise exception using errcode='42501',message='Sign in to view needs requests'; end if;
  v_staff:=coalesce(public.is_staff(),false);
  if not v_staff and not exists (select 1 from public.profiles where id=auth.uid() and role='evacuee') then
    raise exception using errcode='42501',message='A ScanSafe evacuee or staff account is required';
  end if;
  if v_staff then v_gate:=jsonb_build_object('eligible',false,'eligibility_reason',null);
  else v_gate:=public.scansafe_need_account(auth.uid())-'account'; end if;
  select jsonb_build_object('pending',count(*) filter(where status='pending'),
    'preparing',count(*) filter(where status='preparing'),
    'ready_for_pickup',count(*) filter(where status='ready_for_pickup'),
    'for_delivery',count(*) filter(where status='for_delivery'),
    'provided',count(*) filter(where status='provided'),
    'unavailable',count(*) filter(where status='unavailable'),
    'active',count(*) filter(where status in ('pending','preparing','ready_for_pickup','for_delivery')),
    'total',count(*)) into v_counts
  from public.need_requests where v_staff or owner_id=auth.uid();
  return v_counts || v_gate || jsonb_build_object('owner_id',auth.uid(),'mode',case when v_staff then 'staff' else 'evacuee' end);
end;
$function$;

CREATE OR REPLACE FUNCTION public.scansafe_ops_gbeaa_base(p_group_id bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_group_size integer;
  v_needs_access boolean := false;
  v_space public.accommodation_spaces%rowtype;
  v_assignment_id bigint;
  v_new_occupancy integer;
  v_overflow boolean;
begin
  if auth.uid() is null or not coalesce(public.is_staff(), false) then
    raise exception using errcode = '42501', message = 'Staff access is required';
  end if;

  select g.group_size into v_group_size
  from public.evacuee_groups g where g.group_id = p_group_id
  for update;
  if not found then raise exception 'Evacuee group not found'; end if;
  if coalesce(v_group_size, 0) < 1 then raise exception 'The group size must be positive'; end if;

  if exists (
    select 1 from public.accommodation_assignments a
    where a.group_id = p_group_id and a.assignment_status = 'active'
  ) then
    raise exception 'This group already has an active accommodation assignment';
  end if;

  if not exists (
    select 1 from public.evacuees e
    join public.barcodes b on b.evacuee_id = e.evacuee_id and b.status = 'active'
    where e.group_id = p_group_id and e.approval_status = 'approved'
      and coalesce(e.current_status, '') <> 'released'
  ) then
    raise exception 'Group is not eligible: admin approval and an active barcode are required';
  end if;

  if scansafe_private.group_suitability(p_group_id)->>'roster_state'='reconciliation_required' then raise exception using errcode='22023',message='Verified household roster requires reconciliation before assignment';end if;
  v_needs_access:=(scansafe_private.group_suitability(p_group_id)->>'requires_accessibility')::boolean;

  select s.* into v_space
  from public.accommodation_spaces s
  where s.status <> 'inactive'
    and s.capacity - coalesce(s.current_occupancy, 0) >= v_group_size
    and (
      (s.is_primary = true and s.space_type in ('hallway', 'corridor', 'other'))
      or (s.is_primary = false and s.space_type = 'overflow_room')
    )
    and (not v_needs_access or s.accessible = true)
  order by
    case when s.is_primary then 0 else 1 end,
    s.capacity - coalesce(s.current_occupancy, 0) - v_group_size,
    case when v_needs_access or not s.accessible then 0 else 1 end,
    coalesce(s.current_occupancy, 0) desc,
    s.space_code, s.space_id
  limit 1
  for update of s;

  if not found then
    -- A dedicated code distinguishes no capacity from unexpected audit/schema
    -- failures, including helpers that happen to raise no_data_found.
    raise exception using errcode = 'P5501', message = case when v_needs_access then
      'No available accessible space can fit the whole group.' else
      'No available primary or approved overflow space can fit the whole group.' end;
  end if;

  update public.accommodation_spaces s
  set current_occupancy = coalesce(s.current_occupancy, 0) + v_group_size
  where s.space_id = v_space.space_id
    and s.status <> 'inactive'
    and s.capacity - coalesce(s.current_occupancy, 0) >= v_group_size
  returning s.current_occupancy into v_new_occupancy;
  if not found then
    raise exception using errcode = '40001', message = 'Space capacity changed. Scan again to retry GBEAA.';
  end if;

  insert into public.accommodation_assignments(
    group_id, space_id, assigned_by, assignment_status, override_flag
  ) values (p_group_id, v_space.space_id, auth.uid(), 'active', false)
  returning assignment_id into v_assignment_id;

  -- 'accommodated' is the existing database value for an assigned group.
  -- Preserve genuine check-in/release states; scanning never creates check-in.
  update public.evacuees set current_status = 'accommodated'
  where group_id = p_group_id
    and coalesce(lower(replace(current_status, '-', '_')), '')
      not in ('released', 'checked_in', 'checkedin');

  v_overflow := not v_space.is_primary;
  perform public.log_scansafe_audit('gbeaa_assignment', 'group', p_group_id::text,
    jsonb_build_object('algorithm', 'GBEAA', 'space_code', v_space.space_code,
      'space_type', v_space.space_type, 'overflow_used', v_overflow,
      'group_size', v_group_size, 'requires_accessibility', v_needs_access,
      'remaining_after', v_space.capacity - v_new_occupancy));

  return jsonb_build_object('algorithm', 'GBEAA', 'assigned', true,
    'assignment_id', v_assignment_id, 'group_id', p_group_id, 'group_size', v_group_size,
    'requires_accessibility', v_needs_access, 'space_id', v_space.space_id,
    'space_code', v_space.space_code, 'space_name', coalesce(v_space.space_name, v_space.space_code),
    'space_type', v_space.space_type, 'is_primary', v_space.is_primary,
    'overflow_used', v_overflow, 'accessible', v_space.accessible,
    'capacity', v_space.capacity, 'current_occupancy', v_new_occupancy,
    'remaining_after', v_space.capacity - v_new_occupancy,
    'reason', 'Primary-first, accessibility-aware greedy best-fit assignment.');
end;
$function$;

CREATE OR REPLACE FUNCTION public.scansafe_ops_manual_base(p_group_id bigint, p_space_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_group_size integer;
  v_space_id bigint;
  v_space_name text;
  v_capacity integer;
  v_occupancy integer;
  v_assignment_id bigint;
  v_new_occupancy integer;
begin
  if not public.is_staff() then
    raise exception 'Not authorized';
  end if;

  select group_size
    into v_group_size
  from public.evacuee_groups
  where group_id = p_group_id
  for update;

  if not found then
    raise exception 'Evacuee group not found';
  end if;

  if exists (
    select 1
    from public.accommodation_assignments
    where group_id = p_group_id
      and assignment_status = 'active'
  ) then
    raise exception 'This group already has an active accommodation assignment';
  end if;

  select space_id, space_name, capacity, current_occupancy
    into v_space_id, v_space_name, v_capacity, v_occupancy
  from public.accommodation_spaces
  where upper(space_code) = upper(trim(p_space_code))
    and is_primary = true
    and status <> 'inactive'
  order by space_id
  limit 1
  for update;

  if not found then
    raise exception 'Accommodation space not found or inactive';
  end if;

  if coalesce(v_occupancy,0) + v_group_size > v_capacity then
    raise exception 'Insufficient slots. Available: %, group size: %',
      greatest(0, v_capacity - coalesce(v_occupancy,0)), v_group_size;
  end if;

  insert into public.accommodation_assignments(
    group_id, space_id, assigned_by, assignment_status, override_flag
  ) values (
    p_group_id, v_space_id, auth.uid(), 'active', false
  )
  returning assignment_id into v_assignment_id;

  v_new_occupancy := coalesce(v_occupancy,0) + v_group_size;

  update public.accommodation_spaces
  set current_occupancy = v_new_occupancy
  where space_id = v_space_id;

  return jsonb_build_object(
    'assignment_id', v_assignment_id,
    'group_id', p_group_id,
    'group_size', v_group_size,
    'space_id', v_space_id,
    'space_code', upper(trim(p_space_code)),
    'space_name', v_space_name,
    'capacity', v_capacity,
    'current_occupancy', v_new_occupancy,
    'available', v_capacity - v_new_occupancy
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.scansafe_ops_scan_base(p_barcode_value text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_input text := btrim(coalesce(p_barcode_value, ''));
  v_canonical text;
begin
  if auth.uid() is null or not coalesce(public.is_staff(), false) then
    raise exception using errcode = '42501', message = 'Staff access is required';
  end if;
  select b.barcode_value into v_canonical from public.barcodes b
  where b.barcode_value = v_input limit 1;
  if not found then
    select b.barcode_value into v_canonical
    from public.scansafe_barcode_aliases a
    join public.barcodes b on b.barcode_id = a.barcode_id
    where a.barcode_value = v_input limit 1;
  end if;
  -- Resolve to the current row even after revocation so the original verifier
  -- records/rejects it normally. Aliases never bypass current approval/status.
  return public.scansafe_scan_and_assign_canonical(coalesce(v_canonical, v_input))
    || jsonb_build_object('scanned_barcode_value', v_input);
end;
$function$;

CREATE OR REPLACE FUNCTION public.scansafe_ops_submit_base(p_items jsonb, p_notes text, p_priority text, p_client_token uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_uid uuid:=auth.uid();
  v_evacuee public.evacuees%rowtype;
  v_assignment public.accommodation_assignments%rowtype;
  v_space public.accommodation_spaces%rowtype;
  v_group_id bigint;
  v_group_size integer;
  v_name text;
  v_shelter_name text;
  v_existing public.need_requests%rowtype;
  v_request_id bigint;
  v_items jsonb:='[]'::jsonb;
  v_item jsonb;
  v_category text;
  v_item_name text;
  v_unit text;
  v_quantity numeric;
  v_key text;
  v_keys text[]:=array[]::text[];
  v_notes text:=btrim(coalesce(p_notes,''));
  v_priority text:=lower(btrim(coalesce(p_priority,'')));
  v_payload jsonb;
begin
  if v_uid is null or not exists (select 1 from public.profiles where id=v_uid and role='evacuee') then
    raise exception using errcode='42501',message='An authenticated evacuee account is required to request needs';
  end if;
  if p_client_token is null then raise exception 'A request retry token is required'; end if;
  if length(v_notes)>1000 then raise exception 'Notes must be at most 1000 characters'; end if;
  if v_priority not in ('normal','urgent') then raise exception 'Select a normal or urgent priority'; end if;
  if jsonb_typeof(p_items) is distinct from 'array' then raise exception 'Request items must be a list'; end if;
  if jsonb_array_length(p_items) not between 1 and 20 then raise exception 'Include between 1 and 20 items'; end if;
  for v_item in select value from jsonb_array_elements(p_items) loop
    if jsonb_typeof(v_item) is distinct from 'object' then raise exception 'Each item must contain a category, item name, quantity and unit'; end if;
    v_category:=lower(btrim(coalesce(v_item->>'category','')));
    v_item_name:=regexp_replace(btrim(coalesce(v_item->>'item_name','')),'\s+',' ','g');
    v_unit:=regexp_replace(btrim(coalesce(v_item->>'unit','')),'\s+',' ','g');
    if v_category not in ('food','water','hygiene','bedding','baby','medical','other') then raise exception 'Invalid item category'; end if;
    if length(v_item_name) not between 1 and 100 or length(v_unit) not between 1 and 30 then raise exception 'Item name (1-100) and unit (1-30) are required'; end if;
    if jsonb_typeof(v_item->'quantity') is distinct from 'number' then raise exception 'Item quantity must be a number'; end if;
    v_quantity:=(v_item->>'quantity')::numeric;
    if v_quantity<=0 or v_quantity>10000 or v_quantity<>round(v_quantity,2) then raise exception 'Item quantity must be between 0.01 and 10000 with at most two decimals'; end if;
    v_key:=v_category||':'||lower(v_item_name);
    if v_key=any(v_keys) then raise exception using errcode='P5502',message='Combine duplicate items into one quantity before submitting'; end if;
    v_keys:=array_append(v_keys,v_key);
    v_items:=v_items||jsonb_build_array(jsonb_build_object('category',v_category,'item_name',v_item_name,'quantity',v_quantity,'unit',v_unit));
  end loop;
  -- Canonical payload permits identical retries without trusting a client owner,
  -- assignment ID, space code, name, group size, or status.
  v_payload:=jsonb_build_object('items',v_items,'notes',v_notes,'priority',v_priority);
  perform pg_advisory_xact_lock(hashtextextended('scansafe-needs-owner:'||v_uid::text,0));
  select r.* into v_existing from public.need_requests r
  where r.owner_id=v_uid and r.client_token=p_client_token;
  if found then
    if v_existing.submit_payload is distinct from v_payload then raise exception 'This retry token belongs to a different request'; end if;
    return public.scansafe_need_request_json(v_existing.request_id);
  end if;

  select e.group_id into v_group_id from public.evacuees e
  where e.auth_user_id=v_uid order by e.evacuee_id desc limit 1;
  if not found or v_group_id is null then raise exception 'Waiting for accommodation assignment.'; end if;
  -- Match the scanner's group -> evacuee -> assignment lock order. The group
  -- lock serializes submissions from different signed-in members of one group.
  select g.group_size into v_group_size from public.evacuee_groups g where g.group_id=v_group_id for update;
  select e.* into v_evacuee from public.evacuees e where e.auth_user_id=v_uid
    order by e.evacuee_id desc limit 1 for update;
  if v_evacuee.group_id is distinct from v_group_id then raise exception using errcode='40001',message='Your registration changed. Refresh and try again'; end if;
  if v_evacuee.approval_status is distinct from 'approved' then raise exception 'Your registration must be approved before requesting needs'; end if;
  if lower(replace(coalesce(v_evacuee.current_status,''),'-','_'))='released' then raise exception 'Your shelter stay has ended. Staff must review your record'; end if;
  if coalesce(v_group_size,0)<1 then raise exception 'Your group details must be reviewed by staff'; end if;
  select a.* into v_assignment from public.accommodation_assignments a
  where a.group_id=v_group_id and a.assignment_status='active'
    order by a.assigned_at desc nulls last,a.assignment_id desc limit 1 for update;
  if not found then raise exception 'Waiting for accommodation assignment.'; end if;
  select s.* into v_space from public.accommodation_spaces s
    where s.space_id=v_assignment.space_id and s.status<>'inactive' for share;
  if not found then raise exception 'Waiting for an active accommodation space.'; end if;

  if exists (select 1 from public.need_requests r join public.need_request_items i on i.request_id=r.request_id
    where r.group_id=v_group_id and r.status in ('pending','preparing','ready_for_pickup','for_delivery')
      and (i.category||':'||i.normalized_item)=any(v_keys)) then
    raise exception using errcode='P5502',message='Your group already has an active request for one or more of these items. Check request history before submitting again.';
  end if;
  select sh.shelter_name into v_shelter_name from public.shelters sh where sh.shelter_id=v_space.shelter_id;
  v_name:=coalesce(nullif(v_evacuee.full_name,''),'Evacuee');
  insert into public.need_requests(owner_id,evacuee_id,group_id,assignment_id,space_id,
    full_name,group_size,space_code,space_name,shelter_name,notes,priority,client_token,submit_payload)
  values(v_uid,v_evacuee.evacuee_id,v_group_id,v_assignment.assignment_id,v_space.space_id,
    v_name,v_group_size,v_space.space_code,coalesce(v_space.space_name,v_space.space_code),v_shelter_name,
    v_notes,v_priority,p_client_token,v_payload) returning request_id into v_request_id;
  insert into public.need_request_items(request_id,category,item_name,normalized_item,quantity,unit)
  select v_request_id,i->>'category',i->>'item_name',lower(i->>'item_name'),(i->>'quantity')::numeric,i->>'unit'
  from jsonb_array_elements(v_items) i;
  insert into public.need_request_events(request_id,from_status,to_status,response,actor_id,actor_name)
  values(v_request_id,null,'pending','Request submitted',v_uid,v_name);
  insert into public.notifications(created_by,recipient_id,title,message,notification_level,status,audience,category)
  values(v_uid,null,'New Needs Request #'||v_request_id,
    v_name||' at '||coalesce(v_space.space_name,v_space.space_code)||' submitted a '||v_priority||' needs request.',
    case when v_priority='urgent' then 'urgent' else 'info' end,'active','staff','system');
  perform public.log_scansafe_audit('need_request_submitted','need_request',v_request_id::text,
    jsonb_build_object('group_id',v_group_id,'space_code',v_space.space_code,'priority',v_priority,'item_count',jsonb_array_length(v_items)));
  return public.scansafe_need_request_json(v_request_id);
end;
$function$;

CREATE OR REPLACE FUNCTION public.scansafe_ops_update_need_base(p_request_id bigint, p_status text, p_response text, p_expected_version integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_request public.need_requests%rowtype;
  v_status text:=lower(btrim(coalesce(p_status,'')));
  v_response text:=btrim(coalesce(p_response,''));
  v_actor text;
begin
  if auth.uid() is null or not coalesce(public.is_staff(),false) then
    raise exception using errcode='42501',message='Only authorized staff may process needs requests';
  end if;
  select r.* into v_request from public.need_requests r where r.request_id=p_request_id for update;
  if not found then raise exception 'Needs request not found'; end if;
  if p_expected_version is null or p_expected_version<>v_request.version then
    raise exception using errcode='40001',message='This request was updated by another staff member. Refresh before saving';
  end if;
  if length(v_response)>1000 then raise exception 'Response must be at most 1000 characters'; end if;
  if v_status not in ('pending','preparing','ready_for_pickup','for_delivery','provided','unavailable') then raise exception 'Invalid needs request status'; end if;
  if v_status='unavailable' and v_response='' then raise exception 'Explain why the request is unavailable'; end if;
  if v_status<>v_request.status and not (
    (v_request.status='pending' and v_status in ('preparing','unavailable'))
    or (v_request.status='preparing' and v_status in ('ready_for_pickup','for_delivery','unavailable'))
    or (v_request.status in ('ready_for_pickup','for_delivery') and v_status in ('provided','unavailable'))
  ) then raise exception 'This status transition is not allowed'; end if;
  if v_status=v_request.status and v_response=v_request.response then
    return public.scansafe_need_request_json(v_request.request_id);
  end if;
  select coalesce(nullif(full_name,''),'Shelter staff') into v_actor from public.profiles where id=auth.uid();
  update public.need_requests set status=v_status,response=v_response,version=version+1,updated_at=now(),
    provided_at=case when v_status='provided' then coalesce(provided_at,now()) else null end,
    provided_by=case when v_status='provided' then coalesce(provided_by,auth.uid()) else null end
  where request_id=p_request_id;
  insert into public.need_request_events(request_id,from_status,to_status,response,actor_id,actor_name)
  values(p_request_id,v_request.status,v_status,v_response,auth.uid(),coalesce(v_actor,'Shelter staff'));
  insert into public.notifications(created_by,recipient_id,title,message,notification_level,status,audience,category)
  values(auth.uid(),v_request.owner_id,'Needs Request #'||p_request_id||' Updated',
    'Your needs request is now '||replace(v_status,'_',' ')||case when v_response='' then '.' else '. '||v_response end,
    'info','active','specific','system');
  perform public.log_scansafe_audit('need_request_updated','need_request',p_request_id::text,
    jsonb_build_object('from_status',v_request.status,'to_status',v_status,'version',v_request.version+1));
  return public.scansafe_need_request_json(p_request_id);
end;
$function$;

CREATE OR REPLACE FUNCTION public.scansafe_random_barcode_candidate()
 RETURNS text
 LANGUAGE sql
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select lpad(((('x' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 12))
    ::bit(48)::bigint) % 1000000000000)::text, 12, '0');
$function$;

CREATE OR REPLACE FUNCTION public.scansafe_readmission_my_stay_base()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'auth'
AS $function$
declare
  v_uid uuid := auth.uid();
  v_group_id bigint;
  v_status text;
  v_row public.scansafe_operation_stays%rowtype;
  v_operation_name text;
  v_space text;
  v_shelter text;
  v_assignment_status text;
  v_duration bigint;
begin
  if v_uid is null then
    raise exception using errcode='42501',message='Sign in to view your shelter stay';
  end if;

  select e.group_id,e.current_status
    into v_group_id,v_status
  from public.evacuees e
  where e.auth_user_id=v_uid
  order by e.evacuee_id desc
  limit 1;

  if v_group_id is null then
    return null;
  end if;

  select st.*
    into v_row
  from public.scansafe_operation_stays st
  where st.group_id=v_group_id
  order by st.admitted_at desc,st.stay_id desc
  limit 1;

  if not found then
    return null;
  end if;

  select o.name
    into v_operation_name
  from public.scansafe_operations o
  where o.operation_id=v_row.operation_id;

  select
    coalesce(s.space_name,s.space_code),
    sh.shelter_name,
    a.assignment_status
  into v_space,v_shelter,v_assignment_status
  from public.accommodation_assignments a
  join public.accommodation_spaces s on s.space_id=a.space_id
  left join public.shelters sh on sh.shelter_id=s.shelter_id
  where a.operation_id=v_row.operation_id
    and a.group_id=v_group_id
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
    'operation_name',v_operation_name,
    'group_id',v_group_id,
    'stay_status',v_row.status,
    'account_status',v_status,
    'arrival_time',v_row.checked_in_at,
    'departure_time',v_row.released_at,
    'stay_duration_seconds',v_duration,
    'space_name',v_space,
    'shelter_name',v_shelter,
    'assignment_status',v_assignment_status
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.scansafe_readmission_release_base(p_group_id bigint, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_reason text := btrim(coalesce(p_reason,''));
  v_result jsonb;
  v_stay public.scansafe_operation_stays%rowtype;
  v_assignment public.accommodation_assignments%rowtype;
  v_space text;
  v_shelter text;
  v_duration bigint;
  v_recipient uuid;
begin
  if auth.uid() is null or not coalesce(public.is_staff(),false) then
    raise exception using errcode='42501', message='Staff access is required';
  end if;

  if length(v_reason) not between 1 and 500 then
    raise exception 'A release reason is required (1-500 characters)';
  end if;

  perform 1
  from public.evacuee_groups
  where group_id=p_group_id
  for update;

  if not found then
    raise exception 'Evacuee group was not found';
  end if;

  select *
    into v_assignment
  from public.accommodation_assignments
  where group_id=p_group_id
    and assignment_status='active'
  order by assigned_at desc,assignment_id desc
  limit 1
  for update;

  if not found then
    raise exception 'This evacuee/group has no active accommodation to release';
  end if;

  -- Existing operation-safe release logic closes assignment and occupancy.
  v_result := public.scansafe_lifecycle_release_base(p_group_id);

  select *
    into v_stay
  from public.scansafe_operation_stays
  where operation_id=v_assignment.operation_id
    and group_id=p_group_id
  limit 1;

  select coalesce(s.space_name,s.space_code),sh.shelter_name
    into v_space,v_shelter
  from public.accommodation_spaces s
  left join public.shelters sh on sh.shelter_id=s.shelter_id
  where s.space_id=v_assignment.space_id;

  v_duration := case
    when v_stay.checked_in_at is null then null
    else greatest(0,extract(epoch from (coalesce(v_stay.released_at,now())-v_stay.checked_in_at))::bigint)
  end;

  for v_recipient in
    select distinct e.auth_user_id
    from public.evacuees e
    where e.group_id=p_group_id
      and e.auth_user_id is not null
  loop
    insert into public.notifications(
      created_by,recipient_id,title,message,
      notification_level,status,audience,category
    )
    values(
      auth.uid(),
      v_recipient,
      'Shelter stay released',
      'Your shelter stay has ended. Departure time: '||
        to_char(coalesce(v_stay.released_at,now()),'Mon DD, YYYY HH12:MI AM')||
        case when v_space is not null then '. Previous space: '||v_space else '' end||
        '. Your ScanSafe account and history remain available.',
      'info','active','specific','accommodation'
    );
  end loop;

  perform public.log_scansafe_audit(
    'evacuee_released',
    'group',
    p_group_id::text,
    jsonb_build_object(
      'operation_id',v_assignment.operation_id,
      'assignment_id',v_assignment.assignment_id,
      'reason',v_reason,
      'arrival_time',v_stay.checked_in_at,
      'departure_time',v_stay.released_at,
      'stay_duration_seconds',v_duration,
      'previous_space',v_space
    )
  );

  return coalesce(v_result,'{}'::jsonb) || jsonb_build_object(
    'released',true,
    'group_id',p_group_id,
    'operation_id',v_assignment.operation_id,
    'assignment_id',v_assignment.assignment_id,
    'reason',v_reason,
    'arrival_time',v_stay.checked_in_at,
    'departure_time',v_stay.released_at,
    'stay_duration_seconds',v_duration,
    'previous_space',v_space,
    'shelter_name',v_shelter,
    'status','released'
  );
end;
$function$;
