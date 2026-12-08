-- Phase 3A: stable, verified member identities. No historical attendance is inferred.
create table scansafe_private.verified_household_members (
 person_id uuid primary key default gen_random_uuid(),
 evacuee_id bigint not null references public.evacuees(evacuee_id),
 group_id bigint not null references public.evacuee_groups(group_id),
 source_member_id bigint not null unique references scansafe_private.household_roster_members(member_id),
 source_submission_id bigint not null references scansafe_private.household_roster_submissions(submission_id),
 verification_id bigint not null references scansafe_private.registration_verifications(verification_id),
 verified_at timestamptz not null default now(),
 unique(evacuee_id,source_member_id)
);
create index scansafe_verified_members_group_idx on scansafe_private.verified_household_members(group_id);
alter table scansafe_private.verified_household_members enable row level security;
revoke all on scansafe_private.verified_household_members from public,anon,authenticated;
create function scansafe_private.issue_verified_member_identities()
returns trigger language plpgsql security definer set search_path='' as $$
declare v scansafe_private.registration_verifications%rowtype; s scansafe_private.household_roster_submissions%rowtype;
begin
 if new.approval_status is distinct from 'approved' or old.approval_status is not distinct from 'approved' then return new; end if;
 select * into v from scansafe_private.registration_verifications x where x.evacuee_id=new.evacuee_id and x.reviewer_id=auth.uid() and x.transaction_id=txid_current() order by x.verification_id desc limit 1;
 if not found then
  if new.registration_require_roster then raise exception 'Verified roster required before issuing individual identities'; end if;
  return new;
 end if;
 select * into s from scansafe_private.household_roster_submissions x where x.evacuee_id=new.evacuee_id and x.revision=v.roster_revision;
 if not found or s.group_id is distinct from new.group_id or s.declared_size is distinct from new.group_size then raise exception 'Verified roster no longer matches the registration'; end if;
 if exists(select 1 from scansafe_private.verified_household_members x where x.evacuee_id=new.evacuee_id and x.source_submission_id<>s.submission_id) then raise exception 'Existing member identities require authorized reconciliation'; end if;
 insert into scansafe_private.verified_household_members(evacuee_id,group_id,source_member_id,source_submission_id,verification_id)
 select new.evacuee_id,new.group_id,m.member_id,s.submission_id,v.verification_id from scansafe_private.household_roster_members m where m.submission_id=s.submission_id
 on conflict(source_member_id) do nothing;
 if (select count(*) from scansafe_private.verified_household_members x where x.evacuee_id=new.evacuee_id and x.source_submission_id=s.submission_id)<>new.group_size then raise exception 'Verified individual identity count does not match group size'; end if;
 return new;
end $$;
revoke all on function scansafe_private.issue_verified_member_identities() from public,anon,authenticated;
create trigger scansafe_issue_verified_member_identities after update of approval_status on public.evacuees for each row execute function scansafe_private.issue_verified_member_identities();

create function scansafe_private.read_verified_members(p_evacuee_id bigint default null)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare uid uuid:=auth.uid(); e public.evacuees%rowtype; latest_submission bigint; verified_submission bigint; n integer; state text; people jsonb;
begin
 if uid is null then raise exception using errcode='42501',message='Sign in required'; end if;
 if p_evacuee_id is null then
  select * into e from public.evacuees where auth_user_id=uid order by evacuee_id desc limit 1;
 else
  if not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required'; end if;
  select * into e from public.evacuees where evacuee_id=p_evacuee_id;
 end if;
 if not found then raise exception using errcode='P0002',message='Registration not found'; end if;
 select s.submission_id into latest_submission from scansafe_private.household_roster_submissions s where s.evacuee_id=e.evacuee_id order by s.revision desc limit 1;
 select x.source_submission_id into verified_submission from scansafe_private.verified_household_members x where x.evacuee_id=e.evacuee_id limit 1;
 select count(*),coalesce(jsonb_agg(jsonb_build_object('person_id',x.person_id,'full_name',m.full_name,'relationship',m.relationship,'verified_at',x.verified_at) order by m.ordinal),'[]'::jsonb) into n,people
 from scansafe_private.verified_household_members x join scansafe_private.household_roster_members m on m.member_id=x.source_member_id where x.evacuee_id=e.evacuee_id;
 state:=case when e.approval_status<>'approved' then 'awaiting_registration_approval' when n=0 then 'legacy_verification_required' when verified_submission is distinct from latest_submission or n<>e.group_size or exists(select 1 from scansafe_private.verified_household_members x where x.evacuee_id=e.evacuee_id and (x.group_id is distinct from e.group_id or x.source_submission_id is distinct from verified_submission)) then 'reconciliation_required' else 'verified' end;
 return jsonb_build_object('viewer_id',uid,'evacuee_id',e.evacuee_id,'group_id',e.group_id,'declared_size',e.group_size,'verified_count',n,'state',state,'members',case when e.approval_status='approved' then people else '[]'::jsonb end,'attendance_mode','group_legacy');
end $$;
revoke all on function scansafe_private.read_verified_members(bigint) from public,anon,authenticated;
grant execute on function scansafe_private.read_verified_members(bigint) to authenticated;
create function public.get_scansafe_verified_members(p_evacuee_id bigint default null) returns jsonb language sql stable security invoker set search_path='' as $$ select scansafe_private.read_verified_members(p_evacuee_id); $$;
revoke all on function public.get_scansafe_verified_members(bigint) from public,anon,authenticated;
grant execute on function public.get_scansafe_verified_members(bigint) to authenticated;
notify pgrst,'reload schema';
