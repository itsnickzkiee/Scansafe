-- LOCAL/STAGING candidate only; apply after phase12-sms-automation-candidate.sql.
begin;
alter table scansafe_private.sms_outbox drop constraint sms_outbox_kind_check;
alter table scansafe_private.sms_outbox add constraint sms_outbox_kind_check check(kind in ('approval','accommodation','pickup','urgent','registration','correction','broadcast'));
create table scansafe_private.sms_broadcasts(
 notification_id bigint primary key references public.notifications(notification_id),
 actor_id uuid not null references auth.users(id), request_token uuid not null,
 title text not null, body text not null, severity text not null, category text not null,
 scope text not null check(scope in ('registered','approved')),
 sms_body text, expected_count int not null, queued_count int not null default 0,
 unique(actor_id,request_token)
);
alter table scansafe_private.sms_broadcasts enable row level security;
revoke all on scansafe_private.sms_broadcasts from public,anon,authenticated;
-- One eligible representative per distinct normalized number; no phone numbers returned to UI.
create or replace function scansafe_private.sms_broadcast_candidates(p_scope text)
returns table(owner_id uuid,consent_at timestamptz) language sql stable security definer set search_path='' as $$
 select distinct on(p.number) p.owner_id,p.updated_at
 from scansafe_private.sms_preferences p join public.profiles pr on pr.id=p.owner_id and pr.role='evacuee'
 join public.evacuees e on e.auth_user_id=p.owner_id
 where p.enabled and p.number ~ '^09[0-9]{9}$' and p.number=scansafe_private.sms_number(p.owner_id)
 and (p_scope='registered' or p_scope='approved' and e.approval_status='approved')
 order by p.number,p.owner_id
$$;
revoke all on function scansafe_private.sms_broadcast_candidates(text) from public,anon,authenticated;
create or replace function scansafe_private.preview_sms_broadcast(p_scope text) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare c int;
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'admin' then raise exception using errcode='42501',message='Administrator required';end if;
 if p_scope is null or p_scope not in ('registered','approved') then raise exception using errcode='22023',message='Invalid recipient scope';end if;
 select count(*) into c from scansafe_private.sms_broadcast_candidates(p_scope);
 return jsonb_build_object('owner_id',auth.uid(),'scope',p_scope,'eligible_numbers',c,'limit',200);
end$$;
create or replace function public.stage_preview_scansafe_sms_broadcast(p_scope text) returns jsonb language sql stable security invoker set search_path='' as $$ select scansafe_private.preview_sms_broadcast(p_scope) $$;
create function scansafe_private.publish_sms_broadcast(p_token uuid,p_title text,p_body text,p_level text,p_category text,p_scope text,p_sms text,p_expected int) returns jsonb language plpgsql security definer set search_path='' as $$
declare a uuid:=auth.uid(); t text:=btrim(coalesce(p_title,'')); b text:=btrim(coalesce(p_body,'')); msg text:=nullif(btrim(coalesce(p_sms,'')),''); nid bigint; c int; old scansafe_private.sms_broadcasts%rowtype;
begin
 if a is null or public.current_user_role() is distinct from 'admin' then raise exception using errcode='42501',message='Administrator required';end if;
 if p_token is null or p_scope is null or p_scope not in ('registered','approved') or p_expected is null or p_expected not between 0 and 200 or p_level is null or p_level not in ('info','warning','urgent') or p_category is null or p_category not in ('announcement','emergency','accommodation','system') or (p_category='emergency' and p_level<>'urgent') or length(t) not between 1 and 100 or length(b) not between 1 and 1500 or (p_level='urgent' and (msg is null or p_scope<>'registered')) or (msg is null and p_expected<>0) or (msg is not null and (length(msg)>150 or msg !~ '^[A-Za-z0-9 .,!?;:()/''-]+$')) then raise exception using errcode='22023',message='Invalid announcement or SMS. Urgent broadcast requires all registered recipients and short SMS content.';end if;
 perform pg_advisory_xact_lock(hashtextextended(a::text||':'||p_token::text,0));
 select * into old from scansafe_private.sms_broadcasts where actor_id=a and request_token=p_token;
 if found then
  if (old.title,old.body,old.severity,old.category,old.scope,old.sms_body,old.expected_count) is distinct from (t,b,p_level,p_category,p_scope,msg,p_expected) then raise exception using errcode='22023',message='Request token already used with different content';end if;
  return jsonb_build_object('owner_id',a,'notification_id',old.notification_id,'queued_count',old.queued_count,'request_token',p_token);
 end if;
 -- Existing in-app publication, audience snapshot, audit and acknowledgment are preserved.
 nid:=public.send_scansafe_announcement(t,b,'evacuees',p_level,p_category);
 insert into scansafe_private.sms_broadcasts(notification_id,actor_id,request_token,title,body,severity,category,scope,sms_body,expected_count)
 values(nid,a,p_token,t,b,p_level,p_category,p_scope,msg,p_expected);
 -- Legacy urgent trigger already queued jobs for this publication. Reconcile within same transaction.
 if msg is not null then
  insert into scansafe_private.sms_outbox(notification_id,owner_id,consent_at,kind,expires_at)
  select nid,cand.owner_id,cand.consent_at,case when p_level='urgent' then 'urgent' else 'broadcast' end,now()+case when p_level='urgent' then interval '2 hours' else interval '24 hours' end
  from scansafe_private.sms_broadcast_candidates(p_scope) cand join scansafe_private.announcement_recipients r on r.notification_id=nid and r.user_id=cand.owner_id
  on conflict(notification_id,owner_id) do nothing;
 end if;
 update scansafe_private.sms_outbox s set status='cancelled',updated_at=now()
 where s.notification_id=nid and s.status='queued' and (msg is null or not exists(select 1 from scansafe_private.sms_broadcast_candidates(p_scope) x where x.owner_id=s.owner_id and x.consent_at=s.consent_at));
 select count(*) into c from scansafe_private.sms_outbox where notification_id=nid and status='queued';
 if c<>p_expected then raise exception using errcode='40001',message='Eligible recipient count changed. Review a new preview.';end if;
 update scansafe_private.sms_broadcasts set queued_count=c where notification_id=nid;
 return jsonb_build_object('owner_id',a,'notification_id',nid,'queued_count',c,'request_token',p_token);
