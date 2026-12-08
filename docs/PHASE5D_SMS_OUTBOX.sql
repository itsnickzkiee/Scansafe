-- Phase 5D: opt-in operational SMS outbox. No backfill and no automatic external send.
create table scansafe_private.sms_preferences(
 owner_id uuid primary key,
 number text not null check(number ~ '^09[0-9]{9}$'),
 enabled boolean not null,
 updated_at timestamptz not null default now()
);
create table scansafe_private.sms_outbox(
 sms_id bigint generated always as identity primary key,
 notification_id bigint not null references public.notifications(notification_id),
 owner_id uuid not null,
 consent_at timestamptz not null,
 kind text not null check(kind in ('approval','accommodation','pickup','urgent')),
 status text not null default 'queued' check(status in ('queued','processing','provider_queued','provider_pending','network_sent','failed','refunded','uncertain','cancelled')),
 created_at timestamptz not null default now(),
 expires_at timestamptz not null,
 claimed_at timestamptz,
 claimed_by uuid,
 claim_token uuid,
 provider_id text,
 updated_at timestamptz not null default now(),
 unique(notification_id,owner_id)
);
alter table scansafe_private.sms_preferences enable row level security;
alter table scansafe_private.sms_outbox enable row level security;
revoke all on scansafe_private.sms_preferences,scansafe_private.sms_outbox from public,anon,authenticated;
create index scansafe_sms_queue_idx on scansafe_private.sms_outbox(status,sms_id);
create function scansafe_private.sms_number(p_owner uuid) returns text language sql stable security definer set search_path='' as $$
 select case when count(*)=1 then max(e.contact_number) filter(where e.contact_number ~ '^09[0-9]{9}$') end from public.evacuees e join public.profiles p on p.id=e.auth_user_id and p.role='evacuee' where e.auth_user_id=p_owner
$$;
create function scansafe_private.sms_preference() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare n text; p scansafe_private.sms_preferences%rowtype;
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'evacuee' then raise exception using errcode='42501',message='Evacuee account required';end if;
 n:=scansafe_private.sms_number(auth.uid());
 select * into p from scansafe_private.sms_preferences where owner_id=auth.uid();
 return jsonb_build_object('viewer_id',auth.uid(),'eligible',n is not null,'masked_number',case when n is not null then '*******'||right(n,4) end,'enabled',coalesce(p.enabled and p.number=n,false));
end$$;
create function scansafe_private.set_sms_preference(p_enabled boolean,p_confirmed boolean) returns jsonb language plpgsql security definer set search_path='' as $$
declare n text;
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'evacuee' then raise exception using errcode='42501',message='Evacuee account required';end if;
 if p_enabled is null then raise exception 'Choose SMS preference';end if;
 n:=scansafe_private.sms_number(auth.uid());
 if p_enabled and (p_confirmed is distinct from true or n is null) then raise exception using errcode='22023',message='Confirm the current representative number and permission to receive operational SMS';end if;
 if p_enabled then
  insert into scansafe_private.sms_preferences(owner_id,number,enabled) values(auth.uid(),n,true)
  on conflict(owner_id) do update set number=excluded.number,enabled=true,updated_at=now() where not sms_preferences.enabled or sms_preferences.number is distinct from excluded.number;
 else
  update scansafe_private.sms_preferences set enabled=false,updated_at=now() where owner_id=auth.uid() and enabled;
  update scansafe_private.sms_outbox set status='cancelled',updated_at=now() where owner_id=auth.uid() and status='queued';
 end if;
 return scansafe_private.sms_preference();
end$$;
create function scansafe_private.enqueue_sms(p_notification bigint,p_owner uuid,p_kind text) returns void language plpgsql security definer set search_path='' as $$
begin
 insert into scansafe_private.sms_outbox(notification_id,owner_id,consent_at,kind,expires_at)
 select p_notification,p.owner_id,p.updated_at,p_kind,now()+case when p_kind='urgent' then interval '2 hours' else interval '24 hours' end
 from scansafe_private.sms_preferences p where p.owner_id=p_owner and p.enabled and p.number=scansafe_private.sms_number(p_owner)
 on conflict(notification_id,owner_id) do nothing;
