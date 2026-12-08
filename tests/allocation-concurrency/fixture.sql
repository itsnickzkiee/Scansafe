-- Isolated synthetic fixture only. Never apply to production.
-- Selected function definitions copied verbatim from deployed ScanSafe on 2026-12-06.
-- This is not the complete Supabase schema: identity, suitability, audit, roster helpers use synthetic stubs.
create schema auth;
create schema scansafe_private;
create table public.shelters(shelter_id bigint primary key,shelter_name text not null,status text not null);
create table public.evacuee_groups(group_id bigint primary key,group_size integer not null,needs_access boolean not null default false);
create table public.evacuees(evacuee_id bigint primary key,group_id bigint references public.evacuee_groups,full_name text,approval_status text,current_status text,auth_user_id uuid);
create table public.barcodes(evacuee_id bigint references public.evacuees,status text);
create table public.scansafe_operations(operation_id bigint primary key,status text not null);
create table public.accommodation_spaces(space_id bigint primary key,shelter_id bigint references public.shelters,space_code text not null,space_name text,capacity integer not null check(capacity>=0),current_occupancy integer not null default 0 check(current_occupancy>=0),status text not null,is_primary boolean not null,space_type text not null,accessible boolean not null);
create table public.accommodation_assignments(assignment_id bigint generated always as identity primary key,group_id bigint not null references public.evacuee_groups,space_id bigint not null references public.accommodation_spaces,assigned_by uuid,assignment_status text not null,override_flag boolean not null default false,operation_id bigint references public.scansafe_operations,occupant_count integer,space_snapshot jsonb,assigned_at timestamptz default now(),completed_at timestamptz);
create unique index ux_one_active_assignment_per_group on public.accommodation_assignments(group_id) where assignment_status='active';
create table public.scansafe_operation_stays(operation_id bigint,group_id bigint,group_size integer,full_name text,members jsonb,status text,primary key(operation_id,group_id));
create table public.notifications(created_by uuid,recipient_id uuid,title text,message text,notification_level text,status text,audience text,category text);
create table public.fixture_audit(action text,entity_type text,entity_id text,payload jsonb);
create table scansafe_private.manual_allocation_reviews(assignment_id bigint primary key references public.accommodation_assignments,group_id bigint not null,operation_id bigint not null,space_id bigint not null,actor_id uuid not null,reason text not null check(length(reason) between 1 and 500),reviewed_recommendation jsonb not null,reviewed_space jsonb not null,created_at timestamptz not null default now());
-- Stubbed helpers: only deterministic synthetic staff and fictional roster facts.
create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('fixture.actor',true),'')::uuid$$;
create function public.is_staff() returns boolean language sql stable as $$select auth.uid() in ('00000000-0000-4000-8000-000000000001'::uuid,'00000000-0000-4000-8000-000000000002'::uuid)$$;
create function scansafe_private.group_suitability(bigint) returns jsonb language sql stable as $$select jsonb_build_object('roster_state','verified','requires_accessibility',needs_access) from public.evacuee_groups where group_id=$1$$;
create function public.scansafe_operations_members(bigint) returns jsonb language sql stable as $$select '[]'::jsonb$$;
create function public.log_scansafe_audit(text,text,text,jsonb) returns void language sql as $$insert into public.fixture_audit values($1,$2,$3,$4)$$;
set check_function_bodies=false;
CREATE OR REPLACE FUNCTION scansafe_private.assert_space_reservations(p_space bigint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s public.accommodation_spaces%rowtype; reserved bigint;
begin
 select * into s from public.accommodation_spaces where space_id=p_space for update;
 if not found then
  if exists(select 1 from public.accommodation_assignments where space_id=p_space and assignment_status='active') then raise exception using errcode='23514',message='Active reservation has no space';end if;
  return;
 end if;
 select coalesce(sum(occupant_count),0) into reserved from public.accommodation_assignments where space_id=p_space and assignment_status='active';
 if s.current_occupancy<>reserved or reserved>s.capacity or (s.status='inactive' and reserved<>0) then raise exception using errcode='23514',message='Reservation and space occupancy disagree; reconcile before continuing';end if;
end$function$;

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

CREATE OR REPLACE FUNCTION public.assign_scansafe_reviewed_manual(p_group bigint, p_space bigint, p_expected_recommendation bigint, p_expected_capacity integer, p_expected_reserved integer, p_reason text, p_confirmed boolean)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$select scansafe_private.reviewed_manual_assignment(p_group,p_space,p_expected_recommendation,p_expected_capacity,p_expected_reserved,p_reason,p_confirmed)$function$;

CREATE OR REPLACE FUNCTION scansafe_private.check_assignment_reservations()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if tg_op='DELETE' then perform scansafe_private.assert_space_reservations(old.space_id);
 elsif tg_op='INSERT' then perform scansafe_private.assert_space_reservations(new.space_id);
 elsif (old.space_id,old.assignment_status,old.occupant_count) is distinct from (new.space_id,new.assignment_status,new.occupant_count) then
  perform scansafe_private.assert_space_reservations(new.space_id);
  if old.space_id<>new.space_id then perform scansafe_private.assert_space_reservations(old.space_id);end if;
 end if;
 return null;
end$function$;

CREATE OR REPLACE FUNCTION scansafe_private.check_space_reservations()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if tg_op='INSERT' then perform scansafe_private.assert_space_reservations(new.space_id);
 elsif (old.current_occupancy,old.capacity,old.status) is distinct from (new.current_occupancy,new.capacity,new.status) then perform scansafe_private.assert_space_reservations(new.space_id);end if;
 return null;
end$function$;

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

CREATE OR REPLACE FUNCTION scansafe_private.guard_assignment_suitability()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare d jsonb; s public.accommodation_spaces%rowtype;
begin
 if new.assignment_status<>'active' then return new;end if;
 d:=scansafe_private.group_suitability(new.group_id);
 if d->>'roster_state'='reconciliation_required' then raise exception using errcode='22023',message='Verified roster requires reconciliation before allocation';end if;
 select * into s from public.accommodation_spaces where space_id=new.space_id for update;
 if not found or s.status='inactive' or not ((s.is_primary and s.space_type in ('hallway','corridor','other')) or (not s.is_primary and s.space_type='overflow_room')) then raise exception 'Destination is not an eligible accommodation space';end if;
 if (d->>'requires_accessibility')::boolean and not coalesce(s.accessible,false) then raise exception using errcode='22023',message='This household requires accessible accommodation';end if;
 return new;
end$function$;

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

CREATE OR REPLACE FUNCTION scansafe_private.reviewed_manual_assignment(p_group bigint, p_space bigint, p_expected_recommendation bigint, p_expected_capacity integer, p_expected_reserved integer, p_reason text, p_confirmed boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s public.accommodation_spaces%rowtype; r jsonb; d jsonb; why text:=btrim(coalesce(p_reason,'')); op bigint; aid bigint; n integer; suitability jsonb;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 if p_confirmed is distinct from true or length(why) not between 1 and 500 or p_space is null or p_expected_recommendation is null then raise exception using errcode='22023',message='Explicit reviewed destination and reason required';end if;
 -- Serialize reviewed overrides with normal operation writers and capacity changes.
 perform pg_advisory_xact_lock(1363433499::bigint);
 op:=public.scansafe_operations_group(p_group);
 select group_size into n from public.evacuee_groups where group_id=p_group for update;
 if n is null or n<1 then raise exception 'Invalid group';end if;
 select * into s from public.accommodation_spaces where space_id=p_space for update;
 if not found or s.capacity is distinct from p_expected_capacity or s.current_occupancy is distinct from p_expected_reserved then raise exception using errcode='40001',message='Destination changed; review again';end if;
 if s.status='inactive' or not s.is_primary or s.space_type not in ('hallway','corridor','other') or s.capacity-s.current_occupancy<n or not exists(select 1 from public.shelters where shelter_id=s.shelter_id and status='active') or (select count(*) from public.accommodation_spaces where upper(space_code)=upper(s.space_code) and is_primary and status<>'inactive')<>1 then raise exception using errcode='22023',message='Destination not uniquely eligible';end if;
 perform scansafe_private.assert_space_reservations(s.space_id);
 r:=public.gbeaa_recommend_space(p_group);
 if r->>'recommended' is distinct from 'true' or (r->>'space_id')::bigint is distinct from p_expected_recommendation or (r->>'group_size')::integer is distinct from n then raise exception using errcode='40001',message='GBEAA recommendation changed; review again';end if;
 suitability:=scansafe_private.group_suitability(p_group);
 if suitability->>'roster_state'='reconciliation_required' or (suitability->>'requires_accessibility')::boolean and not s.accessible then raise exception using errcode='22023',message='Destination does not meet household suitability';end if;
 d:=public.scansafe_ops_manual_base(p_group,s.space_code);
 aid:=(d->>'assignment_id')::bigint;
 if aid is null or (d->>'space_id')::bigint is distinct from s.space_id then raise exception 'Assignment result mismatch';end if;
 update public.accommodation_assignments set override_flag=true where assignment_id=aid and group_id=p_group and operation_id=op and assignment_status='active';
 if not found then raise exception 'Assignment audit not confirmed';end if;
 update public.evacuees set current_status='accommodated' where group_id=p_group and coalesce(lower(replace(current_status,'-','_')),'') not in ('released','checked_in','checkedin');
 insert into scansafe_private.manual_allocation_reviews(assignment_id,group_id,operation_id,space_id,actor_id,reason,reviewed_recommendation,reviewed_space) values(aid,p_group,op,s.space_id,auth.uid(),why,r,to_jsonb(s));
 perform public.log_scansafe_audit('manual_assignment_reviewed','group',p_group::text,jsonb_build_object('assignment_id',aid,'space_id',s.space_id,'recommended_space_id',p_expected_recommendation,'reason',why,'override_flag',true));
 perform scansafe_private.assert_space_reservations(s.space_id);
 return d||jsonb_build_object('viewer_id',auth.uid(),'assigned',true,'override_flag',true,'operation_id',op,'recommended_space_id',p_expected_recommendation);
end$function$;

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

set check_function_bodies=true;
create trigger aa_scansafe_guard_assignment_suitability before insert on public.accommodation_assignments for each row execute function scansafe_private.guard_assignment_suitability();
create trigger scansafe_operations_assignment before insert or update on public.accommodation_assignments for each row execute function public.scansafe_operations_assignment();
create trigger trg_notify_scansafe_assignment after insert on public.accommodation_assignments for each row execute function public.notify_scansafe_assignment();
create constraint trigger scansafe_assignment_balance after insert or update or delete on public.accommodation_assignments deferrable initially deferred for each row execute function scansafe_private.check_assignment_reservations();
create constraint trigger scansafe_space_balance after insert or update on public.accommodation_spaces deferrable initially deferred for each row execute function scansafe_private.check_space_reservations();
