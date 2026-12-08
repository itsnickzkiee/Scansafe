-- Phase 10C: editable planning catalog, separate from live allocation.
create table scansafe_private.accommodation_plans(
 plan_id bigint generated always as identity primary key,
 kind text not null check(kind in ('shelter','floor','space')),
 parent_id bigint references scansafe_private.accommodation_plans(plan_id),
 live_shelter_id bigint references public.shelters(shelter_id),
 code text not null check(length(code) between 1 and 30),
 name text not null check(length(name) between 1 and 150),
 location text not null check(length(location)<=250),
 capacity integer check(capacity between 1 and 10000),
 space_type text check(space_type in ('hallway','corridor','other','overflow_room')),
 accessible boolean,
 version integer not null default 1 check(version>0),
 archived boolean not null default false,
 updated_at timestamptz not null default now(),
 updated_by uuid not null,
 check((kind='shelter' and parent_id is null and live_shelter_id is null) or
 (kind='floor' and ((parent_id is null)<>(live_shelter_id is null))) or
 (kind='space' and parent_id is not null and live_shelter_id is null)),
 check((kind='space' and capacity is not null and space_type is not null and accessible is not null) or (kind<>'space' and capacity is null and space_type is null and accessible is null))
);
create unique index scansafe_plan_code_unique on scansafe_private.accommodation_plans(kind,coalesce(parent_id,0),coalesce(live_shelter_id,0),upper(code)) where not archived;
alter table scansafe_private.accommodation_plans enable row level security;
revoke all on scansafe_private.accommodation_plans from public,anon,authenticated;
create table scansafe_private.accommodation_plan_events(
 event_id bigint generated always as identity primary key,
 plan_id bigint references scansafe_private.accommodation_plans(plan_id),
 space_id bigint references public.accommodation_spaces(space_id),
 actor_id uuid not null,
 action text not null check(action in ('create','edit','archive','deactivate','reactivate')),
 before_record jsonb, after_record jsonb not null,
 reason text not null check(length(reason) between 1 and 300),
 created_at timestamptz not null default now(),
 check((plan_id is null)<>(space_id is null))
);
alter table scansafe_private.accommodation_plan_events enable row level security;
revoke all on scansafe_private.accommodation_plan_events from public,anon,authenticated;
create function scansafe_private.accommodation_catalog() returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'admin' then raise exception using errcode='42501',message='Administrator required';end if;
 return jsonb_build_object('viewer_id',auth.uid(),
 'plans',(select coalesce(jsonb_agg(to_jsonb(p)-'updated_by' order by p.plan_id),'[]'::jsonb) from scansafe_private.accommodation_plans p),
 'shelters',(select coalesce(jsonb_agg(to_jsonb(q) order by q.shelter_id),'[]'::jsonb) from (select sh.shelter_id,sh.shelter_name,sh.status,sh.total_capacity master_capacity,sh.current_occupancy master_occupancy,coalesce(sum(s.capacity) filter(where s.status<>'inactive'),0) live_capacity,coalesce(sum(s.current_occupancy) filter(where s.status<>'inactive'),0) live_reserved from public.shelters sh left join public.accommodation_spaces s using(shelter_id) group by sh.shelter_id) q),
 'spaces',(select coalesce(jsonb_agg(to_jsonb(q) order by q.space_id),'[]'::jsonb) from (select s.space_id,s.shelter_id,s.space_code,coalesce(s.space_name,s.space_code) space_name,s.capacity,s.current_occupancy reserved,s.status,s.accessible,s.is_primary,s.space_type, (select count(*) from public.accommodation_assignments a where a.space_id=s.space_id and a.assignment_status='active') active_assignments,
 coalesce((select e.action='deactivate' from scansafe_private.accommodation_plan_events e where e.space_id=s.space_id order by e.event_id desc limit 1),false) managed_inactive,
 coalesce((select max(e.event_id) from scansafe_private.accommodation_plan_events e where e.space_id=s.space_id),0) revision
 from public.accommodation_spaces s) q),
 'history',(select coalesce(jsonb_agg(to_jsonb(q) order by q.event_id desc),'[]'::jsonb) from (select event_id,plan_id,space_id,action,reason,created_at from scansafe_private.accommodation_plan_events order by event_id desc limit 50) q));