end$$;
create function scansafe_private.sms_specific_notice() returns trigger language plpgsql security definer set search_path='' as $$
declare k text; rid bigint;
begin
 if new.recipient_id is null or new.audience<>'specific' or new.status<>'active' then return new;end if;
 if new.title='Registration Approved' and new.category='system' then k:='approval';
 elsif new.title='Accommodation Assignment' and new.category='accommodation' then k:='accommodation';
 elsif new.title ~ '^Needs Request #[0-9]{1,18} Updated$' and new.message like 'Your needs request is now ready for pickup%' then
  rid:=substring(new.title from '#([0-9]+)')::bigint;
  if exists(select 1 from public.need_requests r where r.request_id=rid and r.owner_id=new.recipient_id and r.status='ready_for_pickup') then k:='pickup';end if;
 end if;
 if k is not null then perform scansafe_private.enqueue_sms(new.notification_id,new.recipient_id,k);end if;
 return new;
exception when others then
 raise warning 'ScanSafe SMS enqueue failed for notification %',new.notification_id;
 return new;
end$$;
create trigger scansafe_sms_specific_notice after insert on public.notifications for each row execute function scansafe_private.sms_specific_notice();
create function scansafe_private.sms_urgent_notice() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if exists(select 1 from public.notifications n join scansafe_private.announcement_publications p using(notification_id) where n.notification_id=new.notification_id and n.status='active' and n.notification_level='urgent' and p.requires_ack and n.audience in ('all','evacuees')) then
 perform scansafe_private.enqueue_sms(new.notification_id,new.user_id,'urgent');
 end if;
 return new;
exception when others then
 raise warning 'ScanSafe urgent SMS enqueue failed for notification %',new.notification_id;
 return new;
end$$;
create trigger scansafe_sms_urgent_notice after insert on scansafe_private.announcement_recipients for each row execute function scansafe_private.sms_urgent_notice();
create function scansafe_private.sms_dashboard() returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'admin' then raise exception using errcode='42501',message='Administrator required';end if;
 return jsonb_build_object('viewer_id',auth.uid(),'jobs',(select coalesce(jsonb_agg(to_jsonb(q) order by q.sms_id desc),'[]'::jsonb) from (select s.sms_id,s.kind,case when s.status='queued' and s.expires_at<=now() then 'expired' when s.status='processing' and s.claimed_at<now()-interval '2 minutes' then 'uncertain' else s.status end status,s.created_at,s.expires_at,s.updated_at,s.notification_id,s.provider_id from scansafe_private.sms_outbox s order by s.sms_id desc limit 100) q));
