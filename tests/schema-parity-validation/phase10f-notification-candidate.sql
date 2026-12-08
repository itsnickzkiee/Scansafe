-- Phase 10F LOCAL acceptance candidate. Do not apply to live project before Phase 11.
-- Existing Semaphore worker and legacy receipts remain unchanged.
alter table scansafe_private.sms_outbox add column delivery_provider text not null default 'semaphore' check(delivery_provider in ('semaphore','textbee'));
create function public.claim_scansafe_textbee(p_id bigint,p_actor uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare d jsonb;
begin
 d:=scansafe_private.claim_sms(p_id,p_actor);
 if d->>'status'='processing' then update scansafe_private.sms_outbox set delivery_provider='textbee' where sms_id=p_id;end if;
 return d;
end$$;
create function public.finish_scansafe_textbee(p_id bigint,p_token uuid,p_status text,p_provider_id text) returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if p_status is null or p_status not in ('provider_queued','uncertain') or (p_status='provider_queued' and (p_provider_id is null or p_provider_id !~ '^[0-9a-fA-F]{24}$')) or (p_status='uncertain' and p_provider_id is not null) then raise exception using errcode='22023',message='Invalid TextBee receipt';end if;
 update scansafe_private.sms_outbox set status=p_status,provider_id=p_provider_id,updated_at=now() where sms_id=p_id and delivery_provider='textbee' and status='processing' and claim_token=p_token;
 if not found then raise exception using errcode='40001',message='Claim changed';end if;
 return jsonb_build_object('sms_id',p_id,'status',p_status);
end$$;
-- Single opt-in installation per account for initial acceptance. Token never returned to clients.
create table scansafe_private.push_preferences(
 owner_id uuid primary key references auth.users(id) on delete cascade,
 device_token text not null unique check(length(device_token) between 20 and 4096),
 enabled boolean not null default false,
 revision bigint not null default 1,
 updated_at timestamptz not null default now()
);
create table scansafe_private.push_outbox(
 push_id bigint generated always as identity primary key,
 notification_id bigint not null references public.notifications(notification_id),
 owner_id uuid not null references auth.users(id) on delete cascade,
 consent_revision bigint not null,
 status text not null default 'queued' check(status in ('queued','processing','provider_accepted','uncertain','cancelled')),
 claim_token uuid,claimed_at timestamptz,claimed_by uuid,provider_id text,
 created_at timestamptz not null default now(),updated_at timestamptz not null default now(),
 expires_at timestamptz not null default now()+interval '1 hour',
 unique(notification_id,owner_id)
);
alter table scansafe_private.push_preferences enable row level security;
alter table scansafe_private.push_outbox enable row level security;
revoke all on scansafe_private.push_preferences,scansafe_private.push_outbox from public,anon,authenticated,service_role;
create function scansafe_private.set_push_preference(p_token text,p_enabled boolean,p_confirmed boolean) returns jsonb language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid();rev bigint;
begin
 if u is null or not exists(select 1 from public.profiles where id=u and role='evacuee') then raise exception using errcode='42501',message='Evacuee account required';end if;
 if p_enabled is null then raise exception using errcode='22023',message='Choose a preference';end if;
 if p_enabled then
  if p_confirmed is distinct from true or p_token is null or length(p_token) not between 20 and 4096 or p_token ~ '[[:space:][:cntrl:]]' then raise exception using errcode='22023',message='Confirm this device and valid registration token';end if;
  insert into scansafe_private.push_preferences(owner_id,device_token,enabled) values(u,p_token,true)
  on conflict(owner_id) do update set device_token=excluded.device_token,enabled=true,revision=push_preferences.revision+1,updated_at=now() returning revision into rev;
 else
  update scansafe_private.push_preferences set enabled=false,revision=revision+1,updated_at=now() where owner_id=u returning revision into rev;
 end if;
 update scansafe_private.push_outbox set status='cancelled',updated_at=now() where owner_id=u and status='queued';
 return jsonb_build_object('viewer_id',u,'enabled',p_enabled,'revision',coalesce(rev,0));
end$$;
create function public.stage_set_scansafe_push_preference(p_token text,p_enabled boolean,p_confirmed boolean) returns jsonb language sql security invoker set search_path='' as $$select scansafe_private.set_push_preference(p_token,p_enabled,p_confirmed)$$;
create function scansafe_private.enqueue_push_notice() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.status='active' and new.audience in ('specific','all','evacuees') then
 insert into scansafe_private.push_outbox(notification_id,owner_id,consent_revision)
 select new.notification_id,p.owner_id,p.revision from scansafe_private.push_preferences p join public.profiles pr on pr.id=p.owner_id
 where p.enabled and pr.role='evacuee' and (new.audience in ('all','evacuees') or new.recipient_id=p.owner_id)
 and exists(select 1 from public.evacuees e where e.auth_user_id=p.owner_id and e.approval_status='approved')
 on conflict(notification_id,owner_id) do nothing;
 end if;
 return new;
end$$;
create trigger phase10f_queue_push after insert on public.notifications for each row execute function scansafe_private.enqueue_push_notice();
create function public.claim_scansafe_push(p_id bigint,p_actor uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare j scansafe_private.push_outbox%rowtype;p scansafe_private.push_preferences%rowtype;n public.notifications%rowtype;t uuid:=gen_random_uuid();
begin
 if not exists(select 1 from public.profiles where id=p_actor and role='admin') then raise exception using errcode='42501',message='Administrator required';end if;
 select * into j from scansafe_private.push_outbox where push_id=p_id for update;
 if not found or j.status<>'queued' or j.expires_at<=now() then raise exception using errcode='40001',message='Push job unavailable';end if;
 select * into p from scansafe_private.push_preferences where owner_id=j.owner_id;
 select * into n from public.notifications where notification_id=j.notification_id;
 if not coalesce(p.enabled and p.revision=j.consent_revision and n.status='active' and (n.audience in ('all','evacuees') or (n.audience='specific' and n.recipient_id=j.owner_id)),false) or not exists(select 1 from public.profiles pr join public.evacuees e on e.auth_user_id=pr.id where pr.id=j.owner_id and pr.role='evacuee' and e.approval_status='approved') then
 update scansafe_private.push_outbox set status='cancelled',updated_at=now() where push_id=p_id;
 return jsonb_build_object('push_id',p_id,'status','cancelled');
 end if;
 update scansafe_private.push_outbox set status='processing',claim_token=t,claimed_at=now(),claimed_by=p_actor,updated_at=now() where push_id=p_id;
 return jsonb_build_object('push_id',p_id,'status','processing','claim_token',t,'device_token',p.device_token);
end$$;
create function public.finish_scansafe_push(p_id bigint,p_token uuid,p_status text,p_provider_id text) returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if p_status is null or p_status not in ('provider_accepted','uncertain') or (p_status='provider_accepted' and (p_provider_id is null or length(p_provider_id)>512 or p_provider_id !~ '^projects/[A-Za-z0-9_-]+/messages/[^[:space:][:cntrl:]]+$')) or (p_status='uncertain' and p_provider_id is not null) then raise exception using errcode='22023',message='Invalid FCM receipt';end if;
 update scansafe_private.push_outbox set status=p_status,provider_id=p_provider_id,updated_at=now() where push_id=p_id and claim_token=p_token and status='processing';
 if not found then raise exception using errcode='40001',message='Claim changed';end if;
 return jsonb_build_object('push_id',p_id,'status',p_status);
end$$;
create function scansafe_private.push_dashboard() returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'admin' then raise exception using errcode='42501',message='Administrator required';end if;
 return jsonb_build_object('viewer_id',auth.uid(),'jobs',(select coalesce(jsonb_agg(to_jsonb(q) order by q.push_id desc),'[]'::jsonb) from (select push_id,notification_id,case when status='queued' and expires_at<=now() then 'expired' when status='processing' and claimed_at<now()-interval '2 minutes' then 'uncertain' else status end status,provider_id,created_at,expires_at,updated_at from scansafe_private.push_outbox order by push_id desc limit 100) q));
end$$;
create function public.stage_get_scansafe_push_dashboard() returns jsonb language sql stable security invoker set search_path='' as $$select scansafe_private.push_dashboard()$$;
revoke all on function public.claim_scansafe_textbee(bigint,uuid),public.finish_scansafe_textbee(bigint,uuid,text,text),public.claim_scansafe_push(bigint,uuid),public.finish_scansafe_push(bigint,uuid,text,text),scansafe_private.enqueue_push_notice(),scansafe_private.set_push_preference(text,boolean,boolean),public.stage_set_scansafe_push_preference(text,boolean,boolean),scansafe_private.push_dashboard(),public.stage_get_scansafe_push_dashboard() from public,anon,authenticated;
grant execute on function public.claim_scansafe_textbee(bigint,uuid),public.finish_scansafe_textbee(bigint,uuid,text,text),public.claim_scansafe_push(bigint,uuid),public.finish_scansafe_push(bigint,uuid,text,text) to service_role;
grant execute on function scansafe_private.set_push_preference(text,boolean,boolean),public.stage_set_scansafe_push_preference(text,boolean,boolean),scansafe_private.push_dashboard(),public.stage_get_scansafe_push_dashboard() to authenticated;
