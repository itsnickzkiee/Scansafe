-- LOCAL/STAGING only; follows phase12-sms-broadcast-candidate.sql.
begin;
alter table scansafe_private.sms_outbox drop constraint sms_outbox_kind_check;
alter table scansafe_private.sms_outbox add constraint sms_outbox_kind_check check(kind in ('approval','accommodation','pickup','urgent','registration','correction','broadcast','checkin','checkout','readmission','closure','delivery','provided','unavailable','need_cancelled'));
create table scansafe_private.sms_transaction_events(
 notification_id bigint primary key references public.notifications(notification_id),
 owner_id uuid not null references auth.users(id),
 kind text not null,
 source_id bigint not null,
 source_stamp timestamptz not null,
 source_version int not null default 0,
 unique(owner_id,kind,source_id,source_stamp,source_version)
);
alter table scansafe_private.sms_transaction_events enable row level security;
revoke all on scansafe_private.sms_transaction_events from public,anon,authenticated;
create function scansafe_private.queue_transaction_sms(p_owner uuid,p_kind text,p_id bigint,p_stamp timestamptz,p_version int,p_notice bigint default null) returns void
language plpgsql security definer set search_path='' as $$
declare nid bigint; title text; msg text;
begin
 if p_owner is null or p_stamp is null or not exists(select 1 from scansafe_private.sms_preferences p where p.owner_id=p_owner and p.enabled and p.number=scansafe_private.sms_number(p_owner)) then return;end if;
 perform pg_advisory_xact_lock(hashtextextended(p_owner::text||':'||p_kind||':'||p_id::text,0));
 if exists(select 1 from scansafe_private.sms_transaction_events where owner_id=p_owner and kind=p_kind and source_id=p_id and source_stamp=p_stamp and source_version=p_version) then return;end if;
 title:=case p_kind when 'checkin' then 'Household arrival recorded' when 'checkout' then 'Shelter release recorded' when 'readmission' then 'Readmission recorded' else null end;
 msg:=case p_kind when 'checkin' then 'Your household check-in was recorded by authorized shelter personnel.' when 'checkout' then 'Your shelter stay was released. Check your records for the recorded departure.' when 'readmission' then 'Your household readmission was recorded. Coordinate with staff for accommodation and arrival confirmation.' else null end;
 if p_notice is null then
  if title is null then raise exception 'Existing notice required';end if;
  insert into public.notifications(created_by,recipient_id,title,message,notification_level,status,audience,category)
  values(auth.uid(),p_owner,title,msg,'info','active','specific','accommodation') returning notification_id into nid;
 else
  select notification_id into nid from public.notifications where notification_id=p_notice and recipient_id=p_owner and audience='specific' and status='active';
  if nid is null then return;end if;
 end if;
 insert into scansafe_private.sms_transaction_events values(nid,p_owner,p_kind,p_id,p_stamp,p_version);
 perform scansafe_private.enqueue_sms(nid,p_owner,p_kind);
end$$;
revoke all on function scansafe_private.queue_transaction_sms(uuid,text,bigint,timestamptz,int,bigint) from public,anon,authenticated;
create function scansafe_private.sms_stay_event() returns trigger language plpgsql security definer set search_path='' as $$
declare k text; who uuid;
begin
 if tg_op='UPDATE' then
  if new.status='released' and old.status<>'released' and new.released_at is not null then k:='checkout';
  elsif new.status='admitted' and old.status='released' and new.admitted_at>old.admitted_at and new.checked_in_at is null then k:='readmission';
  elsif new.checked_in_at is not null and old.checked_in_at is null and new.status='assigned' then k:='checkin';end if;
 elsif new.status='admitted' and exists(select 1 from public.scansafe_operation_stays s where s.group_id=new.group_id and s.stay_id<>new.stay_id and s.status='released' and s.released_at<new.admitted_at) then k:='readmission';
 end if;
 if k is null then return new;end if;
 -- Only currently approved representatives with matching consent.
 for who in select distinct e.auth_user_id from public.evacuees e join public.profiles p on p.id=e.auth_user_id and p.role='evacuee' where e.group_id=new.group_id and e.approval_status='approved' loop
  perform scansafe_private.queue_transaction_sms(who,k,new.stay_id,new.admitted_at,0);
 end loop;
 return new;
exception when others then
 raise warning 'ScanSafe stay SMS enqueue failed: stay %',new.stay_id;
 return new;
