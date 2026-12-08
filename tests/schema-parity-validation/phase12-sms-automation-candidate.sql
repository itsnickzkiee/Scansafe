-- LOCAL CANDIDATE ONLY. Requires phase10f-notification-candidate.sql in disposable schema.
begin;
alter table scansafe_private.sms_outbox drop constraint sms_outbox_kind_check;
alter table scansafe_private.sms_outbox add constraint sms_outbox_kind_check check(kind in ('approval','accommodation','pickup','urgent','registration','correction'));
-- Extend the verified existing notification and claim contracts; preserve every old guard.
do $patch$
declare d text; old text; next text;
begin
 select pg_get_functiondef('scansafe_private.sms_specific_notice()'::regprocedure) into d;
 old:=$a$if new.title='Registration Approved' and new.category='system' then k:='approval';$a$;
 next:=$a$if new.title='Registration Approved' and new.category='system' then k:='approval';
 elsif new.title='Registration Received' and new.category='system' then k:='registration';
 elsif new.title='Registration Needs Correction' and new.category='system' then k:='correction';$a$;
 if strpos(d,old)=0 then raise exception 'Unexpected specific notice definition'; end if;
 execute replace(d,old,next);
 select pg_get_functiondef('scansafe_private.claim_sms(bigint,uuid)'::regprocedure) into d;
 old:=$a$if s.kind='pickup' then$a$;
 next:=$a$if s.kind in ('registration','correction') and not exists(select 1 from public.evacuees where auth_user_id=s.owner_id and approval_status=case when s.kind='registration' then 'pending' else 'rejected' end) then
 update scansafe_private.sms_outbox set status='cancelled',updated_at=now() where sms_id=p_id;
 return jsonb_build_object('sms_id',p_id,'status','cancelled');
 elsif s.kind='pickup' then$a$;
 if strpos(d,old)=0 then raise exception 'Unexpected claim guard';end if;
 d:=replace(d,old,next);
 old:=$a$msg:=case s.kind when 'approval'$a$;
 next:=$a$msg:=case s.kind when 'registration' then 'ScanSafe: Your registration was received. Please wait for review by authorized barangay staff.' when 'correction' then 'ScanSafe: Your registration needs correction. Open ScanSafe or contact authorized barangay staff for instructions.' when 'approval'$a$;
 if strpos(d,old)=0 then raise exception 'Unexpected message template';end if;
 execute replace(d,old,next);
end $patch$;
-- First affirmative opt-in on a recent pending registration. No retroactive blast.
create table scansafe_private.sms_registration_receipts(
 owner_id uuid primary key references auth.users(id) on delete restrict,
 notification_id bigint not null unique references public.notifications(notification_id)
);
alter table scansafe_private.sms_registration_receipts enable row level security;
revoke all on scansafe_private.sms_registration_receipts from public,anon,authenticated;
create function scansafe_private.sms_registration_optin() returns trigger
language plpgsql security definer set search_path='' as $$
declare nid bigint;
begin
 if not new.enabled or new.number is distinct from scansafe_private.sms_number(new.owner_id) then return new;end if;
 if not exists(select 1 from public.evacuees e where e.auth_user_id=new.owner_id and e.approval_status='pending' and e.registered_at>now()-interval '24 hours') then return new;end if;
 if exists(select 1 from scansafe_private.sms_registration_receipts where owner_id=new.owner_id) then return new;end if;
 insert into public.notifications(recipient_id,title,message,notification_level,status,audience,category)
 values(new.owner_id,'Registration Received','Your registration was received. Await authorized staff review.','info','active','specific','system') returning notification_id into nid;
 insert into scansafe_private.sms_registration_receipts values(new.owner_id,nid);
 return new;
end$$;
revoke all on function scansafe_private.sms_registration_optin() from public,anon,authenticated;
create trigger phase12_sms_registration_optin after insert or update on scansafe_private.sms_preferences for each row execute function scansafe_private.sms_registration_optin();
-- Explicitly authorized automation supervisor (admin id, checked on every claim).
-- Uses same claim token, consent, stale-event and provider receipt contract as manual dispatch.
create function public.stage_claim_next_scansafe_textbee(p_actor uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare job bigint; d jsonb;
begin
 if not exists(select 1 from public.profiles where id=p_actor and role='admin') then raise exception using errcode='42501',message='Automation supervisor required';end if;
 select sms_id into job from scansafe_private.sms_outbox
 where status='queued' and expires_at>now()
 order by (kind='urgent') desc,created_at,sms_id for update skip locked limit 1;
 if not found then return jsonb_build_object('status','empty');end if;
 d:=public.claim_scansafe_textbee(job,p_actor);
 return d;
end$$;
revoke all on function public.stage_claim_next_scansafe_textbee(uuid) from public,anon,authenticated;
grant execute on function public.stage_claim_next_scansafe_textbee(uuid) to service_role;
commit;
