-- Phase 10B: supervised enrollment of dedicated confirmed Auth accounts; staff operational suspension.
alter table public.profiles drop constraint profiles_role_check;
alter table public.profiles add constraint profiles_role_check check(role in ('admin','staff','evacuee','suspended_staff'));
create table scansafe_private.personnel_access_events(
 event_id bigint generated always as identity primary key,
 account_id uuid not null references public.profiles(id),
 actor_id uuid not null references public.profiles(id),
 from_role text not null,
 to_role text not null,
 transaction_id bigint not null,
 reason text not null check(length(reason) between 1 and 500),
 created_at timestamptz not null default now(),
 check((from_role='evacuee' and to_role='staff') or (from_role='staff' and to_role='suspended_staff') or (from_role='suspended_staff' and to_role='staff'))
);
alter table scansafe_private.personnel_access_events enable row level security;
revoke all on scansafe_private.personnel_access_events from public,anon,authenticated;
create index scansafe_personnel_access_history_idx on scansafe_private.personnel_access_events(account_id,event_id desc);
create function scansafe_private.guard_personnel_role() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.role is not distinct from old.role then return new;end if;
 if auth.uid() is null or public.current_user_role() is distinct from 'admin' or new.id=auth.uid() or not exists(select 1 from scansafe_private.personnel_access_events x where x.account_id=old.id and x.actor_id=auth.uid() and x.transaction_id=txid_current() and x.from_role=old.role and x.to_role=new.role) then raise exception using errcode='42501',message='Role changes require authorized personnel lifecycle review';end if;
 return new;
end$$;
create trigger scansafe_personnel_role_guard before update of role on public.profiles for each row execute function scansafe_private.guard_personnel_role();
-- Prevent staff or suspended staff accounts from being linked to a household through legacy registration paths.
create function scansafe_private.guard_personnel_household_link() returns trigger language plpgsql security definer set search_path='' as $$
declare r text;
begin
 if new.auth_user_id is not null and (tg_op='INSERT' or new.auth_user_id is distinct from old.auth_user_id) then
  select role into r from public.profiles where id=new.auth_user_id for share;
  if r is distinct from 'evacuee' then raise exception using errcode='42501',message='Only an evacuee profile may be linked to a household';end if;
 end if;
 return new;
end$$;
create trigger aa_scansafe_personnel_household_link before insert or update of auth_user_id on public.evacuees for each row execute function scansafe_private.guard_personnel_household_link();
create function scansafe_private.personnel_blocker(p_account uuid,p_role text) returns text language plpgsql stable security definer set search_path='' as $$
declare u auth.users%rowtype;
begin
 if p_account=auth.uid() or p_role='admin' then return 'Administrator accounts are protected';end if;
 select * into u from auth.users where id=p_account;
 if not found then return 'Authentication account unavailable';end if;
 if p_role='evacuee' then
  if u.email_confirmed_at is null or nullif(btrim(u.email),'') is null or u.is_anonymous or u.deleted_at is not null then return 'Dedicated confirmed email account required';end if;
  if u.created_at>now()-interval '15 minutes' then return 'Wait until the initial registration link window expires';end if;
  if exists(select 1 from public.evacuees e where e.auth_user_id=p_account or lower(btrim(e.email))=lower(btrim(u.email))) then return 'Household registration or email link exists; never convert a resident account';end if;
  if exists(select 1 from public.messages where sender_id=p_account or receiver_id=p_account) or exists(select 1 from public.scansafe_account_media where owner_id=p_account) or exists(select 1 from public.need_requests where owner_id=p_account) or exists(select 1 from scansafe_private.household_correction_requests where owner_id=p_account) then return 'Existing resident activity requires review';end if;
 elsif p_role='staff' then
  if exists(select 1 from public.need_requests where assigned_staff_id=p_account and status in ('pending','preparing','ready_for_pickup','for_delivery')) then return 'Reassign active assistance requests first';end if;
  if exists(select 1 from scansafe_private.personnel_duties where staff_id=p_account and cancelled_at is null and ends_at>now()) then return 'Cancel or reassign current and future duty schedules first';end if;
  if exists(select 1 from (select staff_id,ends_at from scansafe_private.support_duty order by duty_id desc limit 1) d where staff_id=p_account and ends_at>now()) then return 'Designate another support contact first';end if;
 elsif p_role='suspended_staff' then
  if u.email_confirmed_at is null or u.deleted_at is not null or (u.banned_until is not null and u.banned_until>now()) then return 'Resolve Auth account status before reactivation';end if;
 else return 'Unsupported role';end if;
 return null;
