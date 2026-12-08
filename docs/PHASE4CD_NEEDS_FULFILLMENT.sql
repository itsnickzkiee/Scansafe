-- Phase 4C/4D: personnel accountability and append-only item fulfillment.
alter table public.need_requests
 add column fulfillment_tracking boolean not null default false,
 add column assigned_staff_id uuid,
 add column assigned_staff_name text,
 add column staff_assigned_at timestamptz,
 add constraint scansafe_need_staff_shape check(
 (assigned_staff_id is null and assigned_staff_name is null and staff_assigned_at is null)
 or (assigned_staff_id is not null and assigned_staff_name is not null and staff_assigned_at is not null)
 );
-- New requests and pending legacy requests use tracking. Historical completed quantities remain unknown.
alter table public.need_requests alter column fulfillment_tracking set default true;
update public.need_requests set fulfillment_tracking=true where status='pending';
create table scansafe_private.need_staff_assignments(
 event_id bigint generated always as identity primary key,
 request_id bigint not null references public.need_requests(request_id),
 previous_staff_id uuid, previous_staff_name text,
 staff_id uuid not null, staff_name text not null,
 assigned_by uuid not null, actor_name text not null,
 reason text not null check(length(btrim(reason)) between 1 and 500),
 created_at timestamptz not null default now(), request_version integer not null,
 unique(request_id,request_version)
);
create table scansafe_private.need_item_fulfillments(
 fulfillment_id bigint generated always as identity primary key,
 request_id bigint not null references public.need_requests(request_id),
 item_id bigint not null references public.need_request_items(item_id),
 quantity numeric not null check(quantity>0 and quantity<=10000 and quantity=round(quantity,2)),
 method text not null check(method in ('pickup','delivery')),
 confirmed_by uuid not null, actor_name text not null,
 note text not null check(length(btrim(note)) between 1 and 500),
 created_at timestamptz not null default now(), request_version integer not null,
 unique(request_id,request_version)
);
alter table scansafe_private.need_staff_assignments enable row level security;
alter table scansafe_private.need_item_fulfillments enable row level security;
revoke all on scansafe_private.need_staff_assignments,scansafe_private.need_item_fulfillments from public,anon,authenticated;
create index scansafe_need_fulfillments_item_idx on scansafe_private.need_item_fulfillments(item_id);
create function scansafe_private.need_staff_options() returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 return jsonb_build_object('viewer_id',auth.uid(),'can_assign',public.current_user_role()='admin','personnel',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'name',full_name,'role',role) order by full_name,id),'[]'::jsonb) from public.profiles where role in ('admin','staff')));
end$$;
revoke all on function scansafe_private.need_staff_options() from public,anon,authenticated;
grant execute on function scansafe_private.need_staff_options() to authenticated;
create function public.get_scansafe_need_staff_options() returns jsonb language sql stable security invoker set search_path='' as $$select scansafe_private.need_staff_options()$$;
revoke all on function public.get_scansafe_need_staff_options() from public,anon,authenticated;
grant execute on function public.get_scansafe_need_staff_options() to authenticated;
-- Serializer extends existing owner/staff reads; snapshots survive personnel changes.
do $$
declare d text; marker text:='''items'',coalesce((select jsonb_agg(to_jsonb(i)-''request_id''-''normalized_item'' order by i.item_id)';
begin
 select pg_get_functiondef('public.scansafe_need_request_json(bigint)'::regprocedure) into d;
 if strpos(d,marker)=0 then raise exception 'Request serializer changed';end if;
 execute replace(d,marker,'''staff_assignment_events'',coalesce((select jsonb_agg(to_jsonb(x)-''request_id''-''assigned_by'' order by x.event_id) from scansafe_private.need_staff_assignments x where x.request_id=r.request_id),''[]''::jsonb), ''fulfillment_events'',coalesce((select jsonb_agg(to_jsonb(f)-''request_id''-''confirmed_by'' order by f.fulfillment_id) from scansafe_private.need_item_fulfillments f where f.request_id=r.request_id),''[]''::jsonb), ''items'',coalesce((select jsonb_agg((to_jsonb(i)-''request_id''-''normalized_item'')||jsonb_build_object(''fulfilled_quantity'',case when r.fulfillment_tracking then coalesce((select sum(f.quantity) from scansafe_private.need_item_fulfillments f where f.item_id=i.item_id and f.request_id=r.request_id),0) else null end) order by i.item_id)');
end$$;
create function scansafe_private.assign_need_staff(p_request_id bigint,p_expected_version integer,p_staff_id uuid,p_reason text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare r public.need_requests%rowtype; op bigint; v_name text; v_actor text; v_reason text:=btrim(coalesce(p_reason,''));
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'admin' then raise exception using errcode='42501',message='Administrator access required';end if;
 if p_staff_id is null or length(v_reason) not between 1 and 500 then raise exception using errcode='22023',message='Select responsible personnel and enter a reason';end if;
 op:=public.scansafe_operations_current();
 select * into r from public.need_requests where request_id=p_request_id for update;
 if not found then raise exception 'Request not found';end if;
 if r.version is distinct from p_expected_version then raise exception using errcode='40001',message='Request changed; refresh before assigning';end if;
 if r.operation_id is distinct from op or r.status not in ('pending','preparing','ready_for_pickup','for_delivery') then raise exception 'Only active requests in the current operation may be assigned';end if;
 if not r.fulfillment_tracking and r.status<>'pending' then raise exception 'Legacy in-progress request requires reconciliation before item tracking';end if;
 select full_name into v_name from public.profiles where id=p_staff_id and role in ('admin','staff') for share;
 if not found or nullif(btrim(v_name),'') is null then raise exception 'Select a valid staff or admin account';end if;
 if r.assigned_staff_id is not distinct from p_staff_id then raise exception 'Personnel already assigned';end if;
 select full_name into v_actor from public.profiles where id=auth.uid();
 update public.need_requests set assigned_staff_id=p_staff_id,assigned_staff_name=v_name,staff_assigned_at=now(),fulfillment_tracking=true,version=version+1,updated_at=now() where request_id=r.request_id;
 insert into scansafe_private.need_staff_assignments(request_id,previous_staff_id,previous_staff_name,staff_id,staff_name,assigned_by,actor_name,reason,request_version)
 values(r.request_id,r.assigned_staff_id,r.assigned_staff_name,p_staff_id,v_name,auth.uid(),coalesce(v_actor,'Administrator'),v_reason,r.version+1);
 perform public.log_scansafe_audit('need_staff_assigned','need_request',r.request_id::text,jsonb_build_object('staff_id',p_staff_id,'previous_staff_id',r.assigned_staff_id,'version',r.version+1));
 return public.scansafe_need_request_json(r.request_id);
end$$;
revoke all on function scansafe_private.assign_need_staff(bigint,integer,uuid,text) from public,anon,authenticated;
grant execute on function scansafe_private.assign_need_staff(bigint,integer,uuid,text) to authenticated;
create function public.assign_scansafe_need_staff(p_request_id bigint,p_expected_version integer,p_staff_id uuid,p_reason text) returns jsonb language sql security invoker set search_path='' as $$select scansafe_private.assign_need_staff(p_request_id,p_expected_version,p_staff_id,p_reason)$$;
revoke all on function public.assign_scansafe_need_staff(bigint,integer,uuid,text) from public,anon,authenticated;
grant execute on function public.assign_scansafe_need_staff(bigint,integer,uuid,text) to authenticated;
-- Existing status RPC is still the canonical state machine. Protect every tracked transition.
create function scansafe_private.guard_need_fulfillment_status() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if not old.fulfillment_tracking or new.status is not distinct from old.status or new.status='cancelled' then return new;end if;
 if auth.uid() is null or not coalesce(public.is_staff(),false) or old.assigned_staff_id is null or (auth.uid()<>old.assigned_staff_id and public.current_user_role()<>'admin') or not exists(select 1 from public.profiles where id=old.assigned_staff_id and role in ('admin','staff')) then raise exception using errcode='42501',message='Assign responsible personnel before updating tracked fulfillment';end if;
 if new.status='provided' and (not exists(select 1 from public.need_request_items where request_id=old.request_id) or exists(select 1 from public.need_request_items i where i.request_id=old.request_id and i.quantity<>coalesce((select sum(f.quantity) from scansafe_private.need_item_fulfillments f where f.request_id=i.request_id and f.item_id=i.item_id),0))) then raise exception using errcode='22023',message='Record all delivered or collected quantities before completing the request';end if;
 return new;
end$$;
revoke all on function scansafe_private.guard_need_fulfillment_status() from public,anon,authenticated;
create trigger scansafe_guard_need_fulfillment_status before update of status on public.need_requests for each row execute function scansafe_private.guard_need_fulfillment_status();
create function scansafe_private.record_need_fulfillment(p_request_id bigint,p_expected_version integer,p_item_id bigint,p_quantity numeric,p_note text,p_confirmed boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare r public.need_requests%rowtype; i public.need_request_items%rowtype; op bigint; delivered numeric; v_actor text; v_note text:=btrim(coalesce(p_note,'')); v_method text;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 if p_confirmed is distinct from true or p_quantity is null or p_quantity<=0 or p_quantity>10000 or p_quantity<>round(p_quantity,2) or length(v_note) not between 1 and 500 then raise exception using errcode='22023',message='Confirm actual handover and enter a valid quantity and note';end if;
 op:=public.scansafe_operations_current();
 select * into r from public.need_requests where request_id=p_request_id for update;
 if not found then raise exception 'Request not found';end if;
 if r.version is distinct from p_expected_version then raise exception using errcode='40001',message='Request changed; refresh before recording fulfillment';end if;
 if not r.fulfillment_tracking or r.operation_id is distinct from op or r.status not in ('ready_for_pickup','for_delivery') then raise exception 'Request must be tracked and ready for pickup or delivery';end if;
 if r.assigned_staff_id is null or (auth.uid()<>r.assigned_staff_id and public.current_user_role()<>'admin') or not exists(select 1 from public.profiles where id=r.assigned_staff_id and role in ('admin','staff')) then raise exception using errcode='42501',message='Assigned personnel or administrator required';end if;
 if not exists(select 1 from public.accommodation_assignments a where a.group_id=r.group_id and a.operation_id=op and a.assignment_status='active') then raise exception 'No active household assignment; verify with shelter staff';end if;
 select * into i from public.need_request_items where item_id=p_item_id and request_id=r.request_id;
 if not found then raise exception 'Requested item not found';end if;
 select coalesce(sum(quantity),0) into delivered from scansafe_private.need_item_fulfillments where request_id=r.request_id and item_id=i.item_id;
 if delivered+p_quantity>i.quantity then raise exception using errcode='22023',message='Quantity exceeds remaining requested amount';end if;
 select coalesce(nullif(full_name,''),'Shelter staff') into v_actor from public.profiles where id=auth.uid();
 v_method:=case when r.status='ready_for_pickup' then 'pickup' else 'delivery' end;
 insert into scansafe_private.need_item_fulfillments(request_id,item_id,quantity,method,confirmed_by,actor_name,note,request_version)
 values(r.request_id,i.item_id,p_quantity,v_method,auth.uid(),coalesce(v_actor,'Shelter staff'),v_note,r.version+1);
 perform public.log_scansafe_audit('need_item_fulfilled','need_request',r.request_id::text,jsonb_build_object('item_id',i.item_id,'quantity',p_quantity,'method',v_method,'version',r.version+1));
 if not exists(select 1 from public.need_request_items x where x.request_id=r.request_id and x.quantity<>coalesce((select sum(f.quantity) from scansafe_private.need_item_fulfillments f where f.request_id=r.request_id and f.item_id=x.item_id),0)) then
  return public.scansafe_ops_update_need_base(r.request_id,'provided',r.response,r.version);
 end if;
 update public.need_requests set version=version+1,updated_at=now() where request_id=r.request_id;
 insert into public.notifications(created_by,recipient_id,title,message,notification_level,status,audience,category)
 values(auth.uid(),r.owner_id,'Needs request #'||r.request_id||' partially fulfilled','Staff recorded a partial handover. Check your request for quantities remaining.','info','active','specific','system');
 return public.scansafe_need_request_json(r.request_id);
end$$;
revoke all on function scansafe_private.record_need_fulfillment(bigint,integer,bigint,numeric,text,boolean) from public,anon,authenticated;
grant execute on function scansafe_private.record_need_fulfillment(bigint,integer,bigint,numeric,text,boolean) to authenticated;
create function public.record_scansafe_need_fulfillment(p_request_id bigint,p_expected_version integer,p_item_id bigint,p_quantity numeric,p_note text,p_confirmed boolean) returns jsonb language sql security invoker set search_path='' as $$select scansafe_private.record_need_fulfillment(p_request_id,p_expected_version,p_item_id,p_quantity,p_note,p_confirmed)$$;
revoke all on function public.record_scansafe_need_fulfillment(bigint,integer,bigint,numeric,text,boolean) from public,anon,authenticated;
grant execute on function public.record_scansafe_need_fulfillment(bigint,integer,bigint,numeric,text,boolean) to authenticated;
notify pgrst,'reload schema';
