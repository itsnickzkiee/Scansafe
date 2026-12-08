-- Local-only household coordination candidate.
create function split_stage.need_representative(p_reservation bigint) returns uuid
language plpgsql stable security invoker set search_path='' as $$
declare ids uuid[];
begin
 select array_agg(p.person_id) into ids from split_stage.placements p
 join split_stage.reservations r using(reservation_id)
 join scansafe_private.verified_household_members vm on vm.group_id=r.group_id and vm.person_id=p.person_id
 join scansafe_private.household_roster_members rm on rm.member_id=vm.source_member_id
 where p.reservation_id=p_reservation and lower(rm.relationship)='representative';
 if coalesce(cardinality(ids),0)<>1 then raise exception using errcode='22023',message='Unique verified representative required for household coordination';end if;
 return ids[1];
end$$;
revoke all on function split_stage.need_representative(bigint) from public,anon,authenticated;
do $$declare c text; begin
 select conname into strict c from pg_constraint where conrelid='public.need_requests'::regclass and contype='c' and pg_get_constraintdef(oid) like '%split_reservation_id IS NULL%' and pg_get_constraintdef(oid) like '%recipient_scope%';
 execute format('alter table public.need_requests drop constraint %I',c);
end$$;
alter table public.need_requests add constraint split_need_scope_check check(split_reservation_id is null or (recipient_scope='member' and recipient_person_id is not null) or (recipient_scope='household' and recipient_person_id is null));
CREATE OR REPLACE FUNCTION scansafe_private.submit_need_recipient(p_items jsonb, p_notes text, p_priority text, p_client_token uuid, p_recipient_scope text, p_recipient_person_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid:=auth.uid();
  v_evacuee public.evacuees%rowtype;
  v_assignment public.accommodation_assignments%rowtype; v_split bigint;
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
  v_recipient jsonb; v_roster jsonb; v_recipient_name text; v_recipient_relationship text;
begin
  if v_uid is null or not exists (select 1 from public.profiles where id=v_uid and role='evacuee') then
    raise exception using errcode='42501',message='An authenticated evacuee account is required to request needs';
  end if;
  if p_recipient_scope is null or p_recipient_scope not in ('household','member') or (p_recipient_scope='member') is distinct from (p_recipient_person_id is not null) then raise exception using errcode='22023',message='Select a valid request recipient';end if;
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
  v_payload:=jsonb_build_object('items',v_items,'notes',v_notes,'priority',v_priority,'recipient_scope',p_recipient_scope,'recipient_person_id',p_recipient_person_id);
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
  if p_recipient_scope='member' then
    v_roster:=scansafe_private.read_verified_members(null);
    if v_roster->>'state' is distinct from 'verified' or (v_roster->>'evacuee_id')::bigint is distinct from v_evacuee.evacuee_id or (v_roster->>'group_id')::bigint is distinct from v_group_id then raise exception using errcode='22023',message='Current verified household roster required for individual assistance';end if;
    select m into v_recipient from jsonb_array_elements(v_roster->'members') m where m->>'person_id'=p_recipient_person_id::text;
    if v_recipient is null then raise exception using errcode='42501',message='Recipient is not a verified member of your household';end if;
    v_recipient_name:=v_recipient->>'full_name'; v_recipient_relationship:=v_recipient->>'relationship';
  end if;
  select a.* into v_assignment from public.accommodation_assignments a
  where a.group_id=v_group_id and a.assignment_status='active'
    order by a.assigned_at desc nulls last,a.assignment_id desc limit 1 for update;
  if not found then select r.reservation_id into v_split from split_stage.reservations r where r.group_id=v_group_id and r.status='split' and r.operation_id=public.scansafe_operations_current() for update; if v_split is null then raise exception 'Waiting for accommodation assignment.'; end if; if p_recipient_scope='household' then v_roster:=scansafe_private.read_verified_members(null); if v_roster->>'state' is distinct from 'verified' or (v_roster->>'group_id')::bigint is distinct from v_group_id or (v_roster->>'evacuee_id')::bigint is distinct from v_evacuee.evacuee_id then raise exception using errcode='22023',message='Verified representative required';end if; end if; end if;
  select s.* into v_space from public.accommodation_spaces s
    where s.space_id=coalesce(v_assignment.space_id,(select p.space_id from split_stage.placements p where p.reservation_id=v_split and p.person_id=coalesce(p_recipient_person_id,split_stage.need_representative(v_split)))) and s.status<>'inactive' for share;
  if not found then raise exception 'Waiting for an active accommodation space.'; end if;

  if exists (select 1 from public.need_requests r join public.need_request_items i on i.request_id=r.request_id
    where r.group_id=v_group_id and r.status in ('pending','preparing','ready_for_pickup','for_delivery')
      and (p_recipient_scope='household' or r.recipient_scope in ('legacy_group','household') or r.recipient_person_id=p_recipient_person_id) and (i.category||':'||i.normalized_item)=any(v_keys)) then
    raise exception using errcode='P5502',message='An overlapping household or individual request already exists for one or more of these items. Check request history before submitting again.';
  end if;
  select sh.shelter_name into v_shelter_name from public.shelters sh where sh.shelter_id=v_space.shelter_id;
  v_name:=coalesce(nullif(v_evacuee.full_name,''),'Evacuee');
  insert into public.need_requests(owner_id,evacuee_id,group_id,assignment_id,split_reservation_id,space_id,
    full_name,group_size,space_code,space_name,shelter_name,notes,priority,client_token,submit_payload,recipient_scope,recipient_person_id,recipient_name,recipient_relationship)
  values(v_uid,v_evacuee.evacuee_id,v_group_id,v_assignment.assignment_id,v_split,v_space.space_id,
    v_name,v_group_size,v_space.space_code,coalesce(v_space.space_name,v_space.space_code),v_shelter_name,
    v_notes,v_priority,p_client_token,v_payload,p_recipient_scope,p_recipient_person_id,v_recipient_name,v_recipient_relationship) returning request_id into v_request_id;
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
    jsonb_build_object('group_id',v_group_id,'space_code',v_space.space_code,'priority',v_priority,'item_count',jsonb_array_length(v_items),'recipient_scope',p_recipient_scope,'recipient_person_id',p_recipient_person_id));
  return public.scansafe_need_request_json(v_request_id);