end$$;
revoke all on function scansafe_private.sms_stay_event() from public,anon,authenticated;
create trigger phase12_sms_stay_event after insert or update on public.scansafe_operation_stays for each row execute function scansafe_private.sms_stay_event();
-- Reuse the original in-app closure and assistance notifications, without another notice.
create function scansafe_private.sms_transaction_notice() returns trigger language plpgsql security definer set search_path='' as $$
declare k text; rid bigint; r public.need_requests%rowtype; op bigint; stamp timestamptz;
begin
 if new.recipient_id is null or new.audience<>'specific' or new.status<>'active' then return new;end if;
 if new.title='Evacuation stay ended' and new.category='accommodation' then
  select min(o.operation_id),min(o.closed_at) into op,stamp from public.scansafe_operations o where o.status='closed' and o.closed_at=now() and exists(select 1 from public.scansafe_operation_stays s join public.evacuees e using(group_id) where s.operation_id=o.operation_id and e.auth_user_id=new.recipient_id)
  having count(*)=1;
  if op is not null then
   -- A closure notice supersedes pending checkout for the same operation.
   update scansafe_private.sms_outbox q set status='cancelled',updated_at=now() from scansafe_private.sms_transaction_events t join public.scansafe_operation_stays s on s.stay_id=t.source_id
   where q.notification_id=t.notification_id and q.owner_id=new.recipient_id and q.status='queued' and t.kind='checkout' and s.operation_id=op;
   perform scansafe_private.queue_transaction_sms(new.recipient_id,'closure',op,stamp,0,new.notification_id);
  end if;
 elsif new.category='system' and new.title ~ '^Needs Request #[0-9]{1,18} (Updated|Cancelled)$' then
  rid:=substring(new.title from '#([0-9]+)')::bigint;
  select * into r from public.need_requests where request_id=rid and owner_id=new.recipient_id;
  if not found then return new;end if;
  if not exists(select 1 from public.need_request_events ev where ev.event_id=(select max(x.event_id) from public.need_request_events x where x.request_id=rid) and ev.to_status=r.status and ev.from_status is distinct from ev.to_status and ev.created_at=r.updated_at) then return new;end if;
  k:=case r.status when 'for_delivery' then 'delivery' when 'provided' then 'provided' when 'unavailable' then 'unavailable' when 'cancelled' then 'need_cancelled' end;
  if k is not null then perform scansafe_private.queue_transaction_sms(new.recipient_id,k,r.request_id,r.updated_at,r.version,new.notification_id);end if;
 end if;
 return new;
exception when others then
 raise warning 'ScanSafe transaction SMS enqueue failed for notification %',new.notification_id;
 return new;
end$$;
revoke all on function scansafe_private.sms_transaction_notice() from public,anon,authenticated;
create trigger phase12_sms_transaction_notice after insert on public.notifications for each row execute function scansafe_private.sms_transaction_notice();
-- Source validation at dispatch, after original consent and eligibility guards.
create function scansafe_private.transaction_sms_valid(p_notice bigint,p_owner uuid,p_kind text) returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from scansafe_private.sms_transaction_events t
 where t.notification_id=p_notice and t.owner_id=p_owner and t.kind=p_kind
 and case
 when p_kind in ('checkin','checkout','readmission') then exists(
 select 1 from public.scansafe_operation_stays s join public.evacuees e on e.group_id=s.group_id join public.scansafe_operations o on o.operation_id=s.operation_id
 where s.stay_id=t.source_id and s.admitted_at=t.source_stamp and e.auth_user_id=p_owner and e.approval_status='approved'
 and ((p_kind='checkout' and s.status='released' and s.released_at is not null and o.status='active')
 or (p_kind='checkin' and s.status='assigned' and s.checked_in_at is not null and o.status='active')
 or (p_kind='readmission' and s.status in ('admitted','assigned') and o.status='active')))
 when p_kind='closure' then exists(select 1 from public.scansafe_operations o join public.scansafe_operation_stays s using(operation_id) join public.evacuees e using(group_id)
 where o.operation_id=t.source_id and o.status='closed' and o.closed_at=t.source_stamp and e.auth_user_id=p_owner)
 else exists(select 1 from public.need_requests r where r.request_id=t.source_id and r.owner_id=p_owner and r.updated_at=t.source_stamp and r.version=t.source_version and r.status=case p_kind when 'delivery' then 'for_delivery' when 'provided' then 'provided' when 'unavailable' then 'unavailable' when 'need_cancelled' then 'cancelled' end)
 end)
$$;
revoke all on function scansafe_private.transaction_sms_valid(bigint,uuid,text) from public,anon,authenticated;
do $patch$
declare d text; old text; nxt text;
begin
 select pg_get_functiondef('scansafe_private.claim_sms(bigint,uuid)'::regprocedure) into d;
 old:=$a$ update scansafe_private.sms_outbox set status='processing',claimed_at=now(),claimed_by=p_actor,claim_token=tok,updated_at=now() where sms_id=p_id;$a$;
 nxt:=$a$ if s.kind in ('checkin','checkout','readmission','closure','delivery','provided','unavailable','need_cancelled') then
  if not scansafe_private.transaction_sms_valid(s.notification_id,s.owner_id,s.kind) then
   update scansafe_private.sms_outbox set status='cancelled',updated_at=now() where sms_id=p_id;
   return jsonb_build_object('sms_id',p_id,'status','cancelled');
  end if;
  msg:=case s.kind
   when 'checkin' then 'ScanSafe: Your household check-in was recorded by shelter personnel. Check your account for attendance records.'
   when 'checkout' then 'ScanSafe: Your shelter stay release was recorded. Your account and shelter history remain available.'
   when 'readmission' then 'ScanSafe: Your household readmission was recorded. Coordinate with shelter staff for assignment and arrival.'
   when 'closure' then 'ScanSafe: An evacuation operation you participated in has closed. Follow official barangay instructions for current safety updates.'
   when 'delivery' then 'ScanSafe: Your assistance request is marked for delivery. Coordinate with authorized shelter personnel.'
   when 'provided' then 'ScanSafe: Staff marked your assistance request as provided. Check your record and report any discrepancy.'
   when 'unavailable' then 'ScanSafe: Your assistance request is marked unavailable. Ask shelter personnel about available alternatives.'
   when 'need_cancelled' then 'ScanSafe: Your assistance request was cancelled. Check your account or ask shelter personnel for current assistance.' end;
 end if;
 update scansafe_private.sms_outbox set status='processing',claimed_at=now(),claimed_by=p_actor,claim_token=tok,updated_at=now() where sms_id=p_id;$a$;
 if strpos(d,old)=0 then raise exception 'Unexpected claim definition';end if;
 execute replace(d,old,nxt);
end $patch$;
commit;
