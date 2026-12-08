-- Phase 10A: contact-only revisions and reviewed identity correction requests.
create table scansafe_private.household_contact_updates(
 contact_update_id bigint generated always as identity primary key,
 evacuee_id bigint not null references public.evacuees(evacuee_id),
 group_id bigint not null, owner_id uuid not null,
 revision integer not null check(revision>0),
 roster_revision integer not null check(roster_revision>=0),
 primary_contact text not null check(primary_contact ~ '^09[0-9]{9}$'),
 created_at timestamptz not null default now(),
 unique(evacuee_id,revision)
);
create table scansafe_private.household_correction_requests(
 request_id bigint generated always as identity primary key,
 evacuee_id bigint not null references public.evacuees(evacuee_id),
 group_id bigint not null, owner_id uuid not null,
 roster_revision integer not null check(roster_revision>=0),
 category text not null check(category in ('identity','household_size','assistance','barcode','other')),
 reason text not null check(length(reason) between 1 and 500),
 status text not null default 'pending' check(status in ('pending','acknowledged')),
 created_at timestamptz not null default now(),
 reviewed_at timestamptz, reviewed_by uuid, review_note text
);
create unique index scansafe_one_pending_correction on scansafe_private.household_correction_requests(evacuee_id) where status='pending';
alter table scansafe_private.household_contact_updates enable row level security;
alter table scansafe_private.household_correction_requests enable row level security;
revoke all on scansafe_private.household_contact_updates,scansafe_private.household_correction_requests from public,anon,authenticated;
create function scansafe_private.contact_packet(p_evacuee_id bigint default null) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare e public.evacuees%rowtype; u scansafe_private.household_contact_updates%rowtype; r scansafe_private.household_roster_submissions%rowtype; v uuid:=auth.uid(); n text; verified boolean;
begin
 if v is null then raise exception using errcode='42501',message='Sign in required';end if;
 if p_evacuee_id is not null then
  if not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required';end if;
  select * into e from public.evacuees where evacuee_id=p_evacuee_id;
 else
  if public.current_user_role() is distinct from 'evacuee' then raise exception using errcode='42501',message='Evacuee account required';end if;
  if (select count(*) from public.evacuees where auth_user_id=v)<>1 then raise exception using errcode='22023',message='Registration link requires staff review';end if;
  select * into e from public.evacuees where auth_user_id=v;
 end if;
 if e.evacuee_id is null or e.group_id is null then raise exception 'Linked registration required';end if;
 select * into r from scansafe_private.household_roster_submissions where evacuee_id=e.evacuee_id order by revision desc limit 1;
 select * into u from scansafe_private.household_contact_updates where evacuee_id=e.evacuee_id order by revision desc limit 1;
 select exists(select 1 from scansafe_private.verified_household_members where evacuee_id=e.evacuee_id) into verified;
 n:=case when u.owner_id=e.auth_user_id and u.group_id=e.group_id and u.roster_revision=coalesce(r.revision,0) then u.primary_contact when r.group_id=e.group_id then r.primary_contact else e.contact_number end;
 return jsonb_build_object('viewer_id',v,'evacuee_id',e.evacuee_id,'contact_revision',coalesce(u.revision,0),'roster_revision',coalesce(r.revision,0),'primary_contact',n,'verified_locked',verified,'can_edit',p_evacuee_id is null,'can_review',p_evacuee_id is not null and public.current_user_role()='admin','requests',(select coalesce(jsonb_agg(to_jsonb(q) order by q.request_id desc),'[]'::jsonb) from (select request_id,category,reason,status,created_at,reviewed_at,review_note,roster_revision from scansafe_private.household_correction_requests where evacuee_id=e.evacuee_id and group_id=e.group_id and owner_id=e.auth_user_id order by request_id desc limit 20) q));
end$$;
create function scansafe_private.update_household_contact(p_revision integer,p_roster_revision integer,p_number text,p_confirmed boolean) returns jsonb language plpgsql security definer set search_path='' as $$
declare e public.evacuees%rowtype; d jsonb; n text:=btrim(coalesce(p_number,''));v uuid:=auth.uid();
begin
 if v is null or public.current_user_role() is distinct from 'evacuee' then raise exception using errcode='42501',message='Evacuee account required';end if;
 if p_confirmed is distinct from true or n !~ '^09[0-9]{9}$' then raise exception using errcode='22023',message='Confirm a valid 11-digit representative mobile number';end if;
 if (select count(*) from public.evacuees where auth_user_id=v)<>1 then raise exception 'Registration link requires staff review';end if;
 select * into e from public.evacuees where auth_user_id=v for update;
 d:=scansafe_private.contact_packet(null);
 if p_revision is distinct from (d->>'contact_revision')::integer or p_roster_revision is distinct from (d->>'roster_revision')::integer then raise exception using errcode='40001',message='Contact or roster changed. Refresh first';end if;
 if n is not distinct from d->>'primary_contact' then return d;end if;
 insert into scansafe_private.household_contact_updates(evacuee_id,group_id,owner_id,revision,roster_revision,primary_contact) values(e.evacuee_id,e.group_id,v,p_revision+1,p_roster_revision,n);
 -- Never transfer old SMS consent to a new number.
 update scansafe_private.sms_preferences set enabled=false,updated_at=now() where owner_id=v and enabled;
 update scansafe_private.sms_outbox set status='cancelled',updated_at=now() where owner_id=v and status='queued';
 return scansafe_private.contact_packet(null);
