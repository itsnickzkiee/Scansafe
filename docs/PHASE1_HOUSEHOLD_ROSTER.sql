-- Phase 1: reported household roster. Existing registration and assignment records remain authoritative.
create table scansafe_private.household_roster_submissions (
 submission_id bigint generated always as identity primary key,
 evacuee_id bigint not null references public.evacuees(evacuee_id),
 group_id bigint not null references public.evacuee_groups(group_id),
 revision integer not null check (revision > 0),
 declared_size integer not null check (declared_size between 1 and 50),
 primary_contact text not null check (length(primary_contact) between 7 and 25),
 alternate_contact text,
 emergency_name text,
 emergency_contact text,
 emergency_relationship text,
 submitted_by uuid not null,
 submitted_at timestamptz not null default now(),
 unique(evacuee_id,revision)
);
create table scansafe_private.household_roster_members (
 member_id bigint generated always as identity primary key,
 submission_id bigint not null references scansafe_private.household_roster_submissions(submission_id),
 ordinal integer not null check (ordinal between 1 and 50),
 full_name text not null check (length(full_name) between 1 and 150),
 birth_date date,
 gender text not null check (gender in ('Male','Female','Other','Prefer not to say','Not recorded')),
 relationship text not null check (relationship in ('Representative','Spouse','Child','Parent','Sibling','Grandparent','Grandchild','Guardian','Other')),
 assistance_categories text[] not null default '{}',
 assistance_notes text not null default '' check (length(assistance_notes)<=500),
 unique(submission_id,ordinal)
);
alter table scansafe_private.household_roster_submissions enable row level security;
alter table scansafe_private.household_roster_members enable row level security;
revoke all on scansafe_private.household_roster_submissions, scansafe_private.household_roster_members from public, anon, authenticated;

create function scansafe_private.read_household(p_evacuee_id bigint default null)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare e public.evacuees%rowtype; gsize integer; s scansafe_private.household_roster_submissions%rowtype; uid uuid:=auth.uid();
begin
 if uid is null then raise exception using errcode='42501',message='Sign in required'; end if;
 if p_evacuee_id is not null then
  if not coalesce(public.is_staff(),false) then raise exception using errcode='42501',message='Staff access required'; end if;
  select * into e from public.evacuees where evacuee_id=p_evacuee_id;
 else
  select * into e from public.evacuees where auth_user_id=uid order by evacuee_id desc limit 1;
 end if;
 if e.evacuee_id is null or e.group_id is null then raise exception using errcode='P0002',message='Linked registration required'; end if;
 select group_size into gsize from public.evacuee_groups where group_id=e.group_id;
 if gsize is null or gsize<>e.group_size then raise exception using errcode='22023',message='Group size mismatch; staff review required'; end if;
 select * into s from scansafe_private.household_roster_submissions where evacuee_id=e.evacuee_id order by revision desc limit 1;
 return jsonb_build_object('viewer_id',uid,'evacuee_id',e.evacuee_id,'group_id',e.group_id,'declared_size',gsize,'representative',jsonb_build_object('full_name',e.full_name,'age',e.age,'birth_date',e.birth_date,'gender',e.gender),'legacy_contact',e.contact_number,'legacy_emergency_contact',e.emergency_contact,'revision',coalesce(s.revision,0),'submitted_at',s.submitted_at,'submitted_size',s.declared_size,'status',case when s.submission_id is null then 'not_submitted' when s.group_id<>e.group_id or s.declared_size<>gsize then 'needs_update' else 'reported' end,'contact',case when s.submission_id is null then null else jsonb_build_object('primary_contact',s.primary_contact,'alternate_contact',s.alternate_contact,'emergency_name',s.emergency_name,'emergency_contact',s.emergency_contact,'emergency_relationship',s.emergency_relationship) end,'members',coalesce((select jsonb_agg(jsonb_build_object('member_id',m.member_id,'ordinal',m.ordinal,'full_name',m.full_name,'birth_date',m.birth_date,'gender',m.gender,'relationship',m.relationship,'assistance_categories',m.assistance_categories,'assistance_notes',m.assistance_notes) order by m.ordinal) from scansafe_private.household_roster_members m where m.submission_id=s.submission_id),'[]'::jsonb));
end $$;