end$$;
create function scansafe_private.save_accommodation_plan(p_id bigint,p_version integer,p_kind text,p_parent bigint,p_shelter bigint,p_code text,p_name text,p_location text,p_capacity integer,p_type text,p_accessible boolean,p_reason text,p_archive boolean) returns jsonb language plpgsql security definer set search_path='' as $$
declare oldrow scansafe_private.accommodation_plans%rowtype; r scansafe_private.accommodation_plans%rowtype; why text:=btrim(coalesce(p_reason,'')); c text:=upper(btrim(coalesce(p_code,''))); nm text:=btrim(coalesce(p_name,'')); loc text:=btrim(coalesce(p_location,'')); act text;
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'admin' then raise exception using errcode='42501',message='Administrator required';end if;
 if length(why) not between 1 and 300 or p_archive is null then raise exception using errcode='22023',message='Record a planning reason';end if;
 -- Serialize catalog hierarchy edits, not operational allocation.
 perform pg_advisory_xact_lock(1363433560::bigint);
 if p_id is not null then
  select * into oldrow from scansafe_private.accommodation_plans where plan_id=p_id for update;
  if not found or oldrow.version is distinct from p_version or oldrow.archived then raise exception using errcode='40001',message='Plan changed or archived; refresh';end if;
  if p_kind is distinct from oldrow.kind or p_parent is distinct from oldrow.parent_id or p_shelter is distinct from oldrow.live_shelter_id then raise exception 'Draft hierarchy cannot be moved; archive and recreate';end if;
 elsif p_version is distinct from 0 or p_archive then raise exception 'Invalid new draft revision';end if;
 if p_archive then
  if exists(select 1 from scansafe_private.accommodation_plans where parent_id=p_id and not archived) then raise exception using errcode='22023',message='Archive child drafts first';end if;
  update scansafe_private.accommodation_plans set archived=true,version=version+1,updated_by=auth.uid(),updated_at=now() where plan_id=p_id returning * into r;
  act:='archive';
 else
  if p_kind is null or p_kind not in ('shelter','floor','space') or c !~ '^[A-Z0-9][A-Z0-9_-]{0,29}$' or length(nm) not between 1 and 150 or length(loc) not between 1 and 250 then raise exception using errcode='22023',message='Check code, name and location';end if;
  if p_kind='shelter' then
   if p_parent is not null or p_shelter is not null then raise exception 'Shelter must be a root draft';end if;
  elsif p_kind='floor' then
   if (p_parent is null)=(p_shelter is null) or (p_parent is not null and not exists(select 1 from scansafe_private.accommodation_plans where plan_id=p_parent and kind='shelter' and not archived)) or (p_shelter is not null and not exists(select 1 from public.shelters where shelter_id=p_shelter)) then raise exception 'Choose a live shelter or draft shelter for the floor';end if;
  elsif p_parent is null or p_shelter is not null or not exists(select 1 from scansafe_private.accommodation_plans where plan_id=p_parent and kind='floor' and not archived) then raise exception 'Choose a draft floor for the space';end if;
  if p_kind='space' then
   if p_capacity is null or p_capacity not between 1 and 10000 or p_type is null or p_type not in ('hallway','corridor','other','overflow_room') or p_accessible is null then raise exception using errcode='22023',message='Enter proposed capacity, space type and accessibility';end if;
  elsif p_capacity is not null or p_type is not null or p_accessible is not null then raise exception 'Only space drafts have proposed capacity';end if;
  if p_id is null then
   insert into scansafe_private.accommodation_plans(kind,parent_id,live_shelter_id,code,name,location,capacity,space_type,accessible,updated_by) values(p_kind,p_parent,p_shelter,c,nm,loc,p_capacity,p_type,p_accessible,auth.uid()) returning * into r;act:='create';
  else
   update scansafe_private.accommodation_plans set code=c,name=nm,location=loc,capacity=p_capacity,space_type=p_type,accessible=p_accessible,version=version+1,updated_by=auth.uid(),updated_at=now() where plan_id=p_id returning * into r;act:='edit';
  end if;
 end if;
 insert into scansafe_private.accommodation_plan_events(plan_id,actor_id,action,before_record,after_record,reason) values(r.plan_id,auth.uid(),act,case when p_id is not null then to_jsonb(oldrow) end,to_jsonb(r),why);
 return jsonb_build_object('viewer_id',auth.uid(),'plan',to_jsonb(r)-'updated_by');
