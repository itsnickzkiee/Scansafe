-- Phase 1 candidate. Apply in coordinated release with the DOB-aware frontend.
-- Keep old records intact; do not invent historical birth dates.
BEGIN;
CREATE FUNCTION scansafe_private.representative_age(p_birth_date date,p_today date) RETURNS integer LANGUAGE plpgsql IMMUTABLE SET search_path='' AS $$
DECLARE a integer;
BEGIN
 IF p_birth_date IS NULL OR p_today IS NULL OR NOT isfinite(p_birth_date) OR NOT isfinite(p_today) OR p_birth_date>p_today THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Enter a valid date of birth'; END IF;
 a:=extract(year from p_today)::int-extract(year from p_birth_date)::int-CASE WHEN (extract(month from p_today),extract(day from p_today))<(extract(month from p_birth_date),extract(day from p_birth_date)) THEN 1 ELSE 0 END;
 IF a<18 OR a>120 THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Household representative must be 18 to 120 years old; minors may be household members'; END IF;
 RETURN a;
END $$;
CREATE FUNCTION scansafe_private.complete_registration_v5(p_full_name text,p_email text,p_birth_date date,p_gender text,p_group_size integer,p_needs text,p_address text,p_barangay text,p_city text,p_valid_id_type text,p_valid_id_number text,p_members jsonb,p_contact jsonb,p_sms_opt_in boolean,p_transactional_sms_opt_in boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE u uuid:=auth.uid(); a integer; d jsonb; h jsonb; s jsonb; eid bigint;
BEGIN
 IF u IS NULL OR public.current_user_role() IS DISTINCT FROM 'evacuee' THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Evacuee account required'; END IF;
 a:=scansafe_private.representative_age(p_birth_date,(now() at time zone 'Asia/Manila')::date);
 IF p_sms_opt_in IS NULL OR p_transactional_sms_opt_in IS NULL THEN RAISE EXCEPTION 'Choose each SMS preference'; END IF;
 IF jsonb_typeof(p_members) IS DISTINCT FROM 'array' OR (p_members->0->>'birth_date') IS DISTINCT FROM to_char(p_birth_date,'YYYY-MM-DD') THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Representative birth date must match registration'; END IF;
 -- Reuse existing authenticated registration and household transactions.
 d:=public.scansafe_complete_my_registration(p_full_name,p_email,a,p_gender,p_group_size,p_needs,p_address,p_barangay,p_city,p_valid_id_type,p_valid_id_number);
 eid:=(d->>'evacuee_id')::bigint;
 UPDATE public.evacuees SET birth_date=p_birth_date WHERE evacuee_id=eid AND auth_user_id=u;
 IF NOT FOUND THEN RAISE EXCEPTION 'Registration birth date could not be recorded'; END IF;
 h:=public.submit_scansafe_household(0,p_members,p_contact);
 IF h->>'evacuee_id' IS DISTINCT FROM eid::text OR h->>'status' IS DISTINCT FROM 'reported' OR h->>'revision' IS DISTINCT FROM '1' OR h->'representative'->>'birth_date' IS DISTINCT FROM to_char(p_birth_date,'YYYY-MM-DD') OR h->'members'->0->>'birth_date' IS DISTINCT FROM to_char(p_birth_date,'YYYY-MM-DD') THEN RAISE EXCEPTION 'Household birth date could not be confirmed'; END IF;
 IF p_sms_opt_in THEN
  s:=public.set_scansafe_sms_preference(true,true);
  IF s->>'viewer_id' IS DISTINCT FROM u::text OR s->>'enabled' IS DISTINCT FROM 'true' OR s->>'masked_number' IS DISTINCT FROM '*******'||right(p_contact->>'primary_contact',4) THEN RAISE EXCEPTION 'Announcement SMS preference could not be confirmed'; END IF;
 END IF;
 IF p_transactional_sms_opt_in THEN
  s:=public.set_scansafe_transactional_sms(true,true);
  IF s->>'viewer_id' IS DISTINCT FROM u::text OR s->>'evacuee_id' IS DISTINCT FROM eid::text OR s->>'enabled' IS DISTINCT FROM 'true' OR s->>'masked_number' IS DISTINCT FROM '*******'||right(p_contact->>'primary_contact',4) THEN RAISE EXCEPTION 'Personal SMS preference could not be confirmed'; END IF;
 END IF;
 RETURN d||jsonb_build_object('roster_revision',1,'requires_id_upload',true,'sms_enabled',p_sms_opt_in,'transactional_sms_enabled',p_transactional_sms_opt_in,'birth_date',p_birth_date,'age',a);
END $$;
CREATE FUNCTION public.complete_scansafe_registration_v5(p_full_name text,p_email text,p_birth_date date,p_gender text,p_group_size integer,p_needs text,p_address text,p_barangay text,p_city text,p_valid_id_type text,p_valid_id_number text,p_members jsonb,p_contact jsonb,p_sms_opt_in boolean,p_transactional_sms_opt_in boolean)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path='' AS $$ SELECT scansafe_private.complete_registration_v5(p_full_name,p_email,p_birth_date,p_gender,p_group_size,p_needs,p_address,p_barangay,p_city,p_valid_id_type,p_valid_id_number,p_members,p_contact,p_sms_opt_in,p_transactional_sms_opt_in) $$;
REVOKE ALL ON FUNCTION scansafe_private.representative_age(date,date),scansafe_private.complete_registration_v5(text,text,date,text,integer,text,text,text,text,text,text,jsonb,jsonb,boolean,boolean),public.complete_scansafe_registration_v5(text,text,date,text,integer,text,text,text,text,text,text,jsonb,jsonb,boolean,boolean) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION scansafe_private.complete_registration_v5(text,text,date,text,integer,text,text,text,text,text,text,jsonb,jsonb,boolean,boolean),public.complete_scansafe_registration_v5(text,text,date,text,integer,text,text,text,text,text,text,jsonb,jsonb,boolean,boolean) TO authenticated;
-- Close age-only entry points; v5's private implementation can call the legacy base internally.
REVOKE EXECUTE ON FUNCTION public.scansafe_complete_my_registration(text,text,integer,text,integer,text,text,text,text,text,text),public.complete_scansafe_registration_v2(text,text,integer,text,integer,text,text,text,text,text,text,jsonb,jsonb),public.complete_scansafe_registration_v3(text,text,integer,text,integer,text,text,text,text,text,text,jsonb,jsonb,boolean),public.complete_scansafe_registration_v4(text,text,integer,text,integer,text,text,text,text,text,text,jsonb,jsonb,boolean,boolean) FROM PUBLIC,anon,authenticated;
CREATE OR REPLACE FUNCTION scansafe_private.submit_household(p_expected_revision integer, p_members jsonb, p_contact jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
  IF n=1 AND e.birth_date IS NOT NULL AND dob IS DISTINCT FROM e.birth_date THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Representative birth date must match the registration; contact authorized personnel for identity correction'; END IF;
  notes:=btrim(coalesce(m->>'assistance_notes',''));
  if jsonb_typeof(m->'assistance_categories') is distinct from 'array' then raise exception using errcode='22023',message='Invalid assistance categories'; end if;
  select coalesce(array_agg(distinct value),'{}'::text[]) into cats from jsonb_array_elements_text(m->'assistance_categories');
  if length(nm) not between 1 and 150 or (n>1 and rel not in ('Spouse','Child','Parent','Sibling','Grandparent','Grandchild','Guardian','Other')) or gen not in ('Male','Female','Other','Prefer not to say','Not recorded') or (n>1 and dob is null) or (dob is not null and (dob>(now() at time zone 'Asia/Manila')::date or dob<((now() at time zone 'Asia/Manila')::date-interval '121 years')::date)) or length(notes)>500 or not cats <@ array['mobility','medical','maternal','infant','senior','sensory','medication','other']::text[] then raise exception using errcode='22023',message='Check member details and assistance categories'; end if;
  insert into scansafe_private.household_roster_members(submission_id,ordinal,full_name,birth_date,gender,relationship,assistance_categories,assistance_notes) values(sid,n,nm,dob,gen,rel,cats,notes);
 end loop;
 return scansafe_private.read_household(null);
end $function$;
CREATE OR REPLACE FUNCTION public.resubmit_my_registration_correction(p_full_name text, p_age integer, p_gender text, p_group_size integer, p_needs text, p_contact_number text, p_emergency_contact text, p_address text, p_barangay text, p_city text, p_valid_id_type text, p_valid_id_number text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_uid uuid:=auth.uid();
  v_e public.evacuees%rowtype;
  v_requires_id boolean:=false;
  v_id_uploaded_at timestamptz;
  v_snapshot jsonb;
begin
  if v_uid is null then
    raise exception using errcode='42501',message='Sign in before resubmitting your registration';
  end if;

  select e.* into v_e
  from public.evacuees e
  where e.auth_user_id=v_uid
  order by e.evacuee_id desc
  limit 1
  for update;

  if not found then raise exception 'Registration not found'; end if;
  if v_e.approval_status<>'rejected' then
    raise exception 'Corrections are available only when the registration was rejected for review';
  end if;

  if btrim(coalesce(p_full_name,''))='' then raise exception 'Full name is required'; end if;
  if p_age is distinct from v_e.age then raise exception 'Recorded age cannot be changed in self-service correction'; end if;
  if coalesce(p_group_size,0)<1 or p_group_size>50 then raise exception 'Group size must be between 1 and 50'; end if;
  if btrim(coalesce(p_address,''))='' or btrim(coalesce(p_barangay,''))='' or btrim(coalesce(p_city,''))='' then
    raise exception 'Complete address, barangay and city are required';
  end if;
  if btrim(coalesce(p_valid_id_type,''))='' or btrim(coalesce(p_valid_id_number,''))='' then
    raise exception 'Valid ID type and ID number are required';
  end if;

  v_requires_id:=coalesce(v_e.review_issues,'{}'::text[])
    && array['invalid_id','id_unreadable','id_mismatch']::text[];

  if v_requires_id then
    select m.uploaded_at into v_id_uploaded_at
    from public.scansafe_account_media m
    where m.owner_id=v_uid and m.evacuee_id=v_e.evacuee_id and m.kind='valid-id';

    if v_id_uploaded_at is null
       or v_e.rejected_at is null
       or v_id_uploaded_at<=v_e.rejected_at then
      raise exception 'Upload a new valid ID image before resubmitting this registration';
    end if;
  end if;

  update public.evacuees
  set full_name=btrim(p_full_name),
      age=v_e.age,
      gender=nullif(btrim(coalesce(p_gender,'')),''),
      group_size=p_group_size,
      needs_summary=coalesce(nullif(btrim(coalesce(p_needs,'')),''),'None'),
      contact_number=nullif(btrim(coalesce(p_contact_number,'')),''),
      emergency_contact=nullif(btrim(coalesce(p_emergency_contact,'')),''),
      address=btrim(p_address),
      barangay=btrim(p_barangay),
      city=btrim(p_city),
      valid_id_type=btrim(p_valid_id_type),
      valid_id_number=btrim(p_valid_id_number),
      approval_status='pending',
      approved_at=null,
      approved_by=null,
      resubmitted_at=now(),
      registration_revision=coalesce(registration_revision,1)+1,
      review_issues='{}'::text[],
      review_note=null,
      rejected_at=null,
      rejected_by=null
  where evacuee_id=v_e.evacuee_id;

  update public.profiles
  set full_name=btrim(p_full_name)
  where id=v_uid and role='evacuee';

  update public.evacuee_groups
  set group_name=btrim(p_full_name)||' Group',
      group_size=p_group_size
  where group_id=v_e.group_id;

  v_snapshot:=public.scansafe_registration_snapshot(v_e.evacuee_id);

  insert into public.scansafe_registration_review_history(
    evacuee_id,action,actor_id,revision,snapshot
  )
  select e.evacuee_id,'resubmitted',v_uid,e.registration_revision,v_snapshot
  from public.evacuees e where e.evacuee_id=v_e.evacuee_id;

  insert into public.notifications(
    created_by,recipient_id,title,message,notification_level,status,audience,category
  )
  values(
    v_uid,null,
    'Registration Resubmitted',
    btrim(p_full_name)||' corrected and resubmitted registration '
      ||coalesce(v_e.registration_code,'')||'. Open Registration Requests to review the updated information.',
    'info','active','staff','system'
  );

  perform public.log_scansafe_audit(
    'registration_resubmitted','evacuee',v_e.evacuee_id::text,
    public.scansafe_registration_audit_details(v_e.evacuee_id)
  );

  return jsonb_build_object(
    'resubmitted',true,
    'evacuee_id',v_e.evacuee_id,
    'approval_status','pending',
    'revision',(select e.registration_revision from public.evacuees e where e.evacuee_id=v_e.evacuee_id)
  );
end;
$function$;
COMMIT;
