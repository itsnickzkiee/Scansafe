-- Phase 2: registration hardening. Legacy records remain intact.
alter table public.evacuees add column if not exists registration_require_roster boolean not null default false;

create function scansafe_private.registration_guard()
returns trigger language plpgsql security definer set search_path='' as $$
declare k text; t text; r record;
begin
 if tg_op='INSERT' then
  new.registration_require_roster:=true;
  if new.auth_user_id is null then raise exception using errcode='42501',message='Authenticated registration required'; end if;
  if new.approval_status is distinct from 'pending' then raise exception using errcode='22023',message='New registrations require review'; end if;
 else
  new.registration_require_roster:=old.registration_require_roster;
 end if;
 if tg_op='INSERT' or (new.full_name,new.age,new.gender,new.group_size,new.needs_summary,new.address,new.barangay,new.city,new.valid_id_type,new.valid_id_number,new.contact_number) is distinct from (old.full_name,old.age,old.gender,old.group_size,old.needs_summary,old.address,old.barangay,old.city,old.valid_id_type,old.valid_id_number,old.contact_number) then
  if btrim(coalesce(new.full_name,''))='' or length(btrim(new.full_name))>150 or new.full_name !~ '^[[:alpha:]][[:alpha:] .,''’\-]*$' then raise exception using errcode='22023',message='Check full name'; end if;
  if new.age is null or new.age not between 1 and 120 or new.gender is null or new.gender not in ('Male','Female') or new.group_size is null or new.group_size not between 1 and 50 then raise exception using errcode='22023',message='Check age, gender and household size'; end if;
  if btrim(coalesce(new.address,''))='' or length(new.address)>250 or new.barangay is null or new.barangay not in ('Abangan Norte','Abangan Sur') or new.city is distinct from 'Marilao' then raise exception using errcode='22023',message='Select Abangan Norte or Abangan Sur, Marilao, Bulacan'; end if;
  if length(coalesce(new.needs_summary,''))>500 or (nullif(btrim(new.contact_number),'') is not null and new.contact_number !~ '^09[0-9]{9}$') then raise exception using errcode='22023',message='Check contact number and assistance notes'; end if;
  if new.valid_id_type is null or new.valid_id_type not in ('National ID','Barangay ID','Voter''s ID','Driver''s License','School ID','Senior Citizen ID','PWD ID','Passport','Other Government ID') or new.valid_id_number is null or length(btrim(new.valid_id_number)) not between 2 and 40 then raise exception using errcode='22023',message='Check ID type and number'; end if;
  if new.valid_id_type='National ID' then
   if regexp_replace(new.valid_id_number,'[- ]','','g') !~ '^[0-9]{16}$' then raise exception using errcode='22023',message='National ID card number must contain 16 digits'; end if;
  elsif btrim(new.valid_id_number) !~ '^[A-Za-z0-9][A-Za-z0-9 /-]{1,39}$' then raise exception using errcode='22023',message='Check printed ID number'; end if;
  if tg_op='UPDATE' and old.approval_status='approved' and auth.uid() is not null and old.auth_user_id=auth.uid() then raise exception using errcode='42501',message='Approved registration cannot be overwritten'; end if;
  if tg_op='INSERT' or (new.valid_id_type,new.valid_id_number) is distinct from (old.valid_id_type,old.valid_id_number) then
   t:=lower(btrim(new.valid_id_type)); k:=upper(regexp_replace(new.valid_id_number,'[^A-Za-z0-9]','','g'));
   perform pg_advisory_xact_lock(hashtextextended('scansafe-registration-id:'||t||':'||k,0));
   if exists(select 1 from public.evacuees e where e.evacuee_id is distinct from new.evacuee_id and lower(btrim(e.valid_id_type))=t and upper(regexp_replace(coalesce(e.valid_id_number,''),'[^A-Za-z0-9]','','g'))=k) then raise exception using errcode='23505',message='Registration requires ID review. Contact authorized personnel.'; end if;
  end if;
 end if;
 if new.registration_require_roster and new.approval_status='approved' and (tg_op='INSERT' or old.approval_status is distinct from 'approved') then
  select s.submission_id,s.group_id,s.declared_size into r from scansafe_private.household_roster_submissions s where s.evacuee_id=new.evacuee_id order by s.revision desc limit 1;
  if not found or r.group_id is distinct from new.group_id or r.declared_size is distinct from new.group_size or (select count(*) from scansafe_private.household_roster_members m where m.submission_id=r.submission_id)<>new.group_size then raise exception using errcode='22023',message='Complete the household roster before approval'; end if;
  if not exists(select 1 from public.scansafe_account_media m join storage.objects o on o.bucket_id='scansafe-account-media' and o.name=m.object_path where m.evacuee_id=new.evacuee_id and m.owner_id=new.auth_user_id and m.kind='valid-id') then raise exception using errcode='22023',message='Confirm the private ID image before approval'; end if;
 end if;
 return new;
end $$;
revoke all on function scansafe_private.registration_guard() from public,anon,authenticated;
create trigger aa_scansafe_registration_guard before insert or update on public.evacuees for each row execute function scansafe_private.registration_guard();
-- New records also have a unique index for concurrency protection. Historical duplicates are grandfathered.
create unique index scansafe_new_registration_id_unique on public.evacuees (lower(btrim(valid_id_type)),upper(regexp_replace(valid_id_number,'[^A-Za-z0-9]','','g'))) where registration_require_roster;