end$$;
create function scansafe_private.personnel_account_packet(p_account uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare p public.profiles%rowtype; u auth.users%rowtype; b text;
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'admin' then raise exception using errcode='42501',message='Administrator required';end if;
 select * into p from public.profiles where id=p_account;
 if not found then raise exception using errcode='P0002',message='No matching account profile';end if;
 select * into u from auth.users where id=p.id;
 b:=scansafe_private.personnel_blocker(p.id,p.role);
 return jsonb_build_object('viewer_id',auth.uid(),'account_id',p.id,'full_name',p.full_name,'role',p.role,'email',case when p.role<>'evacuee' or b is null then u.email else null end,'email_confirmed',u.email_confirmed_at is not null,'last_sign_in_at',case when p.role<>'evacuee' or b is null then u.last_sign_in_at else null end,'revision',coalesce((select max(event_id) from scansafe_private.personnel_access_events where account_id=p.id),0),'blocker',b,'history',(select coalesce(jsonb_agg(to_jsonb(q) order by q.event_id desc),'[]'::jsonb) from (select event_id,from_role,to_role,reason,created_at from scansafe_private.personnel_access_events where account_id=p.id order by event_id desc limit 30) q));
end$$;
create function scansafe_private.personnel_lifecycle_directory() returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'admin' then raise exception using errcode='42501',message='Administrator required';end if;
 return jsonb_build_object('viewer_id',auth.uid(),'items',(select coalesce(jsonb_agg(to_jsonb(q) order by q.full_name,q.account_id),'[]'::jsonb) from (select p.id account_id,p.full_name,p.role,coalesce((select max(event_id) from scansafe_private.personnel_access_events x where x.account_id=p.id),0) revision from public.profiles p where p.role in ('admin','staff','suspended_staff')) q));
end$$;
create function scansafe_private.change_personnel_access(p_account uuid,p_expected_role text,p_revision bigint,p_action text,p_email text,p_reason text,p_confirmed boolean) returns jsonb language plpgsql security definer set search_path='' as $$
declare p public.profiles%rowtype; d jsonb; dest text; why text:=btrim(coalesce(p_reason,''));
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'admin' then raise exception using errcode='42501',message='Administrator required';end if;
 if p_confirmed is distinct from true or length(why) not between 1 and 500 or p_account=auth.uid() then raise exception using errcode='22023',message='Explicit confirmation and reason required; self changes prohibited';end if;
 perform pg_advisory_xact_lock(1363433499::bigint);
 select * into p from public.profiles where id=p_account for update;
 if not found then raise exception 'Account not found';end if;
 d:=scansafe_private.personnel_account_packet(p_account);
 if p_expected_role is distinct from p.role or p_revision is distinct from (d->>'revision')::bigint then raise exception using errcode='40001',message='Account access changed; reopen review';end if;
 if d->>'blocker' is not null then raise exception using errcode='22023',message=d->>'blocker';end if;
 if p_action='enroll' and p.role='evacuee' then
  if lower(btrim(coalesce(p_email,''))) is distinct from lower(btrim(d->>'email')) then raise exception using errcode='22023',message='Confirm the exact dedicated Auth email';end if;
  dest:='staff';
 elsif p_action='suspend' and p.role='staff' then dest:='suspended_staff';
 elsif p_action='reactivate' and p.role='suspended_staff' then dest:='staff';
 else raise exception using errcode='22023',message='Unsupported role transition';end if;
 insert into scansafe_private.personnel_access_events(account_id,actor_id,from_role,to_role,transaction_id,reason) values(p.id,auth.uid(),p.role,dest,txid_current(),why);
 update public.profiles set role=dest where id=p.id;
 return scansafe_private.personnel_account_packet(p.id);
end$$;
create function public.get_scansafe_personnel_lifecycle() returns jsonb language sql stable security invoker set search_path='' as $$select scansafe_private.personnel_lifecycle_directory()$$;
create function public.get_scansafe_personnel_account(p_account uuid) returns jsonb language sql stable security invoker set search_path='' as $$select scansafe_private.personnel_account_packet(p_account)$$;
create function public.change_scansafe_personnel_access(p_account uuid,p_expected_role text,p_revision bigint,p_action text,p_email text,p_reason text,p_confirmed boolean) returns jsonb language sql security invoker set search_path='' as $$select scansafe_private.change_personnel_access(p_account,p_expected_role,p_revision,p_action,p_email,p_reason,p_confirmed)$$;
do $$declare f regprocedure;begin
 foreach f in array array['scansafe_private.guard_personnel_role()','scansafe_private.guard_personnel_household_link()','scansafe_private.personnel_blocker(uuid,text)']::regprocedure[] loop execute format('revoke all on function %s from public,anon,authenticated',f);end loop;
 foreach f in array array['scansafe_private.personnel_lifecycle_directory()','scansafe_private.personnel_account_packet(uuid)','scansafe_private.change_personnel_access(uuid,text,bigint,text,text,text,boolean)','public.get_scansafe_personnel_lifecycle()','public.get_scansafe_personnel_account(uuid)','public.change_scansafe_personnel_access(uuid,text,bigint,text,text,text,boolean)']::regprocedure[] loop execute format('revoke all on function %s from public,anon,authenticated',f);execute format('grant execute on function %s to authenticated',f);end loop;
end$$;
notify pgrst,'reload schema';