end;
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
    and a.group_id=new.group_id and a.assignment_status='active' and a.operation_id=v_operation) and not exists(select 1 from split_stage.reservations r join split_stage.placements p using(reservation_id) where r.reservation_id=new.split_reservation_id and r.group_id=new.group_id and r.operation_id=v_operation and r.status='split' and p.person_id=coalesce(new.recipient_person_id,split_stage.need_representative(new.split_reservation_id)) and p.space_id=new.space_id) then
    raise exception 'A current active accommodation assignment is required to request needs';
  end if;
  new.operation_id:=v_operation;
  return new;
end;
$function$;
create or replace function split_stage.need_handover_space(p_request bigint) returns bigint
language plpgsql security invoker set search_path='' as $$
declare r public.need_requests%rowtype; h split_stage.reservations%rowtype; room bigint;
begin
 select * into strict r from public.need_requests where request_id=p_request;
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff required';end if;
 perform 1 from public.evacuee_groups where group_id=r.group_id for update;
 select * into h from split_stage.reservations where reservation_id=r.split_reservation_id and group_id=r.group_id and operation_id=r.operation_id for update;
 if not found or h.status<>'split' or not exists(select 1 from public.scansafe_operation_stays st where st.group_id=r.group_id and st.operation_id=r.operation_id and st.status='assigned' and st.released_at is null and r.created_at>=st.admitted_at) or not exists(select 1 from public.scansafe_operations where operation_id=r.operation_id and status='active') then raise exception using errcode='40001',message='Split request placement or stay changed; reconcile with staff before handover';end if;
 select p.space_id into room from split_stage.placements p join public.accommodation_spaces s using(space_id) join public.shelters sh using(shelter_id) where p.reservation_id=h.reservation_id and p.person_id=coalesce(r.recipient_person_id,split_stage.need_representative(r.split_reservation_id)) and s.status<>'inactive' and sh.status='active';
 if room is null or room is distinct from r.space_id then raise exception using errcode='40001',message='Request location changed; reconcile before handover';end if;
 return room;
end$$;