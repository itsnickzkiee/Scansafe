-- Staging-only scheduler gate. Apply after reviewed SMS candidates. No cron job created.
begin;
create table scansafe_private.sms_auto_control (
 singleton boolean primary key default true check(singleton),
 enabled boolean not null default false,
 enabled_at timestamptz,
 daily_limit integer not null default 10 check(daily_limit between 1 and 10),
 check(not enabled or enabled_at is not null)
);
insert into scansafe_private.sms_auto_control(singleton) values(true);
create table scansafe_private.sms_auto_test_recipients (
 owner_id uuid primary key references auth.users(id),
 approved_number text not null check(approved_number ~ '^09[0-9]{9}$'),
 approved_at timestamptz not null default now()
);
create table scansafe_private.sms_auto_attempts (
 sms_id bigint primary key references scansafe_private.sms_outbox(sms_id),
 claimed_at timestamptz not null default now()
);
alter table scansafe_private.sms_auto_control enable row level security;
alter table scansafe_private.sms_auto_test_recipients enable row level security;
alter table scansafe_private.sms_auto_attempts enable row level security;
revoke all on scansafe_private.sms_auto_control,scansafe_private.sms_auto_test_recipients,scansafe_private.sms_auto_attempts from public,anon,authenticated,service_role;
-- Reuse original eligibility/claim validation, but only automatic claims from explicit test recipients.
create or replace function public.stage_claim_next_scansafe_textbee(p_actor uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare cfg scansafe_private.sms_auto_control%rowtype; job bigint; d jsonb;
begin
 if not exists(select 1 from public.profiles where id=p_actor and role='admin') then raise exception using errcode='42501',message='Automation supervisor required';end if;
 select * into cfg from scansafe_private.sms_auto_control where singleton for update;
 if not found or not cfg.enabled then return jsonb_build_object('status','paused');end if;
 -- Serialize automatic claims. Stop on unreconciled processing or ambiguous outcomes.
 if exists(select 1 from scansafe_private.sms_auto_attempts a join scansafe_private.sms_outbox s using(sms_id) where s.status in ('processing','uncertain')) then return jsonb_build_object('status','review_required');end if;
 if exists(select 1 from scansafe_private.sms_auto_attempts where claimed_at>now()-interval '1 minute') then return jsonb_build_object('status','rate_limited');end if;
 if (select count(*) from scansafe_private.sms_auto_attempts where (claimed_at at time zone 'Asia/Manila')::date=(now() at time zone 'Asia/Manila')::date)>=cfg.daily_limit then return jsonb_build_object('status','budget_exhausted');end if;
 select s.sms_id into job from scansafe_private.sms_outbox s
 join scansafe_private.sms_auto_test_recipients r on r.owner_id=s.owner_id
 join scansafe_private.sms_preferences p on p.owner_id=s.owner_id
 where s.status='queued' and s.expires_at>now() and s.created_at>=cfg.enabled_at and s.created_at>=r.approved_at
 and p.enabled and p.number=r.approved_number and p.number=scansafe_private.sms_number(s.owner_id)
 order by (s.kind='urgent') desc,s.created_at,s.sms_id for update of s skip locked limit 1;
 if not found then return jsonb_build_object('status','empty');end if;
 d:=public.claim_scansafe_textbee(job,p_actor);
 if d->>'status'='processing' then
  if d->>'number' is distinct from (select r.approved_number from scansafe_private.sms_auto_test_recipients r join scansafe_private.sms_outbox s on s.owner_id=r.owner_id where s.sms_id=job) then raise exception 'Test recipient changed';end if;
  insert into scansafe_private.sms_auto_attempts(sms_id) values(job);
 end if;
 return d;
end$$;
revoke all on function public.stage_claim_next_scansafe_textbee(uuid) from public,anon,authenticated;
grant execute on function public.stage_claim_next_scansafe_textbee(uuid) to service_role;
commit;
