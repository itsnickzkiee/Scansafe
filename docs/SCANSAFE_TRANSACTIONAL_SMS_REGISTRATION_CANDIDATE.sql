BEGIN;
CREATE FUNCTION public.complete_scansafe_registration_v4(p_full_name text,p_email text,p_age integer,p_gender text,p_group_size integer,p_needs text,p_address text,p_barangay text,p_city text,p_valid_id_type text,p_valid_id_number text,p_members jsonb,p_contact jsonb,p_sms_opt_in boolean,p_transactional_sms_opt_in boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $$
DECLARE d jsonb; s jsonb;
BEGIN
 IF p_sms_opt_in IS NULL OR p_transactional_sms_opt_in IS NULL THEN RAISE EXCEPTION 'Choose each SMS preference'; END IF;
 d:=public.complete_scansafe_registration_v3(p_full_name,p_email,p_age,p_gender,p_group_size,p_needs,p_address,p_barangay,p_city,p_valid_id_type,p_valid_id_number,p_members,p_contact,p_sms_opt_in);
 IF p_transactional_sms_opt_in THEN
  s:=public.set_scansafe_transactional_sms(true,true);
  IF s->>'viewer_id' IS DISTINCT FROM auth.uid()::text OR s->>'evacuee_id' IS DISTINCT FROM d->>'evacuee_id' OR s->>'enabled' IS DISTINCT FROM 'true' OR s->>'masked_number' IS DISTINCT FROM '*******'||right(p_contact->>'primary_contact',4) THEN RAISE EXCEPTION 'Personal SMS preference could not be confirmed'; END IF;
 END IF;
 RETURN d||jsonb_build_object('transactional_sms_enabled',p_transactional_sms_opt_in);
END $$;
REVOKE ALL ON FUNCTION public.complete_scansafe_registration_v4(text,text,integer,text,integer,text,text,text,text,text,text,jsonb,jsonb,boolean,boolean) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.complete_scansafe_registration_v4(text,text,integer,text,integer,text,text,text,text,text,text,jsonb,jsonb,boolean,boolean) TO authenticated;
COMMIT;