create function scansafe_private.roster_contact_guard() returns trigger language plpgsql set search_path='' as $$
begin
 if new.primary_contact !~ '^09[0-9]{9}$' or (new.alternate_contact is not null and new.alternate_contact !~ '^09[0-9]{9}$') or (new.emergency_contact is not null and new.emergency_contact !~ '^09[0-9]{9}$') then raise exception using errcode='22023',message='Use 11-digit mobile numbers starting with 09'; end if;
 return new;
end $$;
revoke all on function scansafe_private.roster_contact_guard() from public,anon,authenticated;
create trigger scansafe_roster_contact_guard before insert or update on scansafe_private.household_roster_submissions for each row execute function scansafe_private.roster_contact_guard();

-- Create-only version of the original authenticated RPC. The existing repair and correction RPCs remain separate.
create or replace function public.scansafe_complete_my_registration(p_full_name text,p_email text,p_age integer,p_gender text,p_group_size integer,p_needs text,p_address text,p_barangay text,p_city text,p_valid_id_type text,p_valid_id_number text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare uid uuid:=auth.uid(); v_email text; v_gid bigint; v_eid bigint; v_code text;
begin
 if uid is null then raise exception using errcode='42501',message='Sign in before completing registration'; end if;
 select lower(btrim(u.email)) into v_email from auth.users u where u.id=uid;
 if v_email is null or v_email is distinct from lower(btrim(p_email)) then raise exception using errcode='42501',message='Registration email must match the signed-in account'; end if;
 if not exists(select 1 from public.profiles p where p.id=uid and p.role='evacuee') then raise exception using errcode='42501',message='Evacuee account required'; end if;
 perform pg_advisory_xact_lock(hashtext(v_email));
 if exists(select 1 from public.evacuees e where e.auth_user_id=uid or lower(btrim(e.email))=v_email) then raise exception using errcode='23505',message='Existing registration found. Resume or request authorized correction.'; end if;
 v_code:='REQ-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,8));
 insert into public.evacuee_groups(group_name,group_size) values(btrim(p_full_name)||' Group',p_group_size) returning group_id into v_gid;
 insert into public.evacuees(auth_user_id,group_id,registration_code,full_name,email,age,gender,group_size,needs_summary,address,barangay,city,valid_id_type,valid_id_number,approval_status,current_status)
 values(uid,v_gid,v_code,btrim(p_full_name),v_email,p_age,btrim(p_gender),p_group_size,coalesce(nullif(btrim(p_needs),''),'None'),btrim(p_address),btrim(p_barangay),btrim(p_city),btrim(p_valid_id_type),btrim(p_valid_id_number),'pending','registered') returning evacuee_id into v_eid;
 update public.profiles set full_name=btrim(p_full_name) where id=uid and role='evacuee';
 if nullif(btrim(p_needs),'') is not null and lower(btrim(p_needs))<>'none' then
  insert into public.evacuee_needs(evacuee_id,need_type,description,priority_level,status) values(v_eid,'Reported Need',btrim(p_needs),'medium','pending');
 end if;
 return jsonb_build_object('status','created','evacuee_id',v_eid,'registration_code',v_code);
end $$;
revoke all on function public.scansafe_complete_my_registration(text,text,integer,text,integer,text,text,text,text,text,text) from public,anon,authenticated;
grant execute on function public.scansafe_complete_my_registration(text,text,integer,text,integer,text,text,text,text,text,text) to authenticated;
-- Retire obsolete unauthenticated creation endpoints. Keep definitions for rollback/reference.
revoke execute on function public.submit_public_registration(text,text,integer,text,integer,text,text,text,text,text,text) from public,anon,authenticated;
revoke execute on function public.submit_public_registration_account(uuid,text,text,integer,text,integer,text,text,text,text,text,text) from public,anon,authenticated;

create function public.complete_scansafe_registration_v2(p_full_name text,p_email text,p_age integer,p_gender text,p_group_size integer,p_needs text,p_address text,p_barangay text,p_city text,p_valid_id_type text,p_valid_id_number text,p_members jsonb,p_contact jsonb)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare d jsonb; h jsonb;
begin
 d:=public.scansafe_complete_my_registration(p_full_name,p_email,p_age,p_gender,p_group_size,p_needs,p_address,p_barangay,p_city,p_valid_id_type,p_valid_id_number);
 h:=public.submit_scansafe_household(0,p_members,p_contact);
 if h->>'evacuee_id' is distinct from d->>'evacuee_id' or h->>'status' is distinct from 'reported' or h->>'revision' is distinct from '1' then raise exception 'Household submission could not be confirmed'; end if;
 return d||jsonb_build_object('roster_revision',1,'requires_id_upload',true);
end $$;
revoke all on function public.complete_scansafe_registration_v2(text,text,integer,text,integer,text,text,text,text,text,text,jsonb,jsonb) from public,anon,authenticated;
grant execute on function public.complete_scansafe_registration_v2(text,text,integer,text,integer,text,text,text,text,text,text,jsonb,jsonb) to authenticated;
notify pgrst,'reload schema';