end$$;
create function public.stage_publish_scansafe_sms_broadcast(p_token uuid,p_title text,p_body text,p_level text,p_category text,p_scope text,p_sms text,p_expected int) returns jsonb language sql security invoker set search_path='' as $$select scansafe_private.publish_sms_broadcast(p_token,p_title,p_body,p_level,p_category,p_scope,p_sms,p_expected)$$;
revoke all on function scansafe_private.preview_sms_broadcast(text),public.stage_preview_scansafe_sms_broadcast(text),scansafe_private.publish_sms_broadcast(uuid,text,text,text,text,text,text,int),public.stage_publish_scansafe_sms_broadcast(uuid,text,text,text,text,text,text,int) from public,anon,authenticated;
grant execute on function scansafe_private.preview_sms_broadcast(text),public.stage_preview_scansafe_sms_broadcast(text),scansafe_private.publish_sms_broadcast(uuid,text,text,text,text,text,text,int),public.stage_publish_scansafe_sms_broadcast(uuid,text,text,text,text,text,text,int) to authenticated;
-- Re-check publication membership, scope and number at claim; exact previewed content, never arbitrary caller text.
do $patch$
declare d text; old text; nxt text;
begin
 select pg_get_functiondef('scansafe_private.claim_sms(bigint,uuid)'::regprocedure) into d;
 old:=$a$ update scansafe_private.sms_outbox set status='processing',claimed_at=now(),claimed_by=p_actor,claim_token=tok,updated_at=now() where sms_id=p_id;$a$;
 nxt:=$a$ if exists(select 1 from scansafe_private.sms_broadcasts where notification_id=s.notification_id) then
  if not exists(select 1 from scansafe_private.sms_broadcasts b join scansafe_private.announcement_recipients r using(notification_id)
    where b.notification_id=s.notification_id and r.user_id=s.owner_id and b.sms_body is not null and s.kind in ('broadcast','urgent')
    and exists(select 1 from scansafe_private.sms_broadcast_candidates(b.scope) c where c.owner_id=s.owner_id and c.consent_at=s.consent_at)) then
   update scansafe_private.sms_outbox set status='cancelled',updated_at=now() where sms_id=p_id;
   return jsonb_build_object('sms_id',p_id,'status','cancelled');
  end if;
  select 'ScanSafe: '||b.sms_body into msg from scansafe_private.sms_broadcasts b where b.notification_id=s.notification_id;
 elsif s.kind='broadcast' then
  update scansafe_private.sms_outbox set status='cancelled',updated_at=now() where sms_id=p_id;
  return jsonb_build_object('sms_id',p_id,'status','cancelled');
 end if;
 update scansafe_private.sms_outbox set status='processing',claimed_at=now(),claimed_by=p_actor,claim_token=tok,updated_at=now() where sms_id=p_id;$a$;
 if strpos(d,old)=0 then raise exception 'Unexpected claim definition';end if;
 execute replace(d,old,nxt);
end $patch$;
commit;