create function scansafe_private.submit_household(p_expected_revision integer,p_members jsonb,p_contact jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare uid uuid:=auth.uid(); e public.evacuees%rowtype; gsize integer; rev integer; sid bigint; m jsonb; n integer:=0; dob date; rel text; gen text; cats text[]; nm text; notes text; primary_phone text; alt_phone text; ename text; ephone text; erel text;
begin
 if uid is null or public.current_user_role() is distinct from 'evacuee' then raise exception using errcode='42501',message='Evacuee access required'; end if;
 select * into e from public.evacuees where auth_user_id=uid order by evacuee_id desc limit 1 for update;
 if e.evacuee_id is null or e.group_id is null then raise exception using errcode='P0002',message='Linked registration required'; end if;
 select group_size into gsize from public.evacuee_groups where group_id=e.group_id for share;
 if gsize is null or gsize<>e.group_size or gsize not between 1 and 50 then raise exception using errcode='22023',message='Group size requires staff review'; end if;
 select coalesce(max(revision),0) into rev from scansafe_private.household_roster_submissions where evacuee_id=e.evacuee_id;
 if p_expected_revision is distinct from rev then raise exception using errcode='40001',message='Roster changed; refresh before submitting'; end if;
 if jsonb_typeof(p_members) is distinct from 'array' or jsonb_array_length(p_members)<>gsize or jsonb_typeof(p_contact) is distinct from 'object' then raise exception using errcode='22023',message='Complete exactly the declared number of members'; end if;
 primary_phone:=btrim(coalesce(p_contact->>'primary_contact',''));alt_phone:=nullif(btrim(coalesce(p_contact->>'alternate_contact','')),'');ename:=nullif(btrim(coalesce(p_contact->>'emergency_name','')),'');ephone:=nullif(btrim(coalesce(p_contact->>'emergency_contact','')),'');erel:=nullif(btrim(coalesce(p_contact->>'emergency_relationship','')),'');
 if primary_phone !~ '^[+0-9() -]{7,25}$' or length(regexp_replace(primary_phone,'[^0-9]','','g'))<7 or (alt_phone is not null and (alt_phone !~ '^[+0-9() -]{7,25}$' or length(regexp_replace(alt_phone,'[^0-9]','','g'))<7)) or (ephone is not null and (ephone !~ '^[+0-9() -]{7,25}$' or length(regexp_replace(ephone,'[^0-9]','','g'))<7)) or length(coalesce(ename,''))>150 or length(coalesce(erel,''))>80 or ((ename is null)<>(ephone is null)) or ((ename is null)<>(erel is null)) then raise exception using errcode='22023',message='Check contact details; emergency contact fields must be completed together or left empty'; end if;
 insert into scansafe_private.household_roster_submissions(evacuee_id,group_id,revision,declared_size,primary_contact,alternate_contact,emergency_name,emergency_contact,emergency_relationship,submitted_by) values(e.evacuee_id,e.group_id,rev+1,gsize,primary_phone,alt_phone,ename,ephone,erel,uid) returning submission_id into sid;
 for m in select value from jsonb_array_elements(p_members) loop
  n:=n+1;
  if jsonb_typeof(m) is distinct from 'object' then raise exception using errcode='22023',message='Invalid member'; end if;
  nm:=case when n=1 then e.full_name else btrim(coalesce(m->>'full_name','')) end;
  rel:=case when n=1 then 'Representative' else coalesce(m->>'relationship','') end;
  gen:=coalesce(m->>'gender','');
  dob:=nullif(m->>'birth_date','')::date;
  notes:=btrim(coalesce(m->>'assistance_notes',''));
  if jsonb_typeof(m->'assistance_categories') is distinct from 'array' then raise exception using errcode='22023',message='Invalid assistance categories'; end if;
  select coalesce(array_agg(distinct value),'{}'::text[]) into cats from jsonb_array_elements_text(m->'assistance_categories');
  if length(nm) not between 1 and 150 or (n>1 and rel not in ('Spouse','Child','Parent','Sibling','Grandparent','Grandchild','Guardian','Other')) or gen not in ('Male','Female','Other','Prefer not to say','Not recorded') or (n>1 and dob is null) or (dob is not null and (dob>(now() at time zone 'Asia/Manila')::date or dob<((now() at time zone 'Asia/Manila')::date-interval '121 years')::date)) or length(notes)>500 or not cats <@ array['mobility','medical','maternal','infant','senior','sensory','medication','other']::text[] then raise exception using errcode='22023',message='Check member details and assistance categories'; end if;
  insert into scansafe_private.household_roster_members(submission_id,ordinal,full_name,birth_date,gender,relationship,assistance_categories,assistance_notes) values(sid,n,nm,dob,gen,rel,cats,notes);
 end loop;
 return scansafe_private.read_household(null);
end $$;
revoke all on function scansafe_private.read_household(bigint),scansafe_private.submit_household(integer,jsonb,jsonb) from public,anon,authenticated;
grant execute on function scansafe_private.read_household(bigint),scansafe_private.submit_household(integer,jsonb,jsonb) to authenticated;
create function public.get_scansafe_household(p_evacuee_id bigint default null) returns jsonb language sql stable security invoker set search_path='' as $$ select scansafe_private.read_household(p_evacuee_id); $$;
create function public.submit_scansafe_household(p_expected_revision integer,p_members jsonb,p_contact jsonb) returns jsonb language sql security invoker set search_path='' as $$ select scansafe_private.submit_household(p_expected_revision,p_members,p_contact); $$;
revoke all on function public.get_scansafe_household(bigint),public.submit_scansafe_household(integer,jsonb,jsonb) from public,anon,authenticated;
grant execute on function public.get_scansafe_household(bigint),public.submit_scansafe_household(integer,jsonb,jsonb) to authenticated;
notify pgrst,'reload schema';
