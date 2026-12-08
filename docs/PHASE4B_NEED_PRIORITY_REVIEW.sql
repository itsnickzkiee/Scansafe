-- Phase 4B: operational priority review, not clinical triage.
alter table public.need_requests
 add column staff_priority text check(staff_priority in ('normal','high','urgent')),
 add column priority_reviewed_at timestamptz,
 add column priority_reviewed_by uuid,
 add column priority_review_reason text,
 add constraint scansafe_priority_review_shape check(
 (staff_priority is null and priority_reviewed_at is null and priority_reviewed_by is null and priority_review_reason is null)
 or (staff_priority is not null and priority_reviewed_at is not null and priority_reviewed_by is not null and priority_review_reason is not null and length(btrim(priority_review_reason)) between 1 and 500)
 );
create table scansafe_private.need_priority_reviews(
 review_id bigint generated always as identity primary key,
 request_id bigint not null references public.need_requests(request_id),
 previous_priority text check(previous_priority in ('normal','high','urgent')),
 reviewed_priority text not null check(reviewed_priority in ('normal','high','urgent')),
 requester_priority text not null check(requester_priority in ('normal','urgent')),
 reason text not null check(length(btrim(reason)) between 1 and 500),
 reviewed_by uuid not null,
 reviewer_name text not null,
 reviewed_at timestamptz not null default now(),
 request_version integer not null,
 unique(request_id,request_version)
);
alter table scansafe_private.need_priority_reviews enable row level security;
revoke all on scansafe_private.need_priority_reviews from public,anon,authenticated;
-- Extend existing internal request serializer; staff/owner callers retain their existing authorization.
do $$
declare d text; marker text:='''items'',coalesce((select jsonb_agg';
begin
 select pg_get_functiondef('public.scansafe_need_request_json(bigint)'::regprocedure) into d;
 if strpos(d,marker)=0 then raise exception 'Request serializer changed';end if;
 execute replace(d,marker,'''priority_reviews'',coalesce((select jsonb_agg(to_jsonb(p)-''request_id''-''reviewed_by'' order by p.review_id) from scansafe_private.need_priority_reviews p where p.request_id=r.request_id),''[]''::jsonb), '||marker);
end$$;
create function scansafe_private.review_need_priority(p_request_id bigint,p_expected_version integer,p_staff_priority text,p_reason text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare r public.need_requests%rowtype; v_priority text:=lower(btrim(coalesce(p_staff_priority,''))); v_reason text:=btrim(coalesce(p_reason,'')); v_actor text; op bigint;
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Only authorized staff may review priority';end if;
 if v_priority not in ('normal','high','urgent') or length(v_reason) not between 1 and 500 then raise exception using errcode='22023',message='Select operational priority and provide a reason (1-500 characters)';end if;
 op:=public.scansafe_operations_current();
 select * into r from public.need_requests where request_id=p_request_id for update;
 if not found then raise exception 'Request not found';end if;
 if p_expected_version is distinct from r.version then raise exception using errcode='40001',message='Request changed. Refresh before reviewing priority';end if;
 if r.operation_id is distinct from op or r.status not in ('pending','preparing','ready_for_pickup','for_delivery') then raise exception using errcode='22023',message='Only active requests in the current operation can be reviewed';end if;
 if r.staff_priority is not distinct from v_priority and r.priority_review_reason is not distinct from v_reason then raise exception using errcode='22023',message='This priority review is already recorded';end if;
 select coalesce(nullif(full_name,''),'Shelter staff') into v_actor from public.profiles where id=auth.uid();
 update public.need_requests set staff_priority=v_priority,priority_review_reason=v_reason,priority_reviewed_by=auth.uid(),priority_reviewed_at=now(),version=version+1,updated_at=now() where request_id=r.request_id;
 insert into scansafe_private.need_priority_reviews(request_id,previous_priority,reviewed_priority,requester_priority,reason,reviewed_by,reviewer_name,request_version)
 values(r.request_id,r.staff_priority,v_priority,r.priority,v_reason,auth.uid(),coalesce(v_actor,'Shelter staff'),r.version+1);
 insert into public.notifications(created_by,recipient_id,title,message,notification_level,status,audience,category)
 values(auth.uid(),r.owner_id,'Needs request #'||r.request_id||' priority reviewed','Staff reviewed your operational request priority. View the request for details. For immediate emergencies, contact shelter personnel directly.','info','active','specific','system');
 perform public.log_scansafe_audit('need_priority_reviewed','need_request',r.request_id::text,jsonb_build_object('previous_priority',r.staff_priority,'reviewed_priority',v_priority,'requester_priority',r.priority,'version',r.version+1));
 return public.scansafe_need_request_json(r.request_id);
end$$;
revoke all on function scansafe_private.review_need_priority(bigint,integer,text,text) from public,anon,authenticated;
grant execute on function scansafe_private.review_need_priority(bigint,integer,text,text) to authenticated;
create function public.review_scansafe_need_priority(p_request_id bigint,p_expected_version integer,p_staff_priority text,p_reason text)
returns jsonb language sql security invoker set search_path='' as $$select scansafe_private.review_need_priority(p_request_id,p_expected_version,p_staff_priority,p_reason)$$;
revoke all on function public.review_scansafe_need_priority(bigint,integer,text,text) from public,anon,authenticated;
grant execute on function public.review_scansafe_need_priority(bigint,integer,text,text) to authenticated;
notify pgrst,'reload schema';
