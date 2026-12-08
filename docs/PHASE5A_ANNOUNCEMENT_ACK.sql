-- Phase 5A: explicit in-app acknowledgment and publish-time audience accounting.
create table scansafe_private.announcement_publications(
 notification_id bigint primary key references public.notifications(notification_id),
 requires_ack boolean not null,
 published_at timestamptz not null default now()
);
create table scansafe_private.announcement_recipients(
 notification_id bigint not null references scansafe_private.announcement_publications(notification_id),
 user_id uuid not null,
 acknowledged_at timestamptz,
 primary key(notification_id,user_id)
);
alter table scansafe_private.announcement_publications enable row level security;
alter table scansafe_private.announcement_recipients enable row level security;
revoke all on scansafe_private.announcement_publications,scansafe_private.announcement_recipients from public,anon,authenticated;
create index scansafe_announcement_recipient_uid on scansafe_private.announcement_recipients(user_id,notification_id);
create or replace function public.send_scansafe_announcement(p_title text,p_message text,p_audience text default 'evacuees',p_level text default 'info',p_category text default 'announcement') returns bigint language plpgsql security definer set search_path='' as $$
declare nid bigint; t text:=btrim(coalesce(p_title,'')); m text:=btrim(coalesce(p_message,''));
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Authorized staff required';end if;
 if length(t) not between 1 and 100 or length(m) not between 1 and 1500 or p_audience is null or p_audience not in ('all','evacuees','staff') or p_level is null or p_level not in ('info','warning','urgent') or p_category is null or p_category not in ('announcement','emergency','accommodation','system') or (p_category='emergency' and p_level<>'urgent') then raise exception using errcode='22023',message='Invalid announcement title, body, audience or severity';end if;
 insert into public.notifications(created_by,recipient_id,title,message,notification_level,status,audience,category) values(auth.uid(),null,t,m,p_level,'active',p_audience,p_category) returning notification_id into nid;
 insert into scansafe_private.announcement_publications(notification_id,requires_ack) values(nid,p_level='urgent');
 insert into scansafe_private.announcement_recipients(notification_id,user_id)
 select nid,p.id from public.profiles p where p.role in ('admin','staff','evacuee') and (p_audience='all' or p_audience='evacuees' and p.role='evacuee' or p_audience='staff' and p.role in ('admin','staff'));
 perform public.log_scansafe_audit('announcement_published','notification',nid::text,jsonb_build_object('audience',p_audience,'severity',p_level,'requires_ack',p_level='urgent'));
 return nid;
end$$;
revoke all on function public.send_scansafe_announcement(text,text,text,text,text) from public,anon,authenticated;
grant execute on function public.send_scansafe_announcement(text,text,text,text,text) to authenticated;
create function scansafe_private.acknowledge_announcement(p_notification_id bigint) returns jsonb language plpgsql security definer set search_path='' as $$
declare stamp timestamptz;
begin
 if auth.uid() is null then raise exception using errcode='42501',message='Sign in required';end if;
 -- Reuse the stricter visibility check; acknowledging is explicit, not merely opening.
 perform public.mark_scansafe_center_notification_read(p_notification_id);
 if not exists(select 1 from scansafe_private.announcement_publications p join scansafe_private.announcement_recipients r using(notification_id) where p.notification_id=p_notification_id and p.requires_ack and r.user_id=auth.uid()) then raise exception using errcode='42501',message='Acknowledgment is not available for this account';end if;
 update scansafe_private.announcement_recipients set acknowledged_at=coalesce(acknowledged_at,now()) where notification_id=p_notification_id and user_id=auth.uid() returning acknowledged_at into stamp;
 return jsonb_build_object('owner_id',auth.uid(),'notification_id',p_notification_id,'acknowledged_at',stamp);
end$$;
revoke all on function scansafe_private.acknowledge_announcement(bigint) from public,anon,authenticated;
grant execute on function scansafe_private.acknowledge_announcement(bigint) to authenticated;
create function public.acknowledge_scansafe_announcement(p_notification_id bigint) returns jsonb language sql security invoker set search_path='' as $$select scansafe_private.acknowledge_announcement(p_notification_id)$$;
revoke all on function public.acknowledge_scansafe_announcement(bigint) from public,anon,authenticated;
grant execute on function public.acknowledge_scansafe_announcement(bigint) to authenticated;
-- Extend the canonical inbox and prioritize pending acknowledgments, even after opening.
do $$declare d text; marker text:='n.audience,n.created_at,(r.user_id is not null) as is_read';begin
 select pg_get_functiondef('public.get_scansafe_notification_center()'::regprocedure) into d;
 if strpos(d,marker)=0 then raise exception 'Notification center definition changed';end if;
 d:=replace(d,marker,marker||', coalesce(p.requires_ack and ar.user_id is not null,false) as requires_ack, ar.acknowledged_at');
 d:=replace(d,'from public.notifications n','from public.notifications n left join scansafe_private.announcement_publications p on p.notification_id=n.notification_id left join scansafe_private.announcement_recipients ar on ar.notification_id=n.notification_id and ar.user_id=v_uid');
 d:=replace(d,'order by is_read,created_at desc,notification_id desc','order by (requires_ack and acknowledged_at is null) desc,is_read,created_at desc,notification_id desc');
 d:=replace(d,'''unread_count'',','''pending_ack_count'',(select count(*) from visible where requires_ack and acknowledged_at is null), ''unread_count'',');
 execute d;
end$$;
-- Legacy inbox must not allow staff to read another user's private notification.
create or replace function public.get_my_scansafe_notifications() returns jsonb language sql stable security definer set search_path='' as $$select public.get_scansafe_notification_center()->'items'$$;
create or replace function public.mark_scansafe_notification_read(p_notification_id bigint) returns void language sql security definer set search_path='' as $$select public.mark_scansafe_center_notification_read(p_notification_id)$$;
revoke all on function public.get_my_scansafe_notifications(),public.mark_scansafe_notification_read(bigint) from public,anon,authenticated;
grant execute on function public.get_my_scansafe_notifications(),public.mark_scansafe_notification_read(bigint) to authenticated;
create function scansafe_private.announcement_tracking() returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
 return jsonb_build_object('viewer_id',auth.uid(),'publications',(select coalesce(jsonb_agg(to_jsonb(x) order by x.notification_id desc),'[]'::jsonb) from (
 select n.notification_id,n.title,n.audience,n.notification_level,n.created_at,n.status,p.requires_ack,
 (select count(*) from scansafe_private.announcement_recipients ar where ar.notification_id=n.notification_id) intended_count,
 (select count(*) from scansafe_private.announcement_recipients ar join public.notification_reads r on r.notification_id=ar.notification_id and r.user_id=ar.user_id where ar.notification_id=n.notification_id) opened_count,
 (select count(*) from scansafe_private.announcement_recipients ar where ar.notification_id=n.notification_id and ar.acknowledged_at is not null) acknowledged_count
 from scansafe_private.announcement_publications p join public.notifications n using(notification_id) order by n.notification_id desc limit 100
 ) x));
end$$;
revoke all on function scansafe_private.announcement_tracking() from public,anon,authenticated;
grant execute on function scansafe_private.announcement_tracking() to authenticated;
create function public.get_scansafe_announcement_tracking() returns jsonb language sql stable security invoker set search_path='' as $$select scansafe_private.announcement_tracking()$$;
revoke all on function public.get_scansafe_announcement_tracking() from public,anon,authenticated;
grant execute on function public.get_scansafe_announcement_tracking() to authenticated;
notify pgrst,'reload schema';