end$$;
-- These two worker RPCs are server role only. Actor is a verified user ID supplied by the Edge Function.
create function scansafe_private.claim_sms(p_id bigint,p_actor uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare s scansafe_private.sms_outbox%rowtype; p scansafe_private.sms_preferences%rowtype; n public.notifications%rowtype; tok uuid:=gen_random_uuid(); msg text; rid bigint;
begin
 if not exists(select 1 from public.profiles where id=p_actor and role='admin') then raise exception using errcode='42501',message='Administrator required';end if;
 select * into s from scansafe_private.sms_outbox where sms_id=p_id for update;
 if not found or s.status<>'queued' or s.expires_at<=now() then raise exception using errcode='22023',message='SMS no longer eligible to send';end if;
 select * into p from scansafe_private.sms_preferences where owner_id=s.owner_id;
 select * into n from public.notifications where notification_id=s.notification_id;
 if not coalesce(p.enabled and p.updated_at=s.consent_at and p.number=scansafe_private.sms_number(s.owner_id),false) or n.status is distinct from 'active' then
 update scansafe_private.sms_outbox set status='cancelled',updated_at=now() where sms_id=p_id;
 return jsonb_build_object('sms_id',p_id,'status','cancelled');
 end if;
 if s.kind='pickup' then
 rid:=substring(n.title from '#([0-9]+)')::bigint;
 if not exists(select 1 from public.need_requests where request_id=rid and owner_id=s.owner_id and status='ready_for_pickup') then update scansafe_private.sms_outbox set status='cancelled',updated_at=now() where sms_id=p_id;return jsonb_build_object('sms_id',p_id,'status','cancelled');end if;
 elsif s.kind='approval' and not exists(select 1 from public.evacuees where auth_user_id=s.owner_id and approval_status='approved') then
 update scansafe_private.sms_outbox set status='cancelled',updated_at=now() where sms_id=p_id;return jsonb_build_object('sms_id',p_id,'status','cancelled');
 elsif s.kind='accommodation' and not exists(select 1 from public.evacuees e join public.accommodation_assignments a using(group_id) where e.auth_user_id=s.owner_id and a.assignment_status='active') then
 update scansafe_private.sms_outbox set status='cancelled',updated_at=now() where sms_id=p_id;return jsonb_build_object('sms_id',p_id,'status','cancelled');
 end if;
 msg:=case s.kind when 'approval' then 'ScanSafe: Your registration is approved. Open your account to view your representative barcode.' when 'accommodation' then 'ScanSafe: Your accommodation has been assigned. Open your account or ask shelter staff for your current area.' when 'pickup' then 'ScanSafe: Your assistance request is ready for pickup. Ask shelter staff for details.' else 'ScanSafe: An urgent shelter advisory is available. Check the app or contact authorized shelter staff for instructions.' end;
 update scansafe_private.sms_outbox set status='processing',claimed_at=now(),claimed_by=p_actor,claim_token=tok,updated_at=now() where sms_id=p_id;
 return jsonb_build_object('sms_id',p_id,'status','processing','number',p.number,'message',msg,'claim_token',tok);
end$$;
create function scansafe_private.finish_sms(p_id bigint,p_token uuid,p_status text,p_provider_id text) returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if p_status is null or p_status not in ('provider_queued','provider_pending','network_sent','failed','refunded','uncertain') or (p_provider_id is not null and p_provider_id !~ '^[0-9]{1,30}$') or (p_status in ('provider_queued','provider_pending','network_sent','refunded') and p_provider_id is null) then raise exception 'Invalid provider receipt';end if;
 update scansafe_private.sms_outbox set status=p_status,provider_id=p_provider_id,updated_at=now() where sms_id=p_id and status='processing' and claim_token=p_token;
 if not found then raise exception using errcode='40001',message='SMS claim no longer valid';end if;
 return jsonb_build_object('sms_id',p_id,'status',p_status);
end$$;
create function public.get_scansafe_sms_preference() returns jsonb language sql stable security invoker set search_path='' as $$select scansafe_private.sms_preference()$$;
create function public.set_scansafe_sms_preference(p_enabled boolean,p_confirmed boolean) returns jsonb language sql security invoker set search_path='' as $$select scansafe_private.set_sms_preference(p_enabled,p_confirmed)$$;
create function public.get_scansafe_sms_dashboard() returns jsonb language sql stable security invoker set search_path='' as $$select scansafe_private.sms_dashboard()$$;
-- Service role only wrapper needs definer to access private schema without broad service table grants.
create function public.claim_scansafe_sms(p_id bigint,p_actor uuid) returns jsonb language sql security definer set search_path='' as $$select scansafe_private.claim_sms(p_id,p_actor)$$;
create function public.finish_scansafe_sms(p_id bigint,p_token uuid,p_status text,p_provider_id text) returns jsonb language sql security definer set search_path='' as $$select scansafe_private.finish_sms(p_id,p_token,p_status,p_provider_id)$$;
do $$declare f regprocedure;begin
 foreach f in array array['scansafe_private.sms_number(uuid)','scansafe_private.enqueue_sms(bigint,uuid,text)','scansafe_private.sms_specific_notice()','scansafe_private.sms_urgent_notice()','scansafe_private.claim_sms(bigint,uuid)','scansafe_private.finish_sms(bigint,uuid,text,text)','public.claim_scansafe_sms(bigint,uuid)','public.finish_scansafe_sms(bigint,uuid,text,text)']::regprocedure[] loop execute format('revoke all on function %s from public,anon,authenticated',f);end loop;
 foreach f in array array['scansafe_private.sms_preference()','scansafe_private.set_sms_preference(boolean,boolean)','scansafe_private.sms_dashboard()','public.get_scansafe_sms_preference()','public.set_scansafe_sms_preference(boolean,boolean)','public.get_scansafe_sms_dashboard()']::regprocedure[] loop execute format('revoke all on function %s from public,anon,authenticated',f);execute format('grant execute on function %s to authenticated',f);end loop;
 grant execute on function public.claim_scansafe_sms(bigint,uuid),public.finish_scansafe_sms(bigint,uuid,text,text) to service_role;
end$$;
notify pgrst,'reload schema';
