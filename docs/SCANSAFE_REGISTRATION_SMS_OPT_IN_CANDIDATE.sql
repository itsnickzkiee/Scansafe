-- Explicit opt-in is saved atomically with initial registration and household roster.
-- Existing v2 clients remain compatible; no previous approval is replayed.
BEGIN;
SET LOCAL lock_timeout='5s';
CREATE FUNCTION public.complete_scansafe_registration_v3(
 p_full_name text,p_email text,p_age integer,p_gender text,p_group_size integer,p_needs text,
 p_address text,p_barangay text,p_city text,p_valid_id_type text,p_valid_id_number text,
 p_members jsonb,p_contact jsonb,p_sms_opt_in boolean
) RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $$
DECLARE d jsonb; s jsonb;
BEGIN
 IF p_sms_opt_in IS NULL THEN RAISE EXCEPTION 'Choose whether to receive SMS updates'; END IF;
 d:=public.complete_scansafe_registration_v2(p_full_name,p_email,p_age,p_gender,p_group_size,p_needs,p_address,p_barangay,p_city,p_valid_id_type,p_valid_id_number,p_members,p_contact);
 IF p_sms_opt_in THEN
  s:=public.set_scansafe_sms_preference(true,true);
  IF s->>'viewer_id' IS DISTINCT FROM auth.uid()::text OR s->>'enabled' IS DISTINCT FROM 'true' OR s->>'masked_number' IS DISTINCT FROM '*******'||right(p_contact->>'primary_contact',4) THEN RAISE EXCEPTION 'Registration SMS preference could not be confirmed'; END IF;
 END IF;
 RETURN d||jsonb_build_object('sms_enabled',p_sms_opt_in);
END $$;
CREATE FUNCTION scansafe_private.registration_sms_review(p_evacuee_id bigint) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE owner uuid; n text; enabled boolean;
BEGIN
 IF auth.uid() IS NULL OR public.current_user_role() IS DISTINCT FROM 'admin' THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Administrator required'; END IF;
 SELECT auth_user_id INTO owner FROM public.evacuees WHERE evacuee_id=p_evacuee_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Registration unavailable'; END IF;
 n:=scansafe_private.sms_number(owner);
 SELECT coalesce(p.enabled AND p.number=n,false) INTO enabled FROM scansafe_private.sms_preferences p WHERE p.owner_id=owner;
 RETURN jsonb_build_object('viewer_id',auth.uid(),'evacuee_id',p_evacuee_id,'eligible',n IS NOT NULL,'enabled',coalesce(enabled,false));
END $$;
CREATE FUNCTION public.get_scansafe_registration_sms_review(p_evacuee_id bigint) RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $$ SELECT scansafe_private.registration_sms_review(p_evacuee_id) $$;
REVOKE ALL ON FUNCTION public.complete_scansafe_registration_v3(text,text,integer,text,integer,text,text,text,text,text,text,jsonb,jsonb,boolean),scansafe_private.registration_sms_review(bigint),public.get_scansafe_registration_sms_review(bigint) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.complete_scansafe_registration_v3(text,text,integer,text,integer,text,text,text,text,text,text,jsonb,jsonb,boolean),scansafe_private.registration_sms_review(bigint),public.get_scansafe_registration_sms_review(bigint) TO authenticated;
COMMIT;