end$$;
create function scansafe_private.change_live_space_availability(p_space bigint,p_revision bigint,p_capacity integer,p_status text,p_enable boolean,p_reason text,p_confirmed boolean) returns jsonb language plpgsql security definer set search_path='' as $$
declare s public.accommodation_spaces%rowtype; r public.accommodation_spaces%rowtype; v bigint; last_action text; why text:=btrim(coalesce(p_reason,'')); evt bigint;
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'admin' then raise exception using errcode='42501',message='Administrator required';end if;
 if p_confirmed is distinct from true or p_enable is null or length(why) not between 1 and 300 then raise exception using errcode='22023',message='Confirm physical inspection and reason';end if;
 perform pg_advisory_xact_lock(1363433499::bigint);
 select * into s from public.accommodation_spaces where space_id=p_space for update;
 select event_id,action into v,last_action from scansafe_private.accommodation_plan_events where space_id=p_space order by event_id desc limit 1;
 if s.space_id is null or coalesce(v,0) is distinct from p_revision or s.capacity is distinct from p_capacity or s.status is distinct from p_status then raise exception using errcode='40001',message='Space changed; refresh';end if;
 if s.current_occupancy<>0 or exists(select 1 from public.accommodation_assignments where space_id=p_space and assignment_status='active') then raise exception using errcode='22023',message='Occupied or reserved spaces cannot change availability';end if;
 if p_enable then
  if s.status<>'inactive' or last_action is distinct from 'deactivate' or not exists(select 1 from public.shelters where shelter_id=s.shelter_id and status='active') then raise exception 'Only a previously managed inactive space in an active shelter may be reopened';end if;
 else
  if s.status='inactive' then raise exception 'Space already inactive';end if;
 end if;
 update public.accommodation_spaces set status=case when p_enable then 'available' else 'inactive' end where space_id=p_space returning * into r;
 insert into scansafe_private.accommodation_plan_events(space_id,actor_id,action,before_record,after_record,reason) values(s.space_id,auth.uid(),case when p_enable then 'reactivate' else 'deactivate' end,to_jsonb(s),to_jsonb(r),why) returning event_id into evt;
 perform public.log_scansafe_audit('space_availability_changed','space',s.space_id::text,jsonb_build_object('previous',s.status,'next',r.status,'reason',why));
 return jsonb_build_object('viewer_id',auth.uid(),'space_id',s.space_id,'status',r.status,'revision',evt,'reserved',r.current_occupancy);
end$$;
create function public.get_scansafe_accommodation_catalog() returns jsonb language sql stable security invoker set search_path='' as $$select scansafe_private.accommodation_catalog()$$;
create function public.save_scansafe_accommodation_plan(p_id bigint,p_version integer,p_kind text,p_parent bigint,p_shelter bigint,p_code text,p_name text,p_location text,p_capacity integer,p_type text,p_accessible boolean,p_reason text,p_archive boolean) returns jsonb language sql security invoker set search_path='' as $$select scansafe_private.save_accommodation_plan(p_id,p_version,p_kind,p_parent,p_shelter,p_code,p_name,p_location,p_capacity,p_type,p_accessible,p_reason,p_archive)$$;
create function public.change_scansafe_space_availability(p_space bigint,p_revision bigint,p_capacity integer,p_status text,p_enable boolean,p_reason text,p_confirmed boolean) returns jsonb language sql security invoker set search_path='' as $$select scansafe_private.change_live_space_availability(p_space,p_revision,p_capacity,p_status,p_enable,p_reason,p_confirmed)$$;
do $$declare f regprocedure;begin
 foreach f in array array['scansafe_private.accommodation_catalog()','scansafe_private.save_accommodation_plan(bigint,integer,text,bigint,bigint,text,text,text,integer,text,boolean,text,boolean)','scansafe_private.change_live_space_availability(bigint,bigint,integer,text,boolean,text,boolean)','public.get_scansafe_accommodation_catalog()','public.save_scansafe_accommodation_plan(bigint,integer,text,bigint,bigint,text,text,text,integer,text,boolean,text,boolean)','public.change_scansafe_space_availability(bigint,bigint,integer,text,boolean,text,boolean)']::regprocedure[] loop execute format('revoke all on function %s from public,anon,authenticated',f);execute format('grant execute on function %s to authenticated',f);end loop;
end$$;
notify pgrst,'reload schema';