end$$;
create function scansafe_private.request_household_correction(p_roster_revision integer,p_category text,p_reason text) returns jsonb language plpgsql security definer set search_path='' as $$
declare e public.evacuees%rowtype; d jsonb; v uuid:=auth.uid(); why text:=btrim(coalesce(p_reason,''));
begin
 if v is null or public.current_user_role() is distinct from 'evacuee' then raise exception using errcode='42501',message='Evacuee account required';end if;
 if p_category is null or p_category not in ('identity','household_size','assistance','barcode','other') or length(why) not between 1 and 500 then raise exception using errcode='22023',message='Choose a correction category and reason';end if;
 if (select count(*) from public.evacuees where auth_user_id=v)<>1 then raise exception 'Registration link requires staff review';end if;
 select * into e from public.evacuees where auth_user_id=v for update;
 d:=scansafe_private.contact_packet(null);
 if p_roster_revision is distinct from (d->>'roster_revision')::integer then raise exception using errcode='40001',message='Roster changed. Refresh first';end if;
 if exists(select 1 from scansafe_private.household_correction_requests where evacuee_id=e.evacuee_id and status='pending') then raise exception using errcode='22023',message='A correction request is already pending';end if;
 insert into scansafe_private.household_correction_requests(evacuee_id,group_id,owner_id,roster_revision,category,reason) values(e.evacuee_id,e.group_id,v,p_roster_revision,p_category,why);
 return scansafe_private.contact_packet(null);
end$$;
create function scansafe_private.ack_household_correction(p_request_id bigint,p_note text) returns jsonb language plpgsql security definer set search_path='' as $$
declare r scansafe_private.household_correction_requests%rowtype; why text:=btrim(coalesce(p_note,''));
begin
 if auth.uid() is null or public.current_user_role() is distinct from 'admin' then raise exception using errcode='42501',message='Administrator required';end if;
 if length(why) not between 1 and 500 then raise exception using errcode='22023',message='Record a review note';end if;
 select * into r from scansafe_private.household_correction_requests where request_id=p_request_id for update;
 if not found or r.status<>'pending' then raise exception using errcode='40001',message='Request already reviewed or unavailable';end if;
 if not exists(select 1 from public.evacuees where evacuee_id=r.evacuee_id and group_id=r.group_id and auth_user_id=r.owner_id) then raise exception 'Registration link changed';end if;
 update scansafe_private.household_correction_requests set status='acknowledged',reviewed_at=now(),reviewed_by=auth.uid(),review_note=why where request_id=p_request_id;
 return scansafe_private.contact_packet(r.evacuee_id);
end$$;
-- A verified roster is immutable until an explicit identity reconciliation mechanism exists.
create function scansafe_private.block_verified_roster_revision() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if exists(select 1 from scansafe_private.verified_household_members where evacuee_id=new.evacuee_id) then raise exception using errcode='22023',message='Verified household identities require a staff correction request; direct roster changes are locked';end if;
 return new;
end$$;
create trigger scansafe_verified_roster_revision_guard before insert on scansafe_private.household_roster_submissions for each row execute function scansafe_private.block_verified_roster_revision();
-- Preserve original SMS registered-number policy as fallback; prefer current contact-only revision.
alter function scansafe_private.sms_number(uuid) rename to sms_registered_number;
create function scansafe_private.sms_number(p_owner uuid) returns text language sql stable security definer set search_path='' as $$
 select case when (select count(*) from public.evacuees e join public.profiles p on p.id=e.auth_user_id and p.role='evacuee' where e.auth_user_id=p_owner)=1 then coalesce((
 select u.primary_contact from public.evacuees e join scansafe_private.household_contact_updates u on u.evacuee_id=e.evacuee_id and u.group_id=e.group_id and u.owner_id=p_owner
 where e.auth_user_id=p_owner and u.revision=(select max(x.revision) from scansafe_private.household_contact_updates x where x.evacuee_id=e.evacuee_id)
 and u.roster_revision=coalesce((select max(r.revision) from scansafe_private.household_roster_submissions r where r.evacuee_id=e.evacuee_id),0)
 ),scansafe_private.sms_registered_number(p_owner)) end
$$;
create function public.get_scansafe_contact_packet(p_evacuee_id bigint default null) returns jsonb language sql stable security invoker set search_path='' as $$select scansafe_private.contact_packet(p_evacuee_id)$$;
create function public.update_scansafe_household_contact(p_revision integer,p_roster_revision integer,p_number text,p_confirmed boolean) returns jsonb language sql security invoker set search_path='' as $$select scansafe_private.update_household_contact(p_revision,p_roster_revision,p_number,p_confirmed)$$;
create function public.request_scansafe_household_correction(p_roster_revision integer,p_category text,p_reason text) returns jsonb language sql security invoker set search_path='' as $$select scansafe_private.request_household_correction(p_roster_revision,p_category,p_reason)$$;
create function public.ack_scansafe_household_correction(p_request_id bigint,p_note text) returns jsonb language sql security invoker set search_path='' as $$select scansafe_private.ack_household_correction(p_request_id,p_note)$$;
do $$declare f regprocedure;begin
 foreach f in array array['scansafe_private.block_verified_roster_revision()','scansafe_private.sms_number(uuid)','scansafe_private.sms_registered_number(uuid)']::regprocedure[] loop execute format('revoke all on function %s from public,anon,authenticated',f);end loop;
 foreach f in array array['scansafe_private.contact_packet(bigint)','scansafe_private.update_household_contact(integer,integer,text,boolean)','scansafe_private.request_household_correction(integer,text,text)','scansafe_private.ack_household_correction(bigint,text)','public.get_scansafe_contact_packet(bigint)','public.update_scansafe_household_contact(integer,integer,text,boolean)','public.request_scansafe_household_correction(integer,text,text)','public.ack_scansafe_household_correction(bigint,text)']::regprocedure[] loop execute format('revoke all on function %s from public,anon,authenticated',f);execute format('grant execute on function %s to authenticated',f);end loop;
end$$;
notify pgrst,'reload schema';
